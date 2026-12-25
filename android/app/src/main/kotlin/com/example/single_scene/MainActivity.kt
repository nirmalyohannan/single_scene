package com.example.single_scene

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var engineChannel: EngineChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        engineChannel = EngineChannel(
            applicationContext, flutterEngine.dartExecutor.binaryMessenger, flutterEngine.renderer,
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        engineChannel?.close()
        engineChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
