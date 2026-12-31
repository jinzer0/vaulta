#!/bin/bash
# Run after scripts/build-bridge.sh. Only the fixture processes are sandboxed.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077

# H06 fixture transport is for disposable macOS CI runners.
check_transport() (
    [[ -d "$transport" && -r "$transport" && -x "$transport" ]] || return 1
    shopt -s dotglob nullglob
    entries=("$transport"/*)
    if [[ "$mode" == --export-to ]]; then
        [[ ${#entries[@]} == 0 && -O "$transport" && -w "$transport" &&
            $(/usr/bin/stat -Lf '%OLp' "$transport") == 700 ]]
    else
        [[ ${#entries[@]} == 2 ]] || return 1
        for entry in "${entries[@]}"; do
            case "${entry##*/}" in
                fixture.kdbx|ids.json) [[ -f "$entry" && ! -L "$entry" && -r "$entry" ]] || return 1 ;;
                *) return 1 ;;
            esac
        done
    fi
)

mode=${1:-}
if (( $# != 0 )); then
    if [[ $# != 2 || ( "$mode" != --export-to && "$mode" != --restore-as-nobody ) || ${2:-} != /* ]]; then
        echo "Usage: $0 [--export-to ABSOLUTE_DIRECTORY | --restore-as-nobody ABSOLUTE_DIRECTORY]" >&2
        exit 2
    fi
    transport=$2
    if ! check_transport; then
        if [[ "$mode" == --export-to ]]; then
            echo "Export requires an empty, owner-only (0700) directory." >&2
        else
            echo "Restore requires exactly two readable regular files named fixture.kdbx and ids.json." >&2
        fi
        exit 2
    fi
fi

if [[ "$mode" == --restore-as-nobody ]]; then
    nobody_uid=$(/usr/bin/id -u nobody)
    if [[ "$EUID" == "$nobody_uid" ]]; then
        echo "Restore must be invoked by a different user than nobody." >&2
        exit 1
    fi
fi

work=$(mktemp -d /private/tmp/vaulta-offline.XXXXXXXX)
trap 'rm -r -- "$work"' EXIT
swiftc -I apps/macos/Sources/vault_ffiFFI -L target/debug -lvault_ffi \
    apps/macos/Sources/VaultBridge/vault_ffi.swift tests/offline/Offline.swift \
    -o "$work/offline"

# Copy only the encrypted file into a fresh home for each process. Neither an
# index nor a backup nor previously cached credentials follow the test vault.
run_stage() (
    directory="$work/$1"
    sandbox=(/usr/bin/env -i HOME="$directory" CFFIXED_USER_HOME="$directory" TMPDIR="$directory" PATH=/usr/bin:/bin
        /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)')
    if [[ "$mode" == --restore-as-nobody ]]; then
        # The private restore directory is only traversable by the target UID.
        cd "$work"
        exec /usr/bin/sudo -n -u nobody -- "${sandbox[@]}" /bin/sh -eu -c '
            uid=$(/usr/bin/id -u)
            if [ "$uid" = "$1" ] || [ "$uid" != "$2" ]; then
                echo "Unexpected effective UID for offline restore." >&2
                exit 1
            fi
            cd "$4"
            umask 077
            exec "$3" verify
        ' sh "$EUID" "$nobody_uid" "$work/offline" "$directory"
    fi
    cd "$directory"
    exec "${sandbox[@]}" "$work/offline" "$1"
)

cleanup_restore() {
    # Only the nobody-owned verify subtree can require elevated removal.
    if [[ ! "$work" =~ ^/private/tmp/vaulta-offline\.[a-zA-Z0-9]{8}$ ||
        ! -d "$work" || -L "$work" || ! -O "$work" ]]; then
        echo "Refusing privileged cleanup outside the fresh fixture root." >&2
        return 1
    fi
    /usr/bin/sudo -n -u root -- /bin/rm -rf -- "$work/verify"
    rm -r -- "$work"
}

if [[ "$mode" == --restore-as-nobody ]]; then
    mkdir "$work/verify"
    cat "$transport/fixture.kdbx" > "$work/verify/fixture.kdbx"
    # The caller keeps the oracle private and opens stdin before switching users.
    cat "$transport/ids.json" > "$work/ids.json"
    chmod 0755 "$work/offline"
    trap cleanup_restore EXIT
    /usr/bin/sudo -n -u root -- /usr/sbin/chown -h nobody "$work/verify/fixture.kdbx" "$work/verify"
    chmod 0711 "$work"
    run_stage verify < "$work/ids.json"
    echo "Offline vault restored as nobody with network denied."
    exit 0
fi

mkdir "$work"/{create,edit,verify}
run_stage create > "$work/ids.json"
cp "$work/create/fixture.kdbx" "$work/edit/"
run_stage edit < "$work/ids.json"
cmp "$work/edit/fixture.kdbx" "$work/edit/export.kdbx"
mv "$work/edit/export.kdbx" "$work/verify/fixture.kdbx"
# The last process cannot consult either source vault or its snapshot history.
rm -r -- "$work/create" "$work/edit"
run_stage verify < "$work/ids.json"
if [[ "$mode" == --export-to ]]; then
    cp "$work/verify/fixture.kdbx" "$work/ids.json" "$transport/"
fi
echo "Offline vault and independent export passed across three network-denied Swift processes."
