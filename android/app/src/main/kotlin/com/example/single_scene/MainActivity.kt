package com.example.single_scene

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import java.lang.ref.WeakReference

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = AppEngine.get(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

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
