import 'package:material_ui/material_ui.dart';

import '../atoms/p_icon.dart';

import 'package:flutter_zxing/flutter_zxing.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../design/deep_space_theme.dart';

typedef QrReaderBuilder = Widget Function(
  ValueChanged<Code> onScan,
  void Function(CameraController?, Exception?) onControllerCreated,
);

/// Returns a QR payload for the caller to validate; never authorises a payment.
/// Camera frames and decoded payloads are not uploaded, saved or logged.
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key, this.readerBuilder});

  @visibleForTesting
  final QrReaderBuilder? readerBuilder;

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen>
    with WidgetsBindingObserver {
  bool _handled = false;
  bool _cameraFailed = false;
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
    if (!mounted) return;
    final active = state == AppLifecycleState.resumed;
    if (_active == active) return;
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

  void _onScan(Code code) {
    if (!mounted ||
        !_active ||
        _handled ||
        _cameraFailed ||
        ModalRoute.of(context)?.isCurrent != true ||
        !code.isValid ||
        code.format != Format.qrCode) {
      return;
    }
    final value = code.text;
    if (value == null || value.trim().isEmpty) return;
    // Preserve the exact payload. Payment/address parsing belongs to the caller.
    _handled = true;
    Navigator.of(context).pop(value);
  }

  void _onControllerCreated(CameraController? controller, Exception? error) {
    if (!mounted || !_active || _handled || error == null) return;
    // Do not expose native error details or QR data in UI messages or logs.
    setState(() => _cameraFailed = true);
  }

  Widget _buildReader() {
    final generation = _generation;
    void onScan(Code code) {
      if (generation == _generation) _onScan(code);
    }

    void onControllerCreated(CameraController? controller, Exception? error) {
      if (generation == _generation) _onControllerCreated(controller, error);
    }

    final builder = widget.readerBuilder;
    if (builder != null) return builder(onScan, onControllerCreated);
    final reader = ReaderWidget(
      key: ValueKey(_generation),
      onScan: onScan,
      onControllerCreated: onControllerCreated,
      codeFormat: Format.qrCode,
      tryHarder: true,
      tryInverted: true,
      scanDelay: const Duration(milliseconds: 200),
      cropPercent: 0.7,
      scannerOverlay: ScannerOverlayBorder(
        cutOutSize: 0.7,
        borderColor: AppColors.accentPrimary,
        borderRadius: 24,
        borderWidth: 2,
      ),
      showGallery: false,
      showToggleCamera: false,
      actionButtonsAlignment: Alignment.bottomCenter,
      actionButtonsPadding: const EdgeInsets.only(bottom: AppSpacing.xl),
      flashOnIcon: Tooltip(
        message: 'Flash'.tr,
        child: const PIcon(Icons.flashlight_on, color: Colors.white),
      ),
      flashOffIcon: Tooltip(
        message: 'Flash'.tr,
        child: const PIcon(Icons.flashlight_off, color: Colors.white),
      ),
    );
    // The camera plugin still reads the SDK Material theme for its controls.
    // ignore: deprecated_member_use
    return MaterialUiCompatibilityBridge(child: reader);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundBase,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundBase,
        foregroundColor: AppColors.textPrimary,
        title: Text('Scan QR code'.tr),
        leading: IconButton(
          tooltip: 'Close'.tr,
          icon: const PIcon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: _cameraFailed
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const PIcon(Icons.no_photography_outlined, size: 48),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'Unable to access the camera. Check camera permission in your device settings, then try again.'
                            .tr,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      FilledButton(
                        onPressed: () => setState(() {
                          _cameraFailed = false;
                          _generation++;
                        }),
                        child: Text('Try again'.tr),
                      ),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Text(
                      'Align the QR code inside the frame.'.tr,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                  Expanded(
                    // Removing the reader releases its camera and decoding
                    // isolate while the application is not active.
                    child: _active ? _buildReader() : const SizedBox.expand(),
                  ),
                ],
              ),
      ),
    );
  }
}
