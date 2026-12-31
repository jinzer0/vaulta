#!/bin/bash
# Use only the required synthetic files at the revision of the patched crate.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
revision=f3ba085f0f8a625228f8dcaf49c93e5253db6090
checksums="$PWD/tests/codec-fixtures.sha256"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{corpus/kdbx/{ios,kdbxweb,keys,keepassxc},vectors/kdbx}
while read -r digest path; do
    [[ "$digest" =~ ^[a-f0-9]{64}$ && "$path" =~ ^(corpus/kdbx|vectors)/[a-zA-Z0-9_/-]+\.[a-z0-9]+$ ]]
    if [[ -n "${VAULTA_TEST_KDBX_CORPUS:-}" ]]; then
        cp "$VAULTA_TEST_KDBX_CORPUS/$path" "$work/$path"
    else
        curl --disable --fail --silent --show-error --retry 2 --max-time 30 --max-filesize 1048576 \
            -o "$work/$path" "https://raw.githubusercontent.com/openvireo/openvireo-core/$revision/$path"
    fi
done < "$checksums"
(cd "$work" && shasum -a 256 -c "$checksums" --status)
VAULTA_TEST_KDBX_CORPUS="$work" cargo test --locked -p openvireo-kdbx --lib -- --ignored
