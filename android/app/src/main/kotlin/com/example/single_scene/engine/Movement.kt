package com.example.single_scene.engine

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/** A 3 × 3 matrix by rows, for places on a plane that is seen from another side. */
typealias Plane = DoubleArray

internal fun plane() = doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)

/** First [b], then [a]. */
internal fun times(a: Plane, b: Plane): Plane =
    DoubleArray(9) { i -> (0..2).sumOf { a[i / 3 * 3 + it] * b[it * 3 + i % 3] } }.also { m ->
        val w = m[8]
        for (i in m.indices) m[i] /= w
    }

internal fun inverse(m: Plane): Plane {
    fun part(a: Int, b: Int, c: Int, d: Int) = m[a] * m[d] - m[b] * m[c]
    val r = doubleArrayOf(
        part(4, 5, 7, 8), part(2, 1, 8, 7), part(1, 2, 4, 5),
        part(5, 3, 8, 6), part(0, 2, 6, 8), part(2, 0, 5, 3),
        part(3, 4, 6, 7), part(1, 0, 7, 6), part(0, 1, 3, 4),
    )
    return DoubleArray(9) { r[it] / r[8] }
}

/** A small grey picture, and which places count, at several sizes. */
class Grey(val width: Int, val height: Int, private val light: FloatArray, private val counts: BooleanArray) {
    private val smaller: Grey? by lazy {
        if (max(width, height) <= 48) null else {
            val w = width / 2
            val h = height / 2
            Grey(
                w, h,
                FloatArray(w * h) { i ->
                    val at = i / w * 2 * width + i % w * 2
                    (light[at] + light[at + 1] + light[at + width] + light[at + width + 1]) / 4
                },
                BooleanArray(w * h) { i ->
                    val at = i / w * 2 * width + i % w * 2
                    counts[at] && counts[at + 1] && counts[at + width] && counts[at + width + 1]
                },
            )
        }
    }

    /** How one picture lies on the other. */
    class Fit(
        /** From places in this picture to the same ones in the other. The middle is 0, and the height is 1. */
        val plane: Plane,
        /** How much of what both show is really the same, from 0 to 1. */
        val same: Double,
    )

    /** Finds how the camera moved until [other], starting from a [guess]. */
    fun findIn(other: Grey, guess: Plane): Fit {
        val coarse = smaller?.let { a -> other.smaller?.let { b -> a.findIn(b, guess).plane } } ?: guess
        val size = max(width, height)
        return match(other, coarse, if (size <= 48) 2 else if (size <= 100) 6 else 8)
    }

    /** With 2 [freedoms] it only shifts, with 6 it also turns and scales, with 8 it can tilt. */
    private fun match(other: Grey, start: Plane, freedoms: Int): Fit {
        var plane = start
        var same = 0.0
        var gain = 1.0
        var shift = 0.0
        val n = freedoms + 2
        val step = if (max(width, height) > 200) 3 else 1
        for (round in 0 until ROUNDS) {
            val sums = Array(n) { DoubleArray(n + 1) }
            val j = DoubleArray(n)
            var seen = 0
            var alike = 0
            for (y in 1 until height - 1 step step) for (x in 1 until width - 1 step step) {
                val i = y * width + x
                if (!counts[i]) continue
                val u = (x + 0.5 - width / 2.0) / height
                val v = (y + 0.5) / height - 0.5
                val w = plane[6] * u + plane[7] * v + plane[8]
                val px = (plane[0] * u + plane[1] * v + plane[2]) / w * height + width / 2.0 - 0.5
                val py = ((plane[3] * u + plane[4] * v + plane[5]) / w + 0.5) * height - 0.5
                if (!(px >= 1 && py >= 1 && px < width - 2 && py < height - 2)) continue
                val cx = px.toInt()
                val cy = py.toInt()
                val k = cy * width + cx
                if (!other.counts[k] || !other.counts[k + width + 1]) continue
                val fx = (px - cx).toFloat()
                val fy = (py - cy).toFloat()
                val o = other.light
                val top = o[k] * (1 - fx) + o[k + 1] * fx
                val low = o[k + width] * (1 - fx) + o[k + width + 1] * fx
                val there = top * (1 - fy) + low * fy
                val here = light[i]
                val off = there - (gain * here + shift)
                seen++
                if (abs(off) < ALIKE) alike++
                val weight = if (abs(off) < DOUBT) 1.0 else DOUBT / abs(off)
                // The mean of the slopes in both pictures leads there in fewer rounds.
                val gx = ((light[i + 1] - light[i - 1]) / 2.0 + (o[k + 1] - o[k]) * (1 - fy) + (o[k + width + 1] - o[k + width]) * fy) / 2 * height
                val gy = ((light[i + width] - light[i - width]) / 2.0 + low - top) / 2 * height
                if (freedoms == 2) {
                    j[0] = gx
                    j[1] = gy
                } else {
                    j[0] = gx * u
                    j[1] = gx * v
                    j[2] = gx
                    j[3] = gy * u
                    j[4] = gy * v
                    j[5] = gy
                    if (freedoms == 8) {
                        j[6] = -(gx * u + gy * v) * u
                        j[7] = -(gx * u + gy * v) * v
                    }
                }
                j[freedoms] = -here.toDouble()
                j[freedoms + 1] = -1.0
                for (a in 0 until n) {
                    val wa = weight * j[a]
                    for (b in a until n) sums[a][b] += wa * j[b]
                    sums[a][n] -= wa * off
                }
            }
            same = if (seen < width * height / (step * step) / 10) 0.0 else alike.toDouble() / seen
            if (seen < 100) return Fit(start, 0.0)
            for (a in 0 until n) {
                for (b in 0 until a) sums[a][b] = sums[b][a]
                // Where the picture has nothing to hold on to, it stays.
                sums[a][a] += 1e-6 * seen + sums[a][a] * 1e-6
            }
            val d = solve(sums) ?: return Fit(start, 0.0)
            val change = plane()
            if (freedoms == 2) {
                change[2] = d[0]
                change[5] = d[1]
            } else for (a in 0 until freedoms) change[a] += d[a]
            plane = times(plane, change)
            gain = (gain + d[freedoms]).coerceIn(0.3, 3.0)
            shift = (shift + d[freedoms + 1]).coerceIn(-0.5, 0.5)
            if (plane.any { !it.isFinite() } || abs(plane[2]) > 1.5 || abs(plane[5]) > 1.0) return Fit(start, 0.0)
            if ((0 until freedoms).all { abs(d[it]) < 6e-5 } && round > 0) break
        }
        return Fit(plane, same)
    }

    private fun solve(m: Array<DoubleArray>): DoubleArray? {
        val n = m.size
        for (c in 0 until n) {
            val best = (c until n).maxBy { abs(m[it][c]) }
            if (abs(m[best][c]) < 1e-12) return null
            m[c] = m[best].also { m[best] = m[c] }
            for (r in c + 1 until n) {
                val f = m[r][c] / m[c][c]
                for (k in c..n) m[r][k] -= f * m[c][k]
            }
        }
        val x = DoubleArray(n)
        for (r in n - 1 downTo 0) x[r] = (m[r][n] - (r + 1 until n).sumOf { m[r][it] * x[it] }) / m[r][r]
        return x
    }

    companion object {
        private const val ROUNDS = 12
        private const val DOUBT = 0.02
        private const val ALIKE = 0.05

        /** The size to look for movement at. */
        fun sizeFor(width: Int, height: Int): Pair<Int, Int> {
            val shrink = minOf(1.0, 320.0 / max(width, height))
            // Even at every size down to the smallest one.
            fun fit(n: Int) = max(1, (n * shrink / 8).roundToInt()) * 8
            return fit(width) to fit(height)
        }
    }
}
