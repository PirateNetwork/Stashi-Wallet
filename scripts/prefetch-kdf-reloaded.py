#!/usr/bin/env python3
"""Stage the pinned KDF Reloaded release assets used by the Flutter plugin."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform as host_platform
import shlex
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
MACOS_ARCHITECTURES = ("arm64", "x86_64")
MACOS_LIBUSB_NAME = "libusb-1.0.0.dylib"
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


def require_macos_universal_binary(path: Path) -> None:
    architectures = subprocess.check_output(["lipo", str(path), "-archs"], text=True).split()
    if not set(MACOS_ARCHITECTURES).issubset(architectures):
        raise RuntimeError(f"Expected arm64 and x86_64 in {path}, found: {' '.join(architectures)}")


def macos_libusb_dependencies(helper: Path) -> set[str]:
    linkage = subprocess.check_output(
        ["otool", "-arch", "all", "-L", str(helper)], text=True,
    )
    dependencies = (
        line.strip().partition(" (compatibility version ")[0]
        for line in linkage.splitlines() if line.startswith((" ", "\t"))
    )
    return {name for name in dependencies if Path(name).name == MACOS_LIBUSB_NAME}


def bundle_macos_libusb(app: Path, cache: Path, lock: dict) -> None:
    frameworks = (app / "Contents/Frameworks").resolve()
    helper = (frameworks / "komodo_defi_framework.framework/Versions/Current/Helpers/kdf").resolve()
    if not helper.is_relative_to(frameworks):
        raise RuntimeError("The KDF helper resolves outside the bundled Frameworks directory.")
    require_macos_universal_binary(helper)
    dependencies = macos_libusb_dependencies(helper)
    if not dependencies:
        return

    # The helper is a separate process. Resolve the library relative to the
    # helper Mach-O so it also works when the app bundle has been moved.
    destination = frameworks / MACOS_LIBUSB_NAME
    install_name = "@loader_path/" + os.path.relpath(destination, helper.parent)
    spec = lock["macos_libusb"]
    archive = obtain(spec, spec["base_url"], cache).resolve()
    with tempfile.TemporaryDirectory(prefix="stashi-libusb-") as temp:
        work = Path(temp)
        subprocess.run(["tar", "-xjf", str(archive), "-C", temp], check=True)
        source = work / spec["name"].removesuffix(".tar.bz2")
        xcrun = ["xcrun", "--sdk", "macosx"]
        sdk = subprocess.check_output([*xcrun, "--show-sdk-path"], text=True).strip()
        cc = shlex.quote(subprocess.check_output([*xcrun, "--find", "clang"], text=True).strip())
        cxx = shlex.quote(subprocess.check_output([*xcrun, "--find", "clang++"], text=True).strip())
        build_host = f"{host_platform.machine()}-apple-darwin"
        slices = []
        for arch in MACOS_ARCHITECTURES:
            build = work / arch
            build.mkdir()
            env = {
                **os.environ,
                "CC": f"{cc} -arch {arch}",
                "CXX": f"{cxx} -arch {arch}",
                "CFLAGS": "-O2",
                "CXXFLAGS": "-O2",
                "SDKROOT": sdk,
                "MACOSX_DEPLOYMENT_TARGET": "12.0",
            }
            subprocess.run([
                str(source / "configure"), f"--build={build_host}",
                f"--host={arch}-apple-darwin", "--enable-shared", "--disable-static",
            ], cwd=build, env=env, check=True)
            subprocess.run(["make", "-C", "libusb", "-j2"], cwd=build, env=env, check=True)
            slices.append(build / "libusb/.libs" / MACOS_LIBUSB_NAME)

        library = work / MACOS_LIBUSB_NAME
        subprocess.run(["lipo", "-create", *map(str, slices), "-output", str(library)], check=True)
        require_macos_universal_binary(library)
        subprocess.run(["install_name_tool", "-id", f"@rpath/{MACOS_LIBUSB_NAME}", str(library)], check=True)
        install_file(library, destination)

        notices = app / "Contents/Resources/kdf"
        notices.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / "COPYING", notices / "libusb-COPYING")
        (notices / "libusb-source.txt").write_text(
            f"{spec['base_url']}{spec['name']}\nSHA-256: {spec['sha256']}\n", encoding="utf-8",
        )

    for dependency in sorted(dependencies - {install_name}):
        subprocess.run(["install_name_tool", "-change", dependency, install_name, str(helper)], check=True)
    if macos_libusb_dependencies(helper) != {install_name}:
        raise RuntimeError("Bundled KDF still has an unresolved libusb installation path.")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("platform", choices=PLATFORM_DIRECTORIES)
    parser.add_argument("--sdk-root", type=Path)
    operation = parser.add_mutually_exclusive_group()
    operation.add_argument("--copy-notices-to", type=Path)
    operation.add_argument("--bundle-macos-app", type=Path)
    parser.add_argument("--cache", type=Path, default=Path.home() / ".cache" / "stashi-kdf-reloaded")
    args = parser.parse_args()
    lock = json.loads(Path(__file__).with_name("kdf-reloaded.lock.json").read_text(encoding="utf-8"))
    if args.bundle_macos_app:
        if args.platform != "macos":
            parser.error("--bundle-macos-app requires the macos platform")
        bundle_macos_libusb(args.bundle_macos_app, args.cache, lock)
        return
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
