import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/organisms/linux_window_resize_frame.dart';
import 'package:window_manager/window_manager.dart';

const _channel = MethodChannel('window_manager');
const _linux = TargetPlatformVariant({TargetPlatform.linux});
const _logicalSize = Size(800, 600);
const _edges = [
  (edge: 'top', point: Offset(400, 4), cursor: SystemMouseCursors.resizeUp),
  (
    edge: 'bottom',
    point: Offset(400, 596),
    cursor: SystemMouseCursors.resizeDown,
  ),
  (edge: 'left', point: Offset(4, 300), cursor: SystemMouseCursors.resizeLeft),
  (
    edge: 'right',
    point: Offset(796, 300),
    cursor: SystemMouseCursors.resizeRight,
  ),
  (
    edge: 'topLeft',
    point: Offset(4, 4),
    cursor: SystemMouseCursors.resizeUpLeft,
  ),
  (
    edge: 'topRight',
    point: Offset(796, 4),
    cursor: SystemMouseCursors.resizeUpRight,
  ),
  (
    edge: 'bottomLeft',
    point: Offset(4, 596),
    cursor: SystemMouseCursors.resizeDownLeft,
  ),
  (
    edge: 'bottomRight',
    point: Offset(796, 596),
    cursor: SystemMouseCursors.resizeDownRight,
  ),
];

class _Window {
  bool resizable = true;
  bool maximized = false;
  bool fullscreen = false;
  bool failQueries = false;
  Completer<bool>? initialResizable;
  final calls = <MethodCall>[];

  List<String> get resizedEdges => [
    for (final call in calls)
      if (call.method == 'startResizing')
        (call.arguments as Map)['resizeEdge'] as String,
  ];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    if (failQueries && call.method.startsWith('is')) {
      throw PlatformException(code: 'unavailable');
    }
    switch (call.method) {
      case 'isResizable':
        final pending = initialResizable;
        initialResizable = null;
        return pending?.future ?? resizable;
      case 'isMaximized':
        return maximized;
      case 'isFullScreen':
        return fullscreen;
      default:
        return null;
    }
  }
}

Finder get _resizeHandles => find.byWidgetPredicate(
  (widget) =>
      widget is MouseRegion &&
      _edges.any((edge) => edge.cursor == widget.cursor),
);

Future<void> _pump(
  WidgetTester tester, {
  Widget child = const Text('Wallet content'),
  double pixelRatio = 1,
}) async {
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = _logicalSize * pixelRatio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => LinuxWindowResizeFrame(child: child!),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _event(WidgetTester tester, String name) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('onEvent', {'eventName': name})),
    null,
  );
  await tester.pumpAndSettle();
}

Future<void> _dragMouse(WidgetTester tester, Offset point) async {
  final gesture = await tester.startGesture(
    point,
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveBy(const Offset(40, 40));
  await gesture.up();
  await tester.pump();
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int count = 0;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => count++),
      child: Text('Count $count'),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Window window;

  setUp(() {
    window = _Window();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, window.handle);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  for (final ratio in [1.0, 1.5, 2.0]) {
    testWidgets('all resize edges and cursors work at ${ratio}x DPI', (
      tester,
    ) async {
      await _pump(tester, pixelRatio: ratio);
      expect(_resizeHandles, findsNWidgets(8));
      for (final edge in _edges) {
        await tester.sendEventToBinding(
          PointerAddedEvent(
            position: edge.point,
            kind: PointerDeviceKind.mouse,
            device: 91,
          ),
        );
        await tester.sendEventToBinding(
          PointerHoverEvent(
            position: edge.point,
            kind: PointerDeviceKind.mouse,
            device: 91,
          ),
        );
        await tester.pump();
        expect(
          tester.binding.mouseTracker.debugDeviceActiveCursor(91),
          edge.cursor,
          reason: edge.edge,
        );
        await tester.sendEventToBinding(
          PointerRemovedEvent(kind: PointerDeviceKind.mouse, device: 91),
        );
        await _dragMouse(tester, edge.point);
        expect(window.resizedEdges.last, edge.edge);
      }
      expect(window.resizedEdges, _edges.map((edge) => edge.edge));
      expect(tester.takeException(), isNull);
    }, variant: _linux);
  }

  testWidgets('center and modal controls remain usable while edges resize', (
    tester,
  ) async {
    var actions = 0;
    await _pump(
      tester,
      child: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                content: TextButton(
                  onPressed: () => actions++,
                  child: const Text('Modal action'),
                ),
              ),
            ),
            child: const Text('Open dialog'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modal action'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(window.resizedEdges, isEmpty);
    await _dragMouse(tester, const Offset(4, 300));
    expect(window.resizedEdges, ['left']);
    expect(find.text('Modal action'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  testWidgets('touch scrolling at the rim reaches content without resizing', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await _pump(
      tester,
      child: ListView.builder(
        controller: controller,
        itemCount: 100,
        itemExtent: 48,
        itemBuilder: (_, index) => Text('Transaction $index'),
      ),
    );
    final viewport = tester.getRect(find.byType(ListView));
    final gesture = await tester.startGesture(
      Offset(viewport.left + 4, viewport.bottom - 150),
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveBy(const Offset(0, -180));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(100));
    expect(window.resizedEdges, isEmpty);
    final scrolled = controller.offset;
    final borderTouch = await tester.startGesture(
      const Offset(4, 450),
      kind: PointerDeviceKind.touch,
    );
    await borderTouch.moveBy(const Offset(0, -120));
    await borderTouch.up();
    await tester.pumpAndSettle();
    expect(controller.offset, scrolled);
    expect(window.resizedEdges, isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  for (final thumbOffset in [4.0, 24.0]) {
    testWidgets('scrollbar thumb remains draggable at offset $thumbOffset', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await _pump(
        tester,
        child: ScrollConfiguration(
          behavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
          child: Scrollbar(
            controller: controller,
            thumbVisibility: true,
            interactive: true,
            child: ListView.builder(
              controller: controller,
              itemCount: 100,
              itemExtent: 48,
              itemBuilder: (_, index) => Text('Transaction $index'),
            ),
          ),
        ),
      );
      final scrollbar = tester.getRect(find.byType(Scrollbar));
      final point = Offset(scrollbar.right - 4, scrollbar.top + thumbOffset);
      await tester.sendEventToBinding(
        PointerAddedEvent(
          position: point,
          kind: PointerDeviceKind.mouse,
          device: 91,
        ),
      );
      await tester.sendEventToBinding(
        PointerHoverEvent(
          position: point,
          kind: PointerDeviceKind.mouse,
          device: 91,
        ),
      );
      await tester.pumpAndSettle();
      final cursor = tester.binding.mouseTracker.debugDeviceActiveCursor(91);
      await tester.sendEventToBinding(
        PointerRemovedEvent(kind: PointerDeviceKind.mouse, device: 91),
      );
      final gesture = await tester.startGesture(
        point,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 140));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        controller.offset,
        greaterThan(100),
        reason: 'Resize calls: ${window.resizedEdges}; hover cursor: $cursor',
      );
      expect(window.resizedEdges, isEmpty);
      expect(cursor, isNot(isIn(_edges.map((edge) => edge.cursor))));
      expect(tester.takeException(), isNull);
    }, variant: _linux);
  }

  testWidgets('maximize and fullscreen block resizing without losing content', (
    tester,
  ) async {
    await _pump(tester, child: const _Counter());
    final counter = tester.state<_CounterState>(find.byType(_Counter));
    await tester.tap(find.text('Count 0'));
    await tester.pump();
    expect(find.text('Count 1'), findsOneWidget);

    for (final mode in ['maximize', 'enter-full-screen']) {
      window.maximized = mode == 'maximize';
      window.fullscreen = mode == 'enter-full-screen';
      await _event(tester, mode);
      expect(_resizeHandles, findsNothing);
      await _dragMouse(tester, const Offset(4, 300));
      expect(window.resizedEdges, isEmpty);
      window.maximized = false;
      window.fullscreen = false;
      await _event(
        tester,
        mode == 'maximize' ? 'unmaximize' : 'leave-full-screen',
      );
      expect(_resizeHandles, findsNWidgets(8));
      expect(tester.state(find.byType(_Counter)), same(counter));
      expect(find.text('Count 1'), findsOneWidget);
    }
    window.resizable = false;
    await _event(tester, 'focus');
    expect(_resizeHandles, findsNothing);
    window.resizable = true;
    await _event(tester, 'restore');
    expect(_resizeHandles, findsNWidgets(8));
    expect(tester.state(find.byType(_Counter)), same(counter));
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  testWidgets('late initial reply cannot undo a newer maximize event', (
    tester,
  ) async {
    final pending = Completer<bool>();
    window.initialResizable = pending;
    await _pump(tester);
    expect(_resizeHandles, findsNothing);
    await _event(tester, 'maximize');
    pending.complete(true);
    await tester.pumpAndSettle();
    expect(_resizeHandles, findsNothing);
    await _event(tester, 'unmaximize');
    expect(_resizeHandles, findsNWidgets(8));
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  testWidgets('state-query failure is safe and recovers on focus', (
    tester,
  ) async {
    window.failQueries = true;
    await _pump(tester);
    expect(find.text('Wallet content'), findsOneWidget);
    expect(_resizeHandles, findsNothing);
    window.failQueries = false;
    await _event(tester, 'focus');
    expect(_resizeHandles, findsNWidgets(8));
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  testWidgets('disposing during a query removes the listener safely', (
    tester,
  ) async {
    final pending = Completer<bool>();
    window.initialResizable = pending;
    final originalListeners = windowManager.listeners.length;
    await _pump(tester);
    expect(windowManager.listeners.length, originalListeners + 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(windowManager.listeners.length, originalListeners);
    pending.complete(true);
    await tester.pumpAndSettle();
    await _event(tester, 'focus');
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    testWidgets('$platform is unchanged and makes no native resize calls', (
      tester,
    ) async {
      await _pump(tester, child: const _Counter());
      await tester.tap(find.text('Count 0'));
      await tester.pump();
      expect(find.text('Count 1'), findsOneWidget);
      expect(_resizeHandles, findsNothing);
      expect(window.calls, isEmpty);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({platform}));
  }
}
