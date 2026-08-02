# Alkaid P3/P4 参数化流水线设计报告

## 1. 文档范围

本文说明 `PIPELINE_STAGES=3`（P3）和 `PIPELINE_STAGES=4`（P4）的主流水线划分、参数化实现、冒险控制、冲刷/异常处理及当前 FPGA 验证状态。

本文所称“流水级”只统计主指令通路上的架构级寄存边界。以下结构不单独计作流水级：

- 空时可直通的指令保留栈（IRS）；
- WBU 的 skid/FIFO；
- MUL、DIV、LSU 内部多周期状态机；
- AXI 请求/响应 FIFO；
- 分支预测表或热点缓存的内部寄存器。

这些结构负责解耦或保存未完成事务，但不会让一条普通 ALU 指令固定多经过一个主流水级。

## 2. 设计目标与配置入口

| 配置 | 目标主流水线 | 目标频率 | `u_core` LUT 上限 | 默认 CoreMark 要求 |
|---|---|---:|---:|---:|
| P3 | IF / EX / WB | 100 MHz | 3000 | 不低于 P5，且高于 P4 |
| P4 | IF / ID-Dispatch / EX / WB | 150 MHz | 3500 | 不低于 P5 |

公开配置入口只有 `PIPELINE_STAGES`。合法值为 3、4、5、6，默认值为 5。配置沿以下路径传递：

```text
make.conf / Makefile / Vivado IP 参数
                  │
                  ▼
          alkaid_soc_top
                  │
                  ▼
             core_top
                  │
      ┌───────────┼────────────┐
      ▼           ▼            ▼
     IFU         IDU       Dispatch/HDU
      │                        │
      └───────────┬────────────┘
                  ▼
                EXU
                  │
                  ▼
                WBU
```

`make.conf` 同时从该参数派生目标时钟和面积门槛：

- P3：`100 MHz`、`10.000 ns`、`3000 LUT`；
- P4：`150 MHz`、`6.667 ns`、`3500 LUT`。

Vivado 工程使用 KC705 板载 100 MHz 输入时钟，由 clock wizard 分别生成 100 MHz 或 150 MHz 核心时钟。FPGA 目标器件为 `xc7k325tffg900-2`，板卡为 `xilinx.com:kc705:part0:1.7`。

## 3. P5 参考流水线

P5 是参数缺省时的参考实现：

```text
IF ──[ifu_pipe]── ID ──[idu_id_pipe]── Dispatch
   ──[dispatch_pipe]── EX ──[wbu register]── WB
```

P3/P4不是复制两套独立内核，而是在相同模块接口内用 elaboration-time `generate` 选择不同边界。未选中的寄存器、状态表和选择器不进入综合网表。

## 4. P3 三段主流水线

### 4.1 分级方法

P3 的主通路为：

```text
第1级 IF
PC/BPU → AXI取指 → 指令响应
                  │
                  ▼
             [ifu_pipe]
                  │
                  ▼
第2级 EX（组合并入 Decode/Dispatch）
IRS直通 → Decode → GPR读/HDU → Dispatch → ALU/BRU或多周期单元启动
                  │
                  ▼
          [WBU寄存边界/结果队列]
                  │
                  ▼
第3级 WB
写GPR/CSR → 提交commit_id → 释放依赖
```

P3 仍保留 `ifu_pipe`。该寄存器保存指令、PC、有效位、指令长度和预测元数据，是 IF 与后续执行通路之间的第一条主边界。

P3 同时旁路两条 P5 边界：

1. `idu.sv` 的 `gen_three_stage_decode_issue` 直接输出 IRS 头部的译码结果，不经过独立的 `idu_id_pipe`；
2. `dispatch_pipe.sv` 的 `gen_three_stage_bypass` 直接把已选操作数、控制信息和提交号送到 EXU，不保存普通 dispatch payload。

因此，译码、寄存器读取、冒险判断、操作数选择和短延迟执行被合并到第二级。P3 的“EX”是一个包含 Decode/Dispatch 的宽执行级，而不是把这些功能删除。

### 4.2 指令保留栈不是第四级

P3 使用深度为 2 的 `inst_reserve_stack`。该结构为空时采用 fall-through 行为，指令不会增加固定周期；只有 Decode/EX 被依赖或结构冒险阻塞时，当前指令才被保存。

P3 的 IF 反压条件由“IRS 已满”产生，而不是把每一个 HDU stall 直接广播回 PC。这样可在当前指令等待依赖时继续预取后续指令，直到两个槽位都被占用。

所有 token 元数据——指令、PC、有效位、预测方向、预测目标、GHR 和压缩指令长度——统一从同一个 IRS 头部输出，避免不同指令的侧带信息错配。

### 4.3 P3 专用依赖记分牌

P3 在 `hdu_select` 中选择 `hdu_stage3_compact`，不使用 P4/P5 的完整 bypass-aware HDU。保留的状态包括：

- 4 个未完成提交槽及其目的寄存器；
- 每个源操作数端口一份“最新生产者”小型 owner RAM；
- 有序操作、WAW 阻塞及结构占用位；
- 地址生成前递所需的生产者类别。

P3 不把当前周期 EXU 结果组合反馈到同一周期的 Decode/Dispatch。相关消费者进入单项等待槽，随后由已寄存的 WBU 提交数据或明确的完成脉冲唤醒。这一策略切断了：

```text
Dispatch请求 → EXU结果/旁路 → HDU就绪 → Dispatch请求
```

的组合反馈环，同时删除 P3 不会消费的通用旁路选择网络。

### 4.4 写回解耦

直接执行通路可能与较早的 LSU/MUL/DIV 结果同时到达单端口 GPR。P3 WBU 使用：

- 固定优先级的长延迟结果仲裁；
- 2 项 ALU skid FIFO；
- 小型最新 owner 表，过滤被更年轻写者覆盖的旧 WAW 结果。

当长延迟结果占用写口时，独立 ALU 结果可以先进入 skid FIFO，不需要立即反压 Decode/EX。FIFO 只吸收写回冲突，不改变无冲突 ALU 指令的三段主流水线延迟。

### 4.5 分支、冲刷和异常

P3 的分支在合并的 Decode/Dispatch/EX 级解析。由于当前分支与 redirect 同周期，`CU_FLUSH` 不能反过来屏蔽该分支自身的 EXU 请求，否则会形成组合环并把解析指令自杀。

处理方式是：

- 当前解析指令保持有效；
- redirect 在下一时钟边沿清除已寄存的错误路径 IF token 和 IRS；
- P3 不执行“回滚上一项 dispatch 分配”，因为 redirect 到达前不存在更年轻的已寄存 dispatch 指令；
- ECALL、EBREAK、MRET、非法指令和同步异常使用 P3 专用 trap-hold，等待 CLINT 的关键 CSR 写入完成后再允许 handler 指令进入直通 dispatch。

这比 P5 少一个控制重定向边界，是 P3 CoreMark 高于 P5/P4的主要结构性来源之一。

### 4.6 P3 面积专用实现

P3 还选择以下互斥实现以降低面积：

- 紧凑 CSR 存储与直接读选择；
- P3 专用 WBU 数据选择和 owner 表；
- RV32 时分复用除法数据通路；
- P3 专用紧凑 HDU；
- 合并热点缓存重复查找逻辑；
- 2 项而非 3 项的 IRS。

这些逻辑全部由 `PIPELINE_STAGES == 3` 选择，不改变 P4/P5 的周期行为。

## 5. P4 四段主流水线

### 5.1 分级方法

P4 的主通路为：

```text
第1级 IF
PC/BPU → AXI取指 → 指令响应
                  │
                  ▼
             [ifu_pipe]
                  │
                  ▼
第2级 ID-Dispatch
IRS → Decode → GPR读 → HDU/发射选择 → 地址和操作数形成
                  │
                  ▼
           [dispatch_pipe]
                  │
                  ▼
第3级 EX
ALU / BRU / LSU / MUL / DIV / CSR
                  │
                  ▼
           [WBU寄存边界]
                  │
                  ▼
第4级 WB
GPR/CSR写回与commit
```

P4 只移除 P5 的独立 Decode payload 寄存器：

- `idu.sv` 的 `gen_four_stage_decode_issue` 让 IRS/Decode 结果直接进入 Dispatch；
- `idu_id_pipe` 在 P4 elaboration 时不实例化；
- `dispatch_pipe` 仍然存在，成为 ID-Dispatch 与 EX 之间的完整主边界。

因此 P4 是 `IF / ID-Dispatch / EX / WB`，不是把 LSU 打一拍或增加缓存寄存器来凑级数。

### 5.2 P4 的 HDU 查询对齐

删除 `idu_id_pipe` 后，`next_rs*_addr_i` 已是当前活跃指令的源寄存器，而不再是一拍 lookahead。P4 HDU 对 owner map 进行直接查询，并用前一边沿保存的 `owner_alloc_q` 表示刚接受的生产者。

当前指令自己的分配不能参与自身的源依赖判断，否则会形成 self-hazard。P4 将“已接受的上一生产者”和“当前候选分配”明确分开，同时保留：

- EXU 局部 ALU/LSU/MUL 旁路；
- AGU 地址前递；
- RAW/WAW、结构和有序操作阻塞；
- 同周期 commit 释放。

### 5.3 紧凑 Dispatch 边界

P4 保留 `dispatch_pipe`，但不机械保存 P5 的全部重复数据。`STAGE4_COMPACT_PAYLOAD` 采用以下方式缩减寄存器和选择器：

- 从已寄存的 PC、指令、rs1/rs2 数据重建 ALU 两个操作数；
- MEM 与 BJP 互斥，共享一项地址结果 payload；
- CSR 地址从已寄存指令的 `[31:20]` 重建；
- 只保存跨 EX 边界真正需要的控制、预测和提交元数据。

这样既保留 150 MHz 所需的 ID/EX 时序边界，又避免把同一个 32 位值复制到多组寄存器。

### 5.4 EX 与分支比较共享

在 P4 的 RV32 默认配置中，条件分支已经映射为 ALU 的 SUB、SLT 或 SLTU。P4 复用 ALU 产生的：

- 相等；
- 有符号小于；
- 无符号小于；

三个比较标志，避免在旁路操作数之后再生成一套 32 位分支比较器。该共享仅在 P4 默认面积配置启用；扩展/性能配置以及 P3/P5仍保留各自的时序结构。

### 5.5 紧凑 WBU

P4 在 EX 到 WB 边界之前完成写回源选择，只寄存一份 32 位已选数据。P5 为时序保留的多组候选数据 bank 和边界后的宽 CARRY4 选择器在 P4 中不生成。

WBU 仍然保存写地址、写使能、commit ID 和 CSR 写回信息，因此精确提交、WAW 过滤及长延迟结果仲裁语义不变。

### 5.6 分支和异常代价

相对 P5，P4 删除一条 Decode payload 边界，条件分支和 JAL/JALR 的译码到 EX 解析少等待一拍。P4 仍有 dispatch 边界，因此 redirect 之后可能存在一项更年轻的已分配 token；flush 逻辑保留对应回滚。

CLINT/CSR 异常序列按 P4 的少一拍数据通路重新对齐，使 handler 取指、CSR 写入和提交号释放保持精确。

## 6. P3、P4与P5边界对比

| 功能边界 | P3 | P4 | P5 |
|---|:---:|:---:|:---:|
| IFU 响应寄存器 `ifu_pipe` | 保留 | 保留 | 保留 |
| Decode payload `idu_id_pipe` | 旁路 | 旁路 | 保留 |
| Dispatch payload `dispatch_pipe` | 旁路 | 保留 | 保留 |
| EX/WBU 结果边界 | 保留 | 保留 | 保留 |
| 主流水级数 | 3 | 4 | 5 |
| IRS | 2项、空时直通 | 3项、空时直通 | 3项、空时直通 |
| 依赖策略 | 紧凑 owner scoreboard，依赖者等 WBU 唤醒 | 完整 HDU + EXU 局部旁路 | 完整 HDU + EXU 局部旁路 |
| redirect 特征 | 同周期直达 IF，无上一分配回滚 | 保留一项 dispatch 回滚 | 完整延迟回滚 |

## 7. 当前验证结果

### 7.1 性能与功能

以下结果均使用候选 worktree 的真实目录运行，软件为 CoreMark `-O3`，Verilator 模型可使用 `-O0` 加快建模：

| 配置 | 默认 CoreMark | Total ticks | cycle_count | CRC | 相对 P5 默认 |
|---|---:|---:|---:|---:|---:|
| P3 当前候选 | 347.531138 | 287979 | 355306 | `0xe714` | +15.084330 |
| P4 cleanhead | 336.745689 | 297080 | 361853 | `0xe714` | +4.298881 |
| P5 基线 | 332.446808 | 300948 | 366526 | `0xe714` | 基线 |

P3 当前候选还通过 RV32M 的 DIV、DIVU、MUL、MULH、MULHSU、MULHU、REM、REMU 8/8 回归。P4 cleanhead 的性能配置为 366.784037，CRC 同样为 `0xe714`。

性能排序满足当前要求：

```text
P3 347.531138 > P4 336.745689 > P5 332.446808
```

### 7.2 FPGA 综合状态

P4 当前可信的 150 MHz cleanhead OOC 结果为：

| 指标 | 结果 | 门槛 | 状态 |
|---|---:|---:|---|
| 时钟周期 | 6.667 ns | 6.667 ns | 正确 |
| WNS | -0.553 ns | > 0 | 未通过 |
| TNS | -10.228 ns | 0 | 未通过 |
| `u_core` LUT | 3640 | ≤3500 | 超出 140 |

P4 的 IRS-head/compact-divider 后续探针为 WNS `-0.834 ns`、3712 LUT，时序和面积均恶化，已拒绝且不属于本文推荐实现。

P3 当前候选已经在独立工程中完成正确的 100 MHz OOC 综合：

| 指标 | 结果 | 门槛 | 状态 |
|---|---:|---:|---|
| 时钟周期 | 10.000 ns | 10.000 ns | 正确 |
| WNS | -2.834 ns | > 0 | 未通过 |
| TNS | -1939.965 ns | 0 | 未通过 |
| setup 失败端点 | 1485 / 13289 | 0 | 未通过 |
| WHS | +0.080 ns | > 0 | 通过 |
| `u_core` LUT | 3373（3079 logic + 294 LUTRAM） | ≤3000 | 超出 373 |
| `u_core` FF | 1700 | 仅记录 | — |
| `u_core` DSP | 2 | 仅记录 | — |

最差路径为：

```text
IRS depth2 rd_ptr
  → IRS LUTRAM 指令/控制读
  → Decode/Dispatch/分支与PC选择
  → IFU pc_r[28]
```

数据路径延迟为 12.808 ns，其中逻辑 2.513 ns、布线 10.295 ns（80.379%），共 32 级逻辑。该结果证明 P3 的直通 `Decode-Dispatch-EX` 反馈锥在当前结构下不能达到 100 MHz；旧 75 MHz 正 WNS 不能替代现目标。

报告目录：

`build/alkaid_ooc_reports/7k325t_100m_p3_compact_div_v2/`

## 8. 结论

P3/P4 的级数变化来自真实主流水寄存边界的删除：

- P3 删除 Decode 和 Dispatch 两条边界，形成 `IF / Decode-Dispatch-EX / WB`；
- P4 只删除 Decode 边界，形成 `IF / ID-Dispatch / EX / WB`。

IRS、WBU FIFO 和多周期执行状态只提供弹性与事务保持，不被计为新增主流水级。当前 P3/P4 的功能和 CoreMark 排序已经满足性能方向，但二者在新目标频率和 LUT 门槛下都尚未达成 FPGA 接受：P3 为 `-2.834 ns / 3373 LUT`，P4 为 `-0.553 ns / 3640 LUT`。后续任何“通过”结论仍必须以正确目标频率下的综合筛选及最终 full route 为准。

## 9. 关键 RTL 索引

| 设计点 | 文件/结构 |
|---|---|
| 参数合法性与模块透传 | `core_top.sv`、`alkaid_soc_top.sv` |
| IF 主边界 | `ifu_pipe.sv` |
| P3/P4 直通 Decode | `idu.sv::gen_three_stage_decode_issue`、`gen_four_stage_decode_issue` |
| P3 Dispatch 旁路 | `dispatch_pipe.sv::gen_three_stage_bypass` |
| P4 紧凑 ID/EX payload | `dispatch_pipe.sv::STAGE4_COMPACT_PAYLOAD` |
| P3 紧凑记分牌 | `hdu.sv::hdu_select`、`hdu_stage3_compact` |
| P4 owner 直接查询 | `hdu.sv` 中 `PIPELINE_STAGES == 4` 查询路径 |
| P3 写回 skid/owner | `wbu.sv::gen_three_stage_wbu` |
| P4 单 bank 写回 | `wbu.sv::gen_p4_compact_wdata_bank` |
| P4 ALU/BRU比较共享 | `exu.sv::ENABLE_PROFILE4_ALU_BRANCH_COMPARE` |
| stall/flush 分发 | `ctrl.sv` |
