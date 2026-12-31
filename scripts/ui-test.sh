#!/bin/bash
# Run only on an unlocked, disposable macOS desktop with UI automation enabled.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mode=workspace
selection=(-skip-testing:VaultaUITests/VaultaDiskFullUITests)
app="$PWD/dist/Vaulta.app"
exact_app=0
unset TEST_RUNNER_VAULTA_XCUITEST_APP_PATH VAULTA_XCUITEST_APP_PATH
if [[ ${1:-} == --disk-full ]]; then
    shift
    mode=disk-full
    if [[ ${VAULTA_ENOSPC_FS:-} != APFS || ! ${VAULTA_ENOSPC_RUN:-} =~ ^[A-Za-z0-9]{10}$ ||
          ! ${VAULTA_ENOSPC_DEVICE:-} =~ ^/dev/disk[0-9]+s[0-9]+$ ]]; then
        echo "Run scripts/test-disk-full.sh --apfs --ui to prepare the disposable volume." >&2
        exit 2
    fi
    export TEST_RUNNER_VAULTA_ENOSPC_FS="$VAULTA_ENOSPC_FS"
    export TEST_RUNNER_VAULTA_ENOSPC_RUN="$VAULTA_ENOSPC_RUN"
    export TEST_RUNNER_VAULTA_ENOSPC_DEVICE="$VAULTA_ENOSPC_DEVICE"
    selection=(-only-testing:VaultaUITests/VaultaDiskFullUITests/testRealAPFSSpaceFailureAndRetry)
elif [[ $# == 1 && ${1:-} == --workspace-core ]]; then
    shift
    mode=workspace-core
    selection=(
        -only-testing:VaultaUITests/VaultaUITests
        -only-testing:VaultaUITests/VaultaRecoveryUITests
    )
elif [[ $# == 1 && ${1:-} == --workspace-details ]]; then
    shift
    mode=workspace-details
    selection+=(
        -skip-testing:VaultaUITests/VaultaUITests
        -skip-testing:VaultaUITests/VaultaRecoveryUITests
        -skip-testing:VaultaUITests/VaultaRecoveryMaterialUITests
    )
elif [[ $# == 1 && ${1:-} == --workspace-recovery-material ]]; then
    shift
    mode=workspace-recovery-material
    selection=(-only-testing:VaultaUITests/VaultaRecoveryMaterialUITests)
fi
if [[ ${1:-} == --exact-app && ( $# == 2 || ( $mode == workspace && $# == 3 && $3 == --recovery-only ) ) ]]; then
    case "$2" in
        /*) app=$2 ;;
        *) app="$PWD/$2" ;;
    esac
    if [[ "$app" != *.app || ! -x "$app/Contents/MacOS/Vaulta" ]]; then
        echo "Provide an existing Vaulta.app with --exact-app." >&2
        exit 2
    fi
    app=$(cd -P "$app" && pwd -P)
    # XCTest may terminate a running instance with the same bundle identifier.
    if pgrep -x Vaulta >/dev/null; then
        echo "Quit the running Vaulta app before testing an exact bundle." >&2
        exit 2
    fi
    exact_app=1
    export TEST_RUNNER_VAULTA_XCUITEST_APP_PATH="$app"
    if [[ $# == 3 ]]; then
        mode=recovery-only
        selection=(-only-testing:VaultaUITests/VaultaRecoveryUITests/testFailedSaveAndBackupRecovery)
    fi
elif [[ $# != 0 ]]; then
    echo "Usage: scripts/ui-test.sh [--workspace-core | --workspace-details | --workspace-recovery-material | --disk-full [--exact-app PATH] | --exact-app PATH [--recovery-only]]" >&2
    exit 2
fi
if ! xcrun --find xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
    echo "Full Xcode 16+ is required for XCUITest. Select it with DEVELOPER_DIR." >&2
    exit 1
fi
command -v xcodegen >/dev/null || { echo "Install XcodeGen 2.49.1 on the test runner." >&2; exit 1; }
[[ -x "$app/Contents/MacOS/Vaulta" ]] || { echo "Run scripts/build-app.sh first." >&2; exit 1; }
codesign --verify --strict --deep "$app"
work=$(mktemp -d /private/tmp/vaulta-test.XXXXXXXX)
trap 'rm -r -- "$work"' EXIT
cp tests/macos-ui/{project.yml,ConfirmationSelection.swift,WorkspaceTestSession.swift} "$work/"
cp tests/macos-ui/Vaulta*UITests.swift "$work/"
ditto "$app" "$work/Vaulta.app"
cp "$app/Contents/Info.plist" "$work/UIInfo.plist"
plutil -replace CFBundleIdentifier -string '$(PRODUCT_BUNDLE_IDENTIFIER)' "$work/UIInfo.plist"
cd "$work"
xcodegen generate
status=0
xcodebuild test -project VaultaUI.xcodeproj -scheme VaultaUI \
    -destination 'platform=macOS' -parallel-testing-enabled NO "${selection[@]}" \
    -derivedDataPath "$work/DerivedData" -resultBundlePath "$work/Tests.xcresult" \
    >"$work/build.log" 2>&1 || status=$?
if (( exact_app )); then
    codesign --verify --strict --deep "$app"
fi
if ! xcrun xcresulttool get test-results tests --path "$work/Tests.xcresult" \
    >"$work/tests.json" 2>"$work/results.log"; then
    printf 'XCUITest results unavailable (xcodebuild exit %d).\n' "$status" >&2
    if (( status != 0 )); then exit "$status"; fi
    exit 1
fi
# Xcode diagnostics can contain test input values and screenshots.
python3 - "$status" "$mode" <<'PY'
import json
import os
import re
import sys

recovery_case = "testFailedSaveAndBackupRecovery()"
core_cases = {
    "testDarkWorkspace()": "VaultaUITests",
    "testLightWorkspace()": "VaultaUITests",
    recovery_case: "VaultaRecoveryUITests",
}
detailed_cases = {
    "testPrivateRecordMaskingAndReopen()": "VaultaPrivateRecordUITests",
    "testClassificationAndSorting()": "VaultaClassificationUITests",
    "testGeneratorOptionsAndApply()": "VaultaGeneratorUITests",
    "testTrashRestoreAndPermanentDeletion()": "VaultaTrashUITests",
    "testDeveloperCredentialFieldsAndMasking()": "VaultaDeveloperCredentialUITests",
    "testOTPEnrollmentErrorsAndCountdown()": "VaultaOTPEnrollmentUITests",
}
recovery_material_cases = {"testRecoveryMaterialMaskingAndReopen()": "VaultaRecoveryMaterialUITests"}
expected = {
    "disk-full": {"testRealAPFSSpaceFailureAndRetry()": "VaultaDiskFullUITests"},
    "recovery-only": {recovery_case: "VaultaRecoveryUITests"},
    "workspace": {**core_cases, **detailed_cases, **recovery_material_cases},
    "workspace-core": core_cases,
    "workspace-details": detailed_cases,
    "workspace-recovery-material": recovery_material_cases,
}[sys.argv[2]]
status = int(sys.argv[1])
tests = {}
case_count = 0
automation_timeout = False
try:
    with open("tests.json") as report:
        pending = json.load(report)["testNodes"]
    while pending:
        node = pending.pop()
        pending.extend(node.get("children", []))
        if node.get("nodeType") == "Test Case":
            case_count += 1
            tests[node["name"]] = node.get("result")
        elif node.get("nodeType") == "Failure Message" and node.get("name") == (
            "The test runner failed to initialize for UI testing. "
            "(Underlying Error: Timed out while enabling automation mode.)"
        ):
            automation_timeout = True
except (OSError, ValueError, TypeError, KeyError, AttributeError):
    print(f"XCUITest results unavailable (xcodebuild exit {status}).", file=sys.stderr)
    raise SystemExit(status or 1)

for name in expected:
    result = tests.get(name)
    print(f"{name} {'PASS' if result == 'Passed' else 'FAIL' if result == 'Failed' else 'NOT VERIFIED'}")
hosted_unverified = False
witnesses = {
    "Vaulta hosted global shortcut verified": ("Hosted global shortcut", "testLightWorkspace()"),
    "Vaulta hosted OTP clipboard verified": ("Hosted OTP clipboard", "testOTPEnrollmentErrorsAndCountdown()"),
}
witnesses = {witness: (label, case) for witness, (label, case) in witnesses.items() if case in expected}
if witnesses and os.environ.get("TEST_RUNNER_VAULTA_XCUITEST_DISPOSABLE_DESKTOP") == "1":
    observed = set()
    try:
        with open("build.log", encoding="utf-8", errors="replace") as log:
            observed = {line.strip() for line in log if line.strip() in witnesses}
    except OSError:
        pass
    for witness, (label, case) in witnesses.items():
        verified = witness in observed and tests.get(case) == "Passed"
        print(f"{label} {'PASS' if verified else 'NOT VERIFIED'}")
        hosted_unverified |= not verified
if status or hosted_unverified or case_count != len(expected) or any(tests.get(name) != "Passed" for name in expected):
    # Only fixed labels may leave the diagnostic body.
    if automation_timeout and not any(name in tests for name in expected):
        print("XCTest timed out enabling macOS automation before tests started.", file=sys.stderr)
    confirmation_failures = {
        "failed - confirmation-modal-not-found": " [confirmation-modal-not-found]",
        "failed - confirmation-modal-ambiguous": " [confirmation-modal-ambiguous]",
        "failed - confirmation-controls-not-ready": " [confirmation-controls-not-ready]",
        "failed - confirmation-not-frontmost": " [confirmation-not-frontmost]",
        "failed - confirmation-not-hittable": " [confirmation-not-hittable]",
        "failed - recovery-review-not-hittable": " [recovery-review-not-hittable]",
        "XCTAssertTrue failed - confirmation-axpress-rejected": " [confirmation-axpress-rejected]",
    }

    def diagnostic(message, name):
        message = message.strip()
        confirmation = name in (recovery_case, "testTrashRestoreAndPermanentDeletion()")
        if confirmation and message in confirmation_failures:
            return confirmation_failures[message]
        if name in recovery_material_cases and message in (
            "failed - recovery-section-id-missing",
            "failed - recovery-section-button-missing",
            "failed - recovery-section-not-hittable",
            "failed - recovery-section-disabled",
        ):
            return " [" + message.removeprefix("failed - ") + "]"
        if message in ("failed - note-value-unavailable", "failed - note-value-mismatch",
                       "failed - note-line-break-missing"):
            return " [" + message.removeprefix("failed - ") + "]"
        message = message.lower()
        if message.startswith("failed to click "):
            message = message.partition(": ")[2]
        snapshot = "failed to get matching snapshot"
        if message.startswith(snapshot + ": no matches found"):
            return " [no-match]"
        if message.startswith(snapshot):
            return " [snapshot]"
        if message.startswith("no matches found"):
            return " [no-match]"
        # Match fixed XCTest action reasons. The element and event descriptions are private.
        if message.startswith("unable to synthesize event "):
            return " [event-synthesis]"
        if message.startswith((
            "pointer events are not supported for this device.",
            "device is not configured for ui testing - use of xcuiapplication is not supported.",
        )):
            return " [no-ui-support]"
        if message.startswith((
            "failed to get a hit point",
            "failed to compute hit point for ",
            "invalid event synthesis frame ",
        )):
            return " [hit-point]"
        if message.startswith("unable to perform click on ") and message.endswith(
            ": visible frame is empty, which may happen if the element is offscreen."
        ):
            return " [hit-point]"
        return ""

    site = re.compile(
        r"(?:/[^\r\n]*/)?([A-Za-z]+)\.swift:([1-9][0-9]{0,5}): "
        r"error: -\[VaultaUITests\.([A-Za-z]+) ([A-Za-z0-9_]+)\] :"
    )
    counts = re.compile(
        r"Vaulta confirmation counts: alerts=[0-9]{1,3} dialogs=[0-9]{1,3} sheets=[0-9]{1,3} "
        r"titled-windows=[0-9]{1,3} windows-containing-title=[0-9]{1,3} "
        r"action=[0-9]{1,3} cancel=[0-9]{1,3}"
    )
    seen = set()
    confirmation_counts = None
    try:
        with open("build.log", encoding="utf-8", errors="replace") as log:
            for line in log:
                if tests.get(recovery_case) == "Failed" and counts.fullmatch(line.strip()):
                    confirmation_counts = line.strip()
                match = site.match(line)
                if not match:
                    continue
                filename, number, suite, method = match.groups()
                name = method + "()"
                if expected.get(name) != suite or tests.get(name) != "Failed":
                    continue
                workspace_helper = (filename == "WorkspaceTestSession"
                                    and (name in detailed_cases or name in recovery_material_cases))
                if filename != suite and not workspace_helper:
                    continue
                location = f"{name} {filename}.swift:{int(number)}"
                if location not in seen:
                    print(location + diagnostic(line[match.end():], name), file=sys.stderr)
                    seen.add(location)
    except OSError:
        pass
    if confirmation_counts:
        print(confirmation_counts, file=sys.stderr)
    raise SystemExit(status or 1)
PY
