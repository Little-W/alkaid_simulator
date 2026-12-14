# Alkaid Linux SoC Software Stack & Verification Payloads (`sw_linux/`)

All deliverables target **RV64IMAC_Zicsr_Zifencei** (`-mabi=lp64`, zero FPU) and match the Alkaid `ENABLE_LINUX_SOC` memory map.

## Memory Map & Load Addresses

| Component | Physical Base | Size | Notes |
| :--- | :--- | :--- | :--- |
| Main DRAM (`ddr_sim`) | `0x8000_0000` | 128 MB (`0x0800_0000`) | OpenSBI `fw_jump.bin` loaded at `0x8000_0000` |
| S-Mode Payload / Linux `Image` | `0x8020_0000` | — | OpenSBI `FW_JUMP_ADDR=0x80200000` |
| Device Tree (`alkaid_linux.dtb`) | `0x87F0_0000` | ~1.7 KB | Passed in `a1` by BootROM; `FW_JUMP_FDT_ADDR=0x87f00000` |
| CLINT | `0x0200_0000` | 64 KB | `riscv,clint0`, 10 MHz timebase |
| PLIC | `0x0C00_0000` | 4 MB | `sifive,plic-1.0.0`, 31 IRQs, M/S contexts |
| UART0 | `0x1000_0000` | 256 B | `ns16550a`, `reg-shift = <2>`, `reg-io-width = <4>`, IRQ 1 |

## Directory Inventory

- **`dts/alkaid_linux.dts` -> `dts/alkaid_linux.dtb`**: Zero-warning compiled DTB matching the SoC memory map and `bootargs = "console=ttyS0 earlycon=sbi root=/dev/ram0 rdinit=/init"`.
- **`tests/`** (`Makefile`, `link_linux_soc.ld`, `link_smode.ld`, `test_macros.h`):
  - `build/test_priv_msu.{elf,bin,dump}`: Phase 1 M/S/U privilege test (`misa`, PMP R/W, `satp` WARL, M->S->U transitions, `MPRV` hardware clear, `medeleg`/`mideleg`, ECALL 8/9/11, CSR priv/RO traps, `TVM`/`TSR`, `mcounteren`/`scounteren`, S-mode SSIP/STIP).
  - `build/test_sv39_tlb.{elf,bin,dump}`: Phase 2 Sv39 MMU + 4-page coalesced TLB test (identity + High-VA, 4-page contiguous coalescing, same-set/same-tag 4-way non-contiguous pages, unaligned 4KB fallback, 2MB/1GB superpages, ASID switching + 4 `sfence.vma` modes, `SUM`/`MXR`/`MPRV`, A/D page faults, self-modifying PT + `sfence.vma` DCache coherence) + Phase 5 64-page sequential array walk microbenchmark (`bench_cycles`).
  - `build/test_sbi_smode.{elf,bin,dump}`: Phase 3 S-mode payload at `0x8020_0000` testing SBI DBCN (`0x4442434E`) + Legacy (`0x01`) console putchar, `time` CSR, `sbi_set_timer` (`0x54494D45`) + Supervisor Timer IRQ, and SBI SRST shutdown (`0x53525354`).
- **`opensbi/fw_jump.{bin,elf}`**: OpenSBI v1.5.1 (`PLATFORM=generic`, `rv64imac_zicsr_zifencei/lp64`, `FW_TEXT_START=0x80000000`, `FW_JUMP_ADDR=0x80200000`, `FW_JUMP_FDT_ADDR=0x87f00000`).
- **`riscv-tests/build/`**: 112 official `riscv-tests` `-p-` ELFs + `.bin`s compiled for `rv64imac_zicsr_zifencei/lp64` (`rv64ui`: 55, `rv64um`: 13, `rv64ua`: 19, `rv64uc`: 1, `rv64mi`: 17, `rv64si`: 7).
- **`linux/`**:
  - `Image` (3.3 MB): Linux 6.6.65 (`CONFIG_FPU=n`, `CONFIG_SMP=n`, `CONFIG_SERIAL_8250=y`, `CONFIG_SERIAL_OF_PLATFORM=y`, `CONFIG_SIFIVE_PLIC=y`) with `initramfs.cpio.gz` embedded directly inside the kernel image.
  - `initramfs.cpio.gz` (740 KB): Pure soft-float (`rv64imac/lp64`) musl 1.2.5 + static BusyBox 1.36.1 rootfs with `/init` -> `/bin/sh`.
  - `alkaid_linux_6.6.config`: Exact kernel `.config` used to build `Image`.
