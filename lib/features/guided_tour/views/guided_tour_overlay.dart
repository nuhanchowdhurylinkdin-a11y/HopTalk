import 'package:flutter/material.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/features/guided_tour/guided_tour_anchors.dart';
import 'package:hop_talk/features/guided_tour/guided_tour_manager.dart';

class GuidedTourOverlay extends StatelessWidget {
  const GuidedTourOverlay({super.key});

  static const Map<GuidedTourStep, _TourContent> _content = {
    GuidedTourStep.mesh: _TourContent(
      title: 'Find nearby people',
      message: 'HopTalk looks for nearby phones. Tap Next to see the live discovery screen.',
      icon: Icons.radar,
    ),
    GuidedTourStep.nearby: _TourContent(
      title: 'Connect nearby',
      message: 'Keep this screen open while it searches. Tap a nearby device, choose Connect, then open that person from Chats to start messaging.',
      icon: Icons.people_alt_outlined,
    ),
    GuidedTourStep.chats: _TourContent(
      title: 'Send a message',
      message: 'To start a first chat, save the person as a QR contact. In the LoRa tab, tap the chat icon beside their name. Type your message and tap Send. Ongoing conversations appear in Chats.',
      icon: Icons.chat_bubble_outline,
    ),
    GuidedTourStep.qrEntry: _TourContent(
      title: 'Add a trusted contact',
      message: 'Use this QR button to show your contact code or scan someone else’s. Review the details before adding a contact.',
      icon: Icons.qr_code_2,
    ),
    GuidedTourStep.qrScreen: _TourContent(
      title: 'Share or scan a QR',
      message: 'My QR lets another person scan your contact. Choose Scan to read their code and confirm before saving it.',
      icon: Icons.qr_code_scanner,
    ),
    GuidedTourStep.lora: _TourContent(
      title: 'Use a LoRa gateway',
      message: 'The LoRa tab shows ESP32 gateway status, firmware setup, and saved gateway contacts. This part needs compatible gateway hardware.',
      icon: Icons.cell_tower,
    ),
    GuidedTourStep.profile: _TourContent(
      title: 'Make your profile yours',
      message: 'Open your profile to change your display name or picture. People nearby use this profile to recognize you.',
      icon: Icons.person_outline,
    ),
  };

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GuidedTourStep?>(
      valueListenable: GuidedTourManager.instance.step,
      builder: (BuildContext context, GuidedTourStep? step, Widget? child) {
        if (step == null) return const SizedBox.shrink();
        final _TourContent content = _content[step]!;
        final GlobalKey targetKey = _targetFor(step);
        final Rect? target = _targetRect(targetKey, context);
        final int index = GuidedTourStep.values.indexOf(step) + 1;
        final int total = GuidedTourStep.values.length;

        return Positioned.fill(
          child: Material(
            color: Colors.transparent,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: CustomPaint(
                      painter: _TourScrimPainter(target),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                if (target != null)
                  Positioned.fromRect(
                    rect: target.inflate(7),
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: AppColors.primary,
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: 0.42),
                              blurRadius: 20,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 12,
                  child: SafeArea(
                    top: false,
                    child: _TourCard(
                      content: content,
                      step: index,
                      total: total,
                      onSkip: GuidedTourManager.instance.skip,
                      onNext: GuidedTourManager.instance.next,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  GlobalKey _targetFor(GuidedTourStep step) {
    return switch (step) {
      GuidedTourStep.mesh => GuidedTourAnchors.meshStatus,
      GuidedTourStep.nearby => GuidedTourAnchors.nearbySearch,
      GuidedTourStep.chats => GuidedTourAnchors.chatsTab,
      GuidedTourStep.qrEntry => GuidedTourAnchors.qrButton,
      GuidedTourStep.qrScreen => GuidedTourAnchors.qrTabs,
      GuidedTourStep.lora => GuidedTourAnchors.loraGatewayCard,
      GuidedTourStep.profile => GuidedTourAnchors.profileButton,
    };
  }

  Rect? _targetRect(GlobalKey key, BuildContext context) {
    final BuildContext? targetContext = key.currentContext;
    final RenderObject? targetObject = targetContext?.findRenderObject();
    final RenderObject? overlayObject = context.findRenderObject();
    if (targetObject is! RenderBox ||
        !targetObject.hasSize ||
        overlayObject is! RenderBox ||
        !overlayObject.hasSize) {
      return null;
    }
    final Offset topLeft = overlayObject.globalToLocal(
      targetObject.localToGlobal(Offset.zero),
    );
    return topLeft & targetObject.size;
  }
}

class _TourCard extends StatelessWidget {
  const _TourCard({
    required this.content,
    required this.step,
    required this.total,
    required this.onSkip,
    required this.onNext,
  });

  final _TourContent content;
  final int step;
  final int total;
  final VoidCallback onSkip;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final bool isLast = step == total;
    return Material(
      color: AppColors.primarySurface,
      elevation: 16,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(content.icon, color: AppColors.secondary),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'A quick tour',
                    style: TextStyle(
                      color: Color(0xFF767964),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '$step of $total',
                  style: const TextStyle(
                    color: Color(0xFF767964),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              content.title,
              style: const TextStyle(
                color: AppColors.neutral,
                fontSize: 21,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              content.message,
              style: const TextStyle(
                color: Color(0xFF454836),
                height: 1.45,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LinearProgressIndicator(
                value: step / total,
                minHeight: 4,
                backgroundColor: Colors.white,
                color: AppColors.secondary,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                TextButton(
                  onPressed: onSkip,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF454836),
                  ),
                  child: const Text('Skip tour'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: onNext,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.neutral,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                  ),
                  icon: Icon(isLast ? Icons.check : Icons.arrow_forward),
                  label: Text(isLast ? 'Done' : 'Next'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TourContent {
  const _TourContent({
    required this.title,
    required this.message,
    required this.icon,
  });

  final String title;
  final String message;
  final IconData icon;
}

class _TourScrimPainter extends CustomPainter {
  const _TourScrimPainter(this.target);

  final Rect? target;

  @override
  void paint(Canvas canvas, Size size) {
    final Path scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    if (target != null) {
      scrim.addRRect(
        RRect.fromRectAndRadius(target!.inflate(7), const Radius.circular(18)),
      );
    }
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.72),
    );
  }

  @override
  bool shouldRepaint(_TourScrimPainter oldDelegate) =>
      oldDelegate.target != target;
}
