#!/bin/bash
# Both outputs are experimental and ad-hoc signed. The optimized candidate
# requires separate distribution signing, notarization and release checks.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
# SwiftPM's linker and the staging paths below share this Cargo output tree.
export CARGO_TARGET_DIR="$PWD/target"
profile=debug
cargo_profile=dev
out=dist
if [[ $# == 1 && ${1:-} == --candidate ]]; then
    profile=release
    cargo_profile=release
    out=dist/candidate
elif [[ $# != 0 ]]; then
    echo "Usage: scripts/build-app.sh [--candidate]" >&2
    exit 2
fi

work=
stage="Rust standard-library notice"
finish() {
    local status=$?
    local cleanup_status
    if [[ -n "$work" && -d "$work/previous.app" && ! -e "$out/Vaulta.app" ]]; then
        if ! mv "$work/previous.app" "$out/Vaulta.app"; then
            printf 'Previous app retained at: %s\n' "$work/previous.app" >&2 || :
            work=
            if (( status == 0 )); then status=1; fi
        fi
    fi
    if [[ -n "$work" ]]; then
        rm -rf "$work" || {
            cleanup_status=$?
            if (( status == 0 )); then
                status=$cleanup_status
                stage="Staging cleanup"
            fi
        }
    fi
    if (( status != 0 )); then
        printf '\nVaulta app stage: %s\n' "$stage" >&2 || :
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Use Cargo's compiler environment overrides, or the active rustup/PATH compiler.
rust_sysroot=$("${RUSTC-${CARGO_BUILD_RUSTC-rustc}}" --print sysroot)
rust_notice="$rust_sysroot/share/doc/rust/COPYRIGHT-library.html"
if [[ ! -f "$rust_notice" || ! -r "$rust_notice" || ! -s "$rust_notice" ]]; then
    printf 'Rust standard library copyright notice unavailable: %s\n' "$rust_notice" >&2
    exit 1
fi

stage="UniFFI bridge"
scripts/build-bridge.sh "$@"
stage="Rust helpers"
cargo build --locked --profile "$cargo_profile" -p vault-cli -p native-host
stage="Static library selection"
mkdir -p "$out"
work=$(mktemp -d "$PWD/$out/.build.XXXXXXXX")
# A new absolute link input selects this profile and forces a relink after Rust changes.
archive="$PWD/target/$profile/libvault_ffi.a"
export VAULTA_RUST_ARCHIVE="$work/libvault_ffi.a"
ln -s "$archive" "$VAULTA_RUST_ARCHIVE"
stage="Swift application"
link_map="$work/Vaulta.link.map"
swift build --package-path apps/macos -c "$profile" --product Vaulta \
    -Xlinker -map -Xlinker "$link_map"
if ! /usr/bin/grep -Fq -e "$VAULTA_RUST_ARCHIVE" -e "$archive" "$link_map"; then
    echo "Vaulta did not link the selected Rust archive." >&2
    exit 1
fi
bin=$(swift build --package-path apps/macos -c "$profile" --show-bin-path)
stage="Bundle files"
app="$work/Vaulta.app"
mkdir -p "$app/Contents/"{MacOS,Resources,Helpers}
cp packaging/Info.plist "$app/Contents/"
cp "$bin/Vaulta" "$app/Contents/MacOS/"
cp "target/$profile"/{native-host,vaulta} "$app/Contents/Helpers/"
cp LICENSE "$app/Contents/Resources/"
cp "$rust_notice" "$app/Contents/Resources/Rust-Standard-Library-Copyright.html"
cp crates/vault-codes/NOTICE.md "$app/Contents/Resources/Wordlist-Notice.md"
stage="Third-party notices"
python3 scripts/notices.py macos > "$app/Contents/Resources/Third-Party-Notices.txt"
stage="Swift resources"
for bundle in "$bin"/*.bundle; do
    [[ -e "$bundle" ]] && ditto "$bundle" "$app/Contents/Resources/$(basename "$bundle")"
done
stage="Ad-hoc signing"
for helper in "$app"/Contents/Helpers/*; do
    codesign --force --sign - "$helper"
done
codesign --force --sign - "$app"
stage="Signature verification"
codesign --verify --strict --deep "$app"
stage="Bundle publication"
if [[ -e "$out/Vaulta.app" ]]; then
    mv "$out/Vaulta.app" "$work/previous.app"
fi
if ! mv "$app" "$out/Vaulta.app"; then
    exit 1
fi
if [[ "$profile" == release ]]; then
    echo "Experimental optimized candidate (ad-hoc signed, not notarized): $PWD/$out/Vaulta.app"
else
    echo "Experimental build for synthetic data only: $PWD/dist/Vaulta.app"
fi
