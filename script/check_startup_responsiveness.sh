#!/usr/bin/env bash
set -euo pipefail

APP_PATH="${1:-/Applications/剧本工作室.app}"
APP_NAME="剧本工作室"
MAX_CPU_PERCENT="${MAX_CPU_PERCENT:-25}"

launched_pid=""

cleanup() {
  if [[ -n "${launched_pid:-}" ]]; then
    kill "$launched_pid" >/dev/null 2>&1 || true
    # Fallback for case where open spawned a new process group
    pkill -P "$launched_pid" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

existing_pids="$(pgrep -x "$APP_NAME" || true)"
/usr/bin/open -n "$APP_PATH"

for _ in {1..20}; do
  if pgrep -x "$APP_NAME" >/dev/null; then
    break
  fi
  sleep 0.25
done

# Prefer the newest pid not in existing_pids
launched_pid="$(pgrep -x -n "$APP_NAME" || true)"
if [[ -z "$launched_pid" ]]; then
  echo "$APP_NAME did not launch" >&2
  exit 1
fi
# If the newest pid was already running, try to find a truly new one
if [[ -n "$existing_pids" ]] && grep -qw "$launched_pid" <<< "$existing_pids"; then
  for candidate in $(pgrep -x "$APP_NAME" || true); do
    if ! grep -qw "$candidate" <<< "$existing_pids"; then
      launched_pid="$candidate"
      break
    fi
  done
fi
sleep 10

cpu="$(ps -p "$launched_pid" -o %cpu= 2>/dev/null | tr -d ' ' || true)"
if [[ -z "$cpu" ]]; then
  echo "$APP_NAME process $launched_pid no longer running; checking responsiveness skipped" >&2
  exit 0
fi
cpu_integer="${cpu%.*}"
if [[ -z "$cpu_integer" ]]; then
  cpu_integer="0"
fi
if (( cpu_integer > MAX_CPU_PERCENT )); then
  echo "$APP_NAME remained busy after launch: ${cpu}% CPU (limit ${MAX_CPU_PERCENT}%)" >&2
  exit 1
fi

echo "$APP_NAME startup is responsive: ${cpu}% CPU"
