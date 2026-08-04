# Vivado A200T P3/P4/P5 综合、实现与 CoreMark 报告

## 1. 测试范围

- 分支与提交：`dev`，`4cfd5e1b812e60da49b4da98a752d32f3f06149d`
- Vivado 工程：`/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.xpr`
- 流程：直接使用 dev 分支原生工程，通过 `PIPELINE_STAGES` 和功能参数切换，执行 `make vivado_alkaid_soc`
- FPGA 器件：A200T，`xc7a200tfbg484-3`
- CoreMark：使用相同参数执行 `make coremark DUMPWAVE=0`

CoreMark 以单次迭代运行，因此会打印运行时间不足 10 秒以及 `Errors detected` 的规范性提示。本文以 `crcfinal=0xe714` 和 `Program finished` 判断本次功能结果；六组当前记录均满足这两个条件。

## 2. 参数配置

| 配置 | 流水线级数 | 目标时钟 | 基础/最终性能功能参数 |
|---|---:|---:|---|
| P3 基础 | 3 | 50 MHz / 20.000 ns | `ZBA/ZBB/ZBS/ZBC=0`，`MISALIGNED=0`，`HOT_CACHE=0`，深度 2，`BPU_ENHANCED/TAGE=0` |
| P3 性能（Zbc，最终跑分） | 3 | 50 MHz / 20.000 ns | `ZBA/ZBB/ZBS/ZBC=1`，`MISALIGNED=1`，`HOT_CACHE=1`，深度 64，`BPU_ENHANCED/TAGE=1` |
| P4 基础 | 4 | 100 MHz / 10.000 ns | 基础功能参数 |
| P4 性能（Zbc，最终跑分） | 4 | 100 MHz / 10.000 ns | 最终性能功能参数 |
| P5 基础 | 5 | 150 MHz / 6.66666666666667 ns | 基础功能参数 |
| P5 性能（Zbc，最终跑分） | 5 | 150 MHz / 6.66666666666667 ns | 最终性能功能参数 |

所有配置均使用 `XLEN=32`、`ENABLE_C=0`、`ENABLE_A=0`、`ENABLE_DCACHE=0`，其余外设和预测器参数使用仓库默认值。为保留可追溯性，第 3 节的既有 Vivado 性能数据明确标为 `ENABLE_ZBC=0` 的历史结果；第 4 节的性能模式则以本次 `ENABLE_ZBC=1` 复跑数据为最终结果。

## 3. 综合、实现及时序结果

本节保留 Zbc 接入前的原生 Vivado 历史结果，并单独记录最新的 P5 Zbc 综合结果。表中所有“性能（无 Zbc，历史）”行均为 `ENABLE_ZBC=0`，不能作为最终 Zbc 性能模式的面积或时序结论。`OOC` 为受约束的 `u_core` 综合结果；`Routed core` 为实现布线后的 `u_core` 层次结果；顶层数据为布线后的 `alkaid_soc_top` 层次结果。时序列顺序为 `WNS / TNS / WHS / THS`，单位为 ns。

| 配置 | OOC 时序 | Routed 时序 | OOC 面积：LUT / Logic LUT / LUTRAM / FF / DSP | Routed core 面积：LUT / Logic LUT / LUTRAM / FF / DSP | Routed 顶层：LUT / FF / RAMB36 / DSP | 状态 |
|---|---|---|---|---|---|---|
| P3 基础 | `+3.712 / 0 / +0.153 / 0` | `+1.032 / 0 / +0.075 / 0` | `3282 / 3088 / 194 / 1677 / 4` | `3064 / 2901 / 163 / 1677 / 4` | `5154 / 4546 / 48 / 4` | 通过 |
| P3 性能（无 Zbc，历史） | `+2.195 / 0 / +0.169 / 0` | `+0.625 / 0 / +0.079 / 0` | `5997 / 5765 / 232 / 2520 / 4` | `5629 / 5409 / 220 / 2519 / 4` | `7691 / 5391 / 48 / 4` | 通过 |
| P4 基础 | `-0.625 / -10.364 / +0.153 / 0` | `+0.012 / 0 / +0.074 / 0` | `3707 / 3409 / 298 / 2374 / 2` | `3469 / 3208 / 261 / 2374 / 2` | `5499 / 5248 / 48 / 2` | Routed 通过 |
| P4 性能（无 Zbc，历史） | `-1.292 / -12.070 / +0.153 / 0` | `+0.049 / 0 / +0.060 / 0` | `7302 / 6842 / 460 / 3285 / 5` | `7202 / 6764 / 438 / 3311 / 5` | `9245 / 6184 / 48 / 5` | Routed 通过 |
| P5 基础 | `-0.086 / -0.231 / +0.153 / 0` | `+0.021 / 0 / +0.074 / 0` | `4160 / 3862 / 298 / 2868 / 2` | `4214 / 3951 / 263 / 2870 / 2` | `6296 / 5744 / 48 / 2` | Routed 通过 |
| P5 性能（无 Zbc，历史） | `-1.522 / -130.449 / +0.153 / 0` | `-0.626 / -254.191 / +0.080 / 0` | `8260 / 7740 / 520 / 3734 / 5` | `8540 / 8042 / 498 / 3777 / 5` | `10638 / 6653 / 48 / 5` | 本次重跑已布线；post-route phys_opt SIGSEGV，流程失败 |

OOC 时钟报告显示 P3/P4/P5 实际频率分别为 `50.000/100.000/149.992 MHz`；P3/P4/P5 基础和历史性能的 routed 时钟报告显示为 `50.000/100.000/150.000 MHz`。P5 历史性能模式的 OOC 时序不满足 150 MHz 目标；其 routed DCP 报告实际时钟为 150.000 MHz，但 post-route phys_opt 未完成。

P5 历史性能配置使用原生工程、`ENABLE_ZBC=0` 的性能参数和 `VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE=Explore` 重新运行完整 `make vivado_alkaid_soc`。综合、布局、布线均完成并生成 `alkaid_soc_t1_wrapper_routed.dcp`，但 `post_route_phys_opt_design` 的 Vivado 子进程以信号 11（SIGSEGV）退出，故完整 impl 目标返回失败。该行 routed 数据由该 DCP 重新运行报告脚本得到，代表已布线设计，不代表 post-route phys_opt 闭合结果；失败日志为 `build/vivado_a200t_matrix/p5_perf_150m_rerun/logs/vivado_flow.log`。

### 3.1 P5 性能（Zbc）重新综合（2026-08-04）

- 参数：`PIPELINE_STAGES=5`、`XLEN=32`、`ENABLE_ZBA/ZBB/ZBS/ZBC=1`、`ENABLE_MISALIGNED_DATA=1`、`ENABLE_LSU_HOT_CACHE=1`、`LSU_HOT_CACHE_DEPTH=64`、`ENABLE_BPU_ENHANCED/TAGE=1`。
- 目标时钟：150 MHz；OOC 约束周期为 `6.667 ns`（Vivado 对 `6.66666666666667 ns` 的 1 ps 精度取整），实际频率 `149.992 MHz`。
- OOC 顶层面积：`12628 / 10414 / 2214 / 6814 / 5`（LUT / Logic LUT / LUTRAM+SRL / FF / DSP），另有 48 个 RAMB36。
- OOC `u_core` 面积：`8853 / 8333 / 520 / 3941 / 5`（LUT / Logic LUT / LUTRAM+SRL / FF / DSP）。
- OOC 时序：`WNS=-1.525 ns`、`TNS=-322.019 ns`、`WHS=+0.153 ns`、`THS=0 ns`；有 1144 个 setup failing endpoints，因此 150 MHz OOC 时序未通过。
- OOC 综合和 wrapper 综合均完成，均为 0 errors；本次目标为 `vivado_alkaid_soc_synth`，未启动 implementation，不能据此宣称 routed/impl 时序通过。
- 结果目录：`build/vivado_a200t_matrix/p5_perf_zbc_150m_rerun/`；OOC DCP 位于 `/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.runs/alkaid_soc_t1_alkaid_soc_0_0_synth_1/`，wrapper DCP 位于 `/home/etc/FPGA/jichuangsai/alkaid_soc/rv_test.runs/synth_1/`。

## 4. CoreMark 跑分、IPC 与分支预测

下表是最终对外使用的 CoreMark 结果。性能模式全部采用 `ENABLE_ZBC=1` 的 chunk16 实现；基础模式保持 `ENABLE_ZBC=0`。分支预测准确率在 CoreMark 的计时区间采样，计算式为 `(cond - false_pos - false_neg) / cond`。

IPC 也在同一 CoreMark 计时窗口内测量：在 `start_time`（PC `0x80000170`）和 `stop_time`（PC `0x800001c8`）标记处读取 RTL CSR `mcycle/minstret`，计算 `Δmcycle`、`Δminstret`，并以 `IPC = Δminstret / Δmcycle`。这里的 `minstret` 沿用项目 RTL 的 `inst_valid_i=inst_exu_valid` 计数口径（有效/发射指令计数），不将其扩大解释为独立的架构退休计数。窗口边界与六组 CoreMark 的计时周期一致，排除了启动代码和结束自旋。

| 配置 | CoreMark（Iterations/Sec） | 计时周期（Δmcycle） | Δminstret（RTL 有效指令计数） | IPC（Δminstret/Δmcycle） | 分支预测准确率 |
|---|---:|---:|---:|---:|---:|
| P3 基础 | 348.461195 | 287139 | 247681 | 0.862582 | 92.1600% |
| P3 性能（Zbc，最终） | 432.107300 | 231621 | 211167 | 0.911692 | 92.1299% |
| P4 基础 | 336.745689 | 297080 | 247681 | 0.833718 | 92.1618% |
| P4 性能（Zbc，最终） | 415.558510 | 240640 | 211167 | 0.877522 | 91.8894% |
| P5 基础 | 332.446808 | 300948 | 247681 | 0.823003 | 92.1583% |
| P5 性能（Zbc，最终） | 410.320378 | 243863 | 211167 | 0.865925 | 92.3112% |

此前无 Zbc 的性能跑分仅用于对比，不再作为性能模式的最终数据。Zbc 的提升均超过 10 分：

| 配置 | 历史性能（无 Zbc） | 最终性能（Zbc） | 绝对提升 | 相对提升 |
|---|---:|---:|---:|---:|
| P3 | 379.247572 | 432.107300 | +52.859728 | +13.94% |
| P4 | 366.784037 | 415.558510 | +48.774473 | +13.30% |
| P5 | 362.360853 | 410.320378 | +47.959525 | +13.24% |

所有基础和最终性能日志均输出 `crcfinal=0xe714` 与 `Program finished`。因此单次迭代导致的 10 秒检查提示不改变上述功能和跑分结论。

## 5. Zbc 编译器引入证据

- 三组最终性能构建均使用 `-march=rv32im_zba_zbb_zbc_zbs_zicsr`，其中明确包含 `zbc`。
- P3/P4/P5 最终二进制的 `main.dump` 各含 8 条 `clmul` 与 8 条 `clmulh`；未出现 `clmulr`。这些指令位于 `crcu16`、`crcu32` 和 `crc16`，即 CoreMark 的 CRC 热路径。
- 对应的历史无 Zbc P3/P4/P5 性能二进制中未检出 `clmul`、`clmulh` 或 `clmulr`。因此本次提升并非仅切换硬件参数，编译器确实已在热路径生成 Zbc 指令。

## 6. Zbc ISA 验证

导入的官方 `riscv-tests` Zbc 用例覆盖 `clmul`、`clmulh` 和 `clmulr`。所有下列测试均为 `TEST_PASS`：

| 配置 | XLEN | 通过用例 | 结果 |
|---|---:|---|---|
| P3 | RV32 | `rv32uzbc-p-clmul`、`clmulh`、`clmulr` | 3/3 PASS |
| P4 | RV32 | `rv32uzbc-p-clmul`、`clmulh`、`clmulr` | 3/3 PASS |
| P5 | RV32 | `rv32uzbc-p-clmul`、`clmulh`、`clmulr` | 3/3 PASS |
| P5 | RV64 | `rv64uzbc-p-clmul`、`clmulh`、`clmulr` | 3/3 PASS |

## 7. 结果文件

Vivado 历史矩阵结果位于 `build/vivado_a200t_matrix/<配置>/`：

- `alkaid_ooc_reports/current_constrained/` 或 P3 基础配置的 `ooc/`：OOC 时序和面积报告。
- `alkaid_impl_reports/current/` 或 P3 基础配置的 `impl/`：实现后时序和面积报告。
- `logs/vivado_flow.log`：完整 Vivado 流程日志。
- P5 历史性能重跑报告：`build/vivado_a200t_matrix/p5_perf_150m_rerun/alkaid_impl_reports/rerun_routed/`；原历史报告仍保留在 `build/vivado_a200t_matrix/p5_perf_150m/alkaid_impl_reports/recovered/`。

最终 Zbc 性能的 CoreMark、反汇编和 ISA 日志分别位于：

- `build/coremark_matrix/p3_perf_zbc_chunk16/`、`p4_perf_zbc_chunk16/`、`p5_perf_zbc_chunk16/`。
- 各目录的 `logs/coremark.log`：跑分、CRC、计时区间分支预测快照和编译命令。
- 六个配置目录下的 `logs/coremark_ipc_csr.log`：临时 probe 在起止 PC 处读取 `mcycle/minstret` 的原始输出和 `Δminstret/Δmcycle` IPC 结果；对应的 `logs/coremark_ipc_commit.log` 仅用于 WBU 写回事件计数复核，不是表中 IPC 的数据源。
- 各目录的 `coremark_tmp/main.dump`：Zbc 指令生成证据。
- `build/zbc_isa_p3_chunk16/logs/test_all.log`、`build/zbc_isa_p4_chunk16/logs/test_all.log`、`build/zbc_isa_p5_chunk16/logs/test_all.log` 和 `build/zbc_isa_rv64_p5_chunk16/logs/test_all.log`：ISA 验证日志。

基础模式的跑分和分支预测原始日志位于 `build/coremark_matrix/p3_base/logs/coremark.log`、`build/coremark_matrix/p4_base/logs/coremark_retry.log` 与 `build/coremark_matrix/p5_base/logs/coremark_retry.log`。

基础模式的分支预测计时窗口指标位于 `build/coremark_matrix/p3_base_metric/logs/coremark.log`、`build/coremark_matrix/p4_base_metric/logs/coremark.log` 和 `build/coremark_matrix/p5_base_metric/logs/coremark.log`。
