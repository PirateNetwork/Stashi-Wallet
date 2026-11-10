import 'package:flutter/foundation.dart';

/// Whether atomic swaps are exposed by this build.
///
/// Enable the full Swap and Trade screens in a testing build with
/// `--dart-define=STASHI_ENABLE_SWAPS=true`. Ordinary releases remain disabled
/// until the swap flow has been validated. Runtime privacy checks still apply.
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
