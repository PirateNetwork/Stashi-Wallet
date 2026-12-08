import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/routes/app_router.dart';
import 'package:pirate_wallet/ui/molecules/p_bottom_sheet.dart';
import 'package:pirate_wallet/ui/molecules/p_dialog.dart';
import 'package:pirate_wallet/ui/molecules/seed_phrase_grid.dart';

const _setupProgress = 'Step 1 of 6';
const _retainedPageText = 'Generate a new secure wallet';

Future<GoRouter> _pumpSetupPage(WidgetTester tester) async {
  final container = ProviderContainer(
    overrides: [
      walletsExistProvider.overrideWith((ref) async => false),
      walletsProvider.overrideWith((ref) async => []),
      hasAppPassphraseProvider.overrideWith((ref) async => false),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });
  final router = container.read(appRouterProvider);
  router.go('/onboarding/create-or-import');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: PTheme.dark(), routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text(_setupProgress), findsOneWidget);
  return router;
}

Future<void> _mouseSelect(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  final rect = tester.getRect(target);
  final gesture = await tester.startGesture(
    rect.topLeft + Offset(1, rect.height / 2),
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveTo(rect.topRight + Offset(-1, rect.height / 2));
  await gesture.up();
  await tester.pump();
}

Future<void> _shortcut(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? copied;

  setUp(() {
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          if (call.method == 'Clipboard.getData') return {'text': copied};
          if (call.method == 'Clipboard.hasStrings') {
            return {'value': copied?.isNotEmpty ?? false};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'a full-height Material sheet keeps controls inside system bars',
    (tester) async {
      const height = 720.0;
      const statusBar = 52.0;
      const navigationBar = 48.0;
      const bars = FakeViewPadding(top: statusBar, bottom: navigationBar);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, height);
      tester.view.padding = bars;
      tester.view.viewPadding = bars;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const Scaffold(body: Text('Home')),
        ),
      );

      unawaited(
        PBottomSheet.show<void>(
          context: tester.element(find.text('Home')),
          title: 'Review payment',
          content: const SizedBox(height: 900, child: Text('Payment details')),
          footer: FilledButton(onPressed: () {}, child: const Text('Confirm')),
        ),
      );
      await tester.pumpAndSettle();

      final footer = find.widgetWithText(FilledButton, 'Confirm');
      expect(
        tester.getRect(find.text('Review payment')).top,
        greaterThanOrEqualTo(statusBar),
      );
      expect(
        tester.getRect(footer).bottom,
        lessThanOrEqualTo(height - navigationBar),
      );
    },
  );

  testWidgets('routed text supports mouse selection and keyboard copy', (
    tester,
  ) async {
    await _pumpSetupPage(tester);
    await _mouseSelect(tester, _setupProgress);
    await _shortcut(tester, LogicalKeyboardKey.keyC);
    expect(copied, _setupProgress);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Select all on a new route excludes its retained previous page', (
    tester,
  ) async {
    final router = await _pumpSetupPage(tester);
    unawaited(router.push('/onboarding/backup-warning'));
    await tester.pumpAndSettle();
    expect(find.text(_retainedPageText, skipOffstage: false), findsOneWidget);
    await _mouseSelect(tester, 'Your seed phrase is your backup');
    await _shortcut(tester, LogicalKeyboardKey.keyA);
    await _shortcut(tester, LogicalKeyboardKey.keyC);
    expect(copied, contains('Your seed phrase is your backup'));
    expect(copied, isNot(contains(_retainedPageText)));
    expect(copied, isNot(contains(_setupProgress)));
    expect(tester.takeException(), isNull);
  });

  for (final presentation in ['dialog', 'sheet']) {
    testWidgets(
      '$presentation supports touch selection without copying the underlying route',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _pumpSetupPage(tester);
        final context = tester.element(find.text(_setupProgress));
        const details = 'Payment amount 123.45 ARRR';
        if (presentation == 'dialog') {
          unawaited(
            PDialog.show<void>(
              context: context,
              title: 'Payment details',
              content: const Text(details),
            ),
          );
        } else {
          unawaited(
            PBottomSheet.show<void>(
              context: context,
              title: 'Payment details',
              content: const Text(details),
            ),
          );
        }
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.text(details));
        await tester.longPressAt(rect.topLeft + Offset(20, rect.height / 2));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
        await tester.tap(
          find.textContaining(RegExp(r'^Select all$', caseSensitive: false)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(copied, contains(details));
        expect(copied, isNot(contains(_retainedPageText)));
        expect(copied, isNot(contains(_setupProgress)));
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets('ordinary selection cannot copy the revealed seed grid', (
    tester,
  ) async {
    const publicText = 'Available balance 42 ARRR';
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: SelectionArea(
            child: Column(
              children: [
                const Text(publicText),
                SeedPhraseGrid(
                  words: List.generate(12, (index) => 'secret${index + 1}'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('secret1'), findsOneWidget);
    await _mouseSelect(tester, publicText);
    await _shortcut(tester, LogicalKeyboardKey.keyA);
    await _shortcut(tester, LogicalKeyboardKey.keyC);
    expect(copied, publicText);
    expect(tester.takeException(), isNull);
  });
}
