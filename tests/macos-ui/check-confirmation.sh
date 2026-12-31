#!/bin/bash
# Exercise the recovery selector with synthetic frames and no app launch.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
xcrun swiftc -swift-version 5 ConfirmationSelection.swift ConfirmationSelectionChecks.swift -o "$work/checks"
"$work/checks"
