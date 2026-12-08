import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:hop_talk/core/services/storage_service.dart';

class CompressedChatImage {
  const CompressedChatImage({required this.bytes, required this.originalSize});

  final Uint8List bytes;
  final int originalSize;
}

class ImageAttachmentService {
  static const List<int> suggestedSizeLimitsKb = [2, 4, 6, 8, 10, 15, 20];
  static const int maxImageSizeKb = 20;
  static const int maxImageBytes = maxImageSizeKb * 1024;
  static const String _marker = '__hoptalk_image';

  static bool isValidSizeLimitKb(int value) => value >= 1 && value <= 20;

  static int loraBatchDelaySeconds(int imageSizeLimitKb) {
    if (imageSizeLimitKb <= 2) return 20;
    if (imageSizeLimitKb <= 4) return 25;
    if (imageSizeLimitKb <= 6) return 30;
    if (imageSizeLimitKb <= 8) return 35;
    if (imageSizeLimitKb <= 10) return 38;
    if (imageSizeLimitKb <= 15) return 42;
    return 45;
  }

  static Future<CompressedChatImage> compress(
    Uint8List source, {
    required int maxSizeKb,
  }) async {
    if (!isValidSizeLimitKb(maxSizeKb)) {
      throw ArgumentError.value(maxSizeKb, 'maxSizeKb');
    }

    final int maxBytes = maxSizeKb * 1024;
    final int firstDimension = switch (maxSizeKb) {
      <= 2 => 256,
      <= 4 => 512,
      <= 6 => 768,
      <= 8 => 1024,
      <= 10 => 1280,
      <= 15 => 1600,
      _ => 1920,
    };
    final List<int> dimensions =
        <int>{
            firstDimension,
            firstDimension * 3 ~/ 4,
            firstDimension * 5 ~/ 8,
            firstDimension ~/ 2,
            firstDimension ~/ 3,
            256,
            192,
            128,
            64,
            32,
          }.where((int dimension) => dimension <= firstDimension).toList()
          ..sort((int a, int b) => b.compareTo(a));
    const List<int> qualities = [
      90,
      85,
      80,
      75,
      70,
      65,
      60,
      55,
      45,
      35,
      25,
      15,
    ];

    for (final int dimension in dimensions) {
      for (final int quality in qualities) {
        final Uint8List compressed =
            await FlutterImageCompress.compressWithList(
              source,
              minWidth: dimension,
              minHeight: dimension,
              quality: quality,
              format: CompressFormat.jpeg,
              keepExif: false,
            );
        if (compressed.length <= maxBytes) {
          return CompressedChatImage(
            bytes: compressed,
            originalSize: source.length,
          );
        }
      }
    }

    throw StateError('Could not compress this image below $maxSizeKb KB.');
  }

  static String encodeMessage(Uint8List bytes, {required int maxSizeKb}) =>
      jsonEncode({
        _marker: 1,
        'mime': 'image/jpeg',
        'limitKb': maxSizeKb,
        'data': base64Encode(bytes),
      });

  static int messageSizeLimitKb(String body) {
    try {
      final dynamic value = jsonDecode(body);
      if (value is Map<String, dynamic>) {
        final int? limit = value['limitKb'] as int?;
        if (limit != null && isValidSizeLimitKb(limit)) return limit;
      }
    } catch (_) {}
    return StorageService.defaultImageCompressionLimitKb;
  }

  static Uint8List? decodeMessage(String body) {
    try {
      final dynamic value = jsonDecode(body);
      if (value is! Map<String, dynamic> || value[_marker] != 1) return null;
      final String? data = value['data'] as String?;
      if (data == null) return null;
      final Uint8List bytes = Uint8List.fromList(base64Decode(data));
      if (bytes.isEmpty || bytes.length > maxImageBytes) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static bool isImageMessage(String body) {
    try {
      final dynamic value = jsonDecode(body);
      return value is Map<String, dynamic> && value[_marker] == 1;
    } catch (_) {
      return false;
    }
  }
}
