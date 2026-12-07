package com.lora.hoptalk

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.app.PendingIntent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import java.security.MessageDigest

object LocalNotifications {
    private const val PREFS = "hoptalk_notifications"
    private const val APP_MUTED = "app_muted"
    private const val DEFAULT_SOUND = "default_sound_uri"
    private const val DEFAULT_SOUND_NAME = "default_sound_name"
    private const val PEER_MUTED_PREFIX = "peer_muted_"
    private const val PEER_SOUND_PREFIX = "peer_sound_"
    private const val PEER_SOUND_NAME_PREFIX = "peer_sound_name_"

    fun settings(context: Context): Map<String, Any> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val muted = mutableMapOf<String, Boolean>()
        val sounds = mutableMapOf<String, String>()
        prefs.all.forEach { (key, value) ->
            if (key.startsWith(PEER_MUTED_PREFIX)) {
                muted[key.removePrefix(PEER_MUTED_PREFIX)] = value as? Boolean ?: false
            }
            if (key.startsWith(PEER_SOUND_NAME_PREFIX)) {
                sounds[key.removePrefix(PEER_SOUND_NAME_PREFIX)] = value as? String ?: "Custom sound"
            }
        }
        return mapOf(
            "appMuted" to prefs.getBoolean(APP_MUTED, false),
            "defaultSoundName" to (prefs.getString(DEFAULT_SOUND_NAME, "Device default") ?: "Device default"),
            "mutedPeers" to muted,
            "peerSoundNames" to sounds
        )
    }

    fun setAppMuted(context: Context, muted: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(APP_MUTED, muted).apply()
    }

    fun setPeerMuted(context: Context, peerId: String, muted: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(PEER_MUTED_PREFIX + peerId, muted).apply()
    }

    fun saveSound(context: Context, peerId: String?, uri: Uri, name: String) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val editor = prefs.edit()
        if (peerId == null) {
            editor.putString(DEFAULT_SOUND, uri.toString())
            editor.putString(DEFAULT_SOUND_NAME, name)
        } else {
            editor.putString(PEER_SOUND_PREFIX + peerId, uri.toString())
            editor.putString(PEER_SOUND_NAME_PREFIX + peerId, name)
        }
        editor.apply()
    }

    fun clearSound(context: Context, peerId: String?) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (peerId == null) {
            prefs.edit()
                .remove(DEFAULT_SOUND)
                .remove(DEFAULT_SOUND_NAME)
                .apply()
        } else {
            prefs.edit()
                .remove(PEER_SOUND_PREFIX + peerId)
                .remove(PEER_SOUND_NAME_PREFIX + peerId)
                .apply()
        }
    }

    fun showIncoming(
        context: Context,
        peerId: String,
        senderName: String,
        message: String,
        appForeground: Boolean
    ) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (appForeground || prefs.getBoolean(APP_MUTED, false) ||
            prefs.getBoolean(PEER_MUTED_PREFIX + peerId, false)) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return

        val sound = prefs.getString(PEER_SOUND_PREFIX + peerId, null)
            ?: prefs.getString(DEFAULT_SOUND, null)
        val channelId = channelId(sound)
        createMessageChannel(context, channelId, sound)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = "${context.packageName}.OPEN_CHAT.$peerId"
            putExtra(NotificationIntentData.ACTION, NotificationIntentData.OPEN_CHAT)
            putExtra(NotificationIntentData.PEER_ID, peerId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            peerId.hashCode(),
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val replyIntent = Intent(context, MainActivity::class.java).apply {
            action = "${context.packageName}.REPLY.$peerId"
            putExtra(NotificationIntentData.ACTION, NotificationIntentData.REPLY)
            putExtra(NotificationIntentData.PEER_ID, peerId)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val replyFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            })
        val replyPendingIntent = PendingIntent.getActivity(
            context,
            peerId.hashCode() xor 0x5250,
            replyIntent,
            replyFlags
        )
        val replyAction = NotificationCompat.Action.Builder(
            R.drawable.ic_notification_message,
            "Reply",
            replyPendingIntent
        ).addRemoteInput(
            RemoteInput.Builder(NotificationIntentData.REPLY_TEXT)
                .setLabel("Message")
                .build()
        ).setAllowGeneratedReplies(true).build()
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setLargeIcon(BitmapFactory.decodeResource(context.resources, R.mipmap.launcher_icon))
            .setContentTitle(senderName)
            .setContentText(message.take(180))
            .setStyle(NotificationCompat.BigTextStyle().bigText(message.take(1000)))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .addAction(replyAction)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            if (sound == null) {
                builder.setDefaults(NotificationCompat.DEFAULT_SOUND or NotificationCompat.DEFAULT_VIBRATE)
            } else {
                builder.setSound(Uri.parse(sound))
                builder.setVibrate(longArrayOf(0, 250, 150, 250))
            }
        }
        val notification = builder.build()
        NotificationManagerCompat.from(context).notify(peerId.hashCode(), notification)
    }

    fun cancelMessage(context: Context, peerId: String) {
        NotificationManagerCompat.from(context).cancel(peerId.hashCode())
    }

    private fun createMessageChannel(context: Context, id: String, sound: String?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(id) != null) return
        val channel = NotificationChannel(id, "Messages", NotificationManager.IMPORTANCE_HIGH)
            .apply {
                description = "Incoming HopTalk messages"
                enableVibration(true)
                if (sound != null) {
                    setSound(
                        Uri.parse(sound),
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                }
            }
        manager.createNotificationChannel(channel)
    }

    private fun channelId(sound: String?): String {
        val input = sound ?: "device_default"
        val hash = MessageDigest.getInstance("SHA-256")
            .digest(input.toByteArray())
            .take(8)
            .joinToString("") { "%02x".format(it.toInt() and 0xff) }
        return "hoptalk_message_$hash"
    }
}

object NotificationIntentData {
    const val ACTION = "hoptalk_notification_action"
    const val OPEN_CHAT = "open_chat"
    const val REPLY = "reply"
    const val PEER_ID = "hoptalk_peer_id"
    const val REPLY_TEXT = "hoptalk_reply_text"
}
