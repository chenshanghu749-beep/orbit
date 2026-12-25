#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build out
scratch="$(mktemp -d "$PWD/.build/pack.XXXXXX")"
bundle="$scratch/Orbit.app"
mac="$bundle/Contents"
desk="$mac/PlugIns/Glance.appex"
mkdir -p "$mac/MacOS" "$mac/Resources" "$mac/Helpers" "$desk/Contents/MacOS"
flags=(-swift-version 6 -target arm64-apple-macos14.0 -j 4 -parse-as-library -O -warnings-as-errors)
swiftc "${flags[@]}" Shared/*.swift Readers/*.swift App/*.swift -o "$mac/MacOS/Orbit"
swiftc "${flags[@]}" App/{UpdateSwap,WidgetRecovery}.swift Tooling/OrbitRelaunch.swift -o "$mac/Helpers/OrbitRelaunch"
swiftc "${flags[@]}" -application-extension -Xlinker -e -Xlinker _NSExtensionMain Shared/*.swift Widget/*.swift -o "$desk/Contents/MacOS/Glance"
# A Swift main alone will register with PlugInKit but crash on widget discovery.
if ! nm -u "$desk/Contents/MacOS/Glance" | grep -E '(^|[[:space:]])_NSExtensionMain$' >/dev/null; then
    echo "Missing WidgetKit extension entry point" >&2
    exit 1
fi
swift Tooling/Icon.swift Project/Orbit.png "$scratch/Orbit.iconset"
iconutil --convert icns "$scratch/Orbit.iconset" --output "$mac/Resources/Orbit.icns"
cp Project/LobeIcons-LICENSE.txt "$mac/Resources/"
cp Project/Orbit.plist "$mac/Info.plist"
cp Project/Glance.plist "$desk/Contents/Info.plist"
plutil -lint "$mac/Info.plist" "$desk/Contents/Info.plist" Project/Glance.entitlements
codesign -s - --force --entitlements Project/Glance.entitlements "$desk"
codesign -s - --force "$mac/Helpers/OrbitRelaunch"
codesign -s - --force "$bundle"
codesign --verify --strict --deep "$bundle"
dest="$PWD/out/Orbit.app"
if [[ -e "$dest" ]]; then
    mv "$dest" "$scratch/previous.bundle"
fi
mv "$bundle" "$dest"
printf 'Built %s\n' "$dest"

# An installed local build can watch this project's output for future versions.
# Never embed a developer's local path in the app or register it on ordinary builds.
if [[ "${1:-}" == "--register-local-updates" ]]; then
    dir="$HOME/Library/Application Support/Agent Pulse Next"
    (umask 077
     mkdir -p "$dir"
     pointer=$(mktemp "$dir/local-build.XXXXXX")
     printf '%s' "$dest" > "$pointer"
     mv -f "$pointer" "$dir/local-build.txt")
fi
