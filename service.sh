#!/bin/bash
set -eu
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH="$PATH:$HOME/.local/bin"
export HOMEBREW_NO_ANALYTICS=1
brew=/opt/homebrew/bin/brew
root="$HOME/Library/Application Support/OllaPilot"
ollama=/opt/homebrew/opt/ollama/bin/ollama
web="$root/env/bin/open-webui"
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
        else required "Install or repair Apple Silicon Homebrew at https://brew.sh and try again."; fi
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
    if [ "$failed" -ne 0 ]; then return 1; fi
    # Each installer rechecks its service to catch changes since the combined plan.
    if [ "${#pending[@]}" -gt 0 ]; then
        for id in "${pending[@]}"; do
            /bin/bash "$0" "$id" install || { echo "Required: $id installation failed. Check the setup log and retry."; return 1; }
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
        mkdir -p "$root/data"
        cd "$root"
        if [ "$1" = ollama ]; then
            "$brew" install ollama
        else
            if ! command -v uv >/dev/null; then "$brew" install uv; fi
            if [ ! -x env/bin/python ]; then uv venv --python 3.12 env; fi
            uv pip install --python env/bin/python open-webui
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
            export OLLAMA_BASE_URL=http://127.0.0.1:11434 DATA_DIR="$root/data"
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
