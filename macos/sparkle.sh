#!/bin/bash
# Fetch the pinned upstream distribution. Always verify the tarball before use.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.1
digest=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
archive="target/Sparkle-$version.tar.xz"
mkdir -p target
scratch=$(mktemp -d "$PWD/target/sparkle.XXXXXX")
if [[ ! -f "$archive" ]]; then
    curl --fail --location --silent --show-error --proto '=https' --proto-redir '=https' \
        --max-time 120 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" \
        -o "$scratch/download"
    echo "$digest  $scratch/download" | shasum -a 256 --check >&2
    mv "$scratch/download" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check >&2
tar -xf "$archive" -C "$scratch" Sparkle.framework bin LICENSE
codesign --verify --deep --strict "$scratch/Sparkle.framework"
printf '%s\n' "$scratch"
