package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaExtractor
import android.opengl.GLES30
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** HDR video, camera log and HDR export. Expected values come from the standards. */
@RunWith(AndroidJUnit4::class)
class ColorTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    private fun clip(name: String): String {
        val file = File(files, name)
        instrumentation.context.assets.open(name).use { from -> file.outputStream().use { from.copyTo(it) } }
        return file.path
    }

    /** Red, green and blue in the middle of four bars, as they are in the frame. */
    private fun bars(clip: SceneClip, hdr: Boolean, timeUs: Long = 500_000): List<FloatArray> {
        val scene = Scene(640, 480, 30, 1, listOf(listOf(clip)), emptyList(), hdr)
        GlContext().use {
            Compositor(640, 480).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    renderer.render(timeUs)
                    val pixel = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
                    return listOf(80, 240, 400, 560).map { x ->
                        GLES30.glReadPixels(x, 240, 1, 1, GLES30.GL_RGBA, GLES30.GL_FLOAT, pixel)
                        FloatArray(3) { pixel.getFloat(it * 4) }
                    }
                }
            }
        }
    }

    private fun check(what: String, got: List<FloatArray>, vararg greys: Double) {
        File(files, "report.txt").appendText("$what: ${got.joinToString { it.joinToString("/") { v -> "%.4f".format(v) } }}\n")
        greys.forEachIndexed { i, grey ->
            for (v in got[i]) assertEquals("$what, bar $i", grey, v.toDouble(), 0.006)
        }
    }

    @Test
    fun hdrVideoLooksRightInANormalFrame() {
        // 75 % of HLG and 203 nits of PQ are both white paper.
        check("hlg", bars(SceneClip(clip("bars_hlg.mp4"), 0, 1_000_000), false), 0.561, 0.912, 1.0, 0.0)
        check("pq", bars(SceneClip(clip("bars_pq.mp4"), 0, 1_000_000), false), 0.744, 0.912, 1.0, 0.0)
    }

    @Test
    fun anHdrFrameKeepsHdrVideoAsItIs() {
        check("hlg", bars(SceneClip(clip("bars_hlg.mp4"), 0, 1_000_000), true), 0.5, 0.75, 1.0, 0.0)
        check("pq", bars(SceneClip(clip("bars_pq.mp4"), 0, 1_000_000), true), 0.629, 0.75, 1.0, 0.0)
        // Normal white becomes white paper, not the brightest light.
        val bitmap = Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        val file = File(files, "white.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        check("white", bars(SceneClip(file.path, 0, 1_000_000, isImage = true), true), 0.75, 0.75, 0.75, 0.75)
    }

    @Test
    fun cameraLogBecomesNormal() {
        val clip = SceneClip(clip("bars_olog.mp4"), 0, 1_000_000, footage = Footage.camera("oLog"))
        // 18 % grey is 41 % of BT.709 and 38 % of HLG.
        check("normal", bars(clip, false), 0.409)
        check("hdr", bars(clip, true), 0.378)
        val white = bars(clip, false)[1][0]
        assertTrue("white $white", white in 0.84f..0.92f)
        val flat = bars(clip.copy(footage = null), false)
        assertTrue("left alone ${flat[0][0]}", flat[0][0] in 0.47f..0.51f)
    }

    @Test
    fun knowsWhereEachCameraPutsGrey() {
        // Levels of 18 % grey from the makers' own papers.
        fun counted(level: Double) = (level * 1023 - 64) / 876
        for ((name, level) in mapOf(
            "oLog" to 0.4907, "oLog2" to 0.4883, "appleLog" to 0.4883,
            "sLog3" to counted(420.0 / 1023), "vLog" to counted(433.0 / 1023),
            "cLog3" to counted(0.3434), "logC3" to 0.3910, "logC4" to 0.2784,
            "fLog" to counted(470.0 / 1023), "fLog2" to counted(400.0 / 1023),
            "nLog" to counted(372.0 / 1023),
        )) {
            val light = Footage.camera(name).light
            assertEquals(name, 0.18, light[Math.round(level * 1023).toInt()].toDouble(), 0.004)
            assertTrue("$name rises", light.toList().zipWithNext().all { (a, b) -> b >= a })
            // White stays white in every set of colours.
            for (hdr in listOf(true, false)) {
                val m = Footage.camera(name).toFrame(hdr)
                for (row in 0 until 3) assertEquals(name, 1.0f, m[row] + m[row + 3] + m[row + 6], 0.001f)
            }
        }
        // From ITU-R BT.2087.
        assertArrayEquals(
            floatArrayOf(1.6605f, -0.1246f, -0.0182f, -0.5876f, 1.1329f, -0.1006f, -0.0728f, -0.0083f, 1.1187f),
            Footage.HLG.toFrame(false), 0.0006f,
        )
    }

    @Test
    fun copiesOriginalsExactly() {
        val path = clip("counter.mp4")
        assertTrue(OriginalCopy.isPossible(path, 0))
        assertTrue("a picture that stands alone", OriginalCopy.isPossible(path, 1_000_000))
        assertTrue("others need earlier ones", !OriginalCopy.isPossible(path, 500_000))
        val out = File(files, "copy.mp4")
        for ((from, length) in listOf(0L to 700_000L, 1_000_000L to 500_000L)) {
            out.delete()
            OriginalCopy.run(path, from, length, out.path) { true }
            val copied = samples(out.path, 0, Long.MAX_VALUE)
            val original = samples(path, from, from + length)
            // A picture after the end can stay, if one before it needs it.
            assertTrue("${copied.size} of ${original.size}", copied.size - original.size in 0..2)
            for ((time, bytes) in original) {
                assertTrue("same at $time", bytes.contentEquals(copied.minBy { kotlin.math.abs(it.first - time) }.second))
            }
        }
        assertTrue(!OriginalCopy.isPossible(File(files, "white.png").path, 0))
    }

    /** The stored pictures of a video, with their time after [from]. */
    private fun samples(path: String, from: Long, until: Long): List<Pair<Long, ByteArray>> {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)
        extractor.selectTrack(0)
        val found = ArrayList<Pair<Long, ByteArray>>()
        while (extractor.sampleTrackIndex >= 0) {
            val data = ByteBuffer.allocate(extractor.sampleSize.toInt())
            extractor.readSampleData(data, 0)
            if (extractor.sampleTime in from until until) found += extractor.sampleTime - from to data.array()
            extractor.advance()
        }
        extractor.release()
        return found
    }

    @Test
    fun exportsHdr() {
        assumeTrue("No HDR encoder", EncoderChoice.find(640, 480, 30f, hdr = true) != null)
        val scene = Scene(
            640, 480, 30, 1,
            listOf(listOf(SceneClip(clip("bars_hlg.mp4"), 0, 1_000_000))), emptyList(), hdr = true,
        )
        val out = File(files, "hdr.mp4")
        out.delete()
        Exporter.export(scene, out.path)
        // Read as HLG: the file must say so itself.
        check("export", bars(SceneClip(out.path, 0, 1_000_000), true), 0.5, 0.75, 1.0, 0.0)
    }

    @Test
    fun improvedCopiesKeepTheirColours() {
        assumeTrue("No HDR encoder", EncoderChoice.find(640, 480, 30f, hdr = true) != null)
        val target = File(files, "improved.mp4").path
        fun improve(name: String, isLog: Boolean = false): String {
            Remake.make(Footing(clip(name), false, 0, 1_000_000), target, isLog, { true }) { w, h, _ -> NoiseEraser(w, h, 1f) }
            return target
        }
        check("improved hlg", bars(SceneClip(improve("bars_hlg.mp4"), 0, 1_000_000), true), 0.5, 0.75, 1.0, 0.0)
        assertTrue(probeMedia(target)!!.isHdr)
        check("improved pq", bars(SceneClip(improve("bars_pq.mp4"), 0, 1_000_000), true), 0.629, 0.75, 1.0, 0.0)
        // Log levels stay as the camera wrote them, and become normal only when they are shown.
        val log = SceneClip(improve("bars_olog.mp4", isLog = true), 0, 1_000_000, footage = Footage.camera("oLog"))
        check("improved log", bars(log, false), 0.409)
        check("improved log in hdr", bars(log, true), 0.378)
    }
}
