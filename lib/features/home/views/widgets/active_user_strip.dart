import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/features/chat/views/screens/chat_screen.dart';
import 'package:hop_talk/features/home/views/widgets/build_profile_image.dart';
import 'package:hop_talk/features/mesh_network/controller/mesh_network_controller.dart';
import 'package:hop_talk/features/mesh_network/models/route_entry.dart';
import 'package:hop_talk/features/setup/models/user_profile.dart';

class ActiveUserStrip extends StatelessWidget {
  const ActiveUserStrip({super.key, required this.mesh, required this.users});

  final MeshNetworkController mesh;
  final List<RouteEntry> users;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Active now',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primarySurface,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${users.length}',
                  style: const TextStyle(
                    color: AppColors.secondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 94,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: users.length,
              separatorBuilder: (context, index) => const SizedBox(width: 14),
              itemBuilder: (context, index) =>
                  _ActiveUserItem(mesh: mesh, route: users[index]),
            ),
          ),
          const Divider(height: 20),
        ],
      ),
    );
  }
}

class _ActiveUserItem extends StatelessWidget {
  const _ActiveUserItem({required this.mesh, required this.route});

  final MeshNetworkController mesh;
  final RouteEntry route;

  @override
  Widget build(BuildContext context) {
    final String peerId = route.destinationId;
    final String name = mesh.displayNameOf(peerId);

    return Semantics(
      button: true,
      label: 'Chat with $name, active now',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Get.to(
          () => ChatScreen(
            peerId: peerId,
            peerName: name,
            avatar: route.avatar,
            imageByte: route.imageByte,
          ),
        ),
        child: SizedBox(
          width: 64,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      color: AppColors.secondary,
                      shape: BoxShape.circle,
                    ),
                    child: CircleAvatar(
                      backgroundColor: Colors.white,
                      child: ClipOval(
                        child: BuildProfileImage(
                          profile: UserProfile(
                            userId: peerId,
                            name: name,
                            avatar: route.avatar,
                            imagePath: '',
                            compressedImage: route.imageByte,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        color: AppColors.secondary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.background,
                          width: 3,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
