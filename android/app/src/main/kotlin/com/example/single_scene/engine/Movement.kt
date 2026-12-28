package com.example.single_scene.engine

import java.util.stream.IntStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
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
        /** How the light changed: by how much it was multiplied, and what was added. */
        val gain: Double = 1.0,
        val shift: Double = 0.0,
        /** Like [same], for what is exactly the same. */
        val close: Double = 0.0,
    )

    /**
     * This picture without the parts that moved in another way than [fit] says, or null if
     * everything went the same way.
     */
    fun agreeing(other: Grey, fit: Fit): Grey? {
        val size = max(8, height / 12)
        val across = (width + size - 1) / size
        val sums = DoubleArray(across * ((height + size - 1) / size))
        val seen = IntArray(sums.size)
        for (y in 1 until height - 1 step 2) for (x in 1 until width - 1 step 2) {
            val i = y * width + x
            if (!counts[i]) continue
            val (px, py) = placeIn(fit.plane, x, y) ?: continue
            val k = py.toInt() * width + px.toInt()
            val fx = (px - px.toInt()).toFloat()
            val fy = (py - py.toInt()).toFloat()
            val o = other.light
            val there = (o[k] * (1 - fx) + o[k + 1] * fx) * (1 - fy) + (o[k + width] * (1 - fx) + o[k + width + 1] * fx) * fy
            val block = y / size * across + x / size
            sums[block] += abs(there - fit.gain * light[i] - fit.shift)
            seen[block]++
        }
        val means = DoubleArray(sums.size) { if (seen[it] == 0) 0.0 else sums[it] / seen[it] }
        val usual = means.filterIndexed { i, _ -> seen[i] > 0 }.sorted().let { if (it.isEmpty()) return null else it[it.size / 2] }
        val most = max(0.01, usual * 2.5)
        val wrong = means.count { it > most }
        // If nearly everything is different, this is no use.
        if (wrong == 0 || wrong > means.size * 0.6) return null
        return Grey(width, height, light, BooleanArray(counts.size) { counts[it] && means[it / width / size * across + it % width / size] <= most })
    }

    private fun placeIn(plane: Plane, x: Int, y: Int): Pair<Double, Double>? {
        val u = (x + 0.5 - width / 2.0) / height
        val v = (y + 0.5) / height - 0.5
        val w = plane[6] * u + plane[7] * v + plane[8]
        val px = (plane[0] * u + plane[1] * v + plane[2]) / w * height + width / 2.0 - 0.5
        val py = ((plane[3] * u + plane[4] * v + plane[5]) / w + 0.5) * height - 0.5
        return if (px >= 1 && py >= 1 && px < width - 2 && py < height - 2) px to py else null
    }

    /** Like [findIn], from a [guess] that is nearly right. */
    fun refine(other: Grey, guess: Plane): Fit = match(other, guess, 8, strict = true)

    /** The last bit of [refine], from every place, which leaves less of the noise. */
    fun polish(other: Grey, guess: Plane): Fit = match(other, guess, 8, strict = true, rounds = 2, all = true)

    /** How much of this picture is exactly where [plane] says, from 0 to 1. */
    fun closeAt(other: Grey, plane: Plane) = match(other, plane, 8, rounds = 1).close

    /** From coarse to fine like [findIn], but what does not fit at the [guess] hardly counts from the start. */
    fun findStrictly(other: Grey, guess: Plane): Fit {
        val coarse = smaller?.takeIf { max(it.width, it.height) > 48 }?.let { a -> other.smaller?.let { b -> a.findStrictly(b, guess).plane } } ?: guess
        return match(other, coarse, if (max(width, height) <= 100) 6 else 8, strict = true)
    }

    /**
     * Lets small parts of the picture look for themselves in [other], and returns the movement
     * that most of them agree on. Slower than [findIn], but a large thing with its own movement
     * does not mislead it.
     */
    fun vote(other: Grey): Plane? {
        if (max(width, height) > 100) return smaller!!.vote(other.smaller!!)
        val half = 5
        val reach = max(width, height) / 7
        val found = ArrayList<DoubleArray>()
        for (cy in half + 1 until height - half - 1 step 6) for (cx in half + 1 until width - half - 1 step 6) {
            var mean = 0f
            for (y in -half..half) for (x in -half..half) mean += light[(cy + y) * width + cx + x]
            mean /= (2 * half + 1) * (2 * half + 1)
            var rich = 0f
            for (y in -half..half) for (x in -half..half) rich += (light[(cy + y) * width + cx + x] - mean).let { it * it }
            // An even wall could be anywhere.
            if (rich < 0.02f) continue
            var best = Float.MAX_VALUE
            var bx = 0
            var by = 0
            for (dy in -reach..reach) {
                if (cy + dy - half < 0 || cy + dy + half >= height) continue
                for (dx in -reach..reach) {
                    if (cx + dx - half < 0 || cx + dx + half >= width) continue
                    var there = 0f
                    for (y in -half..half step 2) for (x in -half..half step 2) there += other.light[(cy + dy + y) * width + cx + dx + x]
                    there /= (half + 1) * (half + 1)
                    var sum = 0f
                    var y = -half
                    while (y <= half && sum < best) {
                        for (x in -half..half) {
                            val d = light[(cy + y) * width + cx + x] - mean - other.light[(cy + dy + y) * width + cx + dx + x] + there
                            sum += d * d
                        }
                        y++
                    }
                    if (sum < best) {
                        best = sum
                        bx = dx
                        by = dy
                    }
                }
            }
            if (best < rich * 0.4f) {
                val u = (cx + 0.5 - width / 2.0) / height
                val v = (cy + 0.5) / height - 0.5
                found += doubleArrayOf(u, v, u + bx.toDouble() / height, v + by.toDouble() / height)
            }
        }
        if (found.size < 6) return null
        fun off(m: Plane, p: DoubleArray) = max(abs(m[0] * p[0] + m[1] * p[1] + m[2] - p[2]), abs(m[3] * p[0] + m[4] * p[1] + m[5] - p[3]))
        val near = 0.9 / height
        var most = 0
        var winner: Plane? = null
        for (i in found.indices) for (k in i + 1 until found.size) {
            val p = found[i]
            val q = found[k]
            val x = q[0] - p[0]
            val y = q[1] - p[1]
            val size = x * x + y * y
            if (size < 0.06) continue
            val px = q[2] - p[2]
            val py = q[3] - p[3]
            val a = (x * px + y * py) / size
            val b = (x * py - y * px) / size
            if (abs(a - 1) > 0.25 || abs(b) > 0.25) continue
            val m = doubleArrayOf(a, -b, p[2] - a * p[0] + b * p[1], b, a, p[3] - b * p[0] - a * p[1], 0.0, 0.0, 1.0)
            val votes = found.count { off(m, it) < near }
            if (votes > most) {
                most = votes
                winner = m
            }
        }
        return winner?.takeIf { most >= 6 }
    }

    /** How many places count, from 0 to 1. */
    val known: Double by lazy { counts.count { it }.toDouble() / counts.size }

    /** Finds how the camera moved until [other], starting from a [guess]. */
    fun findIn(other: Grey, guess: Plane): Fit {
        val coarse = smaller?.let { a -> other.smaller?.let { b -> a.findIn(b, guess).plane } } ?: guess
        val size = max(width, height)
        return match(other, coarse, if (size <= 48) 2 else if (size <= 100) 6 else 8)
    }

    /** With 2 [freedoms] it only shifts, with 6 it also turns and scales, with 8 it can tilt. */
    private class Sums(val sums: Array<DoubleArray>, val seen: Int, val alike: Int, val exact: Int)

    /** What the rows from [from] to [to] say about how to improve [plane]. */
    private fun rowsOf(
        other: Grey, plane: Plane, gain: Double, shift: Double, freedoms: Int, strict: Boolean, from: Int, to: Int, step: Int,
    ): Sums {
        val n = freedoms + 2
        val sums = Array(n) { DoubleArray(n + 1) }
        val j = DoubleArray(n)
        var seen = 0
        var alike = 0
        var exact = 0
        for (y in from until to step step) for (x in 1 until width - 1 step step) {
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
            if (abs(off) < EXACT) exact++
            val weight = if (abs(off) < DOUBT) 1.0 else if (strict) (DOUBT / off) * (DOUBT / off) else DOUBT / abs(off)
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
        return Sums(sums, seen, alike, exact)
    }

    private fun match(other: Grey, start: Plane, freedoms: Int, strict: Boolean = false, rounds: Int = ROUNDS, all: Boolean = false): Fit {
        var plane = start
        var same = 0.0
        var close = 0.0
        var gain = 1.0
        var shift = 0.0
        val n = freedoms + 2
        val step = if (max(width, height) > 200 && !all) 3 else 1
        for (round in 0 until rounds) {
            val now = plane
            val (g, s) = gain to shift
            // Rows are independent, so several threads share them where there are many.
            val shares = if (all) SHARES else 1
            val rows = (height - 2 + shares - 1) / shares
            fun share(i: Int) = (1 + i * rows).let { rowsOf(other, now, g, s, freedoms, strict, it, min(height - 1, it + rows), step) }
            val parts = arrayOfNulls<Sums>(shares)
            if (shares == 1) parts[0] = share(0) else IntStream.range(0, shares).parallel().forEach { parts[it] = share(it) }
            val sums = parts[0]!!.sums
            for (p in parts.drop(1)) for (a in 0 until n) for (b in 0..n) sums[a][b] += p!!.sums[a][b]
            val seen = parts.sumOf { it!!.seen }
            val alike = parts.sumOf { it!!.alike }
            val exact = parts.sumOf { it!!.exact }
            same = if (seen < width * height / (step * step) / 10) 0.0 else alike.toDouble() / seen
            close = exact.toDouble() / max(1, seen)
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
        return Fit(plane, same, gain, shift, close)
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
        private const val EXACT = 0.012
        private const val SHARES = 4

        /** The size to look for movement at. */
        fun sizeFor(width: Int, height: Int): Pair<Int, Int> {
            val shrink = minOf(1.0, 320.0 / max(width, height))
            // Even at every size down to the smallest one.
            fun fit(n: Int) = max(1, (n * shrink / 8).roundToInt()) * 8
            return fit(width) to fit(height)
        }
    }
}
