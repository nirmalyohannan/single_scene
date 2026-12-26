package com.example.single_scene

import android.content.Context
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Lets Flutter keep the app alive for the AI, and passes on pairing links. */
class BackgroundChannel(context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "single_scene/background")
    private var link: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "begin" -> {
                    MainActivity.askToShowNotifications()
                    AiService.start(context, call.arguments as String) {
                        channel.invokeMethod("stop", null)
                    }
                    result.success(null)
                }
                "end" -> {
                    AiService.stop(context)
                    result.success(null)
                }
                "mayRunInBackground" -> result.success(
                    context.getSystemService(PowerManager::class.java)
                        .isIgnoringBatteryOptimizations(context.packageName),
                )
                "askToRunInBackground" -> {
                    MainActivity.askToRunInBackground()
                    result.success(null)
                }
                "deviceName" -> result.success(
                    Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
                        ?.takeIf { it.isNotBlank() } ?: Build.MODEL,
                )
                "takeLink" -> {
                    result.success(link)
                    link = null
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Keeps the link until Flutter has started and asks for it. */
    fun open(url: String, started: Boolean) {
        if (started) channel.invokeMethod("link", url) else link = url
    }
}
