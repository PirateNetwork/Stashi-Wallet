import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/logging/keychain_diagnostics.dart';
import 'package:pirate_wallet/core/security/app_secure_storage.dart';

void main() {
  test(
    'Keychain diagnostics include only numeric Darwin status and timing',
    () {
      final event = KeychainOperation.readTransport.diagnostics(
        const Duration(milliseconds: 821),
        PlatformException(
          code: 'Unexpected security result code',
          details: -128,
          message: 'private account',
        ),
      );
      expect(event, {
        'operation': 'readTransport',
        'elapsed_ms': 821,
        'success': false,
        'os_status': -128,
      });
      expect(
        KeychainOperation.writeTransport.diagnostics(
          Duration.zero,
          PlatformException(code: 'private', details: 'private'),
        ),
        {'operation': 'writeTransport', 'elapsed_ms': 0, 'success': false},
      );
    },
  );

  test('portable macOS builds use the standard Keychain', () {
    expect(appMacOsSecureStorageOptions.usesDataProtectionKeychain, isFalse);
  });

  test('application secure storage construction stays centralized', () {
    final directConstructors = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where(
          (file) => !file.path
              .replaceAll(r'\', '/')
              .endsWith('core/security/app_secure_storage.dart'),
        )
        .where(
          (file) =>
              RegExp(r'FlutterSecureStorage\s*\(')
                  .hasMatch(file.readAsStringSync()),
        )
        .map((file) => file.path)
        .toList();

    expect(
      directConstructors,
      isEmpty,
      reason: 'Use appSecureStorage so every platform follows one policy.',
    );
  });
}
