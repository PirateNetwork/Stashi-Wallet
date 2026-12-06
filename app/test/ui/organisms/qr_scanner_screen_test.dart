import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zxing/flutter_zxing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/organisms/qr_scanner_screen.dart';

import '../../support/tooltip_finder.dart';

void main() {
  late ValueChanged<Code> detect;
  late void Function(CameraController?, Exception?) cameraReady;
  String? result;
  var completed = false;

  Future<void> openScanner(WidgetTester tester) async {
    result = null;
    completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => QrScannerScreen(
                      readerBuilder: (onScan, onReady) {
                        detect = onScan;
                        cameraReady = onReady;
                        return const SizedBox(key: Key('camera-preview'));
                      },
                    ),
                  ),
                );
                completed = true;
              },
              child: const Text('Recipient editor'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Recipient editor'));
    await tester.pumpAndSettle();
  }

  Code qr(String? text) =>
      Code(text: text, isValid: true, format: Format.qrCode);

  testWidgets('camera scans without a fixed delay between attempts', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: QrScannerScreen()));

    final reader = tester.widget<ReaderWidget>(find.byType(ReaderWidget));
    expect(reader.scanDelay, Duration.zero);
    expect(reader.scanDelaySuccess, Duration.zero);
  });

  testWidgets('accepts one valid QR without changing a payment payload', (
    tester,
  ) async {
    await openScanner(tester);
    detect(Code(text: 'invalid', isValid: false, format: Format.qrCode));
    detect(Code(text: 'not a QR', isValid: true, format: Format.code128));
    detect(qr(null));
    detect(qr('  '));
    expect(completed, isFalse);

    const payload = 'pirate:zs1recipient?amount=1.25000000&memo=Hello%20world';
    detect(qr(payload));
    detect(qr(payload));
    detect(qr('different-recipient'));
    await tester.pumpAndSettle();
    expect(result, payload);
    expect(completed, isTrue);
    expect(find.text('Recipient editor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close cancels and ignores a late callback', (tester) async {
    await openScanner(tester);
    await tester.tap(findMaterialTooltip('Close'));
    await tester.pumpAndSettle();
    detect(qr('late-recipient'));
    await tester.pump();
    expect(result, isNull);
    expect(completed, isTrue);
    expect(find.text('Recipient editor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removes the camera while inactive and rejects pending results', (
    tester,
  ) async {
    await openScanner(tester);
    final oldDetect = detect;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    detect(qr('background-recipient'));
    await tester.pump();
    expect(find.byKey(const Key('camera-preview')), findsNothing);
    expect(completed, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const Key('camera-preview')), findsOneWidget);
    oldDetect(qr('stale-before-resume'));
    expect(completed, isFalse);
    detect(qr('foreground-recipient'));
    await tester.pumpAndSettle();
    expect(result, 'foreground-recipient');
  });

  testWidgets('camera failure offers retry without leaking native details', (
    tester,
  ) async {
    await openScanner(tester);
    final oldCameraReady = cameraReady;
    final oldDetect = detect;
    cameraReady(null, Exception('native-detail-secret'));
    await tester.pump();
    expect(find.textContaining('Check camera permission'), findsOneWidget);
    expect(find.textContaining('native-detail-secret'), findsNothing);
    expect(find.byKey(const Key('camera-preview')), findsNothing);
    detect(qr('after-camera-error'));
    expect(completed, isFalse);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byKey(const Key('camera-preview')), findsOneWidget);
    oldCameraReady(null, Exception('stale-error'));
    oldDetect(qr('stale-before-retry'));
    await tester.pump();
    expect(find.byKey(const Key('camera-preview')), findsOneWidget);
    expect(completed, isFalse);
    detect(qr('retried-recipient'));
    await tester.pumpAndSettle();
    expect(result, 'retried-recipient');
  });

  testWidgets('camera error is usable in landscape with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await openScanner(tester);
    cameraReady(null, Exception('permission-denied'));
    await tester.pump();
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byKey(const Key('camera-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not pop another route covering the scanner', (
    tester,
  ) async {
    await openScanner(tester);
    final context = tester.element(find.byType(QrScannerScreen));
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Covered'))),
    );
    await tester.pumpAndSettle();
    detect(qr('covered-recipient'));
    await tester.pump();
    expect(find.text('Covered'), findsOneWidget);
    expect(completed, isFalse);
  });
}
