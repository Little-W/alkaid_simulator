# Alkaid 自研 OoO 双发射架构当前设计

更新时间：2026-06-30

本文档记录 Alkaid core 当前的自研乱序双发射架构快照。重点说明已经落地的 RTL 结构、已验证性能点、当前瓶颈、时序风险，以及后续继续向 `4.5 CoreMark/MHz` 目标推进时应优先处理的方向。

当前快照不是外部 CPU 源码的直接导入，而是在 Alkaid 现有 SystemVerilog 工程内完成的架构升级：前端预测、分支上下文学习、双发射 dispatch、ROB/IQ/LQ/SQ 后端、提交顺序控制和 LSU 保守性都已经进入新的 OoO 组织方式。

## 1. 已验证快照

最新完成 CoreMark 验证的配置如下：

| 项目 | 当前值 |
| --- | ---: |
| ISA | RV32IM，构建包含 Zicsr |
| Fetch 宽度 | 2 条 RV32 指令 |
| Fetch beat | 64 bit |
| Commit-id 宽度 | 7 bit |
| Commit-id scoreboard 槽数 | 128 |
| ROB 深度 | 128 |
| 物理/重命名寄存器项 | 128 |
| Issue Queue 深度 | 64 |
| Completion Queue 深度 | 64 |
| Load Queue 深度 | 64 |
| Store Queue 深度 | 64 |
| 分支 checkpoint 深度 | 32 |
| Commit 宽度 | 最多 2 条/周期 |
| 整数 ALU | 2 个 |
| LSU | 1 个 |
| MUL/DIV | 各 1 个 |

验证命令：

```text
make coremark DUMPWAVE=0
```

关键结果：

```text
crclist       : 0xe714
crcmatrix     : 0x1fd7
crcstate      : 0x8e3a
crcfinal      : 0xe714
Total ticks   : 234469
Iterations/Sec: 426.912568
Program cycles: 287028
Program insts : 220206
IPC           : 0.7672
ITERATIONS_PER_SEC_AT_100MHZ=348.3981
```

本工程使用 `ITERATIONS=1` 做快速架构回归，因此 CoreMark 程序会打印“未运行 10 秒”的官方有效性提示。对当前 RTL 迭代而言，CRC 一致性是本轮短跑验证的正确性依据。

按 100 MHz 估算：

```text
当前结果：348.398 CoreMark @ 100 MHz，约 3.48 CoreMark/MHz
阶段目标：450 CoreMark @ 100 MHz，约 4.5 CoreMark/MHz
```

当前结果约为目标性能的 77%。这说明宽窗口乱序骨架已经生效，但距离目标仍有明显差距，后续需要继续处理依赖跟踪、load-use、分支预测和时序路径。

## 2. 顶层结构

当前实现是一个 OoO-lite 双 dispatch / 双 issue 的 RV32IM core：

```text
IFU / SBPU
  64-bit fetch，双指令 lane，BTB/BHT/历史信息/RAS
      |
IDU / IFU Pipe
  双路译码，预测元数据，lane1 sideband
      |
Dispatch / HDU / WBU 分配
  commit-id 分配，依赖 scoreboard，双发射 pair check
      |
OoO Dispatch Datapath
  ROB，IQ，LQ，SQ，物理映射，分支 checkpoint，issue select
      |
EXU
  ALU0，ALU1，分支解析，LSU，MUL，DIV，CSR
      |
WBU
  双完成仲裁，latest-write 过滤
      |
ROB Commit
  顺序退休，store drain，分支恢复和 flush
```

外围 SoC、AXI/SRAM 接口和 Verilator testbench 保持 Alkaid 原有工程形态。架构升级集中在 core 内部前端、dispatch、execute、writeback 和 branch-context 路径。

## 3. 前端与分支预测

相关 RTL：

- `ifu.sv`
- `ifu_pipe.sv`
- `sbpu.sv`
- `branch_context.sv`
- `exu_bru.sv`

当前前端能力：

- 64-bit fetch beat 支持每周期最多取两条 RV32 指令。
- lane0/lane1 的预测信息随 IFU pipe 一起传递。
- 自研紧凑分支预测器：
  - 512 set、2-way BTB。
  - 4096 项 2-bit BHT。
  - 已验证快照使用 12-bit speculative fetch history。
  - RAS 深度为 16。
- JAL 在无 BTB 命中时可通过静态立即数目标预测。
- JALR return 可通过 RAS 路径预测。
- 分支最终上下文按 ROB id 记录，并在 commit 顺序上学习。
- redirect 后使用分支历史元数据修复 fetch history。

这套前端的设计目标是把“预测”和“学习”解耦：fetch 端尽早给出方向和目标，execute 端写入最终分支上下文，commit 顺序学习保证训练顺序与程序顺序一致。

当前前端瓶颈：

```text
TIMED_BRANCH_METRIC: total=49448 cond=43127 pred=27167 rollback=1364
```

timed 区间仍有 1364 次 rollback。分支预测仍然是后续最重要的性能杠杆之一。

已停止实验：

- 24-bit fetch history 曾作为候选方向启动过一次实验。
- 用户要求暂停性能优化后，该实验已中断并未进入验证快照。
- 当前提交应保留最近通过 CoreMark 的 12-bit history 状态。

## 4. Dispatch、Scoreboard、ROB 与 Issue Queue

相关 RTL：

- `dispatch.sv`
- `ooo_dispatch_dp.sv`
- `hdu.sv`
- `dispatch_rs.sv`
- `dispatch_pipe.sv`
- `wbu.sv`

当前后端能力：

- 双 dispatch，包含 uop0/uop1 pair check。
- 128-entry ROB。
- 64-entry unified issue queue。
- 64-entry load queue。
- 64-entry store queue。
- 32-entry branch checkpoint。
- `COMMIT_ID_WIDTH=7`，对应 128 个 commit-id scoreboard 槽。
- WBU 支持双完成/双 commit-id 输出。
- OoO dispatch datapath 内部维护物理映射和 checkpoint 状态。
- ROB 顺序 commit，最多每周期退休两条。
- Store 通过 ROB 顺序授权后 drain。

关键行为：

- lane1 只有在资源、依赖、分支/store 顺序都安全时才会进入后端。
- 资源允许时，后端可以每周期 issue 两条 uop。
- 当前仍保留 legacy commit-id scoreboard 参与 RAW/WAW 跟踪。这个设计有利于在现有 Alkaid RTL 内稳妥迁移，但 128 槽宽度会带来扫描和 fanout 压力。

128-entry 重窗口实验结果：

```text
96/96/SQ48 已验证结果：348.1943 @ 100 MHz
128/128/SQ64 当前结果：348.3981 @ 100 MHz
full_rob 从约 1521 降到 906
```

结论：

- 更大的 ROB/物理寄存器/SQ 配置功能正确。
- ROB-full 压力确实下降。
- 性能提升很小，说明当前瓶颈不只是窗口容量。
- 后续收益需要来自依赖跟踪、load replay/disambiguation、分支预测和 issue 质量。

## 5. Execute 与 Writeback

相关 RTL：

- `exu.sv`
- `exu_alu.sv`
- `exu_bru.sv`
- `exu_lsu.sv`
- `exu_mul.sv`
- `exu_div.sv`
- `exu_csr_unit.sv`
- `wbu.sv`

当前执行结构：

- ALU0 和 ALU1 可执行整数操作。
- 分支解析路径携带预测更新元数据。
- LSU 仍是单实例。
- MUL/DIV 仍是单实例。
- CSR 保持有序且保守。
- WBU 对 ALU/LSU/MUL/DIV/CSR 等结果源进行仲裁。
- latest-write 过滤阻止过期写回污染架构寄存器状态。

timed 区间 pair 相关数据：

```text
TIMED_LANE1_PAIR:
  opp=122136 accept=116706 opp_alu=68043 opp_mem=28053 opp_mul=4500

TIMED_LANE1_PAIR_REJECT:
  lane0_nonalu=4442 raw=808 dep_lane0=180
```

当前 lane1 接受率已经不低。继续复制 LSU/MUL 不是最优先事项；更值得处理的是 load-use 链条、分支恢复和依赖跟踪。

## 6. LSU、Load Queue、Store Queue 与 Cache 策略

相关 RTL：

- `ooo_dispatch_dp.sv`
- `exu_lsu.sv`

当前 LSU 策略：

- Load/store 分别分配 LQ/SQ 资源。
- Store 只有在 ROB commit 授权后 drain。
- Load issue 时检查更老 store hazard。
- 已移除原先的全局 `store_pending_q` load 阻塞条件。
- Load 不再因为任意 pending store 而全局停顿，只在存在真实 older-store hazard 时等待。
- LSU 内部仍通过 `read_after_write_clear` 维护 AXI read-after-write 顺序。
- 当前已验证设计不启用 LSU hot cache。

移除全局 store-pending load 阻塞的验证收益：

```text
移除前：ITERATIONS_PER_SEC_AT_100MHZ=347.5613
移除后：ITERATIONS_PER_SEC_AT_100MHZ=348.1943
```

收益不大，但方向正确：访存顺序应尽量依赖 LQ/SQ 的真实 hazard 判断，而不是全局阻塞所有 load。

当前 load-use 瓶颈：

```text
TIMED_LOAD_RAW:
  q_alu=421 q_mem=5863 q_bjp=3845
  lsu_byp_alu=1240 lsu_byp_bjp=3364 lsu_byp_store=14

TIMED_LSU_DETAIL:
  block_store=0 lat1=54679 hot_hit=0
```

大多数 timed load 是 1-cycle response，但依赖 load 结果的消费者仍然大量停顿。下一阶段需要更主动的 load wakeup、load replay 或 reschedule 机制。

## 7. 时序风险

当前架构比早期 OoO-lite 目标更重，后续做 Vivado 100 MHz WNS 收敛时应重点关注：

- `COMMIT_ID_WIDTH=7` 将 scoreboard、WBU slot、flush mask、AGU forward mask 和依赖扫描扩展到 128 项。
- HDU RAW/WAW 匹配仍是宽寄存器地址扫描。
- WBU latest-write 过滤仍需要扫描 slot table。
- branch flush mask 宽度为 128 bit。
- ROB/IQ/LQ/SQ 阵列都比 96-entry 快照更大。

优先 retime 或拆分的路径：

1. HDU RAW/WAW 匹配和 latest producer selection。
2. WBU latest-write filtering。
3. Dispatch/branch recovery 的 flush-mask fanout。
4. Issue queue ready/select 与 older-store hazard 生成。
5. IFU predictor lookup 和 lane1 prediction metadata fanout。

128-entry 版本适合作为“重窗口自研乱序快照”，但最终 FPGA 时序收敛版本未必必须保持这个窗口。后续应在依赖跟踪优化后重新比较 96 和 128 两档。

## 8. 与目标架构的差距

当前 Alkaid 已经具备双发射乱序后端的主体结构，但还有多个设计点需要继续自研完善：

| 设计点 | 当前状态 | 后续状态 |
| --- | --- | --- |
| 物理寄存器依赖存储 | 仍由 legacy commit-id scoreboard 参与 RAW/WAW | 需要拆成更窄的物理依赖表 |
| ROB 完成位存储 | 已有 ROB/IQ 状态，但 RAM 化/分块还不充分 | 需要时序驱动重构 |
| Issue Queue | 64-entry IQ 已接入 | 可继续优化 event/wakeup/select |
| Load replay/hazard prediction | LQ/SQ 已有，缺少完整 replay 机制 | 需要新增 |
| Data cache 路径 | 当前未启用 dedicated DCache | 需要根据系统内存模型评估 |
| Fetch history | 已验证 12-bit | 24-bit 可作为后续独立实验 |
| Flush 与 checkpoint | 已有 32-entry checkpoint | 需要进一步降低 fanout |

## 9. 后续里程碑

性能优化暂停在此快照。恢复时建议按收益优先级推进：

1. 将 legacy RAW/WAW 宽扫描替换为物理寄存器依赖表：`physical register -> producing ROB id / busy bit`。
2. 为 load-use 链条加入 load replay 或 reschedule 支持。
3. 从干净工作区重新验证 24-bit GHR，只在 rollback 明显下降时保留。
4. 评估小型 DCache 或 SRAM-hit speculation，而不是恢复旧的 hot-cache 实验。
5. 在依赖存储收窄后重新比较 96-entry 和 128-entry 窗口。
6. 在新增宽 CAM 或大 fanout 结构之前跑 Vivado timing。

## 10. 提交分类建议

本快照建议分成三类提交：

1. 后端与执行 RTL：
   - 窗口参数。
   - dispatch/ROB/IQ/LQ/SQ datapath。
   - HDU/WBU 支持。
   - EXU/LSU 集成。

2. 前端与分支预测 RTL：
   - IFU lane metadata。
   - SBPU predictor。
   - branch context learn path。
   - branch resolve metadata。

3. 文档：
   - 当前中文架构快照。
   - 迭代日志中的最新验证记录。

临时源码 checkout、Vivado 日志、VCD、JVM crash log、cache debug scratch 文件不应进入提交。
