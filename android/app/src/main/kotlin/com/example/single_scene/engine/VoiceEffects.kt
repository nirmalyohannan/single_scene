package com.example.single_scene.engine

import kotlin.math.PI
import kotlin.math.sin

/** How strong each sound effect of a clip is at a moment, from 0 to 1. */
class VoiceAmounts(val phone: Float, val robot: Float, val echo: Float, val room: Float)

/** Changes how a clip sounds. One for each clip, because echoes go on. */
class VoiceEffects {
    private val phone = List(2) {
        listOf(
            Biquad.highPass(400.0, RATE), Biquad.highPass(400.0, RATE),
            Biquad.lowPass(3_000.0, RATE), Biquad.lowPass(3_000.0, RATE),
        )
    }
    private val metal = List(2) { Delay(RATE / 100) }
    private val echo = List(2) { Delay(RATE * 3 / 10) }

    // The usual lengths of Schroeder's reverb, a little apart on each side.
    private val combs = List(2) { side -> listOf(1687, 1601, 2053, 2251).map { Comb(it + side * 25) } }
    private val spread = List(2) { side -> listOf(605, 241).map { Delay(it + side * 25) } }

    /** Changes stereo [data] in place. [first] is counted from the clip's start. */
    fun apply(data: FloatArray, from: Int, until: Int, first: Long, amounts: VoiceAmounts) {
        for (i in from until until) {
            val turn = sin(2 * PI * 55 * ((first + i - from) % RATE) / RATE).toFloat()
            for (side in 0..1) {
                var x = data[i * 2 + side]
                val a = amounts
                if (a.phone > 0) {
                    val thin = phone[side].fold(x.toDouble()) { y, filter -> filter.next(y) }.toFloat()
                    // Quieter without its low notes, so it is raised a little.
                    x += a.phone * (1.6f * thin - x)
                }
                if (a.robot > 0) {
                    val ringing = x * turn * 1.4f + 0.55f * metal[side].last
                    metal[side].put(ringing)
                    x += a.robot * (ringing - x)
                }
                if (a.echo > 0) {
                    val late = echo[side].last
                    echo[side].put(x + (0.3f + 0.3f * a.echo) * late)
                    x += 0.7f * a.echo * late
                }
                if (a.room > 0) {
                    var wet = 0f
                    for (comb in combs[side]) wet += comb.next(x)
                    wet *= 0.25f
                    for (delay in spread[side]) {
                        val old = delay.last
                        delay.put(wet + 0.5f * old)
                        wet = old - 0.5f * wet
                    }
                    x += 0.8f * a.room * wet
                }
                data[i * 2 + side] = x
            }
        }
    }

    private class Delay(length: Int) {
        private val data = FloatArray(length)
        private var at = 0
        val last get() = data[at]

        fun put(value: Float) {
            data[at] = if (value < 1e-15f && value > -1e-15f) 0f else value
            if (++at == data.size) at = 0
        }
    }

    /** An echo that loses its high notes each time, as in a real room. */
    private class Comb(length: Int) {
        private val delay = Delay(length)
        private var soft = 0f

        fun next(x: Float): Float {
            val old = delay.last
            soft += 0.7f * (old - soft)
            delay.put(x + 0.82f * soft)
            return old
        }
    }

    companion object {
        private const val RATE = AudioMixer.RATE

        /** Echoes are heard this long after the clip. */
        const val TAIL = RATE * 2L
    }
}
