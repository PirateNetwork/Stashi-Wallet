import 'package:flutter/foundation.dart';

/// Whether atomic swaps are exposed by this build.
///
/// Release packaging passes `--dart-define=STASHI_ENABLE_SWAPS=true`.
/// Standalone Flutter builds can use the same flag. Swap startup still
/// requires a network policy that the bundled engine can enforce.
// ignore: do_not_use_environment
const bool kAtomicSwapsEnabled = bool.fromEnvironment('STASHI_ENABLE_SWAPS');

bool get kKdfReloadedPreviewEnabled =>
    kDebugMode &&
    // The preview is an explicit local build option.
    // ignore: do_not_use_environment
    const bool.fromEnvironment('STASHI_KDF_RELOADED_PREVIEW') &&
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };
