#!/bin/bash
# Optional macOS integration test. Never accept a caller-supplied volume.
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
    echo "Run scripts/test-disk-full.sh [--apfs [--ui [--exact-app PATH]]] as a regular macOS user." >&2
    exit 1
}
[[ $(uname -s) == Darwin && $EUID != 0 ]] || usage

fs=HFS+
size=64m
ui_args=()
if [[ ${1:-} == --apfs ]]; then
    shift
    fs=APFS
    size=128m
    if [[ ${1:-} == --ui ]]; then
        shift
        ui_args=(--disk-full)
        if [[ $# == 2 && $1 == --exact-app && -n $2 ]]; then
            ui_args+=("--exact-app" "$2")
            shift 2
        fi
    fi
fi
[[ $# == 0 ]] || usage

umask 077
work=$(mktemp -d /private/tmp/vaulta-enospc.XXXXXXXXXX)
image="$work/test.sparseimage"
volume="$work/volume"
device=
helper=
cleanup() {
    if [[ -n "$helper" ]]; then
        # The helper is this shell's only background job.
        kill %+ 2>/dev/null || true
        wait "$helper" || true
    fi
    if [[ -d "$volume" && $(stat -f %d "$volume") != "$(stat -f %d "$work")" ]]; then
        # The mount could have changed while the test was running. Never detach
        # an unrecognized device, even if it occupies our private mountpoint.
        if [[ -z "$device" ]] || ! df -kP "$volume" |
            awk -v dev="$device" -v mount="$volume" 'NR == 2 { ok = $1 == dev && $NF == mount } END { exit !ok }'; then
            echo "Unexpected mount at $volume. Leaving the image at $image." >&2
            exit 1
        fi
        if ! image_device=$(VAULTA_ENOSPC_RUN="${work##*.}" VAULTA_ENOSPC_DEVICE="$device" \
            /usr/bin/python3 -I -B scripts/test-disk-full-ui.py --detach-device); then
            echo "Could not verify the mounted image. Leaving it at $image." >&2
            exit 1
        fi
        hdiutil detach "$image_device" || {
            echo "Could not detach $volume. Leaving the image at $image." >&2
            exit 1
        }
    fi
    if [[ -d "$volume" ]]; then rmdir "$volume"; fi
    rm -f "$image"
    rmdir "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Leave ample space on the backing filesystem even for a fully written image.
if ! df -kP "$work" | awk 'NR == 2 { ok = $4 >= 1048576 } END { exit !ok }'; then
    echo "Need at least 1 GiB free on the backing filesystem." >&2
    exit 1
fi
mkdir "$volume"
hdiutil create -type SPARSE -size "$size" -layout NONE -fs "$fs" -volname VaultaENOSPC -quiet "$image"
device=$(hdiutil attach -mount required -nobrowse -noautoopen -mountpoint "$volume" "$image" |
    awk -v mount="$volume" '$NF == mount { print $1; found = 1 } END { exit !found }') || {
        echo "Failed to mount the disposable disk image. Aborting." >&2
        exit 1
    }

export VAULTA_ENOSPC_FS="$fs" VAULTA_ENOSPC_RUN=${work##*.} VAULTA_ENOSPC_DEVICE="$device"
if [[ ${#ui_args[@]} != 0 ]]; then
    /usr/bin/python3 -I -B scripts/test-disk-full-ui.py "${ui_args[@]:1}" &
    helper=$!
    scripts/ui-test.sh "${ui_args[@]}"
    status=0
    wait "$helper" || status=$?
    helper=
    exit "$status"
fi
cargo test --locked -p vault-store --test disk_full -- --ignored
