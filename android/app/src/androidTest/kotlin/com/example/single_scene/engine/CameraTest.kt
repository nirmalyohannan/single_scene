package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Color
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Tests of what follows the camera and holds pictures still, with movements that are known. */
class CameraTest {
    private val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
    private fun report(line: String) = File(files, "report.txt").appendText("$line\n")

    /** Something to see everywhere that never repeats. */
    private fun level(u: Double, v: Double, c: Int = 0) =
        0.5 + 0.13 * sin(u * 23 + c + 2 * sin(v * 7)) + 0.13 * sin(v * 29 - u * 11 + 3 * sin(u * 5)) + 0.12 * sin(u * 61 + v * 47 + c) * sin(u * 3.1 - v * 4.3)

    private fun picture(name: String, width: Int, height: Int, seed: Double = 0.0): String {
        val pixels = IntArray(width * height) {
            val u = (it % width).toDouble() / height + seed
            val v = (it / width).toDouble() / height
            Color.rgb((level(u, v) * 255).toInt(), (level(u, v, 1) * 255).toInt(), (level(u, v, 2) * 255).toInt())
        }
        return File(files, name).also { f ->
            val bitmap = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
            f.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }.path
    }

    private class Move(val x: Double, val y: Double, val turn: Double, val size: Double = 1.6)

    private fun keyed(count: Int, of: (Int) -> Double) = Animated.from(
        List(count) { listOf(it * 1_000_000L / 30, of(it), "hold") }, 0.0,
    )

    /** A video of a large picture that moves as [move] says, with [above] in front of it. */
    private fun video(name: String, count: Int, width: Int, height: Int, above: List<SceneClip> = emptyList(), move: (Int) -> Move): String {
        val path = File(files, name).path
        val still = picture("wide.png", 1600, 900)
        val clip = SceneClip(
            still, 0, count * 1_000_000L / 30, isImage = true,
            x = keyed(count) { move(it).x }, y = keyed(count) { move(it).y }, rotation = keyed(count) { move(it).turn }, scale = keyed(count) { move(it).size },
        )
        Exporter.export(Scene(width, height, 30, 1, listOfNotNull(listOf(clip), above.takeIf { it.isNotEmpty() }), emptyList()), path, ExportSettings()) { true }
        return path
    }

    /** The same movement as the finder counts it. */
    private fun truth(m: Move, aspect: Double): Shift {
        val angle = Math.toRadians(m.turn)
        return Shift(m.size * cos(angle), m.size * sin(angle), m.x * aspect, m.y)
    }

    /** A hand that shakes while it pans. */
    private fun shaky(i: Int, size: Double = 1.6) = Move(
        0.0025 * i - 0.08 + 0.011 * sin(i * 0.9) + 0.007 * sin(i * 2.1), 0.013 * sin(i * 0.7 + 1) + 0.006 * sin(i * 1.7), 0.7 * sin(i * 0.8), size,
    )

    private fun find(video: String, untilUs: Long): CameraPath {
        val target = File(files, "camera.found").path
        val start = System.nanoTime()
        CameraFinder.find(Footing(video, false, 0, untilUs), target) { true }
        val path = CameraPath.read(target)
        report("followed ${path.moves.size} pictures in ${(System.nanoTime() - start) / 1_000_000} ms, lean ${path.lean}, ${path.parts.last() + 1} parts")
        return path
    }

    /** How far off the corners are at worst, in heights of the picture. */
    private fun off(path: CameraPath, i: Int, wanted: Shift): Double {
        val got = path.moves[i]
        return listOf(-1, 1).flatMap { x -> listOf(-1, 1).map { y -> x * path.aspect / 2 to y * 0.5 } }.maxOf { (u, v) ->
            hypot(got.a * u - got.b * v + got.x - (wanted.a * u - wanted.b * v + wanted.x), got.b * u + got.a * v + got.y - (wanted.b * u + wanted.a * v + wanted.y))
        }
    }

    @Test
    fun theCameraIsFollowedAlsoPastMovingThings() {
        val count = 60
        for ((width, height) in listOf(1280 to 720, 720 to 1280)) {
            val aspect = width.toDouble() / height
            // The wide picture fills the frame in both shapes, or the thing would be most of what is seen.
            val size = if (width > height) 1.6 else 5.06
            // A quarter of the picture moves in its own way.
            val thing = SceneClip(
                picture("thing.png", 600, 600, 4.0), 0, count * 1_000_000L / 30, isImage = true, id = "thing",
                x = keyed(count) { -0.3 + it * 0.01 }, y = keyed(count) { 0.1 * sin(it * 0.2) }, scale = Animated(if (width > height) 0.65 else 0.75),
            )
            for ((what, above) in listOf("alone" to emptyList(), "with a moving thing" to listOf(thing))) {
                val path = find(video("shaky.mp4", count, width, height, above) { shaky(it, size) }, 1_990_000)
                assertEquals(count, path.moves.size)
                assertEquals(0, path.parts.last())
                val first = truth(shaky(0, size), aspect).inverse()
                val worst = (0 until count).maxOf { off(path, it, truth(shaky(it, size), aspect) * first) }
                report("$width × $height $what: at most ${worst * height} pixels off")
                assertTrue("$what: ${worst * height}", worst * height < if (above.isEmpty()) 1.0 else 2.5)
            }
        }
    }

    @Test
    fun aCutStartsAgain() {
        val other = SceneClip(picture("other.png", 1280, 720, 9.0), 1_000_000, 1_000_000, isImage = true, id = "other")
        val path = find(video("cut.mp4", 60, 640, 360, listOf(other), ::shaky), 1_990_000)
        assertEquals(1, path.parts.last())
        assertEquals(30, path.parts.count { it == 0 })
        assertNull(path.between(100_000, 1_500_000))
        for (strength in listOf(0.5, 1.0)) assertTrue(Steadier(path, strength, false).zoom < 1.35)
    }

    /** The movement from frame to frame that is left, and how much of the picture's edge shows. */
    private fun left(scene: Scene, frames: IntRange): Pair<Double, Double> = GlContext().use {
        Compositor(scene.width, scene.height).use { compositor ->
            SceneRenderer(scene, compositor).use { renderer ->
                val (w, h) = Grey.sizeFor(scene.width, scene.height)
                val follower = CameraFollower(scene.width.toDouble() / scene.height)
                for (i in frames) {
                    renderer.render(scene.frameTimeUs(i))
                    val p = compositor.pixels(w, h, forScreen = false)
                    follower.add(scene.frameTimeUs(i), Grey(w, h, FloatArray(w * h) { (p[it * 4 + 1].toInt() and 255) / 255f }, BooleanArray(w * h) { true }))
                }
                val path = follower.path()
                // What changes from one movement to the next is shaking; an even pan is not.
                val s = path.speeds
                val shakes = (2 until s.size - 2).map { hypot(s[it + 1].first - s[it - 1].first, s[it + 1].second - s[it - 1].second) }
                sqrt(shakes.sumOf { it * it } / shakes.size) to sqrt(s.sumOf { it.first * it.first + it.second * it.second } / s.size)
            }
        }
    }

    @Test
    fun shakingGoesAndTheEdgeStaysHidden() {
        val count = 90
        val video = video("shaky.mp4", count, 1280, 720, move = ::shaky)
        val path = find(video, 2_990_000)
        val file = FoundFile(File(files, "camera.found").path)
        fun scene(steady: Hold?) = Scene(1280, 720, 30, 1, listOf(listOf(SceneClip(video, 0, 3_000_000, steady = steady))), emptyList())
        val before = left(scene(null), 0 until count)
        for ((name, strength, still) in listOf(Triple("a little", 0.25, false), Triple("half", 0.5, false), Triple("full", 1.0, false), Triple("still", 1.0, true))) {
            val steadier = Steadier(path, strength, still)
            val after = left(scene(Hold(file, strength, still)), 0 until count)
            report("$name: zoom ${steadier.zoom}, shaking ${before.first} to ${after.first}, moving ${before.second} to ${after.second}")
            assertTrue(after.first < before.first * if (strength < 0.4) 0.35 else 0.1)
            // No place outside of the picture is needed.
            for (i in 0 until count) {
                val m = steadier.at(path.timesUs[i])
                for (x in 0..1) for (y in 0..1) {
                    assertTrue(m[0] * x + m[1] * y + m[2] in -1e-4..1.0001)
                    assertTrue(m[3] * x + m[4] * y + m[5] in -1e-4..1.0001)
                }
            }
            if (still) assertTrue(after.second < before.second * 0.05) else assertEquals("the pan stays", 0.0025 * 1280 / 720, after.second, 0.0006)
        }
        // Without strength nothing changes.
        assertEquals(1.0, Steadier(path, 0.0, false).zoom, 0.003)
    }

    @Test
    fun leaningPicturesAreFoundAndPutRight() {
        val (w, h) = Grey.sizeFor(1280, 720)
        val aspect = w.toDouble() / h
        for ((name, across, down) in listOf(Triple("even", 0.0, 0.0), Triple("down", 0.0, 0.7), Triple("across", 0.4, 0.0))) {
            val follower = CameraFollower(aspect)
            fun place(t: Double) = 0.02 * sin(t * 0.3) + 0.012 * sin(t * 0.7) to 0.017 * sin(t * 0.4 + 1)
            for (i in 0 until 60) {
                val light = FloatArray(w * h) {
                    val u = (it % w + 0.5 - w / 2.0) / h
                    val v = (it / w + 0.5) / h - 0.5
                    val (x, y) = place(i + across * u + down * v)
                    level(u - x, v - y).toFloat()
                }
                follower.add(i * 33_333L, Grey(w, h, light, BooleanArray(w * h) { true }))
            }
            val path = follower.path()
            report("leaning $name: found ${path.lean}")
            assertEquals(across, path.lean.first, 0.06)
            assertEquals(down, path.lean.second, 0.06)
        }
    }

    @Test
    fun thingsAreWhereTheyAreShown() {
        val count = 60
        val aspect = 1280.0 / 720
        val video = video("shaky.mp4", count, 1280, 720, move = ::shaky)
        val path = find(video, 1_990_000)
        val times = LongArray(count) { path.timesUs[it] }
        val file = FoundFile(File(files, "camera.found").path)
        val from = times[10]
        // The truth, for a place that was at 0.6, 0.4.
        fun wanted(i: Int): Pair<Double, Double> {
            val m = truth(shaky(i), aspect) * truth(shaky(10), aspect).inverse()
            val u = 0.1 * aspect
            val v = -0.1
            return (m.a * u - m.b * v + m.x) / aspect + 0.5 to m.b * u + m.a * v + m.y + 0.5
        }
        val places = Places.ofScene(path, 0, from, 0.6, 0.4, times, null)
        for (i in 0 until count) {
            val (x, y) = wanted(i)
            assertEquals(1.0, places[i * 5 + 4], 0.0)
            assertEquals(x, places[i * 5], 0.002)
            assertEquals(y, places[i * 5 + 1], 0.002)
            assertEquals(shaky(i).turn - shaky(10).turn, places[i * 5 + 3], 0.1)
        }
        // In a still picture it stays where it is.
        val steadier = Steadier(path, 1.0, true)
        val held = Places.ofScene(path, 0, from, 0.6, 0.4, times, steadier to 0L)
        for (i in 0 until count) {
            assertEquals(0.6, held[i * 5], 0.004)
            assertEquals(0.4, held[i * 5 + 1], 0.004)
        }

        // An object that stays in the scene, as the tracker would find it.
        val n = 128
        val writer = FindingWriter(n)
        for (i in 0 until count) {
            val (x, y) = wanted(i)
            writer.add(times[i], ByteArray(n * n) {
                val far = hypot((it % n + 0.5) / n - x, (it / n + 0.5) / n - y)
                FoundMaps.packed(((0.1 - far) * 100).toFloat())
            })
        }
        writer.save(File(files, "object.found").path)
        val found = FoundFile(File(files, "object.found").path)
        val free = Places.ofObject(found, times, null)
        val still = Places.ofObject(found, times, steadier to 0L)
        for (i in 0 until count) {
            val (x, y) = wanted(i)
            assertEquals(x, free[i * 7], 0.002)
            assertEquals(y, free[i * 7 + 1], 0.002)
            assertEquals(0.2, free[i * 7 + 4] - free[i * 7 + 2], 0.03)
            assertEquals(still[0], still[i * 7], 0.005)
            assertEquals(still[1], still[i * 7 + 1], 0.005)
        }
        // One that comes in from the left and leaves on the right moves on as it did.
        fun across(i: Int) = -0.05 + 1.1 * i / (count - 1)
        val passing = FindingWriter(n)
        for (i in 0 until count) passing.add(times[i], ByteArray(n * n) {
            val far = hypot((it % n + 0.5) / n - across(i), (it / n + 0.5) / n - 0.5)
            FoundMaps.packed(((0.1 - far) * 100).toFloat())
        })
        passing.save(File(files, "object.found").path)
        val passed = Places.ofObject(found, times, null)
        for (i in 0 until count) {
            assertEquals("$i", across(i), passed[i * 7], 0.012)
            assertEquals("$i", 0.5, passed[i * 7 + 1], 0.012)
            assertEquals("$i", 0.2, passed[i * 7 + 4] - passed[i * 7 + 2], 0.03)
        }
        // Drawn while the picture is held still, it stays in place too.
        assertTrue(abs(Steadier(CameraPath.read(file.path), 1.0, true).zoom - steadier.zoom) < 1e-9)
    }
}
