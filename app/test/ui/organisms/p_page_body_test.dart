import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/organisms/p_page_body.dart';

void main() {
  const contentKey = Key('page-content');

  Future<void> pumpPage(
    WidgetTester tester, {
    required Size size,
    double? paneWidth,
    double textScale = 1,
    double devicePixelRatio = 1,
    ScrollController? controller,
    EdgeInsets? padding,
  }) async {
    tester.view.devicePixelRatio = devicePixelRatio;
    tester.view.physicalSize = size * devicePixelRatio;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: paneWidth,
              child: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: PPageBody(
                  maxWidth: 920,
                  padding: padding,
                  builder: (context, padding) => ListView(
                    controller: controller,
                    padding: padding,
                    children: const [
                      SizedBox(
                        key: contentKey,
                        height: 1600,
                        child: Text('Page content remains reachable'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final variant in [
    (size: const Size(320, 640), scale: 1.6, dpr: 1.0),
    (size: const Size(390, 844), scale: 1.0, dpr: 3.0),
    (size: const Size(844, 390), scale: 1.0, dpr: 2.0),
    (size: const Size(768, 1024), scale: 1.0, dpr: 2.0),
    (size: const Size(1024, 768), scale: 1.3, dpr: 1.5),
    (size: const Size(1280, 800), scale: 1.0, dpr: 1.25),
    (size: const Size(2560, 1440), scale: 1.0, dpr: 1.0),
  ]) {
    testWidgets('keeps a full-width viewport at ${variant.size}', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await pumpPage(
        tester,
        size: variant.size,
        textScale: variant.scale,
        devicePixelRatio: variant.dpr,
      );
      final viewport = tester.getRect(find.byType(Scrollable).first);
      final content = tester.getRect(find.byKey(contentKey));
      expect(viewport.width, closeTo(variant.size.width, 0.01));
      expect(viewport.right, closeTo(variant.size.width, 0.01));
      expect(content.width, lessThanOrEqualTo(856));
      expect(content.left, greaterThanOrEqualTo(16));
      expect(content.right, lessThanOrEqualTo(viewport.right - 16));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('uses pane width rather than the wider window for gutters', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await pumpPage(tester, size: const Size(2000, 1000), paneWidth: 700);
    final viewport = tester.getRect(find.byType(Scrollable).first);
    final content = tester.getRect(find.byKey(contentKey));
    expect(viewport.width, 700);
    expect(content.left - viewport.left, 28);
    expect(viewport.right - content.right, 28);
    expect(content.width, 644);
  });

  testWidgets('widening a window never narrows its bounded content', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    double previousWidth = 0;
    for (final width in <double>[
      320,
      390,
      599,
      600,
      601,
      768,
      799,
      800,
      801,
      1023,
      1024,
      1280,
      1920,
      2560,
    ]) {
      await pumpPage(tester, size: Size(width, 800));
      final contentWidth = tester.getSize(find.byKey(contentKey)).width;
      expect(contentWidth, greaterThanOrEqualTo(previousWidth));
      previousWidth = contentWidth;
    }
    expect(previousWidth, 856);
  });

  testWidgets('wheel input in the outer margin still scrolls the page', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpPage(tester, size: const Size(1920, 800), controller: controller);
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(1850, 300),
        scrollDelta: Offset(0, 200),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('preserves explicitly unpadded list content', (tester) async {
    addTearDown(tester.view.reset);
    await pumpPage(
      tester,
      size: const Size(1920, 800),
      padding: EdgeInsets.zero,
    );
    final content = tester.getRect(find.byKey(contentKey));
    expect(content.width, 920);
    expect(content.left, 500);
    expect(content.top, 0);
  });
}
