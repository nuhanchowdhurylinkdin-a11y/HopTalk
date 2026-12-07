import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

class NotificationSettingsService extends GetxService {
  static const MethodChannel _channel = MethodChannel(
    'com.lora.hoptalk/notifications',
  );
  static const EventChannel _events = EventChannel(
    'com.lora.hoptalk/notification_events',
  );

  final RxBool appMuted = false.obs;
  final RxString defaultSoundName = 'Device default'.obs;
  final RxMap<String, bool> mutedPeers = <String, bool>{}.obs;
  final RxMap<String, String> peerSoundNames = <String, String>{}.obs;
  final StreamController<Map<String, dynamic>> _actionController =
      StreamController<Map<String, dynamic>>.broadcast();
  final List<Map<String, dynamic>> _pendingActions = [];
  bool _appInForeground = true;

  Stream<Map<String, dynamic>> get actions => _actionController.stream;

  Future<NotificationSettingsService> init() async {
    _events.receiveBroadcastStream().listen(_onNativeAction, onError: (_) {});
    await refresh();
    return this;
  }

  void _onNativeAction(dynamic event) {
    if (event is! Map) return;
    final Map<String, dynamic> action = Map<String, dynamic>.from(event);
    if (_actionController.hasListener) {
      _actionController.add(action);
    } else {
      _pendingActions.add(action);
    }
  }

  List<Map<String, dynamic>> takePendingActions() {
    final actions = List<Map<String, dynamic>>.from(_pendingActions);
    _pendingActions.clear();
    return actions;
  }

  void acknowledgeAction(Map<String, dynamic> action) {
    _pendingActions.remove(action);
  }

  Future<void> refresh() async {
    try {
      final Map<dynamic, dynamic>? state = await _channel.invokeMapMethod(
        'getSettings',
      );
      if (state == null) return;
      appMuted.value = state['appMuted'] == true;
      defaultSoundName.value =
          state['defaultSoundName'] as String? ?? 'Device default';
      mutedPeers.assignAll(
        Map<String, bool>.from(state['mutedPeers'] as Map? ?? const {}),
      );
      peerSoundNames.assignAll(
        Map<String, String>.from(state['peerSoundNames'] as Map? ?? const {}),
      );
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> startBackgroundService() async {
    try {
      await Permission.notification.request();
      await _channel.invokeMethod<void>('startBackgroundService');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> setAppMuted(bool muted) async {
    appMuted.value = muted;
    try {
      await _channel.invokeMethod<void>('setAppMuted', {'muted': muted});
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> setPeerMuted(String peerId, bool muted) async {
    mutedPeers[peerId] = muted;
    try {
      await _channel.invokeMethod<void>('setPeerMuted', {
        'peerId': peerId,
        'muted': muted,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> pickSound({String? peerId}) async {
    try {
      final Map<dynamic, dynamic>? sound = await _channel.invokeMapMethod(
        'pickSound',
        {'peerId': peerId},
      );
      if (sound == null) return;
      final String name = sound['name'] as String? ?? 'Custom sound';
      if (peerId == null) {
        defaultSoundName.value = name;
      } else {
        peerSoundNames[peerId] = name;
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> useDefaultSound({String? peerId}) async {
    try {
      await _channel.invokeMethod<void>('useDefaultSound', {'peerId': peerId});
      if (peerId == null) {
        defaultSoundName.value = 'Device default';
      } else {
        peerSoundNames.remove(peerId);
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> setAppForeground(bool foreground) async {
    if (_appInForeground == foreground) return;
    _appInForeground = foreground;
    try {
      await _channel.invokeMethod<void>('setAppForeground', {
        'foreground': foreground,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> showIncoming({
    required String peerId,
    required String senderName,
    required String message,
  }) async {
    try {
      await _channel.invokeMethod<void>('showIncoming', {
        'peerId': peerId,
        'senderName': senderName,
        'message': message,
        'foreground': _appInForeground,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
