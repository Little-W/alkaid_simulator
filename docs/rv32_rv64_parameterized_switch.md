# RV32/RV64 参数化切换说明

## 1. 目标

本仓库现在支持通过单一参数在两套固定 profile 之间切换：

- `RV32 profile`
  - `XLEN=32`
  - `-march=rv32im_zicsr_zifencei`
  - `-mabi=ilp32`
- `RV64 profile`
  - `XLEN=64`
  - `-march=rv64im_zicsr_zifencei`
  - `-mabi=lp64`

用户侧入口统一为：

```bash
make XLEN=32 <target>
make XLEN=64 <target>
```

不需要手改 RTL 宏，也不需要切换不同工程。

## 2. 已支持范围

### 2.1 RTL ISA 支持

当前主线支持：

- `RV32IM + Zicsr + Zifencei`
- `RV64IM + Zicsr + Zifencei`

已覆盖：

- 基本整数指令
- 分支/跳转
- RV64 W 类整数指令
- 乘除法扩展
- CSR 与机器态异常
- RV64 `ld/lwu/sd`
- misaligned load/store 的基本异常和 split 流程

当前不在支持范围内：

- `F`
- `A`
- `C`
- `S/U`
- 64-bit physical address

### 2.2 软件侧支持

当前已经打通：

- ISA tests
  - `rv32ui/rv32um/rv32mi`
  - `rv64ui/rv64um/rv64mi`
- baremetal `c_src`
- `CoreMark`
- `RT-Thread Nano`
- 正式 `RT-Thread BSP`

## 3. 已验证结果

### 3.1 ISA 回归

以下回归已通过：

- `make XLEN=32 TESTCASE=ui,um,mi DUMPWAVE=0 test_all`
- `make XLEN=64 TESTCASE=ui,um,mi DUMPWAVE=0 test_all`

### 3.2 裸机与系统级

以下命令已验证：

```bash
make XLEN=32 DUMPWAVE=0 run_csrc
make XLEN=64 DUMPWAVE=0 run_csrc

make XLEN=32 DUMPWAVE=0 COREMARK_ITERATIONS=1 coremark
make XLEN=64 DUMPWAVE=0 COREMARK_ITERATIONS=1 coremark

make XLEN=32 DUMPWAVE=0 rt_thread_nano
make XLEN=64 DUMPWAVE=0 rt_thread_nano

make XLEN=32 DUMPWAVE=0 rt_thread
make XLEN=64 DUMPWAVE=0 rt_thread
```

运行结果口径：

- `run_csrc`：正常 software-exit
- `coremark`：能跑完并正常退出
- `rt_thread_nano`：进入 `msh >`
- `rt_thread`：进入 `msh >`

说明：

- `COREMARK_ITERATIONS=1` 只是快速仿真参数，不代表有效跑分配置
- `CoreMark` 输出里的 `Errors detected` / “小于 10 秒”提示属于 benchmark 有效性提示，不是 RTL 失败

## 4. 实现机制与关键修改点

### 4.1 用户侧切换方式

软件与仿真配置统一由 [make.conf](/home/jrq/alkaid_simulator/make.conf) 派生：

- `DEFAULT_RISCV_ARCH`
- `DEFAULT_RISCV_ABI`
- `DEFAULT_RISCV_MCMODEL`

顶层入口由 [Makefile](/home/jrq/alkaid_simulator/Makefile) 传递 `XLEN=32|64`。

### 4.2 RTL 内部实现方式说明

当前仓库的切换机制分两层：

- 用户层：
  - 通过 `make XLEN=32|64` 完成 profile 切换
- RTL 内部：
  - 主要通过编译期宏 `ALKAID_XLEN`、`ALKAID_PADDR_WIDTH`、`ALKAID_AXI_DATA_WIDTH` 派生宽度
  - 这些宏在 [config.svh](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/config.svh) 中继续展开为 `REG_DATA_WIDTH`、`BUS_DATA_WIDTH`、`BUS_BYTES` 等内部定义

也就是说，当前版本对外已经实现了“参数化切换”的使用体验，但 RTL 内部并不是所有模块都用显式的 SystemVerilog `parameter` 端口层层下传；当前落地版本是：

- 顶层由 `XLEN` 驱动
- 构建系统把 `XLEN` 转成编译期 Verilog 宏
- RTL 内部通过宏派生完成 `RV32/RV64` 双 profile 切换

这一点需要和“完全 IP 化、所有模块都显式 parameter 化”的实现区分开。

### 4.3 RTL 位宽适配

核心 RTL 路径已完成 `XLEN`/总线位宽适配，重点文件包括：

- [idu_decode.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/idu_decode.sv)
- [exu_alu.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/exu_alu.sv)
- [exu_lsu.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/exu_lsu.sv)
- [mul.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/mul.sv)
- [div.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/div.sv)
- [csr.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/csr.sv)
- [core_top.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/core/core_top.sv)
- [alkaid_soc_top.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/soc/alkaid_soc_top.sv)

### 4.4 RV64 外设/软件收口

为打通 RV64 系统级软件，补了这些点：

- 64-bit AXI 到 32-bit APB 的 lane 适配
  - [axi2apb.sv](/home/jrq/alkaid_simulator/deps/hardware-level/src/alkaid/rtl/subsys/axi2apb.sv)
- `RT-Thread Nano` 的 RV64 运行时
  - [rtconfig.h](/home/jrq/alkaid_simulator/deps/software-level/rt-thread-nano/bsp/rtconfig.h)
  - [idle.c](/home/jrq/alkaid_simulator/deps/software-level/rt-thread-nano/src/idle.c)
  - [trap_gcc.S](/home/jrq/alkaid_simulator/deps/software-level/rt-thread-nano/libcpu/risc-v/alioth/trap_gcc.S)
- 正式 `RT-Thread BSP` 的 RV64 构建与运行时
  - [rtconfig.py](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/bsp/rtconfig.py)
  - [rtconfig.h](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/bsp/rtconfig.h)
  - [link.lds](/home/jrq/alkaid_simulator/deps/software-level/bsp/link.lds)
  - [board.c](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/bsp/board/board.c)
  - [trap_gcc.S](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/bsp/board/trap_gcc.S)
  - [interrupt_gcc.S](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/libcpu/risc-v/alioth/interrupt_gcc.S)
  - [trap_common.c](/home/jrq/alkaid_simulator/deps/software-level/rt-thread/libcpu/risc-v/alioth/trap_common.c)

## 5. 使用建议

推荐直接使用以下模式：

```bash
# RV32 ISA 回归
make XLEN=32 DUMPWAVE=0 TESTCASE=ui,um,mi test_all

# RV64 ISA 回归
make XLEN=64 DUMPWAVE=0 TESTCASE=ui,um,mi test_all

# RV32/RV64 裸机程序
make XLEN=32 DUMPWAVE=0 run_csrc
make XLEN=64 DUMPWAVE=0 run_csrc

# RV32/RV64 RT-Thread Nano
make XLEN=32 DUMPWAVE=0 rt_thread_nano
make XLEN=64 DUMPWAVE=0 rt_thread_nano

# RV32/RV64 正式 RT-Thread BSP
make XLEN=32 DUMPWAVE=0 rt_thread
make XLEN=64 DUMPWAVE=0 rt_thread
```

## 6. 注意事项

- 顶层 `build/` 目录是共享构建目录，不建议并行发起多个不同目标的仿真构建
- 若在 `XLEN=32` 和 `XLEN=64` 之间频繁切换，建议直接重新执行目标命令，不要手动复用旧产物
- 共享 BSP 头文件里仍可能看到少量非阻塞 warning，但当前不影响构建和功能

## 7. 结论

当前仓库已经完成：

- 一个源码树
- 两套固定 profile
- 一个用户入口 `XLEN=32|64`
- 从 RTL 到 ISA tests、baremetal、CoreMark、RT-Thread Nano、正式 RT-Thread BSP 的贯通验证

对于当前仓库目标，`RV64` 参数化切换已经完成。
