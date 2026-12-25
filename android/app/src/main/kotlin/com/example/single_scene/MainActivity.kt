package com.example.single_scene

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import java.lang.ref.WeakReference

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = AppEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) openLink(intent, isNew = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openLink(intent, isNew = true)
    }

    private fun openLink(intent: Intent, isNew: Boolean) {
        val url = intent.data?.takeIf { it.scheme == "singlescene" } ?: return
        // An engine that outlived its last screen is already running.
        AppEngine.background.open("$url", started = isNew || AppEngine.wasRunning)
    }

    override fun onResume() {
        super.onResume()
        visible = WeakReference(this)
    }

    override fun onPause() {
        visible = null
        super.onPause()
    }

    companion object {
        private var visible: WeakReference<MainActivity>? = null

        /** Without this permission work still runs, but its notification is hidden. */
        fun askToShowNotifications() {
            val activity = visible?.get() ?: return
            if (Build.VERSION.SDK_INT < 33) return
            val permission = Manifest.permission.POST_NOTIFICATIONS
            if (activity.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                activity.requestPermissions(arrayOf(permission), 1)
            }
        }
    }
}
