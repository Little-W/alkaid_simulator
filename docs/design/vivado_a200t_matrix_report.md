# Vivado A200T P3/P4/P5 矩阵报告（进度版）

> 更新日期：2026-08-16。本文是当前矩阵重建期间的可审计进度版。五个既有归档工件来自 `87f14c38`；P5 性能档当前通过候选来自独立工作树提交 `dd719741`。六档 CoreMark 已在当前 `d0ee3fc6` 工作树（含未提交 RTL 修改）以统一 100 MHz 重跑；Vivado 六档综合/实现工件仍未在同一干净冻结提交上重建，因此本版仍不是最终发布报告。

## 1. 当前结论

- 已有五档完整归档工件：P3 默认/性能、P4 默认/性能、P5 默认；它们均有完整实现报告和命名位流。
- P5 默认档的实现为 `4158 LUT`、`WNS=+0.003 ns`。用户已明确允许该面积，因此该归档档位按实现时序通过记录。
- P5 性能档的常规综合门槛为 `WNS >= -0.300 ns`；最终实现必须 `WNS > 0`、`TNS=0`、`WHS >= 0`，并且 CoreMark 不得低于同配置基线。
- `f35fa33b` 的 P5 性能尝试为综合 `-0.333 ns`、实现 `-0.107 ns`，是历史负优化，不能引用为通过结果；其位流仅是诊断产物。
- `42b60c18` 的历史候选实现曾达到 `WNS=+0.007 ns`，但综合为 `-0.316 ns`，低于常规综合门槛 16 ps，因此只保留为对照。
- 当前候选 `dd719741` 在不删除 x0/所有权语义修复的前提下，仅重写深度 2 写回 FIFO 的存储布局：低 6 位数据随相同写指针和写使能存入 12 个标量 FF，其余 33 位仍为 LUTRAM。指针、计数器、接受条件和流水级不变；未新增综合属性、档位特判或流水级，严格四态 miter、P3/P4/P5 elaboration 均通过。
- `dd719741` 的完整 wrapper 综合为 `WNS=-0.218 ns`、`TNS=-8.027 ns`、`WHS=+0.029 ns`，满足 `-0.300 ns` 门槛。标准实现结束于 `WNS=-0.063 ns`；从该完整路由 DCP 继续执行 `AggressiveFanoutOpt ×2 → Explore` 后，最终为 `WNS=+0.004 ns`、`TNS=0`、`WHS=+0.075 ns`、`THS=0`，且 `16207/16207` 个可路由网络全部完成。
- 最终 DCP 已生成命名位流，bitgen 与独立 DRC 均为 0 Error、0 Critical Warning。固定 100 MHz P5 性能 CoreMark 为 `4.11184210 Iterations/MHz`，与基线完全一致。
- 未提交快照 `4c568e2f_dirty_06e3bfb5` 的综合为 `-0.993 ns`，已拒绝；它没有实现或可发布位流。

## 2. 固定配置与术语

所有档位均使用 `xc7a200tfbg484-3`、Vivado 2024.2.1、`XLEN=32`、RT-Thread Nano，以及初始化的 ITCM/DTCM。Nano BSP 时钟随配置传播：P3/P4/P5 分别为 50/100/150 MHz，避免 UART、SysTick 和延时函数使用错误的 100 MHz 默认值。

| 项目 | 默认档 | 性能档 |
|---|---|---|
| ISA 扩展 | `Zba/Zbb/Zbs/Zbc=0` | `Zba/Zbb/Zbs/Zbc=1` |
| 非对齐访问 | 关闭 | 开启 |
| LSU L0 Cache | 关闭 | 64 项、1 路 |
| CSR 读预译码 | 关闭 | 开启 |
| 增强分支预测 / TAGE | 关闭 | 开启 |
| ICache / DCache | 均关闭（容量参数保留为 64） | 均关闭（容量参数保留为 64） |
| IFU乒乓缓存 / LSU乒乓缓存 | `0 / 0`，数值范围 `0..2` | `0 / 0`，数值范围 `0..2` |

P3/P4/P5 的流水线与目标频率分别为 `3/50 MHz`、`4/100 MHz`、`5/150 MHz`。用户可见的 IP GUI 使用“IFU乒乓缓存”、“LSU乒乓缓存”、“ICache”、“DCache”和“LSU L0 Cache”；已退役的布尔开关不属于任何配置。

## 3. 当前可审计矩阵结果

下表所有数值来自完整 wrapper 综合和 post-route 实现报告，而不是仅 OOC 结果。时序列顺序为 `WNS / TNS / WHS / THS`，单位 ns；`u_core` 面积为层次化统计。

| 档位 | 时钟 | 综合时序 | 实现时序 | `u_core` 综合 → 实现 LUT | 实现 FF / DSP | 归档状态 |
|---|---:|---:|---:|---:|---:|---|
| P3 默认 | 50 MHz | `+3.268 / 0 / +0.029 / 0` | `+1.194 / 0 / +0.067 / 0` | `3335 → 3205` | `1677 / 4` | 归档已通过 |
| P3 性能 | 50 MHz | `+2.248 / 0 / +0.035 / 0` | `+0.833 / 0 / +0.075 / 0` | `5927 → 5747` | `2562 / 4` | 归档已通过 |
| P4 默认 | 100 MHz | `-0.178 / -0.487 / +0.029 / 0` | `+0.486 / 0 / +0.071 / 0` | `3685 → 3501` | `2372 / 2` | 归档已通过 |
| P4 性能 | 100 MHz | `-0.272 / -0.272 / +0.029 / 0` | `+0.056 / 0 / +0.087 / 0` | `6938 → 6787` | `3348 / 5` | 归档已通过 |
| P5 默认 | 150 MHz | `-0.444 / -2.151 / +0.029 / 0` | `+0.003 / 0 / +0.073 / 0` | `4215 → 4158` | `2801 / 2` | 归档已通过；4158 LUT 已获许可 |
| P5 性能 | 150 MHz | `-0.218 / -8.027 / +0.029 / 0` | `+0.004 / 0 / +0.075 / 0` | `8034 → 8165` | `3913 / 5` | 当前候选 `dd719741` 已通过 |

前五项 Vivado 工件使用提交 `87f14c38`；P5 性能 Vivado 工件使用提交 `dd719741`。CoreMark 六档则来自同一当前工作树快照 `d0ee3fc6`（工作树有未提交修改），因此性能表已恢复但不能替代最终干净提交的 Vivado 六档验收。

### P5 性能模式：当前状态

| 来源 | 综合 WNS / TNS / WHS | 实现 WNS / TNS / WHS | 判定 |
|---|---:|---:|---|
| 旧历史 `78be`，未初始化存储器 | `-0.333 / -24.714 / +0.029` | 最佳 `+0.001 / 0 / +0.067` | 仅供策略参考；不是当前 Nano 导出证据 |
| 可比归档 `4993aaed` | `-0.333 / -24.714 / +0.029` | `-0.004 / -0.006 / +0.074` | 接近闭合，但仍不合格 |
| 历史失败尝试 `f35fa33b` | `-0.333 / -24.714 / +0.029` | `-0.107 / -2.645 / +0.075` | 负优化，拒绝 |
| 隔离回滚复现 | `-0.333 / -24.714 / +0.029` | placement 后中断，无最终报告 | 诊断运行，不作为最终验收 |
| 历史候选 `42b60c18` | `-0.316 / -24.624 / +0.029` | `+0.007 / 0 / +0.080` | 实现闭合，但综合低于常规门槛 16 ps |
| 已拒绝快照 `4c568e2f_dirty_06e3bfb5` | `-0.993 / -90.033 / +0.029` | 未启动 | 未达综合门槛；无实现、无位流 |
| 当前候选 `dd719741` | `-0.218 / -8.027 / +0.029` | `+0.004 / 0 / +0.075` | 综合与实现均通过；已导出 bit；CoreMark 无回退 |

`dd719741` 使用独立工程根、150 MHz Nano BSP 和初始化的 ITCM/DTCM。标准后端为 `ExploreArea → ExtraNetDelay_high → AggressiveExplore → Explore → AggressiveExplore`；标准实现尚有 `-0.063 ns`，随后在同一完整路由 DCP 上执行 `AggressiveFanoutOpt ×2 → Explore`，获得严格正 WNS。每一步均保存 DCP、setup/hold 报告及路由状态，最终选择的 `Explore` DCP 没有未路由网络或 hold 违例。

`dd719741` 的 `u_core` 综合资源为 `8034 LUT（7266 Logic + 768 LUTRAM）/ 3908 FF / 5 DSP`；最终通过 DCP 的实现资源为 `8165 LUT（7419 Logic + 746 LUTRAM）/ 3913 FF / 5 DSP`。实现时钟为 150 MHz（周期 6.667 ns）。

## 4. 已导出位流

前五项位流对应 `87f14c38` 归档结果；最后一项为 `dd719741` 的 P5 性能候选。哈希均已在本次报告更新时重新计算。

| 档位 | 位流 | 字节数 | SHA-256 |
|---|---|---:|---|
| P3 默认 | `build/p3_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p3.default.bit` | 2,226,886 | `7ea9d95aa2847350a3fefe8b37b1dd06d3dc837e1ecb6d2eceeddbeae4a7d7c3` |
| P3 性能 | `build/p3_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p3.perf.bit` | 2,462,258 | `f630de35d5071c86c539deb375756ff6ab2f10d259248ab66ac75351b0002e94` |
| P4 默认 | `build/p4_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p4.default.bit` | 2,325,226 | `4ed85103aeb34febf600135d8a6c9ffcf70e64279900727590177d4eb6f29694` |
| P4 性能 | `build/p4_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p4.perf.bit` | 2,621,990 | `70b060222012bfb5dfd589bf99f823f7b1a91e0db122f226f51c94ffd7882eb3` |
| P5 默认 | `build/p5_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p5.default.bit` | 2,231,130 | `2fa71b7a93cfe36b5f76ebdc7985fee8c5b5ee426f9aca5d3876afd426ae06e3` |
| P5 性能候选 | `build/p5_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.dd719741.p5.perf.bit` | 2,289,422 | `49345be6d0b9fd03b8480e7fd5c0c1a1d644c73a2e993181214959974695e9a1` |

P5 性能候选位流来自 `dd719741` 的严格正时序 DCP；其独立报告已镜像到 `build/p5_vivado_export_20260814/perf/alkaid_{synth,impl}_reports/dd719741/`，DCP、运行清单和内存哈希位于 `matrix_evidence/dd719741/`。板级约束尚未提供时，位流导出只会临时将 `NSTD-1` 与 `UCIO-1` 降为 Warning；该做法不会写回工程，也不替代实际板卡管脚约束。

## 5. CoreMark：统一 100 MHz 仿真与 `Iterations/MHz`

CoreMark 不再按 P3/P4/P5 的 FPGA 导出频率直接横向比较。硬件导出仍使用各自的 50/100/150 MHz 并保持 BSP 同步；**性能仿真统一使用 100 MHz**，即 `PIPELINE_TARGET_CLK_MHZ=100` 与 BSP 的 `SYSTEM_CLOCK=100000000UL` 同时生效。报告保留 CoreMark 的原始 `Total ticks`、`Total time (secs)`、`Iterations/Sec` 输出，并按用户指定口径给出：

`Iterations/MHz = CoreMark 原始 Iterations/Sec ÷ 100`

下表的数值直接来自本轮 CoreMark 输出，不以 ticks 另行换算。六项均为单次迭代，运行时间小于 10 秒，因此不是官方 10 秒 CoreMark 分数；它们只作为固定 100 MHz、同一运行器下的性能回归基线。性能档的原始输出在四项 CRC 和 `Program finished` 均出现后保存；当前 testbench 对性能档结束循环没有触发 `$finish`，因此该三项由外部停止仿真，不能标记为自动 `$finish`。

| 档位 | 仿真时钟 | Total ticks | CoreMark 时间（s） | 原始 Iterations/Sec | Iterations/MHz | 分支预测准确率 | CRC 与收尾 |
|---|---:|---:|---:|---:|---:|---:|---|
| P3 默认 | 100 MHz | 287139 | 0.002869 | 348.461195 | 3.48461195 | 92.3977% | `e714/1fd7/8e3a/e714`、`Program finished`、`$finish` |
| P3 性能 | 100 MHz | 231023 | 0.002309 | 433.065410 | 4.33065410 | 92.5179% | `e714/1fd7/8e3a/e714`、`Program finished`、外部停止（结果已完整输出） |
| P4 默认 | 100 MHz | 297080 | 0.002969 | 336.745689 | 3.36745689 | 92.3977% | `e714/1fd7/8e3a/e714`、`Program finished`、`$finish` |
| P4 性能 | 100 MHz | 239743 | 0.002396 | 417.334401 | 4.17334401 | 92.5200% | `e714/1fd7/8e3a/e714`、`Program finished`、外部停止（结果已完整输出） |
| P5 默认 | 100 MHz | 300948 | 0.003008 | 332.446808 | 3.32446808 | 92.3028% | `e714/1fd7/8e3a/e714`、`Program finished`、`$finish` |
| P5 性能 | 100 MHz | 243451 | 0.002432 | 411.184210 | 4.11184210 | 92.5284% | `e714/1fd7/8e3a/e714`、`Program finished`、外部停止（结果已完整输出） |

本轮六档使用当前工作树提交 `d0ee3fc6`、`XLEN=32`、`ENABLE_C=0`、`ENABLE_A=0`、ICache/DCache 关闭；默认档关闭 `Zba/Zbb/Zbs/Zbc`、非对齐访问、LSU L0 Cache、CSR 读预译码和增强 BPU，性能档开启这些对应功能（LSU L0 Cache 为 `64/1`）。六档的 BSP 和仿真时钟均显式设置为 `SYSTEM_CLOCK=100000000UL` 与 `PIPELINE_TARGET_CLK_MHZ=100`。历史提交 `6822c3e7` 中曾保留六档 CoreMark/IPC 表，本轮已从该历史记录恢复矩阵范围，并用当前 RTL 的原始输出重建统一 100 MHz 表。

原始日志分别位于 `build/coremark_matrix/d0ee3fc6_100m/p3_default/coremark_raw_full.log`、`p3_perf/coremark_raw_full.log`、`p4_default/coremark_raw_full.log`、`p4_perf/coremark_raw_full.log`、`p5_default/coremark_raw_full.log` 和 `p5_perf/coremark_raw_full.log`；分支准确率补采日志为各目录的 `coremark_branch_stats.log`，对应构建日志为同目录的 `coremark_make.log`。旧 `87f14c38` 的 50/100/150 MHz CoreMark 行仍只作历史追溯，不作为新的横向比较数据。

## 6. P5 性能模式 Cache CoreMark 矩阵

本节测试 Cache 对 CoreMark 的影响。所有行使用同一套 P5 性能参数、同一份 CoreMark 程序和 100 MHz 仿真时钟：`XLEN=32`、五级流水、`Zba/Zbb/Zbs/Zbc=1`、非对齐访问开启、LSU L0 Cache 为 `64/1`、CSR 读预译码开启、增强分支预测和 TAGE 开启。ICache 的总行数为 2048，DCache 的总行数为 1024，读 outstanding FIFO 深度均为 2，预取关闭。

### 6.0 配置定义

`C0` 至 `C8` 仅表示本节的测试编号，不是 RTL 参数。每条 Cache line 为 4 B，`2048 / 1` 表示总共 2048 行、一路相联，即 8 KiB；`1024 / 2` 表示总共 1024 行、两路相联，即 4 KiB。`M0` 和 `M1` 的 `0` 表示对应 `AXI_PINGPONG_STAGES=0`，`1` 表示 `AXI_PINGPONG_STAGES=1`。一级配置使该接口的请求和响应各经过一级乒乓缓冲。

| 编号 | ICache | DCache | M0 | M1 | 对照目的 |
| --- | --- | --- | ---: | ---: | --- |
| C0 | 关闭 | 关闭 | 0 | 0 | 无 Cache、无 pingpong 基线 |
| C1 | 关闭 | 关闭 | 1 | 0 | 单独检查 M0 pingpong 的周期影响 |
| C2 | 2048 行、一路、8 KiB | 关闭 | 1 | 0 | 单独检查 ICache 的周期影响 |
| C3 | 关闭 | 1024 行、两路、4 KiB | 0 | 1 | 单独检查 DCache 的周期影响 |
| C4 | 2048 行、一路、8 KiB | 1024 行、一路、4 KiB | 1 | 1 | DCache 一路与两路的对照行 |
| C5 | 2048 行、一路、8 KiB | 1024 行、两路、4 KiB | 1 | 1 | 推荐 Cache 配置 |
| C6 | 2048 行、两路、8 KiB | 1024 行、两路、4 KiB | 1 | 1 | ICache 一路与两路的对照行 |
| C7 | 关闭 | 关闭 | 1 | 1 | 单独检查无 Cache 时 M1 一级乒乓缓冲 |
| C8 | 2048 行、一路、8 KiB | 关闭 | 1 | 1 | 单独检查 ICache 与 M1 一级乒乓缓冲 |

本节的 C0 无 Cache 行是计算相对 ticks 的基线，其 `411.184210 Iterations/Sec` 与第 5 节的 P5 性能 CoreMark 行一致。每个 CoreMark 行均为 2K performance run、单次迭代，运行时间小于 10 秒，只用于固定条件下的性能比较，不是官方 10 秒分数。

标准 CoreMark 输出结束后，testbench 没有自行调用 `$finish`，因此使用 15 秒主机超时结束进程。表中标记为“CRC 一致”的行均已在超时前输出完整 CoreMark 结果和四项预期 CRC；退出码 `124` 在这些行中只表示外部结束动作，不表示程序错误。

| 编号 | ICache | DCache | M0/M1 pingpong | Total ticks | Iterations/Sec | 相对无 Cache ticks | CRC | 结果 |
| --- | --- | --- | --- | ---: | ---: | ---: | --- | --- |
| C0 | 关闭 | 关闭 | `0 / 0` | 243451 | 411.184210 | 基线 | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C1 | 关闭 | 关闭 | `1 / 0` | 243451 | 411.184210 | `+0`，`0.000000%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C2 | `2048 / 1` | 关闭 | `1 / 0` | 244434 | 409.460167 | `+983`，`0.403777%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C3 | 关闭 | `1024 / 2` | `0 / 1` | 255661 | 391.407815 | `+12210`，`5.015383%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C4 | `2048 / 1` | `1024 / 1` | `1 / 1` | 257287 | 388.681592 | `+13836`，`5.683279%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C5 | `2048 / 1` | `1024 / 2` | `1 / 1` | 256496 | 390.234765 | `+13045`，`5.358368%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C6 | `2048 / 2` | `1024 / 2` | `1 / 1` | 256359 | 390.234765 | `+12908`，`5.302094%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C7 | 关闭 | 关闭 | `1 / 1` | 349631 | 286.172161 | `+106180`，`43.614526%` | `e714/1fd7/8e3a/e714` | CRC 一致 |
| C8 | `2048 / 1` | 关闭 | `1 / 1` | 281851 | 355.113636 | `+38400`，`15.773195%` | `e714/1fd7/8e3a/e714` | CRC 一致 |

表中的 Cache 形式为“总缓存行数 / 相联路数”。因此 C5 和 C6 的 ICache 数据容量都为 8 KiB，C4、C5、C6 的 DCache 数据容量都为 4 KiB。

### 6.1 结果分析

- C0 与 C1 的 ticks 相同，说明 M0 一级直通 pingpong 本身没有引入可见的 CoreMark 周期。
- C2 相比 C1 增加 983 ticks。只有 ICache 时，一周期 BRAM 命中和未命中处理仍有小幅周期代价。
- C7 的复核结果为 349631 ticks、286.172161 Iterations/Sec，相比 C0 增加 106180 ticks。无 Cache 时，M1 一级乒乓缓冲仍显著增加 DTCM 读写周期。
- C8 的复核结果为 281851 ticks、355.113636 Iterations/Sec，相比 C0 增加 38400 ticks。ICache 消除了部分取指等待，但 M1 一级乒乓缓冲的周期代价仍然存在。
- C3 相比 C0 增加 12210 ticks。DCache 的读写控制和 M1 R 缓冲是此项的主要周期来源。
- C5 相比 C4 少 791 ticks。DCache 从一路改为两路后，CoreMark 的数据地址冲突减少，因此两路是推荐配置。
- C6 相比 C5 少 137 ticks。ICache 从一路改为两路后，CoreMark 输出的 `Iterations/Sec` 因微秒级计时显示而相同，但原始 ticks 仍显示小幅改善。考虑 ICache 两路配置的 LUT 面积，推荐值仍为 C5 的一路 ICache。
- C5 相对 C0 的性能下降为 5.358368%，即 20.949445 Iterations/Sec。该组合达到 390+，但超出分数相对无 Cache 的下降不超过 20 分门槛 0.949445 分。

### 6.2 C7/C8 运行状态

C7 与 C8 均在主工作树 `dev` 上完成 CoreMark 复核。两项输出均包含 `Program finished` 和四项预期 CRC：`e714/1fd7/8e3a/e714`。

### 6.3 复现信息

复核使用主工作树 `dev`。每行均先以 `TEST_PLUSARGS=+coremark_finish_on_pc` 执行 `make coremark` 完成编译与计时边界检查，再直接运行 `alkaid_exec_verilator/Vtb_top +itcm_init=<...>/coremark_tmp/main` 获取标准 CoreMark 输出。C0、C7、C8 的临时构建目录在提取结果后删除。

| 编号 | 构建目录名称 |
| --- | --- |
| C0 | `C0` |
| C1 | `C1` |
| C2 | `C2` |
| C3 | `C3` |
| C4 | `C4` |
| C5 | `C5` |
| C6 | `C6` |
| C7 | `C7` |
| C8 | `C8` |

## 7. 最终矩阵的验收与待办

统一的最终报告仍必须在同一个冻结提交、六个独立工程根下重跑，工程之间不得复用 XPR、IP cache、DCP、报告目录或位流。每档都必须提供：

1. 实例 XCI、时钟 XDC、BSP 编译命令和 Nano 内存哈希链；
2. OOC、完整 wrapper 综合、post-route 实现报告，以及 `u_core` 面积；
3. 只有实现时序通过后生成的命名位流和 SHA-256；
4. 固定 100 MHz、同一运行器和同一结束契约下的 CoreMark CRC、原始 ticks/时间/Iterations/Sec，以及 `Iterations/MHz`；
5. P5 性能的专门门槛：常规综合 `WNS >= -0.300 ns`，实现 `WNS > 0`、`TNS=0`、`WHS >= 0`，且 CoreMark 不下降。`dd719741` 已同时满足四项要求并生成候选位流。

当前工作顺序仍是：冻结并整合 `dd719741` 的 P5 性能工件到最终源码提交；随后在同一干净冻结提交上重跑六档 Vivado 综合/实现，并将本节 CoreMark 结果重新绑定到该提交，形成最终发布版。

## 8. 证据位置

- 五档归档综合/实现报告：`build/p{3,4,5}_vivado_export_20260814/{default,perf}/alkaid_{synth,impl}_reports/87f14c38/`。
- 五档归档位流：各导出根下的 `bitstreams/*.87f14c38.*.bit`。
- 旧频率的归档 CoreMark 日志：`build/coremark_matrix/final_87f14c38/<profile>/coremark.log`（保留追溯，不用于新的横向比较）。
- P5 统一 100 MHz 原始日志：`/tmp/alkaid_p5_coremark_100m.fmiyt9/build/p5_{default,perf}_100m/coremark_raw_full.log`。
- P5 性能候选的 100 MHz 回归：`build/p5_vivado_export_20260814/perf/matrix_evidence/dd719741/coremark_100m.log`；原始隔离日志位于 `/tmp/alkaid_low6_coremark_100m_dd719741_20260816/build/p5_perf_100m_dd719741_r2/coremark_raw_full.log`。
- P5 性能候选的 Vivado 报告：`build/p5_vivado_export_20260814/perf/alkaid_{synth,impl}_reports/dd719741/`；最终 DCP、候选专用 `ip_soc/` 源码快照、manifest、四态/elaboration 日志、内存文件与流程记录位于 `build/p5_vivado_export_20260814/perf/matrix_evidence/dd719741/`。通用的 `perf/ip_soc/` 是历史工程，不属于本候选证据。原始隔离工程根为 `/tmp/alkaid_wbfifo_low6_scalar/build/p5_perf_wbfifo_low6_scalar_dd719741/`。
- P5 性能候选位流：`build/p5_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.dd719741.p5.perf.bit`。
- `42b60c18` 历史候选报告与位流继续保留，仅作为综合未达门槛的对照。
- P5 性能历史失败尝试：`build/p5_vivado_export_20260814/perf/alkaid_{synth,impl}_reports/f35fa33b/`。
- 已拒绝未提交快照的 P5 性能综合摘要：`/tmp/alkaid_p5_perf_retry_current_4c568e2f/build/p5_perf_current_dirty/alkaid_synth_reports/4c568e2f_dirty_06e3bfb5_1t/`；该目录没有可验收的实现报告或位流。
- 隔离回滚诊断工程：`/tmp/alkaid_p5_perf_4993_baseline/build/p5_perf_150m_historical_1t/`；其结果在闭合前不属于最终交付。
