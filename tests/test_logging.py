import json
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

    def run_ui(self, payload, report="", status=17):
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
                stub.write_text("""#!/bin/bash
if [[ "$1" == test ]]; then
    echo "$PAYLOAD"
    exit "$STATUS"
elif [[ "$1" == xcresulttool ]]; then
    echo "$REPORT"
fi
""")
                stub.chmod(0o700)
            shutil.copy(scripts / "xcodebuild", bundle / "MacOS/Vaulta")
            env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                       PAYLOAD=payload, REPORT=report, STATUS=str(status))
            return subprocess.run([scripts / "ui-test.sh"], env=env, text=True, capture_output=True)

    def test_failed_ui_runner_withholds_unspecified_values(self):
        result = self.run_ui("unlisted-private-ui-value")
        self.assertEqual(result.returncode, 17)
        self.assertNotIn("unlisted-private-ui-value", result.stdout + result.stderr)

    def test_ui_failure_sites_only_for_verified_failures(self):
        cases = [("testDarkWorkspace()", "Failed"), ("testLightWorkspace()", "Passed"),
                 ("testFailedSaveAndBackupRecovery()", "Failed")]
        report = json.dumps({"testNodes": [
            {"nodeType": "Test Case", "name": name, "result": result}
            for name, result in cases]})
        payload = """private stdout
/tmp/private/VaultaUITests.swift:42: error: -[VaultaUITests.VaultaUITests testDarkWorkspace] : private input
/tmp/private/VaultaRecoveryUITests.swift:79: error: -[VaultaUITests.VaultaRecoveryUITests testFailedSaveAndBackupRecovery] : private value
/tmp/private/VaultaUITests.swift:43: error: -[VaultaUITests.VaultaUITests testLightWorkspace] : passed
/tmp/private/OtherVaultaUITests.swift:44: error: -[VaultaUITests.VaultaUITests testDarkWorkspace] : wrong file
/tmp/private/VaultaUITests.swift:45: error: -[VaultaUITests.VaultaUITests testDarkWorkspacePrivate] : unknown
/tmp/private/VaultaUITests.swift:46secret: error: -[VaultaUITests.VaultaUITests testDarkWorkspace] : invalid"""
        for status in (17, 0):
            with self.subTest(status=status):
                result = self.run_ui(payload, report, status)
                self.assertEqual(result.returncode, status or 1)
                self.assertEqual(result.stdout.splitlines(), [
                    "testDarkWorkspace() FAIL", "testLightWorkspace() PASS",
                    "testFailedSaveAndBackupRecovery() FAIL"])
                self.assertEqual(result.stderr.splitlines(), [
                    "testDarkWorkspace() VaultaUITests.swift:42",
                    "testFailedSaveAndBackupRecovery() VaultaRecoveryUITests.swift:79"])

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
