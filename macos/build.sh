#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --locked --release
app="target/macos/wtftokens.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" target/AppIcon.iconset
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" macos/Brand.swift macos/Artwork/Icons.swift -o target/draw-icons
target/draw-icons
iconutil -c icns target/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp macos/Info.plist "$app/Contents/"
install -m 755 target/release/wtftokens "$app/Contents/MacOS/engine"
swiftc -target arm64-apple-macosx14.0 -parse-as-library -module-cache-path "$PWD/target/swift-cache" macos/*.swift -o target/menu-bin
install -m 755 target/menu-bin "$app/Contents/MacOS/wtftokens"
codesign --force --sign - "$app/Contents/MacOS/engine"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
