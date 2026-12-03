import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../security/keystore_channel.dart';

/// Reads a swap entry from the pre-Stashi Windows secure storage profile.
Future<String?> readLegacyWindowsSwapEntry(String key) async {
  if (!Platform.isWindows) return null;

  final support = await getApplicationSupportDirectory();
  // path_provider places app support under Roaming AppData using the runner's
  // company and product resource strings. Both changed in the rebrand.
  final legacy = File(
    path.join(
      support.parent.parent.path,
      'Pirate Network',
      'Pirate Unified Wallet',
      'flutter_secure_storage.dat',
    ),
  );
  final List<int> sealed;
  try {
    sealed = await legacy.readAsBytes();
  } on PathNotFoundException {
    return null;
  }

  // The Windows keystore uses the same user-scoped DPAPI operation as the
  // secure storage plugin. The file remains encrypted and read-only.
  final clear = await KeystoreChannel.unsealMasterKey(sealed);
  try {
    final Object? values = jsonDecode(utf8.decode(clear));
    if (values is! Map<String, dynamic>) {
      throw const FormatException();
    }
    final Object? value = values[key];
    if (value == null) return null;
    if (value is String && value.isNotEmpty) return value;
    throw const FormatException();
  } on FormatException {
    // Decoder errors can contain source text from the credential store.
    throw const FormatException('Previous swap storage could not be read.');
  }
}
