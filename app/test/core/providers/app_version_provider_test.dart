import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pirate_wallet/core/providers/app_version_provider.dart';
import 'package:pirate_wallet/features/settings/settings_screen.dart'
    as settings;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final version in ['1.2.6', '1.2.7']) {
    test(
      'package release $version drives the provider and window title',
      () async {
        PackageInfo.setMockInitialValues(
          appName: 'Stashi Wallet',
          packageName: 'com.stashi.wallet',
          version: version,
          buildNumber: '9876',
          buildSignature: '',
        );
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final release = await container.read(appVersionProvider.future);

        expect(release, 'v$version');
        expect(appWindowTitle(release), 'Stashi Wallet v$version');
        expect(appWindowTitle(release), isNot(contains('9876')));
        expect(settings.appVersionProvider, same(appVersionProvider));
      },
    );
  }

  test('blank package version keeps the window title usable', () async {
    PackageInfo.setMockInitialValues(
      appName: 'Stashi Wallet',
      packageName: 'com.stashi.wallet',
      version: '  ',
      buildNumber: '9876',
      buildSignature: '',
    );

    final release = await readAppVersion();

    expect(release, 'Unknown');
    expect(appWindowTitle(release), 'Stashi Wallet');
  });

  test('missing or unresolved version uses the unversioned title', () {
    for (final version in <String?>[null, '', '  ', 'Unknown', ' Unknown ']) {
      expect(appWindowTitle(version), 'Stashi Wallet', reason: '$version');
    }
    expect(appWindowTitle(' v1.2.7 '), 'Stashi Wallet v1.2.7');
  });
}
