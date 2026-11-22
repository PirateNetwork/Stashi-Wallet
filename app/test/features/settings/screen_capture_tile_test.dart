import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/security/screenshot_preference_store.dart';
import 'package:pirate_wallet/core/security/screenshot_protection.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/settings/widgets/screen_capture_tile.dart';

import '../../support/test_font_loader.dart';

class _Store extends ScreenshotPreferenceStore {
  bool allowed = false;
  bool failWrite = false;
  Completer<void>? pendingWrite;
  final writes = <bool>[];

  @override
  Future<bool> read() async => allowed;

  @override
  Future<void> write({required bool allowed}) async {
    writes.add(allowed);
    if (pendingWrite != null) await pendingWrite!.future;
    if (failWrite) throw StateError('Local preference failure');
    this.allowed = allowed;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.pirate.wallet/security');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Store store;

  setUpAll(() => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));
  setUp(() async {
    store = _Store();
    await ScreenshotProtection.resetForTesting(store: store);
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await ScreenshotProtection.initialize();
    // Drain the service queue before entering the widget test's fake clock.
    await ScreenshotProtection.disable();
  });
  tearDown(() async {
    await ScreenshotProtection.resetForTesting();
    messenger.setMockMethodCallHandler(channel, null);
    AppColors.syncWithTheme(Brightness.dark);
  });

  Future<void> settle(WidgetTester tester) async {
    // The application service serializes platform work outside the fake clock.
    // Let real microtasks finish before checking the resulting widget frame.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.runAsync(() => tester.tap(finder));
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    bool light = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    AppColors.syncWithTheme(light ? Brightness.light : Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: light ? PTheme.light() : PTheme.dark(),
        builder: (context, child) =>
            RepaintBoundary(key: const Key('capture-settings'), child: child),
        home: Scaffold(
          body: ListView(
            children: const [
              Padding(padding: EdgeInsets.all(24), child: Text('Security')),
              ScreenCaptureTile(),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'capture permission is off by default and cancellation saves nothing',
    (tester) async {
      await pump(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tap(tester, find.text('Allow screenshots and recordings'));
      await tester.pumpAndSettle();
      expect(find.text('Allow screen capture?'), findsOneWidget);
      expect(find.textContaining('private keys and balances'), findsOneWidget);
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(store.writes, isEmpty);
      await tap(tester, find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(store.writes, isEmpty);
    },
  );

  testWidgets(
    'explicit confirmation allows capture and turning off restores protection',
    (tester) async {
      await tester.runAsync(ScreenshotProtection.enable);
      await pump(tester);
      expect(ScreenshotProtection.isProtected, isTrue);
      await tap(tester, find.byType(Switch));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Allow capture'));
      await settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(find.text('Protection off on this device'), findsOneWidget);
      expect(ScreenshotProtection.isProtected, isFalse);
      expect(store.allowed, isTrue);
      await tap(tester, find.byType(Switch));
      await settle(tester);
      expect(find.text('Allow screen capture?'), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(ScreenshotProtection.isProtected, isTrue);
      expect(store.writes, [true, false]);
      await tester.runAsync(ScreenshotProtection.disable);
    },
  );

  testWidgets(
    'a failed preference write leaves protection on with a safe error',
    (tester) async {
      await pump(tester);
      store.failWrite = true;
      await tap(tester, find.byType(Switch));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Allow capture'));
      await settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(
        find.text(
          'Could not update screen capture settings. Please try again.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('StateError'), findsNothing);
    },
  );

  testWidgets('pending writes disable repeated activation', (tester) async {
    await pump(tester);
    store.pendingWrite = Completer<void>();
    await tap(tester, find.byType(Switch));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Allow capture'));
    await settle(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    expect(store.writes, [true]);
    store.pendingWrite!.complete();
    await settle(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
  });

  for (final light in [false, true]) {
    for (final size in [
      const Size(1280, 900),
      const Size(390, 844),
      const Size(320, 640),
    ]) {
      testWidgets('capture consent fits $size light=$light', (tester) async {
        await pump(
          tester,
          size: size,
          light: light,
          textScale: size.width == 320 ? 1.6 : 1,
        );
        await tap(tester, find.byType(Switch));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Allow capture'));
        expect(tester.takeException(), isNull);
        final directory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
        if (directory != null) {
          await expectLater(
            find.byKey(const Key('capture-settings')),
            matchesGoldenFile(
              Uri.file(
                '$directory/capture-consent-${size.width.toInt()}-${light ? 'light' : 'dark'}.png',
              ),
            ),
          );
        }
        await tap(tester, find.text('Cancel'));
        await tester.pumpAndSettle();
      });
    }
  }
}
