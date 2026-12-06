package com.lora.hoptalk

import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbManager
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var wifiSettingsResult: MethodChannel.Result? = null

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
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != WIFI_SETTINGS_REQUEST_CODE) return

        val wifiManager = getSystemService(Context.WIFI_SERVICE) as WifiManager
        wifiSettingsResult?.success(wifiManager.isWifiEnabled)
        wifiSettingsResult = null
    }

    companion object {
        private const val WIFI_SETTINGS_REQUEST_CODE = 7412
    }
}
