#!/usr/bin/env python3
"""Release discovery and post-acceptance notification, not store publication.

F-Droid can use stashi-version.json for HTTP update checks once its source-build
recipe is approved. Flathub's human-maintained accepted repository must handle
the stashi-release dispatch and have permission for unattended updates. This
script never writes a Flathub manifest or submits an initial application.
"""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
STABLE_TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
UPSTREAM = "PirateNetwork/Pirate-Unified-Light-Wallet"


def release_metadata(tag, pubspec, gradle, commit):
    match = STABLE_TAG.fullmatch(tag)
    if match is None:
        raise ValueError("Store metadata requires a stable vX.Y.Z tag")
    version = ".".join(match.groups())
    declared = re.search(r"^version:\s*([0-9.]+)\+([1-9][0-9]*)\s*$", pubspec, re.MULTILINE)
    if declared is None or declared[1] != version:
        raise ValueError("Run sync-version-from-tag.sh before generating store metadata")
    version_code = int(declared[2])
    if not 1 <= version_code <= 65535:
        raise ValueError("Version code is outside the supported release range")
    package = re.search(r'applicationId\s*=\s*[\'"]([a-zA-Z0-9_.]+)[\'"]', gradle)
    if package is None:
        raise ValueError("Android application ID is missing")
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Expected the full release commit")
    return {
        "schema_version": 1,
        "package_id": package[1],
        "version_name": version,
        "version_code": version_code,
        "tag": tag,
        "commit": commit,
    }


def gh_json(*arguments):
    result = subprocess.run(
        ["gh", *arguments], check=True, text=True, capture_output=True, timeout=60
    )
    return json.loads(result.stdout)


def notify_flathub(tag, target, env=os.environ):
    # Fail closed if someone enables this without the accepted receiver/token.
    if env.get("GITHUB_REPOSITORY") != UPSTREAM:
        raise ValueError("Store notifications may only originate from the upstream repository")
    if not re.fullmatch(r"flathub/[A-Za-z0-9_]+(?:\.[A-Za-z0-9_-]+){2,4}", target):
        raise ValueError("Configure FLATHUB_REPOSITORY as flathub/<approved-application-id>")
    if not env.get("GH_TOKEN"):
        raise ValueError("FLATHUB_RELEASE_DISPATCH_TOKEN is required when notifications are enabled")
    if STABLE_TAG.fullmatch(tag) is None:
        print("Skipping store notification for a non-stable tag")
        return

    release = gh_json(
        "release", "view", tag, "--repo", UPSTREAM,
        "--json", "tagName,isDraft,isPrerelease",
    )
    if release["tagName"] != tag or release["isDraft"] or release["isPrerelease"]:
        raise ValueError("Store notification requires the matching published stable release")
    # Ask only the already-accepted application repository to check for updates.
    # Do not send a source URL/commit to be trusted by the downstream build.
    payload = json.dumps({
        "event_type": "stashi-release",
        "client_payload": {"repository": UPSTREAM, "tag": tag},
    })
    subprocess.run(
        ["gh", "api", "--method", "POST", f"repos/{target}/dispatches", "--input", "-"],
        input=payload, text=True, check=True, timeout=60,
    )
    print("Flathub update check requested; this is not confirmation of store publication.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("metadata", "notify-flathub"))
    parser.add_argument("tag")
    args = parser.parse_args()
    try:
        if args.operation == "notify-flathub":
            notify_flathub(args.tag, os.environ.get("FLATHUB_REPOSITORY", ""))
        else:
            # Bind the metadata to the checked-out tag, not arbitrary input.
            if STABLE_TAG.fullmatch(args.tag) is None:
                raise ValueError("Store metadata requires a stable vX.Y.Z tag")
            head = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True, cwd=ROOT).strip()
            tagged = subprocess.check_output(
                ["git", "rev-parse", "--verify", f"{args.tag}^{{commit}}"], text=True, cwd=ROOT
            ).strip()
            if head != tagged:
                raise ValueError("The checked-out commit does not match the release tag")
            metadata = release_metadata(
                args.tag,
                (ROOT / "app/pubspec.yaml").read_text(encoding="utf-8"),
                (ROOT / "app/android/app/build.gradle").read_text(encoding="utf-8"),
                head,
            )
            print(json.dumps(metadata, indent=2))
    except (ValueError, KeyError, subprocess.SubprocessError) as error:
        # Never print authentication details or a secret environment value.
        print(f"Store integration failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
