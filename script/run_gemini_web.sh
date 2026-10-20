#!/bin/bash
set -euo pipefail
RUNTIME="$HOME/Library/Application Support/剧核/GeminiWeb"
exec "$RUNTIME/.venv/bin/python" "$RUNTIME/runtime.py" start "$1"
