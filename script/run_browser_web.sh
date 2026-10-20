#!/bin/bash
set -euo pipefail
RUNTIME="$HOME/Library/Application Support/剧本工作室/BrowserWeb"
export STORYMENTOR_BROWSER_RUNTIME="$RUNTIME"
export PLAYWRIGHT_BROWSERS_PATH="$RUNTIME/browsers"
exec "$RUNTIME/.venv/bin/python" "$RUNTIME/launcher.py" start "$1"
