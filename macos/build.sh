#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cargo build --locked --release
app="target/macos/wtftokens.app"
mkdir -p "$app/Contents/MacOS"
cp macos/Info.plist "$app/Contents/"
install -m 755 target/release/wtftokens "$app/Contents/MacOS/engine"
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" macos/Menu.swift macos/Preview.swift -o target/menu-bin
install -m 755 target/menu-bin "$app/Contents/MacOS/wtftokens"
codesign --force --sign - "$app/Contents/MacOS/engine"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
