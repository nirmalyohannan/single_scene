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

    /** A camera that turns over a wall with many small things, and a ball in front of it. */
    private fun wall(name: String, hasBall: Boolean, moves: Boolean, grain: Double = 0.0, frame: Int = 720, lengthUs: Long = 2_000_000): String {
        val side = 1600
        val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint().apply { isAntiAlias = true }
        val random = java.util.Random(5)
        canvas.drawColor(Color.rgb(150, 140, 120))
        repeat(700) {
            val level = 60 + random.nextInt(150)
            paint.color = Color.rgb(level, level * (80 + random.nextInt(20)) / 100, level * (60 + random.nextInt(40)) / 100)
            val x = random.nextInt(side).toFloat()
            val y = random.nextInt(side).toFloat()
            canvas.drawRect(x, y, x + 10 + random.nextInt(60), y + 6 + random.nextInt(40), paint)
        }
        val back = File(files, "wall.png")
        back.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        ball()
        fun line(from: Double, to: Double) =
            Animated.from(listOf(listOf(0, from, "linear"), listOf(2_000_000, to, "linear")), 0.0)
        val still = Animated(0.0)
        val scene = Scene(
            frame, frame, 30, 1,
            listOfNotNull(
                listOf(
                    SceneClip(
                        back.path, 0, lengthUs, id = "b", isImage = true,
                        scale = if (moves) line(1.7, 1.8) else Animated(1.7),
                        x = if (moves) line(0.2, -0.2) else still, y = if (moves) line(0.0, 0.06) else still,
                        rotation = if (moves) line(-2.0, 3.0) else still,
                        effects = if (grain == 0.0) emptyMap() else mapOf("fxGrain" to Animated(grain)),
                    ),
                ),
                if (!hasBall) null else listOf(
                    SceneClip(
                        File(files, "front.png").path, 0, lengthUs, id = "f", isImage = true, scale = Animated(0.25),
                        x = line(-0.2, 0.2),
                    ),
                ),
            ),
            emptyList(),
        )
        val path = File(files, name).path
        Exporter.export(scene, path, ExportSettings(quality = Quality.BEST)) { true }
        return path
    }

    @Test
    fun erasesWhatWasFound() {
        val eraser = File(models, "eraser/model.tflite")
        assumeTrue("The model is not on this phone", eraser.exists())
        for (moves in listOf(false, true)) {
            val video = wall("wall.mp4", hasBall = true, moves)
            val truth = wall("wall_truth.mp4", hasBall = false, moves)
            val found = File(files, "wall.found").path
            val footing = Footing(video, false, 0, 2_000_000)
            ObjectFinder(File(models, "tracker")).use {
                it.follow(footing, 0, listOf(Touch(0.3f, 0.5f, true)), found) { true }
            }
            val target = File(files, "wall_erased.mp4").path
            val start = System.nanoTime()
            assertEquals(0L, Remake.make(footing, target, false, { true }) { w, h, _ -> ObjectEraser(w, h, eraser, found, 0) })
            val took = (System.nanoTime() - start) / 1_000_000
            fun frame(path: String, at: Long) =
                still(Scene(720, 720, 30, 1, listOf(listOf(SceneClip(path, 0, 2_000_000, id = path, mediaDurationUs = 2_000_000))), emptyList()), at)
            val offs = longArrayOf(0, 500_000, 1_000_000, 1_500_000, 1_960_000).map { at ->
                val got = frame(target, at)
                val right = frame(truth, at)
                val ball = 0.3f + 0.4f * at / 2_000_000
                var off = 0.0
                var n = 0
                for (x in -9..9) for (y in -9..9) {
                    val a = got(ball + x * 0.013f, 0.5f + y * 0.013f)
                    val b = right(ball + x * 0.013f, 0.5f + y * 0.013f)
                    off += abs(Color.green(a) - Color.green(b)) + abs(Color.red(a) - Color.red(b))
                    n += 2
                }
                off / n
            }
            report("erase with a ${if (moves) "moving" else "still"} camera: 60 frames in $took ms, off by ${offs.map { "%.1f".format(it) }} of 255")
            assertTrue("$offs", offs.all { it < 8 })
        }
        // As many pixels as 4K has.
        val large = wall("wall.mp4", hasBall = true, moves = true, frame = 2880, lengthUs = 300_000)
        val finding = File(files, "wall.found").path
        val footing = Footing(large, false, 0, 300_000)
        ObjectFinder(File(models, "tracker")).use { it.follow(footing, 0, listOf(Touch(0.3f, 0.5f, true)), finding) { true } }
        val start = System.nanoTime()
        Remake.make(footing, File(files, "wall_erased.mp4").path, false, { true }) { w, h, _ -> ObjectEraser(w, h, eraser, finding, 0) }
        report("erase in 4K: 9 frames in ${(System.nanoTime() - start) / 1_000_000} ms")
        // A photo has nothing but the model.
        val photo = File(files, "back.png").path
        val found = File(files, "photo.found").path
        FindingWriter(128).apply { add(0, ByteArray(128 * 128) { if (it % 128 in 50..70 && it / 128 in 50..70) -1 else 0 }) }.save(found)
        val target = File(files, "photo_erased.png").path
        Remake.make(Footing(photo, true), target, false, { true }) { w, h, _ -> ObjectEraser(w, h, eraser, found, 0) }
        assertEquals(720, probeMedia(target)!!.width)
        assertFalse(File("$target.partial").exists())
    }

    /** The mean difference of two pictures around the middle, in levels of 255. */
    private fun difference(a: (Float, Float) -> Int, b: (Float, Float) -> Int): Double {
        var off = 0.0
        for (x in 0 until 100) for (y in 0 until 100) {
            val u = 0.2f + x * 0.006f
            val v = 0.2f + y * 0.006f
            off += abs(Color.green(a(u, v)) - Color.green(b(u, v)))
        }
        return off / 10_000
    }

    private fun shown(path: String, at: Long, side: Int = 720) = still(
        Scene(side, side, 30, 1, listOf(listOf(SceneClip(path, 0, 2_000_000, id = path, mediaDurationUs = 2_000_000))), emptyList()), at,
    )

    @Test
    fun takesNoiseOutOfVideos() {
        for (moves in listOf(false, true)) {
            val truth = wall("noise_truth.mp4", hasBall = true, moves)
            val video = wall("noise.mp4", hasBall = true, moves, grain = 0.5)
            val target = File(files, "noise_less.mp4").path
            val start = System.nanoTime()
            Remake.make(Footing(video, false, 0, 2_000_000), target, false, { true }) { w, h, _ -> NoiseEraser(w, h, 1f) }
            val took = (System.nanoTime() - start) / 1_000_000
            for (at in longArrayOf(0, 1_000_000, 1_900_000)) {
                val right = shown(truth, at)
                val was = difference(shown(video, at), right)
                val now = difference(shown(target, at), right)
                report("noise, ${if (moves) "moving" else "still"} at $at: ${"%.2f".format(was)} before, ${"%.2f".format(now)} after, $took ms")
                if (at > 0) assertTrue("$was to $now", now < was * 0.7)
            }
            // What has no noise stays as it is.
            Remake.make(Footing(truth, false, 0, 500_000), target, false, { true }) { w, h, _ -> NoiseEraser(w, h, 1f) }
            val changed = difference(shown(target, 400_000), shown(truth, 400_000))
            report("without noise it changes by ${"%.2f".format(changed)}")
            assertTrue("changed by $changed", changed < 1.5)
        }
    }

    @Test
    fun improvesPicturesInParts() {
        val sizes = listOf(100 to 90, 128 to 128, 300 to 700)
        for ((w, h) in sizes) {
            val seen = BooleanArray(w * h)
            for ((x, y) in TiledModel.parts(w, h, 128, 8)) {
                for (i in x until minOf(w, x + 128)) for (k in y until minOf(h, y + 128)) seen[k * w + i] = true
            }
            assertTrue("$w × $h", seen.all { it })
        }
        val large = File(models, "enlarger/model.tflite")
        val clean = File(models, "denoiser/model.tflite")
        assumeTrue("The models are not on this phone", large.exists() && clean.exists())
        wall("wall.mp4", hasBall = false, moves = false)
        // A quarter of the size, then back.
        val wall = android.graphics.BitmapFactory.decodeFile(File(files, "wall.png").path)
        fun save(bitmap: Bitmap, name: String) = File(files, name).also { f ->
            f.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }.path
        val small = save(Bitmap.createScaledBitmap(wall, 400, 400, true), "wall_small.png")
        val target = File(files, "wall_large.png").path
        for (scale in listOf(2, 4)) {
            val start = System.nanoTime()
            Remake.make(Footing(small, true), target, false, { true }) { w, h, _ -> TiledModel.enlarger(w, h, scale, large) }
            assertEquals(400 * scale, probeMedia(target)!!.width)
            fun photo(path: String) = still(Scene(1600, 1600, 30, 1, listOf(listOf(SceneClip(path, 0, 1_000_000, id = path, isImage = true))), emptyList()), 0)
            val right = photo(File(files, "wall.png").path)
            val after = photo(target)
            // How steep the edges are, compared to those of the original.
            fun steep(p: (Float, Float) -> Int): Double {
                var sum = 0.0
                for (x in 0 until 1000) for (y in 0 until 20) {
                    val v = 0.2f + y * 0.03f
                    val d = Color.green(p((x + 300.5f) / 1600, v)) - Color.green(p((x + 302.5f) / 1600, v))
                    sum += d * d
                }
                return sum
            }
            val before = steep(photo(small)) / steep(right)
            val now = steep(after) / steep(right)
            val off = difference(after, right)
            report("larger by $scale in ${(System.nanoTime() - start) / 1_000_000} ms: edges ${"%.2f".format(now)} instead of ${"%.2f".format(before)} of the original, off by ${"%.2f".format(off)}")
            assertTrue("$before to $now, off by $off", now > before * 1.3 && off < 4)
        }
        wall("wall.mp4", hasBall = false, moves = true)
        val video = File(files, "wall_large.mp4").path
        val start = System.nanoTime()
        Remake.make(Footing(File(files, "wall.mp4").path, false, 100_000, 300_000), video, false, { true }) { w, h, _ ->
            TiledModel.enlarger(w, h, 2, large)
        }
        val squares = TiledModel.parts(720, 720, 128, 8).size
        val count = Footing(video, false, 0, 1_000_000).times(all = true).size
        report("a video of $count frames of $squares squares larger in ${(System.nanoTime() - start) / 1_000_000} ms")
        assertEquals(1440, probeMedia(video)!!.width)
        assertTrue("$count frames", count in 6..8)
        val random = java.util.Random(3)
        val noisy = Bitmap.createBitmap(wall, 0, 0, 720, 720).copy(Bitmap.Config.ARGB_8888, true)
        val right = save(noisy, "photo_truth.png")
        for (x in 0 until 720) for (y in 0 until 720) {
            val c = noisy.getPixel(x, y)
            fun n(v: Int) = (v + random.nextGaussian() * 18).toInt().coerceIn(0, 255)
            noisy.setPixel(x, y, Color.rgb(n(Color.red(c)), n(Color.green(c)), n(Color.blue(c))))
        }
        val path = save(noisy, "photo_noisy.png")
        val cleaning = System.nanoTime()
        Remake.make(Footing(path, true), target, false, { true }) { w, h, _ -> TiledModel.denoiser(w, h, clean) }
        fun photo(p: String) = still(Scene(720, 720, 30, 1, listOf(listOf(SceneClip(p, 0, 1_000_000, id = p, isImage = true))), emptyList()), 0)
        val before = difference(photo(path), photo(right))
        val after = difference(photo(target), photo(right))
        report("photo without noise in ${(System.nanoTime() - cleaning) / 1_000_000} ms: off by ${"%.2f".format(after)} instead of ${"%.2f".format(before)}")
        assertTrue("$before to $after", after < before / 2)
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
