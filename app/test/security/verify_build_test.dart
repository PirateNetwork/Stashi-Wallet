import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/verify_build_screen.dart';

class _BuildApi extends Fake implements RustLibApi {
  @override
  Future<BuildInfo> crateApiGetBuildInfo() async => const BuildInfo(
    version: '0.3.9',
    gitCommit: '0123456789abcdef0123456789abcdef01234567',
    buildDate: '2026-11-30T02:00:00Z',
    rustVersion: '1.92.0',
    targetTriple: 'x86_64-pc-windows-msvc',
  );
}

void main() {
  testWidgets('displays installed version and native build details offline', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Stashi Wallet',
      packageName: 'com.pirate.wallet',
      version: '1.2.7',
      buildNumber: '10207',
      buildSignature: '',
    );
    RustLib.initMock(api: _BuildApi());
    addTearDown(RustLib.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [allowGithubApisProvider.overrideWithValue(false)],
        child: const MaterialApp(home: VerifyBuildScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Official Release Verification'), findsOneWidget);
    expect(find.text('Build Information'), findsOneWidget);
    expect(find.text('1.2.7'), findsOneWidget);
    expect(find.text('x86_64-pc-windows-msvc'), findsOneWidget);
    expect(find.text('0.3.9'), findsNothing);
    expect(
      find.textContaining('Outbound GitHub checks are disabled'),
      findsOneWidget,
    );
  });
}
