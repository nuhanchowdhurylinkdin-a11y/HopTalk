package com.lora.hoptalk

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.graphics.BitmapFactory
import android.os.Build
import android.os.IBinder

class MeshForegroundService : Service() {
    override fun onCreate() {
        super.onCreate()
        createServiceChannel()
        startForeground(SERVICE_NOTIFICATION_ID, serviceNotification())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createServiceChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            SERVICE_CHANNEL_ID,
            "Background connection",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps HopTalk available to receive nearby messages"
            setShowBadge(false)
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun serviceNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, SERVICE_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.mipmap.launcher_icon)
            .setLargeIcon(BitmapFactory.decodeResource(resources, R.mipmap.launcher_icon))
            .setContentTitle("HopTalk is running in the background")
            .setContentText("Nearby mesh and optional LoRa gateway")
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    companion object {
        const val SERVICE_CHANNEL_ID = "hoptalk_background_connection"
        const val SERVICE_NOTIFICATION_ID = 7101
        const val ACTION_STOP = "com.lora.hoptalk.STOP_BACKGROUND_SERVICE"
    }
}
