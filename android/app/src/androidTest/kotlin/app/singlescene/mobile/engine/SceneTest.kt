package app.singlescene.mobile.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.SurfaceTexture
import android.media.MediaMetadataRetriever
import android.opengl.GLES30
import android.view.Surface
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
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.CancellationException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

@RunWith(AndroidJUnit4::class)
class SceneTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val files = instrumentation.targetContext.filesDir

    init {
        TextLayout.assets = instrumentation.targetContext.assets
    }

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
                    // Reading the whole frame once is much quicker than each pixel.
                    val pixels = ByteBuffer.allocateDirect(scene.width * scene.height * 16)
                        .order(ByteOrder.nativeOrder())
                    GLES30.glReadPixels(
                        0, 0, scene.width, scene.height, GLES30.GL_RGBA, GLES30.GL_FLOAT, pixels,
                    )
                    read { x, y ->
                        val at = ((scene.height - 1 - y) * scene.width + x) * 16
                        fun level(i: Int) = (pixels.getFloat(at + i * 4) * 255).roundToInt().coerceIn(0, 255)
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
    fun givesStillsAsPictures() {
        val scene = scene(listOf(SceneClip(clip("rotated.mp4"), 0, 200_000)))
        val stills = stillsOf(scene, listOf(100_000, 0, 5_000_000))
        val pictures = stills.map { BitmapFactory.decodeByteArray(it, 0, it.size) }
        assertEquals(listOf(320 to 240), pictures.map { it.width to it.height }.distinct())
        for (picture in pictures.take(2)) {
            // JPEG is not exact.
            assertTrue(Color.red(picture.getPixel(160, 40)) > 240 && Color.blue(picture.getPixel(160, 40)) < 15)
            assertTrue(Color.blue(picture.getPixel(160, 200)) > 240 && Color.red(picture.getPixel(160, 200)) < 15)
        }
        assertColor(Color.BLACK, pictures[2].getPixel(160, 120), "after the end")
    }

    @Test
    fun drawsAContactSheet() {
        val scene = scene(listOf(SceneClip(clip("rotated.mp4"), 0, 200_000)))
        val sheet = contactSheetOf(scene, listOf(0, 100_000, 5_000_000), listOf("0:00.0", "0:00.1", "0:05.0"), 2)
        val picture = BitmapFactory.decodeByteArray(sheet, 0, sheet.size)
        assertEquals(640 to 536, picture.width to picture.height)
        // Red is at the top of both pictures in the first row. The third is black.
        assertTrue(Color.red(picture.getPixel(160, 68)) > 240)
        assertTrue(Color.red(picture.getPixel(480, 68)) > 240)
        assertColor(Color.BLACK, picture.getPixel(160, 268 + 68), "after the end")
        val label = (0 until 80).any { Color.green(picture.getPixel(it, 14)) > 200 }
        assertTrue("label", label)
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
        val half = tone(mix(SceneClip(tone, 0, 2_000_000, volume = Animated(0.5)), 4_800), 1000.0)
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

    /** A 64 by 64 image with red, green, blue and white quarters. */
    private fun quarters(): String {
        val colors = listOf(Color.RED, Color.GREEN, Color.BLUE, Color.WHITE)
        val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
        for (y in 0 until 64) for (x in 0 until 64) {
            bitmap.setPixel(x, y, colors[x / 32 + y / 32 * 2])
        }
        val file = File(files, "quarters.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return file.path
    }

    @Test
    fun placesTurnsCropsAndMirrors() {
        val image = SceneClip(quarters(), 0, 1_000_000, isImage = true)
        fun check(clip: SceneClip, vararg points: Triple<Int, Int, Int>) =
            rendered(scene(listOf(clip))) { pixel ->
                for ((x, y, color) in points) assertColor(color, pixel(x, y), "$x,$y")
            }
        // Fitted: 240 by 240, from x = 40.
        check(image, Triple(60, 20, Color.RED), Triple(260, 220, Color.WHITE))
        // Half size, moved a quarter of the frame right and up.
        val small = image.copy(
            scale = Animated(0.5), x = Animated(0.25), y = Animated(-0.25),
        )
        check(
            small,
            Triple(200, 10, Color.RED), Triple(290, 110, Color.WHITE),
            Triple(160, 60, Color.BLACK), Triple(240, 130, Color.BLACK),
        )
        // A quarter turn clockwise brings the lower left corner to the top left.
        check(
            image.copy(rotation = Animated(90.0)),
            Triple(60, 20, Color.BLUE), Triple(260, 20, Color.RED),
            Triple(260, 220, Color.GREEN),
        )
        check(image.copy(flipX = true), Triple(60, 20, Color.GREEN), Triple(60, 220, Color.WHITE))
        check(image.copy(flipY = true), Triple(60, 20, Color.BLUE), Triple(260, 220, Color.GREEN))
        // Only the green quarter, filling the frame's height.
        val green = image.copy(crop = Crop(left = 0.5f, bottom = 0.5f))
        check(green, Triple(50, 10, Color.GREEN), Triple(270, 230, Color.GREEN))
    }

    @Test
    fun turnsStoredSidewaysVideoTheRightWay() {
        // Cropping happens on the upright picture: its top half is red.
        val clip = SceneClip(clip("rotated.mp4"), 0, 200_000, crop = Crop(bottom = 0.6f))
        rendered(scene(listOf(clip))) { pixel ->
            assertColor(Color.RED, pixel(160, 50), "top")
            assertColor(Color.RED, pixel(160, 190), "bottom")
        }
    }

    @Test
    fun blendsLayers() {
        val base = SceneClip(image(), 0, 1_000_000, isImage = true)
        val top = SceneClip(quarters(), 0, 1_000_000, isImage = true, opacity = Animated(0.5))
        // Over rgb(20, 200, 90), looking at the red quarter.
        for ((blend, expected) in listOf(
            "normal" to Color.rgb(138, 100, 45),
            "add" to Color.rgb(148, 200, 90),
            "screen" to Color.rgb(138, 200, 90),
            "multiply" to Color.rgb(20, 100, 45),
            "overlay" to Color.rgb(30, 172, 45),
            "softLight" to Color.rgb(41, 178, 61),
            "hardLight" to Color.rgb(137, 100, 45),
            "lighten" to Color.rgb(137, 200, 90),
            "darken" to Color.rgb(20, 100, 45),
            "dodge" to Color.rgb(137, 200, 90),
            "burn" to Color.rgb(20, 100, 45),
            "difference" to Color.rgb(127, 200, 90),
            "color" to Color.rgb(137, 163, 108),
            "luminosity" to Color.rgb(10, 136, 59),
        )) {
            val layers = Scene(
                240, 240, 30, 1, listOf(listOf(base), listOf(top.copy(blend = blend))), emptyList(),
            )
            rendered(layers) { assertColor(expected, it(20, 20), blend) }
        }
    }

    @Test
    fun roundsCorners() {
        val image = SceneClip(quarters(), 0, 1_000_000, isImage = true)
        fun corner(clip: SceneClip) = rendered(scene(listOf(clip))) { pixel -> listOf(42 to 2, 277 to 2, 42 to 237, 277 to 237).map { (x, y) -> pixel(x, y) } }
        // A square from 40 to 280 in the frame.
        assertTrue("square", corner(image).none { it == Color.BLACK })
        val round = image.copy(corners = Animated(1.0))
        rendered(scene(listOf(round))) { pixel ->
            // A circle with a radius of 120 around the middle.
            for ((x, y) in listOf(70 to 30, 250 to 30, 70 to 210, 250 to 210)) assertColor(Color.BLACK, pixel(x, y), "outside")
            assertColor(Color.RED, pixel(82, 42), "inside")
            assertColor(Color.RED, pixel(155, 3), "the top")
            assertColor(Color.WHITE, pixel(238, 198), "inside")
        }
        // Also with effects, selections and cropping, which draw it in another way.
        val all = mapOf("maskWidth" to Animated(3.0), "maskHeight" to Animated(3.0))
        val area = SceneArea(MaskShape("rectangle"), all, Grade(light = floatArrayOf(2f, 2f, 2f)))
        for (clip in listOf(
            image.copy(corners = Animated(0.3), effects = mapOf("fxGrain" to Animated(0.01))),
            image.copy(corners = Animated(0.3), areas = listOf(area)),
            image.copy(corners = Animated(0.3), flipX = true),
        )) assertTrue("$clip", corner(clip).all { Color.red(it) + Color.green(it) + Color.blue(it) < 12 })
        // What is below shows through.
        val below = SceneClip(quarters(), 0, 1_000_000, isImage = true, id = "b", rotation = Animated(180.0))
        rendered(Scene(320, 240, 30, 1, listOf(listOf(below), listOf(round)), emptyList())) { pixel ->
            assertColor(Color.WHITE, pixel(50, 10), "below")
            assertColor(Color.RED, pixel(82, 42), "on top")
        }
    }

    /** The same case as in placement_test.dart. */
    @Test
    fun tiltsInSpace() {
        val image = SceneClip(quarters(), 0, 1_000_000, isImage = true)
        rendered(scene(listOf(image.copy(tiltY = Animated(60.0))))) { pixel ->
            assertColor(Color.BLACK, pixel(70, 120), "left of it")
            assertColor(Color.RED, pixel(90, 5), "the near side is larger than the frame")
            assertColor(Color.GREEN, pixel(200, 40), "the far side")
            assertColor(Color.BLACK, pixel(200, 15), "above the far side")
            assertColor(Color.BLACK, pixel(215, 120), "right of it")
            // The middle of the picture stays where it is, so the near half is wider.
            assertColor(Color.RED, pixel(152, 60), "left of the middle")
            assertColor(Color.GREEN, pixel(168, 60), "right of the middle")
        }
        rendered(scene(listOf(image.copy(scale = Animated(0.5), skewX = Animated(45.0))))) { pixel ->
            // A square from 100 to 220 whose upper edge is pushed 60 to the left.
            assertColor(Color.RED, pixel(60, 65), "upper left")
            assertColor(Color.BLACK, pixel(200, 65), "upper right")
            assertColor(Color.WHITE, pixel(260, 175), "lower right")
        }
    }

    @Test
    fun shadowsAndBoxesFollowTheirSettings() {
        // White words with a red shadow. Returns where the middle of the red is and how much there is.
        val style = TextStyle("HHH", size = 0.2f, shadowColor = "#FF0000", shadowBlur = 0f, shadowDistance = 0f)
        fun red(style: TextStyle, timeUs: Long = 1_000_000): Triple<Double, Double, Double> = rendered(
            Scene(320, 240, 30, 1, listOf(listOf(SceneClip("", 0, 2_000_000, id = "t", text = style))), emptyList()), timeUs,
        ) { pixel ->
            var sum = 0.0
            var across = 0.0
            var down = 0.0
            for (x in 0 until 320) for (y in 0 until 240) {
                val much = pixel(x, y).let { (Color.red(it) - Color.green(it)) / 255.0 }
                sum += much
                across += much * x
                down += much * y
            }
            Triple(across / maxOf(sum, 1e-6), down / maxOf(sum, 1e-6), sum)
        }
        val none = red(style).third
        assertTrue("behind the letters: $none", none < 80)
        val right = red(style.copy(shadowDistance = 0.9f, shadowAngle = 0f))
        val below = red(style.copy(shadowDistance = 0.9f, shadowAngle = 90f))
        val middle = red(style.copy(shadowSpread = 1f))
        assertEquals("middle", 159.5, middle.first, 1.5)
        assertTrue("spread ${middle.third}", middle.third > 500)
        // All of the letters: 0.9 of 48 pixels away.
        assertEquals("below", middle.second + 43, below.second, 2.0)
        assertEquals("below", 159.5, below.first, 1.0)
        assertTrue("right $right", right.first > 165 && abs(right.second - middle.second) < 2)
        assertTrue("larger", red(style.copy(shadowSize = 1.5f)).third > 500)
        // A blur moves it around, but it stays the same.
        val soft = style.copy(shadowDistance = 1f, shadowBlur = 0.3f)
        assertEquals("blur", red(soft.copy(shadowBlur = 0f)).third, red(soft).third, below.third * 0.12)
        assertEquals("half", below.third / 2, red(style.copy(shadowColor = "#80FF0000", shadowDistance = 0.9f)).third, below.third * 0.05)
        // It comes with the letters.
        for (motion in listOf("letters", "words", "type", "lines", "wipe", "lettersFall")) {
            val moved = style.copy(shadowDistance = 0.9f, motionIn = motion, motionUs = 800_000)
            assertEquals(motion, 0.0, red(moved, 0).third, 1.0)
            assertEquals("$motion over", below.third, red(moved, 1_000_000).third, 1.0)
        }
        // A box ends where its room says.
        fun isBox(style: TextStyle, x: Int, y: Int) = rendered(
            Scene(320, 240, 30, 1, listOf(listOf(SceneClip("", 0, 2_000_000, id = "t", text = style))), emptyList()), 1_000_000,
        ) { Color.red(it(x, y)) > 200 }
        val box = TextStyle("HHH", size = 0.2f, color = "#0000FF", shadow = false, background = "#FF0000", boxRound = 0f)
        val words = TextLayout(box, 4f / 3).let { (it.width - 0.7f * 200) / 1000 * 240 / 2 }
        for ((room, edge) in listOf(0.35f to 16.8f, 0f to 0f, 1f to 48f)) {
            val x = 160 - words - edge
            assertTrue("inside $room", isBox(box.copy(boxRoom = room), Math.round(x) + 2, 120))
            assertFalse("outside $room", isBox(box.copy(boxRoom = room), Math.round(x) - 3, 120))
        }
        // Spacing makes it wider or higher.
        fun size(style: TextStyle) = TextLayout(style, 4f / 3).let { it.width to it.height }
        // Newer Androids add nothing at the ends.
        assertTrue("spacing", size(box.copy(letterSpacing = 0.1f)).first - size(box).first in 38f..62f)
        val two = box.copy(text = "H\nH")
        assertTrue(size(two.copy(lineSpacing = 2f)).second > size(two).second + 150)
    }

    @Test
    fun clipsAppearAndLeaveAlone() {
        val green = Color.rgb(20, 200, 90)
        val below = SceneClip(image(), 0, 3_000_000, isImage = true)
        val white = File(files, "white.png").also { file ->
            val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
            bitmap.eraseColor(Color.WHITE)
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
        fun at(kind: String, timeUs: Long, x: Int): Int {
            val clip = SceneClip(
                white.path, 1_000_000, 2_000_000, isImage = true,
                intro = kind, introUs = 800_000, outro = kind, outroUs = 800_000,
            )
            return rendered(Scene(240, 240, 30, 1, listOf(listOf(below), listOf(clip)), emptyList()), timeUs) { it(x, 120) }
        }
        val kinds = listOf(
            "dissolve", "blur", "slide", "slideRight", "slideUp", "slideDown", "cover", "whip", "whipUp", "zoomIn", "zoomOut",
            "spin", "wipe", "wipeRight", "wipeUp", "wipeDown", "diagonal", "doors", "circle", "clock", "blinds", "glitch",
            "pixels", "ripple",
        )
        for (kind in kinds) {
            assertColor(green, at(kind, 1_000_000, 120), "$kind before")
            assertColor(Color.WHITE, at(kind, 2_000_000, 120), "$kind between")
            val last = at(kind, 2_999_000, 120)
            assertTrue("$kind after: ${Integer.toHexString(last)}", Color.red(last) < 60)
        }
        for (kind in listOf("white", "flash")) assertColor(Color.WHITE, at(kind, 2_000_000, 120), kind)
        assertColor(Color.rgb(137, 227, 172), at("dissolve", 1_400_000, 120), "half there")
        assertColor(Color.rgb(137, 227, 172), at("dissolve", 2_600_000, 120), "half gone")
        // In from the right and on to the left, slower where it stops.
        assertColor(green, at("slide", 1_400_000, 50), "slide in")
        assertColor(Color.WHITE, at("slide", 1_400_000, 70), "slide in")
        assertColor(Color.WHITE, at("slide", 2_600_000, 170), "slide out")
        assertColor(green, at("slide", 2_600_000, 190), "slide out")
        for ((time, x) in listOf(1_600_000L to 50, 2_400_000L to 190)) assertColor(green, at("wipe", time, x), "wipe $time")
        for ((time, x) in listOf(1_600_000L to 70, 2_400_000L to 170)) assertColor(Color.WHITE, at("wipe", time, x), "wipe $time")
    }

    @Test
    fun followsKeyframesInSourceTime() {
        // At double speed, source time 1 s is reached after half a second.
        val clip = SceneClip(
            image(), 0, 2_000_000, speed = 2.0, isImage = true,
            opacity = Animated(Triple(0L, 0.0, "linear"), Triple(2_000_000L, 1.0, "linear")),
        )
        rendered(scene(listOf(clip)), 500_000) {
            assertColor(Color.rgb(10, 100, 45), it(160, 120), "halfway")
        }
        rendered(scene(listOf(clip)), 1_500_000) {
            assertColor(Color.rgb(20, 200, 90), it(160, 120), "after")
        }
        assertEquals(0.5, Animated(Triple(0L, 0.0, "easeInOut"), Triple(10L, 1.0, "hold")).at(5), 1e-9)
        assertEquals(0.0, Animated(Triple(0L, 0.0, "hold"), Triple(10L, 1.0, "hold")).at(9), 1e-9)
    }

    @Test
    fun shrinkingFineDetailGivesItsAverage() {
        // One-pixel stripes, shown 10 times smaller, must become even grey.
        val bitmap = Bitmap.createBitmap(1200, 1200, Bitmap.Config.ARGB_8888)
        for (x in 0 until 1200) for (y in 0 until 1200) {
            bitmap.setPixel(x, y, if (x % 2 == 0) Color.WHITE else Color.BLACK)
        }
        val file = File(files, "stripes.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val clip = SceneClip(file.path, 0, 1_000_000, isImage = true, scale = Animated(0.47))
        rendered(scene(listOf(clip))) { pixel ->
            for (x in 130..190 step 7) assertColor(Color.rgb(128, 128, 128), pixel(x, 120), "x $x")
        }
    }

    @Test
    fun fadesAndAnimatesVolume() {
        val tone = clip("tone.mp4")
        val samples = FloatArray(9_600)
        /** Level of a tenth of a second around [middle]. */
        fun level(clip: SceneClip, middle: Long): Double {
            AudioMixer(scene(emptyList(), listOf(clip))).use { it.mix(middle - 2_400, samples) }
            return tone(samples, 1000.0)
        }
        val plain = SceneClip(tone, 0, 2_000_000)
        val full = level(plain, 48_000)
        val faded = plain.copy(fadeInUs = 2_000_000)
        assertEquals(0.5, level(faded, 48_000) / full, 0.02)
        val moving = plain.copy(
            volume = Animated(Triple(0L, 0.0, "linear"), Triple(1_000_000L, 1.0, "linear")),
        )
        assertEquals(0.25, level(moving, 12_000) / full, 0.02)
        assertEquals(1.0, level(moving, 60_000) / full, 0.02)
    }

    @Test
    fun transitionsMixBothClips() {
        val green = SceneClip(image(), 0, 1_000_000, isImage = true)
        val red = File(files, "red.png").also { file ->
            val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
            bitmap.eraseColor(Color.rgb(200, 0, 0))
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
        fun at(kind: String, timeUs: Long, x: Int): Int {
            val next = SceneClip(
                red.path, 1_000_000, 1_000_000, isImage = true,
                transition = kind, transitionHalfUs = 400_000,
            )
            val scene = Scene(240, 240, 30, 1, listOf(listOf(green, next)), emptyList())
            return rendered(scene, timeUs) { it(x, 120) }
        }
        val a = Color.rgb(20, 200, 90)
        val b = Color.rgb(200, 0, 0)
        val kinds = listOf(
            "dissolve", "black", "white", "flash", "blur", "slide", "slideRight", "slideUp", "slideDown", "cover", "whip",
            "whipUp", "zoomIn", "zoomOut", "spin", "wipe", "wipeRight", "wipeUp", "wipeDown", "diagonal", "doors",
            "circle", "clock", "blinds", "glitch", "pixels", "ripple",
        )
        for (kind in kinds) {
            assertColor(a, at(kind, 599_000, 120), "$kind before")
            assertColor(b, at(kind, 1_400_000, 120), "$kind after")
        }
        // A quarter of the way, still in the first clip.
        assertColor(Color.rgb(65, 150, 68), at("dissolve", 800_000, 120), "dissolve")
        assertColor(Color.rgb(10, 100, 45), at("black", 800_000, 120), "black")
        for (kind in listOf("slide", "wipe")) {
            assertColor(a, at(kind, 800_000, 170), "$kind left")
            assertColor(b, at(kind, 800_000, 190), "$kind right")
        }
        assertColor(Color.BLACK, at("black", 1_000_000, 120), "middle of black")
        assertColor(Color.WHITE, at("white", 1_000_000, 120), "middle of white")
        assertColor(Color.WHITE, at("flash", 1_000_000, 120), "middle of a flash")
        // The next clip comes from the left, or from the middle.
        for (kind in listOf("slideRight", "wipeRight")) {
            assertColor(b, at(kind, 800_000, 50), "$kind left")
            assertColor(a, at(kind, 800_000, 70), "$kind right")
        }
        for (kind in listOf("doors", "circle")) {
            assertColor(b, at(kind, 1_000_000, 120), "$kind middle")
            assertColor(a, at(kind, 1_000_000, 10), "$kind side")
        }
        assertColor(b, at("clock", 1_000_000, 170), "clock right")
        assertColor(a, at("clock", 1_000_000, 70), "clock left")
        // Pictures that fill the frame leave no black anywhere, also when they are small or turned.
        for (kind in listOf("whip", "whipUp", "zoomIn", "zoomOut", "spin", "blur", "ripple", "pixels", "glitch")) {
            for (time in listOf(800_000L, 950_000L, 1_050_000L, 1_200_000L)) {
                for (x in listOf(2, 120, 237)) {
                    val c = at(kind, time, x)
                    assertTrue("$kind at $time, $x: ${Integer.toHexString(c)}", Color.red(c) + Color.green(c) > 190)
                }
            }
        }
    }

    /** A quick turn of a small picture on an upper track must not fill the rest with copies of it. */
    @Test
    fun movesAreNotMirroredOnUpperTracks() {
        val small = SceneClip(image(), 0, 1_000_000, isImage = true, scale = Animated(0.2))
        val next = small.copy(id = "n", startUs = 1_000_000, transition = "zoomIn", transitionHalfUs = 400_000)
        val scene = Scene(240, 240, 30, 1, listOf(emptyList(), listOf(small.copy(id = "s"), next)), emptyList())
        rendered(scene, 1_010_000) { assertColor(Color.BLACK, it(200, 120), "beside it") }
    }

    /** Which frame of counter.mp4 is shown at each of [times]. */
    private fun shownFrames(clip: SceneClip, times: List<Long>): List<Int> {
        val scene = scene(listOf(clip))
        val pixel = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        GlContext().use {
            Compositor(320, 240).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    return times.map { time ->
                        renderer.render(time)
                        GLES30.glReadPixels(160, 120, 1, 1, GLES30.GL_RGBA, GLES30.GL_FLOAT, pixel)
                        ((pixel.getFloat(0) * 219 + 16 - 20) / 3).roundToInt()
                    }
                }
            }
        }
    }

    @Test
    fun playsBackwardsFreezesAndFollowsCurves() {
        val counter = clip("counter.mp4")
        fun frame(i: Int) = i * 1_000_000L / 30 + 1
        val whole = SceneClip(counter, 0, 2_000_000, mediaDurationUs = 2_000_000)
        val all = (0 until 60).toList()
        assertEquals(all, shownFrames(whole, all.map(::frame)))
        val back = whole.copy(reversed = true)
        assertEquals(all.reversed(), shownFrames(back, all.map(::frame)))
        // Jumping around, as when scrubbing.
        val jumps = listOf(50, 10, 11, 9, 40, 0, 59, 30, 29, 31)
        assertEquals(jumps, shownFrames(whole, jumps.map(::frame)))
        assertEquals(jumps.map { 59 - it }, shownFrames(back, jumps.map(::frame)))
        assertEquals(
            listOf(17, 17, 17),
            shownFrames(whole.copy(freezeUs = frame(17)), listOf(0, 500_000, 1_900_000)),
        )
        // From 1x to 3x over the clip: v(t) = e^t, so the clock is e^t - 1.
        val curve = Retime(doubleArrayOf(0.0, 2e6), doubleArrayOf(1.0, 3.0))
        val shown = shownFrames(whole.copy(retime = curve), listOf(0, 500_000, 1_000_000))
        assertEquals(listOf(0, 19, 51), shown)
    }

    @Test
    fun playsSoundBackwardsWithoutGaps() {
        // 1 kHz until 2 s, then 400 Hz until 3 s.
        val tone = SceneClip(
            clip("tone.mp4"), 0, 3_000_000, reversed = true, mediaDurationUs = 3_000_000,
        )
        val samples = FloatArray(4_800 * 2)
        AudioMixer(scene(emptyList(), listOf(tone))).use { mixer ->
            for (i in 0 until 30) {
                mixer.mix(i * 4_800L, samples)
                if (i in listOf(0, 9, 10, 29)) continue // Edges of the file and of the tones.
                val hertz = if (i < 10) 400.0 else 1000.0
                assertEquals("tenth $i", 0.125, tone(samples, hertz), 0.002)
            }
        }
    }

    /** A mono sound file whose samples come from [level], given in seconds. */
    private fun sound(name: String, seconds: Double, rate: Int = 44_100, level: (Double) -> Double): String {
        val count = (seconds * rate).toInt()
        val bytes = ByteBuffer.allocate(44 + count * 2).order(ByteOrder.LITTLE_ENDIAN)
        bytes.put("RIFF".toByteArray()).putInt(36 + count * 2).put("WAVEfmt ".toByteArray())
        bytes.putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
        bytes.put("data".toByteArray()).putInt(count * 2)
        for (i in 0 until count) {
            bytes.putShort((level(i / rate.toDouble()) * 32767).roundToInt().coerceIn(-32768, 32767).toShort())
        }
        return File(files, name).apply { writeBytes(bytes.array()) }.path
    }

    @Test
    fun noticesNewSoundsUnderOthers() {
        // A drum twice a second from 0.25 s on, under a steady note.
        val path = sound("drums.wav", 6.0) { t ->
            val since = (t - 0.25).mod(0.5)
            val drum = if (t < 0.25) 0.0 else 0.6 * exp(-since * 25) * sin(2 * PI * 70 * since)
            drum + 0.2 * sin(2 * PI * 440 * t)
        }
        val onsets = Onsets.measure(path)
        assertEquals(600f, onsets.size.toFloat(), 2f)
        assertTrue("start: ${onsets[0]}", onsets[0] > 0)
        val loudest = onsets.drop(2).max()
        for (beat in 1..10) {
            val at = 25 + beat * 50
            val near = (at - 1..at + 3).maxOf { onsets[it] }
            assertTrue("beat $beat: $near of $loudest", near > 0.6f * loudest)
            val between = (at + 15..at + 40).maxOf { onsets[it] }
            assertTrue("after beat $beat: $between of $loudest", between < 0.15f * loudest)
        }
        assertEquals(0, Onsets.measure(clip("counter.mp4")).size)
    }

    @Test
    fun measuresTheWaveform() {
        val peaks = Waveform.measure(clip("tone.mp4")).map { it.toInt() and 0xFF }
        assertTrue("length ${peaks.size}", peaks.size in 298..306)
        // The tone has a level of 0.125, which is 32 of 255.
        for (i in 5 until 295) if (i !in 195..205) assertTrue("$i: ${peaks[i]}", peaks[i] in 30..33)
        assertEquals(0, Waveform.measure(clip("counter.mp4")).size)
    }

    /** What [grade] makes of one colour. */
    private fun gradedColor(color: Int, grade: Grade, x: Int = 160, y: Int = 120): Int {
        val file = File(files, "plain.png")
        val bitmap = Bitmap.createBitmap(320, 240, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(color)
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val clip = SceneClip(file.path, 0, 1_000_000, isImage = true, grade = grade)
        return rendered(scene(listOf(clip))) { it(x, y) }
    }

    private fun assertClose(expected: Int, actual: Int, what: String) = assertTrue(
        "$what: expected ${Integer.toHexString(expected)}, got ${Integer.toHexString(actual)}",
        abs(Color.red(expected) - Color.red(actual)) <= 1 &&
            abs(Color.green(expected) - Color.green(actual)) <= 1 &&
            abs(Color.blue(expected) - Color.blue(actual)) <= 1,
    )

    @Test
    fun gradesColours() {
        fun grey(level: Int) = Color.rgb(level, level, level)
        val skin = Color.rgb(200, 150, 120)
        val hsl = FloatArray(24)
        val curves = FloatArray(768) { 1 - (it / 3) / 255f }

        // A grade of only neutral values must not change anything.
        for (color in listOf(skin, Color.BLACK, Color.WHITE, Color.BLUE, grey(7))) {
            val neutral = Grade(hsl = hsl, curves = FloatArray(768) { (it / 3) / 255f })
            assertClose(color, gradedColor(color, neutral), "neutral")
        }
        // One stop doubles the light: 100 * 2^(1 / 2.4) = 133.5.
        assertClose(grey(133), gradedColor(grey(100), Grade(light = floatArrayOf(2f, 2f, 2f))), "exposure")
        for (color in listOf(Color.BLACK, Color.WHITE)) {
            val tones = Grade(brightness = 0.7f, contrast = 0.8f, highlights = -1f, shadows = 1f)
            assertClose(color, gradedColor(color, tones), "ends stay")
        }
        assertClose(grey(255 - 60), gradedColor(grey(60), Grade(curves = curves)), "curve")
        // 0.2126 * 200 + 0.7152 * 150 + 0.0722 * 120 = 158.5
        assertClose(grey(158), gradedColor(skin, Grade(saturation = -1f)), "black and white")
        val lift = Grade(lift = floatArrayOf(0.2f, 0f, 0f))
        assertClose(Color.rgb(51, 0, 0), gradedColor(Color.BLACK, lift), "lift black")
        assertClose(Color.WHITE, gradedColor(Color.WHITE, lift), "lift white")
        val half = Grade(curves = curves, strength = 0.5f)
        assertClose(grey(127), gradedColor(grey(60), half), "strength")

        // Only blue: green stays, blue turns towards purple, grey stays.
        hsl[5 * 3] = 1f
        assertClose(Color.GREEN, gradedColor(Color.GREEN, Grade(hsl = hsl)), "other hue")
        assertClose(grey(90), gradedColor(grey(90), Grade(hsl = hsl)), "grey")
        val purple = gradedColor(Color.BLUE, Grade(hsl = hsl))
        assertTrue("purple ${Integer.toHexString(purple)}", Color.red(purple) > 60 && Color.blue(purple) > 200)

        val dark = gradedColor(grey(200), Grade(vignette = 1f), x = 1, y = 1)
        assertTrue("corner", Color.red(dark) < 80)
        assertClose(grey(200), gradedColor(grey(200), Grade(vignette = 1f)), "middle")
    }

    /** The app has the same formulas for matching photos: grading_test.dart expects the same colours. */
    @Test
    fun gradesAsTheAppExpects() {
        fun two(vararg powers: Double) = FloatArray(3) { Math.pow(2.0, powers[it]).toFloat() }
        val grade = Grade(
            light = floatArrayOf(1.38748f, 1.32636f, 1.05151f), brightness = -0.2f, contrast = 0.3f, highlights = -0.4f,
            shadows = 0.3f, whites = 0.2f, blacks = 0.25f, fade = 0.2f, saturation = -0.2f, vibrance = 0.3f,
            lift = floatArrayOf(-0.025f, 0.005f, 0.02f), gamma = two(-0.1, 0.04, 0.06), gain = two(0.12, 0.0, -0.12),
        )
        for ((from, to) in listOf(
            Color.rgb(200, 150, 120) to Color.rgb(226, 153, 101), Color.rgb(40, 60, 90) to Color.rgb(52, 71, 95),
            Color.rgb(128, 128, 128) to Color.rgb(151, 132, 109), Color.rgb(90, 200, 60) to Color.rgb(102, 204, 59),
        )) assertClose(to, gradedColor(from, grade), Integer.toHexString(from))
    }

    @Test
    fun tonesNeverSwapDarkAndLight() {
        val tones = listOf(-1f, 1f).flatMap { v ->
            listOf(
                Grade(highlights = v), Grade(shadows = v), Grade(whites = v),
                Grade(blacks = v), Grade(contrast = v), Grade(brightness = v),
            )
        }
        // 18 greys side by side, from black to white.
        val greys = drawing("greys") { x, _ -> grey(minOf(x / 17, 17) * 15) }
        for ((i, grade) in tones.withIndex()) {
            val levels = rendered(scene(listOf(greys.copy(grade = grade)))) { pixel ->
                (0..17).map { Color.red(pixel(it * 17 + 8, 120)) }
            }
            assertEquals("grade $i: $levels", levels.sorted(), levels)
        }
    }

    @Test
    fun givesPixelsForTheScopes() {
        val scene = scene(listOf(SceneClip(quarters(), 0, 1_000_000, isImage = true)))
        GlContext().use {
            Compositor(320, 240).use { compositor ->
                SceneRenderer(scene, compositor).use { renderer ->
                    renderer.render(0)
                    val full = compositor.pixels(320, 240)
                    val small = compositor.pixels(80, 60)
                    fun at(bytes: ByteArray, width: Int, x: Int, y: Int) = Color.rgb(
                        bytes[(y * width + x) * 4].toInt() and 0xFF,
                        bytes[(y * width + x) * 4 + 1].toInt() and 0xFF,
                        bytes[(y * width + x) * 4 + 2].toInt() and 0xFF,
                    )
                    for ((x, y) in listOf(100 to 60, 220 to 60, 100 to 180, 220 to 180)) {
                        val expected = rendered(scene) { it(x, y) }
                        assertColor(expected, at(full, 320, x, y), "$x,$y")
                        assertColor(expected, at(small, 80, x / 4, y / 4), "small $x,$y")
                    }
                }
            }
        }
    }

    private fun cube(name: String, text: String) = File(files, name).apply { writeText(text) }.path

    @Test
    fun usesColourTables() {
        fun table(size: Int, entry: (Float, Float, Float) -> String) = buildString {
            append("\uFEFFTITLE \"Test\"\n# comment\nLUT_3D_SIZE $size\n")
            for (b in 0 until size) for (g in 0 until size) for (r in 0 until size) {
                val n = size - 1f
                append(entry(r / n, g / n, b / n)).append("\r\n")
            }
        }
        val color = Color.rgb(200, 90, 40)
        val same = cube("same.cube", table(5) { r, g, b -> "$r $g $b" })
        assertClose(color, gradedColor(color, Grade(lutPath = same)), "unchanged")
        // Swaps red and blue, which also proves the order of the entries.
        val swap = cube("swap.cube", table(3) { r, g, b -> "$b $g $r" })
        assertClose(Color.rgb(40, 90, 200), gradedColor(color, Grade(lutPath = swap)), "swapped")
        assertClose(
            Color.rgb(120, 90, 120), gradedColor(color, Grade(lutPath = swap, lutStrength = 0.5f)), "half",
        )
        // The order matters: red is removed before or after the swap.
        val noRed = floatArrayOf(-1f, 0f, 0f)
        assertClose(
            Color.rgb(40, 90, 0), gradedColor(color, Grade(lutPath = swap, offset = noRed)), "after",
        )
        assertClose(
            Color.rgb(0, 90, 200),
            gradedColor(color, Grade(lutPath = swap, lutFirst = true, offset = noRed)), "first",
        )
        val row = cube("row.cube", "LUT_1D_SIZE 3\n1 0 0\n0.5 0.5 0.5\n0 1 1\n")
        assertClose(Color.rgb(55, 90, 40), gradedColor(color, Grade(lutPath = row)), "1D")
        val wide = cube("wide.cube", "DOMAIN_MAX 2 2 2\nLUT_1D_SIZE 2\n0 0 0\n1 1 1\n")
        assertClose(Color.rgb(100, 45, 20), gradedColor(color, Grade(lutPath = wide)), "range")
    }

    @Test
    fun explainsBadColourTables() {
        for ((text, part) in listOf(
            "hello" to "not a .cube",
            "" to "not a .cube",
            "LUT_3D_SIZE 2\n0 0 0\n" to "1 of 8",
            "LUT_1D_SIZE 2\n0 0 0\n0 x 0\n" to "Line 3",
            "LUT_3D_SIZE 900\n" to "900",
        )) {
            val message = runCatching { Lut.parse(text.lineSequence()) }.exceptionOrNull()?.message
            assertTrue("$text: $message", message?.contains(part) == true)
        }
    }

    @Test
    fun previewShowsItsFirstSceneAtOnce() {
        val texture = SurfaceTexture(false).apply { setDefaultBufferSize(320, 240) }
        val surface = Surface(texture)
        val events = LinkedBlockingQueue<Any>()
        val player = PreviewPlayer(
            surface, 320, 240, onPosition = { time, _ -> events.add(time) }, onError = events::add,
        )
        try {
            player.setScene(scene(listOf(SceneClip(image(), 0, 1_000_000, isImage = true))), 500_000)
            assertEquals(500_000L, events.poll(5, TimeUnit.SECONDS))
            val pixels = LinkedBlockingQueue<Any>()
            player.scopePixels { pixels.add(it ?: "none") }
            val map = pixels.poll(5, TimeUnit.SECONDS) as Map<*, *>
            val bytes = map["bytes"] as ByteArray
            assertEquals((map["width"] as Int) * (map["height"] as Int) * 4, bytes.size)
            player.seek(100_000)
            assertEquals(100_000L, events.poll(5, TimeUnit.SECONDS))
        } finally {
            player.close()
            surface.release()
            texture.release()
        }
    }

    @Test
    fun thumbnailsShowTheRightMoment() {
        // Frame n has the brightness 20 + 3n, and every 30th is a key frame.
        fun brightness(timeUs: Long, reachUs: Long): Int {
            val jpeg = thumbnailOf(clip("counter.mp4"), timeUs, 96, reachUs)!!
            val picture = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
            return Color.green(picture.getPixel(picture.width / 2, picture.height / 2))
        }
        val exact = brightness(500_000, 200_000)
        assertTrue("$exact", exact in 47..67)
        val near = brightness(900_000, 500_000)
        assertTrue("$near", near in 100..120)
    }

    @Test
    fun previewGoesOnPlayingAtAnotherSize() {
        val textures = listOf(320 to 240, 1280 to 960).map { (w, h) ->
            SurfaceTexture(false).apply { setDefaultBufferSize(w, h) }
        }
        val surfaces = textures.map(::Surface)
        val events = LinkedBlockingQueue<Any>()
        val player = PreviewPlayer(
            surfaces[0], 320, 240, onPosition = { time, on -> events.add(time to on) }, onError = events::add,
        )
        try {
            player.setScene(scene(listOf(SceneClip(image(), 0, 3_000_000, isImage = true))), 0)
            player.play()
            Thread.sleep(400)
            player.resize(surfaces[1], 1280, 960)
            val pixels = LinkedBlockingQueue<Any>()
            player.scopePixels { pixels.add(it ?: "none") }
            assertTrue(pixels.poll(5, TimeUnit.SECONDS) is Map<*, *>)
            Thread.sleep(400)
            player.pause()
            Thread.sleep(200)
            val seen = events.map { it as Pair<*, *> }
            assertTrue("starts once", seen.dropWhile { it.second == false }.dropLast(1).all { it.second == true })
            val times = seen.map { it.first as Long }
            assertEquals(times.sorted(), times)
            assertTrue("$times", times.last() > 500_000)
        } finally {
            player.close()
            surfaces.forEach(Surface::release)
            textures.forEach(SurfaceTexture::release)
        }
    }

    @Test
    fun showsAndPlaysNestedTimelines() {
        val inner = Scene(
            640, 480, 25, 1,
            listOf(
                listOf(
                    SceneClip(quarters(), 0, 1_000_000, id = "a", isImage = true),
                    SceneClip(image(), 1_000_000, 1_000_000, id = "b", isImage = true),
                ),
            ),
            listOf(SceneClip(clip("tone.mp4"), 500_000, 1_500_000)),
        )
        // Starts half a second into it, and is moved to the right half.
        val outer = SceneClip(
            "timeline:x", 1_000_000, 1_500_000, sourceInUs = 500_000, nested = inner,
            scale = Animated(0.5), x = Animated(0.25),
        )
        rendered(scene(listOf(outer)), 1_100_000) { pixel ->
            assertColor(Color.BLACK, pixel(60, 120), "beside it")
            // The picture is square, so the nested frame has black sides.
            for ((x, y, color) in listOf(
                Triple(220, 90, Color.RED), Triple(260, 90, Color.GREEN),
                Triple(220, 150, Color.BLUE), Triple(260, 150, Color.WHITE),
            )) assertColor(color, pixel(x, y), "at $x, $y")
        }
        rendered(scene(listOf(outer)), 1_600_000) { assertColor(Color.rgb(20, 200, 90), it(240, 120), "later") }
        // A timeline in a timeline in a timeline, with a grade on the way.
        val invert = Grade(curves = FloatArray(768) { 1 - (it / 3) / 255f })
        val middle = scene(listOf(SceneClip("timeline:x", 0, 2_000_000, nested = inner, grade = invert)))
        rendered(scene(listOf(SceneClip("timeline:y", 0, 2_000_000, nested = middle)))) {
            assertColor(Color.CYAN, it(100, 60), "twice nested")
        }

        fun heard(clip: SceneClip, first: Long) = FloatArray(9_600).also { out ->
            AudioMixer(scene(emptyList(), listOf(clip))).use { it.mix(first, out) }
        }
        val plain = tone(heard(SceneClip(clip("tone.mp4"), 0, 1_500_000), 24_000), 1000.0)
        assertEquals(plain, tone(heard(outer, 72_000), 1000.0), plain * 0.01)
        assertEquals("over the end", 0.0, tone(heard(outer.copy(sourceInUs = 3_000_000), 72_000), 1000.0), 0.001)
        val fast = outer.copy(speed = 2.0, durationUs = 700_000)
        assertEquals("fast", plain, tone(heard(fast, 60_000), 2000.0), plain * 0.05)
        assertEquals("same notes", plain, tone(heard(fast.copy(keepPitch = true), 60_000), 1000.0), plain * 0.1)
    }

    /** A simple drawing that the model takes for a person. */
    private fun somebody(): String {
        val bitmap = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.scale(2f, 2f)
        canvas.drawColor(Color.rgb(120, 160, 200))
        val paint = Paint().apply { isAntiAlias = true }
        fun oval(l: Float, t: Float, r: Float, b: Float, color: Int) =
            canvas.drawOval(l, t, r, b, paint.apply { this.color = color })
        oval(60f, 130f, 196f, 330f, Color.rgb(60, 60, 110))
        paint.color = Color.rgb(205, 160, 130)
        canvas.drawRect(112f, 110f, 144f, 150f, paint)
        oval(92f, 40f, 164f, 130f, Color.rgb(215, 170, 140))
        paint.color = Color.rgb(50, 35, 25)
        canvas.drawArc(90f, 34f, 166f, 110f, 180f, 180f, false, paint)
        for (x in listOf(113f, 137f)) oval(x, 78f, x + 8, 84f, Color.rgb(30, 30, 30))
        paint.color = Color.rgb(150, 60, 60)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 3f
        canvas.drawArc(112f, 92f, 144f, 116f, 20f, 140f, false, paint)
        val file = File(files, "somebody.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return file.path
    }

    @Test
    fun cutsPeopleOut() {
        val behind = SceneClip(image(), 0, 1_000_000, id = "behind", isImage = true, scale = Animated(4.0))
        val person = SceneClip(somebody(), 0, 1_000_000, id = "person", isImage = true, onlyPeople = true)
        fun at(clip: SceneClip, x: Int, y: Int) =
            rendered(Scene(256, 256, 30, 1, listOf(listOf(behind), listOf(clip)), emptyList())) { it(x, y) }
        val green = Color.rgb(20, 200, 90)
        assertColor(Color.rgb(60, 60, 110), at(person, 128, 200), "body")
        assertColor(Color.rgb(215, 170, 140), at(person, 128, 66 + 24), "face")
        assertColor(green, at(person, 20, 20), "background")
        assertColor(green, at(person, 230, 90), "beside")
        // The answer must follow the picture when it is cropped, mirrored or part of a timeline.
        val cropped = person.copy(crop = Crop(left = 0.5f), flipX = true)
        assertColor(Color.rgb(60, 60, 110), at(cropped, 180, 200), "cropped body")
        assertColor(green, at(cropped, 80, 20), "cropped background")
        val nested = Scene(256, 256, 30, 1, listOf(listOf(person.copy(onlyPeople = false))), emptyList())
        val inside = SceneClip("timeline:p", 0, 1_000_000, nested = nested, onlyPeople = true)
        assertColor(green, at(inside, 20, 20), "nested background")
        assertColor(Color.rgb(60, 60, 110), at(inside, 128, 200), "nested body")
        GlContext().use {
            ImagePicture(somebody()).use { picture ->
                PersonFinder().use { finder ->
                    PersonMask().use { mask ->
                        finder.find(picture, null, false, mask)
                        val start = System.nanoTime()
                        repeat(20) { finder.find(picture, null, false, mask) }
                        File(files, "report.txt").appendText("finding people: ${(System.nanoTime() - start) / 20_000_000} ms\n")
                    }
                }
            }
        }
    }

    @Test
    fun keepsOnlyTheMainPeople() {
        val likely = FloatArray(32 * 32)
        fun box(x: Int, y: Int, w: Int, h: Int, value: Float) {
            for (j in y until y + h) for (i in x until x + w) likely[j * 32 + i] = value
        }
        box(1, 1, 12, 20, 0.3f)
        box(2, 2, 10, 18, 0.9f)
        box(20, 2, 8, 10, 0.8f)
        box(20, 24, 3, 3, 0.8f)
        MainPeople.keep(likely, 32)
        fun at(x: Int, y: Int) = likely[y * 32 + x]
        assertEquals("soft edge", 0.3f, at(1, 1))
        assertEquals("largest", 0.9f, at(5, 5))
        assertEquals("a second one", 0.8f, at(22, 5))
        assertEquals("far behind", 0f, at(21, 25))
    }

    @Test
    fun gradesOnlyAColourRange() {
        val invert = FloatArray(768) { 1 - (it / 3) / 255f }
        fun range(vararg v: Float) = Grade(curves = invert, range = v)
        val blue = range(240f, 20f, 0f, 0.1f, 0f, 1f, 0f)
        assertClose(Color.YELLOW, gradedColor(Color.BLUE, blue), "inside")
        for (color in listOf(Color.RED, Color.GREEN, Color.WHITE, Color.rgb(90, 90, 90))) {
            assertClose(color, gradedColor(color, blue), "outside")
        }
        // Red is at both ends of the circle of hues.
        val red = range(355f, 20f, 0f, 0f, 0f, 1f, 0f)
        assertClose(Color.CYAN, gradedColor(Color.RED, red), "across 0 degrees")
        val others = range(240f, 20f, 0f, 0.1f, 0f, 1f, 1f)
        assertClose(Color.BLUE, gradedColor(Color.BLUE, others), "inverted inside")
        assertClose(Color.CYAN, gradedColor(Color.RED, others), "inverted outside")
        val dark = range(0f, 180f, 0f, 0f, 0f, 0.4f, 0f)
        assertClose(Color.rgb(205, 205, 205), gradedColor(Color.rgb(50, 50, 50), dark), "dark grey")
        assertClose(Color.rgb(200, 200, 200), gradedColor(Color.rgb(200, 200, 200), dark), "light grey")
        val shown = Grade(range = blue.range, showRange = true, strength = 0f)
        assertClose(Color.BLUE, gradedColor(Color.BLUE, shown), "shown inside")
        assertClose(Color.rgb(70, 70, 70), gradedColor(Color.rgb(200, 200, 200), shown), "shown outside")
    }

    @Test
    fun colourLayersGradeWhatIsBelow() {
        val invert = Grade(curves = FloatArray(768) { 1 - (it / 3) / 255f })
        val bottom = SceneClip(quarters(), 0, 1_000_000, isImage = true)
        val layer = SceneClip("", 0, 1_000_000, id = "layer", isAdjustment = true, grade = invert)
        val dot = SceneClip(image(), 0, 1_000_000, isImage = true, scale = Animated(0.1))
        fun at(x: Int, y: Int, vararg tracks: SceneClip) =
            rendered(Scene(320, 240, 30, 1, tracks.map { listOf(it) }, emptyList())) { it(x, y) }
        // Each quarter is a different colour, so this also proves it is not upside down.
        for ((x, y) in listOf(100 to 60, 220 to 60, 100 to 180, 220 to 180)) {
            val plain = at(x, y, bottom)
            val inverted = Color.rgb(255 - Color.red(plain), 255 - Color.green(plain), 255 - Color.blue(plain))
            assertClose(inverted, at(x, y, bottom, layer), "$x,$y")
            assertClose(plain, at(x, y, bottom, layer.copy(opacity = Animated(0.0))), "hidden $x,$y")
        }
        // What is above the layer keeps its colour.
        assertClose(Color.rgb(20, 200, 90), at(160, 120, bottom, layer, dot), "above")
    }

    @Test
    fun masksShowOnlyTheirPart() {
        // Drawn 240 pixels wide in the middle of the frame.
        val plain = SceneClip(image(), 0, 1_000_000, isImage = true)
        val green = Color.rgb(20, 200, 90)
        fun masked(name: String, inverted: Boolean = false, change: SceneClip.() -> SceneClip = { this }) =
            plain.copy(
                mask = MaskShape(name, inverted), maskWidth = Animated(0.5), maskHeight = Animated(0.5),
            ).change()
        fun check(what: String, clip: SceneClip, inside: List<Pair<Int, Int>>, outside: List<Pair<Int, Int>>) =
            rendered(scene(listOf(clip))) { pixel ->
                for ((x, y) in inside) assertColor(green, pixel(x, y), "$what $x,$y")
                for ((x, y) in outside) assertColor(Color.BLACK, pixel(x, y), "$what $x,$y")
            }
        val circle = listOf(160 to 120, 216 to 120, 160 to 64)
        val around = listOf(224 to 120, 160 to 56, 210 to 70)
        check("circle", masked("circle"), circle, around)
        check("outside", masked("circle", true), around, circle)
        check(
            "moved", masked("circle") { copy(maskX = Animated(0.25), maskY = Animated(-0.25)) },
            listOf(220 to 60, 270 to 60), listOf(160 to 120, 150 to 60),
        )
        check("line", masked("line"), listOf(160 to 100, 50 to 115), listOf(160 to 125, 270 to 230))
        check("band", masked("band"), listOf(50 to 64, 270 to 176), listOf(160 to 56, 160 to 184))
        val box = masked("rectangle") { copy(maskHeight = Animated(0.25)) }
        check("rectangle", box, listOf(104 to 94, 216 to 146), listOf(160 to 86, 96 to 120))
        check(
            "turned", box.copy(maskRotation = Animated(90.0)),
            listOf(160 to 64, 134 to 176), listOf(104 to 120, 126 to 120),
        )
        check("round", box.copy(maskRound = Animated(1.0)), listOf(104 to 120), listOf(104 to 94))
        check(
            "with the clip", masked("line") { copy(rotation = Animated(90.0)) },
            // A quarter turn clockwise takes the top to the right.
            listOf(180 to 120), listOf(140 to 120),
        )
        // A drawn triangle: its right angle is at the lower left.
        val drawn = plain.copy(
            mask = MaskShape("free", points = listOf(-0.25f, -0.25f, -0.25f, 0.25f, 0.25f, 0.25f)),
            maskWidth = Animated(0.5), maskHeight = Animated(0.5),
        )
        check("drawn", drawn, listOf(106 to 174, 104 to 80, 150 to 150), listOf(96 to 120, 170 to 100, 210 to 70, 120 to 186))
        check(
            "drawn, larger and turned",
            drawn.copy(maskWidth = Animated(1.0), maskHeight = Animated(1.0), maskRotation = Animated(180.0)),
            listOf(260 to 10, 200 to 60), listOf(60 to 200, 100 to 140),
        )
        check(
            "drawn, outside", drawn.copy(mask = drawn.mask!!.copy(inverted = true)),
            listOf(96 to 120, 170 to 100, 50 to 10, 270 to 230), listOf(106 to 174, 150 to 150),
        )
        rendered(scene(listOf(masked("line") { copy(maskFeather = Animated(0.5)) }))) { pixel ->
            val levels = listOf(65, 90, 119, 150, 175).map { Color.green(pixel(160, it)) }
            assertEquals(levels.sortedDescending(), levels)
            assertTrue("soft: $levels", levels[2] in 95..108)
        }
    }

    @Test
    fun areasChangeOnlyTheirPart() {
        val invert = Grade(curves = FloatArray(768) { 1 - (it / 3) / 255f })
        val plain = SceneClip(image(), 0, 1_000_000, id = "a", isImage = true)
        val green = Color.rgb(20, 200, 90)
        val pink = Color.rgb(235, 55, 165)
        val half = mapOf("maskWidth" to Animated(0.5), "maskHeight" to Animated(0.5))
        fun area(name: String, inverted: Boolean = false, grade: Grade? = invert, props: Map<String, Animated> = half) =
            SceneArea(MaskShape(name, inverted), props, grade)
        fun check(what: String, clip: SceneClip, vararg expected: Triple<Int, Int, Int>) =
            rendered(scene(listOf(clip))) { pixel ->
                for ((x, y, color) in expected) assertClose(color, pixel(x, y), "$what $x,$y")
            }
        val circle = plain.copy(areas = listOf(area("circle")))
        // The picture is 240 pixels wide, with black beside it.
        check(
            "circle", circle,
            Triple(160, 120, pink), Triple(216, 120, pink), Triple(224, 120, green), Triple(160, 56, green),
            Triple(20, 120, Color.BLACK),
        )
        check(
            "inverted", plain.copy(areas = listOf(area("circle", true))),
            Triple(160, 120, green), Triple(224, 120, pink), Triple(20, 120, Color.BLACK),
        )
        check(
            "over the grade", circle.copy(grade = invert),
            Triple(160, 120, green), Triple(224, 120, pink),
        )
        check(
            "one over another", plain.copy(areas = listOf(area("circle"), area("line", props = emptyMap()))),
            Triple(160, 100, green), Triple(160, 140, pink), Triple(60, 100, pink), Triple(60, 140, green),
        )
        // It goes where the clip goes.
        check(
            "moved with the clip", circle.copy(scale = Animated(0.5), x = Animated(0.25), rotation = Animated(30.0)),
            Triple(240, 120, pink), Triple(266, 120, pink), Triple(272, 120, green), Triple(160, 120, Color.BLACK),
        )
        check(
            "see-through", circle.copy(opacity = Animated(0.5)),
            Triple(160, 120, Color.rgb(118, 28, 83)), Triple(224, 120, Color.rgb(10, 100, 45)),
        )
        check(
            "in what a mask leaves", circle.copy(mask = MaskShape("line")),
            Triple(160, 100, pink), Triple(160, 140, Color.BLACK), Triple(224, 100, green),
        )
        val moving = half + ("maskX" to Animated.from(listOf(listOf(0, -0.25, "linear"), listOf(1_000_000, 0.25, "linear")), 0.0))
        rendered(scene(listOf(plain.copy(areas = listOf(area("circle", props = moving))))), 500_000) { pixel ->
            assertClose(pink, pixel(160, 120), "halfway")
            assertClose(green, pixel(224, 120), "beside it")
        }

        // Effects: large pixels mix the four colours only inside.
        val sharp = rendered(scene(listOf(SceneClip(quarters(), 0, 1_000_000, isImage = true)))) { p ->
            listOf(p(158, 60), p(158, 200))
        }
        rendered(
            scene(
                listOf(
                    SceneClip(
                        quarters(), 0, 1_000_000, isImage = true,
                        areas = listOf(area("line", grade = null, props = mapOf("fxBlur" to Animated(1.0)))),
                    ),
                ),
            ),
        ) { p ->
            assertTrue("blurred above", abs(Color.red(p(158, 60)) - Color.red(sharp[0])) > 40)
            assertClose(sharp[1], p(158, 200), "sharp below")
        }
    }

    @Test
    fun anAreaCanBeThePeople() {
        val invert = Grade(curves = FloatArray(768) { 1 - (it / 3) / 255f })
        val clip = SceneClip(somebody(), 0, 1_000_000, id = "p", isImage = true)
        fun seen(clip: SceneClip) = rendered(Scene(256, 256, 30, 1, listOf(listOf(clip)), emptyList())) { p ->
            listOf(p(128, 220), p(20, 40))
        }
        fun inverted(color: Int) = Color.rgb(255 - Color.red(color), 255 - Color.green(color), 255 - Color.blue(color))
        val (body, sky) = seen(clip)
        fun people(outside: Boolean) = clip.copy(
            // Also over a strong grade, which changes the colours that the edge goes by.
            areas = listOf(SceneArea(MaskShape("people", outside), emptyMap(), invert)),
        )
        val inside = seen(people(false))
        assertClose(inverted(body), inside[0], "the person")
        assertClose(sky, inside[1], "the sky")
        val outside = seen(people(true))
        assertClose(body, outside[0], "the person stays")
        assertClose(inverted(sky), outside[1], "the sky changes")
        val graded = seen(people(false).copy(grade = invert))
        assertClose(body, graded[0], "twice inverted")
        assertClose(inverted(sky), graded[1], "once inverted")
    }

    @Test
    fun aMaskOnAColourLayerLimitsTheGrade() {
        val invert = Grade(curves = FloatArray(768) { 1 - (it / 3) / 255f })
        val bottom = SceneClip(image(), 0, 1_000_000, isImage = true)
        val layer = SceneClip(
            "", 0, 1_000_000, id = "layer", isAdjustment = true, grade = invert,
            mask = MaskShape("line"),
        )
        rendered(Scene(320, 240, 30, 1, listOf(listOf(bottom), listOf(layer)), emptyList())) { pixel ->
            assertClose(Color.rgb(235, 55, 165), pixel(160, 100), "above the line")
            assertClose(Color.rgb(20, 200, 90), pixel(160, 140), "below the line")
        }
    }

    @Test
    fun greenScreenDisappearsAndPeopleStay() {
        val screen = Color.rgb(40, 170, 80)
        val shadow = Color.rgb(20, 85, 40)
        val skin = Color.rgb(205, 150, 125)
        val grey = Color.rgb(128, 128, 128)
        // Skin lit by the screen.
        val spilled = Color.rgb(150, 165, 110)
        val bitmap = Bitmap.createBitmap(320, 240, Bitmap.Config.ARGB_8888)
        val colors = listOf(screen, shadow, skin, grey, spilled)
        for (x in 0 until 320) for (y in 0 until 240) bitmap.setPixel(x, y, colors[x / 64])
        val file = File(files, "screen.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val back = File(files, "red.png")
        bitmap.eraseColor(Color.RED)
        back.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val key = ChromaKey(40 / 255f, 170 / 255f, 80 / 255f, spill = 1f)
        val person = SceneClip(file.path, 0, 1_000_000, isImage = true, key = key)
        val behind = SceneClip(back.path, 0, 1_000_000, isImage = true)
        for (grade in listOf(null, Grade(denoise = 0.5f))) {
            val tracks = listOf(listOf(behind), listOf(person.copy(grade = grade)))
            rendered(Scene(320, 240, 30, 1, tracks, emptyList())) { pixel ->
                assertColor(Color.RED, pixel(32, 120), "screen")
                assertColor(Color.RED, pixel(96, 120), "shadow")
                assertColor(skin, pixel(160, 120), "skin")
                assertColor(grey, pixel(224, 120), "grey")
                val cleaned = pixel(288, 120)
                assertTrue(
                    "skin is redder than green again: ${Integer.toHexString(cleaned)}",
                    Color.red(cleaned) - Color.green(cleaned) > 8,
                )
            }
        }
    }

    private fun drawing(name: String, color: (Int, Int) -> Int): SceneClip {
        val bitmap = Bitmap.createBitmap(320, 240, Bitmap.Config.ARGB_8888)
        for (x in 0 until 320) for (y in 0 until 240) bitmap.setPixel(x, y, color(x, y))
        val file = File(files, "$name.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return SceneClip(file.path, 0, 4_000_000, isImage = true)
    }

    private fun SceneClip.with(vararg effects: Pair<String, Double>) =
        copy(effects = effects.associate { (name, amount) -> name to Animated(amount) })

    private fun grey(level: Int) = Color.rgb(level, level, level)

    @Test
    fun theEffectStepItselfChangesNothing() {
        val below = drawing("below") { x, _ -> grey(x / 4) }
        val top = drawing("top") { x, y -> Color.rgb(x / 2, y, if (x < 100 && y < 60) 200 else 20) }
            .copy(scale = Animated(0.7), x = Animated(0.1), rotation = Animated(20.0), opacity = Animated(0.6))
        for (blend in listOf("normal", "add", "screen", "multiply")) {
            fun pixels(clip: SceneClip) = rendered(
                Scene(320, 240, 30, 1, listOf(listOf(below), listOf(clip)), emptyList()),
            ) { pixel -> (0 until 320 step 9).flatMap { x -> (0 until 240 step 9).map { y -> pixel(x, y) } } }
            val plain = pixels(top.copy(blend = blend))
            val passed = pixels(top.copy(blend = blend).with("fxLines" to 0.0001))
            for ((a, b) in plain.zip(passed)) assertClose(a, b, blend)
        }
    }

    @Test
    fun blurIsTheSameInEverySize() {
        val edge = drawing("edge") { x, _ -> if (x < 160) Color.BLACK else Color.WHITE }
        val at = listOf(100, 140, 152, 160, 168, 180, 220)
        for (amount in listOf(0.1, 0.5, 1.0)) {
            val clip = edge.with("fxBlur" to amount)
            val small = rendered(scene(listOf(clip))) { pixel -> at.map { Color.red(pixel(it, 120)) } }
            val large = rendered(Scene(1280, 960, 30, 1, listOf(listOf(clip)), emptyList())) { pixel ->
                at.map { Color.red(pixel(it * 4 + 2, 480)) }
            }
            // An edge under a normal blur follows the error function.
            val expected = at.map { x ->
                val z = ((x + 0.5 - 160) / (0.04 * amount * 240)).coerceIn(-5.0, 5.0)
                (0..2000).sumOf { exp(-0.5 * (z - it * 0.005) * (z - it * 0.005)) } * 0.005 / sqrt(2 * PI) * 255
            }
            for (i in at.indices) {
                assertEquals("$amount small ${at[i]}", expected[i], small[i].toDouble(), 10.0)
                assertEquals("$amount large ${at[i]}", expected[i], large[i].toDouble(), 10.0)
            }
        }
    }

    @Test
    fun glowPixelsAndSplitDoWhatTheySay() {
        val square = drawing("square") { x, y -> if (x in 140..179 && y in 100..139) Color.WHITE else Color.BLACK }
        rendered(scene(listOf(square.with("fxGlow" to 1.0)))) { pixel ->
            assertColor(Color.WHITE, pixel(160, 120), "light itself")
            assertTrue("shines", Color.red(pixel(184, 120)) > 40)
            assertColor(Color.BLACK, pixel(20, 20), "far away")
        }
        rendered(scene(listOf(square.with("fxSplit" to 1.0)))) { pixel ->
            // 4.8 pixels to each side.
            assertColor(Color.RED, pixel(182, 120), "right edge")
            assertColor(Color.BLUE, pixel(137, 120), "left edge")
            assertColor(Color.WHITE, pixel(160, 120), "middle")
        }
        val slope = drawing("slope") { x, _ -> grey(x * 255 / 319) }
        rendered(scene(listOf(slope.with("fxPixels" to 1.0)))) { pixel ->
            // Squares of 19.2 pixels, from the middle.
            assertColor(pixel(162, 122), pixel(177, 137), "one square")
            assertTrue("next square", Color.red(pixel(184, 120)) - Color.red(pixel(177, 120)) > 8)
        }
    }

    @Test
    fun movingEffectsNeverShowTheEdge() {
        val red = drawing("red") { _, _ -> Color.RED }
            .with("fxShake" to 1.0, "fxPulse" to 1.0, "fxWave" to 1.0, "fxGlitch" to 1.0)
        for ((width, height) in listOf(320 to 240, 180 to 320)) {
            val full = red.copy(scale = Animated(maxOf(1.0, height * 320.0 / (width * 240))))
            for (time in 0L until 4_000_000L step 370_000L) {
                rendered(Scene(width, height, 30, 1, listOf(listOf(full)), emptyList()), time) { pixel ->
                    for (x in listOf(0, width - 1)) for (y in listOf(0, height - 1)) {
                        assertColor(Color.RED, pixel(x, y), "$width $time $x,$y")
                    }
                }
            }
        }
    }

    @Test
    fun grainKeepsTheLevelAndRepeatsExactly() {
        val clip = drawing("grey") { _, _ -> grey(128) }.with("fxGrain" to 1.0)
        fun levels(time: Long) = rendered(scene(listOf(clip)), time) { pixel ->
            (4 until 316 step 7).flatMap { x -> (4 until 236 step 7).map { y -> Color.red(pixel(x, y)) } }
        }
        val first = levels(0)
        assertEquals(128.0, first.average(), 3.0)
        assertTrue("visible", first.max() - first.min() > 40)
        assertEquals("the export must match the preview", first, levels(0))
        assertTrue("moves", first != levels(500_000))
    }

    @Test
    fun effectsOnAColourLayerChangeWhatIsBelow() {
        val edge = drawing("edge") { x, _ -> if (x < 160) Color.BLACK else Color.WHITE }
        val layer = SceneClip(
            "", 0, 1_000_000, id = "layer", isAdjustment = true, mask = MaskShape("line"),
        ).with("fxBlur" to 1.0)
        rendered(Scene(320, 240, 30, 1, listOf(listOf(edge), listOf(layer)), emptyList())) { pixel ->
            assertTrue("above the line", Color.red(pixel(152, 40)) > 30)
            assertColor(Color.BLACK, pixel(152, 200), "below the line")
        }
    }

    @Test
    fun gradingLeavesTransparentPartsAlone() {
        val file = File(files, "clear.png")
        val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val bright = Grade(offset = floatArrayOf(0.5f, 0.5f, 0.5f))
        val clip = SceneClip(file.path, 0, 1_000_000, isImage = true, grade = bright)
        assertColor(Color.BLACK, rendered(scene(listOf(clip))) { it(160, 120) }, "clear")
    }

    @Test
    fun denoisingRemovesGrainAndKeepsEdges() {
        val random = java.util.Random(1)
        val bitmap = Bitmap.createBitmap(320, 240, Bitmap.Config.ARGB_8888)
        for (x in 0 until 320) for (y in 0 until 240) {
            val level = ((if (x < 160) 60 else 190) + random.nextGaussian() * 8).toInt().coerceIn(0, 255)
            bitmap.setPixel(x, y, Color.rgb(level, level, level))
        }
        val file = File(files, "noise.png")
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        fun row(grade: Grade?): List<Int> = rendered(
            scene(listOf(SceneClip(file.path, 0, 1_000_000, isImage = true, grade = grade))),
        ) { pixel -> (0 until 320).map { Color.red(pixel(it, 120)) } }
        fun spread(levels: List<Int>): Double {
            val mean = levels.average()
            return kotlin.math.sqrt(levels.sumOf { (it - mean) * (it - mean) } / levels.size)
        }
        val before = row(null)
        val after = row(Grade(denoise = 1f))
        val left = 5 until 150
        assertTrue(
            "${spread(before.slice(left))} to ${spread(after.slice(left))}",
            spread(after.slice(left)) < spread(before.slice(left)) * 0.4,
        )
        assertTrue("edge ${after[158]} ${after[161]}", after[158] < 85 && after[161] > 165)
    }

    @Test
    fun drawsLinesAndShapes() {
        fun drawing(vararg strokes: Stroke, change: (SceneClip) -> SceneClip = { it }) = change(
            SceneClip("", 0, 2_000_000, id = "d", drawing = DrawingShape(strokes.toList(), 0.5f, 0.5f)),
        )
        // A line from left to right, then a filled box below it.
        val line = Stroke(listOf(listOf(-0.4f, -0.2f, 0.4f, -0.2f)), Color.RED, 0.1f, false)
        val box = Stroke(
            listOf(listOf(-0.2f, 0.1f, 0.2f, 0.1f, 0.2f, 0.4f, -0.2f, 0.4f, -0.2f, 0.1f)), Color.GREEN, 0.02f, true,
        )
        fun colors(clip: SceneClip, width: Int = 320, height: Int = 240): List<Int> =
            rendered(Scene(width, height, 30, 1, listOf(listOf(clip)), emptyList())) { pixel ->
                // Left and right on the line, just above it, in the box, beside it.
                listOf(-0.35 to -0.2, 0.35 to -0.2, 0.0 to -0.28, 0.0 to 0.25, 0.3 to 0.25).map { (x, y) ->
                    pixel((width / 2 + x * height).toInt(), ((0.5 + y) * height).toInt())
                }
            }
        val whole = listOf(Color.RED, Color.RED, Color.BLACK, Color.GREEN, Color.BLACK)
        for ((width, height) in listOf(320 to 240, 1280 to 960, 240 to 320)) {
            colors(drawing(line, box), width, height).zip(whole).forEachIndexed { i, (got, wanted) ->
                near(wanted, got, "$width, point $i")
            }
        }
        // The line is 0.8 of all 2.2 long. The box is filled only at the end.
        val begun = colors(drawing(line, box) { it.copy(drawn = Animated(0.18)) })
        near(Color.RED, begun[0], "begun")
        near(Color.BLACK, begun[1], "not yet")
        val outlined = colors(drawing(line, box) { it.copy(drawn = Animated(0.9)) })
        near(Color.RED, outlined[1], "line done")
        near(Color.BLACK, outlined[3], "box not filled")
        assertTrue(colors(drawing(line, box) { it.copy(drawn = Animated(0.0)) }).all { it and 0xFFFFFF == 0 })
        // A dot is a line without length.
        val dot = Stroke(listOf(listOf(0f, 0.25f, 0f, 0.25f)), Color.BLUE, 0.1f, false)
        near(Color.BLUE, colors(drawing(dot))[3], "dot")
    }

    @Test
    fun usesOwnFonts() {
        val font = File("/system/fonts").listFiles()!!.first { it.name.startsWith("DancingScript") }
        fun width(style: TextStyle) = TextLayout(style, 16 / 9f).width
        val plain = TextStyle("Hello", bold = false)
        val own = plain.copy(fontPath = font.path)
        assertTrue(abs(width(plain) - width(own)) > 10)
        // The phone's own families may be other files: the owner can change them.
        val paint = android.text.TextPaint().apply {
            typeface = android.graphics.Typeface.createFromFile(font)
            textSize = plain.size * TextLayout.UNITS
        }
        assertEquals(paint.measureText("Hello") + 0.7f * paint.textSize, width(own), 2f)
        val broken = File(files, "text.txt").apply { writeText("This is not a font") }
        assertThrows(Exception::class.java) { TextLayout.fontOf(broken.path) }
    }

    @Test
    fun drawsTextAlikeAtEverySize() {
        val style = TextStyle("Hello wide world of moving pictures", size = 0.12f, shadow = false)
        fun lit(width: Int, height: Int, style: TextStyle, timeUs: Long = 1_000_000): Double {
            val clip = SceneClip("", 0, 2_000_000, id = "t", text = style)
            val scene = Scene(width, height, 30, 1, listOf(listOf(clip)), emptyList())
            GlContext().use {
                Compositor(width, height).use { compositor ->
                    SceneRenderer(scene, compositor).use { renderer ->
                        renderer.render(timeUs)
                        val bytes = compositor.pixels(width, height)
                        return bytes.indices.step(4).sumOf { bytes[it].toInt() and 0xFF } / 255.0 /
                            (width * height)
                    }
                }
            }
        }
        val small = lit(320, 240, style)
        assertTrue("some light: $small", small in 0.03..0.4)
        assertEquals(small, lit(1280, 960, style), small * 0.03)
        // Halfway through typing, about half of it is there.
        val typed = lit(320, 240, style.copy(motionIn = "type"), 500_000)
        assertTrue("typed $typed of $small", typed > small * 0.15 && typed < small * 0.6)
        assertEquals(0.0, lit(320, 240, style.copy(motionIn = "fade"), 0), 0.001)
        assertEquals(small / 2, lit(320, 240, style.copy(motionIn = "fade"), 200_000), small * 0.05)
        assertEquals(small, lit(320, 240, style.copy(motionIn = "pop", motionOut = "rise")), small * 0.001)
        assertTrue("box", lit(320, 240, style.copy(background = "#FFFFFF")) > small * 2)
        // The second line, a single dot, must not bring the first one with it again.
        val lines = style.copy(text = "HHHH\n.")
        val both = lit(320, 240, lines)
        for (time in listOf(200_000L, 250_000L, 300_000L)) {
            assertTrue("lines at $time", lit(320, 240, lines.copy(motionIn = "lines"), time) < both * 1.02)
        }
        // These have all of the light at once, but elsewhere or in other colours.
        for (motion in listOf("swing", "glitch")) {
            assertEquals("$motion over", small, lit(320, 240, style.copy(motionIn = motion)), small * 0.001)
            assertTrue(motion, lit(320, 240, style.copy(motionIn = motion), 40_000) < small * 0.9)
            assertEquals("$motion outside", 0.0, lit(320, 240, style.copy(motionIn = motion), 0), small * 0.03)
        }
        assertTrue("sliding in", lit(320, 240, style.copy(motionIn = "slide"), 60_000) < small * 0.6)
        // Each way takes its own time.
        val slow = style.copy(motionIn = "fade", motionOut = "fade", motionUs = 200_000, motionOutUs = 800_000)
        assertEquals("fast in", small, lit(320, 240, slow, 210_000), small * 0.001)
        assertEquals("slow out", small / 2, lit(320, 240, slow, 1_600_000), small * 0.05)
        // Halfway, all of it is there, only higher up.
        assertTrue("bouncing in", lit(320, 240, style.copy(motionIn = "bounce"), 20_000) < small * 0.6)
        val motions = listOf(
            "zoom", "blur", "words", "wordsPop", "letters", "fall", "slideLeft", "slideUp", "spin", "flip", "stretch",
            "wipe", "flicker", "spread", "lines", "lettersPop", "lettersFall", "lettersMixed",
        )
        for (motion in motions) {
            for (way in listOf(style.copy(motionIn = motion), style.copy(motionOut = motion))) {
                val moved = if (way.motionIn == motion) 200_000L else 1_800_000L
                assertEquals("$motion over", small, lit(320, 240, way), small * 0.001)
                val half = lit(320, 240, way, if (motion.startsWith("slide")) (if (moved < 1_000_000) 60_000 else 1_940_000) else moved)
                assertTrue("$motion halfway: $half of $small", half > small * 0.1 && abs(half - small) > small * 0.005)
                assertEquals("$motion outside", 0.0, lit(320, 240, way, if (moved < 1_000_000) 0 else 1_999_999), small * 0.03)
            }
        }
    }

    @Test
    fun lightsUpTheSpokenWord() {
        val style = TextStyle("aaa bbb", size = 0.2f, shadow = false, highlight = "#FF0000")
        /** Where red letters are, from 0 to 1 across the frame, or -1. */
        fun red(style: TextStyle, timeUs: Long) = rendered(
            Scene(320, 240, 30, 1, listOf(listOf(SceneClip("", 0, 2_000_000, id = "t", text = style))), emptyList()),
            timeUs,
        ) { pixel ->
            val found = (0 until 320).filter { x ->
                (0 until 240 step 2).any { y -> pixel(x, y).let { Color.red(it) > 200 && Color.green(it) < 60 } }
            }
            if (found.isEmpty()) -1.0 else found.average() / 320
        }
        assertTrue("first", red(style, 200_000) in 0.1..0.45)
        assertTrue("second", red(style, 1_500_000) in 0.55..0.9)
        val timed = style.copy(wordStartsUs = listOf(500_000, 600_000))
        assertEquals("nobody speaks yet", -1.0, red(timed, 100_000), 0.0)
        assertTrue("early second", red(timed, 700_000) in 0.55..0.9)
        // Arabic starts on the right.
        val arabic = style.copy(text = "\u0645\u0631\u062D\u0628\u0627 \u0633\u0644\u0627\u0645")
        assertTrue("right first", red(arabic, 200_000) in 0.5..0.95)
        assertTrue("then left", red(arabic, 1_800_000) in 0.05..0.5)
    }

    @Test
    fun knowsWordsAndLettersOfManyScripts() {
        fun words(text: String) = TextLayout.wordsOf(text).map { text.substring(it) }
        assertEquals(listOf("Hello,", "world!"), words(" Hello,\nworld! "))
        assertTrue(words("\u0E2A\u0E27\u0E31\u0E2A\u0E14\u0E35\u0E0A\u0E32\u0E27\u0E42\u0E25\u0E01").size > 1)
        // Malayalam: signs belong to the letter they change.
        val letters = TextLayout.lettersOf("\u0D28\u0D3F a")
        assertEquals(2, letters.size)
        assertEquals(0..1, letters[0])
    }

    @Test
    fun hasFontsForManyScripts() {
        val samples = mapOf(
            "Anton" to "A", "Montserrat" to "A", "Baloo2" to "\u0915", "Manjari" to "\u0D15",
            "Catamaran" to "\u0B95", "BalooTammudu2" to "\u0C15", "BalooTamma2" to "\u0C95",
            "BalooDa2" to "\u0995", "BalooBhai2" to "\u0A95", "BalooPaaji2" to "\u0A15", "Cairo" to "\u0633\u0644\u0627\u0645 ",
        )
        for ((file, letter) in samples) {
            val path = "asset:flutter_assets/assets/fonts/$file.ttf"
            // Letters that only the phone has would be as wide as in its own font.
            val own = TextLayout(TextStyle(letter.repeat(9), fontPath = path, bold = false), 1f).width
            val phone = TextLayout(TextStyle(letter.repeat(9), bold = false), 1f).width
            assertTrue("$file: $own, $phone", abs(own - phone) > 1)
        }
        val bold = TextStyle("Heavy", fontPath = "asset:flutter_assets/assets/fonts/Montserrat.ttf", fontWeighted = true)
        assertTrue(TextLayout(bold, 2f).width > TextLayout(bold.copy(bold = false), 2f).width + 5)
    }
}
