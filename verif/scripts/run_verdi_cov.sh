#!/usr/bin/env bash
set -euo pipefail

# Verdi coverage属于Synopsys工具容器，主机只负责参数和目录准备。
# W-2024.09-SP1读取合并VDB时必须使用系统分配器，避免vdCov在
# libsnpsmalloc及UCAPI处理阶段发生段错误。

lxc_name="${ALKAID_VCS_LXC:-almalinux8}"
lxc_user="${ALKAID_VCS_USER:-$(id -un)}"
display_value="${ALKAID_VERDI_DISPLAY:-:0}"

if [[ "$display_value" == ":0" && ! -S /tmp/.X11-unix/X0 ]]; then
    if [[ -e /tmp/.X0-lock ]]; then
        sudo unlink /tmp/.X0-lock
    fi
    Xwayland :0 -ac -noreset >/dev/null 2>&1 &
    for _ in $(seq 1 50); do
        [[ -S /tmp/.X11-unix/X0 ]] && break
        sleep 0.1
    done
fi

if [[ "$display_value" == ":0" && ! -S /tmp/.X11-unix/X0 ]]; then
    echo "错误：无法创建X11显示套接字/tmp/.X11-unix/X0" >&2
    exit 1
fi

DISPLAY="$display_value" xhost +local: >/dev/null 2>&1

container_status="$(sudo lxc-info -n "$lxc_name" -s | awk '{print $2}')"
if [[ "$container_status" != "RUNNING" ]]; then
    sudo lxc-start -n "$lxc_name" -d
fi

root_path="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
run_path="$root_path/build/verif/verdi_cov"
mkdir -p "$run_path"
gui_conf="$run_path/vdCov.conf"
# Verdi otherwise probes the working directory and the user's home directory
# on every launch.  Keep a project-local layout file so a first launch is
# silent and later launches preserve the user's Verdi layout.
if [[ ! -f "$gui_conf" ]]; then
    : > "$gui_conf"
fi

printf -v inner_cmd \
    'export DISPLAY=%q\ncd %q\nexec env VCS_USE_MALLOC=1 verdi' \
    "$display_value" "$run_path"
has_gui_conf=0
for arg in "$@"; do
    if [[ "$arg" == "-guiConf" || "$arg" == -guiConf=* ]]; then
        has_gui_conf=1
    fi
done
if (( has_gui_conf == 0 )); then
    printf -v quoted_gui_conf ' -guiConf %q' "$gui_conf"
    inner_cmd+="$quoted_gui_conf"
fi
for arg in "$@"; do
    printf -v quoted_arg ' %q' "$arg"
    inner_cmd+="$quoted_arg"
done

exec sudo lxc-attach -n "$lxc_name" --clear-env -- \
    /bin/su - "$lxc_user" -c "$inner_cmd"
