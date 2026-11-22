import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';
import 'package:window_manager/window_manager.dart';

import '../../support/tooltip_finder.dart';

const _customFramePlatforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.linux,
});

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  final calls = <String>[];
  var maximized = false;
  Completer<bool>? initialMaximized;
  Completer<void>? maximizeCompletion;
  var failInitialQuery = false;
  const channel = MethodChannel('window_manager');

  setUp(() {
    calls.clear();
    maximized = false;
    initialMaximized = null;
    maximizeCompletion = null;
    failInitialQuery = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'isFullScreen') return false;
          if (call.method == 'isMaximized') {
            if (failInitialQuery) {
              failInitialQuery = false;
              throw PlatformException(code: 'unavailable');
            }
            final pending = initialMaximized;
            initialMaximized = null;
            return pending?.future ?? maximized;
          }
          if (call.method == 'maximize') {
            maximized = true;
            await maximizeCompletion?.future;
          }
          if (call.method == 'unmaximize') maximized = false;
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: const Scaffold(body: PWindowTitleBar(title: 'Stashi Wallet')),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> event(WidgetTester tester, String name) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('onEvent', {'eventName': name}),
      ),
      null,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('controls minimize, toggle maximize and request graceful close', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(findMaterialTooltip('Minimise'));
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('Maximize'));
    await tester.pumpAndSettle();
    expect(maximized, isTrue);
    expect(findMaterialTooltip('Restore'), findsOneWidget);
    await tester.tap(findMaterialTooltip('Restore'));
    await tester.pumpAndSettle();
    expect(maximized, isFalse);
    expect(findMaterialTooltip('Maximize'), findsOneWidget);
    await tester.tap(findMaterialTooltip('Close'));
    await tester.pumpAndSettle();
    expect(calls, [
      'isMaximized',
      'minimize',
      'isMaximized',
      'maximize',
      'isMaximized',
      'unmaximize',
      'close',
    ]);
  }, variant: _customFramePlatforms);

  testWidgets('an initially maximized window offers restore', (tester) async {
    maximized = true;
    await pump(tester);

    expect(findMaterialTooltip('Restore'), findsOneWidget);
    expect(findMaterialTooltip('Maximize'), findsNothing);
    expect(find.byKey(const ValueKey('caption-restore-glyph')), findsOneWidget);
    expect(calls, ['isMaximized']);
  });

  testWidgets('a failed initial native query leaves window actions usable', (
    tester,
  ) async {
    failInitialQuery = true;
    await pump(tester);

    await tester.tap(findMaterialTooltip('Minimise'));
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('Maximize'));
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('Restore'), findsOneWidget);
    await tester.tap(findMaterialTooltip('Close'));
    await tester.pumpAndSettle();

    expect(calls, [
      'isMaximized',
      'minimize',
      'isMaximized',
      'maximize',
      'close',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native maximize and restore events update the caption action', (
    tester,
  ) async {
    await pump(tester);
    maximized = true;
    await event(tester, 'maximize');
    expect(findMaterialTooltip('Restore'), findsOneWidget);

    maximized = false;
    await event(tester, 'unmaximize');
    expect(findMaterialTooltip('Maximize'), findsOneWidget);

    maximized = true;
    await event(tester, 'restore');
    expect(findMaterialTooltip('Restore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _customFramePlatforms);

  testWidgets('a delayed initial query cannot undo a native maximize event', (
    tester,
  ) async {
    final pending = Completer<bool>();
    initialMaximized = pending;
    await pump(tester);

    maximized = true;
    await event(tester, 'maximize');
    expect(findMaterialTooltip('Restore'), findsOneWidget);

    pending.complete(false);
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('Restore'), findsOneWidget);
    expect(findMaterialTooltip('Maximize'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pending caption action cannot undo a newer native event', (
    tester,
  ) async {
    final pending = Completer<void>();
    maximizeCompletion = pending;
    await pump(tester);
    await tester.tap(findMaterialTooltip('Maximize'));
    await tester.pump();

    await event(tester, 'maximize');
    maximized = false;
    await event(tester, 'unmaximize');
    expect(findMaterialTooltip('Maximize'), findsOneWidget);

    pending.complete();
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('Maximize'), findsOneWidget);
    expect(findMaterialTooltip('Restore'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inactive caption glyphs dim without disabling their actions', (
    tester,
  ) async {
    await pump(tester);
    Color? glyphColor() => IconTheme.of(
      tester.element(find.byKey(const ValueKey('caption-minimize-glyph'))),
    ).color;
    final active = glyphColor();

    await event(tester, 'blur');
    expect(glyphColor(), isNot(active));
    await tester.tap(findMaterialTooltip('Minimise'));
    await tester.pumpAndSettle();
    expect(calls, contains('minimize'));

    await event(tester, 'focus');
    expect(glyphColor(), active);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing the title bar removes its native window listener', (
    tester,
  ) async {
    final listeners = windowManager.listeners.toSet();
    final pending = Completer<bool>();
    initialMaximized = pending;
    await pump(tester);
    expect(windowManager.listeners.length, listeners.length + 1);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(windowManager.listeners.toSet(), listeners);
    calls.clear();
    await event(tester, 'focus');
    pending.complete(true);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(tester.takeException(), isNull);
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
      for (final label in ['Minimise', 'Maximize', 'Close']) {
        final data = tester
            .getSemantics(findMaterialTooltip(label))
            .getSemanticsData();
        expect(data.tooltip, label);
        expect(data.hasFlag(ui.SemanticsFlag.isButton), isTrue);
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, ['isMaximized', 'minimize']);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(maximized, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, [
        'isMaximized',
        'minimize',
        'isMaximized',
        'maximize',
        'close',
      ]);
      semantics.dispose();
    },
    variant: _customFramePlatforms,
  );
}
