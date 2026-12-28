package com.example.single_scene

import android.Manifest
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.app.usage.StorageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Log
import com.example.single_scene.engine.BodyFinder
import com.example.single_scene.engine.Brightener
import com.example.single_scene.engine.CameraFinder
import com.example.single_scene.engine.CameraPath
import com.example.single_scene.engine.Compositor
import com.example.single_scene.engine.DepthFinder
import com.example.single_scene.engine.DocumentText
import com.example.single_scene.engine.EdgeFinder
import com.example.single_scene.engine.EncoderChoice
import com.example.single_scene.engine.ExportSettings
import com.example.single_scene.engine.Exporter
import com.example.single_scene.engine.FindingReader
import com.example.single_scene.engine.Footage
import com.example.single_scene.engine.FoundFile
import com.example.single_scene.engine.Footing
import com.example.single_scene.engine.GlContext
import com.example.single_scene.engine.GpuModel
import com.example.single_scene.engine.HazeRemover
import com.example.single_scene.engine.InBetween
import com.example.single_scene.engine.Loudness
import com.example.single_scene.engine.Lut
import com.example.single_scene.engine.NewSound
import com.example.single_scene.engine.NoiseEraser
import com.example.single_scene.engine.NoiseProfile
import com.example.single_scene.engine.ObjectEraser
import com.example.single_scene.engine.ObjectFinder
import com.example.single_scene.engine.Onsets
import com.example.single_scene.engine.OriginalCopy
import com.example.single_scene.engine.PdfPages
import com.example.single_scene.engine.Places
import com.example.single_scene.engine.PreviewPlayer
import com.example.single_scene.engine.Proxy
import com.example.single_scene.engine.Remake
import com.example.single_scene.engine.Scene
import com.example.single_scene.engine.SceneClip
import com.example.single_scene.engine.SceneRenderer
import com.example.single_scene.engine.SoundSplitter
import com.example.single_scene.engine.SpeechCleaner
import com.example.single_scene.engine.Steadier
import com.example.single_scene.engine.Hold
import com.example.single_scene.engine.TextLayout
import com.example.single_scene.engine.TextStyle
import com.example.single_scene.engine.TiledModel
import com.example.single_scene.engine.Touch
import com.example.single_scene.engine.Waveform
import com.example.single_scene.engine.contactSheetOf
import com.example.single_scene.engine.probeMedia
import com.example.single_scene.engine.stillsOf
import com.example.single_scene.engine.thumbnailOf
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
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
    private val thumbnails = Executors.newSingleThreadExecutor()
    private val exports = Executors.newSingleThreadExecutor()
    private val waveforms = Executors.newSingleThreadExecutor()
    private val picks = Executors.newSingleThreadExecutor()
    private val voice = VoiceRecorder(context)
    private val player = SoundPlayer()
    private val speech = SpeechToText(context)
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var preview: PreviewPlayer? = null

    private val proxies = Executors.newSingleThreadExecutor { Thread(it, "Proxies").apply { priority = Thread.MIN_PRIORITY } }

    /** Belongs to the thread of [exports], like everything that is drawn there. */
    private var finder: ObjectFinder? = null

    @Volatile private var proxyCancelled = false
    @Volatile private var exportCancelled = false
    @Volatile private var exportsFollow = false

    init {
        channel.setMethodCallHandler(this)
        picks.execute { PickedFiles.clear(context) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> background(files, result) { probeMedia(call.argument<String>("path")!!)?.toMap() }
            "pickFiles" -> MainActivity.pickFiles(call.argument<List<String>>("types")!!) { chosen ->
                background(picks, result) { chosen.map { PickedFiles.copy(context, it) } }
            }
            "pdfPages" -> background(files, result) {
                val pages = PdfPages.of(
                    call.argument<String>("path")!!, call.argument<Int>("first")!!, call.argument<Int>("count")!!,
                )
                mapOf("count" to pages.count, "pictures" to pages.pictures)
            }
            "documentText" -> background(files, result) { DocumentText.of(File(call.argument<String>("path")!!)) }
            "thumbnail" -> background(thumbnails, result) {
                thumbnailOf(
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
            "listen" -> runCatching { player.play(call.argument<String>("path")!!, call.argument<Number>("fromMs")!!.toLong()) }.fold(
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
            "mayReadSpeech" -> result.success(mayReadSpeech())
            "askToReadSpeech" -> MainActivity.askToRecord(result::success)
            "cancelSpeech" -> {
                speech.cancel()
                result.success(null)
            }
            "stopVoice" -> result.success(voice.stop())
            "openPreview" -> result.success(
                openPreview(call.argument<Int>("width")!!, call.argument<Int>("height")!!),
            )
            "resizePreview" -> {
                val width = call.argument<Int>("width")!!
                val height = call.argument<Int>("height")!!
                producer?.let {
                    it.setSize(width, height)
                    preview?.resize(it.surface, width, height)
                }
                result.success(null)
            }
            "setScene" -> {
                preview?.setScene(
                    Scene.fromMap(call.argument<Map<*, *>>("scene")!!),
                    call.argument<Number>("timeUs")!!.toLong(),
                    call.argument<List<Number>>("range")?.let { (from, to) -> from.toLong()..to.toLong() },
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
                framePixels(
                    call.argument<String>("path")!!, call.argument<Number>("timeUs")!!.toLong(),
                    call.argument<String>("footage"),
                )
            }
            "contactSheet" -> background(files, result) {
                contactSheetOf(
                    Scene.fromMap(call.argument<Map<*, *>>("scene")!!),
                    call.argument<List<Number>>("timesUs")!!.map { it.toLong() },
                    call.argument<List<String>>("labels")!!,
                    call.argument<Int>("columns")!!,
                )
            }
            "stills" -> background(files, result) {
                stillsOf(
                    Scene.fromMap(call.argument<Map<*, *>>("scene")!!),
                    call.argument<List<Number>>("timesUs")!!.map { it.toLong() },
                )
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
                    call.argument<Boolean>("hdr")!!,
                    ExportSettings.from(call.argument<Map<*, *>>("settings")!!),
                )?.let { mapOf("mime" to it.mime, "bitRate" to it.bitRate) }
            }
            "export" -> {
                val scene = Scene.fromMap(call.argument<Map<*, *>>("scene")!!)
                val settings = ExportSettings.from(call.argument<Map<*, *>>("settings")!!)
                export(call, result) { path, onProgress -> Exporter.export(scene, path, settings, onProgress) }
            }
            "canCopy" -> background(files, result) {
                OriginalCopy.isPossible(
                    call.argument<String>("path")!!, call.argument<Number>("fromUs")!!.toLong(),
                )
            }
            "copyOriginal" -> export(call, result) { path, onProgress ->
                OriginalCopy.run(
                    call.argument<String>("path")!!, call.argument<Number>("fromUs")!!.toLong(),
                    call.argument<Number>("lengthUs")!!.toLong(), path, onProgress,
                )
            }
            "share" -> {
                val send = Intent(Intent.ACTION_SEND).setType("video/mp4")
                    .putExtra(Intent.EXTRA_STREAM, Uri.parse(call.argument<String>("address")!!))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                context.startActivity(
                    Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                result.success(null)
            }
            "openCamera" -> {
                val action = if (call.argument<Boolean>("video")!!) {
                    MediaStore.INTENT_ACTION_VIDEO_CAMERA
                } else {
                    MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA
                }
                try {
                    context.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("camera", "This device has no camera app", null)
                }
            }
            "writeBackup" -> MainActivity.createFile(call.argument<String>("name")!!, "application/zip") { uri ->
                if (uri == null) result.success(false) else {
                    keepRunning("Backing up", result) { onProgress ->
                        try {
                            checkNotNull(context.contentResolver.openOutputStream(uri, "w")) { "It cannot be written" }.use {
                                Backup.write(
                                    it, call.argument<String>("info")!!,
                                    call.argument<List<String>>("folders")!!.map(::File),
                                    call.argument<List<String>>("extra")!!.map(::File), onProgress,
                                )
                            }
                        } catch (e: Exception) {
                            // Half a backup would only be mistaken for one.
                            runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
                            throw e
                        }
                        true
                    }
                }
            }
            "readBackup" -> MainActivity.pickFiles(
                listOf("application/zip", "application/octet-stream", "application/x-zip-compressed"), several = false,
            ) { chosen ->
                val uri = chosen.firstOrNull()
                if (uri == null) result.success(false) else {
                    keepRunning("Restoring", result) { onProgress ->
                        val size = runCatching {
                            context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length }
                        }.getOrNull() ?: 0
                        checkNotNull(context.contentResolver.openInputStream(uri)) { "It cannot be opened" }.use {
                            Backup.read(it, size, File(call.argument<String>("target")!!), onProgress)
                        }
                        true
                    }
                }
            }
            "appSpace" -> background(files, result) {
                val stats = context.getSystemService(StorageStatsManager::class.java).queryStatsForPackage(
                    StorageManager.UUID_DEFAULT, context.packageName, Process.myUserHandle(),
                )
                mapOf(
                    "app" to stats.appBytes, "data" to stats.dataBytes,
                    // Android's own number has compiled code in it, which has to stay.
                    "temporary" to context.cacheDir.walk().filter { it.isFile }.sumOf { it.length() },
                    "free" to context.dataDir.usableSpace,
                    "version" to context.packageManager.getPackageInfo(context.packageName, 0).versionName,
                )
            }
            "clearTemporary" -> background(picks, result) {
                context.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
                null
            }
            "modelSupport" -> background(files, result) {
                val memory = ActivityManager.MemoryInfo()
                context.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
                // A new system can bring another driver.
                val version = "${context.packageManager.getPackageInfo(context.packageName, 0).longVersionCode}/${Build.VERSION.INCREMENTAL}"
                when {
                    memory.totalMem <= LEAST_MEMORY -> "memory"
                    GpuModel.isPossible(context.filesDir, version) -> "yes"
                    else -> "graphics"
                }
            }
            "touchObject" -> background(exports, result) {
                finderFor(call).preview(footing(call), call.argument<Number>("atUs")!!.toLong(), touches(call))
            }
            "followObject" -> keepRunning("Following the object", result, usesFinder = true) { onProgress ->
                finderFor(call).follow(
                    footing(call), call.argument<Number>("atUs")!!.toLong(), touches(call), call.argument<String>("target")!!,
                    onProgress,
                )
                null
            }
            "closeFinder" -> background(exports, result) {
                closeFinder()
                null
            }
            "findDepth" -> keepRunning("Finding what is near", result) { onProgress ->
                DepthFinder.find(
                    File(call.argument<String>("model")!!, "model.tflite"), footing(call), call.argument<String>("target")!!,
                    onProgress,
                )
                null
            }
            "findCamera" -> keepRunning("Following the camera", result) { onProgress ->
                CameraFinder.find(footing(call), call.argument<String>("target")!!, onProgress)
                null
            }
            "steadyZoom" -> background(files, result) { steadier(call.argument<Map<*, *>>("steady"))!!.first.zoom }
            "filmedPlace" -> background(files, result) {
                val (steadier, offsetUs) = steadier(call.argument<Map<*, *>>("steady"))!!
                val m = steadier.at(call.argument<Number>("timeUs")!!.toLong() + offsetUs)
                val x = call.argument<Double>("x")!!
                val y = call.argument<Double>("y")!!
                doubleArrayOf(m[0] * x + m[1] * y + m[2], m[3] * x + m[4] * y + m[5])
            }
            "objectPlaces" -> background(files, result) {
                Places.ofObject(FoundFile.from(call.argument<Map<*, *>>("object"))!!, call.argument<LongArray>("timesUs")!!, steadier(call.argument("steady")))
            }
            "scenePlaces" -> background(files, result) {
                val camera = FoundFile.from(call.argument<Map<*, *>>("camera"))!!
                Places.ofScene(
                    CameraPath.read(camera.path), camera.offsetUs, call.argument<Number>("atUs")!!.toLong(),
                    call.argument<Double>("x")!!, call.argument<Double>("y")!!, call.argument<LongArray>("timesUs")!!,
                    steadier(call.argument("steady")),
                )
            }
            "findEdges" -> keepRunning("Finding the people", result) { onProgress ->
                EdgeFinder.find(
                    File(call.argument<String>("model")!!, "model.tflite"), footing(call), call.argument<String>("target")!!,
                    onProgress,
                )
                null
            }
            "findBody" -> keepRunning("Finding hair, skin and clothes", result) { onProgress ->
                BodyFinder.find(
                    File(call.argument<String>("model")!!, "model.tflite"), footing(call), call.argument<List<String>>("targets")!!,
                    onProgress,
                )
                null
            }
            "splitSound" -> keepRunning("Splitting the sound", result) { onProgress ->
                val part = footing(call)
                SoundSplitter.split(
                    File(call.argument<String>("model")!!), part.path, part.fromUs, part.untilUs,
                    call.argument<List<String>>("targets")!!, onProgress,
                )
                null
            }
            "remake" -> keepRunning("Improving the clip", result) { onProgress ->
                val model = call.argument<String>("model")?.let { File(it, "model.tflite") }
                val strength = call.argument<Number>("strength")?.toFloat() ?: 1f
                if (call.argument<String>("kind") == "speech") {
                    val part = footing(call)
                    return@keepRunning NewSound.make(part.path, part.fromUs, part.untilUs, call.argument<String>("target")!!) { from, until, to ->
                        SpeechCleaner.clean(model!!, part.path, from, until, to, onProgress)
                    }
                }
                Remake.make(
                    footing(call), call.argument<String>("target")!!, call.argument<Boolean>("isLog")!!, onProgress,
                ) { width, height, fps ->
                    when (val kind = call.argument<String>("kind")) {
                        "erase" -> ObjectEraser(
                            width, height, model!!, call.argument<String>("finding")!!,
                            call.argument<Number>("findingOffsetUs")!!.toLong(),
                        )
                        "denoise" -> if (model == null) NoiseEraser(width, height, 1f) else TiledModel.denoiser(width, height, model)
                        "enlarge" -> TiledModel.enlarger(width, height, call.argument<Int>("scale")!!, model!!)
                        "brighten" -> Brightener(width, height, model!!, strength)
                        "clear" -> HazeRemover(width, height, model!!, strength)
                        "smooth" -> {
                            val times = InBetween.timesFor(fps, call.argument<Number>("fps")!!.toFloat())
                            check(times > 1) { "This footage has enough pictures for its speed already" }
                            InBetween(width, height, model!!, times)
                        }
                        else -> error("Unknown kind $kind")
                    }
                }
            }
            "depthAt" -> background(files, result) {
                FindingReader(call.argument<String>("path")!!).use {
                    it.around(
                        call.argument<Number>("timeUs")!!.toLong(), call.argument<Double>("x")!!.toFloat(),
                        call.argument<Double>("y")!!.toFloat(),
                    ).toDouble()
                }
            }
            "makeProxy" -> {
                proxyCancelled = false
                background(proxies, result) {
                    var shown = -1
                    Proxy.make(call.argument<String>("path")!!, call.argument<String>("target")!!) { progress ->
                        // Playing comes first.
                        while (preview?.isPlaying == true && !proxyCancelled) Thread.sleep(30)
                        val percent = (progress * 100).toInt()
                        if (percent != shown) {
                            shown = percent
                            send("proxyProgress", progress.toDouble())
                        }
                        !proxyCancelled
                    }
                    null
                }
            }
            "cancelProxy" -> {
                proxyCancelled = true
                result.success(null)
            }
            "cancelExport" -> {
                exportCancelled = true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun finderFor(call: MethodCall) =
        finder ?: ObjectFinder(File(call.argument<String>("model")!!)).also { finder = it }

    private fun closeFinder() {
        finder?.close()
        finder = null
    }

    /** What holds a clip still, and what has to be added to the times of its file. */
    private fun steadier(map: Map<*, *>?): Pair<Steadier, Long>? = Hold.from(map)?.let {
        Steadier(CameraPath.read(it.file.path), it.strength, it.still) to it.file.offsetUs
    }

    /** The part of a file that a model should look at. */
    private fun footing(call: MethodCall) = Footing(
        call.argument<String>("path")!!, call.argument<Boolean>("isImage")!!,
        call.argument<Number>("fromUs")?.toLong() ?: 0, call.argument<Number>("untilUs")?.toLong() ?: 0,
        call.argument<String>("footage")?.let(Footage::camera),
    )

    /** Written as x, y and whether it is the object, one after the other. */
    private fun touches(call: MethodCall) = call.argument<List<Number>>("touches")!!.chunked(3) { (x, y, isObject) ->
        Touch(x.toFloat(), y.toFloat(), isObject.toInt() == 1)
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

    /** Android wants the microphone allowed for this, even though it stays off. */
    private fun mayReadSpeech() =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun startSpeech(call: MethodCall, result: MethodChannel.Result) {
        val scene = Scene.fromMap(call.argument<Map<*, *>>("scene")!!)
        val language = call.argument<String>("language")!!
        // The AI may work while nobody is there to answer a question.
        val ask = call.argument<Boolean>("ask")!!
        val whenKnown: ((Boolean) -> Unit) -> Unit =
            if (ask) MainActivity::askToRecord else { then -> then(mayReadSpeech()) }
        whenKnown { allowed ->
            if (!allowed || Build.VERSION.SDK_INT < 34) {
                return@whenKnown result.error("failed", "Allow the microphone to use the speech model", null)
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

    /** Runs [write] in the background, then moves its file to the gallery. */
    private fun export(
        call: MethodCall,
        result: MethodChannel.Result,
        write: (path: String, onProgress: (Float) -> Boolean) -> Unit,
    ) {
        val name = call.argument<String>("name")!!
        // Android starts no service with the screen off, so it goes on until the
        // last export. A cancel between two exports counts for the next one.
        val more = call.argument<Boolean>("more") ?: false
        if (!exportsFollow) exportCancelled = false
        exportsFollow = false
        MainActivity.askToShowNotifications()
        ExportService.start(context) { exportCancelled = true }
        background(exports, result, onDone = { if (!exportsFollow) ExportService.stop(context) }) {
            closeFinder()
            val file = File(context.cacheDir, "export.mp4")
            try {
                var shown = -1
                write(file.path) { progress ->
                    val percent = (progress * 100).toInt()
                    if (percent != shown) {
                        shown = percent
                        send("exportProgress", progress.toDouble())
                        main.post { ExportService.progress(context, percent) }
                    }
                    !exportCancelled
                }
                saveToGallery(file, name).also { exportsFollow = more }
            } finally {
                file.delete()
            }
        }
    }

    /** Runs [work] in the background, also while another app is in front. */
    private fun keepRunning(
        title: String, result: MethodChannel.Result, usesFinder: Boolean = false, work: ((Float) -> Boolean) -> Any?,
    ) {
        exportCancelled = false
        MainActivity.askToShowNotifications()
        ExportService.start(context, title) { exportCancelled = true }
        background(exports, result, onDone = { ExportService.stop(context) }) {
            if (!usesFinder) closeFinder()
            var shown = -1
            work { progress ->
                val percent = (progress * 100).toInt()
                if (percent != shown) {
                    shown = percent
                    send("exportProgress", progress.toDouble())
                    main.post { ExportService.progress(context, percent) }
                }
                !exportCancelled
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

    /** A small, ungraded frame of a video or an image, as RGBA bytes. */
    private fun framePixels(path: String, timeUs: Long, footage: String?): Map<String, Any>? {
        val facts = probeMedia(path) ?: return null
        val shrink = minOf(1f, 192f / maxOf(facts.width, facts.height))
        val width = (facts.width * shrink).toInt().coerceAtLeast(1)
        val height = (facts.height * shrink).toInt().coerceAtLeast(1)
        val clip = SceneClip(
            path, 0, Scene.US, sourceInUs = timeUs, isImage = facts.kind == "image",
            footage = footage?.let(Footage::camera),
        )
        val bytes = GlContext().use {
            Compositor(width, height).use { compositor ->
                SceneRenderer(Scene(width, height, 30, 1, listOf(listOf(clip)), emptyList()), compositor).use {
                    it.render(0)
                    compositor.pixels(width, height)
                }
            }
        }
        return mapOf("width" to width, "height" to height, "bytes" to bytes)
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

    private companion object {
        /** Models, a decoder and the preview together need more than phones with 6 GB can spare. */
        const val LEAST_MEMORY = 6_500_000_000L
    }
}
