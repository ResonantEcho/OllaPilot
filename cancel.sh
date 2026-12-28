# Sourced only by installation helpers. The app owns one private directory per run.
control=$OLLAPILOT_CONTROL
unset OLLAPILOT_CONTROL
if [[ "$control" != /* || ! -d "$control" || -L "$control" || ! -O "$control" ]]; then
    echo "Invalid installation control directory." >&2
    exit 1
fi
# BSD stat on macOS, GNU stat in the isolated Linux tests.
if ! mode=$(/usr/bin/stat -f '%Lp' "$control" 2>/dev/null); then
    mode=$(/usr/bin/stat -c '%a' "$control")
fi
[[ "$mode" = 700 ]] || { echo "Installation control directory must be private." >&2; exit 1; }

check_cancel() {
    if [[ -e "$control/cancel" || ! -d "$control" ]]; then
        echo "Installation canceled at a safe checkpoint." >&2
        exit 130
    fi
}

# A cancellation racing with this transition is honored before the write or queued
# for the next safe boundary. Never send a signal to an installer or verifier.
protect_install() {
    [[ ! -L "$control/protected" ]] || exit 1
    /usr/bin/touch "$control/protected"
    check_cancel
}

resume_cancel() {
    /bin/rm -f "$control/protected"
    check_cancel
}

# Only used for direct curl and Docker transfers. Wait for our exact child before
# leaving the helper so temporary files cannot disappear under a running transfer.
cancelable_download() {
    local child result=0
    check_cancel
    "$@" </dev/null &
    child=$!
    while kill -0 "$child" 2>/dev/null; do
        if [[ -e "$control/cancel" || ! -d "$control" ]]; then
            kill -TERM "$child" 2>/dev/null || :
            wait "$child" 2>/dev/null || :
            exit 130
        fi
        /bin/sleep 0.25
    done
    wait "$child" || result=$?
    check_cancel
    return "$result"
}

check_cancel
