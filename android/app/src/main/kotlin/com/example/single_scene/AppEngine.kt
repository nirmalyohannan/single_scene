package com.example.single_scene

import android.annotation.SuppressLint
import android.content.Context
import io.flutter.embedding.engine.FlutterEngine

/**
 * The Flutter engine, kept for the whole process rather than one screen, so
 * work goes on after the screen is closed while a service keeps the app alive.
 */
@SuppressLint("StaticFieldLeak") // Only holds the application context.
object AppEngine {
    private var engine: FlutterEngine? = null

    fun get(context: Context): FlutterEngine = engine ?: run {
        val app = context.applicationContext
        FlutterEngine(app).also {
            EngineChannel(app, it.dartExecutor.binaryMessenger, it.renderer)
            engine = it
        }
    }
}
