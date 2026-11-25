#!/usr/bin/env python3
"""Stage the pinned KDF Reloaded release assets used by the Flutter plugin."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.parse


PLATFORM_DIRECTORIES = {
    "windows": "windows/bin",
    "linux": "linux/bin",
    "linux-arm64": "linux/arm64/bin",
    "macos": "macos/bin",
    "ios": "ios",
    "android-aarch64": "android/app/src/main/cpp/libs/arm64-v8a",
    "android-armv7": "android/app/src/main/cpp/libs/armeabi-v7a",
}
STATIC_LIBRARY_PLATFORMS = {"ios", "android-aarch64", "android-armv7"}
SDK_AUTH_SOURCE_SHA256 = "e3c0cd722a044117e56462e342b9c968f8969247f3931425cb9b113b95b8d233"


def configure_stashi_gui(auth: Path) -> None:
    path = auth / "lib/src/auth/auth_service_kdf_extension.dart"
    # Keep the patch tied to the SDK revision in pubspec.lock. A new revision
    # must either expose a GUI setting or be checked before applying the patch.
    source = path.read_bytes().replace(b"\r\n", b"\n")
    anchor = b"      netid: netId,\n"
    patched = anchor + b"      gui: 'Stashi-Wallet',\n"
    original = source.replace(patched, anchor)
    if hashlib.sha256(original).hexdigest() != SDK_AUTH_SOURCE_SHA256:
        raise RuntimeError("The pinned SDK auth source changed. Review the Stashi GUI patch.")
    if source == original:
        temporary = path.with_suffix(".staging")
        temporary.write_bytes(original.replace(anchor, patched))
        temporary.replace(path)


def remove_legacy_libraries(platform: str, sdk: Path) -> None:
    # The SDK tries native libraries before its executable fallback on desktop.
    # Remove older native engines when packaging the official executable.
    libraries = {
        "windows": ("windows/bin/kdflib.dll", "windows/bin/mm2.dll"),
        "linux": ("linux/bin/libkdflib.so", "linux/bin/libkdflib_static.so",
                  "linux/libkdflib.so", "linux/libkdflib_static.so"),
        "macos": ("macos/lib/libkdflib.dylib", "macos/bin/libkdflib.dylib"),
    }
    root = sdk.resolve()
    for relative in libraries.get("linux" if platform == "linux-arm64" else platform, ()):
        path = root / relative
        if not path.resolve().is_relative_to(root):
            raise RuntimeError(f"Engine library is outside the SDK: {relative}")
        path.unlink(missing_ok=True)


def sdk_root(package_config: Path, package_name: str = "komodo_defi_framework") -> Path:
    config = json.loads(package_config.read_text(encoding="utf-8"))
    for package in config["packages"]:
        if package["name"] != package_name:
            continue
        uri = urllib.parse.urlparse(package["rootUri"])
        if uri.scheme == "file":
            raw = urllib.parse.unquote(uri.path)
            if len(raw) > 3 and raw[0] == "/" and raw[2] == ":":
                raw = raw[1:]
            return Path(raw)
        return (package_config.parent / package["rootUri"]).resolve()
    raise RuntimeError(f"Flutter package {package_name} is missing.")


def digest(path: Path) -> str:
    checksum = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def obtain(spec: dict, base_url: str, cache: Path) -> Path:
    path = cache / spec["name"]
    if path.is_file() and digest(path) == spec["sha256"]:
        return path
    cache.mkdir(parents=True, exist_ok=True)
    partial = path.with_name(path.name + ".partial")
    subprocess.run([
        "curl", "--fail", "--location", "--silent", "--show-error",
        "--retry", "5", "--retry-delay", "5", "--connect-timeout", "30",
        "--continue-at", "-", "--output", str(partial),
        urllib.parse.urljoin(base_url, spec["name"]),
    ], check=True)
    if digest(partial) != spec["sha256"]:
        partial.unlink()
        raise RuntimeError(f"KDF Reloaded checksum mismatch: {spec['name']}")
    partial.replace(path)
    return path


def install_file(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(destination.name + ".staging")
    shutil.copyfile(source, temporary)
    temporary.chmod(0o755)
    temporary.replace(destination)


def stage(platform: str, sdk: Path, cache: Path, lock: dict) -> None:
    destination = sdk / PLATFORM_DIRECTORIES[platform]
    destination.mkdir(parents=True, exist_ok=True)
    if platform == "macos":
        # Both CPU architectures belong to macOS and can share one executable.
        slices = [obtain(lock["artifacts"][key], lock["base_url"], cache)
                  for key in ("macos-x64", "macos-arm64")]
        with tempfile.TemporaryDirectory() as temporary:
            universal = Path(temporary) / "kdf"
            subprocess.run(["lipo", "-create", *map(str, slices), "-output", str(universal)], check=True)
            for name in ("kdf", "mm2"):
                install_file(universal, destination / name)
    else:
        spec = lock["artifacts"][platform]
        if platform in STATIC_LIBRARY_PLATFORMS:
            names = ("libkdf.a",)
        elif platform == "windows":
            names = ("kdf.exe", "mm2.exe")
        else:
            names = ("kdf", "mm2")
        source = None
        for name in names:
            existing = destination / name
            if existing.is_file() and digest(existing) == spec["sha256"]:
                source = existing
                break
        if source is None:
            source = obtain(spec, lock["base_url"], cache)
        for name in names:
            target = destination / name
            if not target.is_file() or digest(target) != spec["sha256"]:
                install_file(source, target)
    for name, checksum in lock["licenses"].items():
        target = destination / ("KDF-Reloaded-" + name)
        if target.is_file() and digest(target) == checksum:
            continue
        source = obtain({"name": name, "sha256": checksum}, lock["base_url"], cache)
        install_file(source, target)
    (destination / "kdf-runtime.json").write_text(json.dumps({
        "release": lock["release"], "commit": lock["commit"],
        "source": "https://github.com/kdf-reloaded/kdf/tree/" + lock["commit"],
    }, indent=2) + "\n", encoding="utf-8")
    remove_legacy_libraries(platform, sdk)
    if platform in STATIC_LIBRARY_PLATFORMS:
        # Flutter already bundles this plugin asset directory on both platforms.
        copy_notices(platform, sdk, sdk / "assets/config", lock)
    print(f"KDF Reloaded {lock['release']} verified and staged for {platform}.")


def copy_notices(platform: str, sdk: Path, destination: Path, lock: dict) -> None:
    source = sdk / PLATFORM_DIRECTORIES[platform]
    metadata = json.loads((source / "kdf-runtime.json").read_text(encoding="utf-8"))
    if metadata["commit"] != lock["commit"] or metadata["release"] != lock["release"]:
        raise RuntimeError("Staged engine metadata does not match the release pin.")
    for name, checksum in lock["licenses"].items():
        if digest(source / ("KDF-Reloaded-" + name)) != checksum:
            raise RuntimeError(f"Staged engine license checksum mismatch: {name}")
    destination.mkdir(parents=True, exist_ok=True)
    for name in [*("KDF-Reloaded-" + name for name in lock["licenses"]), "kdf-runtime.json"]:
        shutil.copyfile(source / name, destination / name)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("platform", choices=PLATFORM_DIRECTORIES)
    parser.add_argument("--sdk-root", type=Path)
    parser.add_argument("--copy-notices-to", type=Path)
    parser.add_argument("--cache", type=Path, default=Path.home() / ".cache" / "stashi-kdf-reloaded")
    args = parser.parse_args()
    lock = json.loads(Path(__file__).with_name("kdf-reloaded.lock.json").read_text(encoding="utf-8"))
    package_config = Path(__file__).resolve().parent.parent / "app/.dart_tool/package_config.json"
    root = args.sdk_root or sdk_root(package_config)
    if args.copy_notices_to:
        copy_notices(args.platform, root, args.copy_notices_to, lock)
    else:
        stage(args.platform, root, args.cache, lock)
        if args.sdk_root is None:
            configure_stashi_gui(sdk_root(package_config, "komodo_defi_local_auth"))


if __name__ == "__main__":
    main()
