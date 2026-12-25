#!/bin/bash
# Build a fresh Apple Silicon app, then package only that app and the Applications link.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
app="$PWD/out/Orbit.app"
widget="$app/Contents/PlugIns/Glance.appex"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
for field in CFBundleShortVersionString CFBundleVersion; do
    if [[ "$(plutil -extract "$field" raw "$app/Contents/Info.plist")" != "$(plutil -extract "$field" raw "$widget/Contents/Info.plist")" ]]; then
        echo "Orbit and its widget have different $field values." >&2
        exit 1
    fi
done
for binary in "$app/Contents/MacOS/Orbit" "$app/Contents/Helpers/OrbitRelaunch" "$widget/Contents/MacOS/Glance"; do
    lipo "$binary" -verify_arch arm64
done

name="Orbit-$version-arm64.dmg"
work="$(mktemp -d "$PWD/.build/dmg.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/volume"
ditto --noextattr --noqtn --norsrc --noacl "$app" "$work/volume/Orbit.app"
codesign --verify --strict --deep "$work/volume/Orbit.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -quiet -volname Orbit -srcfolder "$work/volume" -fs HFS+ -format UDZO "$work/$name"
hdiutil verify -quiet "$work/$name"
(cd "$work" && shasum -a 256 "$name" > SHA256SUMS.txt)
mkdir -p out/release
mv -f "$work/$name" "$work/SHA256SUMS.txt" out/release/
echo "Created out/release/$name"
cat out/release/SHA256SUMS.txt
