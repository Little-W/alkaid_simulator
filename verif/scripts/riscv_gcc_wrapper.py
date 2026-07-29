#!/usr/bin/env python3
"""Replace riscv-dv's generic linker script with Alkaid's split-TCM script."""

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
    for arg in sys.argv[1:]:
        if arg.startswith("-T") and arg.endswith("/scripts/link.ld"):
            args.append(f"-T{LINKER_SCRIPT}")
            replaced = True
        elif arg == "-march=rv32im":
            # Modern binutils requires the formerly implicit CSR extension to
            # be named explicitly.  The generated privilege-mode prologue uses
            # CSR instructions, and the RV32I generator can emit FENCE.I.
            args.append("-march=rv32im_zicsr_zifencei")
        elif arg == "-march=rv32im_zisr":
            # riscv-dv's legacy compressed-disable substitution removes the
            # first "c" after "rv", including the one in "zicsr".
            args.append("-march=rv32im_zicsr_zifencei")
        else:
            args.append(arg)
    if not replaced:
        args.append(f"-T{LINKER_SCRIPT}")
    os.execv(str(REAL_GCC), [str(REAL_GCC), *args])


if __name__ == "__main__":
    main()
