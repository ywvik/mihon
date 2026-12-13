#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=".build/Mihon.app"
swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Mihon.iconset
cp "$bin/Mihon" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
swift Tools/Icon.swift
iconutil -c icns .build/Mihon.iconset -o "$app/Contents/Resources/Mihon.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
