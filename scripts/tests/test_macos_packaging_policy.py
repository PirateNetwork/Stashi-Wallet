from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest


PROJECT_ROOT = Path(__file__).parents[2]
MACOS_BUILD = PROJECT_ROOT / "scripts" / "build-macos.sh"
MACOS_DMG_VERIFY = PROJECT_ROOT / "scripts" / "verify-macos-dmg.sh"
MACOS_ENTITLEMENTS_VERIFY = PROJECT_ROOT / "scripts" / "verify-macos-entitlements.sh"
MACOS_ENTITLEMENTS = (
    PROJECT_ROOT / "app" / "macos" / "Runner" / "DebugProfile.entitlements",
    PROJECT_ROOT / "app" / "macos" / "Runner" / "Release.entitlements",
    PROJECT_ROOT / "app" / "macos" / "Runner" / "Distribution.entitlements",
)
MACOS_PROJECT = PROJECT_ROOT / "app/macos/Runner.xcodeproj/project.pbxproj"


class MacosPackagingPolicyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.macos_build = MACOS_BUILD.read_text(encoding="utf-8")
        cls.macos_dmg_verify = MACOS_DMG_VERIFY.read_text(encoding="utf-8")

    def test_adhoc_resigning_remains_portable(self) -> None:
        function = re.search(
            r"(?ms)^adhoc_sign_app_bundle\(\) \{(?P<body>.*?)^\}",
            self.macos_build,
        )
        self.assertIsNotNone(function)
        body = function.group("body")

        self.assertNotIn("entitlements_path", body)
        self.assertNotIn("--entitlements", body)
        self.assertIn('codesign --force --sign "$identity" "$app_path"', body)
        self.assertIn(
            'adhoc_sign_app_bundle "$APP_PATH"',
            self.macos_build,
        )

    def test_portable_packages_do_not_require_keychain_access_groups(self) -> None:
        self.assertFalse(MACOS_ENTITLEMENTS_VERIFY.exists())
        self.assertNotIn("verify-macos-entitlements.sh", self.macos_build)
        self.assertNotIn("verify-macos-entitlements.sh", self.macos_dmg_verify)

        for path in MACOS_ENTITLEMENTS:
            with self.subTest(path=path):
                contents = path.read_text(encoding="utf-8")
                self.assertNotIn("keychain-access-groups", contents)


@unittest.skipUnless(os.name != "nt" and shutil.which("rsync"),
                     "Requires Unix file modes and rsync")
class MacosPrivacyAssetsCopyTest(unittest.TestCase):
    def test_copy_phase_preserves_binary_and_notice_permissions(self):
        project = MACOS_PROJECT.read_text(encoding="utf-8")
        phase = re.search(r"(?ms)/\* Copy Tor PT \*/ = \{.*?shellScript = (\".*?\");", project)
        self.assertIsNotNone(phase)
        script = json.loads(phase.group(1))
        with tempfile.TemporaryDirectory(prefix="wallet mac copy ") as temporary:
            root = Path(temporary)
            project_dir = root / "app/macos"
            project_dir.mkdir(parents=True)
            environment = os.environ.copy()
            environment.update(PROJECT_DIR=str(project_dir), TARGET_BUILD_DIR=str(root / "build"),
                               UNLOCALIZED_RESOURCES_FOLDER_PATH="Wallet.app/Contents/Resources")
            for directory, name in (("tor-pt", "lyrebird-x86_64"), ("i2p", "i2pd")):
                source = root / "app" / directory / "macos"
                source.mkdir(parents=True)
                binary = source / name
                binary.write_bytes(b"fixture executable bytes, never executed")
                binary.chmod(0o755)
                for notice in ("LICENSE.txt", "SOURCE.txt"):
                    file = source / notice
                    file.write_text("fixture notice")
                    file.chmod(0o644)
            result = subprocess.run(["sh", "-c", script], env=environment,
                                    capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            resources = root / "build/Wallet.app/Contents/Resources"
            for directory, name in (("tor-pt", "lyrebird-x86_64"), ("i2p", "i2pd")):
                target = resources / directory
                self.assertTrue(os.access(target / name, os.X_OK))
                for notice in ("LICENSE.txt", "SOURCE.txt"):
                    self.assertEqual((target / notice).read_text(), "fixture notice")
                    self.assertFalse(os.access(target / notice, os.X_OK))


if __name__ == "__main__":
    unittest.main()
