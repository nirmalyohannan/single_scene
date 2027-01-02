package app.singlescene.mobile

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors

/** Kept apart from the engine, so that YouTube's changes cannot affect editing. */
class YouTubeChannel(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "single_scene/youtube")
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newFixedThreadPool(2)
    private val youtube = YouTubeAudio(context)

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "search" -> run(result) { youtube.search(call.argument("words")!!, call.argument("filter")) }
            "formats" -> run(result) { youtube.formats(call.arguments as String) }
            "download" -> run(result) {
                val id = call.argument<String>("id")!!
                val key = call.argument<String>("key") ?: id
                fun tell(progress: Float) {
                    main.post { channel.invokeMethod("progress", listOf(key, progress.toDouble())) }
                }
                when (val picture = call.argument<String>("picture")) {
                    null -> youtube.download(id, ::tell)
                    else -> youtube.downloadVideo(id, key, picture, call.argument("sound"), ::tell)
                }
            }
            "join" -> run(result) {
                val (picture, sound, out) = call.arguments as List<*>
                Joiner.join(picture as String, sound as String?, out as String)
                out
            }
            "cancel" -> {
                youtube.cancel(call.arguments as String)
                result.success(null)
            }
            "clear" -> run(result) {
                youtube.clear()
                null // Flutter cannot read Unit.
            }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, block: () -> Any?) {
        work.execute {
            val outcome = runCatching(block)
            main.post {
                outcome.fold(result::success) {
                    val code = if (it is CancellationException) "cancelled" else "failed"
                    result.error(code, it.message ?: it.javaClass.simpleName, null)
                }
            }
        }
    }
}
