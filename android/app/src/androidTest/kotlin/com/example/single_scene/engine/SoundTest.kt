package com.example.single_scene.engine

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Random
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

@RunWith(AndroidJUnit4::class)
class SoundTest {
    private val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
    private val rate = AudioMixer.RATE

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
        File(files, "$name.noise").delete()
        return File(files, name).apply { writeBytes(bytes.array()) }.path
    }

    private fun note(hertz: Double, size: Double = 0.3) = { t: Double -> size * sin(2 * PI * hertz * t) }

    /** The left side of a mix, made in blocks as for the preview. */
    private fun mix(vararg clips: SceneClip, seconds: Double, block: Int = 1024): FloatArray {
        val out = FloatArray((seconds * rate).toInt())
        val part = FloatArray(block * 2)
        AudioMixer(Scene(320, 240, 30, 1, emptyList(), clips.toList())).use { mixer ->
            for (first in out.indices step block) {
                mixer.mix(first.toLong(), part)
                for (i in first until minOf(first + block, out.size)) out[i] = part[(i - first) * 2]
            }
        }
        return out
    }

    private fun FloatArray.between(from: Double, until: Double) =
        copyOfRange((from * rate).toInt(), (until * rate).toInt())

    /** Strength of one frequency, 0 to 1. */
    private fun FloatArray.tone(hertz: Double): Double {
        var re = 0.0
        var im = 0.0
        var sum = 0.0
        for (i in indices) {
            val angle = 2 * PI * hertz * i / rate
            // A window keeps strong notes from being seen at other places.
            val w = 0.5 - 0.5 * cos(2 * PI * (i + 0.5) / size)
            re += this[i] * cos(angle) * w
            im += this[i] * sin(angle) * w
            sum += w
        }
        return 2 * hypot(re, im) / sum
    }

    private fun FloatArray.rms() = sqrt(sumOf { (it * it).toDouble() } / size)

    private fun decibels(ratio: Double) = 20 * log10(ratio)

    private fun SceneClip.with(vararg amounts: Pair<String, Double>) =
        copy(sounds = amounts.associate { (name, value) -> name to Animated(value) })

    @Test
    fun transformsAndBack() {
        val random = Random(1)
        val re = FloatArray(1024) { random.nextFloat() - 0.5f }
        val im = FloatArray(1024) { random.nextFloat() - 0.5f }
        val (a, b) = re.copyOf() to im.copyOf()
        val fft = Fft(1024)
        fft.transform(a, b)
        fft.transform(a, b, inverse = true)
        assertArrayEquals(re, FloatArray(1024) { a[it] / 1024 }, 1e-5f)
        assertArrayEquals(im, FloatArray(1024) { b[it] / 1024 }, 1e-5f)
        // Three turns of a wave are found at place three.
        val wave = FloatArray(1024) { cos(2 * PI * 3 * it / 1024).toFloat() }
        val none = FloatArray(1024)
        fft.transform(wave, none)
        assertEquals(512f, wave[3], 0.01f)
        assertEquals(0f, wave[5], 0.01f)
    }

    @Test
    fun loudMixesAreTurnedDownWithoutDistortion() {
        val a = SceneClip(sound("a.wav", 2.0, rate, note(500.0, 0.8)), 0, 2_000_000)
        val b = SceneClip(sound("b.wav", 1.0, rate, note(1_300.0, 0.8)), 500_000, 1_000_000)
        val alone = mix(a, seconds = 2.0)
        assertEquals(0.8, alone.between(0.5, 1.5).tone(500.0), 0.001)
        val both = mix(a, b, seconds = 2.0)
        assertTrue(both.all { abs(it) <= 1f })
        // What is not loud stays exactly the same.
        assertArrayEquals(alone.between(0.0, 0.49), both.between(0.0, 0.49), 0f)
        val loud = both.between(0.8, 1.4)
        assertEquals(1.0, loud.tone(500.0) / loud.tone(1_300.0), 0.02)
        // Cutting the peaks off would make new notes such as these.
        for (hertz in listOf(1_500.0, 2_100.0, 3_100.0, 300.0)) {
            assertTrue("$hertz: ${loud.tone(hertz)}", loud.tone(hertz) < 0.004)
        }
        // The same for the preview and the export, which use other blocks.
        assertArrayEquals(both, mix(a, b, seconds = 2.0, block = 1_601), 1e-5f)
    }

    @Test
    fun measuresLoudness() {
        // By definition, a full 997 Hz tone on both sides is 0 LUFS.
        for (rate in listOf(44_100, 48_000)) {
            val steady = sound("lufs.wav", 3.0, rate, note(997.0, 0.1))
            assertEquals(-20.0, Loudness.measure(steady)!!, 0.1)
        }
        val half = sound("half.wav", 6.0) { t -> if (t < 3) 0.1 * sin(2 * PI * 997 * t) else 0.0 }
        assertEquals("pauses do not count", -20.0, Loudness.measure(half)!!, 0.3)
        assertNull(Loudness.measure(half, 3_500_000, 6_000_000))
        val low = sound("low.wav", 3.0, 48_000, note(40.0, 0.1))
        assertTrue(Loudness.measure(low)!! < -23)
    }

    @Test
    fun removesNoiseAndKeepsTheVoice() {
        val random = Random(2)
        // A voice-like sound for the second half of each second, in hiss.
        fun voice(t: Double) = if (t % 1.0 < 0.5) 0.0 else
            listOf(200.0, 400.0, 900.0, 2_500.0).sumOf { 0.08 * sin(2 * PI * it * t) }
        val path = sound("noisy.wav", 6.0) { t -> voice(t) + 0.01 * random.nextGaussian() }
        val clip = SceneClip(path, 0, 6_000_000)
        val before = mix(clip, seconds = 6.0)
        val after = mix(clip.with("sndClean" to 1.0), seconds = 6.0)
        for (second in 2..5) {
            val pause = decibels(after.between(second + 0.15, second + 0.45).rms() / before.between(second + 0.15, second + 0.45).rms())
            assertTrue("pause $second: $pause dB", pause < -12)
            for (hertz in listOf(200.0, 900.0, 2_500.0)) {
                val change = decibels(
                    after.between(second + 0.6, second + 0.95).tone(hertz) /
                        before.between(second + 0.6, second + 0.95).tone(hertz),
                )
                assertEquals("$hertz in $second", 0.0, change, 0.7)
            }
        }
        // At almost no strength only the way through the cleaner is left.
        val through = mix(clip.with("sndClean" to 0.0), seconds = 6.0)
        val largest = before.indices.maxOf { abs(before[it] - through[it]) }
        assertTrue("differs by $largest", largest < 1e-4)
    }

    @Test
    fun changesSpeedAndPitchSeparately() {
        val clip = SceneClip(
            sound("a4.wav", 4.0, 44_100, note(440.0)), 0, 2_000_000, mediaDurationUs = 4_000_000,
        )
        fun check(what: String, clip: SceneClip, hertz: Double) {
            val part = mix(clip, seconds = 2.0).between(0.3, 1.7)
            // Joining pieces can shift a note by a hundredth of a semitone.
            val level = (-5..5).maxOf { part.tone(hertz * (1 + it * 0.00015)) }
            assertEquals(what, 0.3, level, 0.012)
            // Everything else together, such as the joins between pieces.
            val rest = sqrt(maxOf(0.0, part.rms().let { it * it } - level * level / 2))
            assertTrue("$what: rest $rest", rest < 0.02)
        }
        check("twice as fast", clip.copy(speed = 2.0, keepPitch = true), 440.0)
        check("slow", clip.copy(speed = 0.6, keepPitch = true), 440.0)
        check("backwards", clip.copy(speed = 1.5, keepPitch = true, reversed = true), 440.0)
        check("like a tape", clip.copy(speed = 2.0), 880.0)
        check("an octave up", clip.with("sndPitch" to 12.0), 880.0)
        check("lower", clip.with("sndPitch" to -5.0), 440 * Math.pow(2.0, -5 / 12.0))
        check("both", clip.copy(speed = 2.0, keepPitch = true).with("sndPitch" to 7.0), 440 * Math.pow(2.0, 7 / 12.0))
        val curve = Retime(doubleArrayOf(0.0, 3e6), doubleArrayOf(1.0, 2.0))
        check("curve", clip.copy(retime = curve, keepPitch = true), 440.0)
    }

    @Test
    fun stretchedSoundStaysInTime() {
        // A click each half second of media, played at half speed.
        val path = sound("clicks.wav", 3.0) { t -> val s = t % 0.5; exp(-s * 300) * sin(2 * PI * 900 * s) }
        val out = mix(SceneClip(path, 0, 6_000_000, speed = 0.5, keepPitch = true), seconds = 6.0)
        for (k in 1..5) {
            val part = out.between(k - 0.2, k + 0.2)
            val at = part.indices.maxBy { abs(part[it]) } / rate.toDouble() - 0.2
            assertTrue("click $k is ${at * 1000} ms late", abs(at) < 0.02)
        }
    }

    @Test
    fun musicGoesDownUnderSpeech() {
        val music = SceneClip(sound("music.wav", 6.0, 44_100, note(300.0)), 0, 6_000_000).with("sndDuck" to 0.8)
        val voice = SceneClip(sound("voice.wav", 2.0, 44_100, note(1_000.0, 0.2)), 2_000_000, 2_000_000)
        val out = mix(music, voice, seconds = 6.0)
        val normal = out.between(1.0, 1.8).tone(300.0)
        assertEquals(0.3, normal, 0.001)
        assertTrue(decibels(out.between(2.5, 3.9).tone(300.0) / normal) < -11)
        assertEquals(0.2, out.between(2.5, 3.9).tone(1_000.0), 0.002)
        assertTrue(decibels(out.between(5.5, 5.9).tone(300.0) / normal) > -0.6)
    }

    @Test
    fun echoesGoOnAfterTheClip() {
        val short = SceneClip(sound("short.wav", 1.0, rate, note(700.0)), 0, 300_000)
        // Something later keeps the timeline going.
        val later = SceneClip(short.path, 2_500_000, 300_000)
        val plain = mix(short, later, seconds = 2.8)
        assertTrue(plain.between(0.31, 2.4).all { it == 0f })
        val echo = mix(short.with("sndEcho" to 0.6), later, seconds = 2.8)
        assertArrayEquals(plain.between(0.0, 0.29), echo.between(0.0, 0.29), 1e-6f)
        val first = echo.between(0.35, 0.55).tone(700.0)
        val second = echo.between(0.65, 0.85).tone(700.0)
        assertEquals(0.3 * 0.42, first, 0.004)
        assertEquals(0.48, second / first, 0.01)
        val room = mix(short.with("sndRoom" to 1.0), later, seconds = 2.8)
        val soon = room.between(0.35, 0.5).rms()
        val late = room.between(1.2, 1.35).rms()
        assertTrue("$soon, $late", soon > 0.01 && late < soon / 10)
    }

    @Test
    fun aPhoneLosesLowAndHighNotes() {
        val path = sound("wide.wav", 2.0, rate) { t ->
            listOf(100.0, 1_000.0, 8_000.0).sumOf { 0.2 * sin(2 * PI * it * t) }
        }
        val out = mix(SceneClip(path, 0, 2_000_000).with("sndPhone" to 1.0), seconds = 2.0).between(0.5, 1.5)
        assertTrue(out.tone(1_000.0) > 0.2)
        assertTrue(out.tone(100.0) < 0.004)
        assertTrue(out.tone(8_000.0) < 0.01)
        val robot = mix(SceneClip(path, 0, 2_000_000).with("sndRobot" to 1.0), seconds = 2.0).between(0.5, 1.5)
        assertTrue(robot.tone(1_055.0) > 0.05)
        assertTrue(robot.tone(1_000.0) < 0.01)
    }

    @Test
    fun everythingAtOnceIsFastEnough() {
        val clip = SceneClip(
            sound("busy.wav", 8.0, 44_100, note(440.0)), 0, 4_000_000, speed = 1.5, keepPitch = true,
        ).with("sndClean" to 0.5, "sndPitch" to 3.0, "sndEcho" to 0.5, "sndRoom" to 0.5, "sndPhone" to 0.5, "sndRobot" to 0.5)
        NoiseProfile.of(clip.path)
        val start = System.nanoTime()
        mix(clip, seconds = 4.0)
        val part = (System.nanoTime() - start) / 4e9
        InstrumentationRegistry.getInstrumentation().sendStatus(
            0, android.os.Bundle().apply { putString("soundLoad", "%.2f".format(part)) },
        )
        assertTrue("takes $part of the time it plays", part < 0.5)
    }
}
