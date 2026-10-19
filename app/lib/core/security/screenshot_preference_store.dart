import 'app_preference_storage.dart';

/// A device-local preference, not a permission to unlock or export a wallet.
class ScreenshotPreferenceStore {
  const ScreenshotPreferenceStore({this.storage = appPreferenceStorage});

  final AppPreferenceStorage storage;

  static const key = 'ui_capture_allowed_v1';

  Future<bool> read() async => await storage.read(key: key) == 'true';

  Future<void> write({required bool allowed}) =>
      storage.write(key: key, value: allowed ? 'true' : 'false');
}
