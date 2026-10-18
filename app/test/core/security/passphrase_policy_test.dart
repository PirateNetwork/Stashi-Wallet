import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/passphrase_policy.dart';

void main() {
  test('new credential policy mirrors native UTF-8 and scalar validation', () {
    for (final entry in {
      '': false,
      'short': false,
      '12345678901': false,
      'abcdefghijkl': true,
      'MyPassword123!': true,
      'SecurePass12345': true,
      'abccbaabccba': false,
      'aaaaaaaaaaaa': false,
      'Ab1!😀!1bA': false,
      '😀😃😄': true,
      '海洋星空': true,
      'Ab1!xééé': false,
      'Ab1!éééé': true,
      '  passphrase  ': true,
      '            ': false,
    }.entries) {
      expect(
        AppPassphrasePolicy.acceptsNewPassphrase(entry.key),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test(
    'passphrase rating is guidance rather than an extra acceptance gate',
    () {
      expect(
        AppPassphrasePolicy.strength('abcdefghijkl'),
        PassphraseStrength.fair,
      );
      expect(AppPassphrasePolicy.acceptsNewPassphrase('abcdefghijkl'), isTrue);
      expect(AppPassphrasePolicy.strength('Abcd123!'), PassphraseStrength.good);
      expect(AppPassphrasePolicy.acceptsNewPassphrase('Abcd123!'), isFalse);
    },
  );

  test(
    'policy does not trim or normalise a passphrase before measuring it',
    () {
      // NFC e-acute is 2 UTF-8 bytes; NFD e + combining acute is 3 bytes.
      expect(AppPassphrasePolicy.hasMinimumLength('abcdeééé'), isFalse);
      expect(AppPassphrasePolicy.hasMinimumLength('abcdeééé'), isTrue);
      expect(AppPassphrasePolicy.hasMinimumLength(' abcdefghij '), isTrue);
      expect(AppPassphrasePolicy.hasMinimumLength('abcdefghij'), isFalse);
    },
  );
}
