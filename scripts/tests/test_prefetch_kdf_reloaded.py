import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).parents[1] / "prefetch-kdf-reloaded.py"
SPEC = importlib.util.spec_from_file_location("prefetch_kdf_reloaded", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ReloadedPrefetchTest(unittest.TestCase):
    def test_macos_universal_verification_requires_both_architectures(self):
        binary = Path("Stashi Wallet.app/Contents/Frameworks/Helpers/kdf")
        with patch.object(MODULE.subprocess, "check_output", return_value="x86_64 arm64\n") as lipo:
            MODULE.require_macos_universal_binary(binary)
            lipo.assert_called_once_with(["lipo", str(binary), "-archs"], text=True)
        with patch.object(MODULE.subprocess, "check_output", return_value="arm64\n"):
            with self.assertRaisesRegex(RuntimeError, "Expected arm64 and x86_64"):
                MODULE.require_macos_universal_binary(binary)

    def test_macos_libusb_is_detected_in_either_universal_slice(self):
        helper = Path("Stashi Wallet.app/Contents/Frameworks/Helpers/kdf")
        homebrew = "/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib"
        linkage = (
            f"{helper} (architecture x86_64):\n"
            "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1.0.0)\n"
            f"{helper} (architecture arm64):\n"
            f"\t{homebrew} (compatibility version 1.0.0, current version 1.0.0)\n"
        )
        with patch.object(MODULE.subprocess, "check_output", return_value=linkage) as otool:
            self.assertEqual(MODULE.macos_libusb_dependencies(helper), {homebrew})
        otool.assert_called_once_with(["otool", "-arch", "all", "-L", str(helper)], text=True)

    def fixture(self, root):
        cache = root / "cache"
        cache.mkdir()
        binary = cache / "reviewed.exe"
        binary.write_bytes(b"reviewed engine")
        lock = {
            "release": "fixture", "commit": "a" * 40,
            "base_url": "https://example.invalid/",
            "artifacts": {"windows": {"name": binary.name, "sha256": MODULE.digest(binary)}},
            "licenses": {},
        }
        return cache, lock

    def test_existing_legacy_binary_is_replaced_from_verified_cache(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            sdk = root / "sdk"
            destination = sdk / "windows/bin"
            destination.mkdir(parents=True)
            for name in ("kdf.exe", "mm2.exe"):
                (destination / name).write_bytes(b"old engine")
            with patch.object(MODULE.subprocess, "run", side_effect=AssertionError("unexpected download")):
                MODULE.stage("windows", sdk, cache, lock)
            for name in ("kdf.exe", "mm2.exe"):
                self.assertEqual(MODULE.digest(destination / name), lock["artifacts"]["windows"]["sha256"])
            self.assertEqual(json.loads((destination / "kdf-runtime.json").read_text())["commit"], "a" * 40)

    def test_valid_installed_binary_can_repair_alias_without_redownload(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            sdk = root / "sdk"
            destination = sdk / "windows/bin"
            destination.mkdir(parents=True)
            (destination / "mm2.exe").write_bytes(b"reviewed engine")
            (cache / "reviewed.exe").unlink()
            with patch.object(MODULE, "obtain", side_effect=AssertionError("unexpected download")):
                MODULE.stage("windows", sdk, cache, lock)
            self.assertEqual((destination / "kdf.exe").read_bytes(), b"reviewed engine")

    def test_staging_removes_desktop_engine_library_but_preserves_mobile_and_plugin(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            sdk = root / "sdk"
            for name in ("windows/bin/kdflib.dll", "windows/bin/komodo_defi_framework_plugin.dll",
                         "android/src/main/jniLibs/arm64-v8a/libkdflib.so"):
                path = sdk / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"existing library")
            MODULE.stage("windows", sdk, cache, lock)
            self.assertFalse((sdk / "windows/bin/kdflib.dll").exists())
            self.assertTrue((sdk / "windows/bin/komodo_defi_framework_plugin.dll").exists())
            self.assertTrue((sdk / "android/src/main/jniLibs/arm64-v8a/libkdflib.so").exists())

    def test_mobile_archives_replace_existing_libraries_in_linker_paths(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            sdk = root / "sdk"
            for platform, relative in (
                ("ios", "ios"),
                ("android-aarch64", "android/app/src/main/cpp/libs/arm64-v8a"),
                ("android-armv7", "android/app/src/main/cpp/libs/armeabi-v7a"),
            ):
                with self.subTest(platform=platform):
                    source = cache / f"{platform}.a"
                    source.write_bytes(platform.encode())
                    lock["artifacts"][platform] = {
                        "name": source.name, "sha256": MODULE.digest(source),
                    }
                    target = sdk / relative / "libkdf.a"
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(b"legacy")
                    MODULE.stage(platform, sdk, cache, lock)
                    self.assertEqual(target.read_bytes(), source.read_bytes())
                    receipt = (sdk / "assets/config/kdf-runtime.json").read_text()
                    self.assertEqual(json.loads(receipt)["commit"], lock["commit"])

    def test_linux_arm64_uses_the_plugin_architecture_directory(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            lock["artifacts"]["linux-arm64"] = lock["artifacts"]["windows"]
            sdk = root / "sdk"
            old_shared_engine = sdk / "linux/libkdflib.so"
            old_shared_engine.parent.mkdir(parents=True)
            old_shared_engine.write_bytes(b"old engine")
            MODULE.stage("linux-arm64", sdk, cache, lock)
            self.assertEqual((sdk / "linux/arm64/bin/kdf").read_bytes(), b"reviewed engine")
            self.assertFalse(old_shared_engine.exists())

    def test_notice_copy_checks_licenses_before_writing_bundle(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            license_file = cache / "LICENSE"
            license_file.write_bytes(b"license notice")
            lock["licenses"] = {"LICENSE": MODULE.digest(license_file)}
            sdk, bundle = root / "sdk", root / "bundle"
            MODULE.stage("windows", sdk, cache, lock)
            MODULE.copy_notices("windows", sdk, bundle, lock)
            self.assertEqual((bundle / "KDF-Reloaded-LICENSE").read_bytes(), b"license notice")
            (sdk / "windows/bin/KDF-Reloaded-LICENSE").write_bytes(b"corrupt notice")
            with self.assertRaisesRegex(RuntimeError, "license checksum mismatch"):
                MODULE.copy_notices("windows", sdk, root / "other-bundle", lock)
            self.assertFalse((root / "other-bundle").exists())

    def test_download_with_wrong_checksum_never_replaces_cached_release(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            cache, lock = self.fixture(root)
            spec = lock["artifacts"]["windows"]
            (cache / spec["name"]).write_bytes(b"corrupt old cache")

            def fake_download(command, **kwargs):
                Path(command[command.index("--output") + 1]).write_bytes(b"unverified download")

            with patch.object(MODULE.subprocess, "run", side_effect=fake_download):
                with self.assertRaisesRegex(RuntimeError, "checksum mismatch"):
                    MODULE.obtain(spec, lock["base_url"], cache)
            self.assertEqual((cache / spec["name"]).read_bytes(), b"corrupt old cache")
            self.assertFalse((cache / (spec["name"] + ".partial")).exists())

    def test_gui_patch_is_idempotent_and_rejects_changed_auth_source(self):
        with tempfile.TemporaryDirectory() as temporary:
            auth = Path(temporary)
            path = auth / "lib/src/auth/auth_service_kdf_extension.dart"
            path.parent.mkdir(parents=True)
            path.write_bytes(b"      netid: netId,\n")
            with patch.object(MODULE, "SDK_AUTH_SOURCE_SHA256", MODULE.digest(path)):
                MODULE.configure_stashi_gui(auth)
                MODULE.configure_stashi_gui(auth)
                self.assertEqual(path.read_bytes(), b"      netid: netId,\n      gui: 'Stashi-Wallet',\n")
                path.write_bytes(b"      netid: 123,\n")
                with self.assertRaisesRegex(RuntimeError, "pinned SDK auth source changed"):
                    MODULE.configure_stashi_gui(auth)

    def test_desktop_lock_matches_runtime_preview_pins(self):
        lock = json.loads(SCRIPT.with_name("kdf-reloaded.lock.json").read_text())
        source = (SCRIPT.parents[1] / "app/lib/core/swaps/kdf_reloaded_session.dart").read_text()
        for platform in ("windows", "linux", "linux-arm64", "macos-x64", "macos-arm64"):
            self.assertIn(lock["artifacts"][platform]["sha256"], source)
        self.assertIn(lock["commit"], source)

    def test_runtime_admission_and_sdk_smoke_match_the_release_pin(self):
        lock = json.loads(SCRIPT.with_name("kdf-reloaded.lock.json").read_text())
        engine = (SCRIPT.parents[1] / "app/lib/core/swaps/kdf_swap_engine.dart").read_text()
        smoke = (SCRIPT.parents[1] / "app/test/core/swaps/kdf_sdk_live_smoke_test.dart").read_text()
        rpc_version = f"R{lock['release'].removeprefix('v')}-{lock['commit'][:7]}"
        self.assertIn(f"_pinnedReloadedVersion = '{rpc_version}'", engine)
        self.assertIn(f"version['result'] != '{rpc_version}'", smoke)
        self.assertIn(lock["artifacts"]["windows"]["sha256"], smoke)


if __name__ == "__main__":
    unittest.main()
