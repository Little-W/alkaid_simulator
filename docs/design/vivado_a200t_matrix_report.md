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

### 3.2 独立工程并行综合矩阵（2026-08-08）

本轮使用六个相互隔离的原生 Vivado 工程、IP 仓库和冻结 RTL 快照，并以两路并发执行 `make vivado_alkaid_soc_synth`。时序报告通过 `open_project + open_run synth_1` 读取完整拼接后的 `alkaid_soc_t1_wrapper`，不是单独 OOC 报告。所有配置均确认使用对应 clock wizard 生成的 50 / 100 / 150 MHz 时钟；P5 性能使用 `AreaOptimized_high`，以保持与第 3.1 节面积要求一致。

下表面积均为完整拼接设计中 `u_core` 的层次面积，时序顺序为 `WNS / TNS / WHS`（ns）。综合闸门为 `WNS >= -1.000 ns`；未通过闸门的配置不会进入 impl。P5 性能（Zbc）的面积上限已调整为 `u_core <= 9500 LUT`。

| 配置 | WNS / TNS / WHS | u_core：LUT（Logic / LUTRAM）/ FF / DSP | 综合闸门 | 面积对比与结论 | 最差去重路径簇 |
|---|---:|---:|---|---|---|
| P3 基础 | `+3.536 / 0 / +0.029` | `3282（3088 / 194）/ 1677 / 4` | 通过 | 与记录 `3282` LUT 持平 | `branch-ifu-control`，IFU pipe FF → IFU PC 寄存器 |
| P3 性能（Zbc） | `+2.390 / 0 / +0.035` | `6421（6189 / 232）/ 2677 / 4` | 通过 | 相对第 3 节历史无 Zbc 行 `5997` LUT 为 `+424`；没有同 ISA 的旧面积基线，按严格“不增面积”规则暂不合格 | `branch-ifu-control`，IRS skid → IFU PC 寄存器 |
| P4 基础 | `-0.787 / -16.408 / +0.029` | `3708（3410 / 298）/ 2374 / 2` | 通过 | 相对记录 `3707` LUT 为 `+1`，需按基础模式不恶化要求继续改善 | `dispatch-hazard-bypass`，IRS rd_ptr → HDU FIFO CE |
| P4 性能（Zbc） | `-2.036 / -18.772 / +0.029` | `7668（7208 / 460）/ 3453 / 5` | **失败** | 相对第 3 节历史无 Zbc 行 `7302` LUT 为 `+366` | `dispatch-hazard-bypass`，IRS rd_ptr → hot-cache hit 字段寄存器 |
| P5 基础 | `-0.242 / -1.182 / +0.029` | `4160（3862 / 298）/ 2868 / 2` | 通过 | 与记录 `4160` LUT 持平 | `dispatch-hazard-bypass`，DTCM bypass commit-id → HDU 依赖侧带 CE |
| P5 性能（Zbc） | `-1.951 / -379.889 / +0.029` | `8613（8093 / 520）/ 3906 / 5` | **失败** | 相对第 3.1 节同 Zbc 记录 `8853 / 8333 / 520 / 3941 / 5` 为 `-240 / -240 / 0 / -35 / 0`，面积满足约束 | `dispatch-hazard-bypass`，LSU write FIFO count → HDU bank 选择状态 |

P4 与 P5 性能模式的完整综合 WNS 分别为 `-2.036 ns` 和 `-1.951 ns`，均低于 `-1 ns` 的 impl 准入门限，因此本轮没有启动任何性能模式 impl。P3/P4/P5 的基础模式中，P3 与 P5 面积持平，P4 有 1 个 Logic LUT 微增；在基础面积严格不恶化的约束下，同样暂不启动 impl。

性能关键路径均归入 `dispatch-hazard-bypass`，且布线占路径延迟约 74%（P4/P5 性能）。后续优化优先处理通用的 hot-cache 前推查询与 dispatch/HDU 注册边界，而不引入按 P5 组合的特判。

本轮报告位于 `build/vivado_a200t_matrix_parallel/<配置>/synth_reports/`；每项均包含 `timing_summary.rpt`、`u_core_util.rpt` 与 `timing_paths_max_2000_dedup.rpt`。

### 3.3 P5 性能模式：9500 LUT 上限下的最新完整综合

本轮采用通用的 LSU 写回选择压缩和可选 CSR 读预译码；基础模式不展开 CSR 预译码。P5 性能完整拼接综合使用 `AreaOptimized_high`、150 MHz、Zbc/TAGE/hot-cache 参数与第 3.1 节一致。

| 指标 | 结果 | 判定 |
|---|---:|---|
| Synth WNS / TNS / WHS | `-0.724 / -89.642 / +0.029 ns` | 通过 `WNS >= -1.000 ns` 的 impl 准入门限 |
| `u_core` LUT（Logic / LUTRAM） | `8574（8054 / 520）` | 低于 `9500 LUT` 上限，余量 `926 LUT` |
| `u_core` FF / DSP | `3909 / 5` | 不超过同 Zbc 历史规模 |
| 最差去重综合路径 | M1 IMEM 未完成计数 → IFU PC 寄存器，`-0.724 ns` | 路径进入前端控制；LSU/HDU 簇已降至 `-0.647 ns` |

通用的 `ENABLE_LSU_HOT_CACHE` 生成块随后将读/写 FIFO 的空状态保留在本地寄存器边界，移除 hot-cache 完成路径中的 FIFO 计数比较；基础模式继续使用原计数比较。该版本的标准 CoreMark 严格复现 P5 记录：`410.320378` Iter/s、CRC `0xe714`、分支准确率 `92.3112%`。对应报告位于 `build/vivado_a200t_matrix/p5_fifo_empty_full/reports/synth/`。

该快照已运行完整原生 `make vivado_alkaid_soc_impl`。布线完成并生成 routed DCP，但 post-route 时序为 `WNS=-0.674 ns`、`TNS=-105.123 ns`、`WHS=+0.077 ns`，setup 未通过；随后 Vivado 2024.2 在 `phys_opt_design -directive Explore` 中以信号 11 异常退出，未生成最终 post-phys checkpoint/report。因此本轮实现未通过，不能作为 150 MHz 的 impl 时序结论。routed DCP 和日志位于 `build/vivado_a200t_matrix/p5_fifo_empty_full/soc/rv_test.runs/impl_1/`。

### 3.4 P5 TAGE 地址交换后的隔离综合（2026-08-12）

当前 `dev` 的 P5 性能 RTL 使用单表查询状态和 TAGE RAM 地址位交换；目标仍为
150 MHz，性能模式面积上限为 `u_core <= 9500 LUT`。该 RTL 的保留综合采用
`AreaOptimized_high`，结果为 `WNS=-0.605 ns`、`TNS=-44.648 ns`、
`WHS=+0.029 ns`、`u_core=7974 LUT（7202 Logic / 772 LUTRAM）/ 3792 FF`。
CoreMark 为 `411.184210` Iterations/Sec、`243451` ticks、CRC `e714`、条件分支
准确率 `92.5284%`。

为筛选工具设置，随后在工作区隔离工程中只将综合 directive 改为
`PerformanceOptimized`，其余 RTL、参数和 IP 均不变：

| 设置 | WNS / TNS / WHS | u_core：LUT（Logic / LUTRAM）/ FF | 最差路径 | 结果 |
|---|---:|---:|---|---|
| `AreaOptimized_high` | `-0.605 / -44.648 / +0.029 ns` | `7974（7202 / 772）/ 3792` | ALU branch → IFU PC，7.075 ns、14 级 | 保留 RTL 基线 |
| `PerformanceOptimized` | `-0.787 / -36.169 / +0.029 ns` | `8690（7918 / 772）/ 3802` | qGHR → query PC，7.257 ns、11 级 | 拒绝；WNS 恶化 182 ps，LUT 增加 716 |
| `AlternateRoutability` | `-0.458 / -34.888 / +0.029 ns` | `8960（8188 / 772）/ 3802` | qGHR → query PC，6.928 ns、11 级 | 仅作工具对照；不是 Area 优化综合，不能作为验收设置 |

`PerformanceOptimized` 未达到 `WNS >= -0.500 ns`，因此没有运行 implementation。
`AlternateRoutability` 在同一隔离工程、同一 RTL 和参数下达到 `-0.458 ns`，但它不是
Area 优化综合。用户随后要求验收结果必须使用 Area 优化，因此该设置仅保留为工具对照，
不进入 implementation，也不作为 RTL 的保留依据。该设置较 Area 基线增加 986 LUT 和
10 FF；其最差路径的路由占 78%。wrapper 和 OOC run 都明确记录了
`-directive AlternateRoutability`。

`PerformanceOptimized` 的完整记录在
`docs/log/checkpoints/p5_tage_addr_swap_performanceoptimized_20260812.md`，原始综合
报告在 `build/vivado_a200t_matrix/p5_tage_addr_swap_perf_synth/`；保留的
`AlternateRoutability` 对照记录在
`docs/log/checkpoints/p5_tage_addr_swap_alternateroutability_synth_20260812.md`，原始报告在
`build/vivado_a200t_matrix/p5_tage_addr_swap_altroute_synth/`。

### 3.5 Pingpong 与外部 cache 的 P5 性能模式 A/B

所有 A/B 保持第 3.3 节的 P5 性能参数、150 MHz、Zbc、hot-cache 与增强 BPU 不变，仅切换外部 M0/M1 pingpong 或 64 项 I/D cache。单项 `M0_PP=1`、`M1_PP=1`、`ICACHE=1` 或 `DCACHE=1` 的 CoreMark 均与基线持平；双 pingpong（`M0_PP=M1_PP=1`）则确定性停在 `PC=0x800034a4`，LSU `ARVALID/ARREADY=1/0`，未产生 CRC，不能使用。

| P5 外部配置 | CoreMark cycles / Iterations/Sec | CRC / 分支准确率 | 结论 |
|---|---:|---|---|
| 直接模式 | `243863 / 410.320378` | `e714 / 92.3112%` | 基线 |
| 仅 M0 PP、仅 M1 PP、仅 I$64 或仅 D$64 | 均为 `243863 / 410.320378` | 均为 `e714 / 92.3112%` | 无性能提升，也无回退 |
| M0 PP + M1 PP | 未完成 | 无 CRC；PC 停在 `0x800034a4` | 功能失败 |
| M0 PP + I$64 | `348609 / 287.013225` | `e714 / 92.2564%` | 性能回退 |

唯一继续做完整综合的组合为 `M0_PP=1 + ICACHE=1`（64 项、registered-hit，M1/Dcache 关闭）。它虽能完成程序并得到 CRC `0xe714`，但 CoreMark 为 `287.013225` Iter/s（`348609` cycles，分支准确率 `92.2564%`），低于基线 `410.320378`；完整拼接综合也从基线的 `WNS=-0.724 ns` 恶化为 `WNS=-2.099 ns`、`TNS=-235.603 ns`、`WHS=+0.029 ns`，不满足 `-1 ns` 准入门限。面积方面 `u_core=8492 LUT`，仍在 9500 LUT 内；但顶层为 `12627 LUT / 2266 LUTRAM / 7063 FF`，相对直接模式 `12375 / 2210 / 6822` 增加 `252 LUT / 56 LUTRAM / 241 FF`。最差路径为 LSU input FIFO empty 寄存器到 IFU PC 寄存器，`-2.099 ns`，说明该组合增加了跨核前端控制布线压力而非切断关键锥。

作为独立开关的正向候选，`M0_PP=1`（其余三个外部功能关闭）已完成完整拼接综合：`WNS=-0.655 ns`、`TNS=-89.631 ns`、`WHS=+0.029 ns`，相比直接模式的 `-0.724 ns` 改善 `0.069 ns`，同时通过 `-1 ns` synth 门限。`u_core=8546 LUT`（总量仍低于 9500），顶层为 `12390 LUT / 2210 LUTRAM / 6886 FF`，相对直接模式仅增加 `15 LUT / 0 LUTRAM / 64 FF`。最差路径仍是 LSU split-load valid 到 IDU reserve-stack CE，WNS `-0.655 ns`。

该候选随后已运行完整原生 `make vivado_alkaid_soc_impl`。布线后为 `WNS=-0.867 ns`、`TNS=-111.728 ns`、`WHS=+0.038 ns`；post-route phys-opt 曾将 WNS 改善至 `-0.764 ns`，但 Vivado 2024.2 随后 SIGSEGV，未产出最终 post-phys 报告。故 M0 buffer 的实现时序仍未通过，不能进入性能模式。报告和日志位于 `build/vivado_a200t_matrix/p5_m0pp_only_full/soc/rv_test.runs/impl_1/`。

因此外部 cache/pingpong 当前均不进入性能模式。保留的通用改动仅为 pingpong 的前向请求缓冲、B/R 响应默认直通（`RESPONSE_STAGES=0`）；cache 命中固定走注册响应，不再保留同周期响应或 fall-through 设计。未验证的 M1 地址准入、fall-through 与放宽序列化改动均已撤回。

### 3.6 P5 RTL 结构路径与 Vivado 报告对照（2026-08-12）

结构检查现在输出按深度排序的多条寄存器-D/控制端点路径，并将同步
block-RAM 读单列为存储宏边界。P5 dispatch-LSB Area 基线中，原先的
15/14 级最大项分别是 32K ITCM 与 16K DTCM 的同步 BRAM 读；Vivado
将其实现为 32/16 个 RAMB36、零 LUT/FF。因此逻辑结构最大深度修正为
9（原始 AST 深度仍保留为 15），满足 13 级检查目标。

同一冻结 P5 配置与 `AreaOptimized_high` 的 144 条 Vivado 去重路径已
执行首次自动对照：26 个 Vivado 端点族中，24 个能在结构报告的端点目录
找到（92.3%），但没有任何一个能同时重建 Vivado 的 launch 与 endpoint
组合路径。当前校准状态为 **not_calibrated**；结构报告可用于发现 RTL
深度和端点覆盖变化，但不能代替 WNS/TNS 或后端路由判断。每个后续候选
综合后均应运行 `make rtl-vivado-correlation`，并把该状态与 Vivado
报告一起记录。完整方法与本次结果见
`docs/log/checkpoints/p5_rtl_structure_vivado_correlation_20260812.md`。

## 4. CoreMark 跑分、IPC 与分支预测

下表是最终对外使用的 CoreMark 结果。性能模式全部采用 `ENABLE_ZBC=1` 的 chunk16 实现；基础模式保持 `ENABLE_ZBC=0`。分支预测准确率在 CoreMark 的计时区间采样，计算式为 `(cond - false_pos - false_neg) / cond`。

IPC 也在同一 CoreMark 计时窗口内测量：在 `start_time`（PC `0x80000170`）和 `stop_time`（PC `0x800001c8`）标记处读取 RTL CSR `mcycle/minstret`，计算 `Δmcycle`、`Δminstret`，并以 `IPC = Δminstret / Δmcycle`。这里的 `minstret` 沿用项目 RTL 的 `inst_valid_i=inst_exu_valid` 计数定义（有效/发射指令计数），不将其扩大解释为独立的架构退休计数。窗口边界与六组 CoreMark 的计时周期一致，排除了启动代码和结束自旋。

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
- P5 `M0_PP=1 + I$64` A/B 的完整拼接综合：`build/vivado_a200t_matrix/p5_m0pp_icache64_full/reports/synth/`；该组合不满足 CoreMark 和综合时序门限。
- P5 `M0_PP=1` 的完整实现：`build/vivado_a200t_matrix/p5_m0pp_only_full/soc/rv_test.runs/impl_1/`；布线后时序未通过，post-route phys-opt 异常退出。

最终 Zbc 性能的 CoreMark、反汇编和 ISA 日志分别位于：

- `build/coremark_matrix/p3_perf_zbc_chunk16/`、`p4_perf_zbc_chunk16/`、`p5_perf_zbc_chunk16/`。
- 各目录的 `logs/coremark.log`：跑分、CRC、计时区间分支预测快照和编译命令。
- 六个配置目录下的 `logs/coremark_ipc_csr.log`：临时 probe 在起止 PC 处读取 `mcycle/minstret` 的原始输出和 `Δminstret/Δmcycle` IPC 结果；对应的 `logs/coremark_ipc_commit.log` 仅用于 WBU 写回事件计数复核，不是表中 IPC 的数据源。
- 各目录的 `coremark_tmp/main.dump`：Zbc 指令生成证据。
- `build/zbc_isa_p3_chunk16/logs/test_all.log`、`build/zbc_isa_p4_chunk16/logs/test_all.log`、`build/zbc_isa_p5_chunk16/logs/test_all.log` 和 `build/zbc_isa_rv64_p5_chunk16/logs/test_all.log`：ISA 验证日志。

基础模式的跑分和分支预测原始日志位于 `build/coremark_matrix/p3_base/logs/coremark.log`、`build/coremark_matrix/p4_base/logs/coremark_retry.log` 与 `build/coremark_matrix/p5_base/logs/coremark_retry.log`。

基础模式的分支预测计时窗口指标位于 `build/coremark_matrix/p3_base_metric/logs/coremark.log`、`build/coremark_matrix/p4_base_metric/logs/coremark.log` 和 `build/coremark_matrix/p5_base_metric/logs/coremark.log`。
