#!/bin/sh
set -eu
archive=$1
expected_version=$2
work=$(mktemp -d "${TMPDIR:-/tmp}/linkcheck-archive.XXXXXX")
trap 'rm -rf "$work"' EXIT
/usr/bin/ditto -x -k "$archive" "$work"
app="$work/链路.app"
plist="$app/Contents/Info.plist"
test -x "$app/Contents/MacOS/LinkCheck"
test -s "$app/Contents/Resources/AppIcon.icns"
/usr/bin/plutil -lint "$plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" = "$expected_version"
architectures=$(/usr/bin/lipo -archs "$app/Contents/MacOS/LinkCheck")
for architecture in arm64 x86_64; do
    printf '%s\n' "$architectures" | tr ' ' '\n' | grep -qx "$architecture"
done
/usr/bin/codesign --verify --deep --strict "$app"
printf 'Verified archived LinkCheck %s (arm64 and x86_64).\n' "$expected_version"
