#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNTIME="$HOME/Library/Application Support/剧本工作室/BrowserWeb"
mkdir -p "$RUNTIME/private" "$RUNTIME/browsers"
chmod 700 "$RUNTIME" "$RUNTIME/private" "$RUNTIME/browsers"
UV="$(command -v uv || true)"
[[ -n "$UV" ]] || UV="$HOME/.local/bin/uv"
[[ -x "$UV" ]] || { echo 'Browser Web 安装需要 uv。' >&2; exit 1; }
[[ -x "$RUNTIME/.venv/bin/python" ]] || "$UV" venv --python 3.12 "$RUNTIME/.venv"
"$UV" pip install --python "$RUNTIME/.venv/bin/python" -r "$ROOT/script/browser-web/requirements.txt"
PLAYWRIGHT_BROWSERS_PATH="$RUNTIME/browsers" "$RUNTIME/.venv/bin/python" -m playwright install chromium
install -m 600 "$ROOT/script/browser-web/runtime.py" "$RUNTIME/runtime.py"
install -m 600 "$ROOT/script/browser-web/content.js" "$RUNTIME/content.js"
install -m 700 "$ROOT/script/browser-web/launcher.py" "$RUNTIME/launcher.py"
SCRIPTS="$HOME/Library/Application Scripts/com.liuyicheng.StoryMentor"
mkdir -p "$SCRIPTS"
install -m 700 "$ROOT/script/run_browser_web.sh" "$SCRIPTS/StoryMentor-BrowserWeb.sh"
