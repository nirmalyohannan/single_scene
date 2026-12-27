package com.example.single_scene.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CancellationException
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Tests of the smaller models for light, motion, people and sound. Without them on the phone, they are skipped. */
class SmartTest {
    private val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
    private val models = File(files, "models")
    private fun report(line: String) = File(files, "report.txt").appendText("$line\n")
    private fun model(name: String, file: String = "model.tflite") =
        File(models, "$name/$file").also { assumeTrue("$name is not on this phone", it.exists()) }

    private fun <T> timed(what: String, work: () -> T): T {
        val start = System.nanoTime()
        return work().also { report("$what took ${(System.nanoTime() - start) / 1_000_000} ms") }
    }

    /** A square with a pattern that never repeats, [x] pixels from the left. [light] is what [draw] does to each value. */
    private fun picture(name: String, width: Int, height: Int, x: Int, light: (Float) -> Float = { it }): String {
        val pixels = IntArray(width * height) {
            val across = it % width
            val down = it / width
            val inside = across - x in 0 until 160 && down - height / 2 in -80 until 80
            fun level(c: Int): Int {
                val v = if (inside) 0.55f + 0.18f * sin((across - x) * 0.06f + down * 0.045f + c) + 0.18f * sin((across - x) * 0.037f - down * 0.083f) else {
                    0.35f + 0.25f * down / height + 0.12f * sin(across * 0.031f + c * 2f) * sin(down * 0.023f + across * 0.011f)
                }
                return (light(v).coerceIn(0f, 1f) * 255 + 0.5f).toInt()
            }
            Color.rgb(level(0), level(1), level(2))
        }
        return File(files, name).also { f ->
            val bitmap = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
            f.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }.path
    }

    private fun values(path: String): FloatArray {
        val b = BitmapFactory.decodeFile(path)
        val pixels = IntArray(b.width * b.height)
        b.getPixels(pixels, 0, b.width, 0, 0, b.width, b.height)
        return FloatArray(pixels.size) { Color.green(pixels[it]) / 255f }
    }

    private fun alike(a: FloatArray, b: FloatArray): Double {
        val ma = a.average()
        val mb = b.average()
        var ab = 0.0
        var aa = 0.0
        var bb = 0.0
        for (i in a.indices) {
            ab += (a[i] - ma) * (b[i] - mb)
            aa += (a[i] - ma) * (a[i] - ma)
            bb += (b[i] - mb) * (b[i] - mb)
        }
        return ab / kotlin.math.sqrt(aa * bb)
    }

    @Test
    fun darkAndHazyPicturesGetClearer() {
        val bright = model("brightener")
        val haze = model("clearer")
        val good = values(picture("good.png", 640, 480, 240))
        for ((name, light, make) in listOf<Triple<String, (Float) -> Float, (Int, Int, Float) -> Change>>(
            Triple("dark", { it * it * 0.25f }, { w, h, s -> Brightener(w, h, bright, s) }),
            Triple("hazy", { it * 0.35f + 0.55f }, { w, h, s -> HazeRemover(w, h, haze, s) }),
        )) {
            val path = picture("$name.png", 640, 480, 240, light)
            fun made(strength: Float): FloatArray {
                val target = File(files, "$name.out.png").path
                Remake.make(Footing(path, true), target, false, { true }) { w, h, _ -> make(w, h, strength) }
                return values(target)
            }
            val before = values(path)
            val after = made(1f)
            fun spread(v: FloatArray) = v.average().let { m -> kotlin.math.sqrt(v.sumOf { (it - m) * (it - m) } / v.size) }
            report("$name: mean ${before.average()} to ${after.average()}, spread ${spread(before)} to ${spread(after)}, alike ${alike(good, after)}")
            assertTrue("detail stays", alike(before, after) > 0.9)
            assertTrue("more to see", spread(after) > spread(before) * 1.4)
            if (name == "dark") assertTrue(after.average() > before.average() * 2) else assertTrue(after.average() < before.average() - 0.05)
            // Half as strong is between both.
            val half = made(0.5f)
            for (i in half.indices step 997) assertEquals((before[i] + after[i]) / 2, half[i], 0.02f)
        }
    }

    private fun video(name: String, pictures: List<String>, width: Int, height: Int): String {
        val path = File(files, name).path
        val each = 1_000_000L / 30
        val scene = Scene(width, height, 30, 1, listOf(
            // Each starts half a frame early, so that rounding cannot skip one.
            pictures.mapIndexed { i, p -> SceneClip(p, maxOf(0, i * each - each / 2), if (i == 0) each / 2 else each, isImage = true) },
        ), emptyList())
        Exporter.export(scene, path, ExportSettings()) { true }
        return path
    }

    @Test
    fun slowMotionGetsRealPicturesBetween() {
        val model = model("between")
        for ((width, height) in listOf(640 to 360, 360 to 640)) {
            val still = List(7) { picture("m$it.png", width, height, 40 + it * 12) }
            val path = video("moving.mp4", still, width, height)
            val target = File(files, "between.mp4").path
            timed("24 pictures between, $width × $height") {
                Remake.make(Footing(path, false, 0, 233_000), target, false, { true }) { w, h, fps ->
                    assertEquals(30f, fps, 1f)
                    InBetween(w, h, model, 4)
                }
            }
            GlContext().use {
                SmallPicture(360).use { small ->
                    VideoReader(target).use { reader ->
                        val times = Footing(target, false, 0, 10_000_000).times(all = true)
                        assertEquals(25, times.size)
                        fun off(i: Int, x: Int): Double = ImagePicture(picture("truth.png", width, height, x)).use { truth ->
                            val wanted = small.bytes(truth, null)
                            reader.seekTo(times[i])
                            val got = small.bytes(reader, null)
                            got.indices.sumOf { abs((got[it].toInt() and 255) - (wanted[it].toInt() and 255)) } / got.size.toDouble()
                        }
                        // The fourth picture is a real one, so what it is off comes from the encoder.
                        val encoder = off(12, 76)
                        // Half way between the third and the fourth.
                        val middle = off(10, 70) - encoder
                        val sides = listOf(off(8, 70), off(12, 70)).map { it - encoder }
                        report("between: off by $middle, the pictures at its sides by $sides, the encoder by $encoder")
                        assertTrue(middle < sides.min() * 0.35)
                    }
                }
            }
        }
        assertEquals(listOf(1, 2, 4, 8, 8), listOf(30f, 60f, 100f, 240f, 900f).map { InBetween.timesFor(30f, it) })
    }

    private fun wave(name: String, seconds: Int, of: (Double) -> Pair<Double, Double>): String {
        val path = File(files, name).path
        SoundWriter(path).use { out ->
            for (s in 0 until seconds) out.write(FloatArray(96_000) { i -> of(s + i / 2 / 48_000.0).let { if (i % 2 == 0) it.first else it.second }.toFloat() })
            out.finish()
        }
        return path
    }

    private fun sound(path: String, seconds: Int): FloatArray {
        val scene = Scene(16, 16, 30, 1, emptyList(), listOf(SceneClip(path, 0, seconds * 1_000_000L)))
        return FloatArray(seconds * 96_000).also { out -> AudioMixer(scene).use { it.mix(0, out) } }
    }

    /** How strong a sound is, from the second second on, in decibels. */
    private fun loudness(v: FloatArray) = 10 * log10(v.drop(96_000).sumOf { (it * it).toDouble() } / (v.size - 96_000) + 1e-12)

    @Test
    fun filteringAndResamplingKeepSound() {
        val sound = FloatArray(96_000) { (sin(2 * PI * 1000 * (it / 2) / 48_000) * if (it % 2 == 0) 0.5 else 0.25).toFloat() }
        val same = NoteFilter(NoteFilter.hann(2048), 512).apply(sound) { _, g -> g.fill(1f) }
        for (i in sound.indices) assertEquals(sound[i], same[i], 1e-3f)
        val without = NoteFilter(NoteFilter.hamming(1200), 300).apply(sound) { _, g -> for (k in g.indices) g[k] = if (k in 30..60) 0f else 1f }
        // The tone starts and ends at once, which is not only one note.
        assertTrue((8_000 until 88_000).maxOf { abs(without[it]) } < 0.01f)
        for (rate in intArrayOf(16_000, 44_100)) {
            val lower = Resampler(48_000, rate).convert(FloatArray(48_000) { sin(2 * PI * 1000 * it / 48_000).toFloat() }, rate)
            for (i in 100 until rate - 100) assertEquals(sin(2 * PI * 1000 * i / rate).toFloat(), lower[i], 0.01f)
        }
    }

    @Test
    fun aNewSoundStaysInTime() {
        // A click each second, so that a delay would be found.
        val clicks = wave("clicks.m4a", 4) { t -> (if (t % 1.0 in 0.5..0.51) 0.8 * sin(2 * PI * 900 * t) else 0.0).let { it to it } }
        fun first(v: FloatArray, from: Int) = (from * 96_000 until v.size).first { abs(v[it]) > 0.2f } / 2 - from * 48_000
        val source = sound(clicks, 4)
        val still = List(60) { picture("c${it % 2}.png", 320, 240, 40 + it % 2 * 12) }
        val pictures = video("pictures.mp4", still, 320, 240)
        val scene = Scene(320, 240, 30, 1, listOf(listOf(SceneClip(pictures, 0, 2_000_000))), listOf(SceneClip(clicks, 0, 2_000_000)))
        val path = File(files, "clicks.mp4").path
        Exporter.export(scene, path, ExportSettings()) { true }
        val target = File(files, "same.mp4").path
        val start = NewSound.make(path, 1_200_000, 1_900_000, target) { from, until, to ->
            // Read and written as the models do, but unchanged.
            SoundWriter(to).use { out ->
                val part = Scene(16, 16, 30, 1, emptyList(), listOf(SceneClip(path, 0, until - from, sourceInUs = from)))
                AudioMixer(part).use { mixer -> out.write(FloatArray(mixer.sampleCount.toInt() * 2).also { mixer.mix(0, it) }) }
                out.finish()
            }
        }
        assertEquals(1_000_000.0, start.toDouble(), 40_000.0)
        val wanted = first(sound(path, 2), 1)
        val got = first(sound(target, 1), 0) + (start * 48 / 1000).toInt() - 48_000
        report("clicks: source ${first(source, 1)}, video $wanted, new sound $got, starts at $start")
        report("the encoder starts ${EncoderDelay.samples} samples late")
        // Within 5 ms, however often it was encoded.
        for (at in listOf(first(source, 1), wanted, got)) assertEquals(24_000.0, at.toDouble(), 240.0)
        val facts = probeMedia(target)!!
        assertEquals(320, facts.width)
        assertTrue(facts.hasAudio)
    }

    @Test
    fun speechIsKeptAndNoiseIsNot() {
        val model = model("speech")
        val voice = File("/data/local/tmp/trial/voice.wav")
        assumeTrue(voice.exists())
        val path = File(files, "voice.wav").also { voice.copyTo(it, overwrite = true) }.path
        val clean = File(files, "voice.clean.wav").also { File("/data/local/tmp/trial/voice_only.wav").copyTo(it, overwrite = true) }.path
        val target = File(files, "clear.m4a").path
        timed("cleaning 9 s of speech") { SpeechCleaner.clean(model, path, 0, 9_000_000, target) { true } }
        val (before, after) = nearness(sound(path, 9), sound(clean, 9)) to nearness(sound(target, 9), sound(clean, 9))
        report("speech: $before dB to $after dB")
        assertTrue(after > before + 3)
        assertThrows(CancellationException::class.java) { SpeechCleaner.clean(model, path, 0, 9_000_000, target) { false } }
    }

    /** How much stronger the wanted sound is than everything else, in decibels, whatever small delay there is. */
    private fun nearness(got: FloatArray, wanted: FloatArray): Double = (-3000..3000 step 1).filter { abs(it) < 40 || it % 1024 == 0 || abs(abs(it) - 1024) < 8 || abs(abs(it) - 2112) < 8 }.maxOf { shift ->
        var gg = 0.0
        var gw = 0.0
        var ww = 0.0
        for (i in 6000 until wanted.size - 6000 step 2) {
            val g = got[i + shift * 2].toDouble()
            val w = wanted[i].toDouble()
            gg += g * g
            gw += g * w
            ww += w * w
        }
        val same = gw * gw / ww
        10 * log10(same / (gg - same + 1e-9))
    }

    @Test
    fun aMixIsSplit() {
        model("splitter", "speech.tflite")
        val mix = File("/data/local/tmp/trial/mix.wav")
        assumeTrue(mix.exists())
        val path = File(files, "mix.wav").also { mix.copyTo(it, overwrite = true) }.path
        val targets = listOf("speech", "music", "effects").map { File(files, "part_$it.m4a").path }
        timed("splitting 9 s") { SoundSplitter.split(File(models, "splitter"), path, 0, 9_000_000, targets) { true } }
        val parts = targets.map { sound(it, 9) }
        val whole = sound(path, 9)
        val clean = File(files, "voice.clean.wav").also { File("/data/local/tmp/trial/voice_only.wav").copyTo(it, overwrite = true) }.path
        report("split: loudness ${parts.map { loudness(it) }} of ${loudness(whole)}")
        val (before, after) = nearness(whole, sound(clean, 9)) to nearness(parts[0], sound(clean, 9))
        report("speech in the mix $before dB, alone $after dB")
        assertTrue(after > before + 4)
        val sum = FloatArray(whole.size) { parts[0][it] + parts[1][it] + parts[2][it] }
        val together = nearness(sum, whole)
        report("all parts together are the original to $together dB")
        assertTrue(together > 20)
    }

    @Test
    fun peopleAreFoundInDetail() {
        val photo = File("/data/local/tmp/trial/person.png")
        assumeTrue(photo.exists())
        val path = File(files, "person.png").also { photo.copyTo(it, overwrite = true) }.path
        val edges = File(files, "edges.found").path
        timed("edges of a photo") { EdgeFinder.find(model("cutter"), Footing(path, true), edges) { true } }
        val body = listOf("hair", "skin", "clothes").map { File(files, "$it.found").path }
        timed("hair, skin and clothes of a photo") { BodyFinder.find(model("body"), Footing(path, true), body) { true } }
        for (name in listOf(edges) + body) FindingReader(name).use {
            val map = it.at(0, true)!!
            report("${File(name).name}: ${map.count { v -> v > 128 } * 100 / map.size}% of the photo")
            File(files, "${File(name).name}.raw").writeBytes(ByteArray(map.size) { i -> map[i].toInt().toByte() })
        }
        // The exact edges are used, and where nothing is known the quick model is.
        fun clip(people: FoundFile?) = SceneClip(path, 0, 1_000_000, isImage = true, onlyPeople = true, people = people)
        for ((name, people) in listOf("quick" to null, "fine" to FoundFile(edges))) {
            val target = File(files, "cut_$name.mp4").path
            timed("$name cut") { Exporter.export(Scene(720, 720, 30, 1, listOf(listOf(clip(people))), emptyList()), target, ExportSettings()) { true } }
        }
    }
}
