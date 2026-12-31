#!/bin/sh
set -eu
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc Sources/Vaulta/DesktopSettings.swift Sources/Vaulta/Records.swift Sources/Vaulta/Model.swift Tests/VaultaTests/DesktopTests.swift Checks/Runner.swift -o "$build/check"
"$build/check"
