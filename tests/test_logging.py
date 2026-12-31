import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest


class RedactionTests(unittest.TestCase):
    def test_verifier_withholds_failed_output_and_rejects_successful_leaks(self):
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as folder:
            scripts = pathlib.Path(folder) / "scripts"
            scripts.mkdir()
            for name in ("verify.sh", "check-logs.py"):
                shutil.copy(root / "scripts" / name, scripts)
            # Stop the real verification driver on its first command. No builds
            # or access to a user's source tree or data in these subprocesses.
            cargo = scripts / "cargo"
            cargo.write_text('#!/bin/bash\necho "$PAYLOAD"\necho "$PAYLOAD" >&2\nexit "$STATUS"\n')
            cargo.chmod(0o700)
            for status, payload in [(0, "fixture-secret"), (19, "fixture-secret"),
                                    (19, "unlisted-private-test-value")]:
                with self.subTest(status=status, known=payload == "fixture-secret"):
                    env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                               PAYLOAD=payload, STATUS=str(status))
                    result = subprocess.run([scripts / "verify.sh"], env=env,
                                            text=True, capture_output=True)
                    output = result.stdout + result.stderr
                    self.assertTrue("Checking format" in output)
                    self.assertFalse(payload in output)
                    self.assertEqual(result.returncode, status or 1)

    def test_failed_ui_runner_withholds_unspecified_values(self):
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as folder:
            runner = pathlib.Path(folder)
            scripts = runner / "scripts"
            scripts.mkdir()
            for name in ("ui-test.sh", "check-logs.py"):
                shutil.copy(root / "scripts" / name, scripts)
            shutil.copytree(root / "tests/macos-ui", runner / "tests/macos-ui")
            bundle = runner / "dist/Vaulta.app/Contents"
            (bundle / "MacOS").mkdir(parents=True)
            shutil.copy(root / "packaging/Info.plist", bundle)
            # No actual UI, Xcode or test launch. Fail only the simulated run.
            for command in ("xcrun", "xcodegen", "codesign", "xcodebuild"):
                stub = scripts / command
                stub.write_text('#!/bin/bash\nif [[ "$1" == test ]]; then echo "$PAYLOAD"; exit 17; fi\n')
                stub.chmod(0o700)
            shutil.copy(scripts / "xcodebuild", bundle / "MacOS/Vaulta")
            env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                       PAYLOAD="unlisted-private-ui-value")
            result = subprocess.run([scripts / "ui-test.sh"], env=env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 17)
            self.assertFalse(env["PAYLOAD"] in result.stdout + result.stderr)

    def test_ui_and_core_canaries_never_reach_ci(self):
        for marker in ["SyntheticSecret91", "SyntheticMaster43", "secret-fixture",
                       "synthetic-password", "synthetic private", "otpauth-migration://"]:
            with self.subTest(marker=marker), tempfile.TemporaryDirectory() as folder:
                logfile = pathlib.Path(folder) / "test.log"
                logfile.write_bytes(b"output\xff\n" + marker.encode() + b"\n")
                result = subprocess.run(["python3", "scripts/check-logs.py", logfile],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertNotIn(marker, result.stdout + result.stderr)
