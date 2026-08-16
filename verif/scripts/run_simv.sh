#!/usr/bin/env bash
set -euo pipefail

# VCS 由主机工具入口调用，但生成的 simv 依赖工具容器中的 Synopsys 运行库。
# 验证程序只能通过本脚本进入工具容器执行 simv。

if [[ $# -lt 1 ]]; then
    echo "usage: $0 <simv> [simv arguments...]" >&2
    exit 2
fi

simv_path="$(realpath "$1")"
shift
if [[ ! -x "$simv_path" ]]; then
    echo "simv is not executable: $simv_path" >&2
    exit 2
fi

work_path="$(pwd -P)"
lxc_name="${ALKAID_VCS_LXC:-almalinux8}"
lxc_user="${ALKAID_VCS_USER:-$(id -un)}"

printf -v inner_cmd 'cd %q && exec %q' "$work_path" "$simv_path"
for arg in "$@"; do
    printf -v quoted_arg ' %q' "$arg"
    inner_cmd+="$quoted_arg"
done

exec sudo lxc-attach -n "$lxc_name" --clear-env -- \
    /bin/su - "$lxc_user" -c "$inner_cmd"
