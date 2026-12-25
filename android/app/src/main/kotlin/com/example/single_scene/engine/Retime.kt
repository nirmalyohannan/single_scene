package com.example.single_scene.engine

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln

/**
 * Speed that changes along a clip's footage. The same formulas as retime.dart,
 * with times in microseconds.
 */
class Retime(private val times: DoubleArray, private val speeds: DoubleArray) {
    fun speedAt(at: Double): Double {
        if (at <= times[0]) return speeds[0]
        for (i in 1 until times.size) {
            if (at >= times[i]) continue
            return speeds[i - 1] + (speeds[i] - speeds[i - 1]) * (at - times[i - 1]) / (times[i] - times[i - 1])
        }
        return speeds.last()
    }

    /** Where the footage is after playing for [time] from [from]. Negative goes back. */
    fun advance(from: Double, time: Double): Double {
        val way = if (time < 0) -1 else 1
        var left = abs(time)
        var at = from
        for (i in if (way > 0) times.indices else times.indices.reversed()) {
            val edge = times[i]
            if ((edge - at) * way <= 0) continue
            val length = abs(edge - at)
            val v = speedAt(at)
            val k = (speeds[i] - v) / length
            val needed = if (abs(speeds[i] - v) < 1e-9) length / v else ln(speeds[i] / v) / k
            if (needed >= left) {
                return at + way * if (abs(k * left) < 1e-9) v * left else v * (exp(k * left) - 1) / k
            }
            left -= needed
            at = edge
        }
        return at + way * speedAt(at) * left
    }

    companion object {
        /** Reads a list of [time, speed], or null if it is empty. */
        fun from(list: List<*>): Retime? {
            if (list.isEmpty()) return null
            fun column(i: Int) = DoubleArray(list.size) { ((list[it] as List<*>)[i] as Number).toDouble() }
            return Retime(column(0), column(1))
        }
    }
}
