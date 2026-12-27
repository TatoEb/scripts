#!/usr/bin/env bash
set -Eeuo pipefail

# GitHub Codespaces: restart Docker with the currently installed containerd,
# then clean stale screen sessions and launch /root/X100.sh.

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Re-run this script as root when started by a regular Codespaces user.
if [[ "$EUID" -ne 0 ]]; then
    SCRIPT_PATH="$(readlink -f -- "$0")"
    exec sudo -E bash "$SCRIPT_PATH" "$@"
fi

DOCKER_LOG=/tmp/dockerd.log
DOCKER_DNS=168.63.129.16

for cmd in docker dockerd containerd pgrep pkill screen sleep; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $cmd" >&2
        exit 1
    fi
done

if [[ ! -x /usr/bin/dockerd ]]; then
    echo "ERROR: /usr/bin/dockerd is missing or not executable." >&2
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

echo "[1/4] Stopping old Docker daemon..."
stop_process dockerd

echo "[2/4] Stopping old containerd process..."
stop_process containerd

echo "[3/4] Starting Docker with the installed containerd..."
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
    exit 1
fi

docker info --format 'Docker Engine: {{.ServerVersion}}'
docker info 2>/dev/null | grep -i 'containerd version' || true

echo "[4/4] Cleaning screen sessions and launching X100..."
screen -wipe || true
cd /root
exec ./X100.sh
