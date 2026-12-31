#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="$PWD/target"
profile=debug
if [[ $# == 1 && ${1:-} == --candidate ]]; then
    profile=release
    cargo build --locked --release -p vault-ffi --lib
elif [[ $# == 0 ]]; then
    cargo build --locked -p vault-ffi --lib
else
    echo "Usage: scripts/build-bridge.sh [--candidate]" >&2
    exit 2
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# The bindgen tool runs locally and is never bundled.
cargo run --locked -p vault-ffi --features bindgen --bin vaulta-bindgen -- generate \
  --library "target/$profile/libvault_ffi.a" --language swift --out-dir "$tmp" --no-format
sources=apps/macos/Sources
mkdir -p "$sources"/{vault_ffiFFI,VaultBridge}
cp "$tmp/vault_ffi.swift" "$sources/VaultBridge/"
cp "$tmp/vault_ffiFFI.h" "$sources/vault_ffiFFI/"
cp "$tmp/vault_ffiFFI.modulemap" "$sources/vault_ffiFFI/module.modulemap"
