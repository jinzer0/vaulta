import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
BROWSERS = ("chrome-mv3", "firefox-mv3")


@unittest.skipUnless(shutil.which("npm"), "npm is needed to exercise the extension build")
class ExtensionBuildTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.extension = root / "apps/extension"
        self.output = self.extension / ".output"
        modules = self.extension / "node_modules"
        bin_dir = modules / ".bin"
        bin_dir.mkdir(parents=True)
        shutil.copy(ROOT / "apps/extension/package.json", self.extension)
        for folder, files in (
            ("scripts", ("build-extension.sh", "licenses.py", "notices.py")),
            ("packaging/licenses", ("05b45b110f652d58d94c653992aeb3adc3a094f4.txt",)),
        ):
            (root / folder).mkdir(parents=True)
            for filename in files:
                shutil.copy(ROOT / folder / filename, root / folder)
        (root / "LICENSE").write_text("Project license\n")
        self.dependency = modules / "tldts"
        self.dependency.mkdir()
        self.install_tldts("7.6.10")
        self.license = self.dependency / "LICENSE"
        self.license.write_text("Example dependency license\n")
        self.env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}")
        cargo = bin_dir / "cargo"
        cargo.write_text("#!/bin/sh\necho 'extension build called Cargo' >&2\nexit 99\n")
        cargo.chmod(0o700)
        wxt = bin_dir / "wxt"
        wxt.write_text("""#!/bin/sh
set -eu
browser=${3:-chrome}
if [ "$browser" = "${FAIL_BROWSER:-}" ]; then
    exit 17
fi
bundle=".output/$browser-mv3"
rm -rf "$bundle"
mkdir -p "$bundle"
cp ../../LICENSE "$bundle/LICENSE"
printf '{"manifest_version":3}\\n' > "$bundle/manifest.json"
""")
        wxt.chmod(0o700)

    def install_tldts(self, version):
        package = {"name": "tldts", "version": version, "license": "MIT"}
        lock = {"packages": {"": {}, "node_modules/tldts": package}}
        (self.extension / "package-lock.json").write_text(json.dumps(lock))
        (self.dependency / "package.json").write_text(json.dumps(package))

    def build(self, **env):
        return subprocess.run(["npm", "run", "build"], cwd=self.extension,
                              env=dict(self.env, **env), capture_output=True, text=True)

    def test_normal_build_stages_identical_notices_without_cargo(self):
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        notices = []
        for browser in BROWSERS:
            bundle = self.output / browser
            self.assertTrue((bundle / "manifest.json").is_file())
            self.assertEqual((bundle / "LICENSE").read_text(), "Project license\n")
            notices.append((bundle / "Third-Party-Notices.txt").read_text())
        self.assertEqual(notices[0], notices[1])
        self.assertIn("extension / tldts 7.6.10 (MIT)", notices[0])
        self.assertIn(self.license.read_text().strip(), notices[0])
        self.assertIn("extension / tldts 7.6.10 / Public Suffix List (MPL-2.0)",
                      notices[0])
        self.assertNotIn(self.license.read_text().strip(), result.stdout + result.stderr)
        self.assertNotIn("extension build called Cargo", result.stderr)

    def test_failed_rebuild_removes_stale_and_partial_bundles(self):
        for failure in ("notice", "psl", "firefox"):
            with self.subTest(failure=failure):
                for browser in BROWSERS:
                    bundle = self.output / browser
                    bundle.mkdir(parents=True, exist_ok=True)
                    (bundle / "Third-Party-Notices.txt").write_text("Stale notice\n")
                self.license.write_text("" if failure == "notice" else "Dependency license\n")
                self.install_tldts("99.0.0" if failure == "psl" else "7.6.10")
                result = self.build(FAIL_BROWSER=failure)
                if failure == "notice":
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Missing license text", result.stderr)
                elif failure == "psl":
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Review Public Suffix List provenance", result.stderr)
                else:
                    self.assertEqual(result.returncode, 17, result.stderr)
                for browser in BROWSERS:
                    self.assertFalse((self.output / browser).exists())

    def test_second_build_does_not_touch_active_build(self):
        lock = self.output / ".build-lock"
        lock.mkdir(parents=True)
        active_notice = lock / "Third-Party-Notices.txt"
        active_notice.write_text("Active build\n")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(active_notice.read_text(), "Active build\n")
