#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ -n "${MACPASS_APP:-}" ]]; then
    frameworks="$MACPASS_APP/Contents/Frameworks"
    codesign --verify --deep --strict "$MACPASS_APP"
    report_bundle() {
        local version build
        version=$(plutil -extract CFBundleShortVersionString raw "$2")
        build=$(plutil -extract CFBundleVersion raw "$2")
        [[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ && "$build" =~ ^[0-9]+$ ]] || {
            echo "Unrecognized $1 version" >&2
            exit 1
        }
        printf '%s %s (%s)\n' "$1" "$version" "$build" >&2
    }
    report_bundle MacPass "$MACPASS_APP/Contents/Info.plist"
    report_bundle KeePassKit "$frameworks/KeePassKit.framework/Resources/Info.plist"
    export MACPASS_PROBE="$work/macpass"
    clang -fobjc-arc -framework Foundation -F "$frameworks" -framework KeePassKit \
        -Wl,-rpath,"$frameworks" experiments/kdbx/macpass.m -o "$MACPASS_PROBE"
fi
if [[ -n "${KEEPASSXC_CLI:-}" ]]; then
    profile="$work/version"
    mkdir -p "$profile/.config"
    cli=$(command -v "$KEEPASSXC_CLI")
    [[ "$cli" = /* ]] || cli="$PWD/$cli"
    probe=("$cli" --version)
    if [[ "$OSTYPE" == darwin* ]]; then
        probe=(/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' "${probe[@]}")
    fi
    version=$(cd "$profile" && env -i PATH=/usr/bin:/bin HOME="$profile" \
        CFFIXED_USER_HOME="$profile" XDG_CONFIG_HOME="$profile/.config" TMPDIR="$profile" \
        "${probe[@]}" </dev/null 2>/dev/null)
    if [[ "$version" =~ ^(KeePassXC[[:space:]])?([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
        printf 'KeePassXC %s\n' "${BASH_REMATCH[2]}" >&2
    else
        echo "Unrecognized KeePassXC version" >&2
        exit 1
    fi
    export KEEPASSXC_CLI="$cli"
fi
cargo run --quiet --locked --manifest-path experiments/kdbx/Cargo.toml
if [[ -n "${MACPASS_PROBE:-}${KEEPASSXC_CLI:-}" ]]; then
    cargo test --locked -p vault-core --test external -- --ignored >&2
fi
