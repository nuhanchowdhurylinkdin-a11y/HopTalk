import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:get/get.dart';
import 'package:hop_talk/core/services/storage_service.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/core/utils/helpers/app_helpers.dart';
import 'package:hop_talk/features/chat/controller/chat_controller.dart';
import 'package:hop_talk/features/chat/models/chat_message.dart';
import 'package:hop_talk/features/chat/service/image_attachment_service.dart';
import 'package:hop_talk/features/chat/service/voice_attachment_service.dart';
import 'package:hop_talk/features/home/views/widgets/build_profile_image.dart';
import 'package:hop_talk/features/mesh_network/controller/mesh_network_controller.dart';
import 'package:hop_talk/features/notifications/notification_settings_service.dart';
import 'package:hop_talk/features/setup/models/user_profile.dart';
import 'package:image_picker/image_picker.dart';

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
  final ImagePicker _imagePicker = ImagePicker();
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _preparingImage = false;
  bool _isRecordingVoice = false;
  bool _sendingVoice = false;
  int _voiceElapsedMs = 0;
  int _activeVoiceBitrateKbps = StorageService.defaultVoiceNoteBitrateKbps;
  DateTime? _voiceRecordingStartedAt;
  Timer? _voiceTimer;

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
    _voiceTimer?.cancel();
    _audioRecorder.dispose();
    _textController.dispose();
    Get.delete<ChatController>(tag: widget.peerId);
    super.dispose();
  }

  Future<void> _startVoiceRecording() async {
    if (_isRecordingVoice || _sendingVoice || !controller.canSendMessage) {
      return;
    }
    final int? bitrateKbps = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Voice note quality'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: VoiceAttachmentService.bitratesKbps.map((int bitrate) {
            final int approximateKb = (bitrate * 10 + 7) ~/ 8;
            final bool selected =
                bitrate == StorageService.voiceNoteBitrateKbps;
            return ListTile(
              leading: Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text('$bitrate kbps'),
              subtitle: Text('About $approximateKb KB for 10 seconds'),
              onTap: () => Navigator.pop(context, bitrate),
            );
          }).toList(),
        ),
      ),
    );
    if (bitrateKbps == null || !mounted) return;
    await StorageService.setVoiceNoteBitrateKbps(bitrateKbps);
    if (!await _audioRecorder.hasPermission()) {
      if (mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Microphone permission needed',
          message:
              'Allow HopTalk to use the microphone to record a voice note.',
        );
      }
      return;
    }
    try {
      final Directory temp = await getTemporaryDirectory();
      final String recordingPath =
          '${temp.path}/hoptalk_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _audioRecorder.start(
        RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: bitrateKbps * 1000,
          sampleRate: 16000,
          numChannels: 1,
          autoGain: true,
          echoCancel: true,
          noiseSuppress: true,
        ),
        path: recordingPath,
      );
      _activeVoiceBitrateKbps = bitrateKbps;
      _voiceRecordingStartedAt = DateTime.now();
      setState(() {
        _isRecordingVoice = true;
        _voiceElapsedMs = 0;
      });
      _voiceTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        final DateTime? started = _voiceRecordingStartedAt;
        if (started == null || !mounted) return;
        final int elapsed = DateTime.now().difference(started).inMilliseconds;
        if (elapsed >= VoiceAttachmentService.maxDurationMs) {
          setState(
            () => _voiceElapsedMs = VoiceAttachmentService.maxDurationMs,
          );
          _stopVoiceRecording();
        } else {
          setState(() => _voiceElapsedMs = elapsed);
        }
      });
    } catch (error) {
      if (mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Could not start recording',
          message: error.toString(),
        );
      }
    }
  }

  Future<void> _cancelVoiceRecording() async {
    _voiceTimer?.cancel();
    _voiceTimer = null;
    await _audioRecorder.cancel();
    if (mounted) {
      setState(() {
        _isRecordingVoice = false;
        _voiceElapsedMs = 0;
      });
    }
  }

  Future<void> _stopVoiceRecording() async {
    if (!_isRecordingVoice) return;
    _voiceTimer?.cancel();
    _voiceTimer = null;
    final String? path = await _audioRecorder.stop();
    final DateTime started = _voiceRecordingStartedAt ?? DateTime.now();
    final int durationMs = DateTime.now()
        .difference(started)
        .inMilliseconds
        .clamp(1, VoiceAttachmentService.maxDurationMs);
    _voiceRecordingStartedAt = null;
    if (mounted) setState(() => _isRecordingVoice = false);
    if (path == null) return;
    try {
      final Uint8List bytes = await File(path).readAsBytes();
      if (bytes.isEmpty ||
          bytes.length > VoiceAttachmentService.maxAudioBytes) {
        throw StateError(
          'This recording is too large to send. Choose a lower bitrate and try again.',
        );
      }
      final String body = VoiceAttachmentService.encodeMessage(
        bytes,
        durationMs: durationMs,
        bitrateKbps: _activeVoiceBitrateKbps,
      );
      if (!mounted) return;
      final bool? shouldSend = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Send voice note?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _VoiceMessagePlayer(body: body),
              const SizedBox(height: 8),
              Text(
                '${(durationMs / 1000).toStringAsFixed(1)} sec · ${_formatBytes(bytes.length)} · $_activeVoiceBitrateKbps kbps',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send'),
            ),
          ],
        ),
      );
      if (shouldSend != true) return;
      setState(() => _sendingVoice = true);
      final bool sent = await controller.sendVoice(
        bytes,
        durationMs: durationMs,
        bitrateKbps: _activeVoiceBitrateKbps,
      );
      if (!sent && mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Voice note not delivered',
          message: 'The other phone did not confirm the voice note. Check the connection and try again.',
        );
      }
    } catch (error) {
      if (mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Could not prepare voice note',
          message: error.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingVoice = false);
      try {
        await File(path).delete();
      } catch (_) {}
    }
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

  Future<int?> _chooseImageCompressionLimit() async {
    return showDialog<int>(
      context: context,
      builder: (context) => _ImageCompressionDialog(
        initialSizeKb: StorageService.imageCompressionLimitKb,
      ),
    );
  }

  Future<void> _pickAndSendImage() async {
    if (_preparingImage || !controller.canSendMessage) return;
    final XFile? picked = await _imagePicker.pickImage(
      source: ImageSource.gallery,
    );
    if (picked == null || !mounted) return;

    final int? selectedSizeKb = await _chooseImageCompressionLimit();
    if (selectedSizeKb == null || !mounted) return;

    await StorageService.setImageCompressionLimitKb(selectedSizeKb);
    final int maxSizeKb = selectedSizeKb;
    setState(() => _preparingImage = true);
    try {
      final CompressedChatImage compressed =
          await ImageAttachmentService.compress(
            await picked.readAsBytes(),
            maxSizeKb: maxSizeKb,
          );
      if (!mounted) return;
      final bool? send = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Send compressed photo?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  compressed.bytes,
                  height: 180,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${_formatBytes(compressed.originalSize)} → ${_formatBytes(compressed.bytes.length)} (limit: $maxSizeKb KB). LoRa sends 10 parts, then pauses ${ImageAttachmentService.loraBatchDelaySeconds(maxSizeKb)} seconds.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send photo'),
            ),
          ],
        ),
      );
      if (send != true) return;

      final bool sent = await controller.sendImage(
        compressed.bytes,
        maxSizeKb: maxSizeKb,
      );
      if (!sent && mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Photo not delivered',
          message: 'The other phone did not confirm the photo. Check the connection and make sure both phones have the updated app, then try again.',
        );
      }
    } catch (error) {
      if (mounted) {
        AppHelpers.showErrorSnackbar(
          title: 'Could not prepare photo',
          message: error.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _preparingImage = false);
    }
  }

  String _formatBytes(int bytes) =>
      bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(1)} KB';

  Future<void> _showImage(Uint8List bytes) async {
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: InteractiveViewer(
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
      ),
    );
  }

  Future<void> _confirmResend(ChatMessage message) async {
    final bool? resend = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resend message?'),
        content: const Text('Send this message or attachment again?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Resend'),
          ),
        ],
      ),
    );
    if (resend == true) await controller.resendLoraMessage(message);
  }

  Widget _imageMessageDetails(ChatMessage message, bool isMine) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isMine && message.loraPartsTotal > 0) ...[
          Text(
            _imageTransferLabel(message),
            style: TextStyle(
              fontSize: 10,
              color: message.loraSendFailed
                  ? Colors.red.shade900
                  : Colors.black87,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Text(
          _time(message.timestamp),
          style: const TextStyle(fontSize: 10, color: Colors.black87),
        ),
        if (isMine) ...[
          const SizedBox(width: 4),
          Icon(
            message.seen ? Icons.done_all : Icons.done,
            size: 14,
            color: Colors.black87,
          ),
        ],
      ],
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
                findChildIndexCallback: (Key key) {
                  if (key is! ValueKey<String>) return null;
                  final int index = messages.indexWhere(
                    (message) => message.messageId == key.value,
                  );
                  return index < 0 ? null : index;
                },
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
                  final bool isImage = ImageAttachmentService.isImageMessage(
                    message.body,
                  );
                  final bool isVoice = VoiceAttachmentService.isVoiceMessage(
                    message.body,
                  );

                  return Align(
                    key: ValueKey(message.messageId),
                    alignment: isMine
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap:
                          !isImage &&
                              !isVoice &&
                              isMine &&
                              message.loraPartsTotal > 0
                          ? () => _confirmResend(message)
                          : null,
                      onLongPress:
                          (isImage || isVoice) &&
                              isMine &&
                              message.loraPartsTotal > 0
                          ? () => _confirmResend(message)
                          : null,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: isImage
                            ? EdgeInsets.zero
                            : const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.75,
                        ),
                        decoration: isImage
                            ? null
                            : BoxDecoration(
                                color: isMine
                                    ? AppColors.primary
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: isMine
                                    ? []
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.1,
                                          ),
                                          spreadRadius: 1,
                                          blurRadius: 3,
                                          offset: const Offset(1, 0),
                                        ),
                                      ],
                              ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (isImage)
                              _ChatImageView(
                                key: ValueKey('photo-${message.messageId}'),
                                body: message.body,
                                width: MediaQuery.of(context).size.width * 0.58,
                                onTap: _showImage,
                              )
                            else if (isVoice)
                              _VoiceMessagePlayer(body: message.body)
                            else
                              Text(
                                message.body,
                                style: TextStyle(
                                  color: isMine
                                      ? AppColors.neutral
                                      : Colors.black87,
                                ),
                              ),
                            if (isImage)
                              Container(
                                margin: const EdgeInsets.only(top: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primary,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: _imageMessageDetails(message, isMine),
                              )
                            else ...[
                              if (isMine && message.loraPartsTotal > 0) ...[
                                const SizedBox(height: 2),
                                Text(
                                  _imageTransferLabel(message),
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
                                      message.seen
                                          ? Icons.done_all
                                          : Icons.done,
                                      size: 14,
                                      color: AppColors.neutral,
                                    ),
                                  ],
                                ],
                              ),
                            ],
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

  String _imageTransferLabel(ChatMessage message) {
    final int sent = message.loraPartsSent;
    final int total = message.loraPartsTotal;
    final int attempt = message.loraAttempt == 0 ? 1 : message.loraAttempt;
    final int seconds = message.loraRetryCountdownSeconds;
    final String countdown =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';

    switch (message.loraTransferStatus) {
      case 'sending':
        return 'Sending $sent/$total · try $attempt/2';
      case 'pausing':
        return '$sent/$total sent · next batch $countdown';
      case 'waiting':
        return '$sent/$total sent · retry in $countdown';
      case 'retrying':
        return 'Retry $attempt/2 · $sent/$total';
      case 'delivered':
        return 'Delivered · $total/$total';
      case 'failed':
        return 'Not confirmed · hold to retry';
      default:
        return '$sent/$total parts queued'
            '${message.loraSendFailed ? ' • hold to retry' : ''}';
    }
  }

  Widget _messageComposer({Key? key}) {
    if (_isRecordingVoice) return _voiceRecordingPanel(key: key);
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Send photo',
            onPressed: _preparingImage ? null : _pickAndSendImage,
            icon: _preparingImage
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.secondary,
                    ),
                  )
                : const Icon(Icons.image_outlined),
            color: AppColors.neutral,
          ),
          IconButton(
            tooltip: _sendingVoice ? 'Sending voice note' : 'Record voice note',
            onPressed: _preparingImage || _sendingVoice
                ? null
                : _startVoiceRecording,
            icon: _sendingVoice
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.mic_none_rounded),
            color: AppColors.neutral,
          ),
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

  Widget _voiceRecordingPanel({Key? key}) {
    final int seconds = _voiceElapsedMs ~/ 1000;
    final int tenths = (_voiceElapsedMs % 1000) ~/ 100;
    return SafeArea(
      key: key,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .08),
              blurRadius: 8,
            ),
          ],
        ),
        child: Row(
          children: [
            const Icon(Icons.fiber_manual_record, color: Colors.red, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Recording 00:${seconds.toString().padLeft(2, '0')}.$tenths / 00:10',
              ),
            ),
            IconButton(
              tooltip: 'Discard recording',
              onPressed: _cancelVoiceRecording,
              icon: const Icon(Icons.delete_outline),
            ),
            IconButton(
              tooltip: 'Stop and preview',
              onPressed: _stopVoiceRecording,
              style: IconButton.styleFrom(backgroundColor: AppColors.primary),
              icon: const Icon(Icons.stop_rounded, color: AppColors.neutral),
            ),
          ],
        ),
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

class _VoiceMessagePlayer extends StatefulWidget {
  const _VoiceMessagePlayer({required this.body});

  final String body;

  @override
  State<_VoiceMessagePlayer> createState() => _VoiceMessagePlayerState();
}

class _VoiceMessagePlayerState extends State<_VoiceMessagePlayer> {
  AudioPlayer? _player;
  File? _file;
  bool _ready = false;
  bool _loading = false;
  String? _error;

  Future<bool> _prepare() async {
    try {
      final Uint8List? bytes = VoiceAttachmentService.decodeMessage(
        widget.body,
      );
      if (bytes == null) throw StateError('Voice note data is invalid');
      final Directory temp = await getTemporaryDirectory();
      final File file = File(
        '${temp.path}/hoptalk_play_${DateTime.now().microsecondsSinceEpoch}.m4a',
      );
      await file.writeAsBytes(bytes, flush: true);
      final AudioPlayer player = AudioPlayer();
      _player = player;
      await player.setFilePath(file.path);
      if (!mounted) {
        await player.dispose();
        await file.delete();
        return false;
      }
      setState(() {
        _file = file;
        _ready = true;
      });
      return true;
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
      return false;
    }
  }

  Future<void> _togglePlay() async {
    AudioPlayer? player = _player;
    if (!_ready) {
      if (_loading) return;
      setState(() => _loading = true);
      final bool ready = await _prepare();
      if (mounted) setState(() => _loading = false);
      if (!ready || !mounted) return;
      player = _player;
    }
    if (player == null) return;
    if (player.playing) {
      await player.pause();
    } else {
      if (player.processingState == ProcessingState.completed) {
        await player.seek(Duration.zero);
      }
      await player.play();
    }
  }

  @override
  void dispose() {
    unawaited(() async {
      await _player?.dispose();
      final File? file = _file;
      if (file != null) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }());
    super.dispose();
  }

  String _format(Duration duration) {
    final String seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final Duration total = Duration(
      milliseconds: VoiceAttachmentService.durationMs(widget.body),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: _loading ? null : _togglePlay,
          icon: _error != null
              ? const Icon(Icons.error_outline)
              : _loading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : _ready
              ? StreamBuilder<PlayerState>(
                  stream: _player!.playerStateStream,
                  builder: (context, snapshot) => Icon(
                    snapshot.data?.playing == true
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                  ),
                )
              : const Icon(Icons.play_arrow_rounded),
        ),
        const Icon(Icons.graphic_eq_rounded, size: 20),
        const SizedBox(width: 8),
        StreamBuilder<Duration>(
          stream:
              _player?.positionStream ?? Stream<Duration>.value(Duration.zero),
          builder: (context, snapshot) => Text(
            '${_format(snapshot.data ?? Duration.zero)} / ${_format(total)}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    );
  }
}

class _ImageCompressionDialog extends StatefulWidget {
  const _ImageCompressionDialog({required this.initialSizeKb});

  final int initialSizeKb;

  @override
  State<_ImageCompressionDialog> createState() =>
      _ImageCompressionDialogState();
}

class _ImageCompressionDialogState extends State<_ImageCompressionDialog> {
  late int _selectedSizeKb;
  late bool _isCustom;
  late final TextEditingController _customSizeController;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedSizeKb = widget.initialSizeKb;
    _isCustom = !ImageAttachmentService.suggestedSizeLimitsKb.contains(
      widget.initialSizeKb,
    );
    _customSizeController = TextEditingController(
      text: '${widget.initialSizeKb}',
    );
  }

  @override
  void dispose() {
    _customSizeController.dispose();
    super.dispose();
  }

  void _continue() {
    if (!_isCustom) {
      Navigator.pop(context, _selectedSizeKb);
      return;
    }

    final int? sizeKb = int.tryParse(_customSizeController.text.trim());
    if (sizeKb == null || !ImageAttachmentService.isValidSizeLimitKb(sizeKb)) {
      setState(() => _errorMessage = 'Enter a size between 1 and 20 KB.');
      return;
    }
    Navigator.pop(context, sizeKb);
  }

  @override
  Widget build(BuildContext context) {
    final List<int> sizes = ImageAttachmentService.suggestedSizeLimitsKb;
    final int initialDropdownValue = _isCustom ? -1 : _selectedSizeKb;
    return AlertDialog(
      title: const Text('Choose photo size'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Choose the maximum compressed size for this photo.'),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: initialDropdownValue,
            style: const TextStyle(color: Colors.black87),
            iconEnabledColor: Colors.black87,
            dropdownColor: Colors.white,
            decoration: const InputDecoration(
              labelText: 'Maximum size',
              labelStyle: TextStyle(color: Colors.black87),
              floatingLabelStyle: TextStyle(color: Colors.black87),
            ),
            items: [
              for (final int sizeKb in sizes)
                DropdownMenuItem<int>(
                  value: sizeKb,
                  child: Text(
                    '$sizeKb KB',
                    style: const TextStyle(color: Colors.black87),
                  ),
                ),
              const DropdownMenuItem<int>(
                value: -1,
                child: Text(
                  'Custom size…',
                  style: TextStyle(color: Colors.black87),
                ),
              ),
            ],
            selectedItemBuilder: (context) => [
              for (final int sizeKb in sizes)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$sizeKb KB',
                    style: const TextStyle(color: Colors.black87),
                  ),
                ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Custom size…',
                  style: TextStyle(color: Colors.black87),
                ),
              ),
            ],
            onChanged: (int? value) {
              if (value == null) return;
              setState(() {
                _errorMessage = null;
                _isCustom = value == -1;
                if (!_isCustom) {
                  _selectedSizeKb = value;
                  _customSizeController.text = '$value';
                }
              });
            },
          ),
          if (_isCustom) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _customSizeController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Maximum size in KB',
                labelStyle: const TextStyle(color: Colors.black87),
                floatingLabelStyle: const TextStyle(color: Colors.black87),
                errorText: _errorMessage,
                enabledBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AppColors.backgroundSecondary),
                ),
                focusedBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: AppColors.secondary),
                ),
                errorBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.redAccent),
                ),
                focusedErrorBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: Colors.redAccent),
                ),
              ),
              onChanged: (_) {
                if (_errorMessage != null) {
                  setState(() => _errorMessage = null);
                }
              },
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _continue, child: const Text('Continue')),
      ],
    );
  }
}

class _ChatImageView extends StatefulWidget {
  const _ChatImageView({
    super.key,
    required this.body,
    required this.width,
    required this.onTap,
  });

  final String body;
  final double width;
  final ValueChanged<Uint8List> onTap;

  @override
  State<_ChatImageView> createState() => _ChatImageViewState();
}

class _ChatImageViewState extends State<_ChatImageView> {
  late Uint8List _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = ImageAttachmentService.decodeMessage(widget.body) ?? Uint8List(0);
  }

  @override
  void didUpdateWidget(covariant _ChatImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.body != widget.body) {
      _bytes =
          ImageAttachmentService.decodeMessage(widget.body) ?? Uint8List(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _bytes.isEmpty ? null : () => widget.onTap(_bytes),
      child: _bytes.isEmpty
          ? Container(
              width: widget.width,
              height: 190,
              color: AppColors.backgroundSecondary,
              alignment: Alignment.center,
              child: const Icon(Icons.broken_image_outlined),
            )
          : RepaintBoundary(
              child: Image.memory(
                _bytes,
                width: widget.width,
                height: 190,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
    );
  }
}
