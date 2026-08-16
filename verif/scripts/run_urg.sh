#!/usr/bin/env bash
set -euo pipefail

# URG 位于 Synopsys 工具容器中，主机只负责准备参数和输出目录。
# W-2024.09-SP1 读取 VDB 时使用系统内存分配器，避免 libsnpsmalloc 和 UCAPI 处理阶段异常退出。

lxc_name="${ALKAID_VCS_LXC:-almalinux8}"
lxc_user="${ALKAID_VCS_USER:-$(id -un)}"

container_status="$(sudo lxc-info -n "$lxc_name" -s | awk '{print $2}')"
if [[ "$container_status" != "RUNNING" ]]; then
    sudo lxc-start -n "$lxc_name" -d
fi

work_path="$(pwd -P)"
printf -v inner_cmd 'cd %q 2>/dev/null || cd %q\nexec env VCS_USE_MALLOC=1 urg' \
    "$work_path" "/home/$lxc_user"
for arg in "$@"; do
    printf -v quoted_arg ' %q' "$arg"
    inner_cmd+="$quoted_arg"
done

exec sudo lxc-attach -n "$lxc_name" --clear-env -- \
    /bin/su - "$lxc_user" -c "$inner_cmd"
