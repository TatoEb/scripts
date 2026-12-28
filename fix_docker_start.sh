#!/usr/bin/env bash
set -Eeuo pipefail

# GitHub Codespaces: start standalone containerd, start Docker, then launch X100.

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Re-run as root if started by a regular Codespaces user.
if [[ "$EUID" -ne 0 ]]; then
    SCRIPT_PATH="$(readlink -f -- "$0")"
    exec sudo -E bash "$SCRIPT_PATH" "$@"
fi

CONTAINERD_CONFIG=/etc/containerd/config.toml
CONTAINERD_LOG=/tmp/containerd.log
DOCKER_LOG=/tmp/dockerd.log
DOCKER_DNS=168.63.129.16

for cmd in containerd ctr dockerd docker pgrep pkill screen sleep grep install mktemp; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $cmd" >&2
        exit 1
    fi
done

if [[ ! -x /usr/bin/containerd || ! -x /usr/bin/dockerd ]]; then
    echo "ERROR: /usr/bin/containerd or /usr/bin/dockerd is missing or not executable." >&2
    exit 1
fi

if [[ ! -f /root/X100.sh ]]; then
    echo "ERROR: /root/X100.sh was not found. Docker was not restarted." >&2
    exit 1
fi

stop_process() {
    local process_name="$1"
    local attempt

    if ! pgrep -x "$process_name" >/dev/null 2>&1; then
        echo "$process_name is not running."
        return 0
    fi

    echo "Stopping $process_name..."
    pkill -TERM -x "$process_name" 2>/dev/null || true

    for ((attempt = 1; attempt <= 15; attempt++)); do
        if ! pgrep -x "$process_name" >/dev/null 2>&1; then
            echo "$process_name stopped."
            return 0
        fi
        sleep 1
    done

    echo "ERROR: $process_name did not stop within 15 seconds." >&2
    return 1
}

echo "[1/5] Stopping old Docker and containerd processes..."
stop_process dockerd
stop_process containerd

echo "[2/5] Checking containerd configuration..."
mkdir -p /etc/containerd
if [[ ! -f "$CONTAINERD_CONFIG" ]] || grep -Eq '^[[:space:]]*version[[:space:]]*=[[:space:]]*4([[:space:]]|$)' "$CONTAINERD_CONFIG"; then
    if [[ -f "$CONTAINERD_CONFIG" ]]; then
        cp -a "$CONTAINERD_CONFIG" "$CONTAINERD_CONFIG.bak.$(date +%Y%m%d-%H%M%S)"
    fi
    TEMP_CONFIG="$(mktemp)"
    /usr/bin/containerd config default > "$TEMP_CONFIG"
    install -m 0644 "$TEMP_CONFIG" "$CONTAINERD_CONFIG"
    rm -f "$TEMP_CONFIG"
    echo "Generated a default containerd configuration."
else
    echo "Existing containerd configuration will be used."
fi

echo "[3/5] Starting standalone containerd..."
mkdir -p /run/containerd
: > "$CONTAINERD_LOG"
nohup /usr/bin/containerd --config "$CONTAINERD_CONFIG" > "$CONTAINERD_LOG" 2>&1 < /dev/null &

READY=0
for ((attempt = 1; attempt <= 30; attempt++)); do
    if ctr version >/dev/null 2>&1; then
        READY=1
        break
    fi
    printf '.'
    sleep 1
done
echo

if [[ "$READY" -ne 1 ]]; then
    echo "ERROR: containerd did not become ready within 30 seconds." >&2
    echo "Last lines from $CONTAINERD_LOG:" >&2
    tail -n 40 "$CONTAINERD_LOG" >&2 || true
    exit 1
fi

echo "containerd is ready."

echo "[4/5] Starting Docker daemon..."
: > "$DOCKER_LOG"
nohup /usr/bin/dockerd --dns "$DOCKER_DNS" > "$DOCKER_LOG" 2>&1 < /dev/null &

READY=0
for ((attempt = 1; attempt <= 60; attempt++)); do
    if docker info >/dev/null 2>&1; then
        READY=1
        break
    fi
    printf '.'
    sleep 1
done
echo

if [[ "$READY" -ne 1 ]]; then
    echo "ERROR: Docker did not become ready within 60 seconds." >&2
    echo "Last lines from $DOCKER_LOG:" >&2
    tail -n 40 "$DOCKER_LOG" >&2 || true
    echo "Last lines from $CONTAINERD_LOG:" >&2
    tail -n 40 "$CONTAINERD_LOG" >&2 || true
    exit 1
fi

docker info --format 'Docker Engine: {{.ServerVersion}}'
docker info 2>/dev/null | grep -i 'containerd version' || true

echo "[5/5] Cleaning screen sessions and launching X100..."
screen -wipe || true
cd /root
sleep 4
exec ./X100.sh
