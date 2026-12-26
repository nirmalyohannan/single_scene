package com.example.single_scene.engine

import android.opengl.GLES30
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.system.measureNanoTime

/** How quickly 4K HDR video at 60 frames per second is drawn. Means little on an emulator. */
@RunWith(AndroidJUnit4::class)
class SpeedTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    private val video: String by lazy {
        val file = File(files, "uhd.mp4")
        instrumentation.context.assets.open("uhd.mp4").use { from -> file.outputStream().use { from.copyTo(it) } }
        file.path
    }

    /** The phone's log leaves lines out. */
    private fun report(line: String) = File(files, "report.txt").appendText("$line\n")

    /** Milliseconds for each frame: the middle, 95 of 100, and the slowest. */
    private fun measure(what: String, tracks: List<List<SceneClip>>, width: Int = 1080, height: Int = 1920): List<Double> {
        val scene = Scene(width, height, 60, 1, tracks, emptyList())
        val times = ArrayList<Double>()
        GlContext().use {
            Compositor(width, height).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    var start = System.nanoTime()
                    for (frame in 0 until 150) {
                        if (frame == 1) start = System.nanoTime() - 1_000_000_000L / 60
                        // In step with playing, so that preparing has its normal time.
                        val due = start + frame * 1_000_000_000L / 60
                        val wait = (due - System.nanoTime()) / 1_000_000
                        if (wait > 0) Thread.sleep(wait)
                        times += measureNanoTime {
                            renderer.render(scene.frameTimeUs(frame))
                            GLES30.glFinish()
                        } / 1e6
                    }
                }
            }
        }
        val first = times.first()
        val sorted = times.drop(1).sorted()
        report(
            "%-28s first %5.1f, middle %5.1f, 95%% %5.1f, slowest %5.1f ms".format(
                what, first, sorted[sorted.size / 2], sorted[sorted.size * 95 / 100], sorted.last(),
            ),
        )
        return sorted
    }

    @Test
    fun drawsInTime() {
        assumeTrue("Needs a real phone", GlContext().use { VideoCopy.isSupported })
        val clip = SceneClip(video, 0, 4_000_000, id = "a")
        val top = clip.copy(id = "b", sourceInUs = 500_000, scale = Animated(0.5))
        val plain = measure("one 4K clip", listOf(listOf(clip)))
        measure("with a grade", listOf(listOf(clip.copy(grade = Grade(contrast = 0.3f, sharpen = 0.3f)))))
        measure("with denoise", listOf(listOf(clip.copy(grade = Grade(denoise = 0.5f)))))
        measure(
            "with blur and glow",
            listOf(listOf(clip.copy(effects = mapOf("fxBlur" to Animated(0.5), "fxGlow" to Animated(0.5))))),
        )
        measure("two 4K clips", listOf(listOf(clip), listOf(top)))
        measure("three 4K clips", listOf(listOf(clip), listOf(top), listOf(top.copy(id = "c", sourceInUs = 200_000))))
        measure("one 4K clip in a 4K frame", listOf(listOf(clip)), 2160, 3840)
        val cuts = measure(
            "cuts every half second",
            listOf((0 until 5).map { SceneClip(video, it * 500_000L, 500_000, sourceInUs = (4 - it) * 700_000L) }),
        )
        measure(
            "split every half second",
            listOf((0 until 5).map { SceneClip(video, it * 500_000L, 500_000, sourceInUs = it * 500_000L) }),
        )
        assertTrue("middle ${plain[75]} ms", plain[75] < 16)
        assertTrue("slowest at cuts ${cuts.last()} ms", cuts.last() < 100)
    }

    @Test
    fun startsDeepInAFileAtOnce() {
        assumeTrue("Needs a real phone", GlContext().use { VideoCopy.isSupported })
        for (from in listOf(0L, 1_000_000L, 3_500_000L)) {
            measure("starting at $from", listOf(listOf(SceneClip(video, 0, 100_000, sourceInUs = from))))
        }
    }

    @Test
    fun exportsQuickly() {
        assumeTrue("Needs a real phone", GlContext().use { VideoCopy.isSupported })
        val clip = SceneClip(video, 0, 4_000_000)
        for (hdr in listOf(false, true)) {
            val scene = Scene(2160, 3840, 60, 1, listOf(listOf(clip)), listOf(clip), hdr)
            val out = File(files, "uhd_out.mp4")
            out.delete()
            val seconds = measureNanoTime { Exporter.export(scene, out.path) } / 1e9
            report("4 s of 4K60, hdr $hdr: %.1f s, ${out.length() / 1000} kB".format(seconds))
        }
    }
}
