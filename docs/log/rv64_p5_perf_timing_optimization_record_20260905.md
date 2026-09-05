# RV64 五级性能模式时序优化记录（2026-09-05）

## 1. 记录范围

本记录覆盖 RV64、五级流水线性能模式在 `xc7a200tfbg484-3` 上的一次全 SoC 综合优化。优化对象为 LSU L0 Cache 写请求的目录项取消信息。目标是在不改变实际写入、填充和失效时序的前提下，缩短 AXI 写地址握手参与的控制路径。

以下数据属于同一候选 RTL 快照：基线提交为 `89357b1a1cde8753f3f71bc2b41a66cb7a0961f3`，候选源码哈希为 `e8edd18699611f7218aca63ed9a00c27f191e9aacfa4db4d13177fcbb74f3f3d`，相对基线的源码差异哈希为 `f668aa29d7fe66339b8e1ba81ea805f0c5ea0dfcab53253a2aaef1a453407850`。候选尚未在本记录生成时提交；提交后应以提交号替代这两个哈希作为后续复测索引。

模块级 Cache 快速综合和历史基准提交的数据仅用于局部分析或趋势比较，未与本候选的全 SoC 综合、仿真性能合并为同一版本结果。

## 2. 配置

| 项目 | 设置 |
| --- | --- |
| FPGA 与速度等级 | `xc7a200tfbg484-3` |
| 核心 | RV64，五级流水线，性能模式，单 hart |
| 主时钟 | 120 MHz，周期 8.333 ns |
| 指令扩展 | `Zba=1`、`Zbb=1`、`Zbs=1`、`Zbc=1`、`C=0`、`A=0`、非对齐访问开启 |
| LSU L0 Cache | 64 项、1 way，CSR 读预译码开启 |
| AXI 乒乓缓存 | master 侧 1 级、slave 侧 1 级 |
| ICache | 2048 项、2 way、4 个未完成请求、预取关闭 |
| DCache | 4096 项、2 way、4 个未完成请求、预取开启 |
| DTCM | `DTCM_REGISTER_RDATA=0` |
| 分支预测 | Enhanced BPU + TAGE；TAGE 为 4 表 × 128 项，tag 为 7 bit，history 为 4/8/12/16；BTB 为 128，BHT 为 256，GHR 为 2 |
| 外设 | UART0、GPIO0 |
| NPU AXI 接口 | 本次全 SoC 综合关闭；NPU 开启配置需要单独复测 |
| 综合策略 | `Flow_AreaOptimized_high` + `AreaOptimized_high` |

## 3. RTL 修改

原实现仅在 AXI 写地址实际握手完成后，才将本次 store 的 LSU L0 Cache 索引送到 dispatch。这个索引随后参与流水线中既有的命中冲突检查，因此地址比较、`AWVALID`、`AWREADY` 与 dispatch 的控制寄存器使能处于同一条较长的数据路径上。

修改新增一组只读的“待写目录项取消”通知：当写请求已有效、地址允许、请求可缓存且不是原子访问时，LSU 按已得到的地址和 beat 提前给出有效位与窄索引。dispatch 使用该通知仅撤销可能过期的 LSU L0 Cache 命中信息。实际 Cache 数据、tag、有效位和既有 store 完成事件仍只由 `write_addr_fire` 更新。

因此，提前通知不会产生写请求，也不会提前修改 Cache 阵列；它只使 dispatch 在写地址握手前停止使用可能被本次 store 覆盖的命中结果。多项配置仍沿用原有流水线索引比较方式，避免把当前 pipe 索引替换为不稳定的全局索引。

## 4. 结果

### 4.1 全 SoC 综合

| 指标 | 值 |
| --- | ---: |
| Setup WNS | `+0.224 ns` |
| Setup TNS | `0.000 ns` |
| Setup 违例端点 | `0` |
| Hold WHS | `+0.029 ns` |
| Hold 违例端点 | `0` |
| `u_core` Slice LUT | `13893` |
| `u_core` LUT as Logic | `12585` |

报告目录：`build/vivado_rv64_p5_perf120_splitcompare/alkaid_synth_reports/store_preflight_89357b/`。关键报告为 `timing_summary.rpt`、`timing_paths_max_2000_dedup.rpt` 和 `u_core_util.rpt`。

同一配置的较早提交 `49ee2be0` 全 SoC 综合 WNS 为 `-0.207 ns`。两次结果来自不同源码快照，该数值只用于说明此次候选相对该历史快照改善了 `0.431 ns`，不作为面积或性能的同版本对照。

修改前位于 LSU 写地址、地址比较和 dispatch 控制之间的路径在本候选中降至 `+0.672 ns`。当前最差路径转为 DCache 响应 FIFO 的 ready 寄存器至 dispatch HDU 依赖寄存器使能，WNS 为 `+0.224 ns`，表明本次对象已不再是全芯片最差路径。

### 4.2 CoreMark 回归

CoreMark 使用 100 MHz 统一仿真时钟，按 `Iterations/Sec ÷ 100` 计算 `Iterations/MHz`。测试自然结束，进程返回码为 0；该测试为单迭代仿真回归，不作为官方 CoreMark 认证结果。

| 指标 | 值 |
| --- | ---: |
| `Iterations/Sec` | `317.839707` |
| `Iterations/MHz` | `3.17839707` |
| 总 tick | `314855` |
| 分支预测准确率 | `91.8729%` |
| DCache 需求读命中率 | `98.47870182555780933062880325%`（`16507/16762`） |
| CRC | `e714/1fd7/8e3a/e714` |
| 相对冻结基线分数变化 | `0.000000` |

结果文件：`build/coremark_rv64_cache_gate/89357b1a_20260905T104122Z/result.json`；原始输出：`coremark_raw_full.log`。结果状态为 `PASS_SIMULATION_REGRESSION`。

### 4.3 模块级快速综合

`axi_lite_rw_cache` 在相同 FPGA、120 MHz 和 RV64 64 bit AXI 数据宽度下进行虚拟 I/O 综合，得到 WNS `+1.853 ns`、1418 FF、2342 LUT（其中 1152 为 LUTRAM）和 8 个 RAMB36。该结果只检查 Cache 模块内部的结构与时序余量，不能替代全 SoC 时序结果。

报告目录：`build/vivado_cache_rv64_quick/baseline_89357b1/`。

### 4.4 OOC 核心综合

候选 RTL 的 OOC 核心综合 WNS 为 `+0.384 ns`、WHS 为 `+0.153 ns`，setup 与 hold 违例端点均为 0。该实验未包含完整 SoC 布局布线、时钟向导和外设连接，只用于定位优化方向。

报告目录：`build/vivado_rv64_p5_perf120_splitcompare/alkaid_ooc_reports/store_preflight_89357b/`。

## 5. 功能验证

| 测试 | 结果 | 覆盖内容 |
| --- | --- | --- |
| `module/special/exu_feature`，P5 | PASS | LSU 特性、Cache 和执行单元组合场景 |
| `module/directed/dispatch_hot_cache`，P5 | PASS | store、fill、split store 与流水线命中信息取消 |
| `program/boundary/x0_load_commit_id`，P4/P5 | PASS（`4252`、`5254`） | 丢弃到 x0 的 load、ALU、MUL 完成后，非零目的寄存器复用完成编号 |
| RV64 Cache CoreMark 门禁 | PASS | CRC、分数冻结、分支预测准确率和 DCache 命中率 |

当前 `dev` 工作树未包含 45 项问题回归清单的注册文件、统一执行脚本或 Makefile 目标，因此本次不能将该门禁表述为已通过。恢复该门禁后，应按注册表中的稳定名称执行；数字用例编号会随注册表更新而变化，不能将旧编号直接视作当前 x0 测试。

## 6. 后续工作

1. 将本候选 RTL 与本记录一并提交，提交说明中保留 120 MHz 全 SoC WNS、面积和 CoreMark 数据。
2. 在相同 RTL 提交上开启 RV64 NPU AXI 接口，重新执行全 SoC 综合；该结果不得沿用本记录的 NPU 关闭数据。
3. 恢复并执行 45 项问题回归门禁；其结果应与 NPU 开启测试分别保存。
4. 对 NPU 开启的最终配置执行实现、时序报告和 bitstream 生成。实现 WNS、面积和性能必须取自同一 RTL 提交。
5. 若继续优化，应首先分析 DCache 响应 FIFO 到 dispatch HDU 的当前最差路径，不应重新把写地址握手加入 LSU L0 Cache 取消信息路径。
