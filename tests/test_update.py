"""Disposable bundles only. Never select a signing identity or install a real app."""
from contextlib import redirect_stderr
import fcntl
import importlib.util
import io
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/install-update.py"
TEAM = "ABCDEFGHIJ"
spec = importlib.util.spec_from_file_location("install_update", SCRIPT)
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)


@unittest.skipUnless(sys.platform == "darwin", "macOS bundle and swap tests")
class UpdateTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.apps = self.root / "Test Applications"
        self.apps.mkdir()
        self.old = self.apps / "Vaulta.app"
        self.new = self.root / "Update candidate.app"
        for app, version, build in [(self.old, "1.0.9", "9"), (self.new, "1.0.10", "10")]:
            contents = app / "Contents"
            for name in ("MacOS/Vaulta", "Helpers/native-host", "Helpers/vaulta"):
                path = contents / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(build)
                path.chmod(0o755)
            shutil.copyfile(ROOT / "packaging/Info.plist", contents / "Info.plist")
            self.metadata(app, CFBundleShortVersionString=version, CFBundleVersion=build)
        self.original = self.old.stat().st_ino

    def metadata(self, app, **fields):
        path = app / "Contents/Info.plist"
        info = plistlib.loads(path.read_bytes())
        path.write_bytes(plistlib.dumps({**info, **fields}))

    def assert_preserved(self):
        self.assertEqual([self.old], list(self.apps.iterdir()))
        self.assertEqual(self.original, self.old.stat().st_ino)
        self.assertEqual("9", (self.old / "Contents/MacOS/Vaulta").read_text())

    def apply(self):
        update.install(self.old, self.new, TEAM)

    @mock.patch.object(update, "verify")
    def test_verifies_installed_private_copy_and_result(self, verify):
        def inspect(app, team):
            self.assertEqual(TEAM, team)
            if app != self.old:
                self.assertEqual(self.apps, app.parent.parent)
                self.assertEqual(0o700, app.parent.stat().st_mode & 0o777)
                self.assertEqual(self.old.stat().st_dev, app.stat().st_dev)
                self.assertNotEqual(self.new.stat().st_ino, app.stat().st_ino)
        verify.side_effect = inspect
        self.apply()
        self.assertEqual(3, verify.call_count)
        self.assertEqual([self.old, self.old], [verify.call_args_list[i].args[0] for i in (0, 2)])
        self.assertNotEqual(self.old, verify.call_args_list[1].args[0])
        self.assertEqual([self.old], list(self.apps.iterdir()))
        for app in (self.old, self.new):
            self.assertEqual("10", (app / "Contents/MacOS/Vaulta").read_text())

    @mock.patch.object(update, "verify")
    def test_rejects_downgrade_replay_and_invalid_metadata(self, verify):
        for fields in [
            {"CFBundleVersion": "8"}, {"CFBundleVersion": "9"},
            {"CFBundleVersion": "010"}, {"CFBundleVersion": 10},
            {"CFBundleShortVersionString": "1.0.8"},
            {"CFBundleShortVersionString": "1.0.10-beta"},
            {"CFBundleIdentifier": "other.app"}, {"CFBundleExecutable": "Other"},
            {"CFBundlePackageType": "BNDL"},
        ]:
            with self.subTest(fields=fields):
                path = self.new / "Contents/Info.plist"
                original = path.read_bytes()
                self.metadata(self.new, **fields)
                with self.assertRaises(ValueError):
                    self.apply()
                self.assert_preserved()
                path.write_bytes(original)

    @mock.patch.object(update, "verify")
    def test_rejects_overlapping_bundles_and_links(self, verify):
        for link in (self.root / "Alias.app", self.new / "Contents/link"):
            link.symlink_to(self.old)
            with self.assertRaises(ValueError):
                update.install(self.old, link if link.suffix == ".app" else self.new, TEAM)
            link.unlink()
        for candidate in (self.old, self.old / "Contents/Embedded.app"):
            candidate.mkdir(exist_ok=True)
            with self.assertRaises(ValueError):
                update.install(self.old, candidate, TEAM)
        self.assert_preserved()

    @mock.patch.object(update, "verify")
    def test_partial_copy_and_failed_swap_preserve_old_app(self, verify):
        def short_copy(source, target):
            target.mkdir()
            (target / "partial").write_text("partial")
            raise OSError("simulated disk full")
        for action, error in (("copy_bundle", short_copy), ("swap", OSError("swap failed"))):
            with self.subTest(action=action), mock.patch.object(update, action, side_effect=error):
                with self.assertRaises(OSError):
                    self.apply()
                self.assert_preserved()

    def test_failed_gate_before_or_after_swap_preserves_old_app(self):
        for step in range(3):
            error = subprocess.CalledProcessError(1, "check-release.sh")
            with self.subTest(step=step), mock.patch.object(
                    update, "verify", side_effect=[None] * step + [error]):
                with self.assertRaises(subprocess.CalledProcessError):
                    self.apply()
                self.assert_preserved()

    def test_interrupted_final_verification_restores_old_app(self):
        with mock.patch.object(update, "verify", side_effect=[None, None, KeyboardInterrupt]):
            with self.assertRaises(KeyboardInterrupt):
                self.apply()
        self.assert_preserved()

    def test_sigterm_during_post_swap_verification_restores_old_app(self):
        script = self.root / SCRIPT.name
        shutil.copy2(SCRIPT, script)
        gate = script.with_name("check-release.sh")
        gate.write_text("""#!/bin/sh
if [ "$(cat "$1/Contents/MacOS/Vaulta")" = 10 ] && [ "$1" = "$VAULTA_TEST_INSTALLED" ]; then
    kill -TERM "$PPID"
    exit "$VAULTA_TEST_GATE_STATUS"
fi
""")
        gate.chmod(0o700)
        # A terminal signal can also interrupt the verifier subprocess.
        for gate_status in (0, 128 + signal.SIGTERM):
            with self.subTest(gate_status=gate_status):
                result = subprocess.run(
                    [script, self.old, self.new, TEAM],
                    env=dict(os.environ, VAULTA_TEST_INSTALLED=str(self.old),
                             VAULTA_TEST_GATE_STATUS=str(gate_status)),
                    capture_output=True, timeout=10,
                )
                self.assert_preserved()
                self.assertEqual(128 + signal.SIGTERM, result.returncode, result.stderr)
                self.assertIn(b"Update interrupted by SIGTERM", result.stderr)

    def test_cleanup_failure_retains_verified_update_and_reports_previous_app(self):
        diagnostics = io.StringIO()
        with mock.patch.object(update, "verify") as verify, mock.patch.object(
                update.shutil, "rmtree", side_effect=PermissionError("cleanup denied")), redirect_stderr(diagnostics):
            self.apply()
        self.assertEqual(3, verify.call_count)
        backup, = self.apps.glob(".vaulta-update-*/Vaulta.app")
        self.assertEqual(self.original, backup.stat().st_ino)
        self.assertEqual("9", (backup / "Contents/MacOS/Vaulta").read_text())
        self.assertEqual("10", (self.old / "Contents/MacOS/Vaulta").read_text())
        self.assertIn(f"Manual cleanup required at {backup.parent}", diagnostics.getvalue())

    def test_failed_rollback_retains_recovery_directory(self):
        swap = update.swap

        def fail_rollback(a, b):
            if self.old.stat().st_ino != self.original:
                raise OSError("rollback unavailable")
            swap(a, b)

        with mock.patch.object(update, "swap", side_effect=fail_rollback), mock.patch.object(
                update, "verify", side_effect=[None, None, ValueError("rejected")]):
            with self.assertRaises(RuntimeError) as failure:
                self.apply()
        backup, = self.apps.glob(".vaulta-update-*/Vaulta.app")
        self.assertIn(str(backup), str(failure.exception))
        self.assertEqual(self.original, backup.stat().st_ino)

    def test_second_installer_cannot_use_a_stale_version(self):
        fd = os.open(self.apps, os.O_RDONLY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            with self.assertRaises(BlockingIOError):
                self.apply()
        finally:
            os.close(fd)
        self.assert_preserved()

    def test_release_gate_does_not_use_caller_path(self):
        fake = self.root / "codesign"
        fake.write_text('#!/bin/sh\n/usr/bin/touch "$0.called"\nexit 1\n')
        fake.chmod(0o755)
        result = subprocess.run([SCRIPT, self.old, self.new, TEAM], capture_output=True,
                                env=dict(os.environ, PATH=f"{self.root}:/usr/bin:/bin"))
        self.assertNotEqual(0, result.returncode)
        self.assertFalse((self.root / "codesign.called").exists())
        self.assert_preserved()

    def test_signed_smoke_can_select_one_scenario(self):
        smoke = SCRIPT.with_name("test-signed-update.py")
        # An invalid scenario must fail at argument parsing before opening either app.
        result = subprocess.run([smoke, "Missing.app", "Candidate.app", TEAM,
                                 "--scenario", "invalid"], capture_output=True, text=True)
        self.assertEqual(2, result.returncode)
        self.assertIn("invalid choice", result.stderr)
        self.assertIn("upgrade", result.stderr)
        self.assertIn("rollback", result.stderr)

    def test_real_codesign_rejects_ad_hoc_and_tampered_build(self):
        # Create a tiny Mach-O app without using the project build or a keychain identity.
        for name in ["Helpers/native-host", "Helpers/vaulta", "MacOS/Vaulta"]:
            path = self.new / "Contents" / name
            shutil.copyfile("/usr/bin/true", path)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-",
                            path if "Helpers" in name else self.new], check=True, capture_output=True)
        check = ["/usr/bin/codesign", "--verify", "--strict", "--deep", self.new]
        subprocess.run(check, check=True)
        result = subprocess.run([update.GATE, self.new, TEAM], capture_output=True)
        self.assertEqual(3, result.returncode, result.stderr)  # Valid signature, wrong requirement.
        self.assertIn(b"Developer ID app signature (exit 3)", result.stderr)
        with (self.new / "Contents/Helpers/native-host").open("ab") as helper:
            helper.write(b"modified")
        self.assertNotEqual(0, subprocess.run(check, capture_output=True).returncode)
        gate = update.verify

        def check_candidate(app, team):
            if app != self.old:
                gate(app, team)

        with mock.patch.object(update, "verify", side_effect=check_candidate):
            with self.assertRaises(subprocess.CalledProcessError) as error:
                self.apply()
            self.assertEqual(1, error.exception.returncode)
        self.assert_preserved()
