#!/bin/bash
# One foreground server per selected local model. No background services or remote model IDs.
set -euo pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin"
export HOMEBREW_NO_ANALYTICS=1
root="$HOME/Library/Application Support/OllaPilot"
brew=/opt/homebrew/bin/brew
host=127.0.0.1
engine=${1:-}
action=${2:-}
case "$engine" in
    omlx) port=8011; binary=/opt/homebrew/opt/omlx/bin/omlx; formula=jundot/omlx/omlx ;;
    llama) port=8012; binary=/opt/homebrew/opt/llama.cpp/bin/llama-server; formula=llama.cpp ;;
    mlx) port=8013; envdir="$root/mlx-lm"; binary="$envdir/bin/mlx_lm.server"; formula=uv ;;
    *) exit 64 ;;
esac
progress=${OLLAPILOT_PROGRESS:-}
unset OLLAPILOT_PROGRESS
control=
if [[ "$action" = install && -n "${OLLAPILOT_CONTROL:-}" ]]; then
    source "$(/usr/bin/dirname "$0")/cancel.sh"
fi
checkpoint() {
    if [[ -n "$control" ]]; then check_cancel; fi
    if [[ "$progress" = /* && -f "$progress" && -O "$progress" && ! -L "$progress" ]]; then
        printf '%s|%s|%s\n' "$1" "$2" "$3" 2>/dev/null > "$progress" || :
    fi
}
installed() {
    [[ -x "$binary" && -f "$binary" ]] && { [[ "$engine" != mlx ]] || [[ -x "$envdir/bin/python" ]]; }
}
occupied() { nc -z -w 1 "$host" "$port" 2>/dev/null; }
probe() (
    temp=$(mktemp "${TMPDIR:-/tmp}/ollapilot-probe.XXXXXXXX")
    trap 'rm -f "$temp"' EXIT
    if code=$(curl -q --noproxy '*' --max-time 2 --max-filesize 4194304 -sS -o "$temp" -w '%{http_code}' "http://$host:$port/v1/models" 2>/dev/null); then
        case "$code" in
            200) if plutil -type data -expect array "$temp" >/dev/null 2>&1; then echo online; else echo occupied; fi ;;
            401) echo auth ;;
            *) echo occupied ;;
        esac
    elif occupied; then echo occupied
    else echo offline; fi
)
supported() {
    if [[ "$engine" = omlx ]]; then
        version=$(sw_vers -productVersion)
        if [[ ${version%%.*} -lt 15 ]]; then echo "Required: oMLX needs macOS 15 or newer."; return 1; fi
    fi
}
needs_brew() { [[ "$engine" != mlx ]] || ! command -v uv >/dev/null; }
preflight() {
    supported || return 1
    if installed; then echo "Required: Already installed. Refresh the dashboard."; return 1; fi
    if [[ "$engine" = mlx && -e "$envdir" && ! -x "$envdir/bin/python" ]]; then
        echo "Required: Move the incomplete mlx-lm environment aside before retrying."; return 1
    fi
    case "$engine" in
        omlx) echo "Plan: Install the oMLX CLI from its publisher's Homebrew tap jundot/omlx/omlx." ;;
        llama) echo "Plan: Install llama.cpp with Homebrew." ;;
        mlx) echo "Plan: Install MLX LM in a private Python 3.12 environment with uv. Install missing uv with Homebrew." ;;
    esac
    echo "Models are separate. Choose local model files before starting."
    if needs_brew; then
        if [[ ! -e "$brew" && ! -L "$brew" ]]; then echo "Required: Homebrew is missing. Install it below or visit https://brew.sh."; return 1; fi
        if ! "$brew" --version >/dev/null 2>&1; then echo "Required: Homebrew needs repair. Visit https://brew.sh for support."; return 1; fi
    elif ! uv --version >/dev/null 2>&1; then echo "Required: Repair the existing uv installation."; return 1; fi
}
invalid_model() { echo "Choose a readable local $1." >&2; exit 1; }
case "$action" in
    status) if installed; then echo installed; else echo missing; fi ;;
    probe) probe ;;
    preflight) preflight || exit 0 ;;
    install)
        preflight >&2 || exit 1
        if [[ -n "$control" ]]; then protect_install; fi
        if [[ "$engine" = mlx ]]; then
            checkpoint 1 3 "Preparing uv"
            if needs_brew; then "$brew" install uv; fi
            checkpoint 2 3 "Preparing Python 3.12"
            if [[ ! -x "$envdir/bin/python" ]]; then
                mkdir -p "$root"
                uv venv --python 3.12 "$envdir"
            fi
            checkpoint 3 3 "Installing MLX LM"
            uv pip install --python "$envdir/bin/python" mlx-lm
        else
            if [[ "$engine" = omlx ]]; then
                checkpoint 1 2 "Adding the oMLX publisher tap"
                "$brew" tap jundot/omlx https://github.com/jundot/omlx
                checkpoint 2 2 "Installing oMLX with Homebrew"
            else
                checkpoint 1 1 "Installing llama.cpp with Homebrew"
            fi
            "$brew" install "$formula"
        fi
        installed || { echo "Engine executable unavailable after install." >&2; exit 1; }
        ;;
    start)
        supported >&2
        installed || { echo "Install the engine first." >&2; exit 1; }
        command -v nc >/dev/null || exit 1
        if occupied; then echo "Port $port is occupied." >&2; exit 1; fi
        model=${3:-}
        [[ "$model" = /* && -r "$model" ]] || invalid_model "model path"
        case "$engine" in
            omlx)
                [[ -d "$model" && -x "$model" && "$model" != / ]] || invalid_model "models directory"
                export OMLX_BASE_PATH="$root/omlx"
                exec "$binary" serve --model-dir "$model" --host "$host" --port "$port" ;;
            llama)
                [[ -f "$model" && "$model" = *.[gG][gG][uU][fF] ]] || invalid_model "GGUF file"
                exec "$binary" -m "$model" --host "$host" --port "$port" ;;
            mlx)
                [[ -d "$model" && -f "$model/config.json" && -r "$model/config.json" ]] || invalid_model "MLX folder containing config.json"
                export HF_HUB_OFFLINE=1
                exec "$binary" --model "$model" --host "$host" --port "$port" ;;
        esac ;;
    *) exit 64 ;;
esac
