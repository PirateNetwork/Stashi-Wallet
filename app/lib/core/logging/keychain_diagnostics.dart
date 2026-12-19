import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'debug_event_log.dart';
import 'debug_log_controller.dart';

/// Record timing and numeric Darwin errors without account names, stored
/// values, executable paths or exception messages.
enum KeychainOperation {
  readTransport,
  writeTransport,
  readPendingUpdates,
  readSwapState,
  writeSwapState,
  readSwapCredentials;

  Future<T> run<T>(Future<T> Function() action) async {
    if (!Platform.isMacOS || !DebugLogController.isEnabled) return action();
    final timer = Stopwatch()..start();
    Object? failure;
    var found = false;
    try {
      final result = await action();
      found = result != null;
      return result;
    } catch (error) {
      failure = error;
      rethrow;
    } finally {
      unawaited(
        appendDebugEvent(
          id: 'macos_keychain',
          message: 'Keychain operation completed',
          fields: {
            'data': {
              ...diagnostics(timer.elapsed, failure),
              if (this == readTransport) ...{
                if (failure == null) 'found': found,
                'translocated': Platform.resolvedExecutable.contains(
                  '/AppTranslocation/',
                ),
                'mounted_volume': Platform.resolvedExecutable.startsWith(
                  '/Volumes/',
                ),
              },
            },
          },
        ),
      );
    }
  }

  Map<String, Object> diagnostics(Duration elapsed, Object? failure) => {
    'operation': name,
    'elapsed_ms': elapsed.inMilliseconds,
    'success': failure == null,
    if (failure case PlatformException(
      code: 'Unexpected security result code',
      details: final int status,
    ))
      'os_status': status,
  };
}
