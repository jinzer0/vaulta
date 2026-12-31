import importlib.util
from pathlib import Path
import plistlib
import stat
from types import SimpleNamespace
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location(
    "disk_full_ui", Path(__file__).resolve().parents[1] / "scripts/test-disk-full-ui.py"
)
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)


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
