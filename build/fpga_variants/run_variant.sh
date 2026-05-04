#!/usr/bin/env bash
set -euo pipefail

variant="${1:?variant required}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../.." && pwd)"
variant_dir="${script_dir}/${variant}"
log_dir="${script_dir}/logs"
mkdir -p "${log_dir}" "${variant_dir}/mem"

case "${variant}" in
  rv32_static|rv32_dynamic) bits=32 ;;
  rv64_static|rv64_dynamic) bits=64 ;;
  *) echo "Unknown variant: ${variant}" >&2; exit 2 ;;
esac

src_dir="${repo_root}/build/rtt_cm_variants/${variant}/rt_thread_coremark_tmp"
if [[ ! -f "${src_dir}/main_itcm.verilog" || ! -f "${src_dir}/main_dtcm.verilog" ]]; then
  echo "CoreMark image missing for ${variant}; building it first."
  case "${variant}" in
    rv32_static)  make -C "${repo_root}" COREMARK_ITERATIONS=10 DUMPWAVE=0 rtt_cm32_static ;;
    rv32_dynamic) make -C "${repo_root}" COREMARK_ITERATIONS=10 DUMPWAVE=0 rtt_cm32_dynamic ;;
    rv64_static)  make -C "${repo_root}" COREMARK_ITERATIONS=10 DUMPWAVE=0 rtt_cm64_static ;;
    rv64_dynamic) make -C "${repo_root}" COREMARK_ITERATIONS=10 DUMPWAVE=0 rtt_cm64_dynamic ;;
  esac
fi

python3 "${script_dir}/verilog_bytes_to_mem.py" "${src_dir}/main_itcm.verilog" "${variant_dir}/mem/main_itcm.mem" --bits "${bits}"
python3 "${script_dir}/verilog_bytes_to_mem.py" "${src_dir}/main_dtcm.verilog" "${variant_dir}/mem/main_dtcm.mem" --bits "${bits}"

read_root="${script_dir}/vivado_src/${variant}"
rm -rf "${read_root}"
while IFS= read -r relpath; do
  relpath="${relpath#"${relpath%%[![:space:]]*}"}"
  relpath="${relpath%"${relpath##*[![:space:]]}"}"
  [[ -z "${relpath}" || "${relpath}" == \#* ]] && continue
  mkdir -p "$(dirname "${read_root}/${relpath}")"
  ln -s "${repo_root}/${relpath}" "${read_root}/${relpath}"
done < "${variant_dir}/rtl_files.f"

core_include_dir="${read_root}/deps/hardware-level/src/alkaid/rtl/core"
mkdir -p "${core_include_dir}"
ln -s "${repo_root}/deps/hardware-level/src/alkaid/rtl/core/defines.svh" "${core_include_dir}/defines.svh"
ln -s "${repo_root}/deps/hardware-level/src/alkaid/rtl/core/config.svh" "${core_include_dir}/config.svh"
while IFS= read -r -d '' src_file; do
  rtl_dir="$(dirname "${src_file}")"
  [[ -e "${rtl_dir}/defines.svh" ]] || ln -s "${core_include_dir}/defines.svh" "${rtl_dir}/defines.svh"
  [[ -e "${rtl_dir}/config.svh" ]] || ln -s "${core_include_dir}/config.svh" "${rtl_dir}/config.svh"
done < <(find "${read_root}/deps/hardware-level/src/alkaid" -type l \( -name '*.sv' -o -name '*.v' -o -name '*.svh' \) -print0)

log_file="${log_dir}/${variant}_vivado.log"
echo "[$(date)] building and programming ${variant}"
echo "Vivado log: ${log_file}"
/home/app/Vivado/2024.2/bin/vivado -mode batch \
  -source "${script_dir}/build_and_program_variant.tcl" \
  -tclargs "${variant}" 2>&1 | tee "${log_file}"
