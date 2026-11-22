import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';

import '../../support/tooltip_finder.dart';

void main() {
  const channel = MethodChannel('window_manager');
  const captureKey = ValueKey('caption-capture');
  var maximized = false;

  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  setUp(() {
    maximized = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isMaximized') return maximized;
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> capture(WidgetTester tester, String name, double ratio) async {
    final output = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
    if (output == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: ratio);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final brightness in Brightness.values) {
    for (final ratio in [1.0, 1.25, 1.5, 2.0]) {
      testWidgets(
        '${brightness.name} caption stays usable at ${ratio}x with large text',
        (tester) async {
          tester.view.physicalSize = const Size(360, 100) * ratio;
          tester.view.devicePixelRatio = ratio;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? PTheme.light()
                  : PTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: const Scaffold(
                body: Column(
                  children: [
                    RepaintBoundary(
                      key: captureKey,
                      child: PWindowTitleBar(
                        title: 'Stashi Wallet v1.2.7-release-candidate',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final minimize = tester.getRect(findMaterialTooltip('Minimise'));
          final maximize = tester.getRect(findMaterialTooltip('Maximize'));
          final close = tester.getRect(findMaterialTooltip('Close'));
          expect(minimize.width, 46);
          expect(maximize.width, 46);
          expect(close.width, 46);
          expect(minimize.right, maximize.left);
          expect(maximize.right, close.left);
          expect(close.right, 360);
          final title = tester.getRect(
            find.text('Stashi Wallet v1.2.7-release-candidate'),
          );
          expect(title.right, lessThanOrEqualTo(minimize.left));
          for (final label in ['Minimise', 'Maximize', 'Close']) {
            expect(findMaterialTooltip(label).hitTestable(), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          final name = '${brightness.name}-${ratio}x';
          await capture(tester, '$name-normal', ratio);

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(close.center);
          await tester.pumpAndSettle();
          expect(
            IconTheme.of(
              tester.element(find.byKey(const ValueKey('caption-close-glyph'))),
            ).color,
            Colors.white,
          );
          await capture(tester, '$name-close-hover', ratio);
          await mouse.down(close.center);
          await tester.pumpAndSettle();
          await capture(tester, '$name-close-pressed', ratio);
          await mouse.cancel();
          await mouse.removePointer();

          maximized = true;
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              const MethodCall('onEvent', {'eventName': 'maximize'}),
            ),
            null,
          );
          await tester.pumpAndSettle();
          expect(findMaterialTooltip('Restore').hitTestable(), findsOneWidget);
          expect(
            find.byKey(const ValueKey('caption-restore-glyph')),
            findsOneWidget,
          );
          await capture(tester, '$name-maximized', ratio);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
