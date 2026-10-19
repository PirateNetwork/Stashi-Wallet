// Screenshot and screen recording protection
//
// Prevents screenshots when viewing sensitive data like seed phrases

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'screenshot_preference_store.dart';

/// Screenshot protection manager
class ScreenshotProtection {
  static const MethodChannel _channel = MethodChannel(
    'com.pirate.wallet/security',
  );

  static bool _isProtected = false;
  static int _activeScopes = 0;
  static Future<void> _pending = Future<void>.value();
  static Future<void>? _initialization;
  static ScreenshotPreferenceStore _store = const ScreenshotPreferenceStore();
  static final ValueNotifier<bool> _captureAllowed = ValueNotifier(false);

  /// False unless the user has explicitly allowed capture on this device.
  static bool get captureAllowed => _captureAllowed.value;

  static ValueListenable<bool> get captureAllowedListenable => _captureAllowed;

  /// Load before showing the application. Read failures retain protection.
  static Future<void> initialize() => _initialization ??= _enqueue(() async {
    var allowed = false;
    try {
      allowed = await _store.read();
    } catch (_) {
      // An unavailable preference must not silently allow sensitive captures.
    }
    if (await _applyDesiredState(captureAllowed: allowed)) {
      _captureAllowed.value = allowed;
    }
  });

  /// Save an explicit choice without releasing any sensitive-screen scopes.
  ///
  /// Grant capture only after native success. Persist revocation first so a
  /// native failure cannot silently restore capture permission after restart.
  static Future<void> setCaptureAllowed({required bool allowed}) async {
    await initialize();
    await _enqueue(() async {
      final previous = captureAllowed;
      if (allowed == previous) {
        if (!await _applyDesiredState()) {
          throw PlatformException(code: 'CAPTURE_PROTECTION_FAILED');
        }
        return;
      }

      if (allowed) {
        if (!await _applyDesiredState(captureAllowed: true)) {
          throw PlatformException(code: 'CAPTURE_PROTECTION_FAILED');
        }
        try {
          await _store.write(allowed: true);
        } catch (_) {
          await _applyDesiredState(captureAllowed: false);
          rethrow;
        }
        _captureAllowed.value = true;
        return;
      }

      await _store.write(allowed: false);
      _captureAllowed.value = false;
      if (!await _applyDesiredState(captureAllowed: false)) {
        throw PlatformException(code: 'CAPTURE_PROTECTION_FAILED');
      }
    });
  }

  /// Hold screenshot protection until the matching disable call.
  static Future<void> enable() async {
    _activeScopes++;
    await _reconcile();
  }

  /// Release one protection scope.
  static Future<void> disable() async {
    if (_activeScopes == 0) {
      await _pending;
      return;
    }
    _activeScopes--;
    await _reconcile();
  }

  static Future<void> _reconcile() {
    // Platform calls are asynchronous. Serialize them and read the latest scope
    // count when each call runs so a late enable cannot undo a later disable.
    return _enqueue(() async {
      await _applyDesiredState();
    });
  }

  static Future<void> _enqueue(Future<void> Function() operation) {
    final result = _pending.then((_) => operation());
    // A failed setting write must not prevent future screens from being secured.
    _pending = result.catchError((Object _) {});
    return result;
  }

  static Future<bool> _applyDesiredState({bool? captureAllowed}) async {
    final shouldProtect =
        _activeScopes > 0 && !(captureAllowed ?? _captureAllowed.value);
    if (shouldProtect == _isProtected) return true;
    try {
      if (Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isLinux) {
        if (shouldProtect) {
          final enabled = await _channel.invokeMethod(
            'enableScreenshotProtection',
          );
          _isProtected = enabled == true;
          return _isProtected;
        } else {
          final disabled = await _channel.invokeMethod(
            'disableScreenshotProtection',
          );
          if (disabled == true) {
            _isProtected = false;
            return true;
          }
        }
      }
    } on PlatformException catch (_) {
      debugPrint('Screenshot protection could not be updated.');
    } on MissingPluginException catch (_) {
      // Platform channel not implemented on this platform
    }
    return false;
  }

  @visibleForTesting
  static Future<void> resetForTesting({
    ScreenshotPreferenceStore store = const ScreenshotPreferenceStore(),
  }) async {
    await _pending;
    _isProtected = false;
    _activeScopes = 0;
    _captureAllowed.value = false;
    _store = store;
    _initialization = null;
    _pending = Future<void>.value();
  }

  /// Check if currently protected
  static bool get isProtected => _isProtected;

  /// Protect a screen temporarily (auto-disable on dispose)
  static ScreenProtection protect() {
    return ScreenProtection._();
  }
}

/// Screen protection lifecycle manager
class ScreenProtection {
  bool _disposed = false;

  ScreenProtection._() {
    ScreenshotProtection.enable();
  }

  /// Dispose and remove protection
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ScreenshotProtection.disable();
  }
}

/// Widget mixin for automatic screenshot protection
mixin ScreenshotProtectionMixin {
  ScreenProtection? _protection;

  /// Enable protection for this screen
  void enableScreenshotProtection() {
    _protection ??= ScreenshotProtection.protect();
  }

  /// Disable protection
  void disableScreenshotProtection() {
    _protection?.dispose();
    _protection = null;
  }

  /// Call in dispose
  void disposeScreenshotProtection() {
    _protection?.dispose();
    _protection = null;
  }
}
