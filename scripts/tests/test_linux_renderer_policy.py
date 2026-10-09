from pathlib import Path
import re
import unittest


REPO_ROOT = Path(__file__).parents[2]


class LinuxRendererPolicyTest(unittest.TestCase):
    def test_application_configures_renderer_before_creating_view(self):
        runner = (REPO_ROOT / "app/linux/my_application.cc").read_text()
        activate = runner.split("static void my_application_activate(", 1)[1]
        self.assertLess(
            activate.index("configure_linux_renderer(project);"),
            activate.index("fl_view_new(project)"),
        )
        cmake = (REPO_ROOT / "app/linux/CMakeLists.txt").read_text()
        self.assertIn('"renderer_support.cc"', cmake)
        self.assertIn("PkgConfig::EPOXY", cmake)

    def test_release_packages_require_both_renderer_test_architectures(self):
        workflow = (REPO_ROOT / ".github/workflows/ci.yml").read_text()
        jobs = dict(re.findall(
            r"(?ms)^  ([\w-]+):\n(.*?)(?=^  [\w-]+:\n|\Z)", workflow
        ))
        renderer = jobs["linux-renderer-test"]
        self.assertIn("os: ubuntu-22.04\n", renderer)
        self.assertIn("os: ubuntu-22.04-arm\n", renderer)
        self.assertIn("bash scripts/test-linux-renderer.sh", renderer)
        for package in ("package-linux", "package-linux-arm64"):
            needs = jobs[package].split("needs:", 1)[1].split("steps:", 1)[0]
            self.assertIn("- linux-renderer-test", needs)


if __name__ == "__main__":
    unittest.main()
