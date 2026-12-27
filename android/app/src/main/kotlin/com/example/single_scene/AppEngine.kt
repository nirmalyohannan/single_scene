package com.example.single_scene

import android.annotation.SuppressLint
import android.content.Context
import com.example.single_scene.engine.TextLayout
import io.flutter.embedding.engine.FlutterEngine

/**
 * The Flutter engine, kept for the whole process rather than one screen, so
 * work goes on after the screen is closed while a service keeps the app alive.
 */
@SuppressLint("StaticFieldLeak") // Only holds the application context.
object AppEngine {
    private var engine: FlutterEngine? = null
    lateinit var background: BackgroundChannel
        private set

    /** Whether the engine existed before the current screen asked for it. */
    var wasRunning = false
        private set

    fun get(context: Context): FlutterEngine = engine?.also { wasRunning = true } ?: run {
        val app = context.applicationContext
        TextLayout.assets = app.assets
        FlutterEngine(app).also {
            EngineChannel(app, it.dartExecutor.binaryMessenger, it.renderer)
            SecretChannel(app, it.dartExecutor.binaryMessenger)
            YouTubeChannel(app, it.dartExecutor.binaryMessenger)
            background = BackgroundChannel(app, it.dartExecutor.binaryMessenger)
            engine = it
        }
    }
}
