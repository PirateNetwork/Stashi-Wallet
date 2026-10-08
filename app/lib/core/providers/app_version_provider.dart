import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The installed release version, shared by Settings and desktop window titles.
final appVersionProvider = FutureProvider<String>((ref) => readAppVersion());

Future<String> readAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = info.version.trim();
    return version.isEmpty ? 'Unknown' : 'v$version';
  } catch (_) {
    // Missing metadata must not prevent the wallet window from opening.
    return 'Unknown';
  }
}

String appWindowTitle(String? version) {
  final release = version?.trim();
  if (release == null || release.isEmpty || release == 'Unknown') {
    return 'Stashi Wallet';
  }
  return 'Stashi Wallet $release';
}
