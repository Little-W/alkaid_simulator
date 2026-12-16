#!/usr/bin/env bash
# ============================================================================
# Script: yosys_p8_check.sh
# Description: Batch Verilator lint + Yosys 6-LUT synthesis audit across all
#              8-stage A520 core modules in deps/hardware-level/src/alkaid/rtl/core/p8/*.sv
#              (or specified .sv file arguments).
#              Prints a Markdown summary table of Module | Cells/LUT6 | LTP | SCC | Status
#              and exits non-zero if any module violates LTP <= 12, SCC == 0,
#              or fails Verilator lint / Yosys synthesis.
# ============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEFAULT_P8_DIR="${REPO_ROOT}/deps/hardware-level/src/alkaid/rtl/core/p8"
INC_DIR="${REPO_ROOT}/deps/hardware-level/src/alkaid/include"
LTP_LIMIT="${LTP_LIMIT:-12}"

if ! command -v verilator >/dev/null 2>&1; then
    echo "ERROR: verilator not found in PATH" >&2
    exit 2
fi

if ! command -v yosys >/dev/null 2>&1; then
    echo "ERROR: yosys not found in PATH" >&2
    exit 2
fi

P8_DIR="${DEFAULT_P8_DIR}"
TARGET_FILES=()

if [ "$#" -eq 0 ]; then
    if [ ! -d "${P8_DIR}" ]; then
        echo "ERROR: P8 RTL directory not found: ${P8_DIR}" >&2
        exit 2
    fi
    # Audit all standalone P8 submodules (including p8_mul_div_unit, p8_csr_sys_unit,
    # p8_mem_bridge, p8_csr_file); skip full-core integration top p8_core_top.sv unless
    # explicitly passed on the command line.
    while IFS= read -r sv_file; do
        if [ "$(basename "${sv_file}")" = "p8_core_top.sv" ]; then
            continue
        fi
        TARGET_FILES+=("${sv_file}")
    done < <(LC_ALL=C find "${P8_DIR}" -maxdepth 1 -type f -name '*.sv' | LC_ALL=C sort)
elif [ "$#" -eq 1 ] && [ -d "$1" ]; then
    P8_DIR="$1"
    while IFS= read -r sv_file; do
        TARGET_FILES+=("${sv_file}")
    done < <(LC_ALL=C find "${P8_DIR}" -maxdepth 1 -type f -name '*.sv' | LC_ALL=C sort)
else
    TARGET_FILES=("$@")
    P8_DIR="$(cd "$(dirname "$1")" && pwd)"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# Collect all package and module files in P8_DIR for dependency resolution
PKG_FILES=()
ALL_DIR_MOD_FILES=()
while IFS= read -r sv_file; do
    if grep -Eq '^[[:space:]]*package[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*' "${sv_file}" \
       && ! grep -Eq '^[[:space:]]*module[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*' "${sv_file}"; then
        PKG_FILES+=("${sv_file}")
    elif grep -Eq '^[[:space:]]*module[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*' "${sv_file}"; then
        ALL_DIR_MOD_FILES+=("${sv_file}")
    fi
done < <(LC_ALL=C find "${P8_DIR}" -maxdepth 1 -type f -name '*.sv' | LC_ALL=C sort)

# Filter requested target files to actual module files (skip pure packages)
MOD_FILES=()
for sv_file in "${TARGET_FILES[@]}"; do
    if [ ! -f "${sv_file}" ]; then
        echo "ERROR: File not found: ${sv_file}" >&2
        exit 2
    fi
    if grep -Eq '^[[:space:]]*module[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*' "${sv_file}"; then
        MOD_FILES+=("${sv_file}")
    fi
done

if [ "${#MOD_FILES[@]}" -eq 0 ]; then
    echo "ERROR: No SystemVerilog modules found in target set" >&2
    exit 1
fi

ALL_SV_FILES=("${PKG_FILES[@]}" "${ALL_DIR_MOD_FILES[@]}")

VERILATOR_INC_ARGS=("-I${P8_DIR}" "-y" "${P8_DIR}")
YOSYS_INC_ARGS=("-I${P8_DIR}")
if [ -d "${INC_DIR}" ]; then
    VERILATOR_INC_ARGS+=("-I${INC_DIR}")
    YOSYS_INC_ARGS+=("-I${INC_DIR}")
fi

echo "| Module | Cells/LUT6 | LTP | SCC | Status |"
echo "| :--- | ---: | ---: | ---: | :---: |"

OVERALL_RC=0

for sv_file in "${MOD_FILES[@]}"; do
    stem="$(basename "${sv_file}" .sv)"

    mod_name=""
    if grep -Eq "^[[:space:]]*module[[:space:]]+${stem}([^a-zA-Z0-9_]|$)" "${sv_file}"; then
        mod_name="${stem}"
    else
        mod_name="$(awk '/^[[:space:]]*module[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*/ {
            sub(/^[[:space:]]*module[[:space:]]+/, "");
            sub(/[^a-zA-Z0-9_].*/, "");
            print;
            exit;
        }' "${sv_file}")"
    fi
    if [ -z "${mod_name}" ]; then
        mod_name="${stem}"
    fi

    lint_log="${TMP_DIR}/${mod_name}_lint.log"
    yosys_log="${TMP_DIR}/${mod_name}_yosys.log"

    # 1. Verilator lint check
    verilator --lint-only -Wno-DECLFILENAME \
        "${VERILATOR_INC_ARGS[@]}" \
        --top-module "${mod_name}" \
        "${PKG_FILES[@]}" "${sv_file}" \
        >"${lint_log}" 2>&1
    lint_rc=$?

    # 2. Yosys 6-LUT synthesis + LTP + SCC check
    yosys_script="read_verilog -sv ${YOSYS_INC_ARGS[*]} ${ALL_SV_FILES[*]}; synth -top ${mod_name} -flatten; abc -lut 6; opt_clean; stat; ltp -noff; scc"
    yosys -p "${yosys_script}" >"${yosys_log}" 2>&1
    yosys_rc=$?

    cells="-"
    lut6="-"
    ltp="-"
    scc="-"
    status="PASS"

    if [ "${yosys_rc}" -eq 0 ]; then
        parsed="$(python3 - "${yosys_log}" "${mod_name}" << 'PYEOF'
import re
import sys

log_path, mod_name = sys.argv[1], sys.argv[2]
with open(log_path, "r", encoding="utf-8", errors="replace") as f:
    text = f.read()

# Use the LAST statistics block (printed after abc -lut 6; opt_clean; stat)
stat_pat = re.compile(
    r"===\s+" + re.escape(mod_name) + r"\s+===(.*?)(?:\n\d+\.\s+Executing|\Z)",
    re.S,
)
matches = list(stat_pat.finditer(text))
stat_block = matches[-1].group(1) if matches else text

m_cells = re.search(r"Number of cells:\s+(\d+)", stat_block)
if not m_cells:
    m_cells = re.search(r"^\s*(\d+)\s+cells\b", stat_block, re.M)
cells = m_cells.group(1) if m_cells else "0"

m_lut = re.search(r"\$lut\s+(\d+)", stat_block)
if not m_lut:
    m_lut = re.search(r"^\s*(\d+)\s+\$lut\b", stat_block, re.M)
lut6 = m_lut.group(1) if m_lut else "0"

m_ltp = re.search(r"Longest topological path in\s+\S+\s+\(length=(\d+)\)", text)
ltp = m_ltp.group(1) if m_ltp else "0"

m_scc = re.search(r"Found\s+(\d+)\s+SCCs\s+in\s+module", text)
if not m_scc:
    m_scc = re.search(r"Found\s+(\d+)\s+SCCs\.", text)
scc = m_scc.group(1) if m_scc else "-1"

print(f"{cells} {lut6} {ltp} {scc}")
PYEOF
)"
        read -r cells lut6 ltp scc <<< "${parsed}"
    fi

    fail_reasons=()
    if [ "${lint_rc}" -ne 0 ]; then
        fail_reasons+=("LINT")
    fi
    if [ "${yosys_rc}" -ne 0 ]; then
        fail_reasons+=("SYNTH")
    else
        if [ "${ltp}" -gt "${LTP_LIMIT}" ] 2>/dev/null; then
            fail_reasons+=("LTP>${LTP_LIMIT}")
        fi
        if [ "${scc}" -ne 0 ] 2>/dev/null; then
            fail_reasons+=("SCC!=0")
        fi
    fi

    if [ "${#fail_reasons[@]}" -gt 0 ]; then
        IFS=,
        status="FAIL (${fail_reasons[*]})"
        unset IFS
        OVERALL_RC=1
    fi

    if [ "${yosys_rc}" -eq 0 ]; then
        echo "| \`${mod_name}\` | ${cells} / ${lut6} | ${ltp} | ${scc} | ${status} |"
    else
        echo "| \`${mod_name}\` | - | - | - | ${status} |"
    fi

    if [ "${lint_rc}" -ne 0 ]; then
        echo "<!-- Verilator lint errors for ${mod_name} -->" >&2
        cat "${lint_log}" >&2
    fi
    if [ "${yosys_rc}" -ne 0 ]; then
        echo "<!-- Yosys synthesis errors for ${mod_name} -->" >&2
        tail -n 30 "${yosys_log}" >&2
    fi
done

exit "${OVERALL_RC}"
