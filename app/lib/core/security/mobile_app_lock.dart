import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Bridges real background/device-lock transitions to the app's auth session.
/// Transient inactive events include the keyboard and biometric system prompts.
class MobileAppLock extends ChangeNotifier {
  MobileAppLock({
    required this.lockApp,
    required this.setForeground,
    this.channel = const MethodChannel('com.pirate.wallet/security'),
  });

  final Future<void> Function() lockApp;
  final ValueChanged<bool> setForeground;
  final MethodChannel channel;
  bool _obscured = true;
  bool _resumed = false;
  bool _disposed = false;
  int _checkGeneration = 0;

  bool get obscured => _obscured;

  void initialize(AppLifecycleState? state) {
    channel.setMethodCallHandler((call) async {
      if (_disposed) return;
      if (call.method == 'deviceLocked') {
        _checkGeneration++;
        setForeground(false);
        _setObscured(true);
        await _lock();
      }
    });
    handleLifecycle(state ?? AppLifecycleState.resumed);
  }

  void handleLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    switch (state) {
      case AppLifecycleState.resumed:
        // Biometric prompts can take focus without backgrounding the app.
        // Do not invalidate their completion with a redundant native check.
        if (_resumed && !_obscured) return;
        _resumed = true;
        setForeground(false);
        _setObscured(true);
        unawaited(_checkDevice(++_checkGeneration));
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        final leavingForeground = _resumed;
        _resumed = false;
        _checkGeneration++;
        setForeground(false);
        _setObscured(true);
        if (leavingForeground) unawaited(_lock());
      case AppLifecycleState.inactive:
        // Do not revoke a biometric prompt merely because it owns focus.
        break;
    }
  }

  Future<void> _checkDevice(int generation) async {
    try {
      final result = await channel.invokeMapMethod<String, bool>(
        'getDeviceLockState',
      );
      if (_disposed || !_resumed || generation != _checkGeneration) return;
      if (result == null) throw StateError('Device lock state unavailable');
      final locked = result['locked'] ?? true;
      if (locked || result['pending'] == true) await _lock();
      if (_disposed || !_resumed || generation != _checkGeneration) return;
      setForeground(!locked);
      _setObscured(locked);
    } catch (_) {
      // A failed native check must never reveal the previous unlocked screen.
      if (_disposed || generation != _checkGeneration) return;
      await _lock();
      // Keep the app covered until a subsequent foreground check succeeds.
    }
  }

  Future<void> _lock() async {
    try {
      await lockApp();
    } catch (_) {
      // The UI/session is revoked synchronously even if backend cleanup fails.
    }
  }

  void _setObscured(bool value) {
    if (_disposed || _obscured == value) return;
    _obscured = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _checkGeneration++;
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
