package com.example.single_scene

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.IBinder
import android.os.PowerManager

/** Keeps the app and its connection running while the AI works on a project. */
class AiService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            onStop?.invoke()
            return START_NOT_STICKY
        }
        if (onStop == null) { // The request ended before the service started.
            stopSelf()
            return START_NOT_STICKY
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "AI edits", NotificationManager.IMPORTANCE_LOW),
        )
        startForeground(ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SingleScene:ai")
                .apply { acquire(LIMIT_MS) }
            @Suppress("DEPRECATION") // The newer mode works only with the screen on.
            wifiLock = getSystemService(WifiManager::class.java)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "SingleScene:ai")
                .apply { acquire() }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wifiLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    private fun notification(): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), flags)
        val stop = PendingIntent.getService(
            this, 0, Intent(this, AiService::class.java).setAction(STOP), flags,
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("AI is working on your project")
            .setContentText(project)
            .setProgress(0, 0, true)
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
    }

    companion object {
        private const val CHANNEL = "ai"
        private const val STOP = "stop"
        private const val ID = 2
        private const val LIMIT_MS = 6 * 60 * 60 * 1000L

        private var onStop: (() -> Unit)? = null
        private var project = ""

        /** Call on the main thread while the app is visible. */
        fun start(context: Context, name: String, stop: () -> Unit) {
            onStop = stop
            project = name
            context.startService(Intent(context, AiService::class.java))
        }

        fun stop(context: Context) {
            onStop = null
            context.stopService(Intent(context, AiService::class.java))
        }
    }
}
