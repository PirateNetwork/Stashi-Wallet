"""Exercise the desktop Tor bundle fallback with real local archives."""

import hashlib
import io
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
FETCH_SCRIPT = ROOT / "scripts/fetch-tor-i2p-assets.sh"


@unittest.skipUnless(os.name != "nt" and shutil.which("bash") and shutil.which("curl"),
                     "Requires a Unix shell and curl")
class TorBundleFetchTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="wallet tor fetch with spaces ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.archives = self.root / "archives"
        self.archives.mkdir()
        self.assets = self.root / "tor-pt"
        source = FETCH_SCRIPT.read_text(encoding="utf-8")
        self.functions = "\n".join(re.findall(r"(?ms)^\w+\(\) \{.*?^\}\n", source))
        self.license = b"upstream Lyrebird license notices"

    def make_archive(self, platform, architecture, include_license=True):
        helper = f"fixture {platform}/{architecture} bytes, never executed".encode()
        target = self.archives / f"tor-expert-bundle-{platform}-{architecture}-16.0.tar.gz"
        with tarfile.open(target, "w:gz") as archive:
            entries = {"tor/pluggable_transports/lyrebird": helper}
            if include_license:
                entries["docs/lyrebird.txt"] = self.license
            for name, contents in entries.items():
                entry = tarfile.TarInfo(name)
                entry.size = len(contents)
                archive.addfile(entry, io.BytesIO(contents))
        return hashlib.sha256(target.read_bytes()).hexdigest(), helper

    def fetch(self, platform, architecture, checksums):
        environment = os.environ.copy()
        environment.update(
            PLATFORM=platform,
            ARCH_LABEL=architecture,
            TOR_PT_DIR=str(self.assets),
            TOR_PT_SOURCE="off",
            TOR_PT_GO_INSTALL_FALLBACK="0",
            TOR_EXPERT_BUNDLE_VERSION="16.0",
            TOR_EXPERT_BUNDLE_BASE_URL=self.archives.as_uri(),
            GREEN="", RED="", YELLOW="", NC="",
        )
        environment.update({
            f"TOR_EXPERT_BUNDLE_{platform.upper()}_{arch.upper()}_SHA256": digest
            for arch, digest in checksums.items()
        })
        return subprocess.run(
            ["bash", "-s"], input="set -euo pipefail\n" + self.functions + "\nfetch_tor_pt\n",
            env=environment, capture_output=True, text=True, timeout=30,
        )

    def test_linux_both_architectures_preserve_bytes_and_remove_legacy_helpers(self):
        for architecture in ("x86_64", "aarch64"):
            with self.subTest(architecture=architecture):
                digest, helper = self.make_archive("linux", architecture)
                destination = self.assets / "linux"
                destination.mkdir(parents=True, exist_ok=True)
                for legacy in ("snowflake-client", "obfs4proxy-aarch64", "obfs4proxy-x86_64"):
                    (destination / legacy).write_bytes(b"obsolete helper")
                result = self.fetch("linux", architecture, {architecture: digest})
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                binary = destination / f"lyrebird-{architecture}"
                self.assertEqual(binary.read_bytes(), helper)
                self.assertTrue(os.access(binary, os.X_OK))
                self.assertEqual((destination / "lyrebird.LICENSE.txt").read_bytes(), self.license)
                provenance = (destination / f"lyrebird-{architecture}.SOURCE.txt").read_text()
                self.assertIn(digest, provenance)
                self.assertIn("version=16.0", provenance)
                self.assertFalse((destination / "snowflake-client").exists())
                self.assertFalse((destination / "obfs4proxy-aarch64").exists())
                self.assertFalse((destination / "obfs4proxy-x86_64").exists())

    def test_macos_fetches_both_architectures(self):
        checksums, helpers = {}, {}
        for architecture in ("x86_64", "aarch64"):
            checksums[architecture], helpers[architecture] = self.make_archive("macos", architecture)
        result = self.fetch("macos", "aarch64", checksums)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for architecture, helper in helpers.items():
            self.assertEqual((self.assets / "macos" / f"lyrebird-{architecture}").read_bytes(), helper)

    def test_bad_checksum_stops_before_copying(self):
        self.make_archive("linux", "x86_64")
        result = self.fetch("linux", "x86_64", {"x86_64": "0" * 64})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA256 mismatch", result.stderr)
        self.assertFalse((self.assets / "linux/lyrebird-x86_64").exists())

    def test_missing_license_stops_before_copying(self):
        digest, _ = self.make_archive("linux", "x86_64", include_license=False)
        result = self.fetch("linux", "x86_64", {"x86_64": digest})
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.assets / "linux/lyrebird-x86_64").exists())

    def test_source_notices_include_dependency_licenses_with_spaces_in_paths(self):
        source = self.root / "upstream source"
        dependency = self.root / "module cache/dependency module"
        source.mkdir()
        dependency.mkdir(parents=True)
        (source / "LICENSE").write_text("Lyrebird copyright and license")
        (source / "LICENSE-GPL3.txt").write_text("GPL full license text")
        (dependency / "COPYING").write_text("Dependency copyright and license")
        (dependency / "NOTICE").write_text("Dependency attribution")
        destination = self.assets / "linux"
        destination.mkdir(parents=True)
        environment = os.environ.copy()
        environment.update(
            SOURCE_MODULE=str(source), DEPENDENCY_MODULE=str(dependency),
            PLATFORM="linux", TOR_PT_DIR=str(self.assets),
        )
        # Only replace discovery of the linked module directories. Exercise the
        # production filesystem and notice assembly with real source files.
        script = (
            "set -euo pipefail\n" + self.functions +
            '\ngo() { printf "%s\\n" "$SOURCE_MODULE" "$DEPENDENCY_MODULE"; }\n'
            'copy_lyrebird_notices "$SOURCE_MODULE" linux amd64\n'
        )
        result = subprocess.run(["bash", "-s"], input=script, env=environment,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        notices = (destination / "lyrebird.LICENSE.txt").read_text()
        self.assertIn("Lyrebird copyright and license", notices)
        self.assertIn("Dependency copyright and license", notices)
        self.assertIn("Dependency attribution", notices)
        self.assertEqual((destination / "lyrebird.LICENSE.txt").stat().st_mode & 0o777, 0o644)
        self.assertEqual((destination / "lyrebird.LICENSE-GPL3.txt").read_text(),
                         "GPL full license text")


if __name__ == "__main__":
    unittest.main()
