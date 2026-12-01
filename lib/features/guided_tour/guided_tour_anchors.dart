import 'package:flutter/material.dart';

class GuidedTourAnchors {
  GuidedTourAnchors._();

  static final GlobalKey meshStatus = GlobalKey(debugLabel: 'tour-mesh-status');
  static final GlobalKey nearbySearch = GlobalKey(
    debugLabel: 'tour-nearby-search',
  );
  static final GlobalKey chatsTab = GlobalKey(debugLabel: 'tour-chats-tab');
  static final GlobalKey qrButton = GlobalKey(debugLabel: 'tour-qr-button');
  static final GlobalKey qrTabs = GlobalKey(debugLabel: 'tour-qr-tabs');
  static final GlobalKey loraTab = GlobalKey(debugLabel: 'tour-lora-tab');
  static final GlobalKey loraGatewayCard = GlobalKey(
    debugLabel: 'tour-lora-gateway-card',
  );
  static final GlobalKey profileButton = GlobalKey(
    debugLabel: 'tour-profile-button',
  );
}
