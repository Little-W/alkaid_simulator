#!/usr/bin/env bash
set -euo pipefail

# URG belongs to the Synopsys tool container.  Keep orchestration on the host,
# enter the container only for report generation, and select the alternate
# allocator that avoids the W-2024.09-SP1 libsnpsmalloc/UCAPI VDB-load crash.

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
