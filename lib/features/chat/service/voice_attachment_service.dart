import 'dart:convert';
import 'dart:typed_data';

class VoiceAttachmentService {
  static const List<int> bitratesKbps = [8, 12, 16, 20];
  static const int maxDurationMs = 10000;
  static const int maxAudioBytes = 30 * 1024;
  static const int fragmentDataBytes = 128;
  static const int maxFragmentCount =
      (maxAudioBytes + fragmentDataBytes - 1) ~/ fragmentDataBytes;
  static const String _marker = '__hoptalk_voice';

  static bool isValidBitrate(int value) => bitratesKbps.contains(value);

  static String encodeMessage(
    Uint8List bytes, {
    required int durationMs,
    required int bitrateKbps,
  }) => jsonEncode({
    _marker: 1,
    'mime': 'audio/mp4',
    'durationMs': durationMs,
    'bitrateKbps': bitrateKbps,
    'data': base64Encode(bytes),
  });

  static Uint8List? decodeMessage(String body) {
    try {
      final dynamic value = jsonDecode(body);
      if (value is! Map<String, dynamic> || value[_marker] != 1) return null;
      final String? data = value['data'] as String?;
      if (data == null) return null;
      final Uint8List bytes = Uint8List.fromList(base64Decode(data));
      if (bytes.isEmpty || bytes.length > maxAudioBytes) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static int durationMs(String body) {
    try {
      final dynamic value = jsonDecode(body);
      final int? duration = value is Map<String, dynamic>
          ? value['durationMs'] as int?
          : null;
      return (duration ?? 0).clamp(1, maxDurationMs);
    } catch (_) {
      return 0;
    }
  }

  static int bitrateKbps(String body) {
    try {
      final dynamic value = jsonDecode(body);
      final int? bitrate = value is Map<String, dynamic>
          ? value['bitrateKbps'] as int?
          : null;
      return isValidBitrate(bitrate ?? -1) ? bitrate! : 12;
    } catch (_) {
      return 12;
    }
  }

  static bool isVoiceMessage(String body) {
    try {
      final dynamic value = jsonDecode(body);
      return value is Map<String, dynamic> && value[_marker] == 1;
    } catch (_) {
      return false;
    }
  }

  static Uint8List encodeFragment({
    required String messageId,
    required int index,
    required int count,
    required int durationMs,
    required int bitrateKbps,
    required Uint8List data,
  }) {
    if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(messageId)) {
      throw ArgumentError.value(messageId, 'messageId');
    }
    final Uint8List result = Uint8List(19 + data.length);
    final ByteData header = ByteData.sublistView(result);
    header.setUint8(0, 0x48);
    header.setUint8(1, 0x56);
    header.setUint8(2, 1);
    header.setUint8(3, 1);
    for (int i = 0; i < 8; i++) {
      result[4 + i] = int.parse(
        messageId.substring(i * 2, i * 2 + 2),
        radix: 16,
      );
    }
    header.setUint16(12, index, Endian.little);
    header.setUint16(14, count, Endian.little);
    header.setUint16(16, durationMs, Endian.little);
    header.setUint8(18, bitrateKbps);
    result.setRange(19, result.length, data);
    return result;
  }

  static bool isFragment(List<int> data) =>
      data.length >= 20 &&
      data[0] == 0x48 &&
      data[1] == 0x56 &&
      data[2] == 1 &&
      data[3] == 1;
}
