import 'dart:async';

import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:hop_talk/core/utils/helpers/app_helpers.dart';
import 'package:hop_talk/features/chat/views/screens/chat_screen.dart';
import 'package:hop_talk/features/mesh_network/controller/mesh_network_controller.dart';
import 'package:hop_talk/features/notifications/notification_settings_service.dart';
import 'package:hop_talk/features/setup/models/user_profile.dart';

import '../../chat/service/chat_storage_service.dart';

class HomeController extends GetxController {
  MeshNetworkController? meshController;

  final ChatStorageService _chatStorage = Get.find<ChatStorageService>();
  final RxList<Map<String, dynamic>> conversations =
      <Map<String, dynamic>>[].obs;
  StreamSubscription? _conversationSub;
  StreamSubscription<Map<String, dynamic>>? _notificationActionSub;

  void _reloadConversations() {
    conversations.assignAll(_chatStorage.getConversations());
  }

  final Box<UserProfile> _userProfileBox = Hive.box<UserProfile>(
    'userProfileBox',
  );

  final Rxn<UserProfile> userProfileData = Rxn<UserProfile>();
  RxString name = ''.obs;

  void loadProfileData() {
    UserProfile? profile = _userProfileBox.get("current");
    userProfileData.value = profile;
  }

  int getDiscoveredDevicesCount() {
    return meshController?.discoveredDevices.length ?? 0;
  }

  int getConnectedDevicesCount() {
    return meshController?.connectedEndpoints.length ?? 0;
  }

  @override
  void onInit() {
    meshController = Get.find<MeshNetworkController>();
    final NotificationSettingsService notifications =
        Get.find<NotificationSettingsService>();
    _notificationActionSub = notifications.actions.listen((action) {
      notifications.acknowledgeAction(action);
      _handleNotificationAction(action);
    });
    for (final action in notifications.takePendingActions()) {
      _handleNotificationAction(action);
    }
    meshController?.initMeshNetwork();
    loadProfileData();
    _reloadConversations();
    _conversationSub = _chatStorage.watchConversations().listen(
      (_) => _reloadConversations(),
    );
    super.onInit();
  }

  Future<void> _handleNotificationAction(Map<String, dynamic> action) async {
    final String? peerId = action['peerId'] as String?;
    if (peerId == null || peerId.isEmpty) return;

    bool sent = action['action'] != 'reply';
    final String reply = (action['reply'] as String? ?? '').trim();
    if (!sent && reply.isNotEmpty) {
      for (int attempt = 0; attempt < 8; attempt++) {
        final MeshNetworkController? mesh = meshController;
        if (mesh != null && mesh.canSendMessageTo(peerId)) {
          sent = await mesh.broadcastMessage(peerId, reply, false);
          if (sent) break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      if (!sent) {
        AppHelpers.showWarningSnackbar(
          title: 'Reply not sent',
          message: 'Open the chat and try again when a route is available.',
        );
      }
    }

    await Future<void>.delayed(const Duration(milliseconds: 350));
    final MeshNetworkController? mesh = meshController;
    if (mesh == null) return;
    final Map<String, dynamic> profile = mesh.knownProfiles[peerId] ?? {};
    Get.to(
      () => ChatScreen(
        peerId: peerId,
        peerName: mesh.displayNameOf(peerId),
        avatar: profile['avatar'] as String? ?? '',
        imageByte: profile['image'] as String? ?? '',
      ),
    );
  }

  @override
  void onClose() {
    _notificationActionSub?.cancel();
    _conversationSub?.cancel();
    super.onClose();
  }
}
