#!/bin/sh
set -eu
cd "$(dirname "$0")/../apps/extension"

chrome=.output/chrome-mv3
firefox=.output/firefox-mv3
lock=.output/.build-lock
mkdir -p .output
mkdir "$lock"

finish() {
    build_status=$?
    trap - EXIT HUP INT TERM
    if [ "$build_status" -ne 0 ]; then
        rm -rf "$chrome" "$firefox" || :
    fi
    rm -rf "$lock" || :
    exit "$build_status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

rm -rf "$chrome" "$firefox"
notices="$lock/Third-Party-Notices.txt"
python3 ../../scripts/notices.py extension > "$notices"
test -s "$notices"
wxt build
wxt build -b firefox
cp "$notices" "$chrome/"
cp "$notices" "$firefox/"
