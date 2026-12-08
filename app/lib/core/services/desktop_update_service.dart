import 'dart:convert';
import 'dart:ffi' show Abi, AllocatorAlloc, Uint8, Uint32Pointer;
import 'dart:io';

import '../security/release_verification_service.dart';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart';

import '../ffi/ffi_bridge.dart';
import '../i18n/arb_text_localizer.dart';

part 'desktop_update_service_asset_selection.dart';

class DesktopReleaseAsset {
  const DesktopReleaseAsset({required this.name, required this.downloadUrl});

  final String name;
  final String downloadUrl;
}

class DesktopReleaseInfo {
  const DesktopReleaseInfo({
    required this.tagName,
    required this.name,
    required this.releaseUrl,
    required this.publishedAt,
    required this.isDraft,
    required this.isPrerelease,
    required this.assets,
  });

  final String tagName;
  final String name;
  final String releaseUrl;
  final DateTime? publishedAt;
  final bool isDraft;
  final bool isPrerelease;
  final List<DesktopReleaseAsset> assets;
}

enum DesktopUpdateAssetKind {
  windowsInstaller,
  windowsInstallerManual,
  windowsPortableZip,
  macDmg,
  linuxAppImage,
  linuxDeb,
  linuxDebManual,
  linuxFlatpak,
  macDmgManual,
}

enum DesktopUpdateStage { downloading, verifying, openingInstaller, installing }

class DesktopUpdateCandidate {
  const DesktopUpdateCandidate({
    required this.currentVersion,
    required this.release,
    required this.asset,
    required this.assetKind,
  });

  final String currentVersion;
  final DesktopReleaseInfo release;
  final DesktopReleaseAsset asset;
  final DesktopUpdateAssetKind assetKind;

  bool get canInstallAutomatically => switch (assetKind) {
    DesktopUpdateAssetKind.macDmgManual ||
    DesktopUpdateAssetKind.windowsInstallerManual ||
    DesktopUpdateAssetKind.windowsPortableZip ||
    DesktopUpdateAssetKind.linuxDebManual ||
    DesktopUpdateAssetKind.linuxFlatpak => false,
    _ => true,
  };
}

enum DesktopUpdateLaunchResult { installerStarted, packageInstalled }

enum _LinuxInstallMode { appImage, flatpak, systemPackage, unknown }

/// Checks GitHub releases and hands verified updates to the desktop installer.
class DesktopUpdateService {
  DesktopUpdateService._();

  static final DesktopUpdateService instance = DesktopUpdateService._();
  static final _DesktopUpdateAssetSelectionHelper _assetSelection =
      _DesktopUpdateAssetSelectionHelper();

  @visibleForTesting
  static ({DesktopReleaseAsset asset, DesktopUpdateAssetKind kind})?
  selectLinuxAssetForTesting(
    List<DesktopReleaseAsset> assets, {
    required Abi abi,
    DesktopUpdateAssetKind installedKind = DesktopUpdateAssetKind.linuxDeb,
  }) => _assetSelection.selectLinuxAsset(
    assets,
    abi: abi,
    installMode: switch (installedKind) {
      DesktopUpdateAssetKind.linuxAppImage => _LinuxInstallMode.appImage,
      DesktopUpdateAssetKind.linuxFlatpak => _LinuxInstallMode.flatpak,
      DesktopUpdateAssetKind.linuxDebManual => _LinuxInstallMode.unknown,
      _ => _LinuxInstallMode.systemPackage,
    },
  );

  @visibleForTesting
  static DesktopUpdateAssetKind? selectMacAssetKindForTesting(
    List<DesktopReleaseAsset> assets,
  ) => _assetSelection.selectMacAsset(assets)?.kind;

  @visibleForTesting
  static DesktopUpdateAssetKind? selectWindowsAssetKindForTesting(
    List<DesktopReleaseAsset> assets, {
    required bool isRegisteredInstallation,
  }) => _assetSelection
      .selectWindowsAsset(
        assets,
        isRegisteredInstallation: isRegisteredInstallation,
      )
      ?.kind;

  static const String _releaseApiUrl =
      'https://api.github.com/repos/PirateNetwork/Stashi-Wallet/releases';
  static const Duration minimumReleaseAge = Duration(hours: 1);
  static const Duration _networkTimeout = Duration(seconds: 25);

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<String> currentAppVersion() async {
    final info = await PackageInfo.fromPlatform();
    final raw = info.version.trim();
    return raw.isEmpty ? '0.0.0' : raw;
  }

  Future<DesktopUpdateCandidate?> checkForCurrentVersionUpdate() async {
    final version = await currentAppVersion();
    return checkForUpdate(currentVersion: version);
  }

  Future<DesktopUpdateCandidate?> checkForUpdate({
    required String currentVersion,
  }) async {
    if (!isDesktop) {
      return null;
    }

    final isRegisteredWindowsInstallation =
        Platform.isWindows &&
        await _assetSelection.isRegisteredWindowsInstallation();
    final release = newestEligibleRelease(
      await _fetchReleases(),
      DateTime.now().toUtc(),
      supportsAssets: (assets) =>
          _assetSelection.selectBestAsset(
            assets,
            isRegisteredWindowsInstallation: isRegisteredWindowsInstallation,
          ) !=
          null,
    );
    if (release == null) {
      return null;
    }

    if (compareVersions(release.tagName, currentVersion) <= 0) {
      return null;
    }

    final selection = _assetSelection.selectBestAsset(
      release.assets,
      isRegisteredWindowsInstallation: isRegisteredWindowsInstallation,
    );
    if (selection == null) {
      return null;
    }

    return DesktopUpdateCandidate(
      currentVersion: currentVersion,
      release: release,
      asset: selection.asset,
      assetKind: selection.kind,
    );
  }

  Future<DesktopUpdateLaunchResult> launchUpdate(
    DesktopUpdateCandidate candidate, {
    ValueChanged<DesktopUpdateStage>? onStage,
  }) async {
    if (!candidate.canInstallAutomatically) {
      throw StateError('This desktop package requires manual installation');
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$')
        .hasMatch(candidate.asset.name)) {
      throw const FormatException('Invalid release asset filename');
    }
    if (!isOfficialReleaseAssetUrl(
      candidate.asset.downloadUrl,
      tagName: candidate.release.tagName,
      assetName: candidate.asset.name,
    )) {
      throw const FormatException(
        'Update asset is not an official release URL',
      );
    }
    final tempDir = await Directory.systemTemp.createTemp(
      'pirate_wallet_update_',
    );
    final downloadFile = File(
      '${tempDir.path}${Platform.pathSeparator}${candidate.asset.name}',
    );
    try {
      onStage?.call(DesktopUpdateStage.downloading);
      await _downloadToFile(candidate.asset.downloadUrl, downloadFile);
      onStage?.call(DesktopUpdateStage.verifying);
      await _verifyDownloadedAsset(candidate, downloadFile);
      onStage?.call(
        candidate.assetKind == DesktopUpdateAssetKind.linuxDeb
            ? DesktopUpdateStage.installing
            : DesktopUpdateStage.openingInstaller,
      );
      final result = await _launchVerifiedUpdate(candidate, downloadFile);
      if (result == DesktopUpdateLaunchResult.packageInstalled) {
        await _deleteStagingDirectory(tempDir);
      }
      return result;
    } catch (_) {
      // No installer has taken ownership of the staging directory on failure.
      await _deleteStagingDirectory(tempDir);
      rethrow;
    }
  }

  Future<void> _deleteStagingDirectory(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Temporary files must not change the outcome of an installation.
    }
  }

  Future<DesktopUpdateLaunchResult> _launchVerifiedUpdate(
    DesktopUpdateCandidate candidate,
    File downloadFile,
  ) async {
    switch (candidate.assetKind) {
      case DesktopUpdateAssetKind.windowsInstaller:
        if (!await _assetSelection.isRegisteredWindowsInstallation()) {
          throw StateError(
            'The running copy is not the registered installation',
          );
        }
        await Process.start(
          downloadFile.path,
          const <String>[],
          workingDirectory: downloadFile.parent.path,
          mode: ProcessStartMode.detached,
        );
        return DesktopUpdateLaunchResult.installerStarted;
      case DesktopUpdateAssetKind.linuxAppImage:
        await _launchLinuxAppImageUpdater(downloadFile.path);
        return DesktopUpdateLaunchResult.installerStarted;
      case DesktopUpdateAssetKind.linuxDeb:
        await _installLinuxDeb(downloadFile);
        return DesktopUpdateLaunchResult.packageInstalled;
      case DesktopUpdateAssetKind.linuxFlatpak:
      case DesktopUpdateAssetKind.linuxDebManual:
      case DesktopUpdateAssetKind.macDmgManual:
      case DesktopUpdateAssetKind.windowsInstallerManual:
      case DesktopUpdateAssetKind.windowsPortableZip:
        throw StateError('This desktop package requires manual installation');
      case DesktopUpdateAssetKind.macDmg:
        await _launchMacDmgUpdater(downloadFile.path);
        return DesktopUpdateLaunchResult.installerStarted;
    }
  }

  @visibleForTesting
  static bool isOfficialReleaseAssetUrl(
    String url, {
    required String tagName,
    required String assetName,
  }) {
    if (!RegExp(r'^v?\d+\.\d+\.\d+(?:\+[0-9A-Za-z.-]+)?$').hasMatch(tagName) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(assetName)) {
      return false;
    }
    // Keep legacy release links valid without trusting other GitHub projects.
    return const ['Stashi-Wallet', 'Pirate-Unified-Light-Wallet'].any(
      (repository) =>
          url ==
          'https://github.com/PirateNetwork/$repository/releases/download/$tagName/$assetName',
    );
  }

  @visibleForTesting
  static DesktopReleaseInfo? newestEligibleRelease(
    List<DesktopReleaseInfo> releases,
    DateTime now, {
    required bool Function(List<DesktopReleaseAsset>) supportsAssets,
  }) {
    final ordered = releases.toList()
      ..sort((a, b) => compareVersions(b.tagName, a.tagName));
    for (final release in ordered) {
      if (release.isDraft || release.isPrerelease) {
        continue;
      }
      if (!RegExp(r'^v?\d+\.\d+\.\d+(?:\+[0-9A-Za-z.-]+)?$')
          .hasMatch(release.tagName)) {
        continue;
      }
      if (!supportsAssets(release.assets)) continue;
      final publishedAt = release.publishedAt?.toUtc();
      if (publishedAt == null) {
        continue;
      }
      if (now.difference(publishedAt) < minimumReleaseAge) {
        continue;
      }
      return release;
    }
    return null;
  }

  Future<List<DesktopReleaseInfo>> _fetchReleases() async {
    final body = await FfiBridge.fetchExternalText(
      url: _releaseApiUrl,
      accept: 'application/vnd.github+json',
      userAgent: 'StashiWallet-DesktopUpdater',
    ).timeout(_networkTimeout);
    final json = jsonDecode(body);
    if (json is! List) {
      throw Exception('Unexpected releases payload');
    }

    final releases = <DesktopReleaseInfo>[];
    for (final entry in json.whereType<Map<String, dynamic>>()) {
      final assets = <DesktopReleaseAsset>[];
      final rawAssets = entry['assets'];
      if (rawAssets is List) {
        for (final asset in rawAssets.whereType<Map<String, dynamic>>()) {
          final name = asset['name']?.toString() ?? '';
          final url = asset['browser_download_url']?.toString() ?? '';
          if (name.isEmpty || url.isEmpty) {
            continue;
          }
          assets.add(DesktopReleaseAsset(name: name, downloadUrl: url));
        }
      }

      final publishedRaw = entry['published_at']?.toString();
      releases.add(
        DesktopReleaseInfo(
          tagName: entry['tag_name']?.toString() ?? '',
          name: entry['name']?.toString() ?? '',
          releaseUrl: entry['html_url']?.toString() ?? '',
          publishedAt: publishedRaw == null || publishedRaw.isEmpty
              ? null
              : DateTime.tryParse(publishedRaw),
          isDraft: entry['draft'] == true,
          isPrerelease: entry['prerelease'] == true,
          assets: assets,
        ),
      );
    }
    return releases;
  }

  Future<void> _verifyDownloadedAsset(
    DesktopUpdateCandidate candidate,
    File destination,
  ) async {
    final actual = await _hashFile(destination);
    final verification = await ReleaseVerificationService(
      loadLocalArtifacts: () async => [
        LocalReleaseArtifact(
          path: destination.path,
          name: candidate.asset.name,
          sha256: actual,
        ),
      ],
    ).verify(candidate.release.tagName);
    if (verification.status != ReleaseVerificationStatus.match) {
      throw Exception(
        'Update authentication failed: ${verification.reason.name}.',
      );
    }
    // Windows releases intentionally use self-signed Authenticode. Public OS
    // trust is not our release authority: the pinned PGP key above authenticates
    // the exact downloaded bytes before any installer or updater is launched.
  }

  Future<void> _downloadToFile(String url, File destination) async {
    await FfiBridge.downloadExternalToFile(
      url: url,
      destinationPath: destination.path,
      userAgent: 'StashiWallet-DesktopUpdater',
    );
  }

  Future<String> _hashFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  String _shQuote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<void> _checkInstallDirectoryWritable(String installPath) async {
    // Replacing an application requires writing to its parent directory.
    // Check before asking the running wallet to exit.
    final probe = await File(installPath).parent.createTemp('.stashi-update.');
    await probe.delete();
  }

  Future<void> _launchLinuxAppImageUpdater(String appImagePath) async {
    final currentAppImage = _assetSelection.resolveLinuxAppImagePath();
    if (currentAppImage == null) {
      throw Exception(
        'Unable to determine the current AppImage path for in-place update.'.tr,
      );
    }

    await _checkInstallDirectoryWritable(currentAppImage);
    final script = File('${File(appImagePath).parent.path}/update.sh');
    final scriptContents =
        r'''
#!/usr/bin/env bash
set -euo pipefail
NEW_APP=__NEW_APP__
CURRENT_APP=__CURRENT_APP__
WALLET_PID=__WALLET_PID__
notify_fail() {
  if command -v notify-send >/dev/null 2>&1; then
    notify-send 'Stashi Wallet' 'Automatic update failed. Install the update from the official release page.' || true
  fi
  exit 1
}
for ((i = 0; i < 60; i++)); do
  if ! kill -0 "$WALLET_PID" 2>/dev/null; then
    break
  fi
  sleep 1
done
if kill -0 "$WALLET_PID" 2>/dev/null; then
  notify_fail
fi
STAGED_APP=$(mktemp "${CURRENT_APP}.update.XXXXXX") || notify_fail
trap 'rm -f "$STAGED_APP"' EXIT
cp "$NEW_APP" "$STAGED_APP" || notify_fail
chmod +x "$STAGED_APP" || notify_fail
mv -f "$STAGED_APP" "$CURRENT_APP" || notify_fail
unset APPIMAGE APPDIR ARGV0
"$CURRENT_APP" >/dev/null 2>&1 &
rm -f "$NEW_APP" "$0" >/dev/null 2>&1 || true
rmdir "${NEW_APP%/*}" 2>/dev/null || true
'''
            .replaceAll('__NEW_APP__', _shQuote(appImagePath))
            .replaceAll('__CURRENT_APP__', _shQuote(currentAppImage))
            .replaceAll('__WALLET_PID__', pid.toString());
    await script.writeAsString(scriptContents, flush: true);
    await Process.start(
      'bash',
      <String>[script.path],
      workingDirectory: File(currentAppImage).parent.path,
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> _installLinuxDeb(File package) async {
    final packageKit = File('/usr/bin/pkcon');
    final result = packageKit.existsSync()
        ? await Process.run(packageKit.path, [
            '-y',
            'install-local',
            package.path,
          ])
        : await Process.run('/usr/bin/pkexec', [
            '/usr/bin/apt-get',
            'install',
            '-y',
            package.path,
          ]);
    if (result.exitCode != 0) {
      throw StateError('The package manager did not complete the update');
    }
  }

  Future<void> _launchMacDmgUpdater(String dmgPath) async {
    final currentExe = File(Platform.resolvedExecutable);
    final appBundle = _resolveMacAppBundlePath(currentExe.path);
    await _checkInstallDirectoryWritable(appBundle);
    final script = File('${File(dmgPath).parent.path}/update.sh');
    final scriptContents =
        r'''
#!/usr/bin/env bash
set -euo pipefail
DMG_PATH=__DMG_PATH__
CURRENT_APP=__CURRENT_APP__
WALLET_PID=__WALLET_PID__
show_manual() {
  /usr/bin/osascript -e 'display dialog "Automatic update failed. Open the release page to download and install manually." buttons {"OK"} default button "OK"' >/dev/null 2>&1 || true
}
verify_bundle() {
  codesign --verify --deep --strict --verbose=2 "$1" >/dev/null 2>&1 && spctl --assess --type execute -v "$1" >/dev/null 2>&1
}
do_install() {
  local source_app="$1"
  local target_app="$2"
  local staging
  staging=$(mktemp -d "${target_app%/*}/.stashi-update.XXXXXX") || return 1
  if ! cp -R "$source_app" "$staging/new.app" ||
     ! verify_bundle "$staging/new.app" ||
     ! mv "$target_app" "$staging/previous.app"; then
    rm -rf "$staging"
    return 1
  fi
  if ! mv "$staging/new.app" "$target_app"; then
    if mv "$staging/previous.app" "$target_app"; then
      rm -rf "$staging"
    fi
    return 1
  fi
  rm -rf "$staging"
  open "$target_app" >/dev/null 2>&1 || true
  return 0
}
for ((i = 0; i < 60; i++)); do
  if ! kill -0 "$WALLET_PID" 2>/dev/null; then
    break
  fi
  sleep 1
done
if kill -0 "$WALLET_PID" 2>/dev/null; then
  show_manual
  exit 1
fi
MOUNT_POINT=$(mktemp -d "${DMG_PATH%/*}/volume.XXXXXX")
if ! hdiutil attach "$DMG_PATH" -nobrowse -readonly -mountpoint "$MOUNT_POINT" >/dev/null; then
  open "$DMG_PATH" >/dev/null 2>&1 || true
  show_manual
  exit 0
fi
trap 'hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || true; rmdir "$MOUNT_POINT" 2>/dev/null || true' EXIT
SOURCE_APP=""
for bundle in "$MOUNT_POINT"/*.app; do
  if [ -d "$bundle" ]; then
    SOURCE_APP="$bundle"
    break
  fi
done
if [ -z "$SOURCE_APP" ]; then
  open "$DMG_PATH" >/dev/null 2>&1 || true
  show_manual
  exit 0
fi
if ! verify_bundle "$SOURCE_APP"; then
  show_manual
  exit 1
fi
if [ -w "$(dirname "$CURRENT_APP")" ] && do_install "$SOURCE_APP" "$CURRENT_APP"; then
  exit 0
fi
open "$DMG_PATH" >/dev/null 2>&1 || true
show_manual
'''
            .replaceAll('__DMG_PATH__', _shQuote(dmgPath))
            .replaceAll('__CURRENT_APP__', _shQuote(appBundle))
            .replaceAll('__WALLET_PID__', pid.toString());
    await script.writeAsString(scriptContents, flush: true);
    await Process.start('bash', <String>[
      script.path,
    ], mode: ProcessStartMode.detached);
  }

  String _resolveMacAppBundlePath(String executablePath) {
    final normalized = executablePath.replaceAll(String.fromCharCode(92), '/');
    const marker = '.app/Contents/MacOS/';
    final index = normalized.indexOf(marker);
    if (index == -1) {
      throw const FormatException('Could not locate the current app bundle');
    }
    return normalized.substring(0, index + '.app'.length);
  }

  @visibleForTesting
  static int compareVersions(String left, String right) {
    final a = _SimpleSemver.parse(left);
    final b = _SimpleSemver.parse(right);
    return a.compareTo(b);
  }
}

class _SimpleSemver implements Comparable<_SimpleSemver> {
  const _SimpleSemver({
    required this.major,
    required this.minor,
    required this.patch,
    this.prerelease = const [],
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  factory _SimpleSemver.parse(String raw) {
    final normalized = raw
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp('^v'), '')
        .split('+')
        .first
        .split('-')
        .first;
    final parts = normalized.split('.');

    int parsePart(int index) {
      if (index >= parts.length) {
        return 0;
      }
      return int.tryParse(parts[index]) ?? 0;
    }

    return _SimpleSemver(
      major: parsePart(0),
      minor: parsePart(1),
      patch: parsePart(2),
      prerelease: raw.split('+').first.contains('-')
          ? raw.split('+').first.split('-').skip(1).join('-').split('.')
          : const [],
    );
  }

  @override
  int compareTo(_SimpleSemver other) {
    final majorCmp = major.compareTo(other.major);
    if (majorCmp != 0) {
      return majorCmp;
    }
    final minorCmp = minor.compareTo(other.minor);
    if (minorCmp != 0) {
      return minorCmp;
    }
    final patchCmp = patch.compareTo(other.patch);
    if (patchCmp != 0) return patchCmp;
    if (prerelease.isEmpty) return other.prerelease.isEmpty ? 0 : 1;
    if (other.prerelease.isEmpty) return -1;
    for (var i = 0; i < prerelease.length && i < other.prerelease.length; i++) {
      final left = prerelease[i];
      final right = other.prerelease[i];
      final a = int.tryParse(left);
      final b = int.tryParse(right);
      final cmp = a != null && b != null
          ? a.compareTo(b)
          : a != null
          ? -1
          : b != null
          ? 1
          : left.compareTo(right);
      if (cmp != 0) return cmp;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }
}
