package com.example.single_scene

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock

/** Keeps the app running, and the processor awake, during an export or a backup. */
class ExportService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == CANCEL) {
            onCancel?.invoke()
            return START_NOT_STICKY
        }
        if (onCancel == null) { // The export ended before the service started.
            stopSelf()
            return START_NOT_STICKY
        }
        manager(this).createNotificationChannel(
            NotificationChannel(CHANNEL, "Exports", NotificationManager.IMPORTANCE_LOW),
        )
        val type = if (Build.VERSION.SDK_INT >= 35) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
        } else {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        }
        try {
            startForeground(ID, notification(this, 0), type)
        } catch (_: IllegalStateException) {
            // Not with the app in the background. Then the AI's own service,
            // which asked for the work, keeps the app running.
            stopSelf()
            return START_NOT_STICKY
        }
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SingleScene:export")
                .apply { acquire(LIMIT_MS) }
        }
        return START_NOT_STICKY
    }

    /** Android allows 6 hours a day, then stops the app if it does not stop itself. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        onCancel?.invoke()
        stopSelf()
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "export"
        private const val CANCEL = "cancel"
        private const val ID = 1
        private const val LIMIT_MS = 6 * 60 * 60 * 1000L

        private var onCancel: (() -> Unit)? = null
        private var title = ""
        private var lastShown = 0L

        private fun manager(context: Context) =
            context.getSystemService(NotificationManager::class.java)

        /** Call on the main thread while the app is visible. */
        fun start(context: Context, title: String = "Exporting video", cancel: () -> Unit) {
            onCancel = cancel
            this.title = title
            context.startService(Intent(context, ExportService::class.java))
        }

        fun progress(context: Context, percent: Int) {
            val now = SystemClock.elapsedRealtime()
            // Android drops updates that come faster than about five a second.
            if (onCancel == null || now - lastShown < 1000) return
            lastShown = now
            manager(context).notify(ID, notification(context, percent))
        }

        fun stop(context: Context) {
            onCancel = null
            context.stopService(Intent(context, ExportService::class.java))
            manager(context).cancel(ID)
        }

        private fun notification(context: Context, percent: Int): Notification {
            val flags = PendingIntent.FLAG_IMMUTABLE
            val open = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java), flags,
            )
            val cancel = PendingIntent.getService(
                context, 0, Intent(context, ExportService::class.java).setAction(CANCEL), flags,
            )
            return Notification.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_upload)
                .setContentTitle(title)
                .setContentText("$percent%")
                .setProgress(100, percent, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(open)
                .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
                .build()
        }
    }
}
