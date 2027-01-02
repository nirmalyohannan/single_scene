package app.singlescene.mobile

import android.content.Context
import android.net.Uri
import android.util.Log
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLException
import com.yausername.youtubedl_android.YoutubeDLRequest
import org.json.JSONObject
import java.io.File
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Finds sounds and videos on YouTube and copies them to the phone, with yt-dlp.
 *
 * YouTube changes often, so yt-dlp updates itself: once a week, and when
 * something fails. Every method takes seconds and belongs on another thread.
 */
class YouTubeAudio(private val context: Context) {
    private val tool = YoutubeDL.getInstance()
    private val settings = context.getSharedPreferences("youtube", Context.MODE_PRIVATE)

    /** The videos whose sound is on its way. */
    private val coming: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /**
     * Videos for some words, or the one that a pasted link points to. [filter] is what
     * YouTube's own page calls `sp`, see search_filter.dart.
     */
    fun search(words: String, filter: String? = null): List<Map<String, Any?>> {
        val linked = LINK.find(words)?.groupValues?.get(1)
        if (linked == null) {
            return list(
                if (filter == null) "ytsearch$RESULTS:$words"
                else "https://www.youtube.com/results?search_query=${Uri.encode(words)}&sp=${Uri.encode(filter)}",
            )
        }
        // Searching for the id is twice as quick as opening the video's page.
        return list("ytsearch5:$linked").filter { it["id"] == linked }.ifEmpty { list(address(linked)) }
    }

    private fun list(what: String): List<Map<String, Any?>> {
        val request = {
            YoutubeDLRequest(what)
                .addOption("--dump-json").addOption("--flat-playlist").addOption("--no-playlist")
                .addOption("--playlist-items", "1:$RESULTS")
        }
        val found = ask(listOf(request))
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

    /** The formats of a video as JSON. What can be used is decided in search_filter.dart. */
    fun formats(id: String): String = ask(
        listOf(QUICK, "default").map { client ->
            {
                YoutubeDLRequest(address(id)).addOption("--no-playlist")
                    .addOption("--extractor-args", "youtube:player_client=$client")
                    .addOption("--print", FORMAT_FIELDS)
            }
        },
    )

    /**
     * Copies a video in one of its [formats]. YouTube has its [picture] and [sound] in two
     * files, which are put into one without encoding them again. [key] is its name here.
     */
    fun downloadVideo(id: String, key: String, picture: String, sound: String?, onProgress: (Float) -> Unit): String {
        val folder = folder()
        fun files() = folder.listFiles().orEmpty().filter { it.name.startsWith("$key.") }
        files().firstOrNull { it.name.count { c -> c == '.' } == 1 }?.let { return it.path }
        check(coming.add(key)) { "This video is already being fetched" }
        try {
            // One after the other, and the picture is nearly all of it.
            var second = false
            var last = 0f
            fetch(id, key, listOfNotNull(picture, sound).joinToString(","), "$key.%(format_id)s") {
                if (sound != null && it < last - 0.5f) second = true
                last = it
                onProgress(if (sound == null) it else if (second) 0.95f + it * 0.05f else it * 0.95f)
            }
            fun part(format: String) = checkNotNull(files().firstOrNull { it.name.startsWith("$key.$format.") && it.extension != "part" }) {
                "YouTube sent no video"
            }
            val from = part(picture)
            val whole = File(folder, "$key.joining.${from.extension}")
            Joiner.join(from.path, sound?.let { part(it).path }, whole.path) { key in coming }
            val done = File(folder, "$key.${from.extension}")
            check(whole.renameTo(done)) { "The video could not be saved" }
            files().filter { it != done }.forEach { it.delete() }
            return done.path
        } catch (e: Exception) {
            files().forEach { it.delete() }
            throw e
        } finally {
            coming.remove(key)
        }
    }

    /** What was fetched, without what is too old to be wanted again. */
    private fun folder(): File {
        val folder = File(context.cacheDir, "youtube").apply { mkdirs() }
        val oldest = System.currentTimeMillis() - TimeUnit.HOURS.toMillis(2)
        folder.listFiles()?.filter { it.lastModified() < oldest }?.forEach { it.delete() }
        return folder
    }

    private fun fetch(id: String, key: String, format: String, name: String, onProgress: (Float) -> Unit) {
        // YouTube refuses the quick way now and then, and often accepts it a moment later.
        val requests = listOf(QUICK, QUICK, "default").map { client ->
            {
                YoutubeDLRequest(address(id)).addOption("-f", format).addOption("--no-playlist")
                    .addOption("--extractor-args", "youtube:player_client=$client")
                    // The fixes need ffmpeg, and Android plays the files without them.
                    .addOption("--fixup", "never").addOption("--no-mtime")
                    .addOption("-o", "${folder().path}/$name.%(ext)s")
            }
        }
        ask(requests, key, onProgress)
    }

    /**
     * Copies the best sound as YouTube has it, without encoding it again. The
     * file stays for a while, so importing after listening takes no time.
     * Android's player cannot play these sounds from the internet.
     */
    fun download(id: String, onProgress: (Float) -> Unit): String {
        val folder = folder()
        fun files() = folder.listFiles().orEmpty().filter { it.name.startsWith("$id.") }
        fun finished() = files().firstOrNull { it.extension in listOf("webm", "m4a", "mp4", "mp3", "ogg", "opus") }
        finished()?.let { return it.path }
        check(coming.add(id)) { "This sound is already being fetched" }
        try {
            fetch(id, id, BEST, id, onProgress)
            return checkNotNull(finished()) { "YouTube sent no sound" }.path
        } catch (e: Exception) {
            files().forEach { it.delete() }
            throw e
        } finally {
            coming.remove(id)
        }
    }

    /** Deletes the sounds that were fetched but not imported. */
    fun clear() {
        File(context.cacheDir, "youtube").listFiles()
            ?.filter { it.name.substringBefore('.') !in coming }?.forEach { it.delete() }
    }

    fun cancel(id: String) {
        if (coming.remove(id)) tool.destroyProcessById(id)
    }

    /** Tries each of [requests] until one works. [id] is given if it can be cancelled. */
    private fun ask(
        requests: List<() -> YoutubeDLRequest>, id: String? = null, onProgress: (Float) -> Unit = {},
    ): String {
        fun once(request: () -> YoutubeDLRequest): Result<String> {
            if (id != null && id !in coming) throw CancellationException("Cancelled")
            return try {
                val answer = tool.execute(request(), id, false) { percent, _, _ ->
                    if (percent >= 0) onProgress(percent / 100)
                }
                Result.success(answer.out)
            } catch (_: YoutubeDL.CanceledException) {
                throw CancellationException("Cancelled")
            } catch (e: YoutubeDLException) {
                if (id != null && id !in coming) throw CancellationException("Cancelled")
                Log.w("YouTubeAudio", e.message.orEmpty().takeLast(1500))
                Result.failure(e)
            }
        }
        tool.init(context)
        fun sinceUpdate() = System.currentTimeMillis() - settings.getLong(UPDATED, 0)
        if (sinceUpdate() > TimeUnit.DAYS.toMillis(7)) update()
        var result = Result.success("")
        for (request in requests) {
            result = once(request)
            result.onSuccess { return it }
        }
        // YouTube may have changed since the last update.
        val reason = explain(result.exceptionOrNull()?.message.orEmpty())
        if (reason == null && sinceUpdate() > TimeUnit.HOURS.toMillis(1) && update()) {
            result = once(requests.last())
        }
        return result.getOrElse { throw failure(it) }
    }

    /** Whether it worked. Without it, the version on the phone may still do. */
    private fun update(): Boolean = runCatching {
        tool.updateYoutubeDL(context, YoutubeDL.UpdateChannel.STABLE)
        settings.edit().putLong(UPDATED, System.currentTimeMillis()).apply()
    }.isSuccess

    fun version(): String? = tool.version(context)

    companion object {
        private const val RESULTS = 20

        /** Also in scene_bridge. */
        private const val FORMAT_FIELDS = "%(formats.:.{format_id,width,height,fps,vcodec,acodec,protocol," +
            "dynamic_range,filesize,filesize_approx,format_note,abr,audio_channels,language_preference})j"
        private const val UPDATED = "updated"
        // Some films also have surround sound, which is large and mixed down anyway.
        private const val BEST = "bestaudio[audio_channels<=?2][protocol^=http]/bestaudio"

        /** A YouTube app whose addresses work without solving a puzzle, which takes 15 seconds. */
        private const val QUICK = "visionos"
        private val LINK = Regex("""(?:youtube\.com/(?:watch\?\S*?v=|shorts/|live/|embed/)|youtu\.be/)([\w-]{11})""")

        private fun address(id: String) = "https://www.youtube.com/watch?v=$id"

        private fun JSONObject.textOrNull(key: String) =
            if (isNull(key)) null else optString(key).ifEmpty { null }

        private fun failure(e: Throwable): Exception {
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
            listOf("Video unavailable", "video is unavailable", "video is not available", "has been removed", "no longer available", "been terminated") to
                "This video is no longer available",
            listOf("live event will begin", "Premieres in") to "This video has not started yet",
            listOf(
                "Failed to resolve", "Network is unreachable", "No address associated", "timed out",
                "Connection refused", "Connection reset",
            ) to "YouTube cannot be reached. Check the internet connection",
        )
    }
}
