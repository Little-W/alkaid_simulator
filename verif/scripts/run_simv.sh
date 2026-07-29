#!/usr/bin/env bash
set -euo pipefail

# VCS is invoked through the host-side tool wrapper, but the linked simv needs
# the Synopsys runtime libraries inside the tool container.  This is the only
# regression helper that enters the container.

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
