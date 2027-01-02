package app.singlescene.mobile.youtube

import android.media.MediaPlayer
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.singlescene.mobile.SoundPlayer
import app.singlescene.mobile.YouTubeAudio
import app.singlescene.mobile.engine.Waveform
import app.singlescene.mobile.engine.probeMedia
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
        File(context.cacheDir, "youtube").deleteRecursively()
        var last = 0f
        val path = timed("download") {
            youtube.download(FILM) { last = it }
        }
        assertEquals(1f, last, 0.01f)
        assertEquals("kept", path, timed("again") { youtube.download(FILM) {} })
        timed("play") { plays(path) }
        val facts = timed("probe") { probeMedia(path)!! }
        assertEquals("audio", facts.kind)
        assertEquals(linked["durationUs"] as Long / 1e6, facts.durationUs / 1e6, 1.5)
        timed("size") { File(path).length() }
        val peaks = timed("waveform") { Waveform.of(path) }
        assertTrue("stereo, not surround", File(path).length() < 15_000_000)
        assertTrue("sound", peaks.any { it.toInt() and 0xff > 60 })
        assertEquals("length of the waveform", facts.durationUs / 10_000.0, peaks.size.toDouble(), 100.0)
    }

    /** Both kinds of files that YouTube has, in their smallest size. */
    @Test
    fun fetchesVideos() {
        File(context.cacheDir, "youtube").deleteRecursively()
        val filtered = timed("filtered") { youtube.search("green screen", "EgYQATABcAE=") }
        assertTrue("${filtered.size} in 4K to reuse", filtered.size >= 5)
        val formats = timed("formats") { org.json.JSONArray(youtube.formats(FILM)) }
        val ids = (0 until formats.length()).map { formats.getJSONObject(it).getString("format_id") }
        assertTrue("$ids", ids.containsAll(listOf("160", "278", "140", "251")))
        for ((picture, sound, ending) in listOf(Triple("160", "140", "mp4"), Triple("278", "251", "webm"))) {
            val seen = ArrayList<Float>()
            val path = timed(ending) { youtube.downloadVideo(FILM, "$FILM-$ending", picture, sound) { seen += it } }
            assertTrue(path, path.endsWith("$FILM-$ending.$ending"))
            assertEquals("only goes up", seen.sorted(), seen)
            assertEquals(1f, seen.last(), 0.01f)
            val facts = probeMedia(path)!!
            assertEquals("video", facts.kind)
            assertTrue("sound", facts.hasAudio)
            assertEquals("lines", 144, facts.height)
            assertEquals("length", 634.6, facts.durationUs / 1e6, 1.0)
            plays(path)
            // Every frame that YouTube has, and sound up to the end.
            assertTrue("waveform", Waveform.of(path).size > 63_000)
        }
        val left = File(context.cacheDir, "youtube").listFiles()!!.map { it.name }.filter { !it.endsWith(".peaks") }.sorted()
        assertEquals(listOf("$FILM-mp4.mp4", "$FILM-webm.webm"), left)
        youtube.clear()
    }

    /** Whether the player that is used for listening gets on with it. */
    private fun plays(path: String) {
        val player = MediaPlayer()
        try {
            player.setDataSource(path)
            player.setVolume(0f, 0f)
            player.prepare()
            player.start()
            Thread.sleep(700)
            assertTrue("at ${player.currentPosition} ms", player.currentPosition > 200)
        } finally {
            player.release()
        }
    }

    @Test
    fun cancels() {
        File(context.cacheDir, "youtube").deleteRecursively()
        val stopper = thread {
            Thread.sleep(2500)
            youtube.cancel(FILM)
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
            youtube.download("aaaaaaaaaaa") {}
            fail("There is no such video")
        } catch (e: IllegalStateException) {
            assertEquals("This video is no longer available", e.message)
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
