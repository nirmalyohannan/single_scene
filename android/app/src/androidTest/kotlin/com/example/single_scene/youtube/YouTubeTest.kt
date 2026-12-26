package com.example.single_scene.youtube

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.example.single_scene.SoundPlayer
import com.example.single_scene.YouTubeAudio
import com.example.single_scene.engine.Waveform
import com.example.single_scene.engine.probeMedia
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CancellationException
import kotlin.concurrent.thread

/**
 * Needs internet access, and fetches the sound of one Creative Commons film.
 * Not part of the other checks, because YouTube can fail for its own reasons.
 */
@RunWith(AndroidJUnit4::class)
class YouTubeTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val youtube = YouTubeAudio(context)

    private fun <T> timed(what: String, block: () -> T): T {
        val start = System.nanoTime()
        return block().also {
            File(context.filesDir, "report.txt")
                .appendText("$what: ${(System.nanoTime() - start) / 1_000_000} ms, ${"$it".take(300)}\n")
        }
    }

    @Test
    fun findsAndImports() {
        val found = timed("search") { youtube.search("big buck bunny blender") }
        timed("version") { youtube.version() }
        assertTrue("${found.size} found", found.size >= 10)
        assertTrue(found.all { (it["durationUs"] as Long) > 0 && it["author"] != null })
        val linked = timed("link") { youtube.search("https://youtu.be/$FILM?si=abc") }.single()
        assertEquals(FILM, linked["id"])
        val stream = timed("stream") { youtube.stream(FILM) }
        assertTrue(stream.startsWith("https://"))
        var last = 0f
        val path = timed("download") { youtube.download(FILM) { last = it } }
        assertEquals(1f, last, 0.01f)
        val facts = timed("probe") { probeMedia(path)!! }
        assertEquals("audio", facts.kind)
        assertEquals(linked["durationUs"] as Long / 1e6, facts.durationUs / 1e6, 1.5)
        timed("size") { File(path).length() }
        val peaks = timed("waveform") { Waveform.of(path) }
        assertTrue("sound", peaks.any { it.toInt() and 0xff > 60 })
        assertEquals("length of the waveform", facts.durationUs / 10_000.0, peaks.size.toDouble(), 100.0)
    }

    @Test
    fun cancels() {
        val stopper = thread {
            Thread.sleep(2500)
            youtube.cancelDownload()
        }
        try {
            youtube.download(FILM) {}
            fail("Not cancelled")
        } catch (_: CancellationException) {
            assertTrue(File(context.cacheDir, "youtube").listFiles().isNullOrEmpty())
        } finally {
            stopper.join()
        }
    }

    @Test
    fun explainsFailures() {
        try {
            youtube.stream("aaaaaaaaaaa")
            fail("There is no such video")
        } catch (e: IllegalStateException) {
            timed("no such video") { e.message }
            assertTrue(e.message!!.length < 200)
        }
        assertEquals(
            "This video is blocked in your country",
            YouTubeAudio.explain("ERROR: [youtube] x: The uploader has not made this video available in your country"),
        )
        assertNull(YouTubeAudio.explain("ERROR: [youtube] x: nsig extraction failed"))
    }

    private companion object {
        const val FILM = "aqz-KE-bpKQ"
    }
}
