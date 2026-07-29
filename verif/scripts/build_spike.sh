#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="${repo_root}/verif/vendor/riscv-isa-sim"
build_dir="${repo_root}/verif/tools/spike-build"
install_dir="${repo_root}/verif/tools/spike"

if [[ ! -d "${source_dir}/.git" ]]; then
  git clone --depth 1 \
    git@github.com:riscv-software-src/riscv-isa-sim.git "${source_dir}"
fi

mkdir -p "${build_dir}" "${install_dir}"
if [[ ! -f "${build_dir}/Makefile" ]]; then
  (
    cd "${build_dir}"
    "${source_dir}/configure" --prefix="${install_dir}"
  )
fi

make -C "${build_dir}" -j"${JOBS:-$(nproc)}"
make -C "${build_dir}" install
"${install_dir}/bin/spike" --help >/dev/null
