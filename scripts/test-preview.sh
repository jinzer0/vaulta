#!/bin/bash
# Test the app's actual attachment decoder and renderer, without launching its UI.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d /private/tmp/vaulta-preview.XXXXXXXX)
trap 'rm -r -- "$work"' EXIT
HOME="$work" CFFIXED_USER_HOME="$work" TMPDIR="$work" \
    swiftc -module-cache-path "$work/modules" apps/macos/Sources/Vaulta/Features/AttachmentPreview.swift \
    tests/preview/Preview.swift -o "$work/preview"

run_preview() (
    mkdir "$work/$1"
    cd "$work/$1"
    exec env -i HOME="$PWD" CFFIXED_USER_HOME="$PWD" TMPDIR="$PWD" PATH=/usr/bin:/bin \
        /usr/bin/sandbox-exec -D "FIXTURE=$PWD" -p "$profile$2" "$work/preview" "$1"
)
profile='(version 1)(allow default)(deny network*)(deny file-write*)
         (deny file-read* (subpath "/Users") (subpath "/private/var/folders"))'
# Give only the control process write access to its disposable home.
run_preview control '(allow file-write* (subpath (param "FIXTURE")))'
run_preview denied ''
echo "TXT and PDF previews passed with file writes and network access denied."
