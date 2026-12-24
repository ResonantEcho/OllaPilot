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
if [ "$1" = ollama ]; then
    binary="$ollama"
    port=11434
elif [ "$1" = web ]; then
    binary="$web"
    port=8080
else
    exit 64
fi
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
