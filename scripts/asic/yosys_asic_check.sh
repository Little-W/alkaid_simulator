#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P8_DIR="$REPO_ROOT/deps/hardware-level/src/alkaid/rtl/core/p8"
LIB="$REPO_ROOT/scripts/asic/NangateOpenCellLibrary_typical.lib"
TARGET_PS="${TARGET_PS:-500}"

if [[ -f "$HOME/oss-cad-suite/environment" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/oss-cad-suite/environment"
fi

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <top_module> [extra_sv_files...]"
  exit 1
fi

TOP="$1"
shift

SV_FILES=("$P8_DIR/p8_pkg.sv")
if [[ $# -gt 0 ]]; then
  SV_FILES+=("$@")
else
  SV_FILES+=("$P8_DIR/${TOP}.sv")
fi

LOG_FILE="/tmp/asic_${TOP}.log"

yosys -l "$LOG_FILE" -q -p "
read_verilog -sv -I$P8_DIR ${SV_FILES[*]};
hierarchy -check -top $TOP;
proc; flatten; opt_expr; opt_clean;
memory -nomap; opt_clean;
techmap; opt_clean;
dfflibmap -liberty $LIB;
abc -liberty $LIB -D $TARGET_PS -script +strash;scorr;ifraig;retime,{D};strash;dch,-f;map,{D};topo;stime;
opt_clean;
stat -liberty $LIB;
scc;
"

AREA=$(grep "Chip area for module" "$LOG_FILE" | awk '{print $NF}' | tail -n1 || echo "?")
CELLS=$(grep "Number of cells:" "$LOG_FILE" | awk '{print $NF}' | tail -n1 || echo "?")
DELAY_PS=$(grep "ABC: WireLoad" "$LOG_FILE" | sed -n 's/.*Delay *= *\([0-9.]*\) ps.*/\1/p' | tail -n1 || echo "?")
SCC=$(grep -c "Found SCC in" "$LOG_FILE" || true)
FMAX="?"
if [[ -n "$DELAY_PS" && "$DELAY_PS" != "?" ]]; then
  FMAX=$(awk -v d="$DELAY_PS" 'BEGIN { if (d > 0) printf "%.0f", 1000000.0/d; else print "?" }')
fi

printf "%-24s | Cells: %-7s | Area: %-10s um2 | Delay: %-8s ps (~%s MHz @N45) | SCC: %s\n" \
  "$TOP" "${CELLS:-?}" "${AREA:-?}" "${DELAY_PS:-?}" "$FMAX" "$SCC"
