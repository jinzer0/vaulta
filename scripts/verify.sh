#!/bin/bash
# Run after installing the toolchains and npm ci. No real files or accounts.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export MACOSX_DEPLOYMENT_TARGET=14.0
if [[ -z "${PLAYWRIGHT_BROWSERS_PATH:-}" && -d apps/extension/node_modules/.browsers ]]; then
    export PLAYWRIGHT_BROWSERS_PATH="$PWD/apps/extension/node_modules/.browsers"
fi
check() {
    printf '\nChecking %s\n' "$1"
    local label=$1 result
    shift
    "$@" > "$work/check.log" 2>&1 || {
        result=$?
        # Diagnostics can contain arbitrary inputs, beyond known test markers.
        printf 'Check failed (exit %d). Output withheld.\n' "$result" >&2
        case "$label" in
            Rust|"release controls"|"KDBX writers"|"loopback Git"|"UniFFI and app bundle")
                # Never expose parser errors or replace the original status.
                python3 -I -S scripts/failure-summary.py "$label" "$work/check.log" >&2 2>/dev/null || :
                ;;
        esac
        return "$result"
    }
    python3 scripts/check-logs.py --emit "$work/check.log"
}
report() {
    local destination=$1
    shift
    python3 "$@" > "$destination" && python3 scripts/check-logs.py "$destination"
}
check_extension_notices() {
    [[ -s "$1" && -s "$2" ]] && cmp -s "$1" "$2" && python3 scripts/check-logs.py "$@"
}
check "format" cargo fmt --all --check
check "experiment format" cargo fmt --manifest-path experiments/kdbx/Cargo.toml --check
check "Clippy" cargo clippy --locked --workspace --all-targets -- -D warnings
check "Rust" cargo test --locked --workspace
check "KDBX codec" cargo test --locked -p openvireo-kdbx --lib
if [[ -n "${VAULTA_TEST_KDBX_CORPUS:-}" || "${VAULTA_FETCH_KDBX_CORPUS:-}" == 1 ]]; then
    check "KDBX upstream fixtures" scripts/test-codec-fixtures.sh
else
    echo "Upstream fixtures skipped. Use VAULTA_TEST_KDBX_CORPUS or VAULTA_FETCH_KDBX_CORPUS=1."
fi
if [[ "${VAULTA_TEST_DISK_FULL:-}" == 1 ]]; then
    check "Full disposable disk image" scripts/test-disk-full.sh
    check "Full disposable APFS image" scripts/test-disk-full.sh --apfs
else
    echo "Disk image test skipped. Set VAULTA_TEST_DISK_FULL=1 to run it."
fi
if [[ -n "${VAULTA_TEST_PYTHON:-}" ]]; then
    check "loopback Git" cargo test --locked -p ssh-agent -p vault-cli -- --ignored
else
    echo "Loopback Git skipped. Set VAULTA_TEST_PYTHON to an interpreter with asyncssh."
fi
check "KDBX comparison" cargo test --locked --manifest-path experiments/kdbx/Cargo.toml
check "KDBX writers" scripts/compatibility.sh
cp "$work/check.log" "$work/matrix.log"
check "UniFFI and app bundle" scripts/build-app.sh
check "optimized app bundle" scripts/build-app.sh --candidate
check "Offline Swift sessions" scripts/test-offline.sh
check "Offline connector approval revocation" /usr/bin/sandbox-exec \
    -p '(version 1) (allow default) (deny network-outbound (remote ip))' \
    python3 -I tests/offline/connector-locks.py dist/Vaulta.app --require-ip-denial
check "Private attachment previews" scripts/test-preview.sh
check "Swift" swift test --package-path apps/macos
check "extension types" npm --prefix apps/extension run typecheck
check "extension unit tests" npm --prefix apps/extension test
check "browser matrix test adapters" node --test tests/browser-matrix/*.test.mjs
check "extension bundles" npm --prefix apps/extension run build
check "extension notices" check_extension_notices \
    apps/extension/.output/{chrome,firefox}-mv3/Third-Party-Notices.txt
check "release controls" env VAULTA_CHECK_BUNDLES=1 VAULTA_CHECK_MATRIX="$work/matrix.log" \
    python3 -m unittest discover -s tests
check "Playwright" npm --prefix apps/extension run e2e
check "Native browser service" npm --prefix apps/extension run e2e:service
check "extension advisories" npm --prefix apps/extension audit
check "Rust advisories" cargo audit
check "experiment advisories" cargo audit --file experiments/kdbx/Cargo.lock
check "dependency inventory" report "$work/dependencies.md" scripts/licenses.py
cp "$work/dependencies.md" dist/dependencies.md
echo "Automated developer checks passed. Device, review and distribution gates remain separate."
