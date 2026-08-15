# Vivado A200T P3/P4/P5 矩阵报告（进度版）

> 更新日期：2026-08-15。本文是当前矩阵重建期间的可审计进度版，替换了旧文档中混合的历史实验、过期门槛和失败候选。只有表中明确标为“归档已通过”的工件可以复查；它们来自 `87f14c38`，不是当前 `dev` 的最终验收。P5 性能模式尚未闭合，因此本版不能作为六档最终发布报告。

## 1. 当前结论

- 已有五档完整归档工件：P3 默认/性能、P4 默认/性能、P5 默认；它们均有完整实现报告和命名位流。
- P5 默认档的实现为 `4158 LUT`、`WNS=+0.003 ns`。用户已明确允许该面积，因此该归档档位按实现时序通过记录。
- P5 性能档尚未满足最终门槛。当前目标是：综合 `WNS >= -0.300 ns` 后才能进入正式实现，最终实现必须 `WNS > 0`、`TNS=0`、`WHS >= 0`，并且 CoreMark 不得低于同配置基线。
- 当前 `f35fa33b` 的 P5 性能尝试为综合 `-0.333 ns`、实现 `-0.107 ns`，是负优化，不能引用为通过结果；其生成的位流仅是诊断产物，不是交付物。
- 当前待测候选为 `42b60c18`：它回退了 `f35fa33b` 的负优化，并把 TAGE 训练读地址在原有 metadata 时钟边界按表本地化，以缩短共享地址到多张 LUTRAM 的高扇出路由；没有添加综合属性、配置特例或额外训练周期。增强预测器四态回归和 P5 性能 CoreMark 均通过，下一步是从新的工程根完整实现。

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

## 3. 已验证的归档实现结果

下表所有数值来自完整 wrapper 综合和 post-route 实现报告，而不是仅 OOC 结果。时序列顺序为 `WNS / TNS / WHS / THS`，单位 ns；`u_core` 面积为层次化统计。

| 档位 | 时钟 | 综合时序 | 实现时序 | `u_core` 综合 → 实现 LUT | 实现 FF / DSP | 归档状态 |
|---|---:|---:|---:|---:|---:|---|
| P3 默认 | 50 MHz | `+3.268 / 0 / +0.029 / 0` | `+1.194 / 0 / +0.067 / 0` | `3335 → 3205` | `1677 / 4` | 归档已通过 |
| P3 性能 | 50 MHz | `+2.248 / 0 / +0.035 / 0` | `+0.833 / 0 / +0.075 / 0` | `5927 → 5747` | `2562 / 4` | 归档已通过 |
| P4 默认 | 100 MHz | `-0.178 / -0.487 / +0.029 / 0` | `+0.486 / 0 / +0.071 / 0` | `3685 → 3501` | `2372 / 2` | 归档已通过 |
| P4 性能 | 100 MHz | `-0.272 / -0.272 / +0.029 / 0` | `+0.056 / 0 / +0.087 / 0` | `6938 → 6787` | `3348 / 5` | 归档已通过 |
| P5 默认 | 150 MHz | `-0.444 / -2.151 / +0.029 / 0` | `+0.003 / 0 / +0.073 / 0` | `4215 → 4158` | `2801 / 2` | 归档已通过；4158 LUT 已获许可 |

这些结果使用提交 `87f14c38`。由于当前 `dev` 已包含后续缓存合并和待验证的回滚候选，它们只能用作已知基线，不能代替当前提交的最终矩阵。

### P5 性能模式：当前状态

| 来源 | 综合 WNS / TNS / WHS | 实现 WNS / TNS / WHS | 判定 |
|---|---:|---:|---|
| 旧历史 `78be`，未初始化存储器 | `-0.333 / -24.714 / +0.029` | 最佳 `+0.001 / 0 / +0.067` | 仅供策略参考；不是当前 Nano 导出证据 |
| 可比归档 `4993aaed` | `-0.333 / -24.714 / +0.029` | `-0.004 / -0.006 / +0.074` | 接近闭合，但仍不合格 |
| 当前失败尝试 `f35fa33b` | `-0.333 / -24.714 / +0.029` | `-0.107 / -2.645 / +0.075` | 负优化，拒绝 |
| 隔离回滚复现 | `-0.333 / -24.714 / +0.029` | placement 后中断，无最终报告 | 诊断运行，不作为最终验收 |
| 当前候选 `42b60c18` | 待全新综合 | 待全新实现 | 四态回归与 100 MHz CoreMark 无回退；工程已新建 |

历史上用于闭合 P5 性能实现的后端策略为：`ExploreArea → ExtraNetDelay_high → AggressiveExplore → Explore → AggressiveExplore`。中断的复现已证明单线程 placement 能完整结束并写出 placed checkpoint，但尚未完成后续阶段。下一次完整复现将继续使用独立工程根和该策略；最终提交仍须满足本报告开头给出的综合和实现门槛。

## 4. 已归档位流

以下位流均对应上表的 `87f14c38` 归档结果，哈希已于本次报告更新时重新计算。

| 档位 | 位流 | 字节数 | SHA-256 |
|---|---|---:|---|
| P3 默认 | `build/p3_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p3.default.bit` | 2,226,886 | `7ea9d95aa2847350a3fefe8b37b1dd06d3dc837e1ecb6d2eceeddbeae4a7d7c3` |
| P3 性能 | `build/p3_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p3.perf.bit` | 2,462,258 | `f630de35d5071c86c539deb375756ff6ab2f10d259248ab66ac75351b0002e94` |
| P4 默认 | `build/p4_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p4.default.bit` | 2,325,226 | `4ed85103aeb34febf600135d8a6c9ffcf70e64279900727590177d4eb6f29694` |
| P4 性能 | `build/p4_vivado_export_20260814/perf/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p4.perf.bit` | 2,621,990 | `70b060222012bfb5dfd589bf99f823f7b1a91e0db122f226f51c94ffd7882eb3` |
| P5 默认 | `build/p5_vivado_export_20260814/default/bitstreams/alkaid_soc_t1_wrapper.87f14c38.p5.default.bit` | 2,231,130 | `2fa71b7a93cfe36b5f76ebdc7985fee8c5b5ee426f9aca5d3876afd426ae06e3` |

P5 性能位流在实现 WNS 为正之前不会进入本表。板级约束尚未提供时，位流导出只会临时将 `NSTD-1` 与 `UCIO-1` 降为 Warning；该做法不会写回工程，也不替代实际板卡管脚约束。

## 5. CoreMark：统一 100 MHz 仿真与 `Iterations/MHz`

CoreMark 不再按 P3/P4/P5 的 FPGA 导出频率直接横向比较。硬件导出仍使用各自的 50/100/150 MHz 并保持 BSP 同步；**性能仿真统一使用 100 MHz**，即 `PIPELINE_TARGET_CLK_MHZ=100` 与 BSP 的 `SYSTEM_CLOCK=100000000UL` 同时生效。报告保留 CoreMark 的原始 `Total ticks`、`Total time (secs)`、`Iterations/Sec` 输出，并按用户指定口径给出：

`Iterations/MHz = CoreMark 原始 Iterations/Sec ÷ 100`

下表的数值直接来自 CoreMark 输出，不以 ticks 另行换算。两项均为单次迭代，运行时间小于 10 秒，因此不是官方 10 秒 CoreMark 分数；它们只作为固定 100 MHz、同一运行器下的性能回归基线。

| 档位 | 仿真时钟 | Total ticks | CoreMark 时间（s） | 原始 Iterations/Sec | Iterations/MHz | CRC 与收尾 |
|---|---:|---:|---:|---:|---:|---|
| P5 默认 | 100 MHz | 300948 | 0.003008 | 332.446808 | 3.32446808 | `e714`、`Program finished`、`$finish` |
| P5 性能 | 100 MHz | 243451 | 0.002432 | 411.184210 | 4.11184210 | `e714`、`Program finished`、done-loop sentinel、`$finish` |

P5 性能的 100 MHz 重跑已在当前待测 RTL 候选 `42b60c18` 上复现，结果与回退基线完全一致；因此该候选没有 CoreMark 性能回退。性能档的 `$finish` 来自仅作用于 testbench 的 enhanced-BPU 完成监控：只有计时区间结束后收到精确 self-JAL 更新包，并观察到连续三次事件才结束仿真；它不进入 Vivado 的 RTL/IP/位流输入。

P3/P4 两档以及 P5 默认档仍须在最终冻结提交上按同一 100 MHz 规则重跑。旧 `87f14c38` 的 50/100/150 MHz CoreMark 行不再作为矩阵性能对比数据。

## 6. 最终矩阵的验收与待办

最终报告必须在同一个冻结提交、六个独立工程根下重跑，工程之间不得复用 XPR、IP cache、DCP、报告目录或位流。每档都必须提供：

1. 实例 XCI、时钟 XDC、BSP 编译命令和 Nano 内存哈希链；
2. OOC、完整 wrapper 综合、post-route 实现报告，以及 `u_core` 面积；
3. 只有实现时序通过后生成的命名位流和 SHA-256；
4. 固定 100 MHz、同一运行器和同一结束契约下的 CoreMark CRC、原始 ticks/时间/Iterations/Sec，以及 `Iterations/MHz`；
5. P5 性能的专门门槛：综合 `WNS >= -0.300 ns`，实现 `WNS > 0`、`TNS=0`、`WHS >= 0`，且 CoreMark 不下降。

当前工作顺序是：先完成 P5 性能候选 `42b60c18` 的全新综合/实现并冻结提交；随后重跑 P5 默认、P4 性能/默认、P3 性能/默认，最后以最终六档证据更新本报告为发布版。

## 7. 证据位置

- 五档归档综合/实现报告：`build/p{3,4,5}_vivado_export_20260814/{default,perf}/alkaid_{synth,impl}_reports/87f14c38/`。
- 五档归档位流：各导出根下的 `bitstreams/*.87f14c38.*.bit`。
- 旧频率的归档 CoreMark 日志：`build/coremark_matrix/final_87f14c38/<profile>/coremark.log`（保留追溯，不用于新的横向比较）。
- P5 统一 100 MHz 原始日志：`/tmp/alkaid_p5_coremark_100m.fmiyt9/build/p5_{default,perf}_100m/coremark_raw_full.log`。
- P5 性能候选的 100 MHz 回归：`/tmp/alkaid_p5_candidate_coremark.HUGjbx/repo/build/p5_perf_100m_candidate/coremark.make.log`；候选 RTL 为 `42b60c18`，testbench 完成机制追加为 `184cd891`。
- P5 性能当前失败尝试：`build/p5_vivado_export_20260814/perf/alkaid_{synth,impl}_reports/f35fa33b/`。
- 隔离回滚诊断工程：`/tmp/alkaid_p5_perf_4993_baseline/build/p5_perf_150m_historical_1t/`；其结果在闭合前不属于最终交付。
