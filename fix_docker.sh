
#!/usr/bin/env bash

set -Eeuo pipefail

# ==========================================
# Docker Auto Start for GitHub Codespaces
# ==========================================

CONFIG="/etc/containerd/config.toml"
CONTAINERD_LOG="/tmp/containerd.log"
DOCKER_LOG="/tmp/dockerd.log"

echo "=========================================="
echo "       X100 - Docker Initializer"
echo "=========================================="

# Перевірка прав
if [[ "$EUID" -ne 0 ]]; then
    echo "ERROR: Run this script as root."
    exit 1
fi

# Перевірка необхідних програм
for cmd in containerd ctr dockerd docker pgrep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Missing program: $cmd"
        exit 1
    fi
done

# 1. Перевірка конфігурації containerd
echo "[1/4] Checking containerd configuration..."

if [[ ! -f "$CONFIG" ]] || \
   grep -Eq '^[[:space:]]*version[[:space:]]*=[[:space:]]*4([[:space:]]|$)' "$CONFIG"; then

    if [[ -f "$CONFIG" ]]; then
        cp -a "$CONFIG" "${CONFIG}.bak.$(date +%Y%m%d-%H%M%S)"
        echo "Old configuration backed up."
    fi

    TMP_CONFIG=$(mktemp)
    containerd config default > "$TMP_CONFIG"
    install -m 0644 "$TMP_CONFIG" "$CONFIG"
    rm -f "$TMP_CONFIG"

    echo "Compatible configuration generated."
else
    echo "Configuration OK."
fi

# 2. Запуск containerd
echo "[2/4] Starting containerd..."

if ! ctr version >/dev/null 2>&1; then

    if ! pgrep -x containerd >/dev/null 2>&1; then
        : > "$CONTAINERD_LOG"
        nohup containerd > "$CONTAINERD_LOG" 2>&1 < /dev/null &
    fi

    READY=0

    for i in {1..30}; do
        if ctr version >/dev/null 2>&1; then
            READY=1
            break
        fi
        sleep 1
    done

    if [[ "$READY" -ne 1 ]]; then
        echo "ERROR: containerd failed to start."
        tail -n 30 "$CONTAINERD_LOG"
        exit 1
    fi
fi

echo "containerd is ready."

# 3. Запуск Docker
echo "[3/4] Starting Docker Daemon..."

if ! docker info >/dev/null 2>&1; then

    if ! pgrep -x dockerd >/dev/null 2>&1; then
        : > "$DOCKER_LOG"
        nohup dockerd > "$DOCKER_LOG" 2>&1 < /dev/null &
    fi

    READY=0

    for i in {1..40}; do
        if docker info >/dev/null 2>&1; then
            READY=1
            break
        fi
        sleep 1
    done

    if [[ "$READY" -ne 1 ]]; then
        echo "ERROR: Docker failed to start."
        tail -n 30 "$DOCKER_LOG"
        exit 1
    fi
fi

# 4. Фінальна перевірка
echo "[4/4] Checking Docker..."

docker info --format 'Docker Engine: {{.ServerVersion}}'

echo "=========================================="
echo "       ALL SYSTEMS READY!"
echo "       You can start X100 now."
echo "=========================================="
