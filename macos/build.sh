#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Avoid embedding the developer's home directory in Rust panic locations.
CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/build" cargo build --locked --release
sparkle=$(bash macos/sparkle.sh)
stage=$(mktemp -d "$PWD/target/build.XXXXXX")
app="$stage/wtftokens.app"
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" target/AppIcon.iconset
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" macos/Brand.swift macos/Artwork/Icons.swift -o target/draw-icons
target/draw-icons
iconutil -c icns target/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp macos/Info.plist "$app/Contents/"
python3 macos/Installer/notices.py > "$app/Contents/Resources/Licenses.txt"
cat "$sparkle/LICENSE" >> "$app/Contents/Resources/Licenses.txt"
install -m 755 target/release/wtftokens "$app/Contents/MacOS/engine"
swiftc -target arm64-apple-macosx14.0 -parse-as-library -module-cache-path "$PWD/target/swift-cache" -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks macos/*.swift -o "$stage/menu-bin"
install -m 755 "$stage/menu-bin" "$app/Contents/MacOS/wtftokens"
if LC_ALL=C grep -aFq "$HOME/" "$app/Contents/MacOS/"*; then
    echo "Build contains a local home path, refusing to package." >&2
    exit 1
fi
codesign --force --sign - "$app/Contents/MacOS/engine"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
mkdir -p target/macos
if [[ -e target/macos/wtftokens.app ]]; then
    mv target/macos/wtftokens.app "$stage/previous.app"
fi
mv "$app" target/macos/
