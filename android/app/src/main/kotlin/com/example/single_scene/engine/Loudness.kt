package com.example.single_scene.engine

import kotlin.math.PI
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.tan

/** A filter with two poles and two zeros. */
class Biquad(private val b0: Double, private val b1: Double, private val b2: Double, private val a1: Double, private val a2: Double) {
    private var x1 = 0.0
    private var x2 = 0.0
    private var y1 = 0.0
    private var y2 = 0.0

    fun next(x: Double): Double {
        val y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        // Numbers this small would only make the processor slow.
        y1 = if (y < 1e-20 && y > -1e-20) 0.0 else y
        return y
    }

    companion object {
        fun lowPass(hertz: Double, rate: Int, q: Double = 0.7071): Biquad {
            val k = tan(PI * hertz / rate)
            val a0 = 1 + k / q + k * k
            return Biquad(k * k / a0, 2 * k * k / a0, k * k / a0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        }

        fun highPass(hertz: Double, rate: Int, q: Double = 0.7071): Biquad {
            val k = tan(PI * hertz / rate)
            val a0 = 1 + k / q + k * k
            return Biquad(1 / a0, -2 / a0, 1 / a0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        }

        /** The first filter of ITU-R BS.1770: a head makes high notes louder. */
        fun head(rate: Int): Biquad {
            val k = tan(PI * 1681.974450955533 / rate)
            val q = 0.7071752369554196
            val high = 10.0.pow(3.999843853973347 / 20)
            val middle = high.pow(0.4996667741545416)
            val a0 = 1 + k / q + k * k
            return Biquad(
                (high + middle * k / q + k * k) / a0, 2 * (k * k - high) / a0, (high - middle * k / q + k * k) / a0,
                2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0,
            )
        }

        /** The second filter of ITU-R BS.1770: ears hear low notes less. */
        fun ear(rate: Int): Biquad {
            val k = tan(PI * 38.13547087602444 / rate)
            val q = 0.5003270373238773
            val a0 = 1 + k / q + k * k
            return Biquad(1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        }
    }
}

/** How loud a sound seems, in LUFS, as defined by ITU-R BS.1770-4. */
object Loudness {
    /** Null if it is silent. Mono counts on both sides, as it is played. */
    fun measure(path: String, fromUs: Long = 0, untilUs: Long = Long.MAX_VALUE): Double? {
        val tenths = ArrayList<Double>()
        var filters = emptyList<Biquad>()
        var sum = 0.0
        var count = 0
        readSound(path, fromUs, untilUs) { block ->
            val sides = minOf(2, block.channels)
            if (filters.isEmpty()) {
                filters = (0 until sides).flatMap { listOf(Biquad.head(block.rate), Biquad.ear(block.rate)) }
            }
            for (i in 0 until block.frames) {
                for (side in 0 until sides) {
                    val x = block.samples[i * block.channels + side].toDouble()
                    val y = filters[side * 2 + 1].next(filters[side * 2].next(x))
                    sum += y * y * if (sides == 1) 2 else 1
                }
                if (++count == block.rate / 10) {
                    tenths += sum / count
                    sum = 0.0
                    count = 0
                }
            }
        }
        // Short sounds have no whole block of 0.4 s.
        if (tenths.isEmpty() && count > 0) tenths += sum / count
        val blocks = if (tenths.size < 4) listOf(tenths.average()) else tenths.windowed(4) { it.average() }
        fun lufs(power: Double) = -0.691 + 10 * log10(power)
        val heard = blocks.filter { it > 0 && lufs(it) > -70 }
        if (heard.isEmpty()) return null
        val gate = lufs(heard.average()) - 10
        return lufs(heard.filter { lufs(it) > gate }.average())
    }
}
