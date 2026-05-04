#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n "${VARIANTS:-}" ]]; then
  read -r -a variants <<< "${VARIANTS}"
else
  variants=(rv32_static rv32_dynamic rv64_static rv64_dynamic)
fi
tty_dev="${TTY_DEV:-/dev/ttyUSB0}"
baud="${BAUD:-115200}"
auto_continue="${AUTO_CONTINUE:-0}"
pause_seconds="${PAUSE_SECONDS:-20}"
open_log_terminals="${OPEN_LOG_TERMINALS:-1}"

open_log_terminal() {
  local variant="$1"
  local log_file="${script_dir}/logs/${variant}_vivado.log"
  gnome-terminal --title "alkaid ${variant} build/program" -- bash -lc \
    "mkdir -p '${script_dir}/logs'; touch '${log_file}'; tail -F '${log_file}'; exec bash" >/dev/null 2>&1 || true
}

open_rtt_terminal() {
  local variant="$1"
  if [[ "${CLOSE_OLD_RTT:-1}" == "1" ]]; then
    pkill -TERM -f "${script_dir}/rtt_terminal.py" >/dev/null 2>&1 || true
    sleep 0.5
  fi
  gnome-terminal --title "alkaid ${variant} RT-Thread terminal ${tty_dev}" -- bash -lc \
    "cd '${script_dir}'; TTY_DEV='${tty_dev}' BAUD='${baud}' ./open_rtt_terminal.sh '${variant}'; exec bash" >/dev/null 2>&1 || true
}

for variant in "${variants[@]}"; do
  if [[ "${open_log_terminals}" == "1" ]]; then
    open_log_terminal "${variant}"
  fi
  "${script_dir}/run_variant.sh" "${variant}"
  open_rtt_terminal "${variant}"
  echo
  if [[ "${auto_continue}" == "1" ]]; then
    echo "Programmed ${variant}. Continuing in ${pause_seconds}s."
    sleep "${pause_seconds}"
  else
    echo "Programmed ${variant}. Press Enter to continue to next variant."
    read -r _
  fi
done
