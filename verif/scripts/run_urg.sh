#!/usr/bin/env bash
set -euo pipefail

# 系统提供的 urg 命令负责准备 Synopsys 工具运行环境，本脚本只传递当前目录和命令参数。
# W-2024.09-SP1 读取 VDB 时使用系统内存分配器，避免 libsnpsmalloc 和 UCAPI 处理阶段异常退出。

urg_wrapper="$(command -v urg || true)"
if [[ -z "$urg_wrapper" ]]; then
    echo "错误：系统中未找到 urg 命令。" >&2
    exit 127
fi

exec env VCS_USE_MALLOC=1 "$urg_wrapper" "$@"
