package com.lora.hoptalk

import android.content.Context
import android.hardware.usb.UsbManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
    }
}
