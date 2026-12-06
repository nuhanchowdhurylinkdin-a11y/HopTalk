// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat_message.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ChatMessageAdapter extends TypeAdapter<ChatMessage> {
  @override
  final int typeId = 1;

  @override
  ChatMessage read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ChatMessage(
      messageId: fields[0] as String,
      senderId: fields[1] as String,
      targetId: fields[2] as String,
      body: fields[3] as String,
      timestamp: fields[4] as int,
      hopCount: fields[5] == null ? 0 : fields[5] as int,
      seen: fields[6] == null ? false : fields[6] as bool,
      loraPartsTotal: fields[7] == null ? 0 : fields[7] as int,
      loraPartsSent: fields[8] == null ? 0 : fields[8] as int,
      loraSendFailed: fields[9] == null ? false : fields[9] as bool,
    );
  }

  @override
  void write(BinaryWriter writer, ChatMessage obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.messageId)
      ..writeByte(1)
      ..write(obj.senderId)
      ..writeByte(2)
      ..write(obj.targetId)
      ..writeByte(3)
      ..write(obj.body)
      ..writeByte(4)
      ..write(obj.timestamp)
      ..writeByte(5)
      ..write(obj.hopCount)
      ..writeByte(6)
      ..write(obj.seen)
      ..writeByte(7)
      ..write(obj.loraPartsTotal)
      ..writeByte(8)
      ..write(obj.loraPartsSent)
      ..writeByte(9)
      ..write(obj.loraSendFailed);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessageAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
