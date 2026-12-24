#!/bin/bash
# Builds dist/Hop.app. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
app=../dist/Hop.app

swift build -c release --product Hop 2>&1 | grep -E 'error|complete' || true
bin=$(swift build -c release --show-bin-path)/Hop
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Hop"
strip -x "$app/Contents/MacOS/Hop"
cp Info.plist "$app/Contents/"
# macOS keeps showing an old icon if the version number stays the same.
plutil -replace CFBundleVersion -string "$(date +%Y%m%d.%H%M)" "$app/Contents/Info.plist"

if [ icon.swift -nt .build/Hop.icns ] || [ Sources/Hop/HopMark.swift -nt .build/Hop.icns ]; then
    swiftc -parse-as-library icon.swift Sources/Hop/HopMark.swift -o .build/icon
    .build/icon .build/Hop.iconset
    iconutil -c icns .build/Hop.iconset -o .build/Hop.icns
fi
cp .build/Hop.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built dist/Hop.app ($(du -sh "$app" | cut -f1 | tr -d ' '))"
