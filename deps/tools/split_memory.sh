#!/bin/bash
# Wrapper to call the Python split_memory.py provided in the same folder.
DIR="$(cd "$(dirname "$0")" && pwd)"
PY="$DIR/split_memory.py"
if [ ! -f "$PY" ]; then
    echo "Error: $PY not found"
    exit 1
fi
exec python3 "$PY" "$@"
