package com.lora.hoptalk

import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.hardware.usb.UsbManager
import android.net.wifi.WifiManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import androidx.core.app.RemoteInput

class MainActivity : FlutterActivity() {
    private var wifiSettingsResult: MethodChannel.Result? = null
    private var soundPickerResult: MethodChannel.Result? = null
    private var soundPickerPeerId: String? = null
    private var notificationEventSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.lora.hoptalk/usb_diagnostics"
        ).setMethodCallHandler { call, result ->
            if (call.method != "listDevices") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val usbManager = getSystemService(Context.USB_SERVICE) as UsbManager
            val devices = usbManager.deviceList.values.map { device ->
                mapOf(
                    "deviceName" to device.deviceName,
                    "vendorId" to device.vendorId,
                    "productId" to device.productId,
                    "manufacturerName" to runCatching { device.manufacturerName }.getOrNull(),
                    "productName" to runCatching { device.productName }.getOrNull(),
                    "interfaceClasses" to (0 until device.interfaceCount).map { index ->
                        device.getInterface(index).interfaceClass
                    }
                )
            }
            result.success(devices)
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.lora.hoptalk/connectivity"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isWifiEnabled" -> {
                    val wifiManager = getSystemService(Context.WIFI_SERVICE) as WifiManager
                    result.success(wifiManager.isWifiEnabled)
                }
                "requestWifiEnabled" -> {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        Intent(Settings.Panel.ACTION_WIFI)
                    } else {
                        Intent(Settings.ACTION_WIFI_SETTINGS)
                    }
                    wifiSettingsResult = result
                    try {
                        startActivityForResult(intent, WIFI_SETTINGS_REQUEST_CODE)
                    } catch (_: Exception) {
                        wifiSettingsResult = null
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.lora.hoptalk/notifications"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSettings" -> result.success(LocalNotifications.settings(this))
                "startBackgroundService" -> {
                    val intent = Intent(this, MeshForegroundService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(null)
                }
                "stopBackgroundService" -> {
                    stopService(Intent(this, MeshForegroundService::class.java))
                    result.success(null)
                }
                "setAppMuted" -> {
                    LocalNotifications.setAppMuted(this, call.argument<Boolean>("muted") == true)
                    result.success(null)
                }
                "setPeerMuted" -> {
                    val peerId = call.argument<String>("peerId")
                    if (peerId == null) {
                        result.error("missing_peer", "Peer ID is required", null)
                    } else {
                        LocalNotifications.setPeerMuted(this, peerId, call.argument<Boolean>("muted") == true)
                        result.success(null)
                    }
                }
                "pickSound" -> {
                    soundPickerPeerId = call.argument<String>("peerId")
                    soundPickerResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "audio/*"
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    }
                    try {
                        startActivityForResult(intent, SOUND_PICKER_REQUEST_CODE)
                    } catch (error: Exception) {
                        soundPickerResult = null
                        soundPickerPeerId = null
                        result.error("picker_failed", error.message, null)
                    }
                }
                "useDefaultSound" -> {
                    LocalNotifications.clearSound(this, call.argument<String>("peerId"))
                    result.success(null)
                }
                "setAppForeground" -> {
                    appInForeground = call.argument<Boolean>("foreground") ?: true
                    result.success(null)
                }
                "showIncoming" -> {
                    val peerId = call.argument<String>("peerId")
                    if (peerId == null) {
                        result.error("missing_peer", "Peer ID is required", null)
                    } else {
                        LocalNotifications.showIncoming(
                            this,
                            peerId,
                            call.argument<String>("senderName") ?: "HopTalk message",
                            call.argument<String>("message") ?: "New message",
                            call.argument<Boolean>("foreground") ?: appInForeground
                        )
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.lora.hoptalk/notification_events"
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                notificationEventSink = events
                publishNotificationAction(intent)
            }

            override fun onCancel(arguments: Any?) {
                notificationEventSink = null
            }
        })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        publishNotificationAction(intent)
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == WIFI_SETTINGS_REQUEST_CODE) {
            val wifiManager = getSystemService(Context.WIFI_SERVICE) as WifiManager
            wifiSettingsResult?.success(wifiManager.isWifiEnabled)
            wifiSettingsResult = null
            return
        }
        if (requestCode == SOUND_PICKER_REQUEST_CODE) {
            val result = soundPickerResult
            soundPickerResult = null
            val uri = data?.data
            if (result == null) return
            if (resultCode != RESULT_OK || uri == null) {
                result.success(null)
                soundPickerPeerId = null
                return
            }
            try {
                val takeFlags = (data?.flags ?: 0) and Intent.FLAG_GRANT_READ_URI_PERMISSION
                contentResolver.takePersistableUriPermission(uri, takeFlags)
            } catch (_: Exception) {
                // Some document providers do not support persisted URI permissions.
            }
            val name = queryDisplayName(uri) ?: "Custom sound"
            LocalNotifications.saveSound(this, soundPickerPeerId, uri, name)
            soundPickerPeerId = null
            result.success(mapOf("uri" to uri.toString(), "name" to name))
        }
    }

    companion object {
        private const val WIFI_SETTINGS_REQUEST_CODE = 7412
        private const val SOUND_PICKER_REQUEST_CODE = 7413
        private var appInForeground = true
    }

    private fun queryDisplayName(uri: Uri): String? {
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            if (cursor?.moveToFirst() == true) {
                cursor.getString(cursor.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME))
            } else null
        } catch (_: Exception) {
            null
        } finally {
            cursor?.close()
        }
    }

    private fun publishNotificationAction(source: Intent?) {
        val action = source?.getStringExtra(NotificationIntentData.ACTION) ?: return
        val peerId = source.getStringExtra(NotificationIntentData.PEER_ID) ?: return
        val reply = RemoteInput.getResultsFromIntent(source)
            ?.getCharSequence(NotificationIntentData.REPLY_TEXT)
            ?.toString()
        val event = mutableMapOf<String, Any>(
            "action" to action,
            "peerId" to peerId
        )
        if (action == NotificationIntentData.REPLY) {
            LocalNotifications.cancelMessage(this, peerId)
            if (!reply.isNullOrBlank()) event["reply"] = reply
        }
        notificationEventSink?.success(event)
        if (notificationEventSink != null) clearNotificationAction(source)
    }

    private fun clearNotificationAction(target: Intent?) {
        target?.removeExtra(NotificationIntentData.ACTION)
        target?.removeExtra(NotificationIntentData.PEER_ID)
        target?.removeExtra(NotificationIntentData.REPLY_TEXT)
    }
}
