#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNTIME="$HOME/Library/Application Support/剧核/GeminiWeb"
mkdir -p "$RUNTIME/private"
chmod 700 "$RUNTIME" "$RUNTIME/private"
UV="$(command -v uv || true)"
[[ -n "$UV" ]] || UV="$HOME/.local/bin/uv"
[[ -x "$UV" ]] || { echo 'Gemini Web 安装需要 uv。' >&2; exit 1; }
[[ -x "$RUNTIME/.venv/bin/python" ]] || "$UV" venv --python 3.12 "$RUNTIME/.venv"
"$UV" pip install --python "$RUNTIME/.venv/bin/python" -r "$ROOT/script/gemini-web/requirements.txt"
install -m 600 "$ROOT/script/gemini-web/runtime.py" "$RUNTIME/runtime.py"
SCRIPTS="$HOME/Library/Application Scripts/com.liuyicheng.StoryMentor"
mkdir -p "$SCRIPTS"
install -m 700 "$ROOT/script/run_gemini_web.sh" "$SCRIPTS/StoryMentor-GeminiWeb.sh"
