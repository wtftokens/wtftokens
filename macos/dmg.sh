#!/bin/bash
# Local Apple silicon preview. The first build downloads pinned dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
app="target/macos/wtftokens.app"
py=target/dmg-env/bin/python
layout=macos/Installer/layout.py
version=$(plutil -extract CFBundleShortVersionString raw macos/Info.plist)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]]
name="wtftokens-$version-arm64"
if [[ ! -x "$py" ]]; then
    echo "Prepare the packaging environment as described in docs/GUIDE.md." >&2
    exit 1
fi
if [[ "${1:-}" != --package-only ]]; then bash macos/build.sh; fi
cmp macos/Info.plist "$app/Contents/Info.plist"
codesign --verify --strict --deep "$app"
for exe in "$app"/Contents/MacOS/*; do lipo "$exe" -verify_arch arm64; done
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" macos/Brand.swift macos/Installer/Backdrop.swift -o target/backdrop
target/backdrop
work=$(mktemp -d "$PWD/target/package.XXXXXX")
volume="$work/mount"
mkdir "$volume"
trap 'if mount | grep -Fq " on $volume ("; then hdiutil detach "$volume"; fi' EXIT
hdiutil create -size 48m -fs HFS+ -volname wtftokens "$work/source.dmg"
hdiutil attach -nobrowse -noautoopen -mountpoint "$volume" "$work/source.dmg"
ditto --noextattr "$app" "$volume/wtftokens.app"
cp macos/Installer/Guide.rtf "$volume/Beta Guide.rtf"
ln -s /Applications "$volume/Applications"
mkdir "$volume/.background"
cp target/install.tiff "$volume/.background/install.tiff"
cp "$app/Contents/Resources/AppIcon.icns" "$volume/.VolumeIcon.icns"
SetFile -a C "$volume"
"$py" "$layout" "$volume"
hdiutil detach "$volume"
hdiutil convert "$work/source.dmg" -format UDZO -imagekey zlib-level=9 -o "$work/$name.dmg"
hdiutil verify "$work/$name.dmg"
mkdir -p "$volume"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" "$work/$name.dmg"
"$py" "$layout" "$volume" --verify
if LC_ALL=C grep -aFrq "$HOME/" "$volume/wtftokens.app" "$volume/.DS_Store"; then
    echo "Local path in beta package." >&2
    exit 1
fi
test "$(readlink "$volume/Applications")" = /Applications
diff -qr "$app" "$volume/wtftokens.app"
cmp macos/Installer/Guide.rtf "$volume/Beta Guide.rtf"
codesign --verify --strict --deep "$volume/wtftokens.app"
ditto "$volume/wtftokens.app" "$work/wtftokens.app"
hdiutil detach "$volume"
codesign --verify --strict --deep "$work/wtftokens.app"
mkdir -p "$work/empty/sessions" "$work/empty/projects"
CLAUDE_CONFIG_DIR="$work/empty" CODEX_HOME="$work/empty" "$work/wtftokens.app/Contents/MacOS/wtftokens" --check
mkdir -p target/dist
mv "$work/$name.dmg" "target/dist/$name.dmg"
(cd target/dist && shasum -a 256 "$name.dmg" > "$name.dmg.sha256" && shasum -a 256 -c "$name.dmg.sha256")
