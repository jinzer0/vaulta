import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts/test-offline.sh"


class OfflineTransferTests(unittest.TestCase):
    def test_invalid_fixture_paths_are_rejected_before_compiling(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for command in ("swiftc", "sudo"):
                stub = root / command
                stub.write_text("#!/bin/sh\nexit 97\n")
                stub.chmod(0o700)
            package = root / "package"
            package.mkdir(mode=0o700)
            (package / "fixture.kdbx").symlink_to(root / "unrelated-file")
            (package / "ids.json").write_text("[]")
            environment = dict(os.environ, PATH=f"{root}:/usr/bin:/bin")

            for arguments in (
                ("--export-to", "relative-output"),
                ("--export-to", str(package)),
                ("--restore-as-nobody", str(package)),
                ("--restore-as-nobody", str(root / "missing")),
                ("--unknown", str(package)),
            ):
                with self.subTest(mode=arguments[0]):
                    result = subprocess.run(["bash", SCRIPT, *arguments], env=environment,
                                            capture_output=True, text=True, timeout=5)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, "")
