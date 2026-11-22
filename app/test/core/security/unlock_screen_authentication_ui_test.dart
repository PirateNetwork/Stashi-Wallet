import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/security/app_authentication_session.dart';
import 'package:pirate_wallet/design/deep_space_theme.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/unlock/unlock_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

class _EnabledBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => true;
}

class _DisabledBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> readPersistedValue() async => false;
}

void main() {
  setUpAll(() => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));
  for (final size in [const Size(1280, 900), const Size(390, 844)]) {
    testWidgets(
      'native authentication uses inline feedback without a dark backdrop at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final prompt = Completer<bool>();
        var prompts = 0;
        var unlockCalls = 0;
        _mockStorage(tester, marker: 'c2VhbGVk');
        const biometrics = MethodChannel('plugins.flutter.io/local_auth');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          biometrics,
          (call) async {
            if (call.method == 'authenticate') {
              prompts++;
              return prompt.future;
            }
            return false;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            biometrics,
            null,
          ),
        );

        final container = ProviderContainer(
          overrides: [
            biometricsEnabledProvider.overrideWith(_EnabledBiometrics.new),
            unlockAppProvider.overrideWithValue((_, {sessionGeneration}) async {
              unlockCalls++;
            }),
          ],
        );
        addTearDown(container.dispose);
        final session = container.read(appUnlockedProvider.notifier);
        session.foreground = false;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: PTheme.dark(),
              home: const RepaintBoundary(
                key: Key('unlock-authentication-capture'),
                child: UnlockScreen(),
              ),
            ),
          ),
        );
        await tester.pump();

        final fieldFinder = find.byType(TextField);
        final beforePrompt = tester.widget<TextField>(fieldFinder);
        await tester.enterText(fieldFinder, 'temporary local test passphrase');
        expect(beforePrompt.onSubmitted, isNotNull);
        session.foreground = true;
        await tester.pump();
        await tester.pump();

        expect(prompts, 1);
        expect(find.text('Authenticating...'), findsOneWidget);
        final button = tester.widget<PButton>(find.byType(PButton));
        expect(button.loading, isTrue);
        expect(button.onPressed, isNull);
        final pendingField = tester.widget<TextField>(fieldFinder);
        expect(pendingField.enabled, isFalse);
        expect(pendingField.onSubmitted, isNull);
        expect(pendingField.focusNode!.hasFocus, isFalse);
        expect(
          tester
              .widget<IconButton>(
                find.ancestor(
                  of: findMaterialTooltip('Show passphrase'),
                  matching: find.byType(IconButton),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          find.descendant(
            of: find.byType(UnlockScreen),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == AppColors.overlay,
            ),
          ),
          findsNothing,
        );
        final status = tester.widget<Semantics>(
          find
              .ancestor(
                of: find.byType(PButton),
                matching: find.byType(Semantics),
              )
              .first,
        );
        expect(status.properties.liveRegion, isTrue);

        final captureDirectory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
        if (captureDirectory != null) {
          // The OS prompt is deliberately not fabricated in this widget render.
          await expectLater(
            find.byKey(const Key('unlock-authentication-capture')),
            matchesGoldenFile(
              Uri.file(
                '$captureDirectory/unlock-authenticating-${size.width.toInt()}.png',
              ),
            ),
          );
        }

        // A queued callback from before the native prompt cannot race its result.
        beforePrompt.onSubmitted!('temporary local test passphrase');
        await tester.pump();
        expect(unlockCalls, 0);
        expect(container.read(appUnlockedProvider), isFalse);

        prompt.complete(false);
        await tester.pump();
        await tester.pump();
        expect(find.text('Authenticating...'), findsNothing);
        expect(tester.widget<TextField>(fieldFinder).enabled, isTrue);
        expect(
          tester.widget<PButton>(find.byType(PButton)).onPressed,
          isNotNull,
        );
        expect(container.read(appUnlockedProvider), isFalse);
        expect(unlockCalls, 0);
        expect(
          find.text('Invalid passphrase. Please try again.'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      // The Windows prompt is mocked; no PIN or wallet data is read.
      skip: !Platform.isWindows,
    );
  }

  testWidgets('passphrase submission cannot overlap an existing unlock', (
    tester,
  ) async {
    _mockStorage(tester);
    final pending = Completer<void>();
    var unlockCalls = 0;
    final container = ProviderContainer(
      overrides: [
        biometricsEnabledProvider.overrideWith(_DisabledBiometrics.new),
        unlockAppProvider.overrideWithValue((_, {sessionGeneration}) async {
          unlockCalls++;
          await pending.future;
          throw const AppAuthenticationInterrupted();
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: UnlockScreen()),
      ),
    );
    await tester.pump();
    final fieldFinder = find.byType(TextField);
    await tester.enterText(fieldFinder, 'temporary local test passphrase');
    final submitted = tester.widget<TextField>(fieldFinder).onSubmitted!;
    submitted('temporary local test passphrase');
    await tester.pump();
    expect(unlockCalls, 1);
    expect(tester.widget<TextField>(fieldFinder).enabled, isFalse);
    expect(tester.widget<PButton>(find.byType(PButton)).loading, isTrue);
    submitted('temporary local test passphrase');
    await tester.pump();
    expect(unlockCalls, 1);
    pending.complete();
    await tester.pump();
    await tester.pump();
    expect(tester.widget<TextField>(fieldFinder).enabled, isTrue);
    expect(container.read(appUnlockedProvider), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _mockStorage(WidgetTester tester, {String? marker}) {
  const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, (
    call,
  ) async {
    if (call.method == 'read') return marker;
    return null;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storage,
      null,
    ),
  );
}
