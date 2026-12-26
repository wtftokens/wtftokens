#!/bin/bash
# Local release preparation only. Never upload or sign arbitrary input paths.
set -euo pipefail
cd "$(dirname "$0")/.."
bash macos/dmg.sh
sparkle=$(bash macos/sparkle.sh)
tools="$sparkle/bin"
app=target/macos/wtftokens.app
info="$app/Contents/Info.plist"
account=local.wtftokens.menu
version=$(plutil -extract CFBundleShortVersionString raw "$info")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]]
base="wtftokens-$version-arm64"
prefix="https://github.com/wtftokens/wtftokens/releases/download/v$version/"
work=$(mktemp -d "$PWD/target/release.XXXXXX")
zip="$work/$base.zip"
ditto -c -k --keepParent --norsrc "$app" "$zip"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "$prefix" "$work"
feed="$work/appcast.xml"
bash macos/verify-update.sh "$work"
cp "$zip" "$feed" target/dist/
(cd target/dist && shasum -a 256 "$base.zip" "$base.dmg" appcast.xml > "$base.sha256")
echo "Signed and checked v$version in target/dist. Nothing uploaded."
