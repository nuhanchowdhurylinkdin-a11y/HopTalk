import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  static SharedPreferences? _preferences;

  static const String _onboardingCompleteKey = 'onboardingComplete';
  static const String _setupCompleteKey = "setup";
  static const String _guidedTourSeenKey = 'guidedTourSeen';
  static const String _imageCompressionLimitKbKey = 'imageCompressionLimitKb';
  static const String _voiceNoteBitrateKbpsKey = 'voiceNoteBitrateKbps';
  static const int defaultImageCompressionLimitKb = 2;
  static const int defaultVoiceNoteBitrateKbps = 12;

  static Future<void> init() async {
    _preferences = await SharedPreferences.getInstance();
  }

  static bool get isOnboardingComplete =>
      _preferences?.getBool(_onboardingCompleteKey) ?? false;

  static Future<void> setOnboardingComplete(bool value) async {
    await _preferences?.setBool(_onboardingCompleteKey, value);
  }

  static bool get isSetupComplete =>
      _preferences?.getBool(_setupCompleteKey) ?? false;

  static Future<void> setSetupComplete(bool value) async {
    await _preferences?.setBool(_setupCompleteKey, value);
  }

  static bool get hasSeenGuidedTour =>
      _preferences?.getBool(_guidedTourSeenKey) ?? false;

  static Future<void> setGuidedTourSeen(bool value) async {
    await _preferences?.setBool(_guidedTourSeenKey, value);
  }

  static int get imageCompressionLimitKb =>
      _preferences?.getInt(_imageCompressionLimitKbKey) ??
      defaultImageCompressionLimitKb;

  static Future<void> setImageCompressionLimitKb(int value) async {
    await _preferences?.setInt(_imageCompressionLimitKbKey, value);
  }

  static int get voiceNoteBitrateKbps =>
      _preferences?.getInt(_voiceNoteBitrateKbpsKey) ??
      defaultVoiceNoteBitrateKbps;

  static Future<void> setVoiceNoteBitrateKbps(int value) async {
    await _preferences?.setInt(_voiceNoteBitrateKbpsKey, value);
  }
}
