import 'package:hive/hive.dart';

part 'chat_message.g.dart';

@HiveType(typeId: 1)
class ChatMessage {
  @HiveField(0)
  final String messageId;

  @HiveField(1)
  final String senderId;

  @HiveField(2)
  final String targetId;

  @HiveField(3)
  final String body;

  @HiveField(4)
  final int timestamp;

  @HiveField(5, defaultValue: 0)
  final int hopCount;

  // Outgoing message: the other person has seen it.
  // Incoming message: a "seen" receipt was sent for it.
  @HiveField(6, defaultValue: false)
  final bool seen;

  @HiveField(7, defaultValue: 0)
  final int loraPartsTotal;

  @HiveField(8, defaultValue: 0)
  final int loraPartsSent;

  @HiveField(9, defaultValue: false)
  final bool loraSendFailed;

  @HiveField(10, defaultValue: 0)
  final int loraAttempt;

  @HiveField(11, defaultValue: 0)
  final int loraRetryCountdownSeconds;

  @HiveField(12, defaultValue: '')
  final String loraTransferStatus;

  const ChatMessage({
    required this.messageId,
    required this.senderId,
    required this.targetId,
    required this.body,
    required this.timestamp,
    this.hopCount = 0,
    this.seen = false,
    this.loraPartsTotal = 0,
    this.loraPartsSent = 0,
    this.loraSendFailed = false,
    this.loraAttempt = 0,
    this.loraRetryCountdownSeconds = 0,
    this.loraTransferStatus = '',
  });

  ChatMessage copyWith({
    bool? seen,
    int? loraPartsTotal,
    int? loraPartsSent,
    bool? loraSendFailed,
    int? loraAttempt,
    int? loraRetryCountdownSeconds,
    String? loraTransferStatus,
  }) {
    return ChatMessage(
      messageId: messageId,
      senderId: senderId,
      targetId: targetId,
      body: body,
      timestamp: timestamp,
      hopCount: hopCount,
      seen: seen ?? this.seen,
      loraPartsTotal: loraPartsTotal ?? this.loraPartsTotal,
      loraPartsSent: loraPartsSent ?? this.loraPartsSent,
      loraSendFailed: loraSendFailed ?? this.loraSendFailed,
      loraAttempt: loraAttempt ?? this.loraAttempt,
      loraRetryCountdownSeconds:
          loraRetryCountdownSeconds ?? this.loraRetryCountdownSeconds,
      loraTransferStatus: loraTransferStatus ?? this.loraTransferStatus,
    );
  }
}
