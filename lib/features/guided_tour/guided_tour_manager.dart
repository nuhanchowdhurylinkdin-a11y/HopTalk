import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hop_talk/core/services/storage_service.dart';
import 'package:hop_talk/features/qr/views/qr_screen.dart';
import 'package:hop_talk/features/guided_tour/guided_tour_anchors.dart';
import 'package:hop_talk/features/mesh_network/views/screens/nearby_devices_screen.dart';

enum GuidedTourStep { mesh, nearby, chats, qrEntry, qrScreen, lora, profile }

class GuidedTourManager {
  GuidedTourManager._();

  static final GuidedTourManager instance = GuidedTourManager._();

  final ValueNotifier<GuidedTourStep?> step = ValueNotifier<GuidedTourStep?>(
    null,
  );
  bool _startedThisSession = false;
  bool _isAdvancing = false;
  int _revision = 0;

  void startIfNeeded() {
    if (_startedThisSession || StorageService.hasSeenGuidedTour) return;
    _startedThisSession = true;
    step.value = GuidedTourStep.mesh;
  }

  void startAgain() {
    _revision++;
    _startedThisSession = true;
    step.value = GuidedTourStep.mesh;
  }

  Future<void> next() async {
    if (_isAdvancing) return;
    _isAdvancing = true;
    final int revision = ++_revision;
    try {
      switch (step.value) {
        case GuidedTourStep.mesh:
          Get.to(() => const NearbyDevicesScreen());
          await _waitForRoute();
          if (revision == _revision) step.value = GuidedTourStep.nearby;
          break;
        case GuidedTourStep.nearby:
          Get.back<void>();
          await _waitForRoute();
          if (revision == _revision) step.value = GuidedTourStep.chats;
          break;
        case GuidedTourStep.chats:
          step.value = GuidedTourStep.qrEntry;
          break;
        case GuidedTourStep.qrEntry:
          Get.to(() => const QrScreen());
          await _waitForRoute();
          if (revision == _revision) step.value = GuidedTourStep.qrScreen;
          break;
        case GuidedTourStep.qrScreen:
          Get.back<void>();
          await _waitForRoute();
          if (revision != _revision) return;
          _selectTab(GuidedTourAnchors.loraTab, 1);
          await _waitForRoute();
          if (revision == _revision) step.value = GuidedTourStep.lora;
          break;
        case GuidedTourStep.lora:
          _selectTab(GuidedTourAnchors.loraTab, 0);
          await _waitForRoute();
          if (revision == _revision) step.value = GuidedTourStep.profile;
          break;
        case GuidedTourStep.profile:
        case null:
          await finish();
          break;
      }
    } finally {
      _isAdvancing = false;
    }
  }

  Future<void> skip() => finish();

  Future<void> finish() async {
    _revision++;
    step.value = null;
    await StorageService.setGuidedTourSeen(true);
  }

  Future<void> _waitForRoute() async {
    await Future<void>.delayed(const Duration(milliseconds: 420));
  }

  void _selectTab(GlobalKey key, int index) {
    final BuildContext? context = key.currentContext;
    if (context == null) return;
    DefaultTabController.of(context).animateTo(index);
  }
}
