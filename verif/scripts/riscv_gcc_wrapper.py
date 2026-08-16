#!/usr/bin/env python3
"""使用 Alkaid 的指令存储器和数据存储器链接脚本替换随机程序生成器的通用链接脚本。"""

from __future__ import annotations

import os
from pathlib import Path
import sys


SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
REAL_GCC = Path(
    os.environ.get(
        "ALKAID_RISCV_GCC_REAL",
        REPO_ROOT
        / "deps/software-level/bin/gcc_open/bin/riscv64-unknown-elf-gcc",
    )
)
LINKER_SCRIPT = REPO_ROOT / "verif/riscv_dv/link.ld"


def main() -> None:
    args: list[str] = []
    replaced = False
    source_args = sys.argv[1:]
    index = 0
    while index < len(source_args):
        arg = source_args[index]
        if arg == "-T":
            if index + 1 >= len(source_args):
                raise SystemExit("-T 参数后缺少链接脚本路径")
            linker_script = source_args[index + 1]
            args.extend(("-T", linker_script))
            replaced = True
            index += 2
            continue
        if arg.startswith("-T"):
            if arg.endswith("/scripts/link.ld"):
                args.append(f"-T{LINKER_SCRIPT}")
            else:
                args.append(arg)
            replaced = True
        elif arg == "-march=rv32im":
            # 当前二进制工具要求明确声明 CSR 指令扩展。生成程序的机器模式启动代码会使用 CSR 指令，RV32I 随机程序也可能生成 FENCE.I。
            args.append("-march=rv32im_zicsr_zifencei")
        elif arg == "-march=rv32im_zisr":
            # 随机程序生成器的旧版压缩指令关闭处理会删除 rv 之后遇到的首个字母 c，并可能错误修改 zicsr，因此这里恢复正确的指令集名称。
            args.append("-march=rv32im_zicsr_zifencei")
        else:
            args.append(arg)
        index += 1
    if not replaced:
        args.append(f"-T{LINKER_SCRIPT}")
    os.execv(str(REAL_GCC), [str(REAL_GCC), *args])


if __name__ == "__main__":
    main()
