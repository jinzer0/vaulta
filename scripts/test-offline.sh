#!/bin/bash
# Run after scripts/build-bridge.sh. Only the fixture processes are sandboxed.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d /private/tmp/vaulta-offline.XXXXXXXX)
trap 'rm -r -- "$work"' EXIT
swiftc -I apps/macos/Sources/vault_ffiFFI -L target/debug -lvault_ffi \
    apps/macos/Sources/VaultBridge/vault_ffi.swift tests/offline/Offline.swift \
    -o "$work/offline"

# Copy only the encrypted file into a fresh home for each process. Neither an
# index nor a backup nor previously cached credentials follow the test vault.
run_stage() (
    cd "$work/$1"
    exec env -i HOME="$PWD" CFFIXED_USER_HOME="$PWD" TMPDIR="$PWD" PATH=/usr/bin:/bin \
        /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' \
        "$work/offline" "$1"
)
mkdir "$work"/{create,edit,verify}
run_stage create > "$work/ids.json"
cp "$work/create/fixture.kdbx" "$work/edit/"
run_stage edit < "$work/ids.json"
cmp "$work/edit/fixture.kdbx" "$work/edit/export.kdbx"
mv "$work/edit/export.kdbx" "$work/verify/fixture.kdbx"
# The last process cannot consult either source vault or its snapshot history.
rm -r -- "$work/create" "$work/edit"
run_stage verify < "$work/ids.json"
echo "Offline vault and independent export passed across three network-denied Swift processes."
