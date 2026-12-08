part of 'mesh_network_controller.dart';

const String _imageAckPrefix = '__hoptalk_image_ack:';
const String _voiceAckPrefix = '__hoptalk_voice_ack:';
const int _nearbyImageFragmentThresholdBytes = 20 * 1024;

extension MeshMessaging on MeshNetworkController {
  Future<void> _handleIncomingPayload(
    String senderEndpointId,
    Uint8List rawBytes,
  ) async {
    try {
      final String? endpointUserId = _endpointUserIds[senderEndpointId];
      if (endpointUserId != null && _isBlockedUser(endpointUserId)) return;

      final String jsonString = utf8.decode(rawBytes);
      final decoded = jsonDecode(jsonString);
      if (decoded is! Map<String, dynamic>) return;

      final Map<String, dynamic> packet = decoded;
      final type = packet["type"];

      if (type == "HANDSHAKE") {
        _handleHandshake(senderEndpointId, packet);
        return;
      } else if (type == 'ROUTING_UPDATE') {
        _processRoutingUpdate(senderEndpointId, packet);
        return;
      } else if (type == 'PROFILE') {
        _handleProfile(senderEndpointId, packet);
        return;
      }

      final messageId = packet['messageId'];
      final targetUserId = packet['targetId'];
      final senderId = packet['senderId'];
      final body = packet['body'];

      if (messageId is! String ||
          targetUserId is! String ||
          senderId is! String ||
          body is! String) {
        return;
      }

      if (_isBlockedUser(senderId)) return;

      if (!_rememberMessageId(messageId)) {
        if (targetUserId == _currentUserId && type != 'SEEN') {
          await _ackDuplicateImagePacket(packet);
        }
        return;
      }

      final bool isForLoraModule = packet['isLora'] == true;

      if (targetUserId == _currentUserId) {
        if (type == 'SEEN') {
          await _deliverSeen(packet);
        } else {
          await _deliverToMe(packet);
        }
        return;
      }

      if (isForLoraModule && packet['gw'] == _currentUserId) {
        if (isEsp32Connected.value) {
          await sendToEsp32LoraGateway(packet);
        } else {
          _log(
            "LoRa message dropped: I am the chosen gateway but ESP32 is not connected",
          );
        }
        return;
      }

      relayMessageToMesh(senderEndpointId, packet);
    } catch (e) {
      _log("Dropped invalid payload from $senderEndpointId: $e");
    }
  }

  Future<void> _deliverToMe(Map<String, dynamic> packet) async {
    final String senderId = packet['senderId'] as String;
    final String body = packet['body'] as String;

    final String? senderKey = knownProfiles[senderId]?['publicKey'] as String?;
    if (senderKey == null || senderKey.isEmpty) {
      final list = _pendingIncoming.putIfAbsent(senderId, () => []);
      if (list.length < _maxPendingPerSender) list.add(packet);
      return;
    }

    Uint8List clearBytes;
    try {
      clearBytes = await _crypto.decryptBytes(base64Decode(body), senderKey);
    } catch (e) {
      _log("Could not decrypt message from $senderId");
      return;
    }

    if (await _receiveVoiceFragment(packet, clearBytes)) return;

    final String plainText;
    try {
      plainText = utf8.decode(clearBytes);
    } catch (_) {
      _log('Discarded decrypted payload with invalid text encoding');
      return;
    }

    if (await _receiveLoraFragment(packet, plainText)) return;

    await _storeIncomingMessage(packet, plainText);
  }

  Future<bool> _receiveVoiceFragment(
    Map<String, dynamic> packet,
    Uint8List bytes,
  ) async {
    if (!VoiceAttachmentService.isFragment(bytes)) return false;
    final ByteData data = ByteData.sublistView(bytes);
    final String logicalId = bytes
        .sublist(4, 12)
        .map((int byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final int index = data.getUint16(12, Endian.little);
    final int count = data.getUint16(14, Endian.little);
    final int durationMs = data.getUint16(16, Endian.little);
    final int bitrateKbps = data.getUint8(18);
    if (count < 1 ||
        count > VoiceAttachmentService.maxFragmentCount ||
        index >= count ||
        durationMs < 1 ||
        durationMs > VoiceAttachmentService.maxDurationMs ||
        !VoiceAttachmentService.isValidBitrate(bitrateKbps)) {
      return true;
    }

    final String senderId = packet['senderId'] as String;
    final String targetId = packet['targetId'] as String;
    final String key = '$senderId:$logicalId';
    if (_completedVoiceMessageIds.contains(key) ||
        await _chatStorage.hasMessage(senderId, logicalId)) {
      _completedVoiceMessageIds.add(key);
      await _sendVoiceAck(
        senderId,
        logicalId,
        viaLora: packet['viaLora'] == true,
      );
      return true;
    }

    if (!_loraMessageAssemblies.containsKey(key) &&
        _loraMessageAssemblies.length >= 20) {
      final String oldestKey = _loraMessageAssemblies.entries
          .reduce(
            (a, b) => a.value.updatedAt.isBefore(b.value.updatedAt) ? a : b,
          )
          .key;
      _loraMessageAssemblies.remove(oldestKey)?.expiryTimer?.cancel();
    }
    final LoraMessageAssembly assembly = _loraMessageAssemblies.putIfAbsent(
      key,
      () =>
          LoraMessageAssembly(
              senderId: senderId,
              targetId: targetId,
              messageId: logicalId,
              partCount: count,
              hopCount: packet['hopCount'] is int
                  ? packet['hopCount'] as int
                  : 0,
            )
            ..isVoice = true
            ..voiceDurationMs = durationMs
            ..voiceBitrateKbps = bitrateKbps,
    );
    if (!assembly.isVoice ||
        assembly.partCount != count ||
        assembly.targetId != targetId ||
        assembly.voiceDurationMs != durationMs ||
        assembly.voiceBitrateKbps != bitrateKbps) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      return true;
    }

    final Uint8List part = Uint8List.sublistView(bytes, 19);
    if (part.isEmpty || part.length > LoRaCodec.maxLoraPlaintextBytes - 19) {
      return true;
    }
    final Uint8List? previous = assembly.parts[index];
    if (previous != null && !listEquals(previous, part)) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      return true;
    }
    assembly.parts.putIfAbsent(index, () => part);
    assembly.updatedAt = DateTime.now();
    assembly.expiryTimer?.cancel();
    assembly.expiryTimer = Timer(const Duration(minutes: 10), () {
      if (identical(_loraMessageAssemblies[key], assembly)) {
        _loraMessageAssemblies.remove(key);
        _log('Discarded incomplete voice note $logicalId after 10 minutes');
      }
    });
    if (assembly.parts.length != count) return true;

    final BytesBuilder joined = BytesBuilder(copy: false);
    for (int i = 0; i < count; i++) {
      final Uint8List? chunk = assembly.parts[i];
      if (chunk == null) return true;
      joined.add(chunk);
    }
    final Uint8List audio = joined.takeBytes();
    if (audio.length > VoiceAttachmentService.maxAudioBytes) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      return true;
    }
    _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
    _completedLoraMessageIds.add(key);
    _completedVoiceMessageIds.add(key);
    if (_completedVoiceMessageIds.length > _maxCacheSize) {
      _completedVoiceMessageIds.remove(_completedVoiceMessageIds.first);
    }
    if (_completedLoraMessageIds.length > _maxCacheSize) {
      _completedLoraMessageIds.remove(_completedLoraMessageIds.first);
    }
    final String body = VoiceAttachmentService.encodeMessage(
      audio,
      durationMs: durationMs,
      bitrateKbps: bitrateKbps,
    );
    await _storeIncomingMessage({
      ...packet,
      'messageId': logicalId,
      'hopCount': assembly.hopCount,
    }, body);
    return true;
  }

  Future<bool> _receiveLoraFragment(
    Map<String, dynamic> packet,
    String plainText,
  ) async {
    Map<String, dynamic> fragment;
    try {
      final dynamic decoded = jsonDecode(plainText);
      if (decoded is! Map<String, dynamic> || decoded['__htf'] != 1) {
        return false;
      }
      fragment = decoded;
    } catch (_) {
      return false;
    }

    final String? logicalId = fragment['m'] as String?;
    final int? index = fragment['i'] as int?;
    final int? count = fragment['n'] as int?;
    final String? encodedData = fragment['d'] as String?;
    if (logicalId == null ||
        !RegExp(r'^[0-9a-f]{16}$').hasMatch(logicalId) ||
        index == null ||
        count == null ||
        count < 1 ||
        count > LoRaCodec.maxLoraFragmentCount ||
        index < 0 ||
        index >= count ||
        encodedData == null) {
      return true;
    }

    final String senderId = packet['senderId'] as String;
    final String targetId = packet['targetId'] as String;
    final String key = '$senderId:$logicalId';
    if (_completedLoraMessageIds.contains(key) ||
        await _chatStorage.hasMessage(senderId, logicalId)) {
      _completedLoraMessageIds.add(key);
      if (_completedImageMessageIds.contains(key)) {
        await _sendImageAck(
          senderId,
          logicalId,
          viaLora: packet['viaLora'] == true,
        );
      }
      return true;
    }

    Uint8List part;
    try {
      part = Uint8List.fromList(base64Decode(encodedData));
    } catch (_) {
      return true;
    }
    if (part.isEmpty || part.length > LoRaCodec.maxLoraFragmentDataBytes) {
      return true;
    }

    final DateTime now = DateTime.now();
    if (!_loraMessageAssemblies.containsKey(key) &&
        _loraMessageAssemblies.length >= 20) {
      final String oldestKey = _loraMessageAssemblies.entries
          .reduce(
            (a, b) => a.value.updatedAt.isBefore(b.value.updatedAt) ? a : b,
          )
          .key;
      final LoraMessageAssembly? oldest = _loraMessageAssemblies.remove(
        oldestKey,
      );
      oldest?.expiryTimer?.cancel();
      if (oldest != null) {
        _log(
          'Evicted incomplete LoRa message ${oldest.messageId}: ${oldest.parts.length}/${oldest.partCount} parts',
        );
      }
    }

    final LoraMessageAssembly assembly = _loraMessageAssemblies.putIfAbsent(
      key,
      () => LoraMessageAssembly(
        senderId: senderId,
        targetId: targetId,
        messageId: logicalId,
        partCount: count,
        hopCount: packet['hopCount'] is int ? packet['hopCount'] as int : 0,
      ),
    );
    if (assembly.partCount != count || assembly.targetId != targetId) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      return true;
    }

    final Uint8List? previousPart = assembly.parts[index];
    if (previousPart != null && !listEquals(previousPart, part)) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      _log('Discarded conflicting LoRa fragment $logicalId/$index');
      return true;
    }
    assembly.parts.putIfAbsent(index, () => part);
    assembly.updatedAt = now;
    assembly.expiryTimer?.cancel();
    assembly.expiryTimer = Timer(const Duration(minutes: 10), () {
      if (identical(_loraMessageAssemblies[key], assembly)) {
        _loraMessageAssemblies.remove(key);
        _log(
          'Discarded incomplete message $logicalId after 10 minutes: ${assembly.parts.length}/${assembly.partCount} parts received',
        );
      }
    });
    if (assembly.parts.length % 10 == 0) {
      _log(
        'Message $logicalId: ${assembly.parts.length}/${assembly.partCount} parts received',
      );
    }
    if (assembly.parts.length != assembly.partCount) return true;

    final BytesBuilder joined = BytesBuilder(copy: false);
    for (int i = 0; i < assembly.partCount; i++) {
      final Uint8List? bytes = assembly.parts[i];
      if (bytes == null) return true;
      joined.add(bytes);
    }

    String messageBody;
    try {
      messageBody = utf8.decode(joined.takeBytes());
    } catch (_) {
      _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
      _log('Discarded incomplete UTF-8 message $logicalId');
      return true;
    }

    _loraMessageAssemblies.remove(key)?.expiryTimer?.cancel();
    _completedLoraMessageIds.add(key);
    final bool isImage = ImageAttachmentService.isImageMessage(messageBody);
    if (isImage) _completedImageMessageIds.add(key);
    if (_completedLoraMessageIds.length > _maxCacheSize) {
      _completedLoraMessageIds.remove(_completedLoraMessageIds.first);
    }
    if (_completedImageMessageIds.length > _maxCacheSize) {
      _completedImageMessageIds.remove(_completedImageMessageIds.first);
    }

    await _storeIncomingMessage({
      ...packet,
      'messageId': logicalId,
      'hopCount': assembly.hopCount,
    }, messageBody);
    if (isImage) {
      final String route = packet['viaLora'] == true ? 'LoRa' : 'Nearby';
      _log(
        '$route image $logicalId assembled from ${assembly.partCount} parts',
      );
    }
    return true;
  }

  Future<void> _deliverSeen(Map<String, dynamic> packet) async {
    final String senderId = packet['senderId'] as String;
    final String body = packet['body'] as String;

    final String? senderKey = knownProfiles[senderId]?['publicKey'] as String?;
    if (senderKey == null || senderKey.isEmpty) return;

    final String? plain = await _crypto.decrypt(body, senderKey);
    if (plain == null) return;

    List<String> receivedIds;
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! List) return;
      receivedIds = decoded.whereType<String>().take(100).toList();
    } catch (e) {
      return;
    }

    final List<String> ids = [];
    for (final String receivedId in receivedIds) {
      final String? ackPrefix = receivedId.startsWith(_imageAckPrefix)
          ? _imageAckPrefix
          : receivedId.startsWith(_voiceAckPrefix)
          ? _voiceAckPrefix
          : null;
      if (ackPrefix == null) {
        ids.add(receivedId);
        continue;
      }

      final String transferId = receivedId.substring(ackPrefix.length);
      final Completer<bool>? pendingAck = _pendingImageAcks[transferId];
      if (RegExp(r'^[0-9a-f]{16}$').hasMatch(transferId) &&
          pendingAck != null &&
          !pendingAck.isCompleted) {
        _log('Received transfer receipt $transferId from $senderId');
        pendingAck.complete(true);
      }
    }
    if (ids.isEmpty) return;

    List<String> updated = [];
    try {
      updated = await _chatStorage.markOutgoingSeen(senderId, ids.toSet());
    } catch (e) {
      _log("Could not store seen state: $e");
    }

    if (updated.isNotEmpty && !_seenStreamController.isClosed) {
      _seenStreamController.add(
        SeenUpdate(peerId: senderId, messageIds: updated),
      );
    }
  }

  Future<bool> sendSeenReceipt(
    String peerId,
    List<String> messageIds, {
    bool viaLora = false,
  }) async {
    if (messageIds.isEmpty) return false;

    final String? peerKey = knownProfiles[peerId]?['publicKey'] as String?;
    if (peerKey == null || peerKey.isEmpty) return false;

    final bool inMesh = connectedEndpoints.isNotEmpty;
    final RouteEntry? gateway = bestGateway();
    final bool useLora = gateway != null && (viaLora || !inMesh);
    if (!inMesh && !useLora) return false;

    final List<String> ids = useLora
        ? (messageIds.length > 5
              ? messageIds.sublist(messageIds.length - 5)
              : messageIds)
        : messageIds.take(100).toList();

    String encrypted;
    try {
      encrypted = await _crypto.encrypt(jsonEncode(ids), peerKey);
    } catch (e) {
      _log("Receipt encryption failed: $e");
      return false;
    }

    final String receiptId = _generateMessageId();
    _rememberMessageId(receiptId);

    final Map<String, dynamic> packet = {
      "type": "SEEN",
      "isLora": useLora,
      "messageId": receiptId,
      "senderId": _currentUserId,
      "targetId": peerId,
      "body": encrypted,
      "hopCount": 0,
      "ttl": _defaultTtl,
    };

    if (useLora) {
      packet["gw"] = gateway.destinationId;
      if (gateway.nextHopId == 'SELF') {
        return await sendToEsp32LoraGateway(packet);
      }
    }
    return _forwardPacket(packet) > 0;
  }

  Future<void> _sendImageAck(
    String peerId,
    String messageId, {
    bool viaLora = false,
  }) async {
    final bool sent = await sendSeenReceipt(peerId, <String>[
      '$_imageAckPrefix$messageId',
    ], viaLora: viaLora);
    _log('Image receipt $messageId ${sent ? 'sent' : 'could not be sent'}');
  }

  Future<void> _sendVoiceAck(
    String peerId,
    String messageId, {
    bool viaLora = false,
  }) async {
    final bool sent = await sendSeenReceipt(peerId, <String>[
      '$_voiceAckPrefix$messageId',
    ], viaLora: viaLora);
    _log('Voice receipt $messageId ${sent ? 'sent' : 'could not be sent'}');
  }

  Future<void> _flushPendingFor(String userId) async {
    final List<Map<String, dynamic>>? list = _pendingIncoming.remove(userId);
    if (list == null) return;
    for (final packet in list) {
      await _deliverToMe(packet);
    }
  }

  void _handleHandshake(String senderEndpointId, Map<String, dynamic> packet) {
    final remoteUserId = packet["userId"];
    final remoteUserName = packet["userName"];

    if (remoteUserId is! String ||
        remoteUserId.isEmpty ||
        remoteUserId == _currentUserId) {
      return;
    }

    if (_isBlockedUser(remoteUserId)) {
      _disconnectEndpoint(senderEndpointId);
      return;
    }

    final String name = remoteUserName is String
        ? _limitRunes(remoteUserName, _maxProfileNameLength)
        : _shortId(remoteUserId);

    _endpointUserIds[senderEndpointId] = remoteUserId;
    _endpointNames[senderEndpointId] = name;
    knownUsers[remoteUserId] = name;
    connectedEndpoints[senderEndpointId] = name;

    _addDirectNeighbor(senderEndpointId, remoteUserId);
    _sendRoutingTableTo(senderEndpointId);
    _broadcastRoutingTable(exceptEndpointId: senderEndpointId);
    _sendProfilesTo(senderEndpointId, remoteUserId);
    update();
  }

  Uint8List _profileBytes({
    required String userId,
    required String name,
    required String avatar,
    required String image,
    required String publicKey,
    required int version,
  }) {
    final Map<String, dynamic> packet = {
      "type": "PROFILE",
      "userId": userId,
      "userName": _limitRunes(name, _maxProfileNameLength),
      "avatar": avatar,
      "image": image,
      "publicKey": publicKey,
      "version": version,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(packet)));
  }

  void _sendProfilesTo(String endpointId, String remoteUserId) {
    _sendBytes(
      endpointId,
      _profileBytes(
        userId: _currentUserId,
        name: _userName,
        avatar: _sanitizeAvatar(_avatar),
        image: _ownImage,
        publicKey: _crypto.publicKeyBase64,
        version: _profileVersion,
      ),
    );

    knownProfiles.forEach((userId, profile) {
      if (_sameUser(userId, remoteUserId)) return;
      if (profile['local'] == true) return;
      _sendBytes(
        endpointId,
        _profileBytes(
          userId: userId,
          name: (profile['name'] as String?) ?? '',
          avatar: (profile['avatar'] as String?) ?? '',
          image: (profile['image'] as String?) ?? '',
          publicKey: (profile['publicKey'] as String?) ?? '',
          version: (profile['version'] as int?) ?? 0,
        ),
      );
    });
  }

  void _handleProfile(String senderEndpointId, Map<String, dynamic> packet) {
    final userId = packet['userId'];
    final name = packet['userName'];
    final version = packet['version'];

    if (userId is! String || userId.isEmpty || _isSelf(userId)) return;
    if (name is! String || version is! int) return;
    if (_isBlockedUser(userId)) return;

    final String cleanPublicKey = _sanitizePublicKey(packet['publicKey']);
    if (cleanPublicKey.isEmpty) {
      _log("PROFILE dropped from $userId: missing or invalid publicKey");
      return;
    }

    final String cleanName = _limitRunes(name, _maxProfileNameLength);
    final String cleanAvatar = _sanitizeAvatar(packet['avatar']);
    final String cleanImage = _sanitizeImage(packet['image']);

    final Map<String, dynamic>? existing = knownProfiles[userId];
    bool shouldAccept;
    if (existing == null) {
      shouldAccept = true;
    } else {
      final String existingKey = (existing['publicKey'] as String?) ?? '';
      if (existingKey.isNotEmpty && existingKey != cleanPublicKey) return;

      final int existingVersion = (existing['version'] as int?) ?? 0;
      final String existingImage = (existing['image'] as String?) ?? '';
      if (version > existingVersion) {
        shouldAccept = true;
      } else if (version == existingVersion &&
          existingImage.isEmpty &&
          cleanImage.isNotEmpty) {
        shouldAccept = true;
      } else {
        shouldAccept = false;
      }
    }

    if (!shouldAccept) return;

    knownProfiles[userId] = {
      "name": cleanName,
      "avatar": cleanAvatar,
      "image": cleanImage,
      "publicKey": cleanPublicKey,
      "version": version,
    };
    knownUsers[userId] = cleanName;
    _log("PROFILE accepted for $userId");
    _applyProfileToRoutes(userId);

    _chatStorage
        .saveContact(
          peerId: userId,
          name: cleanName,
          avatar: cleanAvatar,
          image: cleanImage,
        )
        .catchError((Object e) {
          _log("Could not save contact: $e");
        });

    final Uint8List bytes = _profileBytes(
      userId: userId,
      name: cleanName,
      avatar: cleanAvatar,
      image: cleanImage,
      publicKey: cleanPublicKey,
      version: version,
    );

    for (final endpointId in connectedEndpoints.keys.toList()) {
      if (endpointId != senderEndpointId) {
        _sendBytes(endpointId, bytes);
      }
    }

    update();
    _flushPendingFor(userId);
  }

  String _sanitizeAvatar(dynamic value) {
    if (value is! String) return '';
    if (value.length > 64) return '';
    if (value.startsWith('assets/setup_avatars/') &&
        value.endsWith('.svg') &&
        !value.contains('..')) {
      return value;
    }
    return '';
  }

  String _sanitizePublicKey(dynamic value) {
    if (value is! String) return '';
    try {
      final Uint8List bytes = base64Decode(value);
      return bytes.length == 32 ? value : '';
    } catch (e) {
      return '';
    }
  }

  String _sanitizeImage(dynamic value) {
    if (value is! String || value.isEmpty) return '';
    if (value.length > _maxProfileImageChars) return '';
    try {
      final Uint8List bytes = base64Decode(value);
      if (bytes.length < 4) return '';
      final bool isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8;
      if (!isJpeg) return '';
      return value;
    } catch (e) {
      return '';
    }
  }

  Future<void> _storeIncomingMessage(
    Map<String, dynamic> packet,
    String plainText,
  ) async {
    final String senderId = packet['senderId'] as String;
    final String messageId = packet['logicalMessageId'] is String
        ? packet['logicalMessageId'] as String
        : packet['messageId'] as String;
    final bool isImage = ImageAttachmentService.isImageMessage(plainText);
    final bool isVoice = VoiceAttachmentService.isVoiceMessage(plainText);
    if ((isImage || isVoice) &&
        await _chatStorage.hasMessage(senderId, messageId)) {
      if (isImage) {
        await _sendImageAck(
          senderId,
          messageId,
          viaLora: packet['viaLora'] == true,
        );
      } else {
        await _sendVoiceAck(
          senderId,
          messageId,
          viaLora: packet['viaLora'] == true,
        );
      }
      return;
    }

    final ChatMessage message = ChatMessage(
      messageId: messageId,
      senderId: senderId,
      targetId: packet['targetId'] as String,
      body: plainText,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      hopCount: packet['hopCount'] is int ? packet['hopCount'] as int : 0,
    );
    await _saveAndEmit(message.senderId, message, isIncoming: true);
    if (isImage) {
      await _sendImageAck(
        senderId,
        messageId,
        viaLora: packet['viaLora'] == true,
      );
    } else if (isVoice) {
      await _sendVoiceAck(
        senderId,
        messageId,
        viaLora: packet['viaLora'] == true,
      );
    }
    if (Get.isRegistered<NotificationSettingsService>()) {
      unawaited(
        Get.find<NotificationSettingsService>().showIncoming(
          peerId: message.senderId,
          senderName: displayNameOf(message.senderId),
          message: isImage
              ? 'Photo'
              : isVoice
              ? 'Voice message'
              : message.body,
        ),
      );
    }
  }

  Future<void> _ackDuplicateImagePacket(Map<String, dynamic> packet) async {
    final String senderId = packet['senderId'] as String;
    final String? senderKey = knownProfiles[senderId]?['publicKey'] as String?;
    if (senderKey == null || senderKey.isEmpty) return;

    final Uint8List plainBytes;
    try {
      plainBytes = await _crypto.decryptBytes(
        base64Decode(packet['body'] as String),
        senderKey,
      );
    } catch (_) {
      return;
    }
    if (VoiceAttachmentService.isFragment(plainBytes)) {
      final String voiceId = plainBytes
          .sublist(4, 12)
          .map((int byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      if (_completedVoiceMessageIds.contains('$senderId:$voiceId')) {
        await _sendVoiceAck(
          senderId,
          voiceId,
          viaLora: packet['viaLora'] == true,
        );
      }
      return;
    }
    final String? plain;
    try {
      plain = utf8.decode(plainBytes);
    } catch (_) {
      return;
    }
    if (!ImageAttachmentService.isImageMessage(plain)) return;
    final String messageId = packet['logicalMessageId'] is String
        ? packet['logicalMessageId'] as String
        : packet['messageId'] as String;
    await _sendImageAck(
      senderId,
      messageId,
      viaLora: packet['viaLora'] == true,
    );
  }

  Future<void> _saveAndEmit(
    String peerId,
    ChatMessage message, {
    required bool isIncoming,
  }) async {
    try {
      await _chatStorage.saveMessage(
        peerId: peerId,
        peerName: displayNameOf(peerId),
        message: message,
        isIncoming: isIncoming,
      );
    } catch (e) {
      _log("Could not save message: $e");
    }
    if (!_messageStreamController.isClosed) {
      _messageStreamController.add(message);
    }
  }

  void relayMessageToMesh(
    String originEndpointId,
    Map<String, dynamic> packet,
  ) {
    final int ttl = packet['ttl'] is int ? packet['ttl'] as int : 0;
    if (ttl <= 1) return;

    final int hopCount = packet['hopCount'] is int
        ? packet['hopCount'] as int
        : 0;

    final Map<String, dynamic> relayed = Map<String, dynamic>.from(packet);
    relayed['ttl'] = ttl - 1;
    relayed['hopCount'] = hopCount + 1;

    _forwardPacket(relayed, originEndpointId: originEndpointId);
  }

  int _forwardPacket(Map<String, dynamic> packet, {String? originEndpointId}) {
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(packet)));
    if (bytes.length > _maxPayloadBytes) return 0;

    final dynamic gateway = packet['gw'];
    final String routeKey = (packet['isLora'] == true && gateway is String)
        ? gateway
        : packet['targetId'] as String;

    final RouteEntry? route = routingTable[routeKey];
    if (route != null &&
        route.nextHopId != 'SELF' &&
        route.nextHopId != originEndpointId &&
        connectedEndpoints.containsKey(route.nextHopId)) {
      _sendBytes(route.nextHopId, bytes);
      return 1;
    }

    int sentCount = 0;
    for (final endpointId in connectedEndpoints.keys.toList()) {
      if (endpointId != originEndpointId) {
        _sendBytes(endpointId, bytes);
        sentCount++;
      }
    }
    return sentCount;
  }

  Future<void> _sendBytes(String endpointId, Uint8List bytes) async {
    if (bytes.length > _maxPayloadBytes) {
      _log("Payload too large (${bytes.length} bytes), not sent");
      return;
    }
    try {
      await Nearby().sendBytesPayload(endpointId, bytes);
    } catch (e) {
      _log("Error sending to $endpointId: $e");
    }
  }

  Future<int> _forwardPacketAwaited(Map<String, dynamic> packet) async {
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(packet)));
    if (bytes.length > _maxPayloadBytes) return 0;

    final dynamic gateway = packet['gw'];
    final String routeKey = (packet['isLora'] == true && gateway is String)
        ? gateway
        : packet['targetId'] as String;
    final RouteEntry? route = routingTable[routeKey];
    if (route != null &&
        route.nextHopId != 'SELF' &&
        connectedEndpoints.containsKey(route.nextHopId)) {
      try {
        await Nearby().sendBytesPayload(route.nextHopId, bytes);
        return 1;
      } catch (e) {
        _log('Image fragment send failed to ${route.nextHopId}: $e');
        return 0;
      }
    }

    int sentCount = 0;
    for (final String endpointId in connectedEndpoints.keys.toList()) {
      try {
        await Nearby().sendBytesPayload(endpointId, bytes);
        sentCount++;
      } catch (e) {
        _log('Image fragment send failed to $endpointId: $e');
      }
    }
    return sentCount;
  }

  Future<ChatMessage> _setImageTransferState({
    required String peerId,
    required ChatMessage message,
    required String status,
    required int attempt,
    required int countdownSeconds,
    int? sentParts,
    bool failed = false,
    bool persist = true,
  }) async {
    final ChatMessage updated = message.copyWith(
      loraTransferStatus: status,
      loraAttempt: attempt,
      loraRetryCountdownSeconds: countdownSeconds,
      loraPartsSent: sentParts,
      loraSendFailed: failed,
    );
    if (persist) {
      await _chatStorage.updateMessage(peerId: peerId, message: updated);
    }
    _emitMessage(updated);
    return updated;
  }

  Future<ChatMessage> _countDownImageTransfer({
    required String peerId,
    required ChatMessage message,
    required String status,
    required int attempt,
    required int seconds,
  }) async {
    ChatMessage current = await _setImageTransferState(
      peerId: peerId,
      message: message,
      status: status,
      attempt: attempt,
      countdownSeconds: seconds,
    );
    for (int remaining = seconds; remaining > 0; remaining--) {
      if (isClosed ||
          _pendingImageAcks[message.messageId]?.isCompleted == true) {
        break;
      }
      current = current.copyWith(loraRetryCountdownSeconds: remaining);
      _emitMessage(current);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return _setImageTransferState(
      peerId: peerId,
      message: current,
      status: status,
      attempt: attempt,
      countdownSeconds: 0,
    );
  }

  Future<bool> broadcastMessage(
    String targetUserId,
    String messageBody,
    bool isLora, {
    String? existingMessageId,
    int? existingTimestamp,
    bool isImageTransfer = false,
    int imageSizeLimitKb = 2,
    bool isVoiceTransfer = false,
    int voiceDurationMs = 0,
    int voiceBitrateKbps = 12,
  }) async {
    final String? peerPublicKey =
        knownProfiles[targetUserId]?['publicKey'] as String?;
    if (peerPublicKey == null || peerPublicKey.isEmpty) {
      _log(
        "SEND FAIL: no public key for $targetUserId, known profiles: ${knownProfiles.keys.toList()}",
      );
      return false;
    }

    final RouteEntry? gateway = bestGateway();
    final bool hasRoute = routingTable.containsKey(targetUserId);
    final bool useLora = isLora || (!hasRoute && gateway != null);

    if (useLora && gateway == null) {
      _log("SEND FAIL: no LoRa gateway reachable");
      return false;
    }
    if (!useLora && !hasRoute && connectedEndpoints.isEmpty) {
      _log("SEND FAIL: no route and no connected endpoints");
      return false;
    }

    if (isVoiceTransfer) {
      final Uint8List? audio = VoiceAttachmentService.decodeMessage(
        messageBody,
      );
      if (audio == null ||
          audio.length > VoiceAttachmentService.maxAudioBytes ||
          voiceDurationMs < 1 ||
          voiceDurationMs > VoiceAttachmentService.maxDurationMs ||
          !VoiceAttachmentService.isValidBitrate(voiceBitrateKbps)) {
        _log('SEND FAIL: invalid voice attachment');
        return false;
      }
      return _broadcastVoiceFragments(
        targetUserId: targetUserId,
        audio: audio,
        peerPublicKey: peerPublicKey,
        messageBody: messageBody,
        messageId: existingMessageId ?? _generateMessageId(),
        timestamp: existingTimestamp ?? DateTime.now().millisecondsSinceEpoch,
        durationMs: voiceDurationMs,
        bitrateKbps: voiceBitrateKbps,
        useLora: useLora,
        gateway: gateway,
        isResend: existingMessageId != null,
      );
    }
    final String messageId = existingMessageId ?? _generateMessageId();

    if (!useLora &&
        isImageTransfer &&
        utf8.encode(messageBody).length > _nearbyImageFragmentThresholdBytes) {
      return _broadcastNearbyImageFragments(
        targetUserId: targetUserId,
        messageBody: messageBody,
        peerPublicKey: peerPublicKey,
        messageId: messageId,
        timestamp: existingTimestamp ?? DateTime.now().millisecondsSinceEpoch,
        isResend: existingMessageId != null,
      );
    }

    if (!useLora) {
      String encryptedBody;
      try {
        encryptedBody = await _crypto.encrypt(messageBody, peerPublicKey);
      } catch (e) {
        _log("SEND FAIL: encryption error $e");
        return false;
      }

      final Map<String, dynamic> packet = {
        "isLora": false,
        "messageId": messageId,
        if (isImageTransfer) "logicalMessageId": messageId,
        "senderId": _currentUserId,
        "targetId": targetUserId,
        "body": encryptedBody,
        "hopCount": 0,
        "ttl": _defaultTtl,
      };

      final Completer<bool>? imageAck = isImageTransfer
          ? Completer<bool>()
          : null;
      if (imageAck != null) _pendingImageAcks[messageId] = imageAck;

      bool sent = false;
      try {
        for (int attempt = 0; attempt < (isImageTransfer ? 2 : 1); attempt++) {
          if (attempt > 0) {
            _log('No receipt for Nearby image $messageId; retrying once');
            packet['messageId'] = _generateMessageId();
          }
          _rememberMessageId(packet['messageId'] as String);
          if (_forwardPacket(packet) == 0) {
            break;
          }

          if (imageAck == null) {
            sent = true;
            break;
          }
          if (imageAck.isCompleted) {
            sent = await imageAck.future;
            if (sent) break;
          } else {
            try {
              sent = await imageAck.future.timeout(const Duration(seconds: 15));
              if (sent) break;
            } on TimeoutException {
              if (attempt > 0) {
                _log('No Nearby image receipt for $messageId after retry');
              }
            }
          }
        }
      } finally {
        if (imageAck != null &&
            identical(_pendingImageAcks[messageId], imageAck)) {
          _pendingImageAcks.remove(messageId);
        }
      }

      if (!sent) {
        _log("SEND FAIL: nothing was sent");
        return false;
      }

      final ChatMessage outgoing = ChatMessage(
        messageId: messageId,
        senderId: _currentUserId,
        targetId: targetUserId,
        body: messageBody,
        timestamp: existingTimestamp ?? DateTime.now().millisecondsSinceEpoch,
      );
      if (existingMessageId == null) {
        await _saveAndEmit(targetUserId, outgoing, isIncoming: false);
      } else {
        await _chatStorage.updateMessage(
          peerId: targetUserId,
          message: outgoing,
        );
        _emitMessage(outgoing);
      }
      return true;
    }

    final List<Uint8List> parts = _splitLoraMessage(messageBody);
    if (parts.isEmpty || parts.length > LoRaCodec.maxLoraFragmentCount) {
      _log(
        'SEND FAIL: LoRa messages are limited to ${LoRaCodec.maxLoraMessageBytes} UTF-8 bytes',
      );
      return false;
    }
    if (isImageTransfer) {
      _log(
        'Sending image $messageId in ${parts.length} LoRa parts with ${ImageAttachmentService.loraBatchDelaySeconds(imageSizeLimitKb)}s batch pauses',
      );
    }

    ChatMessage outgoing = ChatMessage(
      messageId: messageId,
      senderId: _currentUserId,
      targetId: targetUserId,
      body: messageBody,
      timestamp: existingTimestamp ?? DateTime.now().millisecondsSinceEpoch,
      loraPartsTotal: parts.length,
      loraAttempt: isImageTransfer ? 1 : 0,
      loraTransferStatus: isImageTransfer ? 'sending' : '',
    );
    if (existingMessageId == null) {
      await _saveAndEmit(targetUserId, outgoing, isIncoming: false);
    } else {
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
    }

    int sentParts = 0;
    bool failed = false;
    bool imageAcknowledged = false;
    final Completer<bool>? imageAck = isImageTransfer
        ? Completer<bool>()
        : null;
    if (imageAck != null) _pendingImageAcks[messageId] = imageAck;

    try {
      final int attempts = isImageTransfer ? 2 : 1;
      for (int attempt = 0; attempt < attempts; attempt++) {
        if (attempt > 0) {
          _log('No receipt for image $messageId; retrying its LoRa parts once');
          sentParts = 0;
          outgoing = await _setImageTransferState(
            peerId: targetUserId,
            message: outgoing,
            status: 'retrying',
            attempt: attempt + 1,
            countdownSeconds: 0,
            sentParts: 0,
          );
        }

        for (int i = 0; i < parts.length; i++) {
          if (imageAck?.isCompleted == true) break;

          final String encryptedBody;
          try {
            final String fragmentBody = jsonEncode({
              '__htf': 1,
              'm': messageId,
              'i': i,
              'n': parts.length,
              'd': base64Encode(parts[i]),
            });
            if (utf8.encode(fragmentBody).length >
                LoRaCodec.maxLoraPlaintextBytes) {
              throw StateError(
                'LoRa fragment metadata exceeds packet capacity',
              );
            }
            encryptedBody = await _crypto.encrypt(fragmentBody, peerPublicKey);
          } catch (e) {
            _log('LoRa fragment ${i + 1} encryption failed: $e');
            failed = true;
            break;
          }

          final String packetId = _generateMessageId();
          final Map<String, dynamic> packet = {
            'isLora': true,
            'messageId': packetId,
            'senderId': _currentUserId,
            'targetId': targetUserId,
            'body': encryptedBody,
            'hopCount': 0,
            'ttl': _defaultTtl,
            'gw': gateway!.destinationId,
          };
          _rememberMessageId(packetId);

          final int accepted;
          if (gateway.nextHopId == 'SELF') {
            accepted = await sendToEsp32LoraGateway(packet) ? 1 : 0;
          } else {
            accepted = _forwardPacket(packet);
          }
          if (accepted == 0) {
            _log('LoRa fragment ${i + 1}/${parts.length} was not queued');
            failed = true;
            break;
          }

          if (isImageTransfer) {
            sentParts++;
            outgoing = await _setImageTransferState(
              peerId: targetUserId,
              message: outgoing,
              status: attempt == 0 ? 'sending' : 'retrying',
              attempt: attempt + 1,
              countdownSeconds: 0,
              sentParts: sentParts,
            );
          } else {
            sentParts++;
            outgoing = outgoing.copyWith(loraPartsSent: sentParts);
            await _chatStorage.updateMessage(
              peerId: targetUserId,
              message: outgoing,
            );
            _emitMessage(outgoing);
          }

          if (isImageTransfer && (i + 1) % 10 == 0 && i + 1 < parts.length) {
            outgoing = await _countDownImageTransfer(
              peerId: targetUserId,
              message: outgoing,
              status: 'pausing',
              attempt: attempt + 1,
              seconds: ImageAttachmentService.loraBatchDelaySeconds(
                imageSizeLimitKb,
              ),
            );
            if (imageAck?.isCompleted == true) break;
          }
        }

        if (failed || imageAck == null || isClosed) {
          break;
        }
        if (imageAck.isCompleted) {
          imageAcknowledged = await imageAck.future;
          break;
        }

        final int receiptWaitSeconds =
            ImageAttachmentService.loraBatchDelaySeconds(imageSizeLimitKb) + 15;
        outgoing = await _countDownImageTransfer(
          peerId: targetUserId,
          message: outgoing,
          status: 'waiting',
          attempt: attempt + 1,
          seconds: receiptWaitSeconds,
        );
        if (imageAck.isCompleted) {
          imageAcknowledged = await imageAck.future;
          if (imageAcknowledged) break;
        } else if (attempt + 1 == attempts) {
          _log('No complete-image receipt for $messageId after retry');
        }
      }
    } finally {
      if (imageAck != null &&
          identical(_pendingImageAcks[messageId], imageAck)) {
        _pendingImageAcks.remove(messageId);
      }
    }

    if (imageAck != null && !imageAcknowledged) {
      failed = true;
      _log('Image $messageId was queued but not confirmed by the receiver');
    }

    if (failed) {
      outgoing = outgoing.copyWith(
        loraSendFailed: true,
        loraTransferStatus: 'failed',
        loraRetryCountdownSeconds: 0,
      );
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
      return false;
    }

    if (isImageTransfer) {
      outgoing = outgoing.copyWith(
        loraTransferStatus: 'delivered',
        loraRetryCountdownSeconds: 0,
        loraSendFailed: false,
      );
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
    }

    _log(
      'Queued ${parts.length} LoRa fragments via gateway ${_shortId(gateway!.destinationId)}',
    );
    return true;
  }

  Future<bool> _broadcastVoiceFragments({
    required String targetUserId,
    required Uint8List audio,
    required String peerPublicKey,
    required String messageBody,
    required String messageId,
    required int timestamp,
    required int durationMs,
    required int bitrateKbps,
    required bool useLora,
    required RouteEntry? gateway,
    required bool isResend,
  }) async {
    const int chunkSize = VoiceAttachmentService.fragmentDataBytes;
    final int count = (audio.length + chunkSize - 1) ~/ chunkSize;
    if (count < 1 || count > VoiceAttachmentService.maxFragmentCount) {
      return false;
    }
    final List<Uint8List> fragments = List<Uint8List>.generate(count, (
      int index,
    ) {
      final int start = index * chunkSize;
      final int end = (start + chunkSize).clamp(0, audio.length);
      return VoiceAttachmentService.encodeFragment(
        messageId: messageId,
        index: index,
        count: count,
        durationMs: durationMs,
        bitrateKbps: bitrateKbps,
        data: Uint8List.sublistView(audio, start, end),
      );
    });
    ChatMessage outgoing = ChatMessage(
      messageId: messageId,
      senderId: _currentUserId,
      targetId: targetUserId,
      body: messageBody,
      timestamp: timestamp,
      loraPartsTotal: count,
      loraAttempt: 1,
      loraTransferStatus: 'sending',
    );
    if (isResend) {
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
    } else {
      await _saveAndEmit(targetUserId, outgoing, isIncoming: false);
    }

    final Completer<bool> ack = Completer<bool>();
    _pendingImageAcks[messageId] = ack;
    bool confirmed = false;
    bool failed = false;
    int sentParts = 0;
    try {
      for (int attempt = 0; attempt < 2; attempt++) {
        if (attempt > 0) {
          sentParts = 0;
          outgoing = await _setImageTransferState(
            peerId: targetUserId,
            message: outgoing,
            status: 'retrying',
            attempt: attempt + 1,
            countdownSeconds: 0,
            sentParts: 0,
          );
        }
        for (int i = 0; i < count; i++) {
          if (ack.isCompleted || isClosed) break;
          try {
            final Uint8List encrypted = await _crypto.encryptBytes(
              fragments[i],
              peerPublicKey,
            );
            final String packetId = _generateMessageId();
            final Map<String, dynamic> packet = {
              'isLora': useLora,
              'messageId': packetId,
              'senderId': _currentUserId,
              'targetId': targetUserId,
              'body': base64Encode(encrypted),
              'hopCount': 0,
              'ttl': _defaultTtl,
              if (useLora) 'gw': gateway!.destinationId,
            };
            _rememberMessageId(packetId);
            final int accepted = useLora
                ? (gateway!.nextHopId == 'SELF'
                      ? (await sendToEsp32LoraGateway(packet) ? 1 : 0)
                      : _forwardPacket(packet))
                : await _forwardPacketAwaited(packet);
            if (accepted == 0) {
              failed = true;
              _log(
                '${useLora ? 'LoRa' : 'Nearby'} voice part ${i + 1}/$count was not queued',
              );
              break;
            }
            sentParts++;
            outgoing = await _setImageTransferState(
              peerId: targetUserId,
              message: outgoing,
              status: attempt == 0 ? 'sending' : 'retrying',
              attempt: attempt + 1,
              countdownSeconds: 0,
              sentParts: sentParts,
            );
            if (useLora && (i + 1) % 10 == 0 && i + 1 < count) {
              final int pause = switch (bitrateKbps) {
                <= 8 => 20,
                <= 12 => 25,
                <= 16 => 30,
                _ => 35,
              };
              outgoing = await _countDownImageTransfer(
                peerId: targetUserId,
                message: outgoing,
                status: 'pausing',
                attempt: attempt + 1,
                seconds: pause,
              );
            }
          } catch (e) {
            _log('Voice part ${i + 1}/$count failed: $e');
            failed = true;
            break;
          }
        }
        if (failed || isClosed) {
          if (attempt == 0) {
            failed = false;
            continue;
          }
          break;
        }
        if (ack.isCompleted) {
          confirmed = await ack.future;
          if (confirmed) break;
        } else {
          outgoing = await _countDownImageTransfer(
            peerId: targetUserId,
            message: outgoing,
            status: 'waiting',
            attempt: attempt + 1,
            seconds: useLora ? 60 : 15,
          );
          if (ack.isCompleted) {
            confirmed = await ack.future;
            if (confirmed) break;
          }
        }
      }
    } finally {
      if (identical(_pendingImageAcks[messageId], ack)) {
        _pendingImageAcks.remove(messageId);
      }
    }
    outgoing = outgoing.copyWith(
      loraSendFailed: !confirmed,
      loraTransferStatus: confirmed ? 'delivered' : 'failed',
      loraRetryCountdownSeconds: 0,
      loraPartsSent: sentParts,
    );
    await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
    _emitMessage(outgoing);
    return confirmed;
  }

  Future<bool> _broadcastNearbyImageFragments({
    required String targetUserId,
    required String messageBody,
    required String peerPublicKey,
    required String messageId,
    required int timestamp,
    required bool isResend,
  }) async {
    final List<Uint8List> parts = _splitLoraMessage(messageBody);
    if (parts.isEmpty || parts.length > LoRaCodec.maxLoraFragmentCount) {
      _log('Nearby image is too large to split into transfer parts');
      return false;
    }

    _log('Sending Nearby image $messageId in ${parts.length} parts');
    ChatMessage outgoing = ChatMessage(
      messageId: messageId,
      senderId: _currentUserId,
      targetId: targetUserId,
      body: messageBody,
      timestamp: timestamp,
      loraPartsTotal: parts.length,
      loraAttempt: 1,
      loraTransferStatus: 'sending',
    );
    if (isResend) {
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
    } else {
      await _saveAndEmit(targetUserId, outgoing, isIncoming: false);
    }

    final Completer<bool> imageAck = Completer<bool>();
    _pendingImageAcks[messageId] = imageAck;
    bool confirmed = false;
    bool failed = false;
    int sentParts = 0;

    try {
      for (int attempt = 0; attempt < 2; attempt++) {
        if (attempt > 0) {
          _log(
            'No Nearby receipt for image $messageId; retrying its parts once',
          );
          sentParts = 0;
          outgoing = await _setImageTransferState(
            peerId: targetUserId,
            message: outgoing,
            status: 'retrying',
            attempt: attempt + 1,
            countdownSeconds: 0,
            sentParts: 0,
          );
        }

        for (int i = 0; i < parts.length; i++) {
          if (imageAck.isCompleted) break;

          final String encryptedBody;
          try {
            final String fragmentBody = jsonEncode({
              '__htf': 1,
              'm': messageId,
              'i': i,
              'n': parts.length,
              'd': base64Encode(parts[i]),
            });
            if (utf8.encode(fragmentBody).length >
                LoRaCodec.maxLoraPlaintextBytes) {
              throw StateError('Image fragment exceeds packet capacity');
            }
            encryptedBody = await _crypto.encrypt(fragmentBody, peerPublicKey);
          } catch (e) {
            _log('Nearby image part ${i + 1} encryption failed: $e');
            failed = true;
            break;
          }

          final String packetId = _generateMessageId();
          final Map<String, dynamic> packet = {
            'isLora': false,
            'messageId': packetId,
            'senderId': _currentUserId,
            'targetId': targetUserId,
            'body': encryptedBody,
            'hopCount': 0,
            'ttl': _defaultTtl,
          };
          _rememberMessageId(packetId);
          if (await _forwardPacketAwaited(packet) == 0) {
            _log('Nearby image part ${i + 1}/${parts.length} was not sent');
            failed = true;
            break;
          }

          sentParts++;
          outgoing = await _setImageTransferState(
            peerId: targetUserId,
            message: outgoing,
            status: attempt == 0 ? 'sending' : 'retrying',
            attempt: attempt + 1,
            countdownSeconds: 0,
            sentParts: sentParts,
          );
        }

        if (failed) {
          if (attempt == 0) {
            failed = false;
            continue;
          }
          break;
        }
        if (imageAck.isCompleted) {
          confirmed = await imageAck.future;
          break;
        }

        outgoing = await _countDownImageTransfer(
          peerId: targetUserId,
          message: outgoing,
          status: 'waiting',
          attempt: attempt + 1,
          seconds: 15,
        );
        if (imageAck.isCompleted) {
          confirmed = await imageAck.future;
          if (confirmed) break;
        } else if (attempt == 1) {
          _log('No Nearby image receipt for $messageId after retry');
        }
      }
    } finally {
      if (identical(_pendingImageAcks[messageId], imageAck)) {
        _pendingImageAcks.remove(messageId);
      }
    }

    if (!confirmed) {
      outgoing = outgoing.copyWith(
        loraSendFailed: true,
        loraTransferStatus: 'failed',
        loraRetryCountdownSeconds: 0,
      );
      await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
      _emitMessage(outgoing);
      _log('Nearby image $messageId was not confirmed by the receiver');
      return false;
    }

    outgoing = outgoing.copyWith(
      loraSendFailed: false,
      loraTransferStatus: 'delivered',
      loraRetryCountdownSeconds: 0,
    );
    await _chatStorage.updateMessage(peerId: targetUserId, message: outgoing);
    _emitMessage(outgoing);

    return true;
  }

  List<Uint8List> _splitLoraMessage(String text) {
    final Uint8List bytes = Uint8List.fromList(utf8.encode(text));
    if (bytes.isEmpty || bytes.length > LoRaCodec.maxLoraMessageBytes) {
      return const [];
    }
    const int chunkSize = LoRaCodec.maxLoraFragmentDataBytes;
    return List<Uint8List>.generate(
      (bytes.length + chunkSize - 1) ~/ chunkSize,
      (index) {
        final int start = index * chunkSize;
        final int end = (start + chunkSize).clamp(0, bytes.length);
        return Uint8List.sublistView(bytes, start, end);
      },
      growable: false,
    );
  }

  void _emitMessage(ChatMessage message) {
    if (!_messageStreamController.isClosed) {
      _messageStreamController.add(message);
    }
  }

  String _generateMessageId() {
    // Use LoRa codec's random 8-byte generator for all messages
    return LoRaCodec.generateMessageId();
  }

  bool _rememberMessageId(String messageId) {
    if (_processedMessageIds.contains(messageId)) return false;

    _processedMessageIds.add(messageId);
    if (_processedMessageIds.length > _maxCacheSize) {
      _processedMessageIds.remove(_processedMessageIds.first);
    }
    return true;
  }
}
