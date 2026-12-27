import 'package:flutter/foundation.dart';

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
