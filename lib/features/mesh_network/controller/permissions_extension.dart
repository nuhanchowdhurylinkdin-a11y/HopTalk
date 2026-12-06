part of 'mesh_network_controller.dart';

extension MeshPermissions on MeshNetworkController {
  Future<String> _buildMeshThumbnail(String sourceBase64) async {
    if (sourceBase64.isEmpty) return '';
    if (sourceBase64.length <= _maxProfileImageChars) return sourceBase64;

    try {
      final Uint8List sourceBytes = base64Decode(sourceBase64);
      final List<List<int>> attempts = [
        [128, 45],
        [96, 35],
        [64, 30],
      ];

      for (final attempt in attempts) {
        final Uint8List result = await FlutterImageCompress.compressWithList(
          sourceBytes,
          minWidth: attempt[0],
          minHeight: attempt[0],
          quality: attempt[1],
          format: CompressFormat.jpeg,
        );
        final String encoded = base64Encode(result);
        if (encoded.length <= _maxProfileImageChars) return encoded;
      }
    } catch (e) {
      _log("Could not shrink profile image: $e");
    }
    return '';
  }

  Future<bool> checkAndRequestPermissions() async {
    await _refreshPermissionStates();

    final int sdk = await _getSdkInt();
    final List<Permission> missing = [];
    if (!bluetoothScanGranted.value) missing.add(Permission.bluetoothScan);
    if (!bluetoothAdvertiseGranted.value) {
      missing.add(Permission.bluetoothAdvertise);
    }
    if (!bluetoothConnectGranted.value) {
      missing.add(Permission.bluetoothConnect);
    }
    if (!locationGranted.value) missing.add(Permission.location);
    if (sdk >= 33 && !nearbyWifiGranted.value) {
      missing.add(Permission.nearbyWifiDevices);
    }

    if (missing.isNotEmpty) {
      await missing.request();
    }

    bool allGranted = await _refreshPermissionStates();
    if (!allGranted) {
      isPermissionsGranted.value = false;
      return false;
    }

    final loc.Location locationService = loc.Location();
    bool isGpsEnabled = await locationService.serviceEnabled();
    if (!isGpsEnabled) {
      final bool shouldEnable = await _showRadioPrompt(
        title: 'Location is off',
        message: 'Turn on Location so HopTalk can find nearby phones.',
        actionLabel: 'Turn on Location',
        icon: Icons.location_on_outlined,
      );
      if (!shouldEnable) {
        isPermissionsGranted.value = false;
        return false;
      }

      isGpsEnabled = await locationService.requestService();
      if (!isGpsEnabled) {
        isPermissionsGranted.value = false;
        return false;
      }
    }

    BluetoothAdapterState bluetoothState;
    try {
      bluetoothState = await FlutterBluePlus.adapterState.first;
    } catch (e) {
      _log('Could not read Bluetooth state: $e');
      isPermissionsGranted.value = false;
      return false;
    }
    if (bluetoothState != BluetoothAdapterState.on) {
      final bool shouldEnable = await _showRadioPrompt(
        title: 'Bluetooth is off',
        message: 'Turn on Bluetooth so HopTalk can find nearby phones.',
        actionLabel: 'Turn on Bluetooth',
        icon: Icons.bluetooth,
      );
      if (!shouldEnable) {
        isPermissionsGranted.value = false;
        return false;
      }

      try {
        await FlutterBluePlus.turnOn();
      } catch (e) {
        _log('Bluetooth was not enabled: $e');
        isPermissionsGranted.value = false;
        return false;
      }
    }

    if (!await AndroidConnectivityService.isWifiEnabled()) {
      final bool shouldOpenSettings = await _showRadioPrompt(
        title: 'Wi-Fi is off',
        message: 'Wi-Fi can help HopTalk make a faster nearby connection. You can continue with Bluetooth if you prefer.',
        actionLabel: 'Turn on Wi-Fi',
        cancelLabel: 'Continue without Wi-Fi',
        icon: Icons.wifi,
      );
      if (shouldOpenSettings) {
        final bool wifiEnabled =
            await AndroidConnectivityService.requestWifiEnabled();
        if (!wifiEnabled) {
          _log('Wi-Fi remains off; continuing with other nearby radios');
        }
      }
    }

    isPermissionsGranted.value = true;
    return true;
  }

  Future<bool> _showRadioPrompt({
    required String title,
    required String message,
    required String actionLabel,
    required IconData icon,
    String cancelLabel = 'Not now',
  }) async {
    final bool? accepted = await Get.dialog<bool>(
      AlertDialog(
        icon: Icon(icon, color: Colors.black87),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            style: TextButton.styleFrom(foregroundColor: AppColors.neutral),
            child: Text(cancelLabel),
          ),
          FilledButton(
            onPressed: () => Get.back(result: true),
            style: FilledButton.styleFrom(foregroundColor: AppColors.neutral),
            child: Text(actionLabel),
          ),
        ],
      ),
      barrierDismissible: false,
    );
    return accepted ?? false;
  }

  void _startRadioMonitor() {
    _radioMonitorTimer?.cancel();
    _radioMonitorTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkActiveRadios(),
    );
    unawaited(_checkActiveRadios());
  }

  Future<void> _checkActiveRadios() async {
    if (isClosed || !isPermissionsGranted.value || _radioMonitorBusy) return;
    _radioMonitorBusy = true;

    try {
      final bool locationOn = await loc.Location().serviceEnabled();
      final BluetoothAdapterState bluetoothState =
          await FlutterBluePlus.adapterState.first;
      final bool wifiOn = await AndroidConnectivityService.isWifiEnabled();

      if (locationOn) _radioWarningsShown.remove('location');
      if (bluetoothState == BluetoothAdapterState.on) {
        _radioWarningsShown.remove('bluetooth');
      }
      if (wifiOn) _radioWarningsShown.remove('wifi');

      final String? issue = !locationOn
          ? 'location'
          : bluetoothState != BluetoothAdapterState.on
          ? 'bluetooth'
          : !wifiOn
          ? 'wifi'
          : null;
      if (issue == null || _radioWarningsShown.contains(issue)) return;

      _radioWarningsShown.add(issue);
      final bool? turnOn = await Get.dialog<bool>(
        AlertDialog(
          icon: Icon(_radioIcon(issue), color: Colors.black87),
          title: Text(_radioTitle(issue)),
          content: Text(_radioMessage(issue)),
          actions: [
            TextButton(
              onPressed: () => Get.back(result: false),
              style: TextButton.styleFrom(foregroundColor: AppColors.neutral),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Get.back(result: true),
              style: FilledButton.styleFrom(foregroundColor: AppColors.neutral),
              child: Text(_radioAction(issue)),
            ),
          ],
        ),
        barrierDismissible: false,
      );

      if (turnOn == true) await _turnOnRadio(issue);
    } catch (e) {
      _log('Could not check nearby radio status: $e');
    } finally {
      _radioMonitorBusy = false;
    }
  }

  IconData _radioIcon(String radio) {
    switch (radio) {
      case 'location':
        return Icons.location_on_outlined;
      case 'bluetooth':
        return Icons.bluetooth;
      default:
        return Icons.wifi;
    }
  }

  String _radioTitle(String radio) {
    switch (radio) {
      case 'location':
        return 'Location was turned off';
      case 'bluetooth':
        return 'Bluetooth was turned off';
      default:
        return 'Wi-Fi was turned off';
    }
  }

  String _radioMessage(String radio) {
    switch (radio) {
      case 'location':
        return 'HopTalk needs Location enabled to find nearby phones.';
      case 'bluetooth':
        return 'HopTalk can no longer find nearby phones. Turn Bluetooth back on to reconnect.';
      default:
        return 'Wi-Fi can help nearby connections. HopTalk will keep trying with Bluetooth while Wi-Fi is off.';
    }
  }

  String _radioAction(String radio) {
    switch (radio) {
      case 'location':
        return 'Turn on Location';
      case 'bluetooth':
        return 'Turn on Bluetooth';
      default:
        return 'Open Wi-Fi settings';
    }
  }

  Future<void> _turnOnRadio(String radio) async {
    try {
      switch (radio) {
        case 'location':
          await loc.Location().requestService();
        case 'bluetooth':
          await FlutterBluePlus.turnOn();
        case 'wifi':
          await AndroidConnectivityService.requestWifiEnabled();
      }
    } catch (e) {
      _log('Could not turn on $radio: $e');
    }
  }

  Future<bool> checkPermissions() async {
    bool allGranted = await _refreshPermissionStates();
    bool isGpsEnabled = await loc.Location().serviceEnabled();
    isPermissionsGranted.value = allGranted && isGpsEnabled;
    return isPermissionsGranted.value;
  }

  Future<bool> _refreshPermissionStates() async {
    final int sdk = await _getSdkInt();
    final bool needsNewBluetooth = sdk >= 31;
    final bool needsNearbyWifi = sdk >= 33;

    bluetoothScanGranted.value =
        !needsNewBluetooth || await Permission.bluetoothScan.isGranted;
    bluetoothAdvertiseGranted.value =
        !needsNewBluetooth || await Permission.bluetoothAdvertise.isGranted;
    bluetoothConnectGranted.value =
        !needsNewBluetooth || await Permission.bluetoothConnect.isGranted;
    locationGranted.value = await Permission.location.isGranted;
    nearbyWifiGranted.value =
        !needsNearbyWifi || await Permission.nearbyWifiDevices.isGranted;

    batteryOptimizationDisabled.value =
        await Permission.ignoreBatteryOptimizations.isGranted;

    return bluetoothScanGranted.value &&
        bluetoothAdvertiseGranted.value &&
        bluetoothConnectGranted.value &&
        locationGranted.value &&
        nearbyWifiGranted.value;
  }

  Future<int> _getSdkInt() async {
    if (_sdkInt != null) return _sdkInt!;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      _sdkInt = info.version.sdkInt;
    } catch (e) {
      _sdkInt = 33;
    }
    return _sdkInt!;
  }

  Future<void> requestSinglePermission(Permission permission) async {
    final int sdk = await _getSdkInt();

    final bool isNewBluetooth =
        permission == Permission.bluetoothScan ||
        permission == Permission.bluetoothAdvertise ||
        permission == Permission.bluetoothConnect;
    final bool isNearbyWifi = permission == Permission.nearbyWifiDevices;

    if ((isNewBluetooth && sdk < 31) || (isNearbyWifi && sdk < 33)) {
      await checkPermissions();
      return;
    }

    PermissionStatus status = await permission.request();

    if (status.isPermanentlyDenied) {
      Get.dialog(
        AlertDialog(
          title: Text("Permission Required"),
          content: Text("Please enable this permission in app settings"),
          actions: [
            TextButton(onPressed: () => Get.back(), child: Text("Cancel")),
            TextButton(
              onPressed: () {
                openAppSettings();
                Get.back();
              },
              child: Text("Open Settings"),
            ),
          ],
        ),
      );
    }

    await checkPermissions();
  }

  Future<void> requestIgnoreBatteryOptimization() async {
    PermissionStatus status = await Permission.ignoreBatteryOptimizations
        .request();
    batteryOptimizationDisabled.value = status.isGranted;

    if (status.isDenied || status.isPermanentlyDenied) {
      Get.dialog(
        AlertDialog(
          title: Text("Battery Optimization"),
          content: Text(
            "For continuous mesh networking, please disable battery optimization. "
            "This keeps HopTalk running in the background to relay messages.",
          ),
          actions: [
            TextButton(onPressed: () => Get.back(), child: Text("Cancel")),
            TextButton(
              onPressed: () {
                openAppSettings();
                Get.back();
              },
              child: Text("Open Settings"),
            ),
          ],
        ),
      );
    }
  }
}
