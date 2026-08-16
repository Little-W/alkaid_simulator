#!/usr/bin/env bash
set -euo pipefail

root_path="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
run_path="$root_path/build/verif/verdi_cov"
mkdir -p "$run_path"
gui_conf="$run_path/vdCov.conf"
# 项目目录保存固定的界面配置，使首次启动不报告缺少配置文件，并保留后续界面设置。
if [[ ! -f "$gui_conf" ]]; then
    : > "$gui_conf"
fi

verdi_wrapper="$(command -v verdi || true)"
if [[ -z "$verdi_wrapper" ]]; then
    echo "错误：系统中未找到 verdi 命令。" >&2
    exit 127
fi

has_gui_conf=0
for arg in "$@"; do
    if [[ "$arg" == "-guiConf" || "$arg" == -guiConf=* ]]; then
        has_gui_conf=1
    fi
done

cd "$run_path"
if (( has_gui_conf == 0 )); then
    exec env VCS_USE_MALLOC=1 "$verdi_wrapper" -guiConf "$gui_conf" "$@"
fi
exec env VCS_USE_MALLOC=1 "$verdi_wrapper" "$@"
