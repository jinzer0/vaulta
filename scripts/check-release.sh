#!/bin/bash -p
# Verify an already signed and stapled direct-distribution candidate or update.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
umask 077
[[ $# -eq 2 ]] || { echo "Usage: check-release.sh APP TEAM_ID" >&2; exit 2; }
app=$1
team=$2
[[ "$app" = /* ]] || app="$PWD/$app"
[[ "$team" =~ ^[A-Z0-9]{10}$ && "$app" = *.app && -d "$app" && ! -L "$app" ]]
# This app's package layout needs no symlinks. Never follow one in the tamper test.
unexpected=$(find "$app" ! -type d ! -type f -print)
[[ -z "$unexpected" ]]
for file in MacOS/Vaulta Helpers/native-host Helpers/vaulta; do
    [[ -f "$app/Contents/$file" && -x "$app/Contents/$file" ]]
done

# Developer ID Application only, with the team supplied independently of the app.
requirement="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\""
codesign --verify --strict --deep -R="$requirement and identifier \"dev.vaulta.experimental\"" "$app"
for helper in native-host vaulta; do
    codesign --verify --strict -R="$requirement" "$app/Contents/Helpers/$helper"
done
xcrun stapler validate "$app"
spctl --assess --type execute --ignore-cache --no-cache --verbose "$app"

work=$(mktemp -d /private/tmp/vaulta-check.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
copy="$work/modified.app"
ditto "$app" "$copy"
codesign --verify --strict --deep "$copy"
[[ ! -L "$copy/Contents" && ! -L "$copy/Contents/MacOS" && ! -L "$copy/Contents/MacOS/Vaulta" ]]
printf 'tamper' >> "$copy/Contents/MacOS/Vaulta"
result=0
codesign --verify --strict --deep "$copy" 2>/dev/null || result=$?
# codesign status 1 is verification failure. Tool errors are not a passing control.
[[ "$result" = 1 ]] || { echo "Tamper rejection check failed" >&2; exit 1; }
