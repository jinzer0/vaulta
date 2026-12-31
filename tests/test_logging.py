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

    def run_general_failure(self, check, payload, status, broken_helper=False):
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as folder:
            runner = pathlib.Path(folder)
            scripts = runner / "scripts"
            scripts.mkdir()
            # Exercise the driver and the actual invocation in isolation.
            driver = (root / "scripts/verify.sh").read_text()
            preamble = driver.split('check "format"')[0]
            command = driver.split(f'check "{check}"', 1)[1].split('\ncheck "', 1)[0]
            command = command.split("\nelse\n", 1)[0]
            (scripts / "verify.sh").write_text(preamble + f'check "{check}"' + command + "\n")
            helper = scripts / "failure-summary.py"
            if broken_helper:
                helper.write_text("raise RuntimeError('private diagnostic')\n")
            else:
                shutil.copy(root / "scripts" / helper.name, helper)
            (runner / "tests").mkdir()
            shutil.copy(root / "tests/test_release.py", runner / "tests")
            for source in ("crates/native-host/src/main.rs", "crates/ssh-agent/tests/interop.rs",
                           "crates/vault-cli/tests/ssh.rs"):
                (runner / source).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(root / source, runner / source)
            if check == "loopback Git":
                with (runner / "crates/vault-cli/tests/ssh.rs").open("a") as fixture:
                    fixture.write('\n#[test]\n#[ignore]\nfn extra_ignored() {}\n')
            stub = scripts / {"release controls": "python3",
                              "UniFFI and app bundle": "build-app.sh"}.get(check, "cargo")
            stub.write_text("""#!/bin/bash
if [[ "$1" == -I ]]; then
    exec "$REAL_PYTHON" "$@"
fi
case "$CHECK" in
    Rust) [[ "$*" == 'test --locked --workspace' ]] || exit 80 ;;
    'loopback Git') [[ "$*" == 'test --locked -p ssh-agent -p vault-cli -- --ignored' ]] || exit 80 ;;
    'UniFFI and app bundle') [[ $# == 0 ]] || exit 80 ;;
    *) [[ "$*" == '-m unittest discover -s tests' && "$VAULTA_CHECK_BUNDLES" == 1 &&
         "$VAULTA_CHECK_MATRIX" == */matrix.log ]] || exit 81 ;;
esac
echo 'fixture-secret /tmp/private'
echo "$PAYLOAD" >&2
exit "$STATUS"
""")
            stub.chmod(0o700)
            env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                       REAL_PYTHON=shutil.which("python3"), CHECK=check,
                       PAYLOAD=payload, STATUS=str(status))
            result = subprocess.run(["bash", scripts / "verify.sh"], env=env,
                                    text=True, capture_output=True)
            self.assertEqual(result.returncode, status)
            self.assertEqual(result.stdout, f"\nChecking {check}\n")
            self.assertEqual(result.stderr.splitlines()[0],
                             f"Check failed (exit {status}). Output withheld.")
            return result.stderr.splitlines()[1:]

    def test_release_failure_discloses_only_declared_tests(self):
        payload = """FAIL: test_local_app_identity (test_release.ReleaseTests.test_local_app_identity)
ERROR: test_bundled_notices (test_release.BundleTests) (value='/tmp/private')
FAIL: test_private_value (test_release.ReleaseTests.test_private_value)
ERROR: test_bundled_notices (test_release.ReleaseTests)
FAIL: test_local_app_identity (private.ReleaseTests)
FAIL: test_matrix_covers_all_ids_once (test_release.ReleaseTests.test_private)
AssertionError: private"""
        self.assertEqual(self.run_general_failure("release controls", payload, 1), [
            "FAIL test_release.ReleaseTests.test_local_app_identity",
            "ERROR test_release.BundleTests.test_bundled_notices"])

    def test_rust_failure_discloses_only_declared_summary_entries(self):
        payload = """test tests::launch_identity ... ok
test tests::malformed_frames ... FAILED
test tests::private_value ... FAILED
failures:

---- tests::malformed_frames stdout ----
thread panicked at /private/path

failures:
    tests::malformed_frames
    tests::private_value
    tests::launch_identity
    /tmp/private

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out"""
        self.assertEqual(self.run_general_failure("Rust", payload, 101),
                         ["FAIL tests::malformed_frames"])

    def test_rust_requires_a_failure_list_in_the_same_test_run(self):
        payload = """test tests::malformed_frames ... FAILED
    tests::malformed_frames

test result: FAILED. 0 passed; 1 failed
test tests::launch_identity ... ok
failures:
    tests::malformed_frames

test result: FAILED. 0 passed; 1 failed"""
        self.assertEqual(self.run_general_failure("Rust", payload, 101), [])

    def test_loopback_git_discloses_only_ignored_test_ids(self):
        payload = """running 1 test
test git_remote ... FAILED
failures:

---- git_remote stdout ----
private path /tmp/private

failures:
    git_remote

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 8 filtered out; finished in 0.03s

running 2 tests
test vault_git_remote ... FAILED
test vault_certificate_after_reopen ... FAILED
test vault_git_remote_private ... FAILED
test vault_signing_and_lock ... FAILED
test extra_ignored ... FAILED
failures:
    vault_certificate_after_reopen
    vault_git_remote
    vault_git_remote_private
    vault_signing_and_lock
    extra_ignored

test result: FAILED. 0 passed; 2 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.05s"""
        self.assertEqual(self.run_general_failure("loopback Git", payload, 101), [
            "FAIL git_remote", "FAIL vault_certificate_after_reopen", "FAIL vault_git_remote"])

    def test_loopback_git_rejects_spoofed_failure_summaries(self):
        marker = "test git_remote ... FAILED"
        entry = "    git_remote"
        footer = ("test result: FAILED. 0 passed; 1 failed; 0 ignored; "
                  "0 measured; 8 filtered out; finished in 0.03s")
        for lines in [(marker + " /tmp/private", "failures:", entry, footer),
                      (marker, "failures: private", entry, footer),
                      (marker, "failures:", entry + " /tmp/private", footer),
                      (marker, "failures:", entry, footer + " /tmp/private"),
                      (marker, "failures:", entry, "test result: FAILED. private"),
                      (marker, "failures:", entry, footer.replace("FAILED", "ok")),
                      ("failures:", marker, entry, footer),
                      (marker, entry, footer, "failures:", entry, footer)]:
            with self.subTest(lines=lines):
                self.assertEqual(self.run_general_failure("loopback Git", "\n".join(lines), 101),
                                 [])

    def test_loopback_git_reports_last_allowed_phase_from_failed_child(self):
        payload = """test vault_git_remote ... FAILED
failures:

---- vault_git_remote stdout ----
    stderr:
        Vaulta Git fixture phase: setup
        Vaulta Git fixture phase: approved remote
        Vaulta Git fixture phase: fixture-secret /tmp/private
        assertion `left == right` failed: Vaulta Git fixture reason: approval mismatch
        Vaulta Git fixture reason: fixture-secret
Vaulta Git fixture phase: locked remote
---- vault_certificate_after_reopen stdout ----
        Vaulta Git fixture phase: reopened remote

failures:
    vault_git_remote

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.05s"""
        self.assertEqual(self.run_general_failure("loopback Git", payload, 101), [
            "FAIL vault_git_remote [approved remote / approval mismatch]",
        ])
        unscoped = payload.replace("---- vault_git_remote stdout ----",
                                   "---- vault_signing_and_lock stdout ----")
        self.assertEqual(self.run_general_failure("loopback Git", unscoped, 101), [
            "FAIL vault_git_remote",
        ])
        later_result = """---- vault_git_remote stdout ----
    stderr:
        Vaulta Git fixture phase: reopened remote

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out"""
        self.assertEqual(self.run_general_failure("loopback Git", unscoped + "\n" + later_result, 101), [
            "FAIL vault_git_remote",
        ])

    def test_loopback_certificate_reports_only_its_own_allowed_phase(self):
        payload = """test vault_certificate_after_reopen ... FAILED
failures:

---- vault_certificate_after_reopen stdout ----
    stderr:
        Vaulta Git fixture phase: valid certificate import
        Vaulta Git fixture phase: expired certificate list
        Vaulta Git fixture phase: reopened remote
        assertion `left == right` failed: Vaulta Git fixture reason: child exit mismatch
        Vaulta Git fixture reason: unlisted-private-value
---- vault_git_remote stdout ----
    stderr:
        Vaulta Git fixture phase: locked remote

failures:
    vault_certificate_after_reopen
test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.05s"""
        self.assertEqual(self.run_general_failure("loopback Git", payload, 101), [
            "FAIL vault_certificate_after_reopen [expired certificate list / child exit mismatch]",
        ])

    def test_app_bundle_diagnostics_report_only_final_known_stage(self):
        record = "Vaulta app stage: Third-party notices"
        self.assertEqual(self.run_general_failure(
            "UniFFI and app bundle", "package error /tmp/private\n" + record, 29),
            ["FAIL app bundle Third-party notices"])
        for payload in (record + " /tmp/private", record + "\nunknown failure",
                        "Vaulta app stage: private"):
            with self.subTest(payload=payload):
                self.assertEqual(self.run_general_failure("UniFFI and app bundle", payload, 29), [])

    def test_general_diagnostics_fail_closed(self):
        for check in ("Rust", "release controls", "loopback Git"):
            for broken in (False, True):
                with self.subTest(check=check, broken=broken):
                    self.assertEqual(self.run_general_failure(
                        check, "private\ntest tests::malformed_frames ... FAILED\n"
                        "FAIL: test_private (private.Class)", 37, broken), [])

    def test_writer_stages_and_matrix(self):
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as folder:
            runner = pathlib.Path(folder)
            scripts = runner / "scripts"
            scripts.mkdir()
            driver = (root / "scripts/verify.sh").read_text()
            start = driver.index('check "KDBX writers"')
            end = driver.index('check "UniFFI', start)
            (scripts / "verify.sh").write_text(
                driver.split('check "format"')[0] + driver[start:end] +
                'cp "$work/matrix.log" saved.log\n')
            for name in ("compatibility.sh", "failure-summary.py", "check-logs.py"):
                shutil.copy(root / "scripts" / name, scripts)
            source = pathlib.Path("crates/vault-core/tests/external.rs")
            (runner / source).parent.mkdir(parents=True)
            shutil.copy(root / source, runner / source)
            cargo = scripts / "cargo"
            cargo.write_text("""#!/bin/bash
case "$*" in
    'run --quiet --locked --manifest-path experiments/kdbx/Cargo.toml') echo row ;;
    'test --locked -p vault-core --test external -- --ignored') echo external ;;
    *) exit 80 ;;
esac
if [[ "$1" == "$FAIL" ]]; then
    echo 'fixture-secret /private'
    printf '%s' "$PAYLOAD" >&2
    exit 37
fi
""")
            cargo.chmod(0o700)
            name = "external_edit_is_readable_and_never_overwritten"
            payload = f"""KDBX stage: MacPass signature
test {name} ... FAILED
test private_value ... FAILED
test lossy_history_attribute_blocks_publication ... FAILED
failures:
    {name}
    private_value
    lossy_history_attribute_blocks_publication

test result: FAILED. 0 passed; 3 failed
private stderr"""
            env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                       MACPASS_APP="", KEEPASSXC_CLI="", MACPASS_PROBE="stub", PAYLOAD=payload)
            for failure, expected in [
                    ("run", ["FAIL KDBX matrix"]),
                    ("test", ["FAIL KDBX external tests", f"FAIL {name}"]),
                    ("", [])]:
                with self.subTest(failure=failure):
                    result = subprocess.run(["bash", scripts / "verify.sh"],
                                            env=dict(env, FAIL=failure),
                                            text=True, capture_output=True)
                    self.assertEqual(result.returncode, 37 if failure else 0)
                    self.assertEqual(result.stdout, "\nChecking KDBX writers\n" +
                                     ("" if failure else "row\nexternal\n"))
                    if failure:
                        self.assertEqual(result.stderr.splitlines(), [
                            "Check failed (exit 37). Output withheld.", *expected])
                    else:
                        self.assertEqual(result.stderr, "")
                        self.assertEqual((runner / "saved.log").read_bytes(), b"row\nexternal\n")

            env["KEEPASSXC_CLI"] = str(runner / "missing-private-cli")
            for broken in (False, True):
                if broken:
                    (scripts / "failure-summary.py").write_text("raise RuntimeError('private')\n")
                result = subprocess.run(["bash", scripts / "verify.sh"], env=env,
                                        text=True, capture_output=True)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "\nChecking KDBX writers\n")
                self.assertEqual(result.stderr, "Check failed (exit 1). Output withheld.\n" +
                                 ("" if broken else "FAIL KDBX KeePassXC lookup\n"))

    workspace_details_cases = ("testPrivateRecordMaskingAndReopen", "testClassificationAndSorting",
                               "testGeneratorOptionsAndApply", "testTrashRestoreAndPermanentDeletion",
                               "testDeveloperCredentialFieldsAndMasking", "testOTPEnrollmentErrorsAndCountdown")
    recovery_material_case = "testRecoveryMaterialMaskingAndReopen"
    workspace_added_cases = workspace_details_cases + (recovery_material_case,)

    def run_ui(self, payload, report="", status=17, disk_full=False, hosted=False, suite=None):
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
    case "$EXPECT_UI_SUITE" in
        disk-full)
            [[ " $* " == *' -only-testing:VaultaUITests/VaultaDiskFullUITests/testRealAPFSSpaceFailureAndRetry '* ]] || exit 98 ;;
        core)
            [[ " $* " == *' -only-testing:VaultaUITests/VaultaUITests '* &&
               " $* " == *' -only-testing:VaultaUITests/VaultaRecoveryUITests '* ]] || exit 98 ;;
        details)
            [[ " $* " == *' -skip-testing:VaultaUITests/VaultaUITests '* &&
               " $* " == *' -skip-testing:VaultaUITests/VaultaRecoveryUITests '* &&
               " $* " == *' -skip-testing:VaultaUITests/VaultaRecoveryMaterialUITests '* &&
               " $* " == *' -skip-testing:VaultaUITests/VaultaDiskFullUITests '* ]] || exit 98 ;;
        recovery-material)
            [[ " $* " == *' -only-testing:VaultaUITests/VaultaRecoveryMaterialUITests '* ]] || exit 98 ;;
        *) [[ " $* " == *' -skip-testing:VaultaUITests/VaultaDiskFullUITests '* ]] || exit 98 ;;
    esac
    echo "$PAYLOAD"
    exit "$STATUS"
elif [[ "$1" == xcresulttool ]]; then
    echo "$REPORT"
fi
""")
                stub.chmod(0o700)
            shutil.copy(scripts / "xcodebuild", bundle / "MacOS/Vaulta")
            env = dict(os.environ, PATH=f"{scripts}:{os.environ['PATH']}",
                       PAYLOAD=payload, REPORT=report, STATUS=str(status),
                       EXPECT_UI_SUITE="disk-full" if disk_full else suite or "all")
            env.pop("TEST_RUNNER_VAULTA_XCUITEST_DISPOSABLE_DESKTOP", None)
            if hosted:
                env["TEST_RUNNER_VAULTA_XCUITEST_DISPOSABLE_DESKTOP"] = "1"
            arguments = [scripts / "ui-test.sh"]
            if disk_full:
                env.update(VAULTA_ENOSPC_FS="APFS",
                           VAULTA_ENOSPC_RUN="AbCd012345", VAULTA_ENOSPC_DEVICE="/dev/disk1s1")
                arguments.append("--disk-full")
            if suite:
                arguments.append(f"--workspace-{suite}")
            return subprocess.run(arguments, env=env, text=True, capture_output=True)

    def test_disk_full_ui_requires_the_selected_case_to_pass(self):
        case = "testRealAPFSSpaceFailureAndRetry()"
        for result in ("Passed", "Skipped"):
            with self.subTest(result=result):
                report = json.dumps({"testNodes": [{"nodeType": "Test Case", "name": case, "result": result}]})
                run = self.run_ui("unlisted-private-ui-value", report, status=0, disk_full=True)
                passed = result == "Passed"
                self.assertEqual(run.returncode, 0 if passed else 1)
                self.assertEqual(run.stdout, f"{case} {'PASS' if passed else 'NOT VERIFIED'}\n")
                self.assertNotIn("unlisted-private-ui-value", run.stderr)

    def test_failed_ui_runner_withholds_unspecified_values(self):
        result = self.run_ui("unlisted-private-ui-value")
        self.assertEqual(result.returncode, 17)
        self.assertNotIn("unlisted-private-ui-value", result.stdout + result.stderr)

    def test_workspace_ui_requires_new_cases_and_redacts_failure_details(self):
        ordinary = ("testDarkWorkspace", "testLightWorkspace", "testFailedSaveAndBackupRecovery")
        added = self.workspace_added_cases

        def report(names, failure=None):
            return json.dumps({"testNodes": [
                {"nodeType": "Test Case", "name": name + "()",
                 "result": "Failed" if name == failure else "Passed"}
                for name in names]})

        self.assertEqual(self.run_ui("", report(ordinary), status=0).returncode, 1)
        complete = self.run_ui("", report(ordinary + added), status=0)
        self.assertEqual(complete.returncode, 0)
        self.assertEqual(set(complete.stdout.splitlines()), {name + "() PASS" for name in ordinary + added})
        failure = added[0]
        payload = (f"/tmp/private/VaultaPrivateRecordUITests.swift:59: error: "
                   f"-[VaultaUITests.VaultaPrivateRecordUITests {failure}] : private input\n"
                   f"/tmp/private/WorkspaceTestSession.swift:30: error: "
                   f"-[VaultaUITests.VaultaPrivateRecordUITests {failure}] : private helper input\n"
                   f"/tmp/private/VaultaClassificationUITests.swift:60: error: "
                   f"-[VaultaUITests.VaultaClassificationUITests {failure}] : wrong suite")
        failed = self.run_ui(payload, report(ordinary + added, failure=failure), status=65)
        self.assertEqual(failed.returncode, 65)
        self.assertEqual(failed.stderr.splitlines(), [f"{failure}() VaultaPrivateRecordUITests.swift:59",
                                                      f"{failure}() WorkspaceTestSession.swift:30"])

    def test_hosted_workspace_ui_requires_exact_desktop_witnesses(self):
        names = ("testDarkWorkspace", "testLightWorkspace", "testFailedSaveAndBackupRecovery")
        report = json.dumps({"testNodes": [
            {"nodeType": "Test Case", "name": name + "()", "result": "Passed"}
            for name in names + self.workspace_added_cases]})
        witnesses = "Vaulta hosted global shortcut verified\nVaulta hosted OTP clipboard verified"

        absent = self.run_ui(witnesses + " /tmp/private", report, status=0, hosted=True)
        self.assertEqual(absent.returncode, 1)
        self.assertIn("Hosted OTP clipboard NOT VERIFIED", absent.stdout)
        self.assertNotIn("/tmp/private", absent.stdout + absent.stderr)

        complete = self.run_ui(witnesses, report, status=0, hosted=True)
        self.assertEqual(complete.returncode, 0)
        self.assertIn("Hosted global shortcut PASS", complete.stdout)
        self.assertIn("Hosted OTP clipboard PASS", complete.stdout)

    def test_split_workspace_ui_requires_only_the_selected_cases_and_witness(self):
        core = ("testDarkWorkspace", "testLightWorkspace", "testFailedSaveAndBackupRecovery")
        details = self.workspace_details_cases

        def report(names):
            return json.dumps({"testNodes": [
                {"nodeType": "Test Case", "name": name + "()", "result": "Passed"} for name in names]})

        for suite, names, other, marker, label in (
            ("core", core, details, "global shortcut", "Hosted global shortcut"),
            ("details", details, core, "OTP clipboard", "Hosted OTP clipboard"),
        ):
            with self.subTest(suite=suite):
                witness = f"Vaulta hosted {marker} verified"
                complete = self.run_ui(witness, report(names), status=0, hosted=True, suite=suite)
                self.assertEqual(complete.returncode, 0)
                self.assertEqual(set(complete.stdout.splitlines()),
                                 {name + "() PASS" for name in names} | {label + " PASS"})
                extra = self.run_ui(witness, report(names + other[:1]), status=0, hosted=True, suite=suite)
                self.assertEqual(extra.returncode, 1)
                missing = self.run_ui("", report(names), status=0, hosted=True, suite=suite)
                self.assertEqual(missing.returncode, 1)
                self.assertIn(label + " NOT VERIFIED", missing.stdout)

        recovery = self.recovery_material_case
        complete = self.run_ui("", report((recovery,)), status=0, hosted=True, suite="recovery-material")
        self.assertEqual(complete.returncode, 0)
        self.assertEqual(complete.stdout, f"{recovery}() PASS\n")
        other = self.run_ui("", report((recovery, core[0])), status=0, hosted=True, suite="recovery-material")
        self.assertEqual(other.returncode, 1)

    def test_recovery_material_reports_only_fixed_control_failures(self):
        name = self.recovery_material_case
        suite = "VaultaRecoveryMaterialUITests"
        report = json.dumps({"testNodes": [
            {"nodeType": "Test Case", "name": name + "()", "result": "Failed"}]})
        labels = ("recovery-section-id-missing", "recovery-section-button-missing",
                  "recovery-section-not-hittable", "recovery-section-disabled")
        cases = (*labels, labels[0] + " unlisted-private-ui-value")
        payload = "\n".join(
            f"/tmp/private/{suite}.swift:{line}: error: -[VaultaUITests.{suite} {name}] : failed - {label}"
            for line, label in enumerate(cases, 66)
        )
        result = self.run_ui(payload, report, status=65, suite="recovery-material")
        self.assertEqual(result.returncode, 65)
        self.assertEqual(result.stderr.splitlines(), [
            *(f"{name}() {suite}.swift:{line} [{label}]" for line, label in enumerate(labels, 66)),
            f"{name}() {suite}.swift:70",
        ])

    def test_ui_runner_reports_an_exact_automation_startup_timeout(self):
        message = ("The test runner failed to initialize for UI testing. "
                   "(Underlying Error: Timed out while enabling automation mode.)")
        startup = {"nodeType": "Test Case", "name": "Test runner initialization",
                   "result": "Failed"}
        for reason, expected in (
            (message, "XCTest timed out enabling macOS automation before tests started.\n"),
            (message + " /tmp/private", ""),
        ):
            with self.subTest(reason=reason):
                report = json.dumps({"testNodes": [
                    {**startup, "children": [{"nodeType": "Failure Message", "name": reason}]},
                ]})
                result = self.run_ui("unlisted-private-ui-value", report, status=65, disk_full=True)
                self.assertEqual(result.returncode, 65)
                self.assertEqual(result.stdout, "testRealAPFSSpaceFailureAndRetry() NOT VERIFIED\n")
                self.assertEqual(result.stderr, expected)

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
                    "testFailedSaveAndBackupRecovery() FAIL",
                    *(f"{name}() NOT VERIFIED" for name in self.workspace_added_cases)])
                self.assertEqual(result.stderr.splitlines(), [
                    "testDarkWorkspace() VaultaUITests.swift:42",
                    "testFailedSaveAndBackupRecovery() VaultaRecoveryUITests.swift:79"])

    def test_ui_click_diagnostics_at_shared_helper(self):
        report = json.dumps({"testNodes": [
            {"nodeType": "Test Case", "name": "testDarkWorkspace()", "result": "Failed"},
            {"nodeType": "Test Case", "name": "testLightWorkspace()", "result": "Passed"}]})
        header = ("/tmp/private/VaultaUITests.swift:59: error: "
                  "-[VaultaUITests.VaultaUITests testDarkWorkspace] : ")
        passed = header.replace("testDarkWorkspace", "testLightWorkspace")
        click = 'Failed to click "private value" TextField: '
        coordinate_click = 'Failed to click at {42.0, 18.0}: '
        for message, suffix in [
                (click + "Failed to get matching snapshot: private query", " [snapshot]"),
                ("Failed to get matching snapshot: No matches found for private query", " [no-match]"),
                (click + "No matches found for Elements matching private", " [no-match]"),
                (click + "Failed to get a hit point for private element", " [hit-point]"),
                (click + "Unable to synthesize event <private event>, "
                 "remote interface does not have this capability.", " [event-synthesis]"),
                (coordinate_click + "Pointer events are not supported for this device.",
                 " [no-ui-support]"),
                ("Device is not configured for UI testing - use of XCUIApplication is not "
                 "supported. This can happen when XCUIApplication is used in a unit test "
                 "bundle instead of a UI test bundle.", " [no-ui-support]"),
                (click + "Failed to compute hit point for private element: private reason",
                 " [hit-point]"),
                ("Unable to perform click on private element: visible frame is empty, "
                 "which may happen if the element is offscreen.", " [hit-point]"),
                (click + "Invalid event synthesis frame {{0, 0}, {0, 0}} for private element, "
                 "please file a bug", " [hit-point]"),
                (click + "Unexpected private diagnostic: Unable to synthesize event <private>", ""),
                ("XCTAssertTrue failed - No matches found for private", "")]:
            with self.subTest(suffix=suffix):
                payload = "\n".join([passed + click + "No matches found",
                                     header + message, header + message,
                                     "Failed to get a hit point /tmp/private"])
                result = self.run_ui(payload, report)
                self.assertEqual(result.returncode, 17)
                self.assertEqual(result.stdout.splitlines(), [
                    "testDarkWorkspace() FAIL", "testLightWorkspace() PASS",
                    "testFailedSaveAndBackupRecovery() NOT VERIFIED",
                    *(f"{name}() NOT VERIFIED" for name in self.workspace_added_cases)])
                self.assertEqual(result.stderr.splitlines(), [
                    "testDarkWorkspace() VaultaUITests.swift:59" + suffix])

    def test_ui_confirmation_failure_tags_are_exact(self):
        cases = [("testDarkWorkspace()", "Passed"), ("testLightWorkspace()", "Passed"),
                 ("testFailedSaveAndBackupRecovery()", "Failed")]
        report = json.dumps({"testNodes": [
            {"nodeType": "Test Case", "name": name, "result": result}
            for name, result in cases]})
        allowed = [
            ("failed - confirmation-modal-not-found", "confirmation-modal-not-found"),
            ("failed - confirmation-modal-ambiguous", "confirmation-modal-ambiguous"),
            ("failed - confirmation-controls-not-ready", "confirmation-controls-not-ready"),
            ("failed - confirmation-not-frontmost", "confirmation-not-frontmost"),
            ("failed - confirmation-not-hittable", "confirmation-not-hittable"),
            ("XCTAssertTrue failed - confirmation-axpress-rejected", "confirmation-axpress-rejected"),
        ]
        other = [
            ('Failed to click "private value" Button: Failed to get a hit point', " [hit-point]"),
            ("failed - confirmation-modal-not-found /tmp/private", ""),
            ("failed - private confirmation-modal-ambiguous", ""),
            ("XCTAssertTrue failed - confirmation-axpress-rejected-private", ""),
            ("failed - confirmation-axpress-accepted", ""),
            ("failed - confirmation-private", ""),
        ]
        diagnostics = [(message, f" [{tag}]") for message, tag in allowed] + other
        payload = "\n".join(
            f"/tmp/private/VaultaRecoveryUITests.swift:{number}: error: "
            f"-[VaultaUITests.VaultaRecoveryUITests testFailedSaveAndBackupRecovery] : {message}"
            for number, (message, _) in enumerate(diagnostics, 242))
        result = self.run_ui(payload, report)
        self.assertEqual(result.returncode, 17)
        self.assertEqual(result.stdout.splitlines(), [
            "testDarkWorkspace() PASS", "testLightWorkspace() PASS",
            "testFailedSaveAndBackupRecovery() FAIL",
            *(f"{name}() NOT VERIFIED" for name in self.workspace_added_cases)])
        self.assertEqual(result.stderr.splitlines(), [
            f"testFailedSaveAndBackupRecovery() VaultaRecoveryUITests.swift:{number}{suffix}"
            for number, (_, suffix) in enumerate(diagnostics, 242)])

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
