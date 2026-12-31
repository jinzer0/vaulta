#!/bin/bash
# Exercise the recovery selector with synthetic frames and no app launch.
set -euo pipefail
cd "$(dirname "$0")"
ui_dev="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
xcrun swiftc -swift-version 5 \
    -F "$ui_dev/Library/Frameworks" -I "$ui_dev/usr/lib" -L "$ui_dev/usr/lib" \
    -Xlinker -rpath -Xlinker "$ui_dev/Library/Frameworks" \
    -Xlinker -rpath -Xlinker "$ui_dev/usr/lib" \
    VaultaRecoveryUITests.swift ConfirmationSelectionChecks.swift -o "$work/checks"
"$work/checks"
