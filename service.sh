#!/bin/bash
set -eu
umask 077
control=
if [[ "${2:-}" = install || "${2:-}" = setup ]] && [[ -n "${OLLAPILOT_CONTROL:-}" ]]; then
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
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH="$PATH:$HOME/.local/bin"
export HOMEBREW_NO_ANALYTICS=1
brew=/opt/homebrew/bin/brew
root="$HOME/Library/Application Support/OllaPilot"
ollama=/opt/homebrew/opt/ollama/bin/ollama
web="$root/env/bin/open-webui"
install_homebrew() (
    set -eu
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    if [ -e "$brew" ] || [ -L "$brew" ]; then
        "$brew" --version >/dev/null
        return
    fi
    checkpoint 1 5 "Finding the latest Homebrew installer"
    work=$(mktemp -d "${TMPDIR:-/tmp}/ollapilot.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
    download() {
        set -- curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --max-time 300 --max-filesize 268435456 -o "$2" "$1"
        if [ -n "$control" ]; then cancelable_download "$@"; else "$@"; fi
    }
    download https://api.github.com/repos/Homebrew/brew/releases/latest "$work/release.json"
    for ((i=0; i<32; i++)); do
        url=$(plutil -extract "assets.$i.browser_download_url" raw -o - "$work/release.json" 2>/dev/null) || break
        if [[ "$url" =~ ^https://github\.com/Homebrew/brew/releases/download/[0-9.]+/Homebrew-[0-9.]+\.pkg$ ]]; then
            digest=$(plutil -extract "assets.$i.digest" raw -o - "$work/release.json")
            [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || exit 1
            pkg="$work/Homebrew.pkg"
            checkpoint 2 5 "Downloading Homebrew"
            download "$url" "$pkg"
            checkpoint 3 5 "Verifying Homebrew package and signature"
            actual=$(shasum -a 256 "$pkg")
            [ "${actual%% *}" = "${digest#sha256:}" ] || exit 1
            pkgutil --check-signature "$pkg" >/dev/null
            spctl --assess --type install "$pkg"
            # Verify the exact bytes again in a root-only directory after authorization.
            script=$(cat <<'PRIVILEGED'
set -eu
umask 077
dir=$(/usr/bin/mktemp -d /private/tmp/OllaPilot.XXXXXXXX)
trap '/bin/rm -rf "$dir"' EXIT
/bin/cp "$1" "$dir/Homebrew.pkg"
actual=$(/usr/bin/shasum -a 256 "$dir/Homebrew.pkg")
[ "${actual%% *}" = "$2" ]
/usr/sbin/pkgutil --check-signature "$dir/Homebrew.pkg" >/dev/null
/usr/sbin/spctl --assess --type install "$dir/Homebrew.pkg"
/usr/sbin/installer -pkg "$dir/Homebrew.pkg" -target /
PRIVILEGED
)
            if [ -n "$control" ]; then protect_install; fi
            checkpoint 4 5 "Installing Homebrew · Approve the macOS prompt if asked"
            osascript - "$script" "$pkg" "${digest#sha256:}" <<'APPLESCRIPT' >/dev/null
on run argv
    set cmd to "/bin/sh -c " & quoted form of (item 1 of argv) & " sh " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv)
    do shell script cmd with administrator privileges
end run
APPLESCRIPT
            checkpoint 5 5 "Checking Homebrew"
            "$brew" --version >/dev/null
            echo "Homebrew installed."
            exit 0
        fi
    done
    exit 1
)
if [ "$1" = homebrew ] && [ "$2" = install ]; then
    install_homebrew
    exit $?
fi
select_service() {
    case "$1" in
        ollama) binary="$ollama"; port=11434; label=Ollama ;;
        web) binary="$web"; port=8080; label="Open WebUI" ;;
        *) exit 64 ;;
    esac
}
free_port() {
    if nc -z -w 1 127.0.0.1 "$port"; then
        echo "Port $port is occupied. Stop its owner first." >&2
        exit 1
    fi
}
web_version() {
    "$root/env/bin/python" -I -c 'import sys
from importlib.metadata import version
if sys.version_info[:2] != (3, 12): sys.exit(1)
print(version("open-webui"))'
}
required() { echo "Required: $*"; blocked=1; }
check_install() {
    blocked=0
    if ! command -v nc >/dev/null; then required "Restore the macOS nc utility to check the service port."
    elif nc -z -w 1 127.0.0.1 "$port"; then required "Port $port is occupied. Stop its owner first."
    else echo "Available: port $port"; fi
    if [ -x "$binary" ]; then
        if [ "$1" = web ] && ! web_version >/dev/null 2>&1; then
            required "Open WebUI is incomplete. Quit OllaPilot, move $root/env aside and reinstall. Keep the data folder."
        else
            required "Already installed. Refresh the dashboard."
        fi
    fi
    if [ -e "$root" ] && { [ ! -d "$root" ] || [ ! -w "$root" ]; }; then
        required "Check write access to $root."
    fi
    needs_brew=1
    if [ "$1" = ollama ]; then
        if [ ! -x "$binary" ] && { [ -d /Applications/Ollama.app ] || [ -d "$HOME/Applications/Ollama.app" ] || command -v ollama >/dev/null; }; then
            required "Existing Ollama installation detected. Use its own launcher to avoid conflicts."
        fi
        echo "Plan: Install the Ollama server. Models are separate."
    else
        if command -v uv >/dev/null; then
            needs_brew=0
            if uv --version >/dev/null 2>&1; then echo "Ready: uv"
            else required "uv cannot run. Repair or update uv before continuing."; fi
        else
            echo "Plan: Install missing uv with Homebrew."
        fi
        if [ -e "$root/env" ] || [ -L "$root/env" ]; then
            if "$root/env/bin/python" -I -c 'import sys; sys.exit(sys.version_info[:2] != (3,12))' >/dev/null 2>&1; then
                echo "Ready: existing Python 3.12 environment"
            else
                required "The private Python environment is damaged or incompatible. Quit OllaPilot, move $root/env aside and retry. Keep the data folder."
            fi
        elif [ "$needs_brew" = 0 ] && uv python find --offline --no-python-downloads 3.12 >/dev/null 2>&1; then
            echo "Ready: Python 3.12 found. A private environment will be created."
        else
            echo "Plan: Create a private Python 3.12 environment. uv will download Python if needed."
        fi
        echo "Plan: Install Open WebUI. Existing external chats are not imported."
    fi
    if [ "$needs_brew" = 1 ]; then
        if "$brew" --version >/dev/null 2>&1; then echo "Ready: Homebrew"
        elif [ -e "$brew" ] || [ -L "$brew" ]; then required "Homebrew needs repair. Visit https://brew.sh for support."
        else required "Homebrew is missing. Install it below or visit https://brew.sh."; fi
    fi
    return "$blocked"
}
compatible_endpoint() {
    local response version
    response=$(curl -q --noproxy '*' --max-time 2 --max-filesize 65536 -fsS "http://127.0.0.1:$port/api/version") || return 1
    version=$(printf '%s' "$response" | plutil -extract version raw -expect string -o - - 2>/dev/null) || return 1
    [ -n "$version" ]
}
setup_pair() {
    local id failed=0
    local pending=()
    for id in ollama web; do
        select_service "$id"
        echo "$label"
        if nc -z -w 1 127.0.0.1 "$port" 2>/dev/null; then
            if compatible_endpoint; then
                echo "Skip: $label is already running on port $port."
            else
                echo "Required: Port $port is occupied without a compatible version response. Stop its owner and retry."
                failed=1
            fi
        elif [ -x "$binary" ] && { [ "$id" = ollama ] || web_version >/dev/null 2>&1; }; then
            echo "Skip: $label is already installed."
        elif check_install "$id"; then
            pending+=("$id")
        else
            failed=1
        fi
    done
    if [ "$1" = preflight ]; then return 0; fi
    if [ -n "$control" ]; then check_cancel; fi
    if [ "$failed" -ne 0 ]; then return 1; fi
    # Each installer rechecks its service to catch changes since the combined plan.
    if [ "${#pending[@]}" -gt 0 ]; then
        local step=0 result
        for id in "${pending[@]}"; do
            select_service "$id"
            step=$((step + 1))
            checkpoint "$step" "${#pending[@]}" "Installing $label"
            if OLLAPILOT_CONTROL="$control" /bin/bash "$0" "$id" install; then
                if [ -n "$control" ]; then resume_cancel; fi
            else
                result=$?
                if [ "$result" -eq 130 ]; then return 130; fi
                echo "Required: $id installation failed. Check the setup log and retry."
                return 1
            fi
        done
    fi
}
if [ "$1" = both ]; then
    case "$2" in
        preflight|setup) setup_pair "$2"; exit $? ;;
        *) exit 64 ;;
    esac
fi
select_service "$1"
case "$2" in
    preflight)
        # Report blockers as text to the dashboard. Installation enforces the same checks.
        check_install "$1" || exit 0
        ;;
    install)
        check_install "$1" >&2 || exit 1
        if [ -n "$control" ]; then protect_install; fi
        mkdir -p "$root/data"
        cd "$root"
        if [ "$1" = ollama ]; then
            checkpoint 1 2 "Installing Ollama with Homebrew"
            "$brew" install ollama
            checkpoint 2 2 "Checking the Ollama executable"
        else
            checkpoint 1 4 "Preparing the uv package manager"
            if ! command -v uv >/dev/null; then "$brew" install uv; fi
            if [ -n "$control" ]; then check_cancel; fi
            checkpoint 2 4 "Preparing Python 3.12"
            if [ ! -x env/bin/python ]; then uv venv --python 3.12 env; fi
            if [ -n "$control" ]; then check_cancel; fi
            checkpoint 3 4 "Installing Open WebUI and dependencies"
            uv pip install --python env/bin/python open-webui
            checkpoint 4 4 "Checking the Open WebUI installation"
            web_version >/dev/null
        fi
        test -x "$binary"
        ;;
    version)
        if [ "$1" = ollama ]; then
            "$brew" list --formula --versions ollama | awk '{print $NF}'
        else
            web_version
        fi
        ;;
    latest)
        if [ "$1" = ollama ]; then url=https://formulae.brew.sh/api/formula/ollama.json
        else url=https://pypi.org/pypi/open-webui/json; fi
        exec curl -q -fsS --max-time 20 "$url"
        ;;
    start)
        free_port
        mkdir -p "$root/data"
        cd "$root"
        if [ "$1" = ollama ]; then
            export OLLAMA_HOST=127.0.0.1:11434
            exec "$binary" serve
        else
            web_version >/dev/null
            # Use independent profiles so saved provider settings never change the original library.
            case "${3:-ollama}" in
                ollama) export OLLAMA_BASE_URL=http://127.0.0.1:11434 DATA_DIR="$root/data" ;;
                studio) api_port=1234 ;;
                omlx) api_port=8011 ;;
                llama) api_port=8012 ;;
                mlx) api_port=8013 ;;
                *) exit 64 ;;
            esac
            if [[ ${3:-ollama} != ollama ]]; then
                export DATA_DIR="$root/profiles/$3"
                mkdir -p "$DATA_DIR"
                cd "$DATA_DIR"
                export ENABLE_OLLAMA_API=False ENABLE_OPENAI_API=True
                export OPENAI_API_BASE_URL="http://127.0.0.1:$api_port/v1"
                export OPENAI_API_BASE_URLS="$OPENAI_API_BASE_URL"
                export OPENAI_API_KEYS=local OPENAI_API_KEY=local
            fi
            export WEBUI_AUTH=True
            exec "$binary" serve --host 127.0.0.1 --port 8080
        fi
        ;;
    probe)
        endpoint=api/version
        exec curl -q --noproxy '*' --max-time 2 -fsS "http://127.0.0.1:$port/$endpoint"
        ;;
    *) exit 64 ;;
esac
