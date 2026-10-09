import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const channel = MethodChannel('stashi/renderer-smoke');
const background = Color(0xff112233);

void fail(Object error, StackTrace stack) {
  stderr.writeln('STASHI_RENDERER_SMOKE_FAILED: $error\n$stack');
  exit(1);
}

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) =>
        fail(details.exception, details.stack ?? StackTrace.current);
    final font = FontLoader('Sora')
      ..addFont(rootBundle.load('assets/Sora.ttf'));
    await font.load();
    final bytes = await rootBundle.load('assets/wallet-icon.png');
    final codec = await ui.instantiateImageCodec(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    if (frame.image.width == 0 || frame.image.height == 0) {
      throw StateError('Wallet PNG image did not decode');
    }
    runApp(SmokeApplication(image: frame.image));
  }, fail);
}

class SmokeApplication extends StatefulWidget {
  const SmokeApplication({required this.image, super.key});
  final ui.Image image;

  @override
  State<SmokeApplication> createState() => _SmokeApplicationState();
}

class _SmokeApplicationState extends State<SmokeApplication> {
  final boundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        // Allow additional rendered frames before checking raster pixels.
        for (var i = 0; i < 2; i++) {
          WidgetsBinding.instance.scheduleFrame();
          await WidgetsBinding.instance.endOfFrame;
        }
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final output = Platform.environment['STASHI_RENDERER_SMOKE_OUTPUT'];
        if (output != null) {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null) throw StateError('No PNG raster returned');
          await File(output).writeAsBytes(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
        }
        image.dispose();
        if (pixels == null) throw StateError('No raster pixels returned');
        bool matches(int x, int y, int r, int g, int b) {
          final offset = (y * 320 + x) * 4;
          return pixels.getUint8(offset) == r &&
              pixels.getUint8(offset + 1) == g &&
              pixels.getUint8(offset + 2) == b &&
              pixels.getUint8(offset + 3) == 255;
        }

        if (!matches(300, 300, 0x11, 0x22, 0x33) ||
            !matches(19, 139, 0, 0, 0) ||
            !matches(25, 145, 255, 255, 255)) {
          throw StateError('Background or QR-style grid failed raster checks');
        }
        int changedPixels(int left, int top, int right, int bottom) {
          var count = 0;
          for (var y = top; y < bottom; y++) {
            for (var x = left; x < right; x++) {
              if (!matches(x, y, 0x11, 0x22, 0x33)) count++;
            }
          }
          return count;
        }

        if (changedPixels(16, 16, 112, 112) < 100 ||
            changedPixels(128, 24, 310, 100) < 100) {
          throw StateError('Wallet image or loaded font rendered blank');
        }
        await channel.invokeMethod<void>('passed');
      } catch (error, stack) {
        fail(error, stack);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: RepaintBoundary(
        key: boundaryKey,
        child: SizedBox(
          width: 320,
          height: 320,
          child: ColoredBox(
            color: background,
            child: Stack(
              children: [
                Positioned(
                  left: 16,
                  top: 16,
                  width: 96,
                  height: 96,
                  child: RawImage(image: widget.image, fit: BoxFit.contain),
                ),
                const Positioned(
                  left: 128,
                  top: 24,
                  width: 182,
                  child: Text(
                    'Stashi Wallet',
                    style: TextStyle(
                      fontFamily: 'Sora',
                      fontSize: 20,
                      color: Color(0xffffffff),
                    ),
                  ),
                ),
                const Positioned(
                  left: 16,
                  top: 136,
                  width: 126,
                  height: 126,
                  child: CustomPaint(painter: QrPatternPainter()),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// A deterministic high-contrast canvas fixture, not a wallet receiving code.
class QrPatternPainter extends CustomPainter {
  const QrPatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xffffffff),
    );
    final black = Paint()..color = const Color(0xff000000);
    for (var y = 0; y < 21; y++) {
      for (var x = 0; x < 21; x++) {
        final finder = x < 7 && y < 7;
        final filled = finder
            ? x == 0 ||
                  y == 0 ||
                  x == 6 ||
                  y == 6 ||
                  (x >= 2 && x <= 4 && y >= 2 && y <= 4)
            : (x * 7 + y * 3) % 5 < 2;
        if (filled) {
          canvas.drawRect(Rect.fromLTWH(x * 6.0, y * 6.0, 6, 6), black);
        }
      }
    }
  }

  @override
  bool shouldRepaint(QrPatternPainter oldDelegate) => false;
}
