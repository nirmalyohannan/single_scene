package com.example.single_scene

import android.content.Context
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLException
import com.yausername.youtubedl_android.YoutubeDLRequest
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.CancellationException
import java.util.concurrent.TimeUnit

/**
 * Finds sound on YouTube and copies it to the phone, with yt-dlp.
 *
 * YouTube changes often, so yt-dlp updates itself: once a week, and when
 * something fails. Every method takes seconds and belongs on another thread.
 */
class YouTubeAudio(private val context: Context) {
    private val tool = YoutubeDL.getInstance()
    private val settings = context.getSharedPreferences("youtube", Context.MODE_PRIVATE)

    @Volatile private var download: String? = null

    /** Videos for some words, or the one that a pasted link points to. */
    fun search(words: String): List<Map<String, Any?>> {
        val linked = LINK.find(words)?.groupValues?.get(1)
        val found = ask {
            YoutubeDLRequest(linked?.let(::address) ?: "ytsearch$RESULTS:$words")
                .addOption("--dump-json").addOption("--flat-playlist").addOption("--no-playlist")
        }
        return found.lineSequence().filter { it.startsWith("{") }.map(::JSONObject)
            // Live streams have no end that could be copied.
            .filter { it.optDouble("duration", 0.0) > 0 }
            .map {
                val id = it.getString("id")
                mapOf(
                    "id" to id,
                    "title" to it.optString("title", id),
                    "author" to (it.textOrNull("channel") ?: it.textOrNull("uploader")),
                    "durationUs" to (it.getDouble("duration") * 1_000_000).toLong(),
                    "address" to address(id),
                    "picture" to "https://i.ytimg.com/vi/$id/mqdefault.jpg",
                )
            }.toList()
    }

    /** An address that a player can play for some hours. */
    fun stream(id: String): String =
        ask { YoutubeDLRequest(address(id)).addOption("-f", LISTEN).addOption("--get-url") }
            .lineSequence().first { it.startsWith("http") }

    /** Copies the best sound as YouTube has it, without encoding it again. */
    fun download(id: String, onProgress: (Float) -> Unit): String {
        val folder = File(context.cacheDir, "youtube").apply {
            deleteRecursively()
            mkdirs()
        }
        val name = UUID.randomUUID().toString()
        download = name
        try {
            ask(name, onProgress) {
                YoutubeDLRequest(address(id)).addOption("-f", BEST)
                    // The fixes need ffmpeg, and Android plays the files without them.
                    .addOption("--fixup", "never").addOption("--no-mtime").addOption("--no-part")
                    .addOption("-o", "${folder.path}/sound.%(ext)s")
            }
            return checkNotNull(folder.listFiles()?.singleOrNull()) { "YouTube sent no sound" }.path
        } catch (e: Exception) {
            folder.deleteRecursively()
            throw e
        } finally {
            download = null
        }
    }

    fun cancelDownload() {
        val name = download ?: return
        download = null
        tool.destroyProcessById(name)
    }

    private fun ask(
        name: String? = null,
        onProgress: (Float) -> Unit = {},
        request: () -> YoutubeDLRequest,
    ): String {
        fun once() = tool.execute(request(), name, false) { percent, _, _ ->
            if (percent >= 0) onProgress(percent / 100)
        }.out
        tool.init(context)
        val sinceUpdate = System.currentTimeMillis() - settings.getLong(UPDATED, 0)
        if (sinceUpdate > TimeUnit.DAYS.toMillis(7)) update()
        try {
            return once()
        } catch (_: YoutubeDL.CanceledException) {
            throw CancellationException("Cancelled")
        } catch (e: YoutubeDLException) {
            if (name != null && download == null) throw CancellationException("Cancelled")
            // YouTube may have changed since the last update.
            val worthIt = explain(e.message.orEmpty()) == null &&
                System.currentTimeMillis() - settings.getLong(UPDATED, 0) > TimeUnit.HOURS.toMillis(1)
            if (!worthIt || !update()) throw failure(e)
            try {
                return once()
            } catch (_: YoutubeDL.CanceledException) {
                throw CancellationException("Cancelled")
            } catch (again: YoutubeDLException) {
                throw failure(again)
            }
        }
    }

    /** Whether it worked. Without it, the version on the phone may still do. */
    private fun update(): Boolean = runCatching {
        tool.updateYoutubeDL(context, YoutubeDL.UpdateChannel.STABLE)
        settings.edit().putLong(UPDATED, System.currentTimeMillis()).apply()
    }.isSuccess

    fun version(): String? = tool.version(context)

    companion object {
        private const val RESULTS = 20
        private const val UPDATED = "updated"
        private const val BEST = "bestaudio[protocol^=http]/bestaudio"
        private const val LISTEN = "bestaudio[ext=m4a][protocol^=http]/bestaudio"
        private val LINK = Regex("""(?:youtube\.com/(?:watch\?\S*?v=|shorts/|live/|embed/)|youtu\.be/)([\w-]{11})""")

        private fun address(id: String) = "https://www.youtube.com/watch?v=$id"

        private fun JSONObject.textOrNull(key: String) =
            if (isNull(key)) null else optString(key).ifEmpty { null }

        private fun failure(e: Exception): Exception {
            val message = e.message.orEmpty()
            val first = message.lineSequence().firstOrNull { it.startsWith("ERROR:") }
                ?.removePrefix("ERROR:")?.trim()
            return IllegalStateException(explain(message) ?: first ?: message.take(200), e)
        }

        /** Why it failed, if it is a reason that an update cannot help with. */
        fun explain(message: String): String? = REASONS.firstOrNull { (signs, _) ->
            signs.any { message.contains(it, ignoreCase = true) }
        }?.second

        private val REASONS = listOf(
            listOf("confirm your age", "age-restricted", "inappropriate for some users") to
                "This video is only for signed-in adults, so it cannot be imported",
            listOf("in your country", "your location", "geo restrict", "geo-restrict") to
                "This video is blocked in your country",
            listOf("not a bot", "Too Many Requests", "HTTP Error 429") to
                "YouTube is refusing this network for now. Try again later or on another network",
            listOf("members-only", "join this channel", "requires payment", "Premium members") to
                "This video is only for paying members",
            listOf("Private video") to "This video is private",
            listOf("Video unavailable", "has been removed", "no longer available", "been terminated") to
                "This video is no longer available",
            listOf("live event will begin", "Premieres in") to "This video has not started yet",
            listOf(
                "Failed to resolve", "Network is unreachable", "No address associated", "timed out",
                "Connection refused", "Connection reset",
            ) to "YouTube cannot be reached. Check the internet connection",
        )
    }
}
