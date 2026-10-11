import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch


ROOT = Path(__file__).parents[2]
spec = importlib.util.spec_from_file_location("store_release", ROOT / "scripts/store-release.py")
store = importlib.util.module_from_spec(spec)
spec.loader.exec_module(store)


class StoreReleaseTest(unittest.TestCase):
    def test_metadata_matches_the_actual_android_version(self):
        actual = store.release_metadata(
            "v1.2.7", "version: 1.2.7+10207\n",
            'applicationId = "com.pirate.wallet"', "a" * 40,
        )
        self.assertEqual(actual["version_name"], "1.2.7")
        self.assertEqual(actual["version_code"], 10207)
        self.assertEqual(actual["package_id"], "com.pirate.wallet")
        self.assertEqual(actual["tag"], "v1.2.7")

    def test_metadata_rejects_stale_versions_invalid_codes_and_prereleases(self):
        for tag, version, commit in (
            ("v1.2.7", "1.2.6+10206", "a" * 40),
            ("v1.2.7", "1.2.7+65536", "a" * 40),
            ("v1.2.7", "1.2.7+0", "a" * 40),
            ("v1.2.7-beta", "1.2.7+10207", "a" * 40),
            ("v01.2.7", "1.2.7+10207", "a" * 40),
            ("v1.2.7", "1.2.7+10207", "short"),
        ):
            with self.subTest(tag=tag, version=version, commit=commit):
                with self.assertRaises(ValueError):
                    store.release_metadata(tag, f"version: {version}\n", 'applicationId = "com.pirate.wallet"', commit)

    def test_metadata_requires_an_application_id(self):
        with self.assertRaises(ValueError):
            store.release_metadata("v1.2.7", "version: 1.2.7+10207", "", "a" * 40)

    @patch.object(store.subprocess, "check_output", side_effect=["a" * 40, "b" * 40])
    @patch.object(store, "release_metadata")
    def test_cli_refuses_metadata_from_a_different_checkout(self, metadata, read):
        with patch.object(sys, "argv", ["store-release.py", "metadata", "v1.2.7"]):
            self.assertEqual(store.main(), 1)
        metadata.assert_not_called()
        self.assertIn("v1.2.7^{commit}", read.call_args.args[0])

    @patch.object(store.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "gh"))
    @patch.object(store, "gh_json", return_value={"tagName": "v1.2.7", "isDraft": False, "isPrerelease": False})
    def test_failed_dispatch_is_not_reported_as_success(self, read, run):
        with self.assertRaises(subprocess.CalledProcessError):
            store.notify_flathub("v1.2.7", "flathub/org.example.Stashi", {
                "GITHUB_REPOSITORY": store.UPSTREAM, "GH_TOKEN": "test-token",
            })

    @patch.object(store.subprocess, "run")
    @patch.object(store, "gh_json")
    def test_dispatch_only_requests_an_update_after_publication(self, read, run):
        read.return_value = {"tagName": "v1.2.7", "isDraft": False, "isPrerelease": False}
        store.notify_flathub("v1.2.7", "flathub/org.example.Stashi", {
            "GITHUB_REPOSITORY": store.UPSTREAM, "GH_TOKEN": "test-token",
        })
        self.assertIn("repos/flathub/org.example.Stashi/dispatches", run.call_args.args[0])
        payload = json.loads(run.call_args.kwargs["input"])
        self.assertEqual(payload["event_type"], "stashi-release")
        self.assertEqual(payload["client_payload"], {"repository": store.UPSTREAM, "tag": "v1.2.7"})
        self.assertNotIn("test-token", str(run.call_args))
        self.assertTrue(run.call_args.kwargs["check"])
        self.assertEqual(run.call_args.kwargs["timeout"], 60)

    @patch.object(store.subprocess, "run")
    @patch.object(store, "gh_json")
    def test_no_dispatch_for_draft_prerelease_or_mismatched_release(self, read, run):
        for tag, draft, prerelease in (
            ("v1.2.7", True, False), ("v1.2.7", False, True), ("v1.2.6", False, False),
        ):
            read.return_value = {"tagName": tag, "isDraft": draft, "isPrerelease": prerelease}
            with self.assertRaises(ValueError):
                store.notify_flathub("v1.2.7", "flathub/org.example.Stashi", {
                    "GITHUB_REPOSITORY": store.UPSTREAM, "GH_TOKEN": "test-token",
                })
        run.assert_not_called()

    @patch.object(store, "gh_json")
    def test_invalid_configuration_fails_without_network_requests(self, read):
        for target, repo, token in (
            ("other/org.example.Stashi", store.UPSTREAM, "test-token"),
            ("flathub/org.example.Stashi/extra", store.UPSTREAM, "test-token"),
            ("flathub/org.example.Stashi", "fork/Stashi", "test-token"),
            ("flathub/org.example.Stashi", store.UPSTREAM, ""),
        ):
            with self.assertRaises(ValueError):
                store.notify_flathub("v1.2.7", target, {"GITHUB_REPOSITORY": repo, "GH_TOKEN": token})
        read.assert_not_called()

    @patch.object(store, "gh_json")
    def test_prerelease_tag_is_skipped_without_network_requests(self, read):
        store.notify_flathub("v1.2.7-rc1", "flathub/org.example.Stashi", {
            "GITHUB_REPOSITORY": store.UPSTREAM, "GH_TOKEN": "test-token",
        })
        read.assert_not_called()

    def test_workflow_hook_is_disabled_by_default_and_waits_for_release(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        hook = workflow.split("  notify-flathub:\n", 1)[1].split("  publish-react-native-npm:\n", 1)[0]
        self.assertIn("needs: release", hook)
        self.assertIn("vars.FLATHUB_AUTO_UPDATE_ENABLED == 'true'", hook)
        self.assertIn("github.repository == 'PirateNetwork/Pirate-Unified-Light-Wallet'", hook)
        self.assertIn("secrets.FLATHUB_RELEASE_DISPATCH_TOKEN", hook)
        # GitHub_TOKEN-created releases will not trigger a second published-event workflow.
        self.assertNotIn("release: published", hook)
        metadata = workflow.index("- name: Publish store version discovery metadata")
        signature = workflow.index("- name: Create Treasure Chest compatible signature bundle")
        self.assertLess(metadata, signature)


if __name__ == "__main__":
    unittest.main()
