import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/security/release_verification_service.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/verify_build_screen.dart';

import '../../support/test_font_loader.dart';

const _captureBoundaryKey = ValueKey('verify-build-capture');

class _ThemeModeTestNotifier extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.dark;
}

const _buildInfo = <String, String>{
  'version': '1.2.1',
  'gitCommit': '0123456789abcdef0123456789abcdef01234567',
  'buildDate': '2026-09-05T12:00:00Z',
  'rustVersion': '1.90.0',
};

const _verifiedResult = ReleaseVerificationResult(
  status: ReleaseVerificationStatus.match,
  reason: ReleaseVerificationReason.none,
  releaseTag: 'v1.2.1',
  releaseUrl: 'https://github.com/PirateNetwork/Pirate-Unified-Light-Wallet/releases/tag/v1.2.1',
  signatureAssetName: 'signatures-v1.2.1.zip',
  checksumAssetName: 'build-payloads-v1.2.1.txt',
  localArtifactPath: r'C:\Program Files\Stashi Wallet\Stashi Wallet.exe',
  localArtifactName: 'Stashi Wallet.exe',
  localHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  expectedHash:
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  matchedChecksumName: 'Stashi Wallet.exe',
);

const _verifiedAndroidResult = ReleaseVerificationResult(
  status: ReleaseVerificationStatus.match,
  reason: ReleaseVerificationReason.none,
  releaseTag: 'v1.2.1',
  releaseUrl: 'https://github.com/PirateNetwork/Pirate-Unified-Light-Wallet/releases/tag/v1.2.1',
  signatureAssetName: 'signatures-v1.2.1.zip',
  checksumAssetName: 'sha256sum-v1.2.1.txt',
  localArtifactPath: '/data/app/com.pirate.wallet/base.apk',
  localArtifactName: 'base.apk',
  localHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  expectedHash:
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  matchedChecksumName: 'Stashi-Wallet-android-V8.apk',
);

const _unavailableResult = ReleaseVerificationResult(
  status: ReleaseVerificationStatus.unavailable,
  reason: ReleaseVerificationReason.downloadFailed,
  releaseTag: 'v1.2.1',
  releaseUrl: 'https://github.com/PirateNetwork/Pirate-Unified-Light-Wallet/releases/tag/v1.2.1',
  signatureAssetName: 'signatures-v1.2.1.zip',
  localArtifactPath:
      '/Applications/Stashi Wallet.app/Contents/MacOS/Stashi Wallet',
  localArtifactName: 'Stashi Wallet',
  localHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
);

Future<void> _pumpScreen(
  WidgetTester tester,
  Size size, {
  ReleaseVerificationResult result = _verifiedResult,
  String targetTriple = 'x86_64-pc-windows-msvc',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appThemeModeProvider.overrideWith(_ThemeModeTestNotifier.new),
        allowGithubApisProvider.overrideWithValue(true),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: PTheme.dark(),
        home: RepaintBoundary(
          key: _captureBoundaryKey,
          child: VerifyBuildScreen(
            buildInfoLoader: () async => {
              ..._buildInfo,
              'targetTriple': targetTriple,
            },
            releaseVerifier: (_, _) async => result,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _captureIfRequested(WidgetTester tester, String filename) async {
  final outputDirectory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  if (outputDirectory == null || outputDirectory.isEmpty) return;

  final path = '$outputDirectory${Platform.pathSeparator}$filename';
  await expectLater(
    find.byKey(_captureBoundaryKey),
    matchesGoldenFile(Uri.file(path)),
  );
}

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont('Sora', 'assets/fonts/Sora/Sora.ttf');
    await loadTestFont(
      'monospace',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );

    final materialIconsPath =
        Platform.environment['PIRATE_MATERIAL_ICONS_FONT'];
    if (materialIconsPath != null && File(materialIconsPath).existsSync()) {
      await loadTestFont('MaterialIcons', materialIconsPath);
    }
  });

  testWidgets('stacks release and build details at phone width', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      const Size(360, 900),
      result: _verifiedAndroidResult,
      targetTriple: 'aarch64-linux-android',
    );

    final verification = tester.getTopLeft(
      find.text('Official Release Verification'),
    );
    final buildInfo = tester.getTopLeft(find.text('Build Information'));
    expect(buildInfo.dy, greaterThan(verification.dy));
    expect(find.text('Verify now'), findsOneWidget);
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.text('base.apk'), findsOneWidget);
    expect(find.text('Local SHA256'), findsNothing);
    expect(tester.takeException(), isNull);
    await _captureIfRequested(tester, 'verify-build-phone.png');
  });

  testWidgets('uses a balanced two-column desktop layout', (tester) async {
    await _pumpScreen(tester, const Size(1280, 900));

    final verification = tester.getTopLeft(
      find.text('Official Release Verification'),
    );
    final buildInfo = tester.getTopLeft(find.text('Build Information'));
    expect((buildInfo.dy - verification.dy).abs(), lessThan(2));
    expect(buildInfo.dx, greaterThan(verification.dx));
    expect(tester.takeException(), isNull);
    await _captureIfRequested(tester, 'verify-build-desktop.png');
  });

  testWidgets(
    'status remains below a readable heading at 320px and 160% text',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpScreen(
        tester,
        const Size(320, 700),
        result: _unavailableResult,
      );

      final heading = find.text('Official Release Verification');
      final status = find.text('Check unavailable');
      await tester.ensureVisible(status);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(heading).dy,
        lessThan(tester.getTopLeft(status).dy),
      );
      expect(tester.takeException(), isNull);
      await _captureIfRequested(tester, 'verify-build-narrow-status.png');
    },
  );

  testWidgets('does not present a network failure as a failed build', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      const Size(1280, 900),
      result: _unavailableResult,
      targetTriple: 'aarch64-apple-darwin',
    );

    expect(find.text('Check unavailable'), findsOneWidget);
    expect(find.text('Error'), findsNothing);
    expect(find.text('Stashi Wallet'), findsOneWidget);
    expect(find.textContaining('does not mean the app failed'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _captureIfRequested(tester, 'verify-build-unavailable-desktop.png');
  });

  testWidgets('reveals signed manifest details on demand', (tester) async {
    await _pumpScreen(tester, const Size(390, 1100));

    await tester.scrollUntilVisible(
      find.text('Technical details'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();

    expect(find.text('Local SHA256'), findsOneWidget);
    expect(find.text('Signature Asset'), findsOneWidget);
    expect(find.text('signatures-v1.2.1.zip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps signature failures unverified with a copyable local hash',
    (tester) async {
      await _pumpScreen(
        tester,
        const Size(1280, 1200),
        result: ReleaseVerificationResult(
          status: ReleaseVerificationStatus.mismatch,
          reason: ReleaseVerificationReason.signatureInvalid,
          releaseTag: _verifiedResult.releaseTag,
          releaseUrl: _verifiedResult.releaseUrl,
          signatureAssetName: _verifiedResult.signatureAssetName,
          checksumAssetName: _verifiedResult.checksumAssetName,
          localArtifactPath: _verifiedResult.localArtifactPath,
          localArtifactName: _verifiedResult.localArtifactName,
          localHash: _verifiedResult.localHash,
        ),
      );

      expect(find.text('Mismatch'), findsOneWidget);
      expect(find.text('Copy Local Hash'), findsOneWidget);
      expect(find.text('Open Official Releases'), findsOneWidget);
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      expect(find.text('Local SHA256'), findsOneWidget);
      expect(find.text('Expected SHA256'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
