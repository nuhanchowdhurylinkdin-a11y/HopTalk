import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:hop_talk/core/services/storage_service.dart';
import 'package:hop_talk/core/utils/constants/colors.dart';
import 'package:hop_talk/features/guided_tour/views/guided_tour_overlay.dart';
import 'package:hop_talk/features/setup/models/user_profile.dart';
import 'package:hop_talk/routes/app_routes.dart';
import 'package:hop_talk/core/utils/bindings/controller_binder.dart';
import 'package:permission_handler/permission_handler.dart';

import 'features/chat/models/chat_message.dart';
import 'features/chat/service/chat_storage_service.dart';
import 'features/notifications/notification_settings_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await StorageService.init();
  await Hive.initFlutter();
  Hive.registerAdapter(UserProfileAdapter());
  await Hive.openBox<UserProfile>('userProfileBox');
  Hive.registerAdapter(ChatMessageAdapter());
  await Get.putAsync<ChatStorageService>(
    () => ChatStorageService().init(),
    permanent: true,
  );
  await Get.putAsync<NotificationSettingsService>(
    () => NotificationSettingsService().init(),
    permanent: true,
  );
  FlutterCryptography.enable();
  final initialRoute = await _determineInitialRoute();

  runApp(MyApp(initialRoute: initialRoute));
}

Future<String> _determineInitialRoute() async {
  final isOnboardingComplete = StorageService.isOnboardingComplete;
  final isSetupComplete = StorageService.isSetupComplete;

  if (!isOnboardingComplete) {
    return AppRoutes.onboardingScreen;
  }

  if (!isSetupComplete) {
    return AppRoutes.setupScreen;
  }

  // Check permissions
  bool bluetoothScan = await Permission.bluetoothScan.isGranted;
  bool bluetoothAdvertise = await Permission.bluetoothAdvertise.isGranted;
  bool bluetoothConnect = await Permission.bluetoothConnect.isGranted;
  bool location = await Permission.location.isGranted;

  bool arePermissionsGranted =
      bluetoothScan && bluetoothAdvertise && bluetoothConnect && location;

  if (!arePermissionsGranted) {
    return AppRoutes.permissionScreen;
  }

  return AppRoutes.homeScreen;
}

class MyApp extends StatelessWidget {
  final String initialRoute;

  const MyApp({super.key, required this.initialRoute});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'HopTalk',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme:
            ColorScheme.fromSeed(
              seedColor: AppColors.primary,
              brightness: Brightness.light,
            ).copyWith(
              primary: AppColors.primary,
              secondary: AppColors.secondary,
              surface: AppColors.background,
            ),
        fontFamily: 'Inter',
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: AppColors.neutral),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(foregroundColor: AppColors.neutral),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.neutral),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(foregroundColor: AppColors.neutral),
        ),
        popupMenuTheme: const PopupMenuThemeData(
          textStyle: TextStyle(color: AppColors.neutral),
        ),
      ),
      initialRoute: initialRoute,
      getPages: AppRoutes.routes,
      initialBinding: ControllerBinder(),
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [child ?? const SizedBox.shrink(), const GuidedTourOverlay()],
      ),
    );
  }
}
