package com.example.single_scene

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import com.example.single_scene.engine.EncoderChoice
import com.example.single_scene.engine.Exporter
import com.example.single_scene.engine.Loudness
import com.example.single_scene.engine.Lut
import com.example.single_scene.engine.NoiseProfile
import com.example.single_scene.engine.Onsets
import com.example.single_scene.engine.PreviewPlayer
import com.example.single_scene.engine.Scene
import com.example.single_scene.engine.TextLayout
import com.example.single_scene.engine.TextStyle
import com.example.single_scene.engine.Waveform
import com.example.single_scene.engine.imageRotation
import com.example.single_scene.engine.probeMedia
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors

/** Connects Flutter to the media engine. */
class EngineChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "single_scene/engine")
    private val main = Handler(Looper.getMainLooper())
    private val files = Executors.newFixedThreadPool(2)
    private val exports = Executors.newSingleThreadExecutor()
    private val waveforms = Executors.newSingleThreadExecutor()
    private val voice = VoiceRecorder(context)
    private val player = SoundPlayer()
    private val speech = SpeechToText(context)
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var preview: PreviewPlayer? = null

    @Volatile private var exportCancelled = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> background(files, result) { probeMedia(call.argument<String>("path")!!)?.toMap() }
            "thumbnail" -> background(files, result) {
                thumbnail(
                    call.argument<String>("path")!!,
                    call.argument<Number>("timeUs")!!.toLong(),
                    call.argument<Int>("height")!!,
                )
            }
            "waveform" -> background(waveforms, result) { Waveform.of(call.argument<String>("path")!!) }
            "onsets" -> background(waveforms, result) { Onsets.measure(call.argument<String>("path")!!) }
            "loudness" -> background(waveforms, result) {
                Loudness.measure(
                    call.argument<String>("path")!!,
                    call.argument<Number>("fromUs")!!.toLong(),
                    call.argument<Number>("untilUs")!!.toLong(),
                )
            }
            "findNoise" -> background(waveforms, result) {
                NoiseProfile.of(call.argument<String>("path")!!)
                null
            }
            "listen" -> runCatching { player.play(call.argument<String>("path")!!) }.fold(
                { result.success(null) }, { result.error("failed", describe(it), null) },
            )
            "stopListening" -> {
                player.stop()
                result.success(null)
            }
            "startVoice" -> MainActivity.askToRecord { allowed ->
                if (allowed) {
                    runCatching { voice.start() }.fold(
                        { result.success(true) }, { result.error("failed", describe(it), null) },
                    )
                } else {
                    result.success(false)
                }
            }
            "speechLanguages" -> speech.languages(result::success)
            "startSpeech" -> startSpeech(call, result)
            "cancelSpeech" -> {
                speech.cancel()
                result.success(null)
            }
            "stopVoice" -> result.success(voice.stop())
            "openPreview" -> result.success(
                openPreview(call.argument<Int>("width")!!, call.argument<Int>("height")!!),
            )
            "setScene" -> {
                preview?.setScene(
                    Scene.fromMap(call.argument<Map<*, *>>("scene")!!),
                    call.argument<Number>("timeUs")!!.toLong(),
                )
                result.success(null)
            }
            "measureText" -> background(files, result) {
                val aspect = call.argument<Double>("aspect")!!
                val layout = TextLayout(
                    TextStyle.from(call.argument<Map<*, *>>("text"))!!, aspect.toFloat(),
                )
                listOf(layout.width / TextLayout.UNITS / aspect, (layout.height / TextLayout.UNITS).toDouble())
            }
            "framePixels" -> background(files, result) {
                framePixels(call.argument<String>("path")!!, call.argument<Number>("timeUs")!!.toLong())
            }
            "saveText" -> background(files, result) {
                saveText(call.argument<String>("text")!!, call.argument<String>("name")!!)
                null
            }
            "checkLut" -> background(files, result) {
                Lut.read(call.argument<String>("path")!!)
                null
            }
            "checkFont" -> background(files, result) {
                TextLayout.fontOf(call.argument<String>("path")!!)
                null
            }
            "scopePixels" -> {
                val current = preview
                if (current == null) result.success(null)
                else current.scopePixels { main.post { result.success(it) } }
            }
            "seek" -> {
                preview?.seek(call.argument<Number>("timeUs")!!.toLong())
                result.success(null)
            }
            "play" -> {
                preview?.play()
                result.success(null)
            }
            "pause" -> {
                preview?.pause()
                result.success(null)
            }
            "closePreview" -> {
                closePreview()
                result.success(null)
            }
            "encoderFor" -> background(files, result) {
                EncoderChoice.find(
                    call.argument<Int>("width")!!,
                    call.argument<Int>("height")!!,
                    call.argument<Double>("framesPerSecond")!!.toFloat(),
                )?.let { mapOf("mime" to it.mime, "bitRate" to it.bitRate) }
            }
            "export" -> export(call, result)
            "cancelExport" -> {
                exportCancelled = true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun openPreview(width: Int, height: Int): Long {
        closePreview()
        val target = textures.createSurfaceProducer()
        target.setSize(width, height)
        producer = target
        preview = PreviewPlayer(
            target.surface, width, height,
            onPosition = { timeUs, playing ->
                send("position", mapOf("timeUs" to timeUs, "playing" to playing))
            },
            onError = {
                Log.w("SingleScene", "Preview", it)
                send("previewError", describe(it))
            },
        )
        return target.id()
    }

    private fun startSpeech(call: MethodCall, result: MethodChannel.Result) {
        val scene = Scene.fromMap(call.argument<Map<*, *>>("scene")!!)
        val language = call.argument<String>("language")!!
        // Android asks for this even though the microphone stays off.
        MainActivity.askToRecord { allowed ->
            if (!allowed || Build.VERSION.SDK_INT < 34) {
                return@askToRecord result.error("failed", "Allow the microphone to use the speech model", null)
            }
            speech.start(scene, language, { send("speechProgress", it) }) { outcome ->
                outcome.fold({ words ->
                    result.success(words.map { mapOf("timeUs" to it.timeUs, "text" to it.text) })
                }) {
                    val code = if (it is CancellationException) "cancelled" else "failed"
                    result.error(code, describe(it), null)
                }
            }
        }
    }

    private fun closePreview() {
        preview?.close()
        preview = null
        producer?.release()
        producer = null
    }

    private fun export(call: MethodCall, result: MethodChannel.Result) {
        val scene = Scene.fromMap(call.argument<Map<*, *>>("scene")!!)
        val name = call.argument<String>("name")!!
        exportCancelled = false
        MainActivity.askToShowNotifications()
        ExportService.start(context) { exportCancelled = true }
        background(exports, result, onDone = { ExportService.stop(context) }) {
            val file = File(context.cacheDir, "export.mp4")
            try {
                var shown = -1
                Exporter.export(scene, file.path) { progress ->
                    val percent = (progress * 100).toInt()
                    if (percent != shown) {
                        shown = percent
                        send("exportProgress", progress.toDouble())
                        main.post { ExportService.progress(context, percent) }
                    }
                    !exportCancelled
                }
                saveToGallery(file, name)
            } finally {
                file.delete()
            }
        }
    }

    private fun saveToGallery(file: File, name: String): String {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "$name.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(
                MediaStore.Video.Media.RELATIVE_PATH,
                "${Environment.DIRECTORY_MOVIES}/Single Scene",
            )
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val uri = checkNotNull(
            resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values),
        ) { "Cannot save to the gallery" }
        try {
            resolver.openOutputStream(uri)!!.use { output -> file.inputStream().use { it.copyTo(output) } }
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        return uri.toString()
    }

    private fun saveText(text: String, name: String) {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            // Android would add ".txt" to a text type.
            put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
            put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Single Scene")
        }
        val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)) {
            "Cannot save to Downloads"
        }
        try {
            resolver.openOutputStream(uri)!!.use { it.write(text.toByteArray()) }
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }

    /** A small frame of a video or an image, as RGBA bytes. */
    private fun framePixels(path: String, timeUs: Long): Map<String, Any>? {
        val image = BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = 8 })
        val frame = image?.let {
            val upright = Matrix().apply { postRotate(imageRotation(path).toFloat()) }
            Bitmap.createBitmap(it, 0, 0, it.width, it.height, upright, false)
        } ?: MediaMetadataRetriever().use {
            it.setDataSource(path)
            it.getScaledFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 192, 192)
        } ?: return null
        val colors = IntArray(frame.width * frame.height)
        frame.getPixels(colors, 0, frame.width, 0, 0, frame.width, frame.height)
        val bytes = ByteArray(colors.size * 4)
        for ((i, color) in colors.withIndex()) {
            bytes[i * 4] = Color.red(color).toByte()
            bytes[i * 4 + 1] = Color.green(color).toByte()
            bytes[i * 4 + 2] = Color.blue(color).toByte()
            bytes[i * 4 + 3] = -1
        }
        return mapOf("width" to frame.width, "height" to frame.height, "bytes" to bytes)
    }

    private fun thumbnail(path: String, timeUs: Long, height: Int): ByteArray? =
        MediaMetadataRetriever().use { retriever ->
            retriever.setDataSource(path)
            val frame = retriever.getScaledFrameAtTime(
                timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, height * 2, height,
            ) ?: return null
            ByteArrayOutputStream().use {
                frame.compress(Bitmap.CompressFormat.JPEG, 80, it)
                it.toByteArray()
            }
        }

    private fun background(
        executor: java.util.concurrent.Executor,
        result: MethodChannel.Result,
        onDone: () -> Unit = {},
        work: () -> Any?,
    ) = executor.execute {
        val outcome = runCatching(work)
        main.post {
            onDone()
            outcome.fold(result::success) {
                val code = if (it is CancellationException) "cancelled" else "failed"
                result.error(code, describe(it), null)
            }
        }
    }

    /** Codec errors often have an empty message. */
    private fun describe(error: Throwable): String =
        error.message?.takeIf { it.isNotBlank() } ?: error.toString()

    private fun send(method: String, value: Any) {
        main.post { channel.invokeMethod(method, value) }
    }
}
