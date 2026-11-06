import 'package:flutter/foundation.dart';

/// Whether atomic swaps are exposed by this build.
///
/// Keep disabled for release builds until the swap flow has been validated.
const bool kAtomicSwapsEnabled = false;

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
