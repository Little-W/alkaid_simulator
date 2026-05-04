#!/usr/bin/env bash
set -euo pipefail

variant="${1:-unknown}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tty_dev="${TTY_DEV:-/dev/ttyUSB0}"
baud="${BAUD:-115200}"

python3 "${script_dir}/rtt_terminal.py" \
  --variant "${variant}" \
  --device "${tty_dev}" \
  --baud "${baud}" \
  --sudo-fix
