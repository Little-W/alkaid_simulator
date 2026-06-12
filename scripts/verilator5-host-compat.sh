#!/usr/bin/env bash
#
# Run the existing Verilator 5 build on hosts whose system glibc/GCC are older
# than the prebuilt Verilator binary. All compatibility files live under
# build/; the project's Makefiles and normal compilation path are unchanged.

set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
target="${1:-alkaid_no_timeout}"
if [[ $# -gt 0 ]]; then
    shift
fi

case "${target}" in
    -h|--help)
        cat <<'EOF'
Usage: scripts/verilator5-host-compat.sh [make-target] [make-variable...]

Environment overrides:
  HOST_GLIBC_ROOT       glibc runtime root containing lib/x86_64-linux-gnu
  VERILATOR5_BIN        path to the Verilator 5 verilator_bin executable
  VERILATOR5_RUNTIME    path to the Verilator 5 share/verilator directory
  VERILATOR5_CACHE      private compatibility cache directory

Example:
  HOST_GLIBC_ROOT=/path/to/host-glibc-2.35 \
    scripts/verilator5-host-compat.sh alkaid_no_timeout DUMPWAVE=0
EOF
        exit 0
        ;;
esac

if [[ "$(uname -m)" != "x86_64" ]]; then
    echo "error: this compatibility path currently supports x86_64 hosts only" >&2
    exit 1
fi

verilator_bin="${VERILATOR5_BIN:-/usr/local/share/verilator5/bin/verilator_bin}"
verilator_runtime_src="${VERILATOR5_RUNTIME:-/usr/local/share/verilator5/share/verilator}"
glibc_root="${HOST_GLIBC_ROOT:-${repo_dir}/deps/software-level/bin/host-glibc-2.35}"
glibc_lib="${glibc_root}/lib/x86_64-linux-gnu"
glibc_loader="${glibc_lib}/ld-linux-x86-64.so.2"
cache_dir="${VERILATOR5_CACHE:-${repo_dir}/build/verilator5-host-compat}"
tool_dir="${cache_dir}/tool"
runtime_dir="${cache_dir}/share/verilator"
wrapper="${tool_dir}/bin/verilator"
stamp="${cache_dir}/source-paths"

require_file() {
    if [[ ! -f "$1" ]]; then
        echo "error: required file not found: $1" >&2
        exit 1
    fi
}

require_dir() {
    if [[ ! -d "$1" ]]; then
        echo "error: required directory not found: $1" >&2
        exit 1
    fi
}

require_file "${verilator_bin}"
require_dir "${verilator_runtime_src}"
require_file "${glibc_loader}"

expected_stamp="$(printf '%s\n%s\n' "${verilator_runtime_src}" "${verilator_bin}")"
current_stamp=""
if [[ -f "${stamp}" ]]; then
    current_stamp="$(cat "${stamp}")"
fi

if [[ "${current_stamp}" != "${expected_stamp}" ]]; then
    rm -rf "${runtime_dir}"
fi

if [[ ! -f "${runtime_dir}/include/verilated.cpp" ]]; then
    mkdir -p "$(dirname "${runtime_dir}")"
    cp -a "${verilator_runtime_src}" "${runtime_dir}"

    # GCC 4.8 rejects braced initialization of reference members.
    sed -i 's/: m_context{context} {}/: m_context(context) {}/' \
        "${runtime_dir}/include/verilated.cpp"
    sed -i 's/: m_owner{owner} {}/: m_owner(owner) {}/' \
        "${runtime_dir}/include/verilated_vcd_c.h"

    grep -Fq ': m_context(context) {}' "${runtime_dir}/include/verilated.cpp"
    grep -Fq ': m_owner(owner) {}' "${runtime_dir}/include/verilated_vcd_c.h"
    printf '%s' "${expected_stamp}" > "${stamp}"
fi

mkdir -p "${tool_dir}/bin"
cat > "${wrapper}" <<EOF
#!/bin/sh
exec "${glibc_loader}" \\
    --library-path "${glibc_lib}" \\
    "${verilator_bin}" "\$@"
EOF
chmod +x "${wrapper}"

version="$("${wrapper}" --version)"
case "${version}" in
    *"Verilator 5."*) ;;
    *)
        echo "error: expected Verilator 5, got: ${version}" >&2
        exit 1
        ;;
esac

echo "Using ${version}"
echo "Compatibility cache: ${cache_dir}"

export VERILATOR_ROOT="${runtime_dir}"

exec make -C "${repo_dir}" "${target}" \
    SIM_TOOL=verilator5 \
    VERILATOR_ROOT_DIR="${tool_dir}" \
    VERILATOR_BIN_DIR="${tool_dir}/bin" \
    VERILATOR_ROOT="${runtime_dir}" \
    CFG_CXXFLAGS_NO_UNUSED= \
    CFG_CXXFLAGS_WEXTRA= \
    CFG_CXXFLAGS_STD=-std=gnu++11 \
    CFG_LDLIBS_THREADS="-pthread -lpthread" \
    OPT_FAST=-O3 \
    OPT_SLOW=-O3 \
    OPT_GLOBAL=-O3 \
    VK_PCH_I_FAST= \
    VK_PCH_I_SLOW= \
    "$@"
