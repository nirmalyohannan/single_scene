package com.example.single_scene.engine

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** Shifts, turns and scales. The middle of a picture is 0, and its height is 1. */
class Shift(val a: Double, val b: Double, val x: Double, val y: Double) {
    /** First [other], then this. */
    operator fun times(other: Shift) = Shift(
        a * other.a - b * other.b, a * other.b + b * other.a,
        a * other.x - b * other.y + x, b * other.x + a * other.y + y,
    )

    fun inverse(): Shift {
        val size = a * a + b * b
        return Shift(a / size, -b / size, -(a * x + b * y) / size, (b * x - a * y) / size)
    }

    companion object {
        val NONE = Shift(1.0, 0.0, 0.0, 0.0)

        /** The one that is most like [plane] in a picture that is [aspect] wide. */
        fun like(plane: Plane, aspect: Double): Shift {
            var sums = 0.0
            var sa = 0.0
            var sb = 0.0
            var mx = 0.0
            var my = 0.0
            for (i in -2..2) for (j in -2..2) {
                val u = i * 0.2 * aspect
                val v = j * 0.2
                val w = plane[6] * u + plane[7] * v + plane[8]
                val px = (plane[0] * u + plane[1] * v + plane[2]) / w
                val py = (plane[3] * u + plane[4] * v + plane[5]) / w
                sums += u * u + v * v
                sa += u * px + v * py
                sb += u * py - v * px
                mx += px / 25
                my += py / 25
            }
            return Shift(sa / sums, sb / sums, mx, my)
        }
    }
}

/** How the camera moved in a part of a video, frame by frame. */
class CameraPath(
    val aspect: Double,
    val timesUs: LongArray,
    /** From the first picture of its part to each one. */
    val moves: Array<Shift>,
    /** Where the number changes, the picture before has nothing to do with the next one. */
    val parts: IntArray,
    /**
     * Cameras read a picture line by line, so it leans while they move. This is how much, in
     * movements from one frame to the next for one height of the picture: from left to right, and
     * from top to bottom.
     */
    val lean: Pair<Double, Double>,
) {
    /** The movement of the middle of the picture at a frame, in heights per frame. */
    val speeds = Array(moves.size) { i ->
        // The hand can shake nearly as fast as pictures are taken, so five on each side are used.
        val room = (1..5).takeWhile { i - it >= 0 && i + it < moves.size && parts[i - it] == parts[i] && parts[i + it] == parts[i] }.size
        // Seen from this frame, or a turn would count as a movement far from the start.
        val here = moves[i].inverse()
        fun way(k: Int) = (moves[i + k] * here).let { it.x to it.y }
        when {
            room > 0 -> SLOPES[room - 1].foldIndexed(0.0 to 0.0) { n, sum, w ->
                val a = way(n + 1)
                val b = way(-n - 1)
                sum.first + w * (a.first - b.first) to sum.second + w * (a.second - b.second)
            }
            i + 1 < moves.size && parts[i + 1] == parts[i] -> way(1)
            i > 0 && parts[i - 1] == parts[i] -> way(-1).let { -it.first to -it.second }
            else -> 0.0 to 0.0
        }
    }

    fun save(path: String) {
        val partial = File("$path.partial")
        partial.parentFile?.mkdirs()
        DataOutputStream(partial.outputStream().buffered()).use { out ->
            out.writeInt(MAGIC)
            out.writeInt(moves.size)
            for (v in doubleArrayOf(aspect, lean.first, lean.second)) out.writeDouble(v)
            for (i in moves.indices) {
                out.writeLong(timesUs[i])
                out.writeInt(parts[i])
                val m = moves[i]
                for (v in doubleArrayOf(m.a, m.b, m.x, m.y)) out.writeDouble(v)
            }
        }
        check(partial.renameTo(File(path))) { "Cannot save the camera's movement" }
    }

    /** The frame before a moment, and how far it is on the way to the next one. */
    fun place(timeUs: Long): Pair<Int, Double> {
        val found = timesUs.binarySearch(timeUs)
        if (found >= 0) return found to 0.0
        val after = -found - 1
        if (after == 0) return 0 to 0.0
        if (after == timesUs.size) return after - 1 to 0.0
        val part = (timeUs - timesUs[after - 1]).toDouble() / (timesUs[after] - timesUs[after - 1])
        // Nothing is between two scenes.
        if (parts[after] != parts[after - 1]) return (if (part < 0.5) after - 1 else after) to 0.0
        return after - 1 to part
    }

    /** From the picture at one moment to the one at another, or null if they show different scenes. */
    fun between(fromUs: Long, toUs: Long): Shift? {
        val (a, _) = place(fromUs)
        val (b, _) = place(toUs)
        return if (parts[a] == parts[b]) at(toUs) * at(fromUs).inverse() else null
    }

    private fun at(timeUs: Long): Shift {
        val (i, part) = place(timeUs)
        if (part == 0.0) return moves[i]
        val m = moves[i]
        val n = moves[i + 1]
        return Shift(m.a + (n.a - m.a) * part, m.b + (n.b - m.b) * part, m.x + (n.x - m.x) * part, m.y + (n.y - m.y) * part)
    }

    companion object {
        private const val MAGIC = 0x53534331

        /** Weights of the frames beside one, for how fast something changes there. */
        private val SLOPES = listOf(doubleArrayOf(0.5), doubleArrayOf(8 / 12.0, -1 / 12.0), doubleArrayOf(45 / 60.0, -9 / 60.0, 1 / 60.0),
            doubleArrayOf(4 / 5.0, -1 / 5.0, 4 / 105.0, -1 / 280.0), doubleArrayOf(5 / 6.0, -5 / 21.0, 5 / 84.0, -5 / 504.0, 1 / 1260.0))

        fun read(path: String): CameraPath = DataInputStream(File(path).inputStream().buffered()).use {
            require(it.readInt() == MAGIC) { "This is not a camera's movement" }
            val count = it.readInt()
            require(count in 1..10_000_000) { "The camera's movement is damaged" }
            val aspect = it.readDouble()
            val lean = it.readDouble() to it.readDouble()
            val times = LongArray(count)
            val parts = IntArray(count)
            val moves = Array(count) { i ->
                times[i] = it.readLong()
                parts[i] = it.readInt()
                Shift(it.readDouble(), it.readDouble(), it.readDouble(), it.readDouble())
            }
            CameraPath(aspect, times, moves, parts, lean)
        }
    }
}

/** Puts the movements of one frame after the other together. */
class CameraFollower(private val aspect: Double) {
    private val times = ArrayList<Long>()
    private val moves = ArrayList<Shift>()
    private val parts = ArrayList<Int>()

    /** For each frame: the one it was compared with, and how much more than shifted, turned and scaled it is. */
    private val skews = ArrayList<Triple<Int, Double, Double>>()
    private var key: Grey? = null
    private var keyAt = 0
    private var last: Grey? = null
    private var way = plane()

    /** The frames that were compared with [key]: their number, picture, place, and how much counted. */
    private class Seen(val i: Int, val picture: Grey, val way: Plane, val known: Double)
    private val seen = ArrayList<Seen>()

    fun add(timeUs: Long, now: Grey) {
        val i = moves.size
        val old = key
        var fit = old?.let { look(it, now, way) }
        if (old != null && (fit!!.same < SURE)) {
            // Too much is different since then, so go on from the frame before.
            look(last!!, now, plane()).let {
                if (it.same > fit!!.same) {
                    fit = it
                    settle()
                    key = last
                    keyAt = i - 1
                }
            }
        }
        times += timeUs
        val found = fit
        if (found == null || found.same < SURE) {
            // Another scene.
            settle()
            moves += Shift.NONE
            parts += (parts.lastOrNull() ?: -1) + 1
            skews += Triple(i, 0.0, 0.0)
            start(now, i)
            return
        }
        way = found.plane
        moves += Shift.NONE
        skews += Triple(i, 0.0, 0.0)
        parts += parts.last()
        val move = place(i, now, way)
        seen += Seen(i, now, way, trusted?.known ?: 1.0)
        last = now
        // Small steps would add up their errors, so the same picture is used for as long as it helps.
        if (found.same < GOOD || hypot(move.x, move.y) > 0.2 || abs(move.a - 1) > 0.12 || abs(move.b) > 0.12 || seen.size >= 60) {
            settle()
            start(now, i)
        }
    }

    /** Notes where frame [i] is, seen from [key]. */
    private fun place(i: Int, now: Grey, way: Plane): Shift {
        val m = inRealWidth(way, now.width.toDouble() / now.height)
        val move = Shift.like(m, aspect)
        moves[i] = move * moves[keyAt]
        skews[i] = Triple(keyAt, m[1] - m[2] * m[7] + m[3] - m[5] * m[6], m[4] - m[5] * m[7] - m[0] + m[2] * m[6])
        return move
    }

    /**
     * Something can move like the camera for a moment, and only later frames tell that it does
     * not belong to the rest. So the earlier ones are looked at again without it.
     */
    private fun settle() {
        val calm = trusted?.takeIf { trustedOf === key && it.known > 0.3 }
        if (calm != null) for (s in seen) {
            if (s.known < calm.known * 1.02) continue
            val fit = attempt(calm, s.picture, calm.findIn(s.picture, s.way)).let { (rough, used) -> used.polish(s.picture, rough.plane) }
            if (fit.same >= SURE && calm.closeAt(s.picture, fit.plane) > calm.closeAt(s.picture, s.way) + 0.03) place(s.i, s.picture, fit.plane)
        }
        seen.clear()
    }

    private fun start(now: Grey, i: Int) {
        key = now
        last = now
        keyAt = i
        way = plane()
    }

    /** Improves [first] without what moves by itself: most of the picture decides. Also returns the part that counted. */
    private fun attempt(start: Grey, to: Grey, first: Grey.Fit): Pair<Grey.Fit, Grey> {
        var used = start
        var fit = first
        repeat(3) {
            val calm = used.agreeing(to, fit) ?: return fit to used
            val next = calm.refine(to, fit.plane)
            if (next.same < SURE) return fit to used
            used = calm
            fit = next
        }
        return fit to used
    }

    private fun look(from: Grey, to: Grey, guess: Plane): Grey.Fit {
        // What agreed a moment ago probably does so again.
        val before = trusted?.takeIf { trustedOf === from && it.known > 0.35 }
        trustedOf = from
        val start = before ?: from
        var best = attempt(start, to, start.findIn(to, guess))
        var sure = best.first.close * best.second.known
        // How well pictures of this video fit usually.
        if (before == null || sure < usual * 0.9) {
            for (other in listOfNotNull(from.vote(to)?.let { from.findStrictly(to, it) }, from.findIn(to, plane()))) {
                val next = attempt(from, to, other)
                val how = next.first.close * next.second.known
                if (how > sure) {
                    best = next
                    sure = how
                }
            }
            usual = sure
        } else usual += (sure - usual) * 0.1
        trusted = best.second
        return best.second.polish(to, best.first.plane).takeIf { it.same >= SURE } ?: best.first
    }

    private var usual = 1.0

    /** The parts of a picture that moved with the camera so far. */
    private var trusted: Grey? = null
    private var trustedOf: Grey? = null

    /** Small pictures are not exactly as wide as the real one. */
    private fun inRealWidth(m: Plane, small: Double): Plane {
        val k = aspect / small
        return doubleArrayOf(m[0], m[1] * k, m[2] * k, m[3] / k, m[4], m[5], m[6] / k, m[7], m[8])
    }

    fun path(): CameraPath {
        check(moves.isNotEmpty()) { "The video has no pictures here" }
        settle()
        val plain = CameraPath(aspect, times.toLongArray(), moves.toTypedArray(), parts.toIntArray(), 0.0 to 0.0)
        return CameraPath(aspect, plain.timesUs, plain.moves, plain.parts, leaning(plain))
    }

    /**
     * A picture leans and stretches as fast as the camera moves. How much that is depends on the
     * camera, and shows when its speed changes. From left to right in upright videos.
     */
    private fun leaning(path: CameraPath): Pair<Double, Double> {
        var moved = 0.0
        var skewed = 0.0
        var down = 0.0
        var across = 0.0
        var count = 0
        for ((i, skew) in skews.withIndex()) {
            val (from, turn, stretch) = skew
            if (from == i) continue
            val x = path.speeds[i].first - path.speeds[from].first
            val y = path.speeds[i].second - path.speeds[from].second
            moved += x * x + y * y
            skewed += turn * turn + stretch * stretch
            down += turn * x + stretch * y
            across += turn * y - stretch * x
            count++
        }
        // Without shaking there is nothing to see, and nothing to correct.
        if (count < 20 || moved / count < 1e-7 || skewed == 0.0) return 0.0 to 0.0
        val sure = max(abs(down), abs(across)) / sqrt(moved * skewed)
        val much = max(abs(down), abs(across)) / moved
        if (sure < 0.6 || much > 1.3) return 0.0 to 0.0
        return if (abs(down) > abs(across)) 0.0 to down / moved else across / moved to 0.0
    }

    private companion object {
        const val SURE = 0.55
        const val GOOD = 0.8
    }
}

/** Finds how the camera moved. It needs no model. */
object CameraFinder {
    fun find(footing: Footing, target: String, onProgress: (Float) -> Boolean) = GlContext().use {
        val picture = footing.open()
        try {
            val times = footing.times(all = true).toList()
            // More than 60 pictures a second tell nothing more about a hand.
            val step = if (times.size < 2) 1 else max(1, ((times.size - 1) * 1_000_000.0 / 70 / (times.last() - times.first())).toInt() + 1)
            val used = times.filterIndexed { i, _ -> i % step == 0 || i == times.size - 1 }
            (picture as? VideoReader)?.seekTo(used[0])
            val aspect = picture.aspect.toDouble()
            // Half steps on the way down, so that fine patterns do not flicker.
            val longest = 1280.0
            val width = (longest * min(1.0, aspect) / 2).toInt() * 2
            val height = (longest * min(1.0, 1 / aspect) / 2).toInt() * 2
            val (w, h) = Grey.sizeFor(width, height)
            val everything = BooleanArray(w * h) { true }
            val follower = CameraFollower(aspect)
            Compositor(width, height).use { drawn ->
                Surface(width, height).use { upright ->
                    Surface(w, h).use { small ->
                        Pass(ObjectEraser.SHRINK).use { shrink ->
                            // Each picture is compared while the next one is read.
                            val worker = Executors.newSingleThreadExecutor()
                            var before: Future<*>? = null
                            try {
                                for ((i, timeUs) in used.withIndex()) {
                                    if (!onProgress(i.toFloat() / used.size)) throw CancellationException("Cancelled")
                                    (picture as? VideoReader)?.seekTo(timeUs)
                                    drawn.begin()
                                    drawn.draw(picture, LayerLook(footage = footing.footage))
                                    drawn.copyUpright(upright)
                                    shrink.draw(small, mapOf("uImage" to upright.textures[0]))
                                    val c = small.floats()
                                    before?.get()
                                    before = worker.submit {
                                        follower.add(
                                            timeUs,
                                            Grey(w, h, FloatArray(w * h) { c[it * 4] * 0.2126f + c[it * 4 + 1] * 0.7152f + c[it * 4 + 2] * 0.0722f }, everything),
                                        )
                                    }
                                }
                                before?.get()
                            } finally {
                                worker.shutdownNow()
                            }
                        }
                    }
                }
            }
            follower.path().save(target)
            onProgress(1f)
        } finally {
            (picture as AutoCloseable).close()
        }
    }
}

/** How a clip is held still, as sent by the Dart side. */
data class Hold(val file: FoundFile, val strength: Double, val still: Boolean) {
    companion object {
        fun from(map: Map<*, *>?): Hold? = map?.let {
            Hold(FoundFile.from(it["camera"] as Map<*, *>)!!, (it["strength"] as Number).toDouble(), it["still"] as Boolean)
        }
    }
}

/**
 * Makes the movement of a camera calm by moving every picture a little. The pictures are made
 * larger by [zoom], so that their edges are never seen.
 */
class Steadier(val path: CameraPath, strength: Double, still: Boolean) {
    /** For each frame, the way from it to where a calm camera would see it: size, turn and shift. */
    private val ways: Array<DoubleArray>
    val zoom: Double

    private val turns = DoubleArray(path.moves.size)
    private val sizes = DoubleArray(path.moves.size) { ln(hypot(path.moves[it].a, path.moves[it].b)) }

    init {
        for (i in turns.indices) {
            var turn = atan2(path.moves[i].b, path.moves[i].a)
            if (i > 0) while (turn - turns[i - 1] > Math.PI) turn -= 2 * Math.PI
            if (i > 0) while (turn - turns[i - 1] < -Math.PI) turn += 2 * Math.PI
            turns[i] = turn
        }
        val calm = Array(path.moves.size) { DoubleArray(4) }
        val spans = ArrayList<IntRange>()
        var from = 0
        for (i in 1..path.parts.size) if (i == path.parts.size || path.parts[i] != path.parts[from]) {
            spans += from until i
            from = i
        }
        val most = 1.04 + 0.26 * if (still) 1.0 else strength
        for (span in spans) {
            smooth(span, if (still) 1.0 else strength, calm)
            limit(span, calm, null, most)
            if (still) {
                val held = Array(calm.size) { calm[it] }
                val to = middle(span)
                for (i in span) held[i] = way(i, to)
                limit(span, held, calm, STILL_ZOOM)
                for (i in span) calm[i] = held[i]
            }
        }
        ways = calm
        // A little more, for what is rounded.
        zoom = 1.002 * ways.indices.maxOf { need(it, ways[it]) }
    }

    /** From frame [i] to frame [k]. */
    private fun way(i: Int, k: Int): DoubleArray {
        val here = path.moves[i]
        val there = path.moves[k]
        val size = here.a * here.a + here.b * here.b
        // There times the inverse of here.
        val a = (there.a * here.a + there.b * here.b) / size
        val b = (there.b * here.a - there.a * here.b) / size
        return doubleArrayOf(
            sizes[k] - sizes[i], turns[k] - turns[i], there.x - a * here.x + b * here.y, there.y - b * here.x - a * here.y,
        )
    }

    /** The mean of where the frames around each one look. */
    private fun smooth(span: IntRange, strength: Double, into: Array<DoubleArray>) {
        if (strength <= 0 || span.count() < 3) return
        val frameUs = (path.timesUs[span.last] - path.timesUs[span.first]).toDouble() / (span.last - span.first)
        val spread = (0.1 + 1.1 * strength * strength) * 1_000_000 / frameUs
        val reach = (spread * 2.6).toInt()
        val weights = DoubleArray(reach + 1) { exp(-0.5 * it * it / (spread * spread)) }
        val total = weights.sum() * 2 - weights[0]
        for (i in span) {
            val sum = into[i]
            val ends = arrayOf(way(i, span.first), way(i, span.last))
            for (k in i - reach..i + reach) {
                val w = weights[abs(k - i)] / total
                if (k in span) {
                    val to = way(i, k)
                    for (c in 0..3) sum[c] += w * to[c]
                } else {
                    // As if it went on as it came, or the picture would drift at both ends.
                    val end = if (k < i) ends[0] else ends[1]
                    val edge = if (k < i) span.first else span.last
                    val to = way(i, (2 * edge - k).coerceIn(span))
                    for (c in 0..3) sum[c] += w * (2 * end[c] - to[c])
                }
            }
        }
    }

    /** The frame that looks at the middle of what all of them see. */
    private fun middle(span: IntRange): Int {
        val some = span.step(max(1, span.count() / 40)).toList()
        return some.minBy { k -> some.sumOf { i -> way(i, k).let { hypot(it[2], it[3]) + abs(it[1]) } } }
    }

    private fun mix(way: DoubleArray, other: DoubleArray?, part: Double) =
        DoubleArray(4) { way[it] * part + (other?.get(it) ?: 0.0) * (1 - part) }

    /** Goes back towards [other] where a zoom of [most] would not be enough. */
    private fun limit(span: IntRange, ways: Array<DoubleArray>, other: Array<DoubleArray>?, most: Double) {
        val n = span.count()
        val parts = DoubleArray(n) { i ->
            val at = span.first + i
            if (need(at, ways[at]) <= most) return@DoubleArray 1.0
            var low = 0.0
            var high = 1.0
            repeat(12) {
                val half = (low + high) / 2
                if (need(at, mix(ways[at], other?.get(at), half)) <= most) low = half else high = half
            }
            low
        }
        if (parts.all { it == 1.0 }) return
        val frameUs = if (n < 2) 33_000.0 else (path.timesUs[span.last] - path.timesUs[span.first]).toDouble() / (n - 1)
        val reach = max(1, (400_000 / frameUs).toInt())
        // The least nearby, then their mean, comes and goes gently and is never too much.
        val least = DoubleArray(n) { i -> (max(0, i - reach)..min(n - 1, i + reach)).minOf { parts[it] } }
        for (i in 0 until n) {
            var sum = 0.0
            var total = 0.0
            for (k in max(0, i - reach)..min(n - 1, i + reach)) {
                val w = 1 + cos(Math.PI * (k - i) / (reach + 1))
                sum += w * least[k]
                total += w
            }
            ways[span.first + i] = mix(ways[span.first + i], other?.get(span.first + i), sum / total)
        }
    }

    /** From places on the steady picture to those on the real one, before the zoom. */
    private fun back(way: DoubleArray, speed: Pair<Double, Double>): DoubleArray {
        val size = exp(way[0])
        val m = Shift(size * cos(way[1]), size * sin(way[1]), way[2], way[3]).inverse()
        val (across, down) = path.lean
        // x and y of the real picture grow with the line that was being read.
        val rx = 1 + across * speed.first
        val ry = down * speed.first
        val sx = across * speed.second
        val sy = 1 + down * speed.second
        return doubleArrayOf(
            rx * m.a + ry * m.b, -rx * m.b + ry * m.a, rx * m.x + ry * m.y,
            sx * m.a + sy * m.b, -sx * m.b + sy * m.a, sx * m.x + sy * m.y,
        )
    }

    /** How much larger the picture has to be, so that no edge shows. */
    private fun need(i: Int, way: DoubleArray): Double {
        val m = back(way, path.speeds[i])
        val wide = path.aspect / 2
        val across = abs(m[0]) * wide + abs(m[1]) / 2
        val down = abs(m[3]) * wide + abs(m[4]) / 2
        val roomX = wide - abs(m[2])
        val roomY = 0.5 - abs(m[5])
        if (roomX <= 0.01 || roomY <= 0.01) return 100.0
        return max(1.0, max(across / roomX, down / roomY))
    }

    /** From places on the steady picture to those on the real one, which count from 0 to 1. Two rows of three. */
    fun at(timeUs: Long): FloatArray {
        val (i, part) = path.place(timeUs)
        val way = if (part == 0.0) ways[i] else mix(ways[i + 1], ways[i], part)
        val (x, y) = path.speeds[i]
        val speed = if (part == 0.0) x to y else path.speeds[i + 1].let { x + (it.first - x) * part to y + (it.second - y) * part }
        val m = back(way, speed)
        val a = path.aspect
        val r0 = m[0] / zoom
        val r1 = m[1] / zoom / a
        val r3 = m[3] / zoom * a
        val r4 = m[4] / zoom
        return floatArrayOf(
            r0.toFloat(), r1.toFloat(), (m[2] / a + 0.5 - r0 / 2 - r1 / 2).toFloat(),
            r3.toFloat(), r4.toFloat(), (m[5] + 0.5 - r3 / 2 - r4 / 2).toFloat(),
        )
    }

    private companion object {
        const val STILL_ZOOM = 1.5
    }
}

/** The other way round. */
internal fun undone(m: FloatArray): FloatArray {
    val d = m[0] * m[4] - m[1] * m[3]
    val a = m[4] / d
    val b = -m[1] / d
    val c = -m[3] / d
    val e = m[0] / d
    return floatArrayOf(a, b, -(a * m[2] + b * m[5]), c, e, -(c * m[2] + e * m[5]))
}

/** Tells where things are in the pictures of a clip, as they are shown. Places count from 0 to 1. */
object Places {
    /**
     * For each moment: the middle of the object that [finding] knows, the left, top, right and
     * bottom of all of it, and 1 if it was there. Else the rest is 0. Of what is partly outside
     * the picture, this also counts the part that is not seen.
     */
    fun ofObject(finding: FoundFile, timesUs: LongArray, steady: Pair<Steadier, Long>?): DoubleArray {
        val boxes = arrayOfNulls<DoubleArray>(timesUs.size)
        var cell = 0.0
        FindingReader(finding.path).use { reader ->
            val n = reader.size
            cell = 1.0 / n
            for ((t, timeUs) in timesUs.withIndex()) {
                val map = reader.at(timeUs + finding.offsetUs, holds = true) ?: continue
                val rows = DoubleArray(n)
                val columns = DoubleArray(n)
                var sum = 0.0
                for (i in map.indices) {
                    val v = FoundMaps.likely(map[i]).toDouble()
                    if (v < 0.3) continue
                    rows[i / n] += v
                    columns[i % n] += v
                    sum += v
                }
                if (sum < 3) continue
                // Single places far away are mistakes.
                fun edge(v: DoubleArray, order: IntProgression): Double {
                    var seen = 0.0
                    for (i in order) {
                        seen += v[i]
                        if (seen >= sum * 0.01) return if (order.step > 0) i.toDouble() / n else (i + 1.0) / n
                    }
                    return 0.5
                }
                fun middle(v: DoubleArray) = v.indices.sumOf { (it + 0.5) * v[it] } / sum / n
                boxes[t] = doubleArrayOf(
                    middle(columns), middle(rows), edge(columns, 0 until n), edge(rows, 0 until n),
                    edge(columns, n - 1 downTo 0), edge(rows, n - 1 downTo 0),
                )
            }
        }
        for (axis in 0..1) complete(boxes, axis, cell * 1.5)
        val out = DoubleArray(timesUs.size * 7)
        for ((t, timeUs) in timesUs.withIndex()) {
            var box = boxes[t] ?: continue
            if (steady != null) {
                val m = undone(steady.first.at(timeUs + steady.second))
                fun x(u: Double, v: Double) = m[0] * u + m[1] * v + m[2]
                fun y(u: Double, v: Double) = m[3] * u + m[4] * v + m[5]
                val cx = (box[2] + box[4]) / 2
                val cy = (box[3] + box[5]) / 2
                val wide = (box[4] - box[2]) * abs(m[0]) / 2
                val high = (box[5] - box[3]) * abs(m[4]) / 2
                val (mx, my) = x(cx, cy) to y(cx, cy)
                box = doubleArrayOf(x(box[0], box[1]), y(box[0], box[1]), mx - wide, my - high, mx + wide, my + high)
            }
            box.copyInto(out, t * 7)
            out[t * 7 + 6] = 1.0
        }
        return out
    }

    /**
     * Where an edge of the picture, closer than [near], cuts something off, its place is told by
     * the side that is still seen, with the size that it had at the nearest moment when all of it
     * was seen. Else what goes along with it would slide over it. [axis] is 0 across and 1 down.
     */
    internal fun complete(boxes: Array<DoubleArray?>, axis: Int, near: Double) {
        fun low(b: DoubleArray) = b[2 + axis]
        fun high(b: DoubleArray) = b[4 + axis]
        val whole = boxes.indices.filter { i -> boxes[i]?.let { low(it) > near && high(it) < 1 - near } ?: false }
        if (whole.isEmpty()) return
        var next = 0
        for ((i, box) in boxes.withIndex()) {
            if (box == null) continue
            while (next < whole.size - 1 && abs(whole[next + 1] - i) <= abs(whole[next] - i)) next++
            val cutLow = low(box) <= near
            // Cut off on both sides, nothing tells where it is.
            if (cutLow == (high(box) >= 1 - near)) continue
            val like = boxes[whole[next]]!!
            val size = high(like) - low(like)
            if (size <= high(box) - low(box)) continue
            if (cutLow) {
                box[axis] = high(box) - (high(like) - like[axis])
                box[2 + axis] = high(box) - size
            } else {
                box[axis] = low(box) + (like[axis] - low(like))
                box[4 + axis] = low(box) + size
            }
        }
    }

    /**
     * Where the place [x], [y] of the picture at [atUs] is at each moment, how much larger it is
     * and how far it turned in degrees, and 1 if it is the same scene.
     */
    fun ofScene(
        path: CameraPath, offsetUs: Long, atUs: Long, x: Double, y: Double, timesUs: LongArray, steady: Pair<Steadier, Long>?,
    ): DoubleArray {
        val a = path.aspect
        fun real(timeUs: Long) = steady?.let { it.first.at(timeUs + it.second) } ?: floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f)
        val first = real(atUs)
        val out = DoubleArray(timesUs.size * 5)
        for ((i, timeUs) in timesUs.withIndex()) {
            val move = path.between(atUs + offsetUs, timeUs + offsetUs) ?: continue
            val then = undone(real(timeUs))
            fun shown(u: Double, v: Double): Pair<Double, Double> {
                val px = (first[0] * u + first[1] * v + first[2] - 0.5) * a
                val py = first[3] * u + first[4] * v + first[5] - 0.5
                val qx = (move.a * px - move.b * py + move.x) / a + 0.5
                val qy = move.b * px + move.a * py + move.y + 0.5
                return then[0] * qx + then[1] * qy + then[2] to then[3] * qx + then[4] * qy + then[5]
            }
            val here = shown(x, y)
            // A short way to the right shows the turn and the size.
            val beside = shown(x + 0.01 / a, y)
            val dx = (beside.first - here.first) * a
            val dy = beside.second - here.second
            doubleArrayOf(here.first, here.second, hypot(dx, dy) / 0.01, Math.toDegrees(atan2(dy, dx)), 1.0).copyInto(out, i * 5)
        }
        return out
    }
}
