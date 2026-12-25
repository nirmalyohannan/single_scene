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
import kotlin.math.sin

/** Mixes a scene's sound as 48 kHz stereo floats. */
class AudioMixer(private val scene: Scene) : AutoCloseable {
    val sampleCount: Long = scene.durationUs * RATE / Scene.US
    private val open = HashMap<SceneClip, AudioReader>()

    /** Fills [out] with interleaved samples starting at [first]. Call in order. */
    fun mix(first: Long, out: FloatArray) {
        out.fill(0f)
        val frames = out.size / 2
        for (clip in scene.audioClips) {
            val clipStart = clip.startUs * RATE / Scene.US
            val clipEnd = (clip.startUs + clip.durationUs) * RATE / Scene.US
            if (clipEnd <= first) {
                open.remove(clip)?.close()
                continue
            }
            if (clipStart >= first + frames) continue
            val reader = open.getOrPut(clip) { AudioReader(clip.path, clip.sourceInUs) }
            val from = maxOf(first, clipStart)
            val to = minOf(first + frames, clipEnd)
            val fadeIn = clip.fadeInUs * RATE / Scene.US
            val fadeOut = clip.fadeOutUs * RATE / Scene.US
            var volume = 0f
            for (sample in from until to) {
                val position = clip.sourceInUs / 1e6 + (sample - clipStart) * clip.speed / RATE
                // Often enough to be smooth, but not for every sample.
                if (sample == from || clip.volume.moves && sample % 16 == 0L) {
                    volume = clip.volume.at((position * 1e6).toLong()).toFloat()
                }
                // A very short fade at each cut prevents clicks.
                val edge = minOf(sample - clipStart, clipEnd - 1 - sample)
                var gain = volume * minOf(1f, (edge + 1f) / FADE_SAMPLES)
                if (sample - clipStart < fadeIn) gain *= (sample - clipStart).toFloat() / fadeIn
                if (clipEnd - sample < fadeOut) gain *= (clipEnd - sample).toFloat() / fadeOut
                val at = ((sample - first) * 2).toInt()
                out[at] += reader.sample(position, 0, clip.speed) * gain
                out[at + 1] += reader.sample(position, 1, clip.speed) * gain
            }
        }
        for (i in out.indices) out[i] = out[i].coerceIn(-1f, 1f)
    }

    override fun close() {
        open.values.forEach { it.close() }
        open.clear()
    }

    companion object {
        const val RATE = 48_000
        private const val FADE_SAMPLES = 96f
    }
}

/** Reads one file's sound at any position, moving forward. */
private class AudioReader(path: String, startUs: Long) : AutoCloseable {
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

    init {
        extractor.setDataSource(path)
        val track = (0 until extractor.trackCount).first {
            extractor.getTrackFormat(it).mime.startsWith("audio/")
        }
        extractor.selectTrack(track)
        // Start early so the decoder has settled by the first sample we need.
        extractor.seekTo(maxOf(0, startUs - 100_000), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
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

    /** Reads with a windowed sinc filter, which keeps high notes clean. */
    fun sample(seconds: Double, channel: Int, speed: Double): Float {
        var position = seconds * rate
        load((position + TAPS).toLong())
        position = seconds * rate // The decoder may have corrected the rate.
        val middle = floor(position)
        val offset = position - middle
        if (offset < 1e-6) return at(middle.toLong(), channel)
        // Remove frequencies the output cannot hold.
        val cutoff = minOf(1.0, AudioMixer.RATE / (rate * speed))
        var sum = 0.0
        for (i in -TAPS + 1..TAPS) {
            val x = i - offset
            val window = 0.5 + 0.5 * cos(PI * x / TAPS)
            val angle = PI * x * cutoff
            val sinc = if (angle == 0.0) 1.0 else sin(angle) / angle
            sum += at(middle.toLong() + i, channel) * sinc * cutoff * window
        }
        return sum.toFloat()
    }

    private fun at(index: Long, channel: Int): Float {
        val i = index - base
        return if (base < 0 || i < 0 || i >= count) 0f else data[(i * 2 + channel).toInt()]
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
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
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
            for (side in 0..1) {
                val i = frame * channels + minOf(side, channels - 1)
                data[(count + frame) * 2 + side] =
                    if (isFloat) buffer.getFloat(info.offset + i * 4)
                    else buffer.getShort(info.offset + i * 2) / 32768f
            }
        }
        count += frames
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
    }
}
