import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_zxing/flutter_zxing.dart';
import 'package:qr_flutter/qr_flutter.dart';

// Run via scripts/test-qr-decoder.sh, which builds the actual pinned native
// decoder first. Other widget tests do not need a native camera or library.
void main() {
  final nativeEnabled = Platform.environment['STASHI_TEST_NATIVE_QR'] == '1';

  test('native decoder preserves address, URI amount and Unicode memo', () {
    const address =
        'zs1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq';
    const payloads = [
      address,
      'pirate:$address?amount=1.25000000&memo=Hello%20world',
      'pirate:$address?memo=Καλημέρα%20ARRR',
    ];
    // Never opt into the library's image/payload diagnostic logging.
    zx.setLogEnabled(false);
    for (final payload in payloads) {
      final qr = QrImage(
        QrCode.fromData(
          data: payload,
          errorCorrectLevel: QrErrorCorrectLevel.M,
        ),
      );
      const scale = 6;
      const quietZone = 4;
      final side = (qr.moduleCount + quietZone * 2) * scale;
      final pixels = Uint8List(side * side)..fillRange(0, side * side, 255);
      for (var row = 0; row < qr.moduleCount; row++) {
        for (var column = 0; column < qr.moduleCount; column++) {
          if (!qr.isDark(row, column)) continue;
          for (var y = 0; y < scale; y++) {
            final start =
                ((row + quietZone) * scale + y) * side +
                (column + quietZone) * scale;
            pixels.fillRange(start, start + scale, 0);
          }
        }
      }
      final params = DecodeParams(
        width: side,
        height: side,
        format: Format.qrCode,
        tryHarder: true,
        tryInverted: true,
      );
      for (final inverted in [false, true]) {
        final input = inverted
            ? Uint8List.fromList(pixels.map((value) => 255 - value).toList())
            : pixels;
        final decoded = zx.readBarcode(input, params);
        expect(decoded.isValid, isTrue);
        expect(decoded.format, Format.qrCode);
        expect(decoded.text, payload);
        expect(decoded.imageBytes, isNull);
      }
    }
  }, skip: !nativeEnabled);

  test('reads a colored QR with dot modules outside the old center crop', () {
    const payload = 'pirate:zs1recipient?amount=1.25';
    const width = 640;
    const height = 480;
    const moduleSize = 9;
    final qr = QrImage(
      QrCode.fromData(data: payload, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final pixels = Uint8List(width * height * 3);
    for (var offset = 0; offset < pixels.length; offset += 3) {
      pixels.setRange(offset, offset + 3, const [255, 243, 200]);
    }
    for (var row = 0; row < qr.moduleCount; row++) {
      for (var column = 0; column < qr.moduleCount; column++) {
        if (!qr.isDark(row, column)) continue;
        // Keep the three finder patterns square and round the other modules.
        final finder =
            (row < 7 && (column < 7 || column >= qr.moduleCount - 7)) ||
            (column < 7 && row >= qr.moduleCount - 7);
        for (var y = 0; y < moduleSize; y++) {
          for (var x = 0; x < moduleSize; x++) {
            final dx = x - 4;
            final dy = y - 4;
            if (!finder && dx * dx + dy * dy > 16) continue;
            final pixel =
                ((90 + row * moduleSize + y) * width +
                    40 +
                    column * moduleSize +
                    x) *
                3;
            pixels.setRange(pixel, pixel + 3, const [70, 23, 126]);
          }
        }
      }
    }
    final fullFrame = DecodeParams(
      width: width,
      height: height,
      format: Format.qrCode,
      imageFormat: ImageFormat.rgb,
      tryHarder: true,
      tryInverted: true,
    );
    final cropSize = (height * 0.7).round();
    final centerCrop = fullFrame.copyWith(
      cropLeft: (width - cropSize) ~/ 2,
      cropTop: (height - cropSize) ~/ 2,
      cropWidth: cropSize,
      cropHeight: cropSize,
    );
    expect(zx.readBarcode(pixels, centerCrop).isValid, isFalse);
    final decoded = zx.readBarcode(pixels, fullFrame);
    expect(decoded.isValid, isTrue);
    expect(decoded.text, payload);
  }, skip: !nativeEnabled);

  test('native decoder rejects a blank frame', () {
    final decoded = zx.readBarcode(
      Uint8List(256 * 256)..fillRange(0, 256 * 256, 255),
      DecodeParams(width: 256, height: 256, format: Format.qrCode),
    );
    expect(decoded.isValid, isFalse);
    expect(decoded.text, anyOf(isNull, isEmpty));
  }, skip: !nativeEnabled);
}
