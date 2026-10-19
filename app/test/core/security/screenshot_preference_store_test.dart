import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/app_secure_storage.dart';
import 'package:pirate_wallet/core/security/app_preference_storage.dart';
import 'package:pirate_wallet/core/security/screenshot_preference_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const store = ScreenshotPreferenceStore(
    storage: AppPreferenceStorage(isMacOS: false),
  );

  for (final saved in <String?>[null, '', 'false', 'TRUE', '1', 'invalid']) {
    test('only an explicit true value allows capture: $saved', () async {
      FlutterSecureStorage.setMockInitialValues({
        ScreenshotPreferenceStore.key: ?saved,
      });
      expect(await store.read(), isFalse);
    });
  }

  test('explicit capture permission is persisted per device', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await store.write(allowed: true);
    expect(await store.read(), isTrue);
    expect(
      await appSecureStorage.read(key: ScreenshotPreferenceStore.key),
      'true',
    );
    await store.write(allowed: false);
    expect(await store.read(), isFalse);
  });
}
