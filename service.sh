#!/bin/bash
set -eu
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export HOMEBREW_NO_ANALYTICS=1
root="$HOME/Library/Application Support/OllaPilot"
legacy="$HOME/Library/Application Support/LocalDeck"
if [ ! -e "$root" ] && [ -e "$legacy" ]; then root="$legacy"; fi
mkdir -p "$root/data"
cd "$root"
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
case "$2" in
    install)
        free_port
        if [ -x "$binary" ]; then echo "Already installed"; exit 1; fi
        if [ "$1" = ollama ]; then
            if [ -d /Applications/Ollama.app ] || [ -d "$HOME/Applications/Ollama.app" ] || command -v ollama >/dev/null; then
                echo "Existing Ollama installation detected. Use its own launcher to avoid conflicts."
                exit 1
            fi
            brew install ollama
        else
            if ! command -v uv >/dev/null; then brew install uv; fi
            if [ ! -x env/bin/python ]; then uv venv --python 3.12 env; fi
            uv pip install --python env/bin/python open-webui
        fi
        test -x "$binary"
        ;;
    version)
        if [ "$1" = ollama ]; then
            brew list --formula --versions ollama | awk '{print $NF}'
        else
            env/bin/python -c 'from importlib.metadata import version; print(version("open-webui"))'
        fi
        ;;
    latest)
        if [ "$1" = ollama ]; then url=https://formulae.brew.sh/api/formula/ollama.json
        else url=https://pypi.org/pypi/open-webui/json; fi
        exec curl -q -fsS --max-time 20 "$url"
        ;;
    start)
        free_port
        if [ "$1" = ollama ]; then
            export OLLAMA_HOST=127.0.0.1:11434
            exec "$binary" serve
        else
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
