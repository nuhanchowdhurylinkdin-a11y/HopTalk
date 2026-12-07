import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/core/utils/helpers/app_helpers.dart';
import 'package:hop_talk/features/chat/controller/chat_controller.dart';
import 'package:hop_talk/features/home/views/widgets/build_profile_image.dart';
import 'package:hop_talk/features/mesh_network/controller/mesh_network_controller.dart';
import 'package:hop_talk/features/notifications/notification_settings_service.dart';
import 'package:hop_talk/features/setup/models/user_profile.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.peerId,
    required this.peerName,
    this.avatar = '',
    this.imageByte = '',
  });

  final String peerId;
  final String peerName;
  final String avatar;
  final String imageByte;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatController controller;
  final TextEditingController _textController = TextEditingController();

  @override
  void initState() {
    super.initState();
    controller = Get.put(
      ChatController(peerId: widget.peerId),
      tag: widget.peerId,
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    Get.delete<ChatController>(tag: widget.peerId);
    super.dispose();
  }

  Future<void> _send() async {
    if (!controller.canSendMessage) return;
    final String text = _textController.text;
    if (text.trim().isEmpty) return;

    final bool sent = await controller.send(text, forceLora: false);

    if (sent) {
      _textController.clear();
    } else {
      AppHelpers.showErrorSnackbar(
        title: "Not sent",
        message: "No connection, the other user's key has not arrived yet, or the message is too long.",
      );
    }
  }

  Future<void> _showNotificationOptions() async {
    final NotificationSettingsService notifications =
        Get.find<NotificationSettingsService>();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Obx(
          () => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: Text('Mute ${widget.peerName}'),
                subtitle: const Text('Hide notifications from this person.'),
                value: notifications.mutedPeers[widget.peerId] ?? false,
                onChanged: (muted) =>
                    notifications.setPeerMuted(widget.peerId, muted),
              ),
              ListTile(
                leading: const Icon(Icons.music_note_outlined),
                title: const Text('Notification sound'),
                subtitle: Text(
                  notifications.peerSoundNames[widget.peerId] ??
                      notifications.defaultSoundName.value,
                ),
                onTap: () => notifications.pickSound(peerId: widget.peerId),
              ),
              ListTile(
                leading: const Icon(Icons.restart_alt),
                title: const Text('Use default sound'),
                onTap: () =>
                    notifications.useDefaultSound(peerId: widget.peerId),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  String _time(int millis) {
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(millis);
    final String h = t.hour.toString().padLeft(2, '0');
    final String m = t.minute.toString().padLeft(2, '0');
    return "$h:$m";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Notification settings',
            onPressed: _showNotificationOptions,
            icon: const Icon(Icons.notifications_outlined),
          ),
        ],
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.transparent,
              child: ClipOval(
                child: BuildProfileImage(
                  profile: UserProfile(
                    userId: widget.peerId,
                    name: widget.peerName,
                    avatar: widget.avatar,
                    imagePath: '',
                    compressedImage: widget.imageByte,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(widget.peerName, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Obx(() {
              if (controller.isInitialLoading.value) {
                return const Center(child: CircularProgressIndicator());
              }

              final messages = controller.messages;
              final bool showLoader = controller.hasMore.value;

              if (messages.isEmpty) {
                return const Center(child: Text("No messages yet"));
              }

              return ListView.builder(
                controller: controller.scrollController,
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: messages.length + (showLoader ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index >= messages.length) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    );
                  }

                  final message = messages[index];
                  final bool isMine = controller.isMine(message);

                  return Align(
                    alignment: isMine
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: isMine && message.loraPartsTotal > 0
                          ? () async {
                              final bool? resend = await showDialog<bool>(
                                context: context,
                                builder: (dialogContext) => AlertDialog(
                                  title: const Text('Resend message?'),
                                  content: const Text(
                                    'Send this LoRa message again?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, false),
                                      child: const Text('Cancel'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, true),
                                      child: const Text('Resend'),
                                    ),
                                  ],
                                ),
                              );
                              if (resend == true) {
                                await controller.resendLoraMessage(message);
                              }
                            }
                          : null,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.75,
                        ),
                        decoration: BoxDecoration(
                          color: isMine ? AppColors.primary : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: isMine
                              ? []
                              : [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.1),
                                    spreadRadius: 1,
                                    blurRadius: 3,
                                    offset: const Offset(1, 0),
                                  ),
                                ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              message.body,
                              style: TextStyle(
                                color: isMine
                                    ? AppColors.neutral
                                    : Colors.black87,
                              ),
                            ),
                            if (isMine && message.loraPartsTotal > 0) ...[
                              const SizedBox(height: 2),
                              Text(
                                '${message.loraPartsSent}/${message.loraPartsTotal} parts queued'
                                '${message.loraSendFailed ? ' • tap to retry' : ''}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: message.loraSendFailed
                                      ? Colors.red.shade800
                                      : AppColors.neutral.withValues(
                                          alpha: 0.8,
                                        ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 2),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _time(message.timestamp),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isMine
                                        ? AppColors.neutral
                                        : Colors.black54,
                                  ),
                                ),
                                if (isMine) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    message.seen ? Icons.done_all : Icons.done,
                                    size: 14,
                                    color: AppColors.neutral,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            }),
          ),
          GetBuilder<MeshNetworkController>(
            builder: (mesh) {
              final String? status = mesh.connectionStatusForPeer(
                widget.peerId,
                widget.peerName,
              );

              return SafeArea(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SizeTransition(
                      sizeFactor: animation,
                      alignment: Alignment.topCenter,
                      child: child,
                    ),
                  ),
                  child: status == null
                      ? _messageComposer(key: const ValueKey('composer'))
                      : _connectionStatus(
                          status,
                          key: const ValueKey('connection-status'),
                        ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _messageComposer({Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    spreadRadius: 1,
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: TextField(
                controller: _textController,
                maxLength: 1000,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: 'Message',
                  counterText: '',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            height: 48,
            width: 48,
            decoration: const BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
            child: IconButton(
              onPressed: _send,
              icon: const Icon(Icons.send_rounded),
              color: AppColors.neutral,
            ),
          ),
        ],
      ),
    );
  }

  Widget _connectionStatus(String status, {Key? key}) {
    return Container(
      key: key,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: AppColors.primarySurface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              color: AppColors.secondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  status,
                  style: const TextStyle(
                    color: AppColors.neutral,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Messaging will be available when ready',
                  style: TextStyle(
                    color: AppColors.neutral.withValues(alpha: 0.65),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
