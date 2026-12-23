#!/bin/bash
set -eu
cd "$(dirname "$0")"
[ "$(uname -m)" = arm64 ] || { echo "Use an Apple Silicon Mac in native mode."; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
    echo "Finish installing Apple's command line tools, then run this again."
    xcode-select --install
    exit 1
fi
mkdir -p "$HOME/Applications"
tmp=$(mktemp -d "$HOME/Applications/.LocalDeck.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/LocalDeck.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp service.sh "$app/Contents/Resources/"
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -O LocalDeck.swift -o "$app/Contents/MacOS/LocalDeck"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
dest="$HOME/Applications/LocalDeck.app"
if [ -e "$dest" ]; then
    echo "Move the existing $dest aside before reinstalling."
    exit 1
fi
mv "$app" "$dest"
open "$dest"
