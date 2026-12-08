part of 'desktop_update_service.dart';

class _DesktopUpdateAssetSelectionHelper {
  ({DesktopReleaseAsset asset, DesktopUpdateAssetKind kind})? selectBestAsset(
    List<DesktopReleaseAsset> assets, {
    required bool isRegisteredWindowsInstallation,
  }) {
    if (Platform.isWindows) {
      return selectWindowsAsset(
        assets,
        isRegisteredInstallation: isRegisteredWindowsInstallation,
      );
    }

    if (Platform.isLinux) {
      return selectLinuxAsset(
        assets,
        abi: Abi.current(),
        installMode: _detectLinuxInstallMode(),
      );
    }

    if (Platform.isMacOS) {
      return selectMacAsset(assets);
    }

    return null;
  }

  ({DesktopReleaseAsset asset, DesktopUpdateAssetKind kind})?
  selectWindowsAsset(
    List<DesktopReleaseAsset> assets, {
    required bool isRegisteredInstallation,
  }) {
    DesktopReleaseAsset? preferred(bool Function(DesktopReleaseAsset) matches) {
      DesktopReleaseAsset? unsigned;
      for (final asset in assets.where(matches)) {
        if (!isUnsignedAsset(asset.name)) return asset;
        unsigned ??= asset;
      }
      return unsigned;
    }

    final installer = preferred(_isWindowsInstallerAsset);
    if (isRegisteredInstallation && installer != null) {
      return (asset: installer, kind: DesktopUpdateAssetKind.windowsInstaller);
    }
    final portable = preferred(_isWindowsPortableAsset);
    if (portable != null) {
      return (asset: portable, kind: DesktopUpdateAssetKind.windowsPortableZip);
    }
    return installer == null
        ? null
        : (
            asset: installer,
            kind: DesktopUpdateAssetKind.windowsInstallerManual,
          );
  }

  Future<bool> isRegisteredWindowsInstallation() async {
    if (!Platform.isWindows) return false;
    final installedPath = using((arena) {
      // scripts/windows-installer.iss registers a per-user 64-bit installation
      // under this AppId. Inno Setup upgrades that folder by default.
      final key = arena.pcwstr(
        r'Software\Microsoft\Windows\CurrentVersion\Uninstall\{8A65B5A7-79A4-4EBF-A89E-9B8F745FA96F}_is1',
      );
      final value = arena.pcwstr('Inno Setup: App Path');
      final flags = RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY;
      final byteCount = arena<DWORD>();
      final status = RegGetValue(
        HKEY_CURRENT_USER,
        key,
        value,
        flags,
        null,
        null,
        byteCount,
      );
      if (status != ERROR_SUCCESS || byteCount.value == 0) return null;
      final data = arena<Uint8>(byteCount.value);
      final read = RegGetValue(
        HKEY_CURRENT_USER,
        key,
        value,
        flags,
        null,
        data.cast(),
        byteCount,
      );
      return read == ERROR_SUCCESS ? data.cast<Utf16>().toDartString() : null;
    });
    if (installedPath == null || installedPath.isEmpty) return false;
    try {
      return await FileSystemEntity.identical(
        path.join(installedPath, 'Stashi Wallet.exe'),
        Platform.resolvedExecutable,
      );
    } on FileSystemException {
      return false;
    }
  }

  ({DesktopReleaseAsset asset, DesktopUpdateAssetKind kind})? selectMacAsset(
    List<DesktopReleaseAsset> assets,
  ) {
    DesktopReleaseAsset? manual;
    for (final asset in assets.where(_isMacDmgAsset)) {
      // Only the accepted notarization job publishes this filename.
      if (asset.name == 'Stashi-Wallet-macos.dmg') {
        return (asset: asset, kind: DesktopUpdateAssetKind.macDmg);
      }
      manual ??= asset;
    }
    return manual == null
        ? null
        : (asset: manual, kind: DesktopUpdateAssetKind.macDmgManual);
  }

  ({DesktopReleaseAsset asset, DesktopUpdateAssetKind kind})? selectLinuxAsset(
    List<DesktopReleaseAsset> assets, {
    required Abi abi,
    required _LinuxInstallMode installMode,
  }) {
    // Never offer a binary from another CPU family. In particular, the legacy
    // architecture-neutral Flatpak filename was only ever built for x86-64.
    if (abi != Abi.linuxX64 && abi != Abi.linuxArm64) return null;

    DesktopReleaseAsset? preferLinux(
      bool Function(DesktopReleaseAsset asset) format,
    ) {
      for (final asset in assets) {
        if (format(asset) &&
            _matchesLinuxArchitecture(asset.name, abi) &&
            !isUnsignedAsset(asset.name)) {
          return asset;
        }
      }
      for (final asset in assets) {
        if (format(asset) && _matchesLinuxArchitecture(asset.name, abi)) {
          return asset;
        }
      }
      return null;
    }

    final appImage = preferLinux(_isLinuxAppImageAsset);
    final deb = preferLinux(_isLinuxDebAsset);
    final flatpak = preferLinux(_isLinuxFlatpakAsset);
    switch (installMode) {
      case _LinuxInstallMode.appImage:
        return appImage == null
            ? null
            : (asset: appImage, kind: DesktopUpdateAssetKind.linuxAppImage);
      case _LinuxInstallMode.flatpak:
        return flatpak == null
            ? null
            : (asset: flatpak, kind: DesktopUpdateAssetKind.linuxFlatpak);
      case _LinuxInstallMode.systemPackage:
        return deb == null
            ? null
            : (asset: deb, kind: DesktopUpdateAssetKind.linuxDeb);
      case _LinuxInstallMode.unknown:
        return deb == null
            ? null
            : (asset: deb, kind: DesktopUpdateAssetKind.linuxDebManual);
    }
  }

  bool _matchesLinuxArchitecture(String name, Abi abi) {
    final lower = name.toLowerCase();
    final x64 = RegExp(r'(^|[._-])(amd64|x86_64|x64)(?=[._-]|$)')
        .hasMatch(lower);
    final arm64 = RegExp(r'(^|[._-])(arm64|aarch64)(?=[._-]|$)')
        .hasMatch(lower);
    if (x64 && arm64) return false;
    if (abi == Abi.linuxArm64) return arm64;
    if (abi == Abi.linuxX64) {
      return x64 || lower == 'stashi-wallet.flatpak';
    }
    return false;
  }

  bool isUnsignedAsset(String name) {
    return name.toLowerCase().contains('unsigned');
  }

  bool _isWindowsInstallerAsset(DesktopReleaseAsset asset) {
    final lower = asset.name.toLowerCase();
    return lower.endsWith('.exe') &&
        (lower.contains('installer') || lower.contains('setup'));
  }

  bool _isWindowsPortableAsset(DesktopReleaseAsset asset) {
    final lower = asset.name.toLowerCase();
    return lower.endsWith('.zip') && lower.contains('portable');
  }

  bool _isLinuxAppImageAsset(DesktopReleaseAsset asset) {
    return asset.name.toLowerCase().endsWith('.appimage');
  }

  bool _isLinuxDebAsset(DesktopReleaseAsset asset) {
    return asset.name.toLowerCase().endsWith('.deb');
  }

  bool _isLinuxFlatpakAsset(DesktopReleaseAsset asset) {
    return asset.name.toLowerCase().endsWith('.flatpak');
  }

  bool _isMacDmgAsset(DesktopReleaseAsset asset) {
    return asset.name.toLowerCase().endsWith('.dmg');
  }

  _LinuxInstallMode _detectLinuxInstallMode() {
    final env = Platform.environment;
    final executable = Platform.resolvedExecutable;
    if (env.containsKey('FLATPAK_ID') || executable.startsWith('/app/')) {
      return _LinuxInstallMode.flatpak;
    }
    final appImage = env['APPIMAGE'];
    if (appImage != null && appImage.isNotEmpty) {
      return _LinuxInstallMode.appImage;
    }
    if (executable.toLowerCase().endsWith('.appimage')) {
      return _LinuxInstallMode.appImage;
    }
    if (executable == '/usr/bin/stashi-wallet') {
      return _LinuxInstallMode.systemPackage;
    }
    return _LinuxInstallMode.unknown;
  }

  String? resolveLinuxAppImagePath() {
    final envPath = Platform.environment['APPIMAGE'];
    if (envPath != null && envPath.isNotEmpty) {
      return envPath;
    }
    final executable = Platform.resolvedExecutable;
    if (executable.toLowerCase().endsWith('.appimage')) {
      return executable;
    }
    return null;
  }
}
