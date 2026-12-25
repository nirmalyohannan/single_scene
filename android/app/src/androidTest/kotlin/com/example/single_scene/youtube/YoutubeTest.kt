package com.example.single_scene.youtube

import android.os.Bundle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Needs internet access. Reads about 10 KB of one Creative Commons video. */
@RunWith(AndroidJUnit4::class)
class YoutubeTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    private fun report(key: String, block: () -> String) {
        val start = System.nanoTime()
        val value = runCatching(block).getOrElse { "FAILED ${it.message}" }
        val ms = (System.nanoTime() - start) / 1_000_000
        instrumentation.sendStatus(0, Bundle().apply { putString(key, "[$ms ms] $value") })
    }

    @Test
    fun spike() {
        val ytdl = YoutubeDL.getInstance()
        report("yt_init") { ytdl.init(context); "${ytdl.version(context)}" }
        report("yt_update") {
            "${ytdl.updateYoutubeDL(context, YoutubeDL.UpdateChannel.STABLE)} ${ytdl.version(context)}"
        }
        report("yt_version") { ytdl.execute(YoutubeDLRequest(emptyList()).addOption("--version")).out.trim() }
        report("yt_search") {
            ytdl.execute(
                YoutubeDLRequest("ytsearch3:big buck bunny blender")
                    .addOption("--flat-playlist").addOption("--print", "%(id)s|%(title)s|%(duration)s"),
            ).out.trim()
        }
        report("yt_audio") {
            val out = File(context.cacheDir, "yt.m4a").apply { delete() }
            val result = ytdl.execute(
                YoutubeDLRequest("https://www.youtube.com/watch?v=aqz-KE-bpKQ")
                    .addOption("-f", "bestaudio[ext=m4a]").addOption("--test")
                    .addOption("--fixup", "never").addOption("-o", out.path),
            )
            "${out.length()} bytes; ${result.err.takeLast(500)}"
        }
    }
}
