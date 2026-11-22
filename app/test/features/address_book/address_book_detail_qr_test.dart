import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/address_book/address_book_detail_screen.dart';
import 'package:pirate_wallet/features/address_book/models/address_entry.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zxing2/qrcode.dart';

void main() {
  testWidgets(
    'contact notes use body type and colour selection works by keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final contact = AddressEntry(
        id: 1,
        walletId: 'wallet',
        address: 'zs1exampleaddressforlayouttestingonlynotforpayments',
        label: 'My contact',
        notes: 'Private saved note',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PTheme.dark(),
            home: AddressBookEditScreen(entry: contact),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final inputs = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(inputs[1].style!.fontFamily, 'JetBrainsMono');
      expect(inputs[2].style!.fontFamily, 'Inter');
      await tester.ensureVisible(find.text('Red'));
      final choice = find
          .ancestor(of: find.text('Red'), matching: find.byType(InkWell))
          .first;
      expect(tester.getSize(choice).height, greaterThanOrEqualTo(44));
      Focus.of(tester.element(find.text('Red'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final selected = tester.widgetList<Semantics>(
        find.ancestor(of: find.text('Red'), matching: find.byType(Semantics)),
      );
      expect(
        selected.any((widget) => widget.properties.selected == true),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final scale in [1.0, 1.6]) {
    testWidgets('contact QR encodes the actual address at scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const address = 'zs1exampleaddressforlayouttestingonlynotforpayments';
      final contact = AddressEntry(
        id: 1,
        walletId: 'wallet',
        address: address,
        label: 'My contact',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: RepaintBoundary(
              key: const Key('contact-screen-capture'),
              child: AddressBookDetailScreen(entry: contact),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Show QR'));
      await tester.tap(find.text('Show QR'));
      await tester.pumpAndSettle();
      final qr = find.byKey(const Key('contact-address-qr'));
      await tester.ensureVisible(qr);
      await tester.pumpAndSettle();
      final widget = tester.widget<QrImageView>(qr);
      expect(widget.padding, const EdgeInsets.all(16));
      final size = tester.getSize(qr);
      expect(size.width, closeTo(size.height, 0.01));
      expect(find.text('Hide QR'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final decoded = await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('contact-screen-capture')),
        );
        final image = await boundary.toImage(pixelRatio: 3);
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          final pixels = Int32List(image.width * image.height);
          for (var i = 0; i < pixels.length; i++) {
            final offset = i * 4;
            pixels[i] =
                (bytes[offset] << 16) |
                (bytes[offset + 1] << 8) |
                bytes[offset + 2];
          }
          return QRCodeReader()
              .decode(
                BinaryBitmap(
                  HybridBinarizer(
                    RGBLuminanceSource(image.width, image.height, pixels),
                  ),
                ),
              )
              .text;
        } finally {
          image.dispose();
        }
      });
      expect(decoded, address);
    });
  }
}
