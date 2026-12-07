import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SwapKeychainAccessDeclined implements Exception {
  const SwapKeychainAccessDeclined();
}

bool isMacOsKeychainAccessDeclined(Object error) =>
    defaultTargetPlatform == TargetPlatform.macOS &&
    error is PlatformException &&
    error.code == 'Unexpected security result code' &&
    error.details == -128; // errSecUserCanceled

/// Swap startup and recovery may both request macOS Keychain access while
/// opening the screen. Let the first operation finish before another can
/// prompt, and honor a decline until the user requests another attempt.
class SwapKeychainAccess {
  Future<void> _tail = Future<void>.value();
  final Set<String> _declinedWallets = {};

  bool allowRetry(String walletId) => _declinedWallets.remove(walletId);

  Future<T> run<T>(String walletId, Future<T> Function() action) {
    if (defaultTargetPlatform != TargetPlatform.macOS) return action();
    final result = _tail.then((_) async {
      if (_declinedWallets.contains(walletId)) {
        throw const SwapKeychainAccessDeclined();
      }
      try {
        return await action();
      } on PlatformException catch (error) {
        if (!isMacOsKeychainAccessDeclined(error)) rethrow;
        _declinedWallets.add(walletId);
        throw const SwapKeychainAccessDeclined();
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}
