# RV32 顺序单发射到乱序双发射：代码导读与实现说明

## 1. 文档目标

本文说明 Alkaid RV32 核心如何从 `main` 上的顺序单发射流水线，演进为
当前的乱序双发射整数核心，并重点解释新增的 store-to-load forwarding、
多写事务在途和 AXI-Lite 写响应排序。

对比基线为：

```text
main:                       a9bdea6
乱序双发射基础版本:         a1961ea
当前内存路径补全分支:       rv32-ooo-memory-forwarding
```

建议先看整体数据流，再按本文给出的模块顺序阅读代码。

## 2. 架构变化概览

| 项目 | 顺序单发射基线 | 当前乱序双发射核心 |
| --- | --- | --- |
| 取指、译码、重命名、分派宽度 | 1 | 2 |
| 发射、完成、退休宽度 | 1 | 最多 2 |
| 寄存器相关性处理 | 流水线暂停/旁路 | 48 项物理寄存器重命名 |
| 指令调度 | 程序顺序 | 16 项 age-priority issue queue |
| 精确状态 | 顺序流水线天然保持 | 16 项 generation-tagged ROB |
| load | 阻塞式 | 8 项非阻塞 load queue |
| store | 顺序 LSU | 16 项 store queue，ROB head 才产生副作用 |
| store-to-load forwarding | 无 | byte/half/word、部分覆盖、多 store、跨字 |
| 写事务 | 单事务等待 `B` | 同一从设备最多 4 个写 beat 等待 `B` |
| 分支 | 顺序解析 | BHT 预测，退休时检查并精确恢复 |
| DIV/JALR/CSR/fence/system | 顺序执行 | 后端排空后由串行执行器执行 |

`core_top.sv` 实例化新的乱序核心；原来的实现保存在
`core_top_inorder.sv`，可作为对照。

## 3. 从 Git diff 阅读演进过程

完整差异：

```sh
git diff --stat a9bdea6..rv32-ooo-memory-forwarding
git diff a9bdea6..rv32-ooo-memory-forwarding -- \
  deps/hardware-level/src/alkaid/rtl/core
```

阶段提交：

| 提交 | 主要内容 |
| --- | --- |
| `7e8c3bd` | PRF、rename、IQ、ROB 和双发射后端基础 |
| `d87352c` | 接入完整 RV32 流水线，增加串行回退执行器 |
| `ae6839d` | BHT 分支预测和 CoreMark 性能计数 |
| `8d7868a` | 非阻塞乱序 load queue |
| `bbbfcf1` | store queue 和 ROB-head store commit |
| `7e6b9bf` | 调度边界和宿主机构建修复 |
| `a1961ea` | 扩大 ROB、IQ、物理寄存器和前端缓存 |
| 当前分支 | 完整 forwarding、多写在途和 AXI-Lite 写目标锁定 |

查看单个阶段：

```sh
git show --stat 8d7868a
git show bbbfcf1 -- deps/hardware-level/src/alkaid/rtl/core/ooo_store_unit.sv
```

## 4. 整体数据流

```mermaid
flowchart LR
    IFU["ooo_ifu<br/>双取指、I-cache、BHT"] --> FQ["ooo_fetch_queue<br/>4-entry"]
    FQ --> DEC["ooo_dual_decode"]
    DEC --> HYB["ooo_hybrid_pipeline"]
    HYB --> REN["ooo_rename<br/>RAT + free list"]
    REN --> IQ["ooo_issue_queue<br/>wakeup/select"]
    REN --> ROB["ooo_rob<br/>精确退休"]
    IQ --> EX0["lane 0<br/>ALU/MUL/BR/MEM"]
    IQ --> EX1["lane 1<br/>ALU/MUL/BR"]
    EX0 --> PRF["ooo_prf"]
    EX1 --> PRF
    EX0 --> LQ["ooo_load_unit"]
    EX0 --> SQ["ooo_store_unit"]
    LQ --> ROB
    SQ --> ROB
    ROB --> COMMIT["ooo_commit_gpr<br/>architectural GPR"]
    DEC --> SERIAL["ooo_serial_exec<br/>DIV/JALR/CSR/fence/system"]
```

两个关键边界：

1. 执行和完成可以乱序，ROB 退休必须保持程序顺序。
2. store 地址和数据可以乱序计算，但写副作用只能从 ROB head 开始。

## 5. 前端：双取指、预测和队列

### 5.1 `ooo_ifu.sv`

`ooo_ifu` 管理非阻塞指令读取、直接映射 I-cache 和 BHT：

- 每周期最多向 fetch queue 提供两条连续指令。
- 最多保持多个同一目标从设备的 AXI 读请求。
- 条件分支使用 2-bit 饱和计数器。
- BHT 冷启动采用 backward-taken/forward-not-taken。
- 直接 `JAL` 在前端计算目标。

### 5.2 `ooo_fetch_queue.sv`

fetch queue 支持双输入、双输出和 fall-through。队列为空时，IFU 当周期提供的
指令可直接进入译码，避免额外填充气泡。

### 5.3 `ooo_dual_decode.sv`

乱序后端直接支持：

- 整数 ALU 和 NOP
- multiply
- 对齐的直接 `JAL`
- 对齐的条件分支
- load/store

DIV、JALR、CSR、fence 和 system 指令被标记为 `unsupported`，交给串行执行器。
这里的 `unsupported` 表示“不进入乱序后端”，不表示 ISA 不支持。

## 6. 重命名和物理寄存器

### 6.1 `ooo_rename.sv`

rename 模块维护两份映射：

- speculative map：分派阶段使用，包含尚未退休的修改。
- committed map：退休阶段更新，代表精确架构状态。

每个写寄存器的微操作获得一个新物理寄存器，并在 ROB 中保存被替换的 stale
物理寄存器。只有新映射退休时，stale 寄存器才回到 free list。

同一双发射 bundle 中，lane 1 必须观察 lane 0 的映射更新：

- lane 1 读取 lane 0 写入的架构寄存器时，形成同周期 RAW。
- lane 0 和 lane 1 写同一架构寄存器时，lane 1 的 stale 映射是 lane 0
  刚分配的物理寄存器，形成正确 WAW 链。

### 6.2 `ooo_prf.sv`

PRF 保存推测执行结果。物理寄存器 ready 状态由 rename/issue/wakeup 协作维护：

- 分配新目的寄存器时标记为 not-ready。
- 执行完成时写 PRF 并广播 wakeup。
- issue queue 中等待该物理寄存器的源操作数被唤醒。

物理寄存器 0 永远映射为常量零，不进入 free list。

## 7. Issue Queue 和双执行通道

`ooo_issue_queue.sv` 保存尚未发射的微操作、源物理寄存器和 ready 位。

选择策略：

- 仅选择所有已使用源操作数均 ready 的微操作。
- 按 ROB tag 年龄选择更老的 ready 微操作。
- lane 0 支持内存操作；lane 1 不支持内存操作。
- 两条独立 ALU/MUL/branch 操作可同周期发射。

`ooo_int_backend.sv` 将 rename、PRF、IQ、ROB、load queue 和 store queue 连接起来。
它还提供 dispatch bypass：当 IQ 为空且新指令立即 ready 时，可绕过 IQ 直接发射。

### 7.1 Direct load forwarding bypass

这次优化把 dispatch bypass 的 lane 0 load 也接入 store queue 查询路径。旧逻辑中，
ready load 如果想直接发射，会因为 `store_pending_o || store_busy` 被整体挡住；即使
store queue 已经能证明安全并给出完整 forwarding，也只能先进 IQ 下一拍再重试。

当前 `ooo_int_backend.sv` 拆成两步：

1. `direct_issue0_candidate` 只判断 dispatch、IQ 空、源操作数 ready 和 load/store
   queue 空间是否允许，用它选择 PRF 读地址，从而先算出 candidate load 地址。
2. `load_query_from_direct` 将 store query 的 ROB tag、地址和 load op 切到新分配的
   `alloc_tag0`、`dispatch_imm0_i` 和 `dispatch_load_op0_i`。
3. `direct_issue0 = direct_issue0_candidate && load_query_safe`。查询安全时，load
   当拍进入 load queue；查询不安全时，它正常落入 IQ，等待后续重新发射。
4. `load_query_forward_mask/data` 不再只服务 IQ load，而是直接送入 `ooo_load_unit`，
   所以 direct load 也能完整跳过 AXI，或在部分覆盖时等待内存数据后逐字节合并。

这样保持了“未解析旧 store 和 MMIO 顺序仍阻塞”的不变量，同时去掉了安全 fully
forwarded load 的保守一拍延迟。后端定向测试加入了一个 older store 已进入写响应
FIFO、`B` 尚未返回时，younger direct `lw` 从 store queue 完整 forwarding 且不发
AXI `AR` 的场景。

## 8. ROB、退休和精确恢复

### 8.1 `ooo_rob.sv`

ROB 每项记录：

- generation-tagged ROB tag
- PC、预测 next PC 和控制流属性
- 架构目的寄存器、新物理寄存器和 stale 物理寄存器
- 完成状态和结果
- store 属性

ROB 最多连续退休两条指令，但第二条不能越过 store 或发生重定向的第一条。
store 只有在 store unit 报告完整写请求已接受后才能退休。

### 8.2 分支恢复

条件分支执行后把实际 next PC 写回 ROB。分支退休时，ROB 比较实际 next PC 和
预测 next PC：

1. 产生 redirect。
2. 清空 fetch queue、IQ、ROB 中的年轻推测状态。
3. rename 从 committed map 恢复 speculative map。
4. 按 committed map 重建 free list。

generation tag 用于区分 ROB 环形索引复用前后的指令，防止旧 load/store 响应
错误命中新指令。

## 9. Load Queue

`ooo_load_unit.sv` 是 8 项有序响应队列：

- 多个 load 可同时等待 AXI 响应。
- 地址请求按 queue 顺序发送，因此无 AXI ID 时仍可按 head 匹配响应。
- 跨 32-bit word 的 load 发送两个读 beat。
- flush 后记录 `discard_beats`，继续接收并丢弃已经发出的旧响应。

每个 load queue entry 现在额外保存：

```text
forward_mask[3:0]   按 load 结果字节编号
forward_data[31:0]  已转发的字节数据
fully_forwarded     所需字节是否全部来自 store queue
```

完全转发的 load 不发送 AXI 读请求，但仍按 load queue head 顺序完成。部分转发的
load 读取内存后逐字节覆盖：

```text
result_byte[i] =
    forward_mask[i] ? forward_data_byte[i] : memory_data_byte[i]
```

合并结束后才执行 LB/LBU/LH/LHU/LW 的符号或零扩展。

## 10. Store Queue 和 Store-to-load Forwarding

### 10.1 Store queue 生命周期

`ooo_store_unit.sv` 使用 ROB 索引保存 16 项 store：

1. dispatch 时分配 entry，记录 generation-tagged ROB tag。
2. store 被 IQ 选中后，乱序计算地址和数据并设置 `ready`。
3. 只有 ROB head store 可以开始 AXI 写请求。
4. AW 和 W 均握手后，普通 store 通知 ROB 可退休；跨字 store 在第二个 beat
   完整握手后通知 ROB。
5. 最后一个 `B` 响应返回后设置 `responded`；ROB 已经越过该 store 后才清理
   entry，确保响应过早返回时，ROB 仍能看到退休通知且数据仍可用于 forwarding。

`issued` 位用于防止 store 请求已经完整接受、但 ROB 尚未在下一时钟沿更新 head
时重复发送同一 store。

### 10.2 Forwarding 查询

store unit 对候选 load 扫描所有更老的有效 store。年龄通过 generation-tagged
ROB tag 的模减法计算。

规则：

1. 任意更老 store 地址尚未解析时，load 阻塞。
2. load 或更老 store 属于 MMIO 时，保持保守顺序，load 阻塞。
3. 普通内存访问按字节比较地址。
4. 每个 load 字节独立选择年龄最小的匹配 store，即 youngest-store-wins。
5. 没被 store 覆盖的字节由 load unit 从内存响应补齐。

示例：

```text
older:   sw  0x11223344 -> [A+0 .. A+3]
younger: sb  0xaa       -> [A+1]
load:    lw             <- [A+0 .. A+3]

forward_mask = 1111
forward_data = 0x1122aa44
```

部分覆盖示例：

```text
store 覆盖 load byte 0 和 byte 2
forward_mask = 0101
memory_data  = 0x44332211
forward_data = 0x00cc00aa
最终结果      = 0x44cc22aa
```

## 11. 多写事务在途

旧 store unit 在一个写请求后等待对应 `B`，导致后续 ROB-head store 无法继续。

当前实现把“发送写 beat”和“等待写响应”分开：

- 同一时刻只在 AXI AW/W 通道展示一个 beat。
- AW/W 都握手后，将 `{ROB tag, last_beat}` 放入 4 项响应 FIFO。
- FIFO 未满时可继续发送下一个 committed store。
- `B` 响应按 FIFO head 消耗。
- 最后一个 beat 的响应设置 `responded`，entry 在 ROB 越过后才能复用。

`busy_o` 在 active beat 或响应 FIFO 非空时保持有效，用于阻止串行执行器接管
共享数据总线。普通内存 load 不再仅因为 `store_busy` 而阻塞；它由 alias 查询和
forwarding 结果决定是否可以发射。

### 11.1 写请求与退休时序示例

下面展示两个普通 word store 在第一个 `B` 返回前连续发送。`S0`、`S1` 均已到达
ROB head；AW 和 W 可以被独立反压，但只有两者都握手后，该 beat 才进入响应 FIFO。

| cycle | active beat | AW handshake | W handshake | response FIFO | ROB 动作 |
| --- | --- | --- | --- | --- | --- |
| C0 | S0 | 是 | 否 | 空 | S0 不能退休 |
| C1 | S0 | - | 是 | `{S0,last}` | S0 获得 `commit_done` |
| C2 | S1 | 是 | 是 | `{S0,last},{S1,last}` | S1 获得 `commit_done` |
| C3 | 无 | - | - | 收到 S0 `B`，剩 `{S1,last}` | 不影响已退休 S0 |
| C4 | 无 | - | - | 收到 S1 `B`，FIFO 空 | S1 entry 可在 ROB 越过后复用 |

跨字 store 的第一个 beat 以 `last=0` 入 FIFO，不产生 `commit_done`；第二个 beat
完整握手后以 `last=1` 入 FIFO并释放 ROB。即使 `B` 很早返回，`responded` entry
也会保留到 ROB 越过，避免丢失退休通知和 forwarding 数据。

## 12. AXI-Lite 写目标锁定

AXI-Lite 没有 transaction ID。若先后向两个不同从设备发送写请求，它们可能以
不同顺序返回 `B`，主设备无法识别响应属于哪个请求。

`axi_interconnect.sv` 因此实施以下规则：

- 没有未完成写响应时，可以选择任意目标从设备。
- 存在未完成写响应时，只允许继续向当前锁定从设备发送 AW。
- W 通道也必须保持在相同目标。
- 当前目标的所有 `B` 响应排空后，才能切换目标。

普通 RAM 从设备内部已有写地址和响应 FIFO，因此同一 RAM 可真正保持多个写请求
在途。APB、CLINT、PLIC 等单事务从设备会通过 `AWREADY/WREADY` 自然反压。

## 13. 串行执行边界

`ooo_hybrid_pipeline.sv` 在遇到乱序后端不直接支持的指令时：

1. 停止继续向乱序后端 dispatch。
2. 等待 ROB、load queue、store active beat 和 store 响应 FIFO 排空。
3. 由 `ooo_serial_exec.sv` 执行 DIV、JALR、CSR、fence 或 system 指令。
4. 将寄存器结果同步回 committed GPR 和乱序物理状态。

这保持了 CSR、异常、总线副作用和控制流的精确顺序，但串行指令密集代码仍会限制
IPC。

## 14. 正确性不变量

阅读或修改代码时，应持续检查以下不变量：

1. 架构状态只在退休或串行指令完成时改变。
2. 被 flush 的 load 响应必须排空并丢弃。
3. store 在 ROB head 之前不得产生写副作用。
4. store 完整 AW/W 请求被接受前不得退休。
5. 未解析的更老 store 必须阻塞年轻 load。
6. forwarding 每个字节必须选择最近的更老 store，不能选择更年轻 store。
7. MMIO load/store 不参与推测 forwarding。
8. 无 AXI ID 时，读响应和写响应必须可按请求顺序唯一匹配。
9. flush 或 ROB 索引复用后，旧响应不得清除新 entry。
10. 串行执行器接管总线前，乱序内存事务必须排空。
11. store entry 必须同时满足“最后一个 `B` 已返回”和“ROB 已越过”后才能复用。

## 15. 测试和复现

定向 OoO 测试：

```sh
make test -C deps/hardware-level/tests/ooo
```

其中内存相关测试覆盖：

- 完整 forwarding 不访问 AXI。
- 部分 forwarding 与内存响应逐字节合并。
- 多个 store 合并和 youngest-store-wins。
- 未解析 store 阻塞和 MMIO 保守排序。
- 跨字 load/store。
- flush 后旧响应丢弃和 generation tag 保护。
- 写响应 FIFO 在旧 `B` 返回前填满 4 项并正确排空。
- AXI interconnect 同目标多写和跨目标锁定。
- AW/W 独立反压时，延迟的 W 仍送往已经接受 AW 的目标。

66 项 RV32 ISA 回归：

```sh
HOST_GLIBC_ROOT=/path/to/host-glibc-2.35 \
  scripts/verilator5-host-compat.sh test_all DUMPWAVE=0 TESTCASE=ui,um,mi
```

RT-Thread Nano CoreMark：

```sh
# testbench 只在目录不存在时复制；测量新 RTL 前应清理生成副本
rm -rf build/alkaid_tb build/verilator_build build/alkaid_exec_verilator \
  build/compile.flg

HOST_GLIBC_ROOT=/path/to/host-glibc-2.35 \
  scripts/verilator5-host-compat.sh rt_thread_nano_coremark \
  COREMARK_ITERATIONS=1 DUMPWAVE=0
```

当前一次迭代软件镜像的精确 CoreMark 窗口可这样复现：

```sh
build/alkaid_exec_verilator/Vtb_top +dumpwave=0 \
  +itcm_init="$PWD/build/rt_thread_nano_coremark_1_tmp/main" \
  +perf_start_pc=80004748 +perf_stop_pc=800047a0 +perf_finish
```

如果软件重新链接，应从 `main.dump` 中重新查找包围测量循环的 `start_time` 和
`stop_time` 调用 PC。性能窗口会额外输出：

```text
OOO_MEMORY_FORWARD full=... partial=... load_store_overlap=... max_outstanding_writes=...
```

这些数据分别表示完全转发 load、部分转发 load、load/store drain 并行周期，以及
观测到的最大未返回写响应数量。

### 15.1 本分支实测结果

在当前一次迭代 RT-Thread Nano CoreMark 镜像上：

| 指标 | `a1961ea` | 当前分支 |
| --- | ---: | ---: |
| CoreMark total ticks | 271,779 | 251,721 |
| CoreMark/MHz | 3.679460 | 3.972652 |
| 测量窗口 cycles | 271,755 | 251,739 |
| 测量窗口 retired | 247,127 | 247,133 |
| 测量窗口 IPC | 0.90933 | 0.981703 |

当前分支相对 `a1961ea` 少 20,016 个窗口周期，提升约 7.37%。其中本轮
direct load forwarding bypass 在完整 forwarding 和多写在途基础上又减少了 116
个窗口周期。新计数器结果为：

```text
OOO_MEMORY_FORWARD full=222 partial=0 load_store_overlap=10572 max_outstanding_writes=1
```

`partial=0` 和 `max_outstanding_writes=1` 只说明 CoreMark 没有形成相应动态模式；
定向测试已经覆盖部分 forwarding 和 4 个写 beat 在途能力。完整回归结果为
14/14 OoO 定向测试和 66/66 RV32 ISA 测试通过。

## 16. 当前仍保留的限制

- 只有 lane 0 可发射内存操作，所以每周期最多发射一个 load 或 store 地址计算。
- load queue 和 store queue 仍采用全关联组合扫描，扩大容量会增加关键路径。
- DIV、JALR、CSR、fence 和 system 仍需要排空乱序后端。
- 条件分支只在退休时触发恢复，误预测惩罚仍较高。
- AXI-Lite 写请求只允许同一目标从设备多事务在途；跨目标必须串行。
- CoreMark IPC 是否超过 1 取决于前端空泡、分支恢复、ROB head 等待和串行指令，
  不能仅由 forwarding 保证。
