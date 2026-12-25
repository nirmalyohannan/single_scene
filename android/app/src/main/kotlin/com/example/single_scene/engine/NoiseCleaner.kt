package com.example.single_scene.engine

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.sin

/**
 * The steady noise of a recording, such as wind, a fan or hiss: its power at
 * each frequency, taken from the quietest moments.
 */
class NoiseProfile(val power: FloatArray) {
    companion object {
        const val SIZE = 1024
        const val HOP = SIZE / 4
        val WINDOW = FloatArray(SIZE) { sin(PI * (it + 0.5) / SIZE).toFloat() }

        private const val STEPS_PER_BLOCK = 16
        private const val LONGEST_US = 300_000_000L

        /** Kept next to the media, because listening to all of it takes a while. */
        fun of(path: String): NoiseProfile {
            val saved = File("$path.noise")
            if (saved.length() == (SIZE / 2 + 1) * 4L) {
                DataInputStream(saved.inputStream().buffered()).use { input ->
                    return NoiseProfile(FloatArray(SIZE / 2 + 1) { input.readFloat() })
                }
            }
            val profile = measure(path)
            val next = File("$path.noise.new")
            DataOutputStream(next.outputStream().buffered()).use { out -> profile.power.forEach(out::writeFloat) }
            next.renameTo(saved)
            return profile
        }

        fun measure(path: String): NoiseProfile {
            val fft = Fft(SIZE)
            val re = FloatArray(SIZE)
            val im = FloatArray(SIZE)
            val left = FloatArray(SIZE)
            val right = FloatArray(SIZE)
            var filled = 0
            var steps = 0
            var sum = FloatArray(SIZE / 2 + 1)
            val blocks = ArrayList<FloatArray>()
            readSound(path, untilUs = LONGEST_US) { block ->
                for (i in 0 until block.frames) {
                    left[filled] = block.samples[i * block.channels]
                    right[filled] = block.samples[i * block.channels + minOf(1, block.channels - 1)]
                    if (++filled < SIZE) continue
                    for (k in 0 until SIZE) {
                        re[k] = left[k] * WINDOW[k]
                        im[k] = right[k] * WINDOW[k]
                    }
                    fft.transform(re, im)
                    for (k in sum.indices) sum[k] += powerAt(re, im, k) / STEPS_PER_BLOCK
                    if (++steps == STEPS_PER_BLOCK) {
                        // Digital silence says nothing about the noise.
                        if (sum.sum() > 1e-3f) blocks += sum
                        sum = FloatArray(SIZE / 2 + 1)
                        steps = 0
                    }
                    left.copyInto(left, 0, HOP, SIZE)
                    right.copyInto(right, 0, HOP, SIZE)
                    filled = SIZE - HOP
                }
            }
            return NoiseProfile(
                FloatArray(SIZE / 2 + 1) { k ->
                    if (blocks.isEmpty()) return@FloatArray 0f
                    val levels = FloatArray(blocks.size) { blocks[it][k] }.apply { sort() }
                    // The quietest tenth is a little below the usual level.
                    1.4f * levels[levels.size / 10]
                },
            )
        }

        /** Of both sides, which are the real and imaginary parts of one signal. */
        fun powerAt(re: FloatArray, im: FloatArray, k: Int): Float {
            val other = (SIZE - k) % SIZE
            return (re[k] * re[k] + im[k] * im[k] + re[other] * re[other] + im[other] * im[other]) / 2
        }
    }
}

/**
 * Turns down the frequencies that hold little more than noise, following
 * Ephraim and Malah (1984), which avoids the chirping of simpler methods.
 * Takes and gives stereo samples in order.
 */
class NoiseCleaner(private val noise: NoiseProfile) {
    private val fft = Fft(SIZE)
    private val re = FloatArray(SIZE)
    private val im = FloatArray(SIZE)
    private val left = FloatArray(SIZE)
    private val right = FloatArray(SIZE)
    private val outLeft = FloatArray(SIZE)
    private val outRight = FloatArray(SIZE)
    private val cleaned = FloatArray(SIZE / 2 + 1)
    private val gains = FloatArray(SIZE / 2 + 1)

    // Begins with silence, so that the first samples are complete.
    private var filled = SIZE - HOP
    private var skip = SIZE - HOP

    /** Gives finished samples to [out] once enough of them are known. */
    fun add(l: Float, r: Float, strength: Float, out: (Float, Float) -> Unit) {
        left[filled] = l
        right[filled] = r
        if (++filled < SIZE) return
        clean(strength)
        for (i in 0 until HOP) if (skip > 0) skip-- else out(outLeft[i], outRight[i])
        for ((data, isInput) in listOf(left to true, right to true, outLeft to false, outRight to false)) {
            data.copyInto(data, 0, HOP, SIZE)
            if (!isInput) data.fill(0f, SIZE - HOP, SIZE)
        }
        filled = SIZE - HOP
    }

    private fun clean(strength: Float) {
        val window = NoiseProfile.WINDOW
        for (i in 0 until SIZE) {
            re[i] = left[i] * window[i]
            im[i] = right[i] * window[i]
        }
        fft.transform(re, im)
        for (k in gains.indices) {
            val power = NoiseProfile.powerAt(re, im, k)
            val level = max(noise.power[k], 1e-12f)
            // How far the sound is above the noise, mostly as it was just before.
            val now = max(0f, power / level - 1)
            val above = 0.96f * cleaned[k] / level + 0.04f * now
            val wanted = max(FLOOR, above / (1 + above))
            cleaned[k] = wanted * wanted * power
            gains[k] = 1 - strength * (1 - wanted)
        }
        for (k in 0 until SIZE) {
            // Half the windows' sum, and the transform's own factor.
            val gain = gains[if (k <= SIZE / 2) k else SIZE - k] / (2 * SIZE)
            re[k] *= gain
            im[k] *= gain
        }
        fft.transform(re, im, inverse = true)
        for (i in 0 until SIZE) {
            outLeft[i] += re[i] * window[i]
            outRight[i] += im[i] * window[i]
        }
    }

    companion object {
        private const val SIZE = NoiseProfile.SIZE
        private const val HOP = NoiseProfile.HOP

        /** Some noise stays, because complete silence between words sounds broken. */
        private const val FLOOR = 0.05f

        /** How many samples behind its input the output can be. */
        const val DELAY = SIZE
    }
}
