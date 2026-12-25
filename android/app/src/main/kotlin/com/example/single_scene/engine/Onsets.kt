package com.example.single_scene.engine

import kotlin.math.PI
import kotlin.math.ln
import kotlin.math.max

/**
 * How strongly new sounds start in each hundredth of a second, for finding
 * the beat. Low, middle and high notes count separately, so a drum is noticed
 * while others play on.
 */
object Onsets {
    private const val PER_SECOND = 100
    private const val BANDS = 3

    fun measure(path: String): FloatArray {
        var energy = FloatArray(BANDS * 1024)
        var count = 0
        // Two one-pole low passes each at 150 Hz and at 2.5 kHz.
        val state = FloatArray(4)
        readSound(path) { block ->
            val low = (2 * PI * 150 / block.rate).toFloat().coerceAtMost(1f)
            val high = (2 * PI * 2_500 / block.rate).toFloat().coerceAtMost(1f)
            for (frame in 0 until block.frames) {
                var x = 0f
                for (c in 0 until block.channels) x += block.samples[frame * block.channels + c]
                x /= block.channels
                state[0] += low * (x - state[0])
                state[1] += low * (state[0] - state[1])
                state[2] += high * (x - state[2])
                state[3] += high * (state[2] - state[3])
                val at = ((block.first + frame) * PER_SECOND / block.rate).toInt()
                if (at < 0) continue
                if ((at + 1) * BANDS > energy.size) energy = energy.copyOf(max((at + 1) * BANDS, energy.size * 2))
                val middle = state[3] - state[1]
                val top = x - state[3]
                energy[at * BANDS] += state[1] * state[1]
                energy[at * BANDS + 1] += middle * middle
                energy[at * BANDS + 2] += top * top
                count = max(count, at + 1)
            }
        }
        fun level(at: Int, band: Int): Float {
            // Low notes are longer than a hundredth of a second.
            val from = max(0, at - if (band == 0) 2 else 1)
            var sum = 0f
            for (i in from..at) sum += energy[i * BANDS + band]
            return ln(1f + sum)
        }
        return FloatArray(count) { at ->
            // Before the start it is silent, so music that starts at once counts.
            (0 until BANDS).sumOf { max(0f, level(at, it) - level(at - 2, it)).toDouble() }.toFloat()
        }
    }
}
