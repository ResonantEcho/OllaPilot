#!/bin/bash
set -eu
cd "$(dirname "$0")"
echo "OllaPilot • Checking this Mac"
blocked=0
missing() { echo "Required: $*"; blocked=1; }
if [ "$(uname -s)" != Darwin ]; then
    echo "OllaPilot requires macOS 14 or newer on Apple Silicon."
    exit 1
fi
version=$(sw_vers -productVersion)
if [ "${version%%.*}" -ge 14 ]; then echo "Ready: macOS $version"
else missing "macOS 14 or newer. Found $version. Check System Settings > Software Update."; fi
if [ "$(uname -m)" = arm64 ]; then echo "Ready: Apple Silicon"
else missing "Use an Apple Silicon Mac. If using Rosetta, reopen Terminal in native mode."; fi
for file in Info.plist OllaPilot.swift service.sh; do
    if [ ! -r "$file" ]; then missing "Cannot read $file. Extract the complete project and try again."; fi
done
if ! xcode-select -p >/dev/null 2>&1; then
    missing "Apple Command Line Tools. Run xcode-select --install in Terminal and retry after setup."
elif ! xcrun swiftc --version >/dev/null 2>&1 || ! xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1; then
    missing "Swift compiler or macOS SDK unavailable. Update Command Line Tools or select a working Xcode installation."
else
    echo "Ready: Swift compiler and macOS SDK"
fi
if ! command -v codesign >/dev/null; then missing "macOS codesign is unavailable. Check your system tools and PATH."; fi
dest="$HOME/Applications/OllaPilot.app"
if [ -e "$dest" ]; then missing "Move the existing $dest aside before reinstalling."; fi
if [ -e "$HOME/Applications" ] && { [ ! -d "$HOME/Applications" ] || [ ! -w "$HOME/Applications" ]; }; then
    missing "Check write access to $HOME/Applications."
fi
if [ -x /opt/homebrew/bin/brew ]; then echo "Detected: Homebrew"
else echo "Optional: Homebrew is needed to install Ollama or missing uv. See https://brew.sh"; fi
if [ "$blocked" -ne 0 ]; then echo "Resolve the required items above and rerun this installer."; exit 1; fi
echo "OllaPilot build requirements passed."
if [ "${1:-}" = --check ]; then exit 0; fi
mkdir -p "$HOME/Applications"
tmp=$(mktemp -d "$HOME/Applications/.OllaPilot.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/OllaPilot.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp service.sh "$app/Contents/Resources/"
xcrun swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -O OllaPilot.swift -o "$app/Contents/MacOS/OllaPilot"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ -e "$dest" ]; then
    echo "Move the existing $dest aside before reinstalling."
    exit 1
fi
mv "$app" "$dest"
open "$dest"
