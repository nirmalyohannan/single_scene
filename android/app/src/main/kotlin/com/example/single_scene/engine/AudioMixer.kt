package com.example.single_scene.engine

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

/** Mixes a scene's sound as 48 kHz stereo floats. */
class AudioMixer(private val scene: Scene) : AutoCloseable {
    val sampleCount: Long = scene.durationUs * RATE / Scene.US
    private val open = HashMap<SceneClip, ClipSound>()
    private var limiter = Limiter()

    /** Clips that get quieter while the others can be heard come last. */
    private val clips = scene.audioClips.sortedBy { it.ducks }
    private var voice = 0f
    private var duck = 0f

    /** Mixed samples from [aheadFirst] on that have not been given out. */
    private var ahead = FloatArray(0)
    private var aheadFirst = -1L
    private var aheadFrames = 0
    private var one = FloatArray(0)

    /** Fills [out] with interleaved samples starting at [first]. Call in order. */
    fun mix(first: Long, out: FloatArray) {
        val frames = out.size / 2
        if (first != aheadFirst) {
            aheadFirst = first
            aheadFrames = 0
            limiter = Limiter()
        }
        val wanted = frames + Limiter.LOOK
        if (ahead.size < wanted * 2) ahead = ahead.copyOf(wanted * 2)
        if (wanted > aheadFrames) add(first + aheadFrames, aheadFrames, wanted)
        aheadFrames = wanted
        limiter.apply(ahead, out)
        ahead.copyInto(ahead, 0, frames * 2, wanted * 2)
        aheadFirst = first + frames
        aheadFrames = wanted - frames
    }

    /** Mixes into [ahead], from frame [from] to [until]. The first is sample [first]. */
    private fun add(first: Long, from: Int, until: Int) {
        val frames = until - from
        ahead.fill(0f, from * 2, until * 2)
        if (one.size < frames * 2) one = FloatArray(frames * 2)
        var ducking: FloatArray? = null
        for (clip in clips) {
            val start = clip.startUs * RATE / Scene.US
            val end = (clip.startUs + clip.durationUs) * RATE / Scene.US
            if (end + clip.tail <= first) {
                open.remove(clip)?.close()
                continue
            }
            if (start >= first + frames) continue
            val sound = open.getOrPut(clip) { ClipSound(clip) }
            one.fill(0f, 0, frames * 2)
            sound.render(first, one, frames)
            if (clip.ducks) {
                val quieter = ducking ?: duckingOf(from, frames).also { ducking = it }
                val amount = clip.soundAt("sndDuck", clip.clockUs((first - start) * 1e6 / RATE)).toFloat()
                for (i in 0 until frames) {
                    // At most 26 dB quieter.
                    val gain = 1 - 0.95f * amount * quieter[i]
                    one[i * 2] *= gain
                    one[i * 2 + 1] *= gain
                }
            }
            for (i in 0 until frames * 2) ahead[from * 2 + i] += one[i]
        }
    }

    /** From 0 to 1: how much the clips mixed so far are being heard. */
    private fun duckingOf(from: Int, frames: Int) = FloatArray(frames) { i ->
        val left = ahead[(from + i) * 2]
        val right = ahead[(from + i) * 2 + 1]
        voice += (left * left + right * right - voice) / (RATE / 20)
        // Between -45 and -35 dB it starts to count.
        val heard = ((10 * log10(voice + 1e-9f) + 45) / 10).coerceIn(0f, 1f)
        // Down in a tenth of a second, up slowly, so it does not pump.
        duck += (heard - duck) / if (heard > duck) RATE / 12 else RATE / 2
        duck
    }

    private val SceneClip.ducks get() = "sndDuck" in sounds

    override fun close() {
        open.values.forEach { it.close() }
        open.clear()
    }

    companion object {
        const val RATE = 48_000
    }
}

/** How long after a clip its echoes can be heard, in samples. */
private val SceneClip.tail get() = if ("sndEcho" in sounds || "sndRoom" in sounds) VoiceEffects.TAIL else 0L

/** One clip's sound with everything that was set on it. */
private class ClipSound(private val clip: SceneClip) : AutoCloseable {
    private val start = clip.startUs * AudioMixer.RATE / Scene.US
    private val end = (clip.startUs + clip.durationUs) * AudioMixer.RATE / Scene.US
    private val fadeIn = clip.fadeInUs * AudioMixer.RATE / Scene.US
    private val fadeOut = clip.fadeOutUs * AudioMixer.RATE / Scene.US
    private val reader: SoundReader = if (clip.nested != null) NestedSound(clip.nested) else AudioReader(
        clip.path,
        if ("sndClean" in clip.sounds) NoiseProfile.of(clip.path) else null,
    ) { seconds ->
        clip.soundAt("sndClean", if (clip.reversed) clip.mediaDurationUs - seconds * 1e6 else seconds * 1e6).toFloat()
    }
    private val stretcher =
        if ("sndPitch" in clip.sounds || clip.keepPitch && (clip.retime != null || clip.speed != 1.0)) {
            Stretcher(clip, reader)
        } else {
            null
        }
    private val effects = if (EFFECTS.any { it in clip.sounds }) VoiceEffects() else null

    /** Adds to the first [frames] of [out], which begins at sample [first]. */
    fun render(first: Long, out: FloatArray, frames: Int) {
        val from = maxOf(first, start)
        val until = minOf(first + frames, end)
        var volume = 0f
        for (sample in from until until) {
            val clock = clip.clockUs((sample - start) * 1e6 / AudioMixer.RATE)
            // Often enough to be smooth, but not for every sample.
            if (sample == from || clip.volume.moves && sample % 16 == 0L) {
                volume = clip.volume.at(clock.toLong()).toFloat()
            }
            // A very short fade at each cut prevents clicks.
            val edge = minOf(sample - start, end - 1 - sample)
            var gain = volume * minOf(1f, (edge + 1f) / FADE_SAMPLES)
            if (sample - start < fadeIn) gain *= (sample - start).toFloat() / fadeIn
            if (end - sample < fadeOut) gain *= (end - sample).toFloat() / fadeOut
            val at = ((sample - first) * 2).toInt()
            if (stretcher != null) {
                stretcher.prepare(sample - start)
                out[at] = stretcher.left * gain
                out[at + 1] = stretcher.right * gain
            } else {
                val speed = clip.speedAt(clock)
                val position = clip.mediaSeconds(clock)
                reader.read(position, speed, clip.reversed)
                out[at] = reader.left * gain
                out[at + 1] = reader.right * gain
            }
        }
        if (effects == null) return
        // In small steps, so that keyframes are followed smoothly.
        var at = maxOf(first, start)
        while (at < first + frames) {
            val next = minOf(at + 256, first + frames)
            val clock = clip.clockUs((at - start) * 1e6 / AudioMixer.RATE)
            val (phone, robot, echo, room) = EFFECTS.map { clip.soundAt(it, clock).toFloat() }
            effects.apply(
                out, (at - first).toInt(), (next - first).toInt(), at - start, VoiceAmounts(phone, robot, echo, room),
            )
            at = next
        }
    }

    override fun close() = reader.close()

    private companion object {
        const val FADE_SAMPLES = 96f
        val EFFECTS = listOf("sndPhone", "sndRobot", "sndEcho", "sndRoom")
    }
}

private fun SceneClip.mediaSeconds(clockUs: Double) =
    (if (reversed) mediaDurationUs - clockUs else clockUs) / 1e6

/**
 * Changes how high a sound is without changing its speed, or the other way
 * round. Joins short pieces of the media where their waves match (WSOLA).
 */
private class Stretcher(private val clip: SceneClip, private val reader: SoundReader) {
    /** Pieces are two hops long and overlap by half. */
    private var hop = -1L
    private val now = FloatArray(HOP * 2)
    private var next = FloatArray(HOP * 2)
    private val wide = FloatArray((HOP * 2 + SEARCH * 2) * 2)
    private var at = 0

    val left get() = now[at * 2]
    val right get() = now[at * 2 + 1]

    /** Finds sample [offset] of the clip. Goes forward. */
    fun prepare(offset: Long) {
        val wanted = offset / HOP
        if (wanted != hop) {
            // After a jump, begin with the piece that would have come before.
            if (hop < 0 || wanted != hop + 1) load(wanted - 1, search = false)
            hop = wanted
            val before = next.copyOf()
            load(wanted, search = true, before)
        }
        at = (offset % HOP).toInt()
    }

    /**
     * Reads piece [index], fades it in over [before] into [now], and keeps its
     * second half in [next].
     */
    private fun load(index: Long, search: Boolean, before: FloatArray? = null) {
        val clock = clip.clockUs((index + 1) * HOP * 1e6 / AudioMixer.RATE)
        val height = Math.pow(2.0, clip.soundAt("sndPitch", clock) / 12) *
            if (clip.keepPitch) 1.0 else clip.speedAt(clock)
        val step = height / AudioMixer.RATE * if (clip.reversed) -1 else 1
        val middle = clip.mediaSeconds(clock)
        for (i in 0 until HOP * 2 + SEARCH * 2) {
            reader.read(middle + (i - HOP - SEARCH) * step, height, clip.reversed)
            wide[i * 2] = reader.left
            wide[i * 2 + 1] = reader.right
        }
        val start = if (search) bestMatch(before!!) else SEARCH
        if (before != null) {
            for (i in 0 until HOP) {
                val fade = FADE[i]
                for (side in 0..1) {
                    now[i * 2 + side] =
                        before[i * 2 + side] * (1 - fade) + wide[(start + i) * 2 + side] * fade
                }
            }
        }
        wide.copyInto(next, 0, (start + HOP) * 2, (start + HOP * 2) * 2)
    }

    /** Where in [wide] the wave goes on most like [before]. */
    private fun bestMatch(before: FloatArray): Int {
        fun alike(start: Int, step: Int): Double {
            var both = 0.0
            var power = 1e-9
            for (i in 0 until HOP step step) {
                val a = before[i * 2] + before[i * 2 + 1]
                val b = wide[(start + i) * 2] + wide[(start + i) * 2 + 1]
                both += a * b
                power += b * b
            }
            return both / sqrt(power)
        }
        // The middle wins if all are equal, as in silence.
        var best = SEARCH
        var score = alike(best, 8) + 1e-6
        for (start in 0..SEARCH * 2 step 8) {
            val s = alike(start, 8)
            if (s > score) {
                score = s
                best = start
            }
        }
        val around = best
        score = alike(best, 1)
        for (start in maxOf(0, around - 7)..minOf(SEARCH * 2, around + 7)) {
            val s = alike(start, 1)
            if (s > score) {
                score = s
                best = start
            }
        }
        return best
    }

    private companion object {
        const val HOP = 720 // 15 ms
        const val SEARCH = 600 // Finds waves down to 80 Hz.
        val FADE = FloatArray(HOP) { (0.5 - 0.5 * cos(PI * (it + 0.5) / HOP)).toFloat() }
    }
}

/** Reads one file's sound at positions that move steadily forward or backward. */
private class AudioReader(
    path: String,
    private val noise: NoiseProfile? = null,
    /** How much of the noise to remove at a moment of the media, in seconds. */
    private val cleaning: (Double) -> Float = { 0f },
) : SoundReader {
    private val extractor = MediaExtractor()
    private val codec: MediaCodec
    private val info = MediaCodec.BufferInfo()
    private var rate = 0
    private var channels = 0
    private var isFloat = false
    private var inputDone = false
    private var outputDone = false

    /** Stereo samples from [base] onwards, counted at the file's own rate. */
    private var data = FloatArray(0)
    private var count = 0
    private var base = -1L
    private var cleaner = noise?.let(::NoiseCleaner)

    /** Samples that have gone into the cleaner. */
    private var taken = 0L

    /** Earlier samples, in seconds, need a new start. */
    private var usableFrom = Double.POSITIVE_INFINITY

    init {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).first {
            extractor.getTrackFormat(it).mime.startsWith("audio/")
        }
        extractor.selectTrack(track)
        val format = extractor.getTrackFormat(track)
        readFormat(format)
        codec = MediaCodec.createDecoderByType(format.mime)
        codec.configure(format, null, null, 0)
        codec.start()
    }

    private fun readFormat(format: MediaFormat) {
        rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        isFloat = format.getInteger(
            MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT,
        ) == AudioFormat.ENCODING_PCM_FLOAT
    }

    /** Makes everything from [seconds] on available. */
    private fun startAt(seconds: Double) {
        if (base >= 0) codec.flush()
        // Start early so the decoder has settled by the first sample we need.
        extractor.seekTo(((seconds - 0.1) * 1e6).toLong().coerceAtLeast(0), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        usableFrom = seconds
        base = -1
        cleaner = noise?.let(::NoiseCleaner)
        taken = 0
        count = 0
        inputDone = false
        outputDone = false
    }

    /** The result of [read]. */
    override var left = 0f
        private set
    override var right = 0f
        private set

    /** Reads both sides with a windowed sinc filter, which keeps high notes clean. */
    override fun read(seconds: Double, speed: Double, backwards: Boolean) {
        val first = maxOf(0.0, seconds - TAPS.toDouble() / rate)
        // Decoders only go forward, so backwards works in pieces of a second.
        if (first < usableFrom) startAt(if (backwards) maxOf(0.0, first - 1) else first)
        var position = seconds * rate
        val needed = (position + TAPS).toLong()
        if (base < 0 || base + count <= needed) {
            load(needed)
            position = seconds * rate // The decoder may have corrected the rate.
        }
        val middle = floor(position)
        val offset = position - middle
        // Where the first of the samples is in [data].
        val start = middle.toLong() - TAPS + 1 - base
        if (base < 0 || start + TAPS * 2 <= 0 || start >= count) {
            left = 0f
            right = 0f
            return
        }
        if (offset < 1e-6) {
            val i = (start + TAPS - 1).toInt()
            val inside = i in 0 until count
            left = if (inside) data[i * 2] else 0f
            right = if (inside) data[i * 2 + 1] else 0f
            return
        }
        // Remove frequencies the output cannot hold.
        val cutoff = minOf(1.0, AudioMixer.RATE / (rate * speed))
        val from = maxOf(0, -start).toInt()
        val until = minOf(TAPS * 2L, count - start).toInt()
        var l = 0f
        var r = 0f
        var at = (start.toInt() + from) * 2
        if (cutoff != kernelCutoff && cutoff != lastCutoff) {
            // With a speed that changes all the time, a table is not worth it.
            lastCutoff = cutoff
            for (i in from until until) {
                val w = weight(i - TAPS + 1 - offset, cutoff).toFloat()
                l += data[at++] * w
                r += data[at++] * w
            }
        } else {
            if (cutoff != kernelCutoff) fillKernel(cutoff)
            val phase = (offset * PHASES).toInt()
            val part = (offset * PHASES - phase).toFloat()
            val row = phase * TAPS * 2
            for (i in from until until) {
                val a = kernel[row + i]
                val w = a + part * (kernel[row + TAPS * 2 + i] - a)
                l += data[at++] * w
                r += data[at++] * w
            }
        }
        left = l
        right = r
    }

    private fun fillKernel(cutoff: Double) {
        kernelCutoff = cutoff
        for (phase in 0..PHASES) {
            for (i in 0 until TAPS * 2) {
                kernel[phase * TAPS * 2 + i] = weight(i - TAPS + 1 - phase.toDouble() / PHASES, cutoff).toFloat()
            }
        }
    }

    private val kernel = FloatArray((PHASES + 1) * TAPS * 2)
    private var kernelCutoff = 0.0
    private var lastCutoff = 0.0

    /** Windowed sinc. */
    private fun weight(x: Double, cutoff: Double): Double {
        val window = 0.5 + 0.5 * cos(PI * x / TAPS)
        val angle = PI * x * cutoff
        return (if (angle == 0.0) 1.0 else sin(angle) / angle) * cutoff * window
    }

    /** Decodes until sample [last] is available or the file ends. */
    private fun load(last: Long) {
        val deadline = System.nanoTime() + 10_000_000_000L
        while (!outputDone && (base < 0 || base + count <= last)) {
            check(System.nanoTime() < deadline) { "The audio decoder stopped responding" }
            if (!inputDone) feed()
            val index = codec.dequeueOutputBuffer(info, 2_000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) readFormat(codec.outputFormat)
            if (index < 0) continue
            if (info.size > 0) append(codec.getOutputBuffer(index)!!, last)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                outputDone = true
                // The rest of the sound is still in the cleaner.
                if (base >= 0) cleaner?.let { for (i in 0 until NoiseCleaner.DELAY) clean(it, 0f, 0f) }
            }
            codec.releaseOutputBuffer(index, false)
        }
    }

    private fun append(buffer: ByteBuffer, last: Long) {
        buffer.order(ByteOrder.nativeOrder())
        buffer.position(info.offset).limit(info.offset + info.size)
        val frames = info.size / channels / if (isFloat) 4 else 2
        if (base < 0) base = Math.round(info.presentationTimeUs * rate / 1e6)
        // Drop what has already been played.
        val drop = (last - 4L * TAPS - rate / 2 - base).coerceIn(0L, count.toLong()).toInt()
        if (drop > rate) {
            data.copyInto(data, 0, drop * 2, count * 2)
            base += drop
            count -= drop
        }
        if (data.size < (count + frames) * 2) data = data.copyOf((count + frames) * 4)
        for (frame in 0 until frames) {
            fun side(side: Int): Float {
                val i = frame * channels + minOf(side, channels - 1)
                return if (isFloat) buffer.getFloat(info.offset + i * 4)
                else buffer.getShort(info.offset + i * 2) / 32768f
            }
            cleaner?.let { clean(it, side(0), side(1)) } ?: put(side(0), side(1))
        }
    }

    private fun clean(cleaner: NoiseCleaner, left: Float, right: Float) {
        // The same for all samples that are cleaned together.
        if (taken % NoiseProfile.HOP == 0L) strength = cleaning((base + taken) / rate.toDouble())
        taken++
        cleaner.add(left, right, strength, putter)
    }

    private val putter = ::put

    private var strength = 0f

    private fun put(left: Float, right: Float) {
        if (data.size < (count + 1) * 2) data = data.copyOf((count + 1) * 4)
        data[count * 2] = left
        data[count * 2 + 1] = right
        count++
    }

    private fun feed() {
        val index = codec.dequeueInputBuffer(0)
        if (index < 0) return
        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
        if (size < 0) {
            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputDone = true
        } else {
            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
            extractor.advance()
        }
    }

    override fun close() {
        codec.release()
        extractor.release()
    }

    private companion object {
        const val TAPS = 16
        const val PHASES = 512
    }
}
