import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/desktop/desktop_update_dialog.dart';
import 'package:pirate_wallet/core/desktop/desktop_update_prompt_host.dart';
import 'package:pirate_wallet/core/services/desktop_update_service.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';

import 'support/test_font_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    final icons = Platform.environment['PIRATE_MATERIAL_ICONS_FONT'];
    if (icons != null) await loadTestFont('MaterialIcons', icons);
  });
  testWidgets(
    'update prompt works above Navigator and Later does not skip release',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1120, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final navigator = GlobalKey<NavigatorState>();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [allowDesktopUpdateApisProvider.overrideWithValue(true)],
          child: MaterialApp(
            navigatorKey: navigator,
            theme: PTheme.dark(),
            debugShowCheckedModeBanner: false,
            builder: (context, child) => RepaintBoundary(
              key: boundary,
              child: DesktopUpdatePromptHost(
                navigatorKey: navigator,
                closeForUpdate: () async {},
                child: child!,
                checkForUpdate: () async => DesktopUpdateCandidate(
                  currentVersion: '1.2.0',
                  release: DesktopReleaseInfo(
                    tagName: 'v1.2.1',
                    name: 'Stashi Wallet',
                    releaseUrl: '',
                    publishedAt: DateTime(2026),
                    isDraft: false,
                    isPrerelease: false,
                    assets: [],
                  ),
                  asset: const DesktopReleaseAsset(
                    name: 'installer.exe',
                    downloadUrl: '',
                  ),
                  assetKind: DesktopUpdateAssetKind.windowsInstaller,
                ),
              ),
            ),
            home: const Scaffold(body: Center(child: Text('Stashi Wallet'))),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 26));
      await tester.pumpAndSettle();
      expect(find.text('A new Stashi Wallet is ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final dir = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
      if (dir != null) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$dir/02-update.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      expect(find.text('A new Stashi Wallet is ready'), findsOneWidget);
      await tester.tap(find.text('Skip this version'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      expect(find.text('A new Stashi Wallet is ready'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an update shows progress and lets the user retry a failure', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    final boundary = GlobalKey();
    final attempts = <Completer<DesktopUpdateLaunchResult>>[];
    var closeRequests = 0;
    late ValueChanged<DesktopUpdateStage> report;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [allowDesktopUpdateApisProvider.overrideWithValue(true)],
        child: MaterialApp(
          navigatorKey: navigator,
          theme: PTheme.dark(),
          debugShowCheckedModeBanner: false,
          builder: (context, child) => RepaintBoundary(
            key: boundary,
            child: DesktopUpdatePromptHost(
              navigatorKey: navigator,
              closeForUpdate: () async => closeRequests++,
              checkForUpdate: () async => DesktopUpdateCandidate(
                currentVersion: '1.2.8',
                release: DesktopReleaseInfo(
                  tagName: 'v1.2.9',
                  name: 'Stashi Wallet',
                  releaseUrl: '',
                  publishedAt: DateTime(2026),
                  isDraft: false,
                  isPrerelease: false,
                  assets: [],
                ),
                asset: const DesktopReleaseAsset(
                  name: 'Stashi-Wallet-amd64.deb',
                  downloadUrl: '',
                ),
                assetKind: DesktopUpdateAssetKind.linuxDeb,
              ),
              launchUpdate: (_, {onStage}) {
                report = onStage!;
                final attempt = Completer<DesktopUpdateLaunchResult>();
                attempts.add(attempt);
                return attempt.future;
              },
              child: child!,
            ),
          ),
          home: const Scaffold(body: Center(child: Text('Stashi Wallet'))),
        ),
      ),
    );
    Future<void> capture(String name) async {
      final dir = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
      if (dir == null) return;
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.pump(const Duration(seconds: 26));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download update'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Downloading update...'), findsOneWidget);
    await capture('updater-downloading');
    report(DesktopUpdateStage.verifying);
    await tester.pump();
    expect(find.text('Verifying update signature...'), findsOneWidget);
    attempts.single.completeError(StateError('private details'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not verify the update signature or checksum.'),
      findsOneWidget,
    );
    expect(find.textContaining('private details'), findsNothing);
    expect(find.text('Open Official Releases'), findsOneWidget);
    await capture('updater-verification-failure');
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(attempts, hasLength(2));
    attempts.last.completeError(TimeoutException('HTTP download timed out'));
    await tester.pumpAndSettle();
    expect(find.text('Could not download the update.'), findsOneWidget);
    await capture('updater-download-failure');
    expect(closeRequests, 0);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    report(DesktopUpdateStage.installing);
    await tester.pump();
    expect(find.text('Installing update...'), findsOneWidget);
    attempts.last.completeError(StateError('package manager exited'));
    await tester.pumpAndSettle();
    expect(
      find.text('The package manager did not install the update.'),
      findsOneWidget,
    );
    expect(closeRequests, 0);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    report(DesktopUpdateStage.installing);
    await tester.pump();
    expect(closeRequests, 0);
    attempts.last.complete(DesktopUpdateLaunchResult.packageInstalled);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Update installed. Reopen Stashi Wallet to use the new version.',
      ),
      findsOneWidget,
    );
    expect(closeRequests, 0);
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(closeRequests, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a manual release only offers the official release page', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DesktopUpdateDialog(
            currentVersion: '1.2.7',
            newVersion: 'v1.2.8',
            canInstallAutomatically: false,
          ),
        ),
      ),
    );
    expect(find.text('Open Official Releases'), findsOneWidget);
    expect(find.text('Download update'), findsNothing);
  });
}
