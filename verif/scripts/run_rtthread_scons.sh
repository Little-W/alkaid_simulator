#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
root_dir="$(cd -- "${script_dir}/../.." && pwd -P)"
requirements="${root_dir}/deps/software-level/rt-thread/tools/requirements.txt"

if command -v scons >/dev/null 2>&1; then
    exec scons "$@"
fi

if command -v uv >/dev/null 2>&1; then
    exec uv run --isolated --with-requirements "${requirements}" scons "$@"
fi

echo "缺少 SCons；请安装 RT-Thread 工具依赖或提供 uv。" >&2
exit 127
