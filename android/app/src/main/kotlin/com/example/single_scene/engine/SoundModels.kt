package com.example.single_scene.engine

import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.CancellationException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Changes how many samples a second a sound has. */
class Resampler(from: Int, to: Int) {
    private val shared = generateSequence(from to to) { (a, b) -> b to a % b }.first { it.second == 0 }.first
    private val up = to / shared
    private val down = from / shared
    private val stretch = max(1.0, down.toDouble() / up)
    private val reach = ceil(24 * stretch).toInt()

    /** What the samples around count, for each place that a new sample can have between two old ones. */
    private val weights = Array(up) { phase ->
        val off = phase.toDouble() / up
        val all = FloatArray(reach * 2) {
            val x = (it - reach + 1 - off) / stretch
            val window = 0.5 + 0.5 * cos(PI * (it - reach + 1 - off) / reach)
            // A little lower than the highest possible note, which would fold back.
            val y = PI * x * 0.95
            (if (abs(y) < 1e-9) 1.0 else sin(y) / y).toFloat() * window.toFloat()
        }
        val sum = all.sum()
        FloatArray(all.size) { all[it] / sum }
    }

    fun convert(samples: FloatArray, count: Int) = FloatArray(count) { i ->
        val place = i.toLong() * down
        val first = (place / up).toInt() - reach + 1
        val weight = weights[(place % up).toInt()]
        var sum = 0f
        for (k in max(0, -first) until min(weight.size, samples.size - first)) sum += samples[first + k] * weight[k]
        sum
    }
}

/**
 * Makes some notes of a stereo sound quieter, at each moment others. A model that only knows
 * low quality or one channel decides how much, and the original sound keeps its quality.
 */
class NoteFilter(private val window: FloatArray, private val hop: Int) {
    private val fft = Fft(SIZE)
    private val re = FloatArray(SIZE)
    private val im = FloatArray(SIZE)

    /** [gainsAt] fills an amount for each of [NOTES] at a moment, in samples of [stereo]. */
    fun apply(stereo: FloatArray, gainsAt: (Double, FloatArray) -> Unit): FloatArray {
        val count = stereo.size / 2
        val out = FloatArray(stereo.size)
        val weight = FloatArray(count)
        val gains = FloatArray(NOTES)
        val lead = (SIZE - window.size) / 2
        var start = -window.size + hop
        while (start < count) {
            re.fill(0f)
            im.fill(0f)
            for (i in window.indices) {
                val at = start + i
                if (at < 0 || at >= count) continue
                re[lead + i] = stereo[at * 2] * window[i]
                im[lead + i] = stereo[at * 2 + 1] * window[i]
                weight[at] += window[i]
            }
            fft.transform(re, im)
            gainsAt(start + window.size / 2.0, gains)
            // Both channels at once: the same real gain on both halves keeps them apart.
            for (k in 0 until SIZE) {
                val g = gains[if (k <= SIZE / 2) k else SIZE - k] / SIZE
                re[k] *= g
                im[k] *= g
            }
            fft.transform(re, im, inverse = true)
            for (i in 0 until SIZE) {
                val at = start - lead + i
                if (at < 0 || at >= count) continue
                out[at * 2] += re[i]
                out[at * 2 + 1] += im[i]
            }
            start += hop
        }
        for (i in 0 until count) {
            val w = max(weight[i], 1e-3f)
            out[i * 2] /= w
            out[i * 2 + 1] /= w
        }
        return out
    }

    companion object {
        const val SIZE = 2048
        const val NOTES = SIZE / 2 + 1

        fun hann(size: Int) = FloatArray(size) { (0.5 - 0.5 * cos(2 * PI * it / size)).toFloat() }
        fun hamming(size: Int) = FloatArray(size) { (0.54 - 0.46 * cos(2 * PI * it / size)).toFloat() }
    }
}

/** The sound of a part of a file, given out in pieces that overlap. */
private class SoundPieces(path: String, fromUs: Long, untilUs: Long, val length: Int, val overlap: Int) : AutoCloseable {
    private val mixer = AudioMixer(
        Scene(16, 16, 30, 1, emptyList(), listOf(SceneClip(path, 0, untilUs - fromUs, sourceInUs = fromUs))),
    )
    val count = mixer.sampleCount
    val pieces = max(1, ceil((count - overlap).toDouble() / (length - overlap)).toInt())
    private var given = 0L
    private var last = FloatArray(0)

    /** The next piece in stereo, with silence after the end. */
    fun next(): FloatArray {
        val piece = FloatArray(length * 2)
        val kept = min(last.size, overlap * 2)
        last.copyInto(piece, 0, last.size - kept, last.size)
        val room = min((length - kept / 2).toLong(), count - given).toInt()
        if (room > 0) {
            val fresh = FloatArray(room * 2)
            mixer.mix(given, fresh)
            fresh.copyInto(piece, kept)
            given += room
        }
        last = piece
        return piece
    }

    override fun close() = mixer.close()
}

/** Puts pieces that overlap together again, each fading into the next. */
private class Joiner(private val length: Int, private val overlap: Int, private val count: Long, private val out: SoundWriter) {
    private var tail = FloatArray(0)
    private var written = 0L

    fun add(piece: FloatArray, isLast: Boolean) {
        for (i in 0 until tail.size / 2) {
            val part = (i + 0.5f) / (tail.size / 2)
            for (c in 0..1) piece[i * 2 + c] = piece[i * 2 + c] * part + tail[i * 2 + c] * (1 - part)
        }
        val until = if (isLast) length else length - overlap
        val ready = min(until.toLong(), count - written).toInt()
        if (ready > 0) out.write(piece.copyOf(ready * 2))
        written += maxOf(ready, 0)
        tail = if (isLast) FloatArray(0) else piece.copyOfRange(until * 2, length * 2)
    }
}

/**
 * Leaves only speech, with CMGAN. The model hears one channel with notes up to 8 kHz, and tells
 * for each moment how much of each note is speech.
 */
object SpeechCleaner {
    private const val RATE = 16_000
    private const val SAMPLES = 2 * RATE
    private const val WINDOW = 400
    private const val HOP = 100
    private const val FRAMES = SAMPLES / HOP + 1
    private const val BANDS = WINDOW / 2 + 1
    private const val LENGTH = SAMPLES * 3
    private const val OVERLAP = LENGTH / 8

    /** Writes the sound of a part of [path] to [target]. */
    fun clean(model: File, path: String, fromUs: Long, untilUs: Long, target: String, onProgress: (Float) -> Boolean) {
        val lower = Resampler(AudioMixer.RATE, RATE)
        val filter = NoteFilter(NoteFilter.hamming(WINDOW * 3), HOP * 3)
        GpuModel(model).use { speech ->
            SoundPieces(path, fromUs, untilUs, LENGTH, OVERLAP).use { sound ->
                SoundWriter(target).use { out ->
                    val joiner = Joiner(LENGTH, OVERLAP, sound.count, out)
                    for (i in 0 until sound.pieces) {
                        if (!onProgress(i.toFloat() / sound.pieces)) throw CancellationException("Cancelled")
                        val piece = sound.next()
                        val gains = gains(speech, lower.convert(FloatArray(LENGTH) { (piece[it * 2] + piece[it * 2 + 1]) / 2 }, SAMPLES))
                        val cleaned = if (gains == null) piece else filter.apply(piece) { at, amounts ->
                            val frame = Math.round(at / (HOP * 3)).toInt().coerceIn(0, FRAMES - 1) * BANDS
                            // Higher notes come and go with the highest that the model hears.
                            var top = 0f
                            for (k in 150 until 200) top += gains[frame + k] / 50
                            for (k in amounts.indices) {
                                val band = k * (AudioMixer.RATE.toFloat() / NoteFilter.SIZE) / (RATE / WINDOW)
                                val low = band.toInt()
                                amounts[k] = if (low >= BANDS - 1) top else {
                                    gains[frame + low] + (gains[frame + low + 1] - gains[frame + low]) * (band - low)
                                }
                            }
                        }
                        joiner.add(cleaned, i == sound.pieces - 1)
                    }
                    out.finish()
                }
            }
        }
    }

    private val hamming = NoteFilter.hamming(WINDOW)
    private val cosines = FloatArray(WINDOW) { cos(2 * PI * it / WINDOW).toFloat() }
    private val sines = FloatArray(WINDOW) { sin(2 * PI * it / WINDOW).toFloat() }

    /** How much of each note is speech, for each frame. Null for silence. */
    private fun gains(model: GpuModel, sound: FloatArray): FloatArray? {
        val power = sound.sumOf { (it * it).toDouble() } / SAMPLES
        if (power < 1e-9) return null
        val louder = (1 / sqrt(power)).toFloat()
        // Mirrored at both ends, so that the first and last frames are whole.
        val half = WINDOW / 2
        val heard = FloatArray(SAMPLES + WINDOW) {
            val at = it - half
            sound[if (at < 0) -at else if (at >= SAMPLES) 2 * SAMPLES - 2 - at else at] * louder
        }
        val (a, b) = model.runAll(heard)
        return FloatArray(FRAMES * BANDS) {
            val frame = it / BANDS
            val band = it % BANDS
            var re = 0f
            var im = 0f
            var turn = 0
            for (n in 0 until WINDOW) {
                val v = heard[frame * HOP + n] * hamming[n]
                re += v * cosines[turn]
                im += v * sines[turn]
                turn += band
                if (turn >= WINDOW) turn -= WINDOW
            }
            // The model's answer is the strength to the power of 0.3.
            val made = max(a[it] * a[it] + b[it] * b[it], 1e-12f).pow(1 / 0.6f)
            (made / (sqrt(re * re + im * im) + 1e-6f)).coerceIn(0f, 1f)
        }
    }
}

/**
 * Splits a sound into speech, music and other sounds, with the three TIGER models. Together they
 * are the original again.
 */
object SoundSplitter {
    private const val RATE = 44_100
    private const val FRAMES = 1040
    private const val HOP = 512
    private const val WINDOW = 2048
    private const val BANDS = WINDOW / 2 + 1
    private const val SAMPLES = (FRAMES - 1) * HOP
    private const val LENGTH = 576_000 // 12 s, of the 12.06 s that the model hears.
    private const val OVERLAP = AudioMixer.RATE

    /** The files, and which of a model's three answers is the one it is best at. */
    private val MODELS = listOf("speech.tflite" to 2, "music.tflite" to 0, "effects.tflite" to 1)

    /** [targets] are for speech, music and other sounds, in this order. */
    fun split(folder: File, path: String, fromUs: Long, untilUs: Long, targets: List<String>, onProgress: (Float) -> Boolean) {
        require(targets.size == MODELS.size)
        val notes = File("${targets[0]}.notes")
        fun report(part: Float) {
            if (!onProgress(part)) throw CancellationException("Cancelled")
        }
        try {
            RandomAccessFile(notes, "rw").use { store ->
                // One model after the other, because together they need much memory.
                for ((m, model) in MODELS.withIndex()) {
                    report(m * 0.3f)
                    GpuModel(File(folder, model.first)).use { listener ->
                        val lower = Resampler(AudioMixer.RATE, RATE)
                        SoundPieces(path, fromUs, untilUs, LENGTH, OVERLAP).use { sound ->
                            for (i in 0 until sound.pieces) {
                                report((m + (i + 0.2f) / sound.pieces) * 0.3f)
                                val piece = sound.next()
                                val heard = lower.convert(FloatArray(LENGTH) { (piece[it * 2] + piece[it * 2 + 1]) / 2 }, SAMPLES)
                                store.write(strengths(listener, heard, model.second))
                            }
                        }
                    }
                }
                val writers = targets.map { SoundWriter(it) }
                try {
                    mix(path, fromUs, untilUs, store, writers) { report(0.9f + it * 0.1f) }
                    writers.forEach { it.finish() }
                } finally {
                    writers.forEach { it.close() }
                }
            }
        } finally {
            notes.delete()
        }
    }

    private fun mix(
        path: String, fromUs: Long, untilUs: Long, store: RandomAccessFile, writers: List<SoundWriter>, report: (Float) -> Unit,
    ) = SoundPieces(path, fromUs, untilUs, LENGTH, OVERLAP).use { sound ->
        val filter = NoteFilter(NoteFilter.hann(WINDOW), HOP)
        val joiners = writers.map { Joiner(LENGTH, OVERLAP, sound.count, it) }
        val size = FRAMES * BANDS
        for (i in 0 until sound.pieces) {
            report(i.toFloat() / sound.pieces)
            val piece = sound.next()
            val strengths = List(MODELS.size) { m ->
                ByteArray(size).also {
                    store.seek((m.toLong() * sound.pieces + i) * size)
                    store.readFully(it)
                }
            }
            for ((m, joiner) in joiners.withIndex()) {
                val part = filter.apply(piece) { at, gains ->
                    val frame = (at / AudioMixer.RATE * RATE / HOP).coerceIn(0.0, FRAMES - 1.001)
                    val before = floor(frame).toInt()
                    val away = (frame - before).toFloat()
                    fun share(time: Int, band: Int): Float {
                        val place = band * FRAMES + time
                        var sum = 0f
                        for (s in strengths) sum += POWERS[s[place].toInt() and 255]
                        return POWERS[strengths[m][place].toInt() and 255] / sum
                    }
                    for (k in gains.indices) {
                        val band = (k * AudioMixer.RATE.toFloat() / RATE).coerceAtMost(BANDS - 1f)
                        val low = min(band.toInt(), BANDS - 2)
                        val up = band - low
                        gains[k] = (share(before, low) * (1 - up) + share(before, low + 1) * up) * (1 - away) +
                            (share(before + 1, low) * (1 - up) + share(before + 1, low + 1) * up) * away
                    }
                }
                joiner.add(part, i == sound.pieces - 1)
            }
        }
    }

    /** How strong each note is in the wanted answer, in steps of half a decibel. */
    private fun strengths(model: GpuModel, sound: FloatArray, answer: Int): ByteArray {
        val size = FRAMES * BANDS
        if (sound.all { abs(it) < 1e-5f }) return ByteArray(size)
        val half = WINDOW / 2
        val (a, b) = model.runAll(
            FloatArray(SAMPLES + WINDOW) {
                val at = it - half
                sound[if (at < 0) -at else if (at >= SAMPLES) 2 * SAMPLES - 2 - at else at]
            },
        )
        return ByteArray(size) {
            val i = answer * size + it
            val power = a[i] * a[i] + b[i] * b[i]
            ((10 * log10(max(power, 1e-9f)) + 90) * 2 + 0.5f).toInt().coerceIn(0, 255).toByte()
        }
    }

    private val POWERS = FloatArray(256) { 10f.pow((it / 2f - 90) / 10) }
}
