import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/providers/app_version_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Keep failure coverage in its own isolate: PackageInfo caches successful
  // metadata, including setMockInitialValues, and exposes no cache reset.
  test('unavailable package metadata preserves an unversioned title', () async {
    const channel = MethodChannel('dev.fluttercommunity.plus/package_info');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'metadata_unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final release = await container.read(appVersionProvider.future);

    expect(release, 'Unknown');
    expect(appWindowTitle(release), 'Stashi Wallet');
  });
}
