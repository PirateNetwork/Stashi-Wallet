import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  final calls = <String>[];
  var maximized = false;
  const channel = MethodChannel('window_manager');

  setUp(() {
    calls.clear();
    maximized = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'isFullScreen') return false;
          if (call.method == 'isMaximized') return maximized;
          if (call.method == 'maximize') maximized = true;
          if (call.method == 'unmaximize') maximized = false;
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: PTheme.dark(),
      home: const Scaffold(body: PWindowTitleBar(title: 'Stashi Wallet')),
    ),
  );

  testWidgets('controls minimize, toggle maximize and request graceful close', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Minimise'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Maximise or restore'));
    await tester.pumpAndSettle();
    expect(maximized, isTrue);
    await tester.tap(find.byTooltip('Maximise or restore'));
    await tester.pumpAndSettle();
    expect(maximized, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(calls, [
      'minimize',
      'isMaximized',
      'maximize',
      'isMaximized',
      'unmaximize',
      'close',
    ]);
  });

  testWidgets('title remains draggable and double tap toggles maximize', (
    tester,
  ) async {
    await pump(tester);
    final title = find.text('Stashi Wallet');
    await tester.drag(title, const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(calls, contains('startDragging'));
    calls.clear();
    await tester.tap(title);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(calls, ['isMaximized', 'maximize']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'window controls expose their actions and respond to keyboard input',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      for (final label in ['Minimise', 'Maximise or restore', 'Close']) {
        final data = tester
            .getSemantics(find.byTooltip(label))
            .getSemanticsData();
        expect(data.tooltip, label);
        expect(data.hasFlag(ui.SemanticsFlag.isButton), isTrue);
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, ['minimize']);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(maximized, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, ['minimize', 'isMaximized', 'maximize', 'close']);
      semantics.dispose();
    },
  );
}
