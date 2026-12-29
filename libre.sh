#!/bin/bash
# LibreChat runs independently of the dashboard. Keep private settings out of logs.
set -eu
umask 077
control=
if [[ "${1:-}" = install ]] && [[ -n "${OLLAPILOT_CONTROL:-}" ]]; then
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
export PATH="/opt/homebrew/bin:/usr/local/bin:/Applications/Docker.app/Contents/Resources/bin:/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.docker/bin"
dir="$HOME/Library/Application Support/OllaPilot/LibreChat"
api=registry.librechat.ai/librechat-ai/librechat-dev:latest
db=docker.io/library/mongo:8.0.20
url=http://127.0.0.1:3080
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES
export COMPOSE_DISABLE_ENV_FILE=1
engine() {
    command -v docker >/dev/null || return 1
    local socket
    if [ -n "${DOCKER_HOST:-}" ] && [ -z "${DOCKER_CONTEXT:-}" ]; then
        socket=$DOCKER_HOST
    else
        socket=$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null) || return 1
    fi
    case "$socket" in unix:///*) ;; *) return 1 ;; esac
    unset DOCKER_CONTEXT
    export DOCKER_HOST="$socket"
    docker compose version >/dev/null 2>&1 && docker info >/dev/null 2>&1
}
occupied() { nc -z -w 1 127.0.0.1 3080; }
ready() { [ "$(curl -q --noproxy '*' -fsS --max-time 2 "$url/health" 2>/dev/null)" = OK ]; }
installed() { [ -s "$dir/compose.yaml" ]; }
identity() {
    owner=$(cat "$dir/owner" 2>/dev/null) || return 1
    [[ "$owner" =~ ^[a-f0-9]{32}$ ]] || return 1
    project="ollapilot-$owner"
}
owned() {
    docker ps -q --no-trunc --filter "label=com.docker.compose.project=$project" \
        --filter "label=io.ollapilot.owner=$owner" --filter "label=com.docker.compose.service=$1"
}
check() {
    blocked=0
    if ! engine; then
        echo "Required: Start local Docker with Compose v2 and a Unix socket. Docker is not installed by OllaPilot."
        blocked=1
    fi
    if occupied; then echo "Required: Port 3080 is occupied. Stop its owner first."; blocked=1; fi
    if installed; then echo "Required: Already installed. Refresh the dashboard."; blocked=1; fi
    if [ -e "$dir" ] && ! identity; then
        echo "Required: Cannot verify the LibreChat directory. Preserve it and check its ownership file."
        blocked=1
    fi
    echo "Plan: Pull LibreChat and MongoDB. Start separately, then register your first account."
    echo "Ollama must be reachable from Docker at host.docker.internal:11434. No model is included."
    return "$blocked"
}
pull() {
    if [ -n "$control" ]; then
        cancelable_download docker pull "$1" >&2 || return $?
    else
        docker pull "$1" >&2 || return 1
    fi
    local digest
    digest=$(docker image inspect --format '{{index .RepoDigests 0}}' "$1") || return 1
    [[ "$digest" =~ ^[a-zA-Z0-9./:_-]+@sha256:[a-f0-9]{64}$ ]] || return 1
    echo "$digest"
}
setup() {
    checkpoint 1 4 "Checking Docker and local ports"
    check || exit 1
    checkpoint 2 4 "Downloading the LibreChat image"
    app_image=$(pull "$api")
    checkpoint 3 4 "Downloading the MongoDB image"
    mongo_image=$(pull "$db")
    if [ -n "$control" ]; then protect_install; fi
    checkpoint 4 4 "Configuring and validating LibreChat"
    if [ ! -d "$dir" ]; then
        mkdir -p "$(dirname "$dir")"
        mkdir "$dir"
        openssl rand -hex 16 > "$dir/owner"
    fi
    identity
    cd "$dir"
    if [ ! -e credentials ]; then
        tmp=$(mktemp ./credentials.XXXXXX)
        trap 'rm -f "$tmp"' EXIT
        for key in CREDS_KEY CREDS_IV JWT_SECRET JWT_REFRESH_SECRET; do
            length=32
            if [ "$key" = CREDS_IV ]; then length=16; fi
            secret=$(openssl rand -hex "$length")
            printf '%s=%s\n' "$key" "$secret" >> "$tmp"
        done
        mv "$tmp" credentials
    fi
    cat > librechat.yaml <<'CONFIG'
version: "1.3.20"
cache: true
endpoints:
  custom:
    - name: Ollama
      apiKey: ollama
      baseURL: http://host.docker.internal:11434/v1/
      models:
        default: []
        fetch: true
      titleConvo: true
      titleModel: current_model
      modelDisplayLabel: Ollama
CONFIG
    cat > compose.pending <<YAML
services:
  api:
    image: $app_image
    labels:
      io.ollapilot.owner: "$owner"
    depends_on:
      mongodb:
        condition: service_healthy
    ports:
      - "127.0.0.1:3080:3080"
    env_file: ./credentials
    environment:
      TRUST_PROXY: "0"
      HOST: 0.0.0.0
      PORT: "3080"
      DOMAIN_CLIENT: $url
      DOMAIN_SERVER: $url
      MONGO_URI: mongodb://mongodb:27017/LibreChat
      ENDPOINTS: custom
      SEARCH: "false"
      ALLOW_REGISTRATION: "true"
      LIBRECHAT_TEMP_CREDENTIALS_PATH: /app/data/.env.temp
    volumes:
      - ./librechat.yaml:/app/librechat.yaml:ro
      - ./credentials:/app/.env:ro
      - uploads:/app/uploads
      - images:/app/client/public/images
      - data:/app/data
    networks: [frontend, backend]
  mongodb:
    image: $mongo_image
    labels:
      io.ollapilot.owner: "$owner"
    volumes:
      - database:/data/db
    networks: [backend]
    healthcheck:
      test: ["CMD", "mongosh", "--quiet", "--eval", "db.adminCommand('ping')"]
      interval: 5s
      timeout: 5s
      retries: 24
networks:
  frontend: {}
  backend:
    internal: true
volumes:
  database: {}
  uploads: {}
  images: {}
  data: {}
YAML
    docker compose -p "$project" -f compose.pending config --quiet
    mv compose.pending compose.yaml
}
case "${1:-}" in
    preflight) check || exit 0 ;;
    install) setup ;;
    start)
        installed && identity && engine || { echo "Check installation and local Docker."; exit 1; }
        if occupied; then echo "Port 3080 is occupied."; exit 1; fi
        cd "$dir"
        docker compose -p "$project" -f compose.yaml up -d --no-build --pull never
        ;;
    restart)
        installed && identity && engine || { echo "Cannot verify local installation."; exit 1; }
        # Keep MongoDB running. Never restart an external listener or a stopped project.
        id=$(owned api)
        [[ "$id" =~ ^[a-f0-9]{64}$ ]] || { echo "No unique running LibreChat API container."; exit 1; }
        docker restart --time 75 "$id"
        ;;
    stop)
        installed && identity && engine || { echo "Cannot verify local installation."; exit 1; }
        # Use immutable container IDs, never port numbers, names or an entire Compose project.
        for service in api mongodb; do
            id=$(owned "$service")
            [ -n "$id" ] || continue
            [[ "$id" =~ ^[a-f0-9]{64}$ ]] || { echo "Ambiguous ownership."; exit 1; }
            docker stop --time 75 "$id"
        done
        ;;
    status)
        if ! installed; then
            if occupied; then echo external; else echo absent; fi
        elif ! identity || ! engine; then echo unavailable
        elif ! id=$(owned api 2>/dev/null); then echo unavailable
        elif [ -n "$id" ]; then
            if ready; then echo online; else echo starting; fi
        elif ! dbid=$(owned mongodb 2>/dev/null); then echo unavailable
        elif [ -n "$dbid" ]; then echo partial
        elif occupied; then echo external
        else echo installed; fi
        ;;
    latest)
        curl -q -fsSL --max-time 15 https://api.github.com/repos/LibreChat-AI/LibreChat/releases/latest |
            /usr/bin/plutil -extract tag_name raw -o - - | sed 's/^v//'
        ;;
    version)
        installed && identity && engine || exit 1
        image=$(awk '/^    image:/ {print $2; exit}' "$dir/compose.yaml")
        docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "$image" |
            sed -nE 's/^v?([0-9]+\.[0-9]+\.[0-9]+.*)$/\1/p'
        ;;
    *) exit 64 ;;
esac
