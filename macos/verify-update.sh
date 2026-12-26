#!/bin/bash
# No Keychain access. Accept only the signed release pair for the built app.
set -euo pipefail
cd "$(dirname "$0")/.."
info=target/macos/wtftokens.app/Contents/Info.plist
cmp macos/Info.plist "$info"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
public=$(plutil -extract SUPublicEDKey raw "$info")
feed="$1/appcast.xml"
zip="$1/wtftokens-$version-arm64.zip"
signature=$(python3 tests/update.py "$info" "$feed" "$zip")
swiftc -module-cache-path "$PWD/target/swift-cache" tests/VerifyUpdate.swift -o target/verify-update
target/verify-update "$public" "$feed" "$zip" "$signature"
