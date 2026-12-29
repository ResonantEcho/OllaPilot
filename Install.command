#!/bin/bash
set -eu
cd "$(dirname "$0")"
edition=${OLLAPILOT_EDITION-Lite}
sources=(OllaPilot.swift InstallControl.swift Engines.swift Studio.swift ChatInterfaces.swift Guides.swift Models.swift Glossary.swift)
flags=(-swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -O)
case "$edition" in
    Lite) ;;
    Full)
        flags+=(-D FULL)
        sources+=(Full.swift Health.swift Manager.swift)
        ;;
    *) echo "OLLAPILOT_EDITION must be Lite or Full."; exit 64 ;;
esac
name="OllaPilot $edition"
echo "$name • Checking this Mac"
mode=${1:-install}
case "$mode" in
    install|--check|--verify-build) ;;
    *) echo "Usage: bash Install.command [--check|--verify-build]"; exit 64 ;;
esac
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
elif [ "$mode" = --verify-build ] && [ "$(uname -m)" = x86_64 ]; then
    echo "Cross-compiling for Apple Silicon. This Mac cannot run the test bundle."
else missing "Use an Apple Silicon Mac. If using Rosetta, reopen Terminal in native mode."; fi
for file in OllaPilot.png Info.plist "${sources[@]}" service.sh desktop.sh libre.sh cancel.sh engines.sh; do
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
dest="$HOME/Applications/$name.app"
if [ "$mode" != --verify-build ]; then
    if [ -e "$dest" ]; then missing "Move the existing $dest aside before reinstalling."; fi
    if [ -e "$HOME/Applications" ] && { [ ! -d "$HOME/Applications" ] || [ ! -w "$HOME/Applications" ]; }; then
        missing "Check write access to $HOME/Applications."
    fi
fi
if [ -x /opt/homebrew/bin/brew ]; then echo "Detected: Homebrew"
else echo "Optional: Homebrew is needed to install Ollama or missing uv. See https://brew.sh"; fi
if [ "$blocked" -ne 0 ]; then echo "Resolve the required items above and rerun this installer."; exit 1; fi
echo "OllaPilot build requirements passed."
if [ "${1:-}" = --check ]; then exit 0; fi
if [ "$mode" = --verify-build ]; then
    staging="${TMPDIR:-/tmp}"
else
    staging="$HOME/Applications"
    mkdir -p "$staging"
fi
tmp=$(mktemp -d "$staging/.OllaPilot.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/$name.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
if [ -n "${OLLAPILOT_BUILD_NUMBER:-}" ]; then
    [[ "$OLLAPILOT_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid build number."; exit 64; }
    plutil -replace CFBundleVersion -string "$OLLAPILOT_BUILD_NUMBER" "$app/Contents/Info.plist"
    test "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$OLLAPILOT_BUILD_NUMBER"
fi
if [ "$edition" = Full ]; then
    plutil -replace CFBundleIdentifier -string io.ollapilot.manager.full "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "$name" "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$app/Contents/Info.plist"
fi
cp service.sh desktop.sh libre.sh cancel.sh engines.sh "$app/Contents/Resources/"
icons="$tmp/OllaPilot.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" OllaPilot.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" OllaPilot.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/OllaPilot.icns"
test -s "$app/Contents/Resources/OllaPilot.icns"
xcrun swiftc "${flags[@]}" "${sources[@]}" -o "$app/Contents/MacOS/OllaPilot"
xcrun lipo "$app/Contents/MacOS/OllaPilot" -verify_arch arm64
codesign --force --sign - "$app"
codesign --verify --strict "$app"
test -x "$app/Contents/MacOS/OllaPilot"
for script in service.sh desktop.sh libre.sh cancel.sh engines.sh; do cmp "$app/Contents/Resources/$script" "$script"; done
if [ "$mode" = --verify-build ]; then
    if [ -n "${OLLAPILOT_BUILD_DMG:-}" ]; then
        output="$OLLAPILOT_BUILD_DMG"
        if [ -e "$output" ] || [ -L "$output" ]; then echo "Build image already exists."; exit 1; fi
        payload="$tmp/payload"
        mkdir "$payload"
        mv "$app" "$payload/$name.app"
        ln -s /Applications "$payload/Applications"
        image="$tmp/OllaPilot.dmg"
        hdiutil create -volname "$name" -srcfolder "$payload" -fs HFS+ -format UDZO "$image"
        hdiutil verify "$image"
        mv -n "$image" "$output"
        test ! -e "$image"
        echo "Verified disk image: $output"
    fi
    echo "Verified signed $name bundle and helper."
    exit 0
fi
if [ -e "$dest" ]; then
    echo "Move the existing $dest aside before reinstalling."
    exit 1
fi
mv "$app" "$dest"
open "$dest"
