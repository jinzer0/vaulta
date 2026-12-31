import importlib.util
import os
from pathlib import Path
import plistlib
import stat
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "disk_full_ui", ROOT / "scripts/test-disk-full-ui.py"
)
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)


class DiskFullCLITests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.calls = self.directory / "calls"
        self.missing_app = self.directory / "Signed Candidate" / "Vaulta.app"

        # Allow only parser dependencies and record any attempt to start setup.
        (self.directory / "dirname").symlink_to("/usr/bin/dirname")
        uname = self.directory / "uname"
        uname.write_text("#!/bin/bash\nprintf 'Darwin\\n'\n")
        uname.chmod(0o755)
        for name in ("mktemp", "hdiutil", "xcrun", "xcodebuild"):
            stub = self.directory / name
            stub.write_text(f"#!/bin/bash\nprintf '%s\\n' {name} >> \"$CLI_CALLS\"\nexit 99\n")
            stub.chmod(0o755)

    def run_cli(self, script, *args, **env):
        result = subprocess.run(
            ["/bin/bash", ROOT / "scripts" / script, *args], cwd=ROOT,
            env={"PATH": str(self.directory), "CLI_CALLS": str(self.calls), **env},
            capture_output=True, text=True, timeout=10,
        )
        if self.calls.exists():
            self.fail(f"Unexpected setup commands\n{self.calls.read_text()}")
        return result

    def test_disk_full_wrapper_validates_the_exact_bundle(self):
        result = self.run_cli(
            "ui-test.sh", "--disk-full", "--exact-app", self.missing_app,
            VAULTA_ENOSPC_FS="APFS", VAULTA_ENOSPC_RUN="AbCd012345",
            VAULTA_ENOSPC_DEVICE="/dev/disk77s1",
        )

        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("Provide an existing Vaulta.app with --exact-app.", result.stderr)

    def test_recovery_only_validates_the_exact_bundle(self):
        result = self.run_cli("ui-test.sh", "--exact-app", self.missing_app, "--recovery-only")

        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("Provide an existing Vaulta.app with --exact-app.", result.stderr)

    def test_disk_full_and_recovery_only_cannot_share_a_run(self):
        result = self.run_cli(
            "ui-test.sh", "--disk-full", "--exact-app", self.missing_app, "--recovery-only",
            VAULTA_ENOSPC_FS="APFS", VAULTA_ENOSPC_RUN="AbCd012345",
            VAULTA_ENOSPC_DEVICE="/dev/disk77s1",
        )

        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("Usage: scripts/ui-test.sh", result.stderr)

    @unittest.skipIf(os.geteuid() == 0, "The disk-full CLI requires a regular user.")
    def test_disk_full_driver_rejects_invalid_arguments_before_image_setup(self):
        for args in (
            ("--ui",),
            ("--exact-app", self.missing_app),
            ("--apfs", "--exact-app", self.missing_app),
            ("--apfs", "--ui", "--exact-app"),
            ("--apfs", "--ui", "--unknown", self.missing_app),
            ("--apfs", "--ui", "--exact-app", self.missing_app, "extra"),
        ):
            with self.subTest(args=args):
                result = self.run_cli("test-disk-full.sh", *args)

                self.assertNotEqual(result.returncode, 0, result.stderr)
                self.assertIn("[--apfs [--ui [--exact-app PATH]]]", result.stderr)


class DiskFullImageTests(unittest.TestCase):
    def test_marker_paths_are_exact_children_of_supported_roots(self):
        run = "AbCd012345"
        container = "/Users/fixture/Library/Containers/dev.vaulta.experimental.uitests.xctrunner/Data/tmp"
        user_temp = "/private/var/folders/aa/fixture/T"
        with patch.object(helper.pwd, "getpwuid", return_value=SimpleNamespace(pw_dir="/Users/fixture")), \
                patch.object(helper, "output", return_value=user_temp + "/\n"), \
                patch.object(helper.os.path, "realpath", side_effect=lambda path: path.rstrip("/")):
            self.assertEqual(helper.marker_homes(run), {
                f"{container}/vaulta-apfs-{run}", f"{user_temp}/vaulta-apfs-{run}",
            })

    def test_mount_must_belong_to_the_owned_image(self):
        run = "AbCd012345"
        work = f"/private/tmp/vaulta-enospc.{run}"
        image = f"{work}/test.sparseimage"
        volume = f"{work}/volume"
        whole_disk = "/dev/disk77"
        mounted = "/dev/disk78s1"
        entities = [{"dev-entry": whole_disk}, {"dev-entry": mounted, "mount-point": volume}]
        paths = {
            work: SimpleNamespace(st_uid=helper.UID, st_mode=stat.S_IFDIR | 0o700),
            image: SimpleNamespace(st_uid=helper.UID, st_mode=stat.S_IFREG | 0o600,
                                   st_size=1, st_nlink=1),
            whole_disk: SimpleNamespace(st_mode=stat.S_IFBLK),
        }
        with patch.object(helper.os, "lstat", side_effect=paths.__getitem__), \
                patch.object(helper.subprocess, "check_output") as info:
            info.return_value = plistlib.dumps({"images": [
                {"image-path": image, "system-entities": entities}
            ]})
            self.assertEqual(helper.image_device(run, mounted), (work, volume, whole_disk))
            with self.assertRaisesRegex(SystemExit, "does not belong"):
                helper.image_device(run, "/dev/disk79s1")

            info.return_value = plistlib.dumps({"images": [
                {"image-path": "/private/tmp/other.sparseimage", "system-entities": entities}
            ]})
            with self.assertRaisesRegex(SystemExit, "one attached disposable image"):
                helper.image_device(run, mounted)
