package com.example.single_scene.engine

import android.graphics.Color
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CancellationException
import kotlin.math.abs
import kotlin.math.log10

/** Small copies for the preview, and pictures made between frames. */
@RunWith(AndroidJUnit4::class)
class MotionTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    private fun clip(name: String): String {
        val file = File(files, name)
        instrumentation.context.assets.open(name).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        return file.path
    }

    private fun report(line: String) = File(files, "report.txt").appendText("$line\n")

    /** Frames of a clip at some moments, one after another as while playing. */
    private fun frames(
        clip: SceneClip, timesUs: List<Long>, width: Int = 640, height: Int = 360, hdr: Boolean = false,
    ): List<ByteArray> = GlContext().use {
        Compositor(width, height).use { compositor ->
            val scene = Scene(width, height, 30, 1, listOf(listOf(clip)), emptyList(), hdr)
            SceneRenderer(scene, compositor).use { renderer ->
                timesUs.map {
                    renderer.render(it)
                    compositor.pixels(width, height)
                }
            }
        }
    }

    /** Likeness in decibels. The same picture gives 99. */
    private fun likeness(a: ByteArray, b: ByteArray): Double {
        var sum = 0.0
        for (i in a.indices) if (i % 4 != 3) {
            val d = (a[i].toInt() and 255) - (b[i].toInt() and 255)
            sum += d * d
        }
        val mean = sum / (a.size * 3 / 4)
        return if (mean == 0.0) 99.0 else 10 * log10(255.0 * 255 / mean)
    }

    @Test
    fun makesPicturesBetweenFrames() {
        val slow = SceneClip(clip("glide.mp4"), 0, 1_800_000, speed = 0.5, id = "slow")
        val real = SceneClip(clip("glide_all.mp4"), 0, 1_000_000, id = "real")
        val numbers = (3..41 step 2).toList()
        val times = numbers.map { it * 1_000_000L / 30 + 10 }
        val truth = frames(real, numbers.map { it * 1_000_000L / 60 + 10 })
        val usual = frames(slow, times)
        val smooth = frames(slow.copy(smooth = true), times)
        val before = truth.indices.map { likeness(truth[it], usual[it]) }
        val after = truth.indices.map { likeness(truth[it], smooth[it]) }
        report("in-between frames: ${before.average()} dB repeated, ${after.average()} dB made, worst ${after.min()}")
        assertTrue("${after.average()} dB instead of ${before.average()}", after.average() > before.average() + 8)
        // On a real frame, nothing is made up.
        val even = listOf(4 * 1_000_000L / 30 + 10)
        assertEquals(99.0, likeness(frames(slow, even)[0], frames(slow.copy(smooth = true), even)[0]), 0.0)
        // Backwards shows the same pictures.
        val back = slow.copy(smooth = true, reversed = true, mediaDurationUs = 1_000_000)
        val turned = frames(back, listOf(20, 21, 22, 23).map { it * 1_000_000L / 30 })
        assertTrue(turned.zipWithNext().all { (a, b) -> likeness(a, b) < 60 })
    }

    @Test
    fun doesNotMixTwoScenes() {
        // From grey 20 to 200 and more within two frames at ten times the speed is no movement.
        val steps = SceneClip(clip("counter.mp4"), 0, 1_500_000, speed = 0.3, id = "c", smooth = true)
        val levels = frames(steps, (0 until 20).map { it * 1_000_000L / 30 }, 64, 48).map { it[4 * 64 * 24 + 128].toInt() and 255 }
        assertTrue("$levels", levels.zipWithNext().all { (a, b) -> b >= a })
        assertTrue("$levels", levels.distinct().size >= 12)
    }

    @Test
    fun measuresTheSpeedOfSmoothMotion() {
        val slow = SceneClip(clip("uhd.mp4"), 0, 8_000_000, speed = 0.25, id = "s", smooth = true)
        for ((name, width, height) in listOf(Triple("preview", 960, 540), Triple("4K", 3840, 2160))) {
            GlContext().use {
                Compositor(width, height).use { compositor ->
                    SceneRenderer(Scene(width, height, 30, 1, listOf(listOf(slow)), emptyList()), compositor).use { renderer ->
                        renderer.render(0)
                        val times = (1..40).map {
                            val start = System.nanoTime()
                            renderer.render(it * 1_000_000L / 30)
                            compositor.pixels(1, 1)
                            (System.nanoTime() - start) / 1_000_000
                        }.sorted()
                        report("smooth motion, $name: ${times[20]} ms, slowest ${times.last()} ms")
                    }
                }
            }
        }
    }

    @Test
    fun aSmallCopyShowsTheSameFrames() {
        for ((name, hdr) in listOf("uhd.mp4" to true, "a_sdr.mp4" to false, "bars_olog.mp4" to false)) {
            val path = clip(name)
            val copy = File(files, "proxy_$name").apply { delete() }
            val start = System.nanoTime()
            Proxy.make(path, copy.path)
            val took = (System.nanoTime() - start) / 1_000_000
            val was = probeMedia(path)!!
            val now = probeMedia(copy.path)!!
            assertEquals(name, hdr, now.isHdr)
            assertTrue("$now", minOf(now.width, now.height) <= Proxy.LINES)
            assertTrue("$name ends early: $now $was", abs(now.durationUs - was.durationUs) < 40_000)
            val times = listOf(0L, 100_000, 450_000, 733_333, 900_000).filter { it < was.durationUs }
            fun of(file: String) = frames(SceneClip(file, 0, was.durationUs, id = "x"), times)
            val alike = of(path).zip(of(copy.path)).map { (a, b) -> likeness(a, b) }
            report("small copy of $name: $took ms, ${File(path).length() / 1000} to ${copy.length() / 1000} kB, $alike dB")
            assertTrue("$name: $alike", alike.all { it > 26 })
            copy.delete()
        }
    }

    @Test
    fun aSmallCopyHasEveryFrameAtItsTime() {
        val path = clip("counter.mp4")
        val copy = File(files, "proxy_counter.mp4").apply { delete() }
        Proxy.make(path, copy.path)
        fun levels(file: String) = frames(
            SceneClip(file, 0, 2_000_000, id = "x"), (0 until 60).map { it * 1_000_000L / 30 }, 64, 48,
        ).map { Color.red(it[4 * 64 * 24 + 128].toInt() and 255 shl 16) }
        val (was, now) = levels(path) to levels(copy.path)
        assertTrue("$was $now", was.zip(now).all { (a, b) -> abs(a - b) < 2 })
        copy.delete()
        assertThrows(CancellationException::class.java) { Proxy.make(path, copy.path) { it < 0.5f } }
        assertTrue(!copy.exists() && !File("${copy.path}.partial").exists())
    }
}
