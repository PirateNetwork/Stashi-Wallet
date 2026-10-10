import 'package:flutter/material.dart';
import 'package:flutter_zxing/flutter_zxing.dart';

// Local patch: preserve the SDK API without bundling proprietary ML Kit.
class QrCodeReaderOverlay extends StatefulWidget {
  const QrCodeReaderOverlay({super.key});

  static Future<String?> show(BuildContext context) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrCodeReaderOverlay()),
    );
  }

  @override
  State<QrCodeReaderOverlay> createState() => _QrCodeReaderOverlayState();
}

class _QrCodeReaderOverlayState extends State<QrCodeReaderOverlay>
    with WidgetsBindingObserver {
  bool _handled = false;
  bool _failed = false;
  bool _active = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (!mounted || _active == active) return;
    setState(() {
      _active = active;
      _generation++;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR code')),
      body: !_active
          ? const SizedBox.expand()
          : _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Unable to access the camera. Check camera permission in your device settings.',
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _failed = false;
                      _generation++;
                    }),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            )
          : ReaderWidget(
              key: ValueKey(generation),
              codeFormat: Format.qrCode,
              showGallery: false,
              showToggleCamera: false,
              onControllerCreated: (_, error) {
                if (mounted &&
                    generation == _generation &&
                    _active &&
                    !_handled &&
                    error != null) {
                  setState(() => _failed = true);
                }
              },
              onScan: (code) {
                if (!mounted ||
                    generation != _generation ||
                    !_active ||
                    _handled ||
                    _failed ||
                    ModalRoute.of(context)?.isCurrent != true ||
                    !code.isValid ||
                    code.format != Format.qrCode ||
                    code.text == null ||
                    code.text!.trim().isEmpty)
                  return;
                _handled = true;
                Navigator.of(context).pop(code.text);
              },
            ),
    );
  }
}
