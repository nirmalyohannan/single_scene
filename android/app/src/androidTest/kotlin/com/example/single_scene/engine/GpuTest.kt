package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CancellationException
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Tests of the models that are downloaded. Without them on the phone, they are skipped. */
class GpuTest {
    private val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
    private val models = File(files, "models")
    private fun report(line: String) = File(files, "report.txt").appendText("$line\n")

    @Test
    fun knowsWhetherModelsRun() {
        val folder = File(files, "gpu_try").apply { deleteRecursively(); mkdirs() }
        val start = System.nanoTime()
        val possible = GpuModel.isPossible(folder, "1")
        report("models on the graphics chip: $possible, asked in ${(System.nanoTime() - start) / 1_000_000} ms")
        assertEquals(possible, GpuModel.isPossible(folder, "1"))
        // It ended the app the last time.
        File(folder, "gpu_models").writeText("2 trying")
        assertFalse(GpuModel.isPossible(folder, "2"))
    }

    @Test
    fun keepsWhatWasFound() {
        val path = File(files, "try.found").path
        val writer = FindingWriter(4)
        writer.add(200_000, ByteArray(16) { 200.toByte() })
        writer.add(100_000, ByteArray(16) { it.toByte() })
        writer.save(path)
        FindingReader(path).use {
            assertEquals(3f, it.at(100_000, false)!![3])
            assertEquals((3 + 200) / 2f, it.at(150_000, false)!![3])
            assertEquals(200f, it.at(230_000, false)!![3])
            assertNull(it.at(900_000, false))
            assertEquals(200f, it.at(900_000, true)!![3])
        }
        File(path).writeBytes(ByteArray(40))
        assertThrows(IllegalArgumentException::class.java) { FindingReader(path) }
    }

    /** Something with a pattern of its own in front of a quiet background, going to the right. */
    private fun ball(): String {
        fun save(name: String, side: Int, draw: (Canvas, Paint) -> Unit): String {
            val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
            draw(Canvas(bitmap), Paint().apply { isAntiAlias = true })
            return File(files, name).also { f -> f.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) } }.path
        }
        val back = save("back.png", 720) { canvas, paint ->
            canvas.drawColor(Color.rgb(140, 170, 190))
            paint.color = Color.rgb(90, 120, 70)
            canvas.drawRect(0f, 460f, 720f, 720f, paint)
            paint.color = Color.rgb(70, 60, 50)
            for (x in 0 until 5) canvas.drawRect(60f + x * 150, 240f, 80f + x * 150, 480f, paint)
        }
        val front = save("front.png", 200) { canvas, paint ->
            paint.shader = RadialGradient(70f, 70f, 130f, Color.rgb(255, 140, 90), Color.rgb(150, 30, 20), Shader.TileMode.CLAMP)
            canvas.drawCircle(100f, 100f, 96f, paint)
        }
        val path = File(files, "ball.mp4").path
        val scene = Scene(
            720, 720, 30, 1,
            listOf(
                listOf(SceneClip(back, 0, 2_000_000, id = "b", isImage = true)),
                listOf(
                    SceneClip(
                        front, 0, 2_000_000, id = "f", isImage = true, scale = Animated(0.25),
                        x = Animated.from(listOf(listOf(0, -0.3, "linear"), listOf(2_000_000, 0.3, "linear")), 0.0),
                    ),
                ),
            ),
            emptyList(),
        )
        Exporter.export(scene, path, ExportSettings()) { true }
        return path
    }

    /** The middle and the size of what [map] likely shows, in parts of the picture. */
    private fun middle(map: FloatArray, side: Int): Triple<Float, Float, Float> {
        var x = 0f
        var y = 0f
        var n = 0
        for (i in map.indices) if (map[i] > 128) {
            x += i % side + 0.5f
            y += i / side + 0.5f
            n++
        }
        return Triple(x / n / side, y / n / side, n / (side * side).toFloat())
    }

    @Test
    fun followsWhatWasTouched() {
        val folder = File(models, "tracker")
        assumeTrue("The model is not on this phone", folder.exists())
        val video = ball()
        val target = File(files, "ball.found").path
        val footing = Footing(video, false, 0, 2_000_000)
        var start = System.nanoTime()
        fun lap() = ((System.nanoTime() - start) / 1_000_000).also { start = System.nanoTime() }
        ObjectFinder(folder).use { finder ->
            report("open the tracker: ${lap()} ms")
            val touch = listOf(Touch(0.5f, 0.5f, true))
            val first = finder.preview(footing, 1_000_000, touch)
            report("first touch: ${lap()} ms")
            finder.preview(footing, 1_000_000, touch + Touch(0.9f, 0.9f, false))
            report("second touch: ${lap()} ms")
            val (x, y, size) = middle(FloatArray(first.size) { first[it].toUByte().toFloat() }, ObjectFinder.MAP)
            assertTrue("found at $x $y, $size", hypot(x - 0.5f, y - 0.5f) < 0.02 && abs(size - 0.0452f) < 0.012)
            lap()
            finder.follow(footing, 1_000_000, touch, target) { true }
            report("follow 60 frames: ${lap()} ms")
            assertThrows(CancellationException::class.java) {
                finder.follow(footing, 1_000_000, touch, "$target.no") { it < 0.3f }
            }
            assertFalse(File("$target.no").exists())
        }
        FindingReader(target).use { found ->
            assertEquals(60, found.times.size)
            for (at in longArrayOf(0, 500_000, 1_000_000, 1_500_000, 1_930_000)) {
                val (x, y, size) = middle(found.at(at, false)!!, found.size)
                val right = 0.2f + 0.6f * at / 2_000_000
                assertTrue("at $at: $x instead of $right, $y, $size", abs(x - right) < 0.02 && abs(y - 0.5f) < 0.02 && abs(size - 0.0452f) < 0.012)
            }
        }
        // As the shape of a part, and of a whole clip.
        val shape = MaskShape("object", followed = FoundFile(target))
        val clip = SceneClip(video, 0, 2_000_000, id = "c", mediaDurationUs = 2_000_000)
        val curves = FloatArray(768) { if (it % 3 == 2) 1f else 0f }
        val part = clip.copy(areas = listOf(SceneArea(shape, emptyMap(), Grade(curves = curves))))
        val cut = clip.copy(mask = shape.copy(inverted = true))
        fun scene(c: SceneClip) = Scene(360, 360, 30, 1, listOf(listOf(c)), emptyList())
        for ((at, x) in listOf(500_000L to 0.35f, 1_500_000L to 0.65f)) {
            val blue = still(scene(part), at)
            assertEquals("object at $at", Color.BLUE, blue(x, 0.5f))
            assertEquals("beside at $at", still(scene(clip), at)(x + 0.18f, 0.5f), blue(x + 0.18f, 0.5f))
            val gone = still(scene(cut), at)
            assertEquals("cut out at $at", Color.BLACK, gone(x, 0.5f))
            assertTrue("kept at $at", Color.green(gone(x + 0.18f, 0.2f)) > 100)
        }
    }

    private fun still(scene: Scene, atUs: Long): (Float, Float) -> Int {
        val bytes = GlContext().use {
            Compositor(scene.width, scene.height).use { compositor ->
                SceneRenderer(scene, compositor).use { it.render(atUs) }
                compositor.pixels(scene.width, scene.height)
            }
        }
        return { x, y ->
            val i = ((y * scene.height).toInt() * scene.width + (x * scene.width).toInt()) * 4
            Color.rgb(bytes[i].toInt() and 255, bytes[i + 1].toInt() and 255, bytes[i + 2].toInt() and 255)
        }
    }

    @Test
    fun blursWhatIsNotInFocus() {
        // The left half is near and the right half far. Both have fine lines.
        val bitmap = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888)
        for (x in 0 until 512) for (y in 0 until 512) bitmap.setPixel(x, y, if (x / 8 % 2 == 0) Color.WHITE else Color.BLACK)
        val lines = File(files, "lines.png")
        lines.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        val path = File(files, "try.found").path
        FindingWriter(256).apply { add(0, ByteArray(256 * 256) { if (it % 256 < 128) -1 else 0 }) }.save(path)
        fun contrast(at: Double, blur: Double, left: Boolean): Double {
            val clip = SceneClip(
                lines.path, 0, 1_000_000, id = "l", isImage = true, depth = FoundFile(path),
                focusAt = Animated(at), focusBlur = Animated(blur),
            )
            val color = still(Scene(512, 512, 30, 1, listOf(listOf(clip)), emptyList()), 0)
            val row = (0 until 128).map { Color.green(color((if (left) 0.1f else 0.65f) + it / 512f, 0.5f)).toDouble() }
            val mean = row.average()
            return sqrt(row.sumOf { (it - mean) * (it - mean) } / row.size)
        }
        val plain = contrast(1.0, 0.0, true)
        assertEquals("near is sharp", plain, contrast(1.0, 1.0, true), 3.0)
        assertTrue("far is blurred", contrast(1.0, 1.0, false) < plain * 0.1)
        assertEquals("far is sharp", plain, contrast(0.0, 1.0, false), 3.0)
        assertTrue("near is blurred", contrast(0.0, 1.0, true) < plain * 0.1)
    }

    @Test
    fun findsHowNearThingsAre() {
        val model = File(models, "depth/model.tflite")
        assumeTrue("The model is not on this phone", model.exists())
        val target = File(files, "depth.found").path
        val start = System.nanoTime()
        DepthFinder.find(model, Footing(ball(), false, 0, 2_000_000), target) { true }
        report("depth of 60 frames, with making the video: ${(System.nanoTime() - start) / 1_000_000} ms")
        FindingReader(target).use { found ->
            assertEquals(60, found.times.size)
            val map = found.at(1_000_000, true)!!
            fun at(x: Float, y: Float) = map[(y * 256).toInt() * 256 + (x * 256).toInt()]
            report("near: ground ${at(0.5f, 0.97f)}, sky ${at(0.5f, 0.05f)}, ball ${at(0.5f, 0.5f)}")
            assertTrue("ground is nearer than sky", at(0.5f, 0.97f) > at(0.5f, 0.05f) + 40)
        }
    }
}
