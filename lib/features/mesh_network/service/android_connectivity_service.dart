import 'dart:io';

import 'package:flutter/services.dart';

class AndroidConnectivityService {
  static const MethodChannel _channel = MethodChannel(
    'com.lora.hoptalk/connectivity',
  );

  static Future<bool> isWifiEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('isWifiEnabled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> requestWifiEnabled() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestWifiEnabled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
