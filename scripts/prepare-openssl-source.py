#!/usr/bin/env python3
"""Prepare the pinned upstream OpenSSL source for an offline Cargo build."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Use an already downloaded release archive")
    args = parser.parse_args()

    package = Path(__file__).resolve().parents[1] / "crates/third_party/openssl-src"
    pin = json.loads((package / "source.json").read_text(encoding="utf-8"))

    release = f"openssl-{pin['version']}"
    filename = f"{release}.tar.gz"
    destination = package / ".source" / release
    marker = destination / ".archive-sha256"
    def prepared():
        return (
            (destination / "Configure").is_file()
            and marker.is_file()
            and marker.read_text(encoding="ascii") == pin["sha256"]
        )

    if destination.exists():
        if prepared():
            return
        parser.error(f"Remove the incomplete OpenSSL source directory: {destination}")

    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as staging:
        staging = Path(staging)
        archive = args.archive
        if archive is None:
            archive = staging / filename
            url = f"https://github.com/openssl/openssl/releases/download/{release}/{filename}"
            subprocess.run(
                ["curl", "--fail", "--location", "--retry", "3", "--output", str(archive), url],
                check=True,
            )

        digest = hashlib.sha256()
        with archive.open("rb") as file:
            for block in iter(lambda: file.read(1024 * 1024), b""):
                digest.update(block)
        checksum = digest.hexdigest()
        if checksum != pin["sha256"]:
            parser.error(f"SHA-256 mismatch for {archive}")

        subprocess.run(["tar", "-xzf", str(archive), "-C", str(staging)], check=True)
        extracted = staging / release
        if not (extracted / "Configure").is_file():
            parser.error(f"Missing OpenSSL Configure script in {archive}")
        (extracted / marker.name).write_text(checksum, encoding="ascii")
        try:
            extracted.rename(destination)
        except OSError:
            if not prepared():
                raise


if __name__ == "__main__":
    main()
