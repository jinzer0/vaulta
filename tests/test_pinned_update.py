"""Offline updater tests using disposable macOS app bundles."""
import hashlib
import importlib.util
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SCRIPT = Path(__file__).resolve().parents[1] / "scripts/install-update.py"
spec = importlib.util.spec_from_file_location("install_update", SCRIPT)
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)
TEAM = "ABCDEFGHIJ"
RESOURCES = "Contents/CodeResources"
EXECUTABLE = "Contents/MacOS/Vaulta"


@unittest.skipUnless(sys.platform == "darwin", "requires macOS ditto and atomic swap")
class PinnedUpdateTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
        self.apps = root / "Test Applications"
        self.installed = self.apps / "Vaulta.app"
        pins = []
        for app, build in ((self.installed, 9), (root / "Vaulta.app", 10)):
            for name in (EXECUTABLE, "Contents/Helpers/native-host", "Contents/Helpers/vaulta"):
                path = app / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(str(build))
                path.chmod(0o755)
            (app / RESOURCES).write_text(f"seal {build:02d}")
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
                CFBundleIdentifier="dev.vaulta.experimental", CFBundleExecutable="Vaulta",
                CFBundlePackageType="APPL", CFBundleShortVersionString=f"1.0.{build}",
                CFBundleVersion=str(build),
            )))
            archive = root / f"Vaulta-{build}.zip"
            subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                            app, archive], check=True)
            pins.append((archive, hashlib.sha256(archive.read_bytes()).hexdigest()))
        self.old_pin, self.new_pin = pins
        self.original = self.installed.stat().st_ino

    def apply(self, **kwargs):
        install = update.install_pinned
        with mock.patch.object(update, "verify_offline_policy") as verify:
            install(self.installed, *self.old_pin, *self.new_pin, TEAM, **kwargs)
        return verify

    def assert_old_app_restored(self):
        self.assertEqual([self.installed], list(self.apps.iterdir()))
        self.assertEqual(self.original, self.installed.stat().st_ino)
        self.assertEqual("9", (self.installed / EXECUTABLE).read_text())

    def test_installs_pinned_candidate_and_checks_policy_at_each_location(self):
        subprocess.run(["/usr/bin/xattr", "-w", "com.apple.quarantine", "0081;0;Test;", self.installed], check=True)
        verify = self.apply()
        initial, staged, final = [call.args for call in verify.call_args_list]
        self.assertEqual([(self.installed, TEAM)] * 2, [initial, final])
        self.assertNotEqual(self.installed, staged[0])
        self.assertEqual(TEAM, staged[1])
        self.assertNotEqual(self.original, self.installed.stat().st_ino)
        self.assertEqual("seal 10", (self.installed / RESOURCES).read_text())
        self.assertEqual([self.installed], list(self.apps.iterdir()))

    def test_rejects_zip_with_changed_digest(self):
        archive, _ = self.new_pin
        archive.write_bytes(b"changed after pinning")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            self.apply()
        self.assert_old_app_restored()

    def test_rejects_same_length_change_to_installed_code_resources(self):
        resources = self.installed / RESOURCES
        resources.write_text("seal 00")
        with self.assertRaises(ValueError):
            self.apply()
        self.assert_old_app_restored()
        self.assertEqual("seal 00", resources.read_text())

    def test_rejects_an_unpinned_extended_attribute(self):
        subprocess.run(["/usr/bin/xattr", "-w", "dev.vaulta.fixture", "changed",
                        self.installed / RESOURCES], check=True)
        with self.assertRaisesRegex(ValueError, "pinned release bundle"):
            self.apply()
        self.assert_old_app_restored()

    def test_rejects_an_unpinned_acl(self):
        resource = self.installed / RESOURCES
        before = resource.stat().st_mode
        subprocess.run(["/bin/chmod", "+a", "everyone deny execute", resource], check=True)
        self.assertEqual(before, resource.stat().st_mode)
        with self.assertRaisesRegex(ValueError, "pinned release bundle"):
            self.apply()
        self.assert_old_app_restored()

    def test_rolls_back_when_swapped_candidate_no_longer_matches_anchor(self):
        swapped = []

        def change_swapped_candidate():
            if self.installed.stat().st_ino != self.original and not swapped:
                resources = self.installed / RESOURCES
                swapped.append(resources.read_text())
                resources.write_text("seal 00")

        with self.assertRaises(ValueError):
            self.apply(check_interrupted=change_swapped_candidate)
        self.assertEqual(["seal 10"], swapped)
        self.assert_old_app_restored()
        self.assertEqual("seal 09", (self.installed / RESOURCES).read_text())

    def test_rolls_back_when_final_policy_rejects_a_matching_candidate(self):
        rejection = ValueError("Synthetic Gatekeeper rejection")
        with mock.patch.object(
            update, "verify_offline_policy", side_effect=[None, None, rejection]
        ) as verify:
            with self.assertRaisesRegex(ValueError, "Gatekeeper rejection"):
                update.install_pinned(self.installed, *self.old_pin, *self.new_pin, TEAM)
        self.assertEqual((self.installed, TEAM), verify.call_args.args)
        self.assert_old_app_restored()
        self.assertEqual("seal 09", (self.installed / RESOURCES).read_text())
