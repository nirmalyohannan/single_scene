package com.example.single_scene

import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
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

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != RECORD) return
        val answer = onRecordAnswer
        onRecordAnswer = null
        answer?.invoke(results.firstOrNull() == PackageManager.PERMISSION_GRANTED)
    }

    @Deprecated("The replacement needs another kind of activity")
    override fun onActivityResult(code: Int, result: Int, data: Intent?) {
        if (code == CREATE) {
            val answer = onCreated
            onCreated = null
            answer?.invoke(data?.data?.takeIf { result == RESULT_OK })
            return
        }
        if (code != PICK) return super.onActivityResult(code, result, data)
        val answer = onPicked
        onPicked = null
        val several = data?.clipData
        answer?.invoke(
            when {
                result != RESULT_OK || data == null -> emptyList()
                several != null -> (0 until several.itemCount).map { several.getItemAt(it).uri }
                else -> listOfNotNull(data.data)
            },
        )
    }

    companion object {
        private const val RECORD = 2
        private const val PICK = 4711
        private const val CREATE = 4712
        private var onCreated: ((Uri?) -> Unit)? = null
        private var onPicked: ((List<Uri>) -> Unit)? = null

        /** Shows the phone's files. [types] are MIME types; none allows all. */
        fun pickFiles(types: List<String>, several: Boolean = true, then: (List<Uri>) -> Unit) {
            val activity = visible?.get() ?: return then(emptyList())
            onPicked?.invoke(emptyList())
            onPicked = then
            val open = Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("*/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, several)
            if (types.isNotEmpty()) open.putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(open, PICK)
            } catch (e: ActivityNotFoundException) {
                onPicked = null
                then(emptyList())
            }
        }

        /** Lets the user choose where a new file goes. */
        fun createFile(name: String, type: String, then: (Uri?) -> Unit) {
            val activity = visible?.get() ?: return then(null)
            onCreated?.invoke(null)
            onCreated = then
            val create = Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(type)
                .putExtra(Intent.EXTRA_TITLE, name)
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(create, CREATE)
            } catch (e: ActivityNotFoundException) {
                onCreated = null
                then(null)
            }
        }

        private var onRecordAnswer: ((Boolean) -> Unit)? = null

        /** Calls [then] with whether the microphone may be used, asking if needed. */
        fun askToRecord(then: (Boolean) -> Unit) {
            val activity = visible?.get() ?: return then(false)
            val permission = Manifest.permission.RECORD_AUDIO
            if (activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
                return then(true)
            }
            onRecordAnswer?.invoke(false)
            onRecordAnswer = then
            activity.requestPermissions(arrayOf(permission), RECORD)
        }

        private var visible: WeakReference<MainActivity>? = null

        /**
         * Without this, some phones freeze the app soon after the screen turns
         * off, even while its service runs.
         */
        @SuppressLint("BatteryLife") // The app is not in the Play Store, whose rules limit this.
        fun askToRunInBackground() {
            val activity = visible?.get() ?: return
            activity.startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${activity.packageName}"),
                ),
            )
        }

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
