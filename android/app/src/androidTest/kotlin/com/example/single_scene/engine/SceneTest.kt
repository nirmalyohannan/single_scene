package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.opengl.GLES30
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

@RunWith(AndroidJUnit4::class)
class SceneTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    private fun clip(name: String): String {
        val file = File(files, name)
        instrumentation.context.assets.open(name).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        return file.path
    }

    private fun image(): String {
        val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(Color.rgb(20, 200, 90))
        val file = File(files, "green.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return file.path
    }

    private fun scene(video: List<SceneClip>, audio: List<SceneClip> = emptyList()) =
        Scene(320, 240, 30, 1, listOf(video), audio)

    private fun near(expected: Int, actual: Int, what: String) = assertTrue(
        "$what: expected ${Integer.toHexString(expected)}, got ${Integer.toHexString(actual)}",
        abs(Color.red(expected) - Color.red(actual)) < 12 &&
            abs(Color.green(expected) - Color.green(actual)) < 12 &&
            abs(Color.blue(expected) - Color.blue(actual)) < 12,
    )

    /** Strength of one frequency, 0 to 1. */
    private fun tone(samples: FloatArray, hertz: Double): Double {
        var re = 0.0
        var im = 0.0
        val n = samples.size / 2
        for (i in 0 until n) {
            val angle = 2 * PI * hertz * i / AudioMixer.RATE
            re += samples[i * 2] * cos(angle)
            im += samples[i * 2] * sin(angle)
        }
        return 2 * hypot(re, im) / n
    }

    @Test
    fun probesMedia() {
        val upright = probeMedia(clip("rotated.mp4"))!!
        assertEquals("video", upright.kind)
        assertEquals(180 to 320, upright.width to upright.height)
        assertFalse(upright.hasAudio)
        val withSound = probeMedia(clip("tone.mp4"))!!
        assertTrue(withSound.hasAudio)
        assertTrue(abs(withSound.durationUs - 3_000_000) < 60_000)
        assertEquals("image", probeMedia(image())!!.kind)
        val text = File(files, "text.txt").apply { writeText("not media") }
        assertNull(probeMedia(text.path))
        assertNull(probeMedia("${files.path}/missing.mp4"))
    }

    /** Renders one frame and reads it without any encoder or decoder in between. */
    private fun <T> rendered(scene: Scene, timeUs: Long = 0, read: ((Int, Int) -> Int) -> T): T =
        GlContext().use {
            Compositor(scene.width, scene.height).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    renderer.render(timeUs)
                    val pixel = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
                    read { x, y ->
                        GLES30.glReadPixels(
                            x, scene.height - 1 - y, 1, 1, GLES30.GL_RGBA, GLES30.GL_FLOAT, pixel,
                        )
                        fun level(i: Int) = (pixel.getFloat(i * 4) * 255).roundToInt().coerceIn(0, 255)
                        Color.rgb(level(0), level(1), level(2))
                    }
                }
            }
        }

    private fun assertColor(expected: Int, actual: Int, what: String) = assertTrue(
        "$what: expected ${Integer.toHexString(expected)}, got ${Integer.toHexString(actual)}",
        listOf(Color::red, Color::green, Color::blue).all { abs(it(expected) - it(actual)) <= 3 },
    )

    @Test
    fun rotatedVideoStandsUpright() {
        // The clip is stored on its side: red must end up at the top, blue below.
        rendered(scene(listOf(SceneClip(clip("rotated.mp4"), 0, 200_000)))) { pixel ->
            assertColor(Color.RED, pixel(160, 40), "top")
            assertColor(Color.BLUE, pixel(160, 200), "bottom")
            assertColor(Color.BLACK, pixel(20, 120), "side bar")
        }
    }

    @Test
    fun usesTheMatrixStatedInTheFile() {
        // Each clip is the same red, stored with a different matrix and in a
        // size for which guessing would pick the wrong one.
        for (name in listOf("red_bt709.mp4", "red_smpte170m.mp4", "red_bt2020nc.mp4")) {
            rendered(scene(listOf(SceneClip(clip(name), 0, 200_000)))) { pixel ->
                assertColor(Color.rgb(200, 30, 30), pixel(160, 120), name)
            }
        }
    }

    @Test
    fun cutsImagesAndSound() {
        val tone = clip("tone.mp4")
        val out = File(files, "scene_out.mp4").path
        Exporter.export(
            scene(
                video = listOf(
                    SceneClip(tone, 0, 1_000_000),
                    SceneClip(image(), 1_000_000, 1_000_000, isImage = true),
                ),
                audio = listOf(SceneClip(tone, 0, 1_000_000)),
            ),
            out,
        )
        val facts = probeMedia(out)!!
        assertTrue("duration ${facts.durationUs}", abs(facts.durationUs - 2_000_000) < 40_000)
        assertTrue(facts.hasAudio)
        MediaMetadataRetriever().use { r ->
            r.setDataSource(out)
            val frame = r.getFrameAtTime(1_500_000, MediaMetadataRetriever.OPTION_CLOSEST)!!
            near(Color.rgb(20, 200, 90), frame.getPixel(160, 120), "image")
        }
        // Read the exported sound back.
        val check = scene(emptyList(), listOf(SceneClip(out, 0, 2_000_000)))
        AudioMixer(check).use { mixer ->
            val samples = FloatArray(AudioMixer.RATE)
            mixer.mix(12_000, samples)
            assertTrue("tone ${tone(samples, 1000.0)}", tone(samples, 1000.0) > 0.09)
            assertTrue("other ${tone(samples, 1500.0)}", tone(samples, 1500.0) < 0.002)
            mixer.mix(60_000, samples)
            assertTrue("silence", samples.all { abs(it) < 0.002 })
        }
    }

    @Test
    fun mixesVolumeSpeedAndOffset() {
        val tone = clip("tone.mp4")
        val samples = FloatArray(AudioMixer.RATE)
        fun mix(clip: SceneClip, first: Long): FloatArray {
            AudioMixer(scene(emptyList(), listOf(clip))).use { it.mix(first, samples) }
            return samples
        }
        val normal = tone(mix(SceneClip(tone, 0, 2_000_000), 4_800), 1000.0)
        val half = tone(mix(SceneClip(tone, 0, 2_000_000, volume = 0.5f), 4_800), 1000.0)
        assertEquals(0.5, half / normal, 0.01)
        // The clip is stored at 44.1 kHz; double speed must raise 1 kHz to 2 kHz.
        val fast = mix(SceneClip(tone, 0, 1_000_000, speed = 2.0), 4_800)
        assertTrue(tone(fast, 2000.0) > normal * 0.95)
        assertTrue(tone(fast, 1000.0) < normal * 0.02)
        // The tone in the file changes to 400 Hz after 2 seconds.
        val later = mix(SceneClip(tone, 0, 900_000, sourceInUs = 2_050_000), 4_800)
        assertTrue(tone(later, 400.0) > normal * 0.5)
        assertTrue(tone(later, 1000.0) < normal * 0.02)
    }

    @Test
    fun cancelLeavesNoFile() {
        val out = File(files, "cancelled.mp4").apply { delete() }
        val clips = listOf(SceneClip(image(), 0, 1_000_000, isImage = true))
        assertThrows(CancellationException::class.java) {
            Exporter.export(scene(clips), out.path) { it < 0.3f }
        }
        assertFalse(out.exists())
        assertFalse(File("${out.path}.partial").exists())
    }

    @Test
    fun impossibleSizesAreExplained() {
        assertNull(EncoderChoice.find(20_000, 20_000, 30f))
        val huge = scene(listOf(SceneClip(image(), 0, 100_000, isImage = true)))
            .copy(width = 20_000, height = 20_000)
        val error = assertThrows(IllegalStateException::class.java) {
            Exporter.export(huge, File(files, "huge.mp4").path)
        }
        assertTrue("${error.message}", error.message!!.contains("20000 × 20000"))
    }
}
