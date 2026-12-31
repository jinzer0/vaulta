from contextlib import ExitStack
import ctypes
import importlib.util
import os
from pathlib import Path
import plistlib
import stat
import struct
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch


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


class DiskFullFixtureHomeTests(unittest.TestCase):
    home = ("/Users/fixture/Library/Containers/dev.vaulta.experimental.uitests.xctrunner"
            "/Data/tmp/vaulta-apfs-AbCd012345")
    exact_executable = "/Applications/Approved Candidate/Vaulta.app/Contents/MacOS/Vaulta"
    debug_root = "/private/tmp/vaulta-test.AbCd0123"
    debug_executable = f"{debug_root}/DerivedData/Build/Products/Debug/Vaulta.app/Contents/MacOS/Vaulta"

    def setUp(self):
        patches = ExitStack()
        self.addCleanup(patches.close)
        patches.enter_context(patch.object(
            helper.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout=b"101\n"),
        ))
        patches.enter_context(patch.object(helper.os, "sysconf", return_value=262144))
        self.realpath = patches.enter_context(patch.object(helper.os.path, "realpath", side_effect=lambda path: path))
        self.lstat = patches.enter_context(patch.object(
            helper.os, "lstat", return_value=SimpleNamespace(st_uid=helper.UID, st_mode=stat.S_IFDIR | 0o700),
        ))

    def process(self, executable, home, *, args_executable=None):
        args_path = os.fsencode(args_executable or executable)
        # KERN_PROCARGS2 encodes argc, the executable, padding, argv, and then envp.
        args = struct.pack("@i", 1) + b"\0".join((
            args_path, b"", args_path, b"CFFIXED_USER_HOME=" + os.fsencode(home), b"",
        ))

        def proc_pidpath(pid, buffer, _size):
            self.assertEqual(pid, 101)
            buffer.value = os.fsencode(executable)
            return len(buffer.value)

        def sysctl(mib, _count, buffer, size, _new_value, _new_size):
            self.assertEqual(tuple(mib), (1, 49, 101))
            ctypes.cast(size, ctypes.POINTER(ctypes.c_size_t))[0] = len(args)
            if buffer is not None:
                buffer.raw = args
            return 0

        return SimpleNamespace(proc_pidpath=proc_pidpath, sysctl=Mock(side_effect=sysctl))

    def test_exact_app_accepts_approved_executable_and_run_home(self):
        lib = self.process(self.exact_executable, self.home)

        self.assertEqual(helper.fixture_home(lib, {self.home}, exact_executable=self.exact_executable), self.home)

    def test_exact_app_rejects_other_executables_before_reading_process_args(self):
        for executable in ("/Applications/Other Candidate/Vaulta.app/Contents/MacOS/Vaulta", self.debug_executable):
            with self.subTest(executable=executable):
                lib = self.process(executable, self.home)

                self.assertIsNone(helper.fixture_home(lib, {self.home}, exact_executable=self.exact_executable))
                lib.sysctl.assert_not_called()

    def test_exact_app_rejects_process_args_for_a_different_executable(self):
        lib = self.process(self.exact_executable, self.home, args_executable=self.debug_executable)

        self.assertIsNone(helper.fixture_home(lib, {self.home}, exact_executable=self.exact_executable))

    def test_exact_app_rejects_unmatched_homes(self):
        for home in (self.home.replace("AbCd012345", "Other67890"), f"{self.home}/child"):
            with self.subTest(home=home):
                lib = self.process(self.exact_executable, home)

                self.assertIsNone(helper.fixture_home(lib, {self.home}, exact_executable=self.exact_executable))

    def test_exact_app_rejects_run_home_that_resolves_elsewhere(self):
        lib = self.process(self.exact_executable, self.home)
        self.realpath.side_effect = lambda path: f"{path}-elsewhere"

        self.assertIsNone(helper.fixture_home(lib, {self.home}, exact_executable=self.exact_executable))

    def test_default_mode_requires_an_ad_hoc_debug_app_from_a_private_run(self):
        debug = self.process(self.debug_executable, self.home)
        self.assertEqual(helper.fixture_home(debug, {self.home}), self.home)

        exact = self.process(self.exact_executable, self.home)
        self.assertIsNone(helper.fixture_home(exact, {self.home}))
        exact.sysctl.assert_not_called()

        self.lstat.return_value.st_mode = stat.S_IFDIR | 0o755
        debug = self.process(self.debug_executable, self.home)
        self.assertIsNone(helper.fixture_home(debug, {self.home}))
        debug.sysctl.assert_not_called()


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
