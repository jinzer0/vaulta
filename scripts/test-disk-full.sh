#!/bin/bash
# Optional macOS integration test. Never accept a caller-supplied volume.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $(uname -s) != Darwin || $# -gt 1 || ( $# == 1 && $1 != --apfs ) || $EUID == 0 ]]; then
    echo "Run scripts/test-disk-full.sh as a regular macOS user, optionally with --apfs." >&2
    exit 1
fi

fs=HFS+
size=64m
if [[ ${1:-} == --apfs ]]; then
    fs=APFS
    size=128m
fi

umask 077
work=$(mktemp -d /private/tmp/vaulta-enospc.XXXXXXXXXX)
image="$work/test.sparseimage"
volume="$work/volume"
device=
cleanup() {
    if [[ -d "$volume" && $(stat -f %d "$volume") != "$(stat -f %d "$work")" ]]; then
        # The mount could have changed while cargo was running. Never detach
        # an unrecognized device, even if it occupies our private mountpoint.
        if [[ -z "$device" ]] || ! df -kP "$volume" |
            awk -v dev="$device" -v mount="$volume" 'NR == 2 { ok = $1 == dev && $NF == mount } END { exit !ok }'; then
            echo "Unexpected mount at $volume. Leaving the image at $image." >&2
            exit 1
        fi
        hdiutil detach "$volume" || {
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

VAULTA_ENOSPC_FS="$fs" VAULTA_ENOSPC_RUN=${work##*.} VAULTA_ENOSPC_DEVICE="$device" \
    cargo test --locked -p vault-store --test disk_full -- --ignored
