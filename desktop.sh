#!/bin/bash
# Fixed Homebrew cask allowlist. Never accept a URL, executable or arbitrary cask.
set -euo pipefail
control=
if [[ "${2:-}" = install ]] && [[ -n "${OLLAPILOT_CONTROL:-}" ]]; then
    source "$(/usr/bin/dirname "$0")/cancel.sh"
fi
# Full pre-creates a private checkpoint file. Progress is optional and never part of command output.
progress_path=${OLLAPILOT_PROGRESS:-}
unset OLLAPILOT_PROGRESS
checkpoint() {
    if [[ "$progress_path" = /* && -f "$progress_path" && -O "$progress_path" && ! -L "$progress_path" ]]; then
        printf '%s|%s|%s\n' "$1" "$2" "$3" 2>/dev/null > "$progress_path" || :
    fi
}
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
export HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_UPGRADE=1
unset HOMEBREW_CASK_OPTS
brew=/opt/homebrew/bin/brew
system=/Applications
personal="$HOME/Applications"
case "${1:-}" in
    anything) cask=anythingllm; name=AnythingLLM ;;
    chatbox) cask=chatbox; name=Chatbox ;;
    cherry) cask=cherry-studio; name="Cherry Studio" ;;
    lobe) cask=lobehub; name=LobeHub ;;
    *) exit 64 ;;
esac
bundle="$name.app"
find_app() {
    local dir
    for dir in "$system" "$personal"; do
        if [ -d "$dir/$bundle" ] && [ -f "$dir/$bundle/Contents/Info.plist" ]; then
            printf '%s\n' "$dir/$bundle"
            return 0
        fi
    done
    return 1
}
required() { echo "Required: $*"; blocked=1; }
preflight() {
    local dir installed
    blocked=0
    for dir in "$system" "$personal"; do
        if [ -e "$dir/$bundle" ] || [ -L "$dir/$bundle" ]; then
            required "$dir/$bundle already exists. It will not be overwritten."
            return 1
        fi
    done
    destination="$system"
    if [ ! -d "$system" ] || [ ! -w "$system" ]; then
        destination="$personal"
        if [ -e "$personal" ] || [ -L "$personal" ]; then
            if [ ! -d "$personal" ] || [ ! -w "$personal" ]; then required "Check write access to $personal."; fi
        elif [ ! -w "$HOME" ]; then required "Cannot create $personal."; fi
    fi
    if [ ! -x "$brew" ]; then
        required "Homebrew is missing. Install Apple Silicon Homebrew from https://brew.sh and check again."
    elif ! installed=$("$brew" list --cask -1 2>/dev/null); then
        required "Cannot read installed casks. Repair Homebrew at https://brew.sh and retry."
    elif printf '%s\n' "$installed" | grep -Fx "$cask" >/dev/null; then
        required "Homebrew already manages $cask. Locate or repair the existing application before retrying."
    else
        echo "Ready: Homebrew"
    fi
    echo "Plan: Install $name in $destination with Homebrew. macOS may request approval on first launch."
    if [ "$cask" = anythingllm ]; then
        echo "AnythingLLM uses the vendor's latest image without a pinned Homebrew checksum. macOS Gatekeeper will assess the app."
    fi
    return "$blocked"
}
case "${2:-}" in
    path) find_app ;;
    verify)
        app=$(find_app)
        spctl --assess --type execute "$app"
        echo ok
        ;;
    latest)
        curl -q -fsS --max-time 20 "https://formulae.brew.sh/api/cask/$cask.json" |
            plutil -extract version raw -expect string -o - -
        ;;
    preflight) preflight || exit 0 ;;
    install)
        checkpoint 1 3 "Checking Homebrew and destination"
        preflight >&2 || exit 1
        if [ -n "$control" ]; then protect_install; fi
        mkdir -p "$destination"
        checkpoint 2 3 "Installing $name with Homebrew"
        "$brew" install --quiet --cask --appdir="$destination" "homebrew/cask/$cask" </dev/null
        checkpoint 3 3 "Verifying $name with macOS"
        app="$destination/$bundle"
        if [ ! -f "$app/Contents/Info.plist" ]; then
            echo "Required: Unable to verify $app after installation." >&2
            exit 1
        fi
        if ! spctl --assess --type execute "$app"; then
            echo "Required: Gatekeeper did not approve $app. Leave it closed and verify the installer with the publisher." >&2
            exit 1
        fi
        echo "Installed $name."
        ;;
    *) exit 64 ;;
esac
