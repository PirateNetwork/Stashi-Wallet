import 'dart:convert';

enum PassphraseStrength { weak, fair, good, strong, veryStrong }

/// Creation/change requirements from Rust's `AppPassphrase::validate`.
///
/// Do not use this policy to verify an existing credential. Verification must
/// pass the original string unchanged to the native credential verifier.
abstract final class AppPassphrasePolicy {
  static const minimumUtf8Bytes = 12;

  static bool hasMinimumLength(String passphrase) =>
      utf8.encode(passphrase).length >= minimumUtf8Bytes;

  static bool isPalindrome(String passphrase) {
    if (passphrase.isEmpty) return false;
    // Rust's `chars()` iterates Unicode scalar values, not UTF-16 code units.
    return passphrase ==
        String.fromCharCodes(passphrase.runes.toList().reversed);
  }

  static bool acceptsNewPassphrase(String passphrase) =>
      hasMinimumLength(passphrase) && !isPalindrome(passphrase);

  /// An advisory composition rating, not an entropy estimate or acceptance gate.
  static PassphraseStrength strength(String passphrase) {
    if (passphrase.isEmpty) return PassphraseStrength.weak;

    final length = passphrase.runes.length;
    var score = 0;
    if (length >= 8) score++;
    if (length >= 12) score++;
    if (length >= 16) score++;
    if (RegExp('[a-z]').hasMatch(passphrase)) score++;
    if (RegExp('[A-Z]').hasMatch(passphrase)) score++;
    if (RegExp('[0-9]').hasMatch(passphrase)) score++;
    if (RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(passphrase)) score++;

    if (score <= 2) return PassphraseStrength.weak;
    if (score <= 4) return PassphraseStrength.fair;
    if (score <= 5) return PassphraseStrength.good;
    if (score <= 6) return PassphraseStrength.strong;
    return PassphraseStrength.veryStrong;
  }
}
