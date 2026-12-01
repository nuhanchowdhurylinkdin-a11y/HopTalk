import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/core/utils/helpers/screen_utils.dart';
import 'package:hop_talk/features/guided_tour/guided_tour_anchors.dart';
import 'package:hop_talk/features/guided_tour/guided_tour_manager.dart';
import 'package:hop_talk/features/home/controller/home_controller.dart';
import 'package:hop_talk/features/home/views/widgets/build_profile_image.dart';
import 'package:hop_talk/features/home/views/widgets/lora_tab.dart';
import 'package:hop_talk/features/home/views/widgets/mesh_status.dart';
import 'package:hop_talk/features/mesh_network/controller/mesh_network_controller.dart';
import 'package:hop_talk/features/qr/views/qr_screen.dart';
import 'package:hop_talk/routes/app_routes.dart';

import '../widgets/conversation_tile.dart';

class HomeScreen extends GetView<HomeController> {
  HomeScreen({super.key}) {
    Get.put(MeshNetworkController(), permanent: true);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        GuidedTourManager.instance.startIfNeeded();
      }
    });
    final screen = ScreenUtils.of(context);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: Row(
            children: [
              Flexible(
                child: Text(
                  'HopTalk',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: screen.isSmallPhone ? 17 : 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              SizedBox(width: screen.isSmallPhone ? 6 : 12),
              Obx(() {
                final meshController = controller.meshController;
                if (meshController == null) {
                  return const SizedBox.shrink();
                }

                final isActive =
                    meshController.isAdvertising.value ||
                    meshController.isDiscovering.value;
                final connected = controller.getConnectedDevicesCount();
                final statusText = screen.isSmallPhone
                    ? isActive
                          ? '$connected'
                          : 'Offline'
                    : isActive
                    ? 'C: $connected'
                    : 'Mesh Inactive';

                return GestureDetector(
                  onTap: () => Get.toNamed(
                    AppRoutes.nearbyDevicesScreen,
                    arguments: isActive,
                  ),
                  child: MeshStatus(
                    key: GuidedTourAnchors.meshStatus,
                    dotColor: isActive
                        ? AppColors.secondary
                        : const Color(0xFF767964),
                    backgroundColor: isActive
                        ? AppColors.primarySurface
                        : AppColors.backgroundSecondary,
                    text: statusText,
                  ),
                );
              }),
            ],
          ),
          actions: [
            IconButton(
              key: GuidedTourAnchors.qrButton,
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: 'Exchange QR contact',
              color: AppColors.secondary,
              onPressed: () => Get.to(() => const QrScreen()),
            ),
            Obx(() {
              return GestureDetector(
                key: GuidedTourAnchors.profileButton,
                onTap: () => Get.toNamed(AppRoutes.meScreen),
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: CircleAvatar(
                    radius: screen.isSmallPhone ? 18 : 20,
                    backgroundColor: AppColors.primarySurface,
                    child: ClipOval(
                      child: BuildProfileImage(
                        profile: controller.userProfileData.value,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
          bottom: TabBar(
            labelColor: AppColors.neutral,
            unselectedLabelColor: Color(0xFF767964),
            indicatorColor: AppColors.primary,
            indicatorSize: TabBarIndicatorSize.label,
            indicatorWeight: 3,
            tabs: [
              Tab(key: GuidedTourAnchors.chatsTab, text: "Chats"),
              Tab(key: GuidedTourAnchors.loraTab, text: "LoRa"),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _ChatsTab(controller: controller),
            const LoraTab(),
          ],
        ),
      ),
    );
  }
}

class _ChatsTab extends StatelessWidget {
  const _ChatsTab({required this.controller});

  final HomeController controller;

  @override
  Widget build(BuildContext context) {
    return GetBuilder<MeshNetworkController>(
      builder: (mesh) {
        return Obx(() {
          final conversations = controller.conversations;

          if (conversations.isEmpty) {
            return Center(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: ScreenUtils.of(context).horizontalPadding,
                ),
                child: const Text(
                  'No chats yet. Nearby people will appear here.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          final screen = ScreenUtils.of(context);

          return Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              Obx(() {
                final meshController = controller.meshController;
                if (meshController == null) {
                  return const SizedBox.shrink();
                }

                final isActive =
                    meshController.isAdvertising.value ||
                    meshController.isDiscovering.value;
                final discovered = controller.getDiscoveredDevicesCount();

                return Container(
                  constraints: const BoxConstraints(minHeight: 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  width: double.maxFinite,
                  decoration: BoxDecoration(
                    color: AppColors.primarySurface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    isActive
                        ? "Mesh. $discovered Nearby Gateway"
                        : "No Device Found",
                    style: TextStyle(
                      fontSize: screen.isSmallPhone ? 12 : 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ).paddingSymmetric(horizontal: screen.horizontalPadding);
              }),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: ListView.separated(
                      itemCount: conversations.length,
                      separatorBuilder: (context, index) =>
                          const Divider(height: 1),
                      itemBuilder: (context, index) => ConversationTile(
                        conversation: conversations[index],
                        mesh: mesh,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        });
      },
    );
  }
}
