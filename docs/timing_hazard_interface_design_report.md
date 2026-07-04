# Alkaid 时序收敛、流水线冒险与接口兼容设计报告

本文总结 Alkaid core 在 FPGA 实现中的三个关键工程问题:

1. 时序收敛难题: 复杂旁路网络、分支预测器、LSU/BRU/IFU 控制链容易形成 Verilog/SystemVerilog/VHDL 设计中的关键路径，必须通过微结构拆分、寄存器重定时、资源复用和关键路径裁剪保证 Vivado post-route 时序收敛。
2. 流水线冒险解决的高效性: RAW/WAW/控制/访存冒险既影响性能，又会放大面积和时序压力，必须通过仿真统计、旁路路径分级、预测器参数调优和保守的正确性边界来降低停顿率。
3. 模块接口兼容性: 分层建模中，dispatch、HDU、EXU、LSU、IFU/SBPU、WBU 之间的接口必须同时满足功能语义和时序语义，避免集成后出现跨模块组合环、flush/stall 误配或参数不一致。

报告重点讨论前两点，并结合当前项目中的 `shared_addr_sum`、`EXU-local bypass`、`forward_hold`、`sbpu` 小型分支预测器、HDU commit-id 记分牌，以及可选的 `ENABLE_LSU_HOT_CACHE` 实验路径等实际实现举例。

## 0. 当前设计和实现概览

Alkaid 当前是一套面向 FPGA PPA 约束设计的轻量 RISC-V SoC。它的工程目标不是把每个性能增强都默认打开，而是在干净 RV32IM 基线下保持面积、时序和功能稳定，再把 C/A/Zb/RV64、非对齐访存、hot cache、增强 BPU、TAGE、外设等功能做成可参数化开关。

### 0.1 SoC 层级和顶层功能

当前主要层级如下:

```text
alkaid_soc_top
  -> core_top
       -> ifu / idu / dispatch / exu / wbu / csr / hdu
  -> TCM/AXI interconnect
  -> CLINT / PLIC / peripheral subsystem
  -> optional UART/GPIO/Timer/SPI/I2C ports
```

`alkaid_soc_top` 是 Vivado IP 和仿真工程看到的 SoC 顶层。它负责把 CPU core、指令/数据 AXI-Lite 主端口、片上存储、中断控制器和外设端口连接起来。`core_top` 是处理器核顶层，内部把前端取指、译码、dispatch、执行、访存和写回连接成一条可控的流水线。

对外接口上，IFU 通过 M0 AXI-Lite 取指，LSU/EXU 通过 M1 AXI-Lite 访问数据侧存储或外设。CLINT/PLIC 和外设是否出现在 SoC 端口上由参数决定，Vivado IP GUI 中的外设开关必须和顶层端口、BD wrapper、BSP pinmux 驱动保持一致。

### 0.2 指令集和配置边界

当前干净基线是:

```text
XLEN = 32
ISA  = RV32IM + Zicsr
```

主要可选功能包括:

| 功能 | 参数 | 默认策略 |
| --- | --- | --- |
| XLEN | `XLEN=32/64` | 默认 RV32，RV64 通过同一套参数切换 |
| C 扩展 | `ENABLE_C` | 默认关闭，开启后 IFU/IDU/BRU 处理 `inst_len_2` |
| A 扩展 | `ENABLE_A` | 默认关闭，开启后 LSU/dispatch_pipe 增加 AMO/LR/SC 控制 |
| Zba/Zbb/Zbs | `ENABLE_ZBA/ZBB/ZBS` | 默认关闭，通过 decode/ALU generate 隔离 |
| 非对齐数据访存 | `ENABLE_MISALIGNED_DATA` | 默认关闭，开启后 LSU split path 生效 |
| LSU hot cache | `ENABLE_LSU_HOT_CACHE` | 默认关闭，作为 load-dependent branch 实验路径 |
| 旧版轻量 BPU | `BPU_BHT_ENTRIES` 等 | 默认小表，保护面积和 IFU 时序 |
| 增强 BPU | `ENABLE_BPU_ENHANCED` | 默认关闭，打开后使用 BTB/GShare 等结构 |
| TAGE | `ENABLE_BPU_TAGE` | 默认关闭，只在增强 BPU 打开后可选 |

配置链路必须保持一致:

```text
make.conf / Vivado IP GUI
  -> config.svh / verilog_define
  -> alkaid_soc_top parameters
  -> core_top parameters
  -> ifu / dispatch / exu / exu_lsu / sbpu / enhanced_bpu
```

关闭某个功能时，目标不是“输出常量为 0”，而是相关寄存器、mux 输入、payload bit 和预测表不被 elaboration 出来。因此 RTL 中大量可选功能应使用 `generate if` 包裹，避免 RV32IM macro-off 基线承担额外面积和时序代价。

### 0.3 主流水线结构

当前主线可以按下面的语义理解:

```text
IFU/SBPU
  -> IF/ID pipe
  -> IDU
  -> dispatch + HDU + wait-slot
  -> dispatch_pipe
  -> EXU: ALU / BRU / LSU / MUL / DIV / CSR
  -> WBU
  -> GPR/CSR architectural state
```

这不是完整乱序处理器，也不是最朴素的五级顺序流水。它更接近“单发射执行通路 + commit-id 记分牌 + 一项 wait-slot + 局部 bypass/forwarding”的结构。前端顺序取指和预测，dispatch 决定当前指令或 wait-slot 指令能否发射，EXU 在执行级做 ALU/BRU/LSU/MUL/DIV/CSR，WBU 统一仲裁写回并释放 HDU 中的 commit-id。

几个关键边界如下:

- IFU/SBPU 负责 PC、预测和取指，不直接接收迟到的执行级 load data。
- IDU 负责 decode、寄存器读地址、控制总线和立即数，不承担长延迟结果前递。
- dispatch 负责 RAW/WAW/结构/顺序冒险判断，并只为必须提前确定的地址类 operand 做 forwarding。
- `dispatch_pipe` 是发射和执行之间的时序边界，携带 operand、地址、控制、预测 metadata、commit-id 和少量 bypass sideband。
- EXU-local bypass 只在 EXU 内部选择稳定结果，不把所有 FU 数据组合送回 dispatch。
- WBU 是架构状态可见点，同时用 latest filtering 防止旧 writer 覆盖新 writer。

### 0.4 分支预测和控制冒险

默认 BPU 是面积优先的小型预测器，核心思想是用静态偏置、小型 BHT、loop predictor、JALR target cache 和 RAS 覆盖常见控制流，而不是默认堆大表。增强 BPU 作为独立参数打开，主要引入 BTB/GShare；TAGE 再作为增强 BPU 下的二级可选项。

这种分层设计有两个原因:

- 控制冒险确实是性能瓶颈，特别是循环和 load-dependent branch 后的 redirect。
- IFU/SBPU 位于 PC 更新关键路径，预测器越复杂，越容易把表读、tag compare、target mux、history update 接进时序热点。

因此默认设计强调“高收益小结构”，而不是“最高准确率结构”。TAGE 可以作为研究和高资源配置的选项，但不能在没有 PPA 证明时成为默认性能修复方案。

### 0.5 访存、hot cache 和真实同步 RAM 约束

当前规则要求 IFU/LSU 面对真实同步读 RAM/AXI 响应，不能依赖发出 read address 当拍拿到 read data。这个约束直接影响 load-use、load-branch 和 IFU fetch 性能。

LSU hot cache 的设计初衷是用一个很小的热点保持结构缓解 load-dependent branch:

```text
dispatch:
  - 维护 tag/valid shadow
  - 判断 hot hit
  - 只传 lsu_hot_cache_hit/way 窄控制位

EXU LSU:
  - 保存 data body
  - hit 时从本地 data body 取数
  - miss/fill/store/atomic 通过 metadata 更新或清空 shadow
```

需要强调的是，hot cache 当前应被视为可选实验路径。历史检查点中它曾显著降低 `TIMED_LOAD_RAW q_bjp`，但在更严格的面积和 WNS 约束下，收益会受容量、workload、时序写法和综合布局影响，不能把某一次高收益结果当成默认承诺。干净基线仍应保持 `ENABLE_LSU_HOT_CACHE=0`。

### 0.6 当前 RTL 阅读索引

本报告不是抽象方法论，而是对应当前 RTL 结构的设计说明。后续维护时可以按下面的索引核对文档和代码是否一致:

| RTL 文件 | 关键职责 | 本报告关注点 |
| --- | --- | --- |
| `deps/hardware-level/src/alkaid/rtl/core/ifu.sv` | PC 更新、取指、基础/增强 BPU generate 选择、预测 metadata 输出 | IFU PC 路径、预测器面积时序边界、C 扩展取指对齐 |
| `deps/hardware-level/src/alkaid/rtl/core/sbpu.sv` | 面积优先基础 BPU，静态偏置、BHT、loop、JALR cache、RAS | 小表预测器如何用较低硬件代价降低控制冒险 |
| `deps/hardware-level/src/alkaid/rtl/core/enhanced_bpu.sv` | 可选增强 BPU，BTB、GShare、loop、RAS、可选 TAGE | 关闭时必须不影响基线，开启时必须独立评估 PPA |
| `deps/hardware-level/src/alkaid/rtl/core/dispatch.sv` | wait-slot、HDU 接入、AGU forward hold、hot-cache dispatch shadow、发射选择 | RAW/WAW/结构冒险解除、发射顺序、控制/数据分离 |
| `deps/hardware-level/src/alkaid/rtl/core/dispatch_logic.sv` | 解码后的 FU request、MEM/JALR/branch 地址生成、AGU packet 形成 | `shared_addr_sum` 与增强 BPU split adder 的面积/时序取舍 |
| `deps/hardware-level/src/alkaid/rtl/core/dispatch_pipe.sv` | dispatch 到 EXU 的寄存边界，payload 和 bypass sideband 打拍 | 切断 dispatch 组合选择和 EXU 执行路径 |
| `deps/hardware-level/src/alkaid/rtl/core/hdu.sv` | 4 槽 commit-id 记分牌、latest 过滤、bank ready 判定 | 冒险判断的接口不变量和 release 语义 |
| `deps/hardware-level/src/alkaid/rtl/core/exu.sv` | ALU/BRU/LSU/MUL/DIV/CSR 组合和 EXU-local bypass bank | 执行级局部旁路，不把宽数据拉回 dispatch |
| `deps/hardware-level/src/alkaid/rtl/core/exu_lsu.sv` | AXI-Lite LSU、同步 read tracking、非对齐 split、可选 hot-cache data body | load latency、read/write ordering、hot-cache 数据一致性 |
| `deps/hardware-level/src/alkaid/rtl/core/wbu.sv` | 多 FU 写回仲裁、latest filtering、commit-id release | WAW 正确性和架构状态可见点 |
| `deps/hardware-level/src/alkaid/rtl/soc/alkaid_soc_top.sv` | SoC 参数透传、TCM/CLINT/PLIC/外设端口集成 | 配置链路、IP GUI、外设端口兼容性 |

文档中出现的性能数字用于解释设计取舍。最终验收仍以当前配置重新运行的 CoreMark/ISA smoke/full implementation 报告为准。

## 1. 项目背景和约束

Alkaid core 的优化目标不是单点仿真跑分最高，而是在真实 FPGA 工程中同时满足功能、性能、面积和时序。当前规则中最重要的约束包括:

- ITCM/DTCM/TCM 统一使用真实同步读 RAM 模型。
- IFU/LSU 不能依赖发出 read address 当拍取得 read data。
- 禁止恢复组合读 RAM、同周期 read response、`FAST_RVALID` fast path 等伪延迟优化。
- 真实验收以 alkaid_soc 完整 Vivado implementation 的 core hierarchy LUT、post-route WNS/WHS 和功能性能结果为准。
- RV32IM 基线不能为了新功能被破坏。
- BPU、旁路、LSU hot cache 等性能增强必须用参数和 generate 隔离，保证不同配置下结构可控。

这些约束直接决定了设计风格:

- 不能用“把数据更早组合拉出来”的方式换性能。
- 不能为了 CoreMark 单点恢复跨 LSU、BRU、IFU 的长组合快路径。
- 不能把大容量预测表当成默认性能修复手段。
- 必须优先用局部旁路、前递保持、队列唤醒、轻量热点缓存和小型预测器来补偿同步 RAM 带来的性能损失。

## 2. 时序收敛难题

### 2.1 为什么旁路网络容易成为时序瓶颈

旁路网络的本质是“消费者还没等到寄存器堆写回，就要提前使用生产者结果”。在一个简单五级流水线中，旁路通常只是 EX/MEM/WB 到 ALU operand 的几个 mux。但 Alkaid core 为了兼顾有限乱序发射、wait-slot、同步 RAM load latency、MUL/DIV/CSR 多周期执行和分支提前修正，旁路网络会自然扩展成多个维度:

- 多个生产者: ALU、LSU、MUL、CSR、WBU commit。
- 多个消费者: ALU operand、BRU compare、MUL operand、store data、MEM/JALR 地址、wait-slot 数据捕获。
- 多种时机: 同周期完成端 direct forwarding、EXU 内部结果 bank、dispatch `forward_hold`、WBU commit。
- 多种正确性约束: commit-id、rd 地址、x0 过滤、flush、WAW latest、WBU backpressure。

如果把所有生产者数据都直接拉回 dispatch，并在 dispatch 内给所有消费者做宽 mux，就很容易形成如下长路径:

```text
EXU/LSU/MUL result
  -> dispatch forwarding match
  -> wait/current operand mux
  -> branch compare or address adder
  -> jump/flush decision
  -> IFU PC CE / reserve stack WE / pipeline stall CE
```

这条路径的问题不只是逻辑级数多。更麻烦的是它会跨越多个层级和多个高扇出控制网，布线延迟在 FPGA 上经常比 LUT 延迟更致命。Vivado OOC synthesis 可能显示 WNS 正数，但完整 alkaid_soc place/route 后，路径可能转移到 IFU PC 更新、IDU reserve stack 写使能、dispatch_pipe payload CE 或 WBU/HDU 控制。

因此当前项目明确区分三类数据传递:

| 类别 | 数据位置 | 主要用途 | 时序风险 |
| --- | --- | --- | --- |
| `dispatch forwarding` | 结果回到 dispatch | MEM/JALR 地址、少量必须发射前确定的 operand | 容易拉长 dispatch 组合路径 |
| `EXU-local bypass` | 数据留在 EXU 内部 | ALU/BRU/MUL/store-data 等执行级 operand | 宽 mux 在 EXU 内，但不回到发射控制 |
| `writeback/commit` | WBU 写 GPR 并释放 HDU | 架构状态提交和慢路径 RAW 解除 | 延迟更晚，但时序更稳 |

关键原则是: 能留在 EXU 内部的数据，不送回 dispatch；必须在 dispatch 决定的地址类 operand，才使用受控 forwarding。

### 2.2 为什么分支预测器容易成为时序瓶颈

分支预测器位于 IFU 取指路径，天然靠近 PC 更新关键路径。它的输出会影响:

- 下一拍 fetch address。
- IFU stream buffer 或 instruction reserve 结构的写入。
- flush/rollback 后的 front-end redirect。
- EXU 分支真实结果回写后的训练状态。

一个复杂预测器如果在同一拍内完成过多工作，很容易形成以下路径:

```text
PC
  -> 指令 predecode
  -> BHT / loop / two-level history / JALR target / RAS 查询
  -> 多路 target select
  -> branch_taken / pred_target
  -> IFU PC update
```

当前 `sbpu` 采用小型、可参数化的预测结构:

- 静态偏置: 后向分支 taken，部分高收益前向分支 taken。
- `agree BHT`: 计数器学习“是否同意静态偏置”，默认 BHT 表项保持较小。
- loop predictor: 用少量表项修正稳定循环退出。
- two-level history predictor: 用有限局部历史和 PHT 处理相关方向模式。
- JALR target cache 和 RAS: 只对间接跳转和返回地址做专门预测。

这种分层不是为了堆功能，而是为了把不同控制流语义拆开:

- 条件分支方向不要和 JAL/JALR target 混在一个大 mux 里。
- loop predictor 只覆盖循环退出，不替代 BHT。
- JALR/RAS 只处理目标地址，不参与普通条件方向训练。
- 表项数、tag 宽度、历史长度都通过参数暴露，便于用 PPA 结果调优。

分支预测器的时序优化不能只看预测准确率。一个更大的 BHT 或更复杂的相关预测器可能减少分支修正，但也可能直接扩大 IFU/SBPU/PC 关键路径。当前项目规则要求默认保持小型预测器，任何扩表都必须同时证明性能收益、面积代价、时序结果和通用性收益。

### 2.3 典型关键路径类型

项目中多次出现过的关键路径可以归纳为四类。

第一类是 bypass control 到 branch/IFU 控制:

```text
dispatch_pipe bypass/pass control
  -> EXU operand mux
  -> ALU/BRU compare
  -> jump_flag / rollback / misaligned_fetch
  -> ctrl / IFU PC CE / reserve stack WE
```

这类路径最危险，因为它连接了“数据相关性解除”和“全局控制流改变”。例如把 BRU compare 改成直接复用 ALU carry-chain 的 SUB/SLT 结果，看起来可以少一套比较逻辑，但会把 bypass mux、ALU carry-chain、branch update 和 IFU/reserve 控制串起来。此前实验表明，这种写法即使面积略降，也可能显著恶化 WNS。

第二类是 LSU data/tag 到 dispatch/HDU:

```text
LSU read response or cache tag hit
  -> load result valid / bypass release
  -> HDU RAW ready
  -> dispatch issue select
  -> branch compare or MEM address
```

这类路径的诱惑很大，因为 load-use 是性能热点。但在同步 RAM 前提下，不能用 LSU AR handshake 或读响应预判提前宣布 load 完成。当前规则要求 LSU release valid 必须等价于结果 bank 写入有效，不能用“数据尚未稳定”的信息放行消费者。

第三类是 `shared_addr_sum` 地址路径:

```text
dispatch rs1 forwarding/hold
  -> shared_addr_sum
  -> MEM/JALR address payload
  -> dispatch_pipe payload FF / LSU address control
```

`shared_addr_sum` 是当前必要的资源复用结构。它服务 MEM 地址和 BJP 目标:

- JAL/branch: `PC + imm`
- JALR/MEM: `rs1 + imm`

基础 BPU 配置下，`dispatch_logic.sv` 默认复用一条地址加法器，避免 EXU 内 AGU/BRU 重复实现地址加法，也避免 JALR/MEM 地址在 EXU 内再绕一圈。增强 BPU 配置下，代码会生成 MEM 地址和 BJP target 的 split adder，用面积换前端预测/目标路径的隔离。两种写法的共同边界是: MEM/JALR 地址相关 RAW 必须在 dispatch 阶段解决，不能靠 EXU-local bypass 事后修正。因此地址加法器的输入必须非常克制，只接必要 forwarding/hold 数据，不接所有可能完成端的宽组合输出。

第四类是高扇出 CE/WE/reset 控制:

```text
stall/flush/hazard/control expression
  -> many pipeline valid/data FF CE
  -> payload register enable or reserve FIFO write enable
```

FPGA 上 CE/WE 控制经常是被低估的关键路径。一个很宽的 `if (stall || flush || hazard || ...)` 表达式，如果同时驱动大量 payload 寄存器，就会造成高扇出控制网。优化时应拆分 valid 和 payload:

- valid/ready/flush 决定“这一拍是否有语义有效数据”。
- payload 在无效时可以保持或作为 don't-care，不必所有位都被复杂 CE 控制。
- 大 payload 不要无意义 reset。

### 2.4 项目中的时序优化方法

#### 2.4.1 用寄存器边界切断跨模块组合链

时序收敛最有效的办法不是盲目加寄存器，而是把寄存器放在语义天然允许的位置。当前项目中的典型边界包括:

- `dispatch_pipe`: dispatch 发射决策之后，EXU 使用的 operand、控制位、commit-id、mem addr、bypass hit 等随流水打一拍。
- EXU result bank: ALU/LSU/MUL 结果写入 bank 后，后继 consumer 在 EXU 内部选择 bank 数据。
- WBU commit: 结果最终写回 GPR，并通过 `commit_id` 释放 HDU 记分牌。
- IF/ID 或 IFU pipe: 取指、预测和 decode 之间用 pipe 隔离，避免 PC、指令解码和执行级 redirect 形成长链。

错误的“加寄存器”会让性能直接退回慢路径。例如 load->branch 如果只是把 LSU data 到 BRU compare 打一拍，分支仍然要等 load 返回之后再等一拍，CoreMark 会明显掉分。正确做法是重新设计信息流，让性能热点不再依赖那条组合链。

#### 2.4.2 LSU hot cache 的拆分案例

LSU hot cache 是当前项目中最典型的“性能和时序同时处理”的实验案例。它说明了当 load-dependent branch 成为瓶颈时，应该优先设计局部、窄控制、可关闭的结构，而不是恢复 LSU->BRU 的长组合快路径。当前默认配置仍关闭 hot cache，本节主要讨论它的接口和时序拆分方法。

最直接但不可取的方案是:

```text
LSU tag/data hit
  -> dispatch/HDU 特殊放行 load-dependent branch
  -> BRU compare
  -> IFU redirect
```

这会把 LSU tag compare、data path、HDU RAW ready、dispatch issue、branch compare 和 IFU PC 控制连起来，时序风险非常大。

较优设计把 hot cache 拆成两半:

```text
dispatch:
  - 计算 DTCM cacheability
  - 计算 index/tag
  - 保存 tag/valid shadow
  - 提前判断 hit
  - 只把 lsu_hot_cache_hit 这个 1-bit 控制随 dispatch_pipe 传给 EXU

EXU LSU:
  - 只保存 data byte RAM
  - hit 时选择 hot data 作为 load read data
  - miss/fill/store 更新 data RAM
  - 通过 metadata 更新 dispatch tag/valid shadow
```

这个设计的关键点有三条:

1. dispatch 只做窄控制，不保存宽数据。
2. EXU LSU 只做数据，不再把 tag hit 反向送回 dispatch 组合控制。
3. dispatch 到 EXU 只传 `lsu_hot_cache_hit/way` 这类窄 sideband，hit 信息跟随同一条发射边界流动，不把 data 放进 dispatch payload。

因此 hot hit 的执行方式更像 EXU-local load bypass:

```text
normal_arvalid = read_req_valid && ... && !lsu_hot_cache_hit
axi_read_data  = lsu_hot_cache_hit ? lsu_hot_cache_rdata : M_AXI_RDATA
```

这不是“给 dispatch 一个组合 load data”，而是“让 LSU 当前这条 load 不再等待普通 AXI read response”。后续 sign/zero extend、writeback、HDU release、EXU-local bypass 仍走 LSU 原有路径。

历史高收益检查点效果是:

```text
baseline RV32IM CoreMark = 293.703007
TIMED_LOAD_RAW q_bjp     = 13806

hot cache 后:
TIMED_LOAD_RAW q_bjp     = 6673
CoreMark 提升约          = +10.99668
```

这个结果说明，轻量热点缓存没有解决所有 load latency，但在该检查点中精准击中了 CoreMark 中反复出现的 load-dependent branch 气泡。后续若约束提高到更小面积或更高 WNS，需要重新评估具体参数和收益，不能把该数据当作默认配置承诺。

#### 2.4.3 资源复用而不是复制逻辑

面积和时序优化经常互相牵制。复制逻辑有时能降低扇出，但也可能制造更多布局压力。当前项目更偏向使用受控资源复用:

- `shared_addr_sum` 复用 MEM 地址和 BJP target 地址加法。
- AGU 只处理访存类型、mask、对齐和异常，不重复做完整地址加法。
- DIV 状态机使用紧凑编码和比较/试减逻辑复用，避免一套大面积 one-hot 和重复比较。
- BPU 默认保持小表，通过静态偏置、agree 语义和 loop 小表提高收益密度。

资源复用要注意边界。`shared_addr_sum` 复用有效，是因为 MEM/JALR/branch 地址都可以在 dispatch 阶段随发射边界固化；增强 BPU split adder 也是同一边界内的替代实现，只是把目标地址和访存地址的组合锥拆开。但如果把 branch compare 也强行复用 ALU carry-chain，就可能把 bypass operand mux 和 IFU redirect 串成坏路径。也就是说，能复用的是“语义阶段一致、输出只进入寄存 payload”的逻辑，不是所有看起来相似的算术逻辑都应该复用。

#### 2.4.4 控制和数据分离

一个常见反例是用一个复杂条件同时控制 valid、payload、flush、stall 和 exception。更好的写法是:

```text
// 控制路径尽量窄，只决定 valid 或小控制位
payload_valid_next = accept && !flush;

// 宽 payload 在 accept 时更新；无效时保持或 don't-care
if (accept) begin
    payload_q <= payload_d;
end
```

在 Verilog/SystemVerilog 中，这表现为减少宽 payload 的复杂 CE；在 VHDL 中也是同样原则，避免一个很宽的 `if rising_edge(clk) then if complex_enable then payload <= ...` 控制大量数据寄存器。

当前项目中 `dispatch_pipe` 的设计思想也是让复杂选择尽量在 dispatch 内收敛，然后把已选择的 payload 寄存下来。后续 EXU 只消费 pipe 后的数据和少量 bypass 控制。

#### 2.4.5 不把 OOC synth 当最终闭合

许多负优化有一个共同特点: OOC synthesis 指标看起来中性或略好，但完整 alkaid_soc implementation 变差。原因是完整工程中会出现:

- 与 AXI/TCM/IFU 的真实布线距离。
- wrapper 和 IP 层级导致的布局约束。
- 高扇出控制网在 top-level 的实际负载。
- 多个中等路径聚类，而不是单条最差路径。

因此项目经验是:

1. OOC synthesis 可以作为快速筛选，发现明显负优化。
2. 不能用 OOC synthesis 接受最终方案。
3. 真正 checkpoint 必须看完整 post-route WNS、WHS、core LUT 和性能。
4. 阅读 timing 时要看 500 条路径聚类，而不是只看 worst path。

## 3. 流水线冒险解决的高效性

### 3.1 流水线边界和冒险处理角色

Alkaid 不是完整乱序处理器，也不是简单顺序五级流水。它更接近“单发射执行通路 + 有限乱序发射窗口 + commit-id 记分牌”的结构。理解冒险处理前，先要看清每一级负责什么:

```text
IFU / SBPU
  -> 取指、分支预测、PC 更新、flush 后重定向

IF/ID pipe + IDU
  -> 指令寄存、decode、寄存器堆读、立即数和控制总线生成

dispatch + HDU + wait-slot
  -> RAW/WAW/结构/顺序冒险判断
  -> 当前指令或 wait-slot 指令选择发射
  -> commit-id 分配
  -> dispatch forwarding / AGU shared_addr_sum
  -> EXU-local bypass source/bank 控制生成

dispatch_pipe
  -> 把已决定的 operand、地址、控制、commit-id、bypass sideband 打拍
  -> 隔离 dispatch 决策和 EXU 执行

EXU
  -> ALU / BRU / LSU / MUL / DIV / CSR 执行
  -> EXU-local bypass bank
  -> branch 校验、异常和 LSU 请求

WBU
  -> 多 FU 写回仲裁
  -> slot-level latest filtering 处理 WAW
  -> 写 GPR/CSR
  -> commit-id 释放 HDU
```

这套结构的关键点是: `dispatch` 决定“这条指令是否可以发射”，`dispatch_pipe` 决定“发射后的语义边界”，`EXU` 决定“局部执行级数据如何旁路”，`WBU` 决定“架构状态何时真正可见”。冒险处理不是单个模块完成的，而是这些模块共同维护几个不变量:

- 没有可用数据的 RAW consumer 不能进入会使用该数据的阶段。
- 已经确认可用的数据可以通过 forwarding 或 EXU-local bypass 提前消费，不必等 GPR 写回。
- 同一 rd 的多个 writer 可以重叠执行，但最终只有 latest writer 更新架构寄存器。
- flush/rollback 后，错误路径上的 wait-slot、scoreboard push、front-end halfword/prediction 状态不能继续生效。
- store、CSR、SYS、branch 等有顺序或控制语义的指令不能被年轻指令随意越过。

### 3.2 冒险处理总体原则

当前设计的冒险处理可以概括为“保守正确性边界 + 局部高收益加速”。

保守边界体现在:

- 仍然是单发射到 EXU，不做多发射。
- 只有一个 wait-slot，不做完整 ROB。
- branch、CSR、SYS、store、illegal 指令按 barrier 处理，不让年轻指令随意越过。
- LSU/IFU 使用真实同步 RAM/AXI 响应，不用 AR handshake 或同周期 read data 预判解除 RAW。
- MEM/JALR 地址一旦随 `dispatch_pipe` 固化，EXU-local bypass 不再修正地址。

高收益加速体现在:

- ALU->ALU、ALU->MUL、ALU->store-data 等短距离 RAW 使用 EXU-local bypass 或 dispatch forwarding。
- load->BRU/store-data/ALU 等热点通过 LSU release/bypass 缓解，必要时再用可选 hot cache 探索收益。
- MEM/JALR 地址 RAW 通过 dispatch forwarding / AGU hold 在发射前解决。
- `forward_hold` 覆盖 ALU/MUL 结果完成后、WBU commit 前的短窗口。
- WBU 用 latest filtering 处理 WAW，避免 issue 阶段因为同 rd writer 过度停顿。

可以把一个 producer 的生命周期看成:

```text
dispatch allocate commit-id
  -> HDU scoreboard entry valid
  -> result becomes bypass-visible or forward-visible
  -> WBU arbitrates completion
  -> GPR/CSR architectural writeback
  -> commit-id release
```

不同 consumer 可以在不同阶段被解除冒险:

| producer 状态 | consumer 是否可用 | 典型机制 |
| --- | --- | --- |
| 仅分配 commit-id，结果未产生 | 不可用 | wait-slot 或 stall |
| ALU 固定延时、bank 已预登记 | 下一拍 EXU consumer 可用 | EXU-local ALU bypass |
| LSU load 数据真实返回 | 下一拍或当前合适 consumer 可用 | LSU bank/release、可选 hot cache |
| ALU/MUL 完成但尚未 WBU commit | dispatch consumer 可用 | `forward_hold` |
| WBU commit 同拍 | dispatch/wait consumer 可用 | commit forwarding |
| GPR 已写回 | 后续普通读可用 | register file |

这个分层避免了两个极端: 一端是“所有东西都等 GPR 写回”，性能太差；另一端是“所有 FU data 都组合送回 dispatch”，时序和面积失控。

### 3.3 冒险类型和项目内处理策略

Alkaid core 中主要冒险可以分成五类。

| 冒险类型 | 例子 | 当前处理方式 |
| --- | --- | --- |
| RAW 数据冒险 | `add x3,...` 后 `add x4,x3,...` | HDU 检测 + EXU-local bypass / forwarding / wait-slot |
| RAW 地址冒险 | `lw x3,...` 后 `lw x4,0(x3)` 或 `jalr x3` | dispatch forwarding/AGU hold，不能靠 EXU bypass 修正 |
| load-dependent branch | `lw x3,...` 后 `beq x3,x0,...` | LSU direct/EXU bypass；hot cache 作为参数化补偿选项 |
| WAW 冒险 | 多条未提交指令写同一 rd | commit-id + latest 过滤/WBU 仲裁 |
| 控制冒险 | branch/JAL/JALR 预测错误 | SBPU 预测 + EXU BRU 校验 + flush/rollback |
| 结构冒险 | WBU/FIFO/LSU outstanding 满 | ready/stall、wait-slot、FIFO backpressure |

高效冒险解决不是“所有情况都旁路”，而是判断每类冒险的收益密度:

- 高频且短距离的 RAW 必须旁路，否则 IPC 直接下降。
- 低频或长延迟的 RAW 可以走 commit 慢路径，避免面积和时序爆炸。
- 地址类 RAW 必须在地址生成前解决，不能寄希望于 EXU 事后修正。
- 控制类 RAW 尤其危险，因为它可能直接连到 IFU redirect。

### 3.4 全旁路网络的收益和代价

理论上，可以建立一个全旁路网络:

```text
每个生产者结果 -> 每个消费者 operand mux
```

如果有 4 类生产者、6 类消费者、每个消费者 2 个 operand，每个数据宽度 32/64 bit，那么硬件代价不只是几个 mux:

- 每个 mux 都需要数据线、选择线和有效匹配。
- 每个生产者都要带 rd、commit-id、valid、类型信息。
- 每个消费者都要处理 flush、stall、WAW、x0、不同 XLEN。
- 控制命中信号还会影响 HDU ready、dispatch issue、wait-slot 唤醒。

在 FPGA 上，这样的网络会形成宽 LUT mux 和高扇出控制，面积和时序都会恶化。

当前项目的策略是“按消费者分类保留必要路径”。

#### ALU->ALU

这是基准场景。相邻 ALU RAW 如果还产生 qstall，说明旁路协议有问题。当前 ALU 结果通过 EXU-local bank 或等价结果寄存结构覆盖普通 ALU consumer:

```text
producer ALU writes result bank
  -> HDU/dispatch 在同拍允许 consumer 发射
  -> consumer 下一拍进入 EXU
  -> EXU operand mux 选择 bank data
```

release valid 必须与 bank write enable 同义。这样可以保证 consumer 进入 EXU 时数据已经稳定。

#### MEM/JALR 地址

MEM 和 JALR 地址不同于普通 ALU operand。它们依赖 dispatch 阶段的 `shared_addr_sum`:

```text
MEM  : rs1 + imm
JALR : rs1 + imm
```

地址一旦随 `dispatch_pipe` 进入 EXU，EXU-local bypass 无法再修正。因此这类 RAW 必须走 dispatch forwarding 或 AGU hold，而不是 EXU-local bypass。文档和统计中应统一称为 RAW relay，再细分为地址 forwarding 和执行级 bypass。

#### Branch compare

条件分支比较是性能热点，但也是时序高风险点。BRU compare 的结果会影响 jump/rollback/IFU redirect。当前原则是:

- 条件分支比较可以消费已稳定的 dispatch operand 或受控 EXU-local load bypass。
- 不把 LSU data 组合送回 dispatch 再立即做 branch compare。
- 不把 ALU carry-chain 比较结果直接串到 IFU 控制锥。
- 对 load-dependent branch，优先评估 LSU release/bypass 和 wait-slot 行为；若 profile 证明热点局部性足够，再用可选 hot cache 减少 load 等待，而不是恢复长组合快路径。

#### MUL/DIV/CSR

MUL、DIV、CSR 的策略更克制:

- 禁止把 `MUL/MULW` 塞进 ALU 做 `32x32` 组合乘法快路径。
- MUL 性能应从状态机相位、完成唤醒、forward_hold、WBU 冲突缓解中恢复。
- DIV/CSR 低频路径不应默认接入宽旁路网络。
- 若某条旁路命中少、CoreMark/Dhrystone 无收益，应删除或保持关闭。

### 3.5 HDU commit-id 记分牌与 wait-slot

HDU 的核心职责是记录未提交写回，并判断当前指令是否依赖其中某个生产者。当前设计使用有限 commit-id 槽位:

```text
fifo_valid[id]
fifo_latest[id]
fifo_rd_addr[id]
fifo_exu_type[id]
```

RAW 检测大致流程是:

1. 当前 rs1/rs2 和 scoreboard 中 latest producer 的 rd 比较。
2. 若命中，得到 `rs*_latest_id`。
3. 检查对应 producer 是否已经可以通过 ALU/LSU/MUL bank bypass 或 AGU forward 解决。
4. 若不能解决，则当前指令阻塞或进入 wait-slot。

wait-slot 的价值是避免流水线因为一个等待中的 consumer 完全停住。当前指令如果因为 RAW 暂时不能发射，但结构允许排队，就记录:

- rs1/rs2 ready 状态。
- 依赖的 commit-id。
- 已经可见的 operand 数据。
- 指令类型和写回信息。

之后 ALU/LSU/WBU commit 等结果到来时，可以唤醒或填充 wait-slot。这样既减少 stall，又避免把所有结果都当拍送进一个巨大的 dispatch mux。

更完整地看，HDU 和 wait-slot 有四个协同动作。

#### 3.5.1 commit-id 分配和释放

每条写非零 rd 的指令发射时，HDU 为它分配一个 commit-id，并在 scoreboard 中记录:

```text
fifo_valid[id]      = 1
fifo_latest[id]     = this writer 是否是该 rd 当前 latest
fifo_rd_addr[id]    = rd
fifo_exu_type[id]   = ALU/LSU/MUL/DIV/CSR/...
```

同拍 WBU commit 的 slot 可以被视作 free，flush rollback 也可以撤销上一拍错误路径 push。这样 commit-id 空间虽然有限，但不会因为已完成或被 flush 的旧项长时间占住。

WBU 完成某个 commit-id 后，HDU 清除对应 `fifo_valid`，并清掉相关 bypass-bank valid。这个释放是后续 RAW 检测从“生产者未完成”变成“可读 GPR 或提交前递”的关键。

#### 3.5.2 RAW 检测和 ready 判定

HDU 先找 source register 对应的 latest writer:

```text
rs1_latest_id = newest valid slot whose rd == rs1
rs2_latest_id = newest valid slot whose rd == rs2
```

然后判断该 producer 是否已经可被提前消费:

```text
ALU producer:
  fifo_alu_bank_valid[latest_id] 或本拍 ALU bank write

LSU producer:
  lsu_load_bypass_i 与 commit-id 命中
  或 fifo_lsu_bank_valid[latest_id]

MUL producer:
  mul_bypass_i 与 commit-id 命中
  或 fifo_mul_bank_valid[latest_id]

MEM address rs1:
  agu_forward_valid[latest_id]
```

如果源寄存器命中未完成生产者，且没有任何可用前递路径，则 `rs*_dep_blocked` 置位，当前指令不能直接发射。Dispatch 可以把它捕获到 wait-slot，或者因为结构冒险或顺序约束直接暂停。

#### 3.5.3 wait-slot 的捕获和发射优先级

wait-slot 是一个一项队列，用来保存“当前暂时不能发射，但可能很快 ready”的指令。它保存的不只是指令本身，还保存该指令当时的冒险上下文:

```text
wait_valid
wait_dec_info_bus / wait_dec_imm / wait_dec_pc / wait_inst
wait_rs1_rdata / wait_rs2_rdata
wait_rs1_ready / wait_rs2_ready
wait_rs1_dep_id / wait_rs2_dep_id
wait_reg_waddr / wait_reg_we
wait_ex_info_bus
prediction metadata
```

发射选择遵守 older-first:

```text
if (wait_valid && wait_ready) begin
    issue wait-slot instruction
end else if (current_can_issue && current_can_bypass_wait) begin
    issue current instruction
end else begin
    stall or capture current into wait-slot
end
```

wait-slot ready 时优先发射，保证被排队的旧指令不会被年轻指令长期饿死。只有 wait-slot 不 ready，且当前指令不被 wait-slot 的目的寄存器、顺序语义或 barrier 约束时，年轻当前指令才允许先发射。

#### 3.5.4 wait-slot 唤醒和填数

当 ALU/LSU/MUL/WBU commit 结果到达时，dispatch 会检查它是否匹配 wait-slot 的依赖 commit-id:

```text
wait_rs1_dep_id == producer_commit_id
wait_rs2_dep_id == producer_commit_id
```

若匹配且该 consumer 类型允许用这类数据，则:

- 设置 `wait_rs*_ready`。
- 对需要 dispatch forwarding 的 operand，填入 `wait_rs*_rdata`。
- 对走 EXU-local bypass 的 operand，生成 `bypass_src/bank` sideband，而不是把宽数据送回 dispatch。
- 对 MEM address rs1，可用 AGU forward hold 填入地址 base。

这样 wait-slot 不只是“等一拍再试”，而是一个小型依赖保存和唤醒点。它让短 RAW 不必停住整个前端，同时避免完整乱序队列的面积和复杂度。

### 3.6 WAW 和 WBU latest filtering

WAW 冒险的例子:

```text
mul  x5, x1, x2   // older, latency longer
add  x5, x3, x4   // younger, latency shorter
```

如果 issue 阶段直接因为同 rd WAW stall，很多可并行工作会被堵住。当前设计把 WAW 从 issue 侧移到 WBU 侧处理:

```text
dispatch/HDU:
  - 允许同 rd younger writer 分配新的 commit-id
  - 新 writer 成为该 rd 的 latest
  - older 同 rd slot 的 latest 标志被清掉

WBU:
  - 每个完成结果仍携带 commit-id 和 rd
  - 若 wb_slot_latest[commit_id] 为 1，则写 GPR
  - 若该 commit-id 已不是 latest，则只释放 commit-id，不写 GPR
```

这样可以保证最终架构寄存器看到的是最新 writer 的值，同时不让 older long-latency writer 阻塞 younger writer 发射。这个策略比“全寄存器 WAW queue”轻得多，适合当前有限乱序窗口。

它的正确性边界是:

- 同 rd 的 younger writer 分配时，必须清除 older same-rd 的 latest。
- stale writer 完成时不能写 GPR，但仍要释放 HDU slot，否则 scoreboard 泄漏。
- RAW consumer 查找的是 latest writer，不应错误依赖已经被更新覆盖的 older writer。
- flush/rollback 时，错误路径刚分配的 writer 必须撤销，否则会错误清掉正确路径 latest。

这个设计也解释了为什么 `commit-id` 是模块间接口的核心。EXU/WBU/HDU 不只是传 `rd` 和 `data`，还必须传 `commit_id`，否则无法区分“同一个 rd 的第几次写”。

### 3.7 `forward_hold` 的作用边界

`forward_hold` 是 dispatch 内的前递保持结构。它解决的问题是:

```text
生产者结果已经完成
但 WBU commit 还没有发生
而 direct forwarding 的完成脉冲已经错过
```

当前 `forward_hold` 保存 ALU/MUL 结果，不保存 LSU/CSR 结果。原因不是 LSU/CSR 不能保存，而是统计和 PPA 表明:

- LSU 写入 `forward_hold` 的命中收益很低或无收益。
- LSU load-use 的关键收益应通过 LSU direct forwarding、EXU-local load bypass 和 wait-slot 唤醒解决；hot cache 只在 profile/PPA 同时支持时开启。
- CSR 相关 RAW 低频，走 commit 慢路径更划算。

这个边界非常重要。`forward_hold` 属于 dispatch forwarding，不是 EXU-local bypass。它不能被拿来命名或替代 EXU 内部的 `*_pass_op*` 控制。

### 3.8 load-dependent branch 瓶颈分析

同步 RAM 恢复后，CoreMark 中最明显的性能瓶颈是 load-dependent conditional branch。基线统计:

```text
CoreMark        = 293.703007
cycles          = 401220
IPC             = 0.7979
TIMED_LOAD_RAW  q_bjp = 13806
CRC             = 0xe714
```

`q_bjp` 表示条件分支因为依赖前序 load 结果而进入 queue stall 的次数。它不是普通 load-use 的全部，而是其中最影响控制流的一类:

```text
lw   x10, 0(x8)
beq  x10, x0, .Lexit
```

如果 `beq` 等待 load 返回，前端无法及时知道是否 redirect，流水线容易出现一串气泡。旧 fast-response 模型中，同周期读响应掩盖了这个问题；同步 RAM 恢复后，真实 latency 暴露出来。

直接恢复 LSU->BRU 快路径会带来严重时序风险。因此项目尝试了可选 hot cache:

- 首次 load 仍走正常同步 RAM/AXI read。
- 返回数据填入 EXU LSU data RAM。
- dispatch 记录 tag/valid shadow。
- 后续相同 DTCM beat 的 load 在 dispatch 阶段 hit。
- EXU LSU 当前周期用 hot data 完成 load。
- dependent branch 通过原有 LSU load result release/bypass 解除等待。

性能结果:

```text
TIMED_LOAD_RAW q_bjp: 13806 -> 6673
```

这说明 load-dependent branch 中有大量来自小工作集或热点地址。轻量 cache 不需要完整 D-cache 的容量和一致性复杂度，就能消除超过一半的该类停顿。

### 3.9 控制冒险和分支预测器的缓解效率

分支预测器解决的是控制冒险。它的收益来自减少 fetch redirect 和 flush，但代价是 IFU 前端面积、预测路径时序和训练路径复杂度。

当前项目中有一个重要经验: 预测算法必须先用 profile 驱动，不能凭直觉扩表。

以静态策略分析为例，CoreMark profile 曾显示:

```text
前向条件分支总数: 34866
前向 taken:       10517
前向 taken 率:    30.16%

前向 BNE taken:   1569 / 1984  = 79.08%
前向 BGEU taken:  3333 / 4246  = 78.50%
前向 BEQ taken:   4820 / 26418 = 18.25%
```

这个统计给出的结论是:

- 不能把所有前向分支都预测 taken。
- 前向 BEQ 如果预测 taken，会制造大量 rollback。
- 前向 BNE/BGEU 明显适合作为静态 taken 特例。

因此静态偏置可以写成:

```text
predict_taken = branch && (backward || forward_bne || forward_bgeu)
```

之后 `agree BHT` 学习“是否同意静态偏置”，而不是简单学习 taken/not-taken。这种方式在小表下更有效，因为静态偏置已经捕获一部分结构规律，BHT 只需要学习例外。

loop predictor 的作用也类似: 它不是替代 BHT，而是专门修正循环最后一次退出。一个普通 2-bit 计数器会倾向于把稳定循环回边预测 taken，但退出那次经常错；小型 loop predictor 用 trip count 和 confidence 捕捉“第几次退出”。

two-level history predictor 则用于方向相关模式，但必须参数化:

- history entries。
- history bits。
- PHT entries。
- selector。

参数化的意义不是让默认配置尽可能大，而是允许在 CoreMark、Dhrystone、ISA smoke 和 Vivado PPA 之间寻找合适点。如果某个参数扩大只提升单点 CoreMark，却把 IFU/SBPU 路径推到 WNS 边缘，就不应作为默认。

控制冒险的处理链路可以看成:

```text
IFU/SBPU:
  - 根据 PC 和轻量 predecode 给出 pred_taken / pred_target
  - 顺序取指或预测跳转

dispatch_pipe:
  - 携带 prediction metadata、PC、inst_len_2、GHR snapshot 等 sideband

EXU/BRU:
  - 用真实 operand 计算 branch_taken / real_target
  - 对比预测方向和目标
  - 产生 rollback / flush / BPU update

ctrl/IFU:
  - flush 错误路径 pipe 和 wait/front-end state
  - PC 重定向到真实目标或顺序地址
```

这里最重要的设计边界是: 预测可以错，但纠错必须精确；纠错路径不能把迟到数据和大预测 mux 直接串成前端关键路径。因此 BPU 可以保留小表和局部 target cache，但不能把“为了少错几次”的复杂 target select、history update 或 target miss 校正无条件塞进 IFU PC CE。

flush 时还必须清理错误路径状态:

- IFU C halfword pending / fetch buffer。
- IF/ID 和 dispatch_pipe valid。
- wait-slot 中来自错误路径的 instruction。
- HDU 上一拍错误路径 push。
- BPU training 使用的 GHR/pred metadata。

这也是为什么 branch/CSR/SYS/store 被当作 barrier 或 ordered instruction 处理。没有 ROB 的情况下，控制流和全局状态相关指令必须更保守。

### 3.10 结构冒险和反压

结构冒险不是寄存器相关，而是某个硬件资源暂时不能接收新工作。Alkaid 中常见结构冒险包括:

| 资源 | 结构冒险来源 | 处理方式 |
| --- | --- | --- |
| HDU commit-id slots | 未完成写者过多 | `fifo_full` 阻止新写者发射 |
| WBU write port | 多 FU 同拍完成 | WBU 仲裁 + ALU/MUL 小 FIFO |
| LSU input/read/write FIFO | 未完成加载/存储请求占满队列 | LSU ready/stall 反压 Dispatch/EXU |
| MUL/DIV | 多周期功能单元尚未接收新请求 | `mul_stall_flag` / `div_stall_flag` 保持流水载荷 |
| IFU request/inst FIFO | 未完成取指请求过多或下游暂停 | IFU PC 暂停 / buffer hold |
| dispatch wait-slot | 已有等待项尚未就绪 | 当前指令不能再捕获，必要时暂停 |

结构冒险要和 RAW 冒险分开分析。例如 `lw` 后的 `beq` 可能因为 RAW 等 load data，也可能因为 LSU FIFO 满无法发出 load，还可能因为 IFU redirect 造成前端气泡。性能计数里要分别看 `raw`、`waitfull`、`struct`、`bywait`、`qstall`，不能只看总 stall。

处理结构冒险的原则是:

- ready/stall 必须能冻结 payload，不能让 valid 和 data 半更新。
- FIFO full/empty 不能靠牺牲 depth/outstanding 简化，除非有独立 PPA 和性能证据。
- 多周期 FU stall 必须冻结与其相关的 request 和 commit-id，避免同一指令重复发射或丢失。
- WBU backpressure 不能反向破坏 EXU-local bypass 的数据稳定性；必要时 EXU stall 保持 bank 数据。

### 3.11 仿真迭代如何指导优化

当前项目的性能优化依赖统计闭环。常用指标包括:

| 指标 | 关注点 |
| --- | --- |
| `CoreMark Iterations/Sec` | 总体性能 |
| `cycles / IPC` | 是否真的减少周期或只是改变计数口径 |
| `CRC` | 功能正确性 |
| `TIMED_LOAD_RAW q_bjp` | load-dependent branch 停顿 |
| `BRANCH_METRIC` | 分支预测、rollback、JAL/JALR |
| `BRANCH_PROFILE` | 前向/后向、类型分布 |
| `FORWARD_HOLD_METRIC` | holding 结构是否有实际命中 |
| ISA smoke cycle | 单类指令或冒险是否退化 |

一个有效优化通常要满足三点:

1. 目标指标改善。例如某个 hot cache 检查点使 `q_bjp` 明显下降。
2. 总体指标改善。例如 CoreMark 提升且 IPC 上升。
3. 功能和 PPA 不破坏。例如 CRC 正确，ISA smoke PASS，Vivado WNS/LUT 达标。

反过来，如果某个路径命中统计很低，就不应该为了它保留宽旁路。例如 LSU 写入 `forward_hold` 的实验命中为 0 或无收益，就应删除；DIV/CSR direct bypass 若没有明显性能收益，也应保持关闭。

### 3.12 典型冒险处理例子

#### 3.12.1 ALU->ALU RAW

```text
add x5, x1, x2
sub x6, x5, x3
```

期望行为:

```text
add 分配 commit-id A
add 结果写 ALU bypass bank
HDU 看到 sub.rs1 依赖 A，但 A 的 ALU bank ready
sub 可以在 add 写 bank 同拍发射
sub 下一拍进入 EXU，从 ALU bank 取 x5
```

这个路径是 RAW relay 的基准。若 ALU->ALU 还出现 qstall，通常说明 HDU bank valid、dispatch bypass sideband 或 EXU mux 选择有问题。

#### 3.12.2 load->branch RAW

```text
lw  x5, 0(x1)
beq x5, x0, target
```

期望行为:

- 若 load 数据尚未真实返回，branch 不能靠 AR handshake 预放行。
- 若 LSU result bank 或 hot cache hit 使数据真实可用，HDU/dispatch 可以放行 branch。
- branch operand 在 EXU/BRU 本地通过 LSU bypass data 参与 compare。
- compare 结果只在 EXU/BRU 产生 redirect，不把 LSU data 送回 dispatch 形成组合快路径。

这个例子解释了 hot cache 的合理价值边界: 它不是提前猜 load，而是让重复热点 load 在 EXU LSU 内部真实命中，从而让 branch 的 RAW 更早变成 ready。若 workload 热点不稳定或 PPA 约束更紧，则应保持关闭。

#### 3.12.3 load->MEM address RAW

```text
lw x5, 0(x1)
lw x6, 8(x5)
```

这是地址类 RAW。第二条 `lw` 的地址必须是 `x5 + 8`，而 MEM 地址在 dispatch 的 `shared_addr_sum` 形成并随 pipe 固化。当前推荐处理是:

```text
wait until x5 is available to dispatch forwarding / AGU hold
  -> compute shared_addr_sum
  -> issue MEM with correct registered address
```

不推荐再用 EXU late MEM address correction，因为那会把地址加法、LSU decode、misalign 和 bypass data 放进同一条后段时序路径。

#### 3.12.4 WAW overlap

```text
mul x5, x1, x2
add x5, x3, x4
add x6, x5, x7
```

处理逻辑:

- `mul x5` 分配 commit-id A，成为 `x5` latest。
- `add x5` 分配 commit-id B，清掉 A 的 latest，B 成为 `x5` latest。
- `add x6,x5,x7` 应依赖 B，而不是 A。
- 若 A 晚完成，WBU 发现 A 不是 latest，只释放 A，不写 GPR。
- B 完成后写 GPR，并释放 B。

这样既允许 long-latency older writer 和 younger writer 重叠，又保证后续 reader 看到的是 latest 语义。

#### 3.12.5 barrier 阻止错误越过

```text
lw   x5, 0(x1)
csrw mstatus, x6
add  x7, x8, x9
```

即使 `add` 与 `lw`/`csrw` 没有普通 RAW，也不能随意越过 CSR side effect。当前 dispatch 把 CSR/SYS/store/illegal 作为更保守的 barrier，branch 也带有 ordered 限制。没有 ROB 的情况下，这是保持异常、CSR、内存和控制流语义简单可靠的必要取舍。

### 3.13 冒险优化中的反模式

以下写法在 CPU RTL 中很常见，但在当前项目中应尽量避免。

#### 反模式 1: 用尚未稳定的数据提前放行

```text
LSU AR handshake
  -> 预测 load 下一拍会返回
  -> HDU 提前认为 RAW ready
```

这违反同步 RAM/AXI 响应语义。正确策略是 release valid 等价于结果 bank write enable，或者通过 hot cache 这种已缓存数据的结构提供真实可用数据。

#### 反模式 2: 把所有结果都送回 dispatch

```text
ALU/LSU/MUL/CSR/WBU data
  -> dispatch 大 mux
  -> 所有 rs1/rs2 consumer
```

这会拉长 dispatch 组合路径。正确策略是只为必须在 dispatch 阶段确定的地址类 operand 使用 forwarding，其余执行级 operand 尽量走 EXU-local bypass 或 commit 慢路径。

#### 反模式 3: 为了省面积复用错误的 carry-chain

```text
BRU equality / less-than
  -> 复用 ALU SUB/SLT carry result
```

如果这个结果又被 bypass operand 控制和 IFU redirect 使用，就可能形成更长路径。面积减少不一定等于时序改善。

#### 反模式 4: 无脑扩大预测表

```text
BHT 32 -> 512
PHT 128 -> 1024
RAS 2 -> 32
```

大表可能降低 mispredict，但也可能增加 LUT/FF/RAM、tag compare、mux 和 PC critical path。当前默认策略是小表、高收益偏置、profile 证明。

## 4. 模块接口兼容性

虽然本报告重点是时序和冒险，但这些优化最终都要通过模块接口落地。接口兼容性不是简单的端口位宽匹配，而是时序、功能和参数语义同时一致。

### 4.1 统一 valid/ready/stall/flush 规范

所有流水接口都应遵守以下原则:

- `valid` 表示 payload 语义有效。
- `stall` 表示本级保持，不应让后级观察到半更新 payload。
- `flush` 清除语义有效性，payload 可保持或 don't-care。
- 宽 payload 不应被复杂 flush/stall 表达式反复清零。
- 若 producer 输出 `valid`，与其配套的 `rd/data/commit_id/type` 必须同周期稳定。

对 Verilog/SystemVerilog:

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        valid_q <= 1'b0;
    end else if (flush) begin
        valid_q <= 1'b0;
    end else if (accept) begin
        valid_q <= valid_d;
    end
end

always_ff @(posedge clk) begin
    if (accept) begin
        payload_q <= payload_d;
    end
end
```

对 VHDL 也是同样思想: reset 和 flush 优先处理 valid，小心避免让几十位或上百位 payload 都被同一个复杂控制网驱动。

### 4.2 commit-id 语义必须跨模块一致

HDU、dispatch、EXU、WBU 之间共享 commit-id。必须保证:

- dispatch 分配的 commit-id 与后续 EXU/WBU 返回一致。
- release valid 与对应结果真实可用一致。
- WBU commit 清除 HDU 槽位时，不能清掉更新的 latest producer。
- flush/rollback 对上一条 push 的撤销语义明确。
- bypass bank id 和 commit-id 不混用。

例如 ALU/LSU bypass release 的原则是:

```text
release valid == result bank write enable
```

如果 WBU backpressure 导致写回未被接收，EXU stall 会冻结 pipeline，使 bank 数据保持；因此 release 不需要额外等待 WBU ready。反之，不能用尚未写入 bank 的预判信号 release。

### 4.3 dispatch 到 EXU 的接口边界

dispatch_pipe 应传递已经决定好的执行 payload:

- operand 数据或 operand 基值。
- FU request/type。
- `commit_id`、rd、reg_we。
- MEM 地址、访存类型、mask。
- BJP target、预测信息。
- EXU-local bypass hit/bank 控制。
- `lsu_hot_cache_hit` 等窄控制位。

不应传递宽的“未决组合选择问题”。例如 hot cache 只传 `lsu_hot_cache_hit`，不传 data；BRU compare 不应再回头依赖 dispatch 当拍重新选择的 LSU data。

### 4.4 LSU hot cache 的 metadata 接口

hot cache 的接口兼容性体现在 dispatch shadow 和 EXU data body 的一致性:

```text
dispatch -> EXU:
  lsu_hot_cache_hit

EXU -> dispatch:
  lsu_hot_cache_ready
  lsu_hot_cache_meta_valid
  lsu_hot_cache_meta_addr
  lsu_hot_cache_meta_clear
```

其中:

- `ready` 保证 EXU LSU 内部没有 outstanding/split/atomic/read-after-write 风险。
- `hit` 只说明 dispatch tag/valid shadow 命中，且 ready 允许 load 走 hot path。
- `meta_valid` 表示 EXU data RAM 已更新，dispatch 可以更新 tag/valid shadow。
- `meta_clear` 表示 atomic 或 partial store miss 等情况需要保守清空 shadow。

这个接口的设计避免了两个常见错误:

1. dispatch 保存宽 data，导致发射级数据 mux 变大。
2. EXU tag hit 反向控制 dispatch，当拍形成 LSU->dispatch 组合路径。

### 4.5 参数从 config 到 SoC/IP 的一致性

性能调参参数必须从配置层贯通到顶层和 Vivado IP GUI:

```text
make.conf / Vivado parameter
  -> config.svh
  -> alkaid_soc_top
  -> core_top
  -> ifu / sbpu / dispatch / exu / exu_lsu
```

例如:

- `ENABLE_LSU_HOT_CACHE`
- `LSU_HOT_CACHE_DEPTH`
- `BPU_BHT_ENTRIES`
- `ENABLE_BPU_LOOP_PRED`
- two-level history predictor 参数。
- JALR target cache / RAS 参数。
- memory init 参数。

接口兼容性的要求是:

- RTL 默认值、`make.conf` 默认值、Vivado IP 默认值一致。
- RV32/RV64、C/A/Zb 等配置通过 generate 隔离。
- 关闭某功能时，不应留下宽 mux、无用寄存器或伪常量控制影响另一配置。
- GUI 名称要准确，避免“相关预测”这类容易和数据相关/RAW 相关混淆的表述。

## 5. 优化历程、重大案例与经验

本节把过去几轮优化按时间线和结构主题串起来。它不是简单列 commit，而是说明每次 PPA 改动背后的判断: 我们看到了什么路径或 metric，为什么选择某种微结构，保留了什么，回退了什么，以及这些经验如何迁移到后续 RTL 优化。

### 5.1 总体优化路线

Alkaid 这轮优化大致经历了六个阶段。

| 阶段 | 主要目标 | 核心手段 | 代表结果 |
| --- | --- | --- | --- |
| 旧 fast-response 高性能阶段 | 先证明冒险/旁路结构能跑出性能 | `forward_hold`、ALU/LSU direct forwarding、小型分支预测 | CoreMark `329.919763`，仅作性能参考，不能作为时序结论 |
| 同步 RAM 恢复阶段 | 消除不真实的同周期 read response | IFU/LSU 只消费已记录请求的后续响应，保持 outstanding | CoreMark 回落到 `295.928030`，但语义真实 |
| 面积优先阶段 | 在真实同步 RAM 下压回 CORE LUT | 裁剪低收益 bypass/forwarding、压缩 WBU/DIV、保持小 BPU | DIV/CSR 裁剪后 OOC `5073 -> 4919 LUT` |
| C/A 扩展收敛阶段 | 新增 C/A 功能同时不破坏 RV32IM | generate 隔离、two-stage C decode、裁剪 BPU/BRU 快路径 | C/A full impl `4722 LUT`，WNS `+0.306ns`，CoreMark `289.137675` |
| RV32IM/非对齐 timing-first 阶段 | 宏开启功能仍保持 baseline 性能和 route WNS | 读 500-path 聚类，做 bypass mux 关联写法优化 | misaligned macro-on `4180 LUT`，WNS `+0.610ns`，CoreMark `293.703007` |
| hot-cache 实验阶段 | 在不恢复长快路径的前提下探索 load->branch 补偿 | dispatch tag shadow + EXU data-only hot cache | 历史检查点 CoreMark `304.699687`，`q_bjp 13806 -> 6673`；当前默认关闭，严格 PPA 下需重新证明收益 |

这条路线里有一个贯穿始终的取舍: 不能再用不真实的 read-through RAM 或 LSU->BRU 组合快路径换性能。性能必须来自真实同步延迟下仍成立的结构，例如局部 bypass、wait-slot、前置地址生成、小表预测和热点数据保持。

### 5.2 旧 fast-response 候选给我们的启发

旧 fast-response 候选只能作为性能和冒险结构参考，不能作为有效 PPA checkpoint。它当时只同步了 core 侧部分设计，没有建立完整同步 RAM 读模型，IFU/LSU 仍然借用了同周期响应或等价快路径。因此旧流程里看到的实现时序结果不代表真实 FPGA 约束下的表现；在后来恢复完整同步 RAM 和 alkaid_soc 真实工程口径后，这类设计的实际时序表现非常差。

旧候选在性能上曾经达到:

```text
CoreMark = 329.919763
cycles   = 362981
IPC      = 0.8807
CRC      = 0xe714
```

这个点的价值不是“可以回去用”，而是帮我们识别高收益结构:

- `forward_hold=2` 只保持 ALU/MUL 结果，覆盖完成到 commit 之间的短窗口。
- ALU/LSU direct forwarding 能显著降低 RAW 气泡。
- WBU latest filtering 比全局 WAW stall 更有性能收益。
- 小型分支预测已经足够覆盖 CoreMark 的主要控制流热点。

但这个点建立在旧 fast-response/旧口径基础上。后来统一同步 RAM 后，IFU/LSU 不能在发出地址当拍拿到数据，旧候选中的若干性能路径变成不可接受的伪延迟优化。因此我们只保留“哪些冒险值得优化”的经验，放弃旧时序结论和“同周期响应”的实现假设。

这个阶段还留下一个重要反例: 直接缩小 IFU/LSU outstanding 来简化同步 RAM 控制是错误方向。同步 RAM 已经引入真实一拍延迟，如果再把 outstanding 收窄，前端和 LSU 吞吐会被二次惩罚。后续规则固定为: 删除 fast response 时，不能顺手阉割 IFU/LSU 4-entry 请求/跟踪能力。

### 5.3 从同步 RAM 回落中恢复性能

同步 RAM 恢复后的一个基准点:

```text
CoreMark = 295.928030
cycles   = 407708
IPC      = 0.7837
CRC      = 0xe714
```

这个分数比旧高性能点低很多，但它更接近真实 FPGA 行为。此后优化的核心问题变成:

```text
怎样在真实 read latency 存在时，尽量不让 consumer 多等?
```

我们做了三类恢复。

第一类是保留固定延时 ALU 的紧邻 RAW:

```text
ALU producer 写 result bank / last_result_reg
  -> HDU 同拍释放 ALU consumer
  -> consumer 下一拍进入 EXU
  -> EXU-local mux 选择稳定数据
```

这条路径的关键是 release valid 与 bank write enable 同义。它不依赖 WBU ready，也不把 ALU result 再送回 dispatch 做大 mux。WBU backpressure 时，EXU stall 会冻结 pipe，使 bank 数据保持有效。

第二类是把 MEM/JALR 地址保留在 dispatch 侧解决。地址类 RAW 与普通执行级 operand 不同，地址一旦随 `dispatch_pipe` 发往 EXU，后面不能再靠 EXU-local bypass 修正。因此 `shared_addr_sum` 成为一个必要的前置资源:

```text
MEM/JALR rs1 forwarding or hold
  -> shared_addr_sum = rs1 + imm
  -> dispatch_pipe.mem_addr
  -> LSU/JALR 使用已寄存地址
```

第三类是用 wait-slot 吸收短期不可发射的 consumer。与其让 dispatch 停在当前指令上，不如把等待信息、commit-id、已 ready operand 和指令 meta 记录下来。后续 ALU/LSU/WBU 结果到来时，wait-slot 可以被唤醒。这比把所有完成数据当拍送进 dispatch 宽 mux 更稳。

### 5.4 面积优化案例: 裁掉低收益 forwarding 和 DIV 冗余

面积优化最容易犯的错误是无差别删除性能路径。我们这轮采用的是 metric 驱动裁剪。

CSR direct forwarding、dispatch result cache、wait-slot 直达唤醒曾经占用一批控制和 mux 资源，但 CoreMark 中 CSR RAW 并不是主要瓶颈。关闭后:

```text
CoreMark = 291.293810
cycles   = 413911
IPC      = 0.7722
CRC      = 0xe714
OOC LUT  = 5168 -> 5073
```

这说明 CSR 相关 RAW 可以退回 commit 慢路径。这里的经验是: “低频正确性路径”不等于“需要低延迟旁路路径”。CSR 结果当然要正确写回，但不一定要参与 dispatch 侧的大前递网络。

DIV 也是类似逻辑。`div.sv` 从 one-hot 状态机改成 2-bit binary，试减法复用 borrow 位替代独立 `trial_remainder >= divisor` 比较，并删除 `dividend < divisor` 提前退出分支。`exu_div.sv` 也删除低频 DIV 请求等待 buffer，DIV 忙或写回未接收时用现有 stall 保持请求。

结果:

```text
CoreMark = 291.293810
cycles   = 414180
IPC      = 0.7735
CRC      = 0xe714
OOC LUT  = 5073 -> 4919
u_div/exu_div roughly 542 -> 387 LUT
```

这个优化牺牲了连续 DIV 吞吐和少量低值 DIV latency，但 CoreMark 对 DIV 不敏感。它是一个典型面积优化范式:

```text
先确认低频
  -> 再压缩状态和比较逻辑
  -> 保留协议正确性
  -> 用 benchmark 验证性能没有越线
```

### 5.5 AGU 和 MEM 地址路径: 资源复用不是盲目复制

AGU/MEM 地址路径经历过多次试探。早期试图把更多 AGU 逻辑留在 EXU，或者保留 load-use late MEM address correction。这样看起来可以让 dispatch 简单一些，但 Vivado 路径显示 DTCM/LSU 数据和地址控制会绕回 dispatch/HDU CE，route 后路径变得很差。

这里的 `load-use late MEM address correction` 指一个历史过渡设计，不是当前推荐结构。它出现的背景是: 我们把普通 MEM 地址生成前移到 dispatch 的 `shared_addr_sum` 后，大多数 load/store 地址都会在发射时算好并随 `dispatch_pipe.mem_addr` 寄存进入 EXU。但有一种特殊 load-use 场景比较尴尬:

```text
lw   x5, 0(x1)
lw   x6, 8(x5)
```

第二条 `lw` 的 base register 是第一条 load 的结果。按照当前干净边界，第二条 MEM 地址必须在 dispatch 阶段算出:

```text
mem_addr = rs1 + imm
```

但此时 `x5` 还没从 LSU 返回。最保守的做法是让第二条指令在 dispatch/wait-slot 中等到 load result 可见，然后再用 `shared_addr_sum` 正确求址。这条路语义最清楚，但会损失一部分 load->MEM 性能。

`late MEM address correction` 当时就是为了少等这一类气泡而出现的折中。它允许某些 MEM 指令先带着“旧的或占位的 dispatch 地址”进入 EXU，再在 EXU/LSU 侧利用刚返回的 load bypass 数据重新修正地址:

```text
dispatch:
  - 先发射 MEM consumer
  - dispatch_pipe 仍携带 mem_addr / imm / pass control

EXU/LSU late correction:
  - 检测 mem_pass_op1 或 current_mem_lsu_next_pass_op1
  - 用 LSU/ALU 刚可见的 rs1 数据替换原 base
  - 重新形成 corrected_mem_addr = bypass_rs1 + imm
  - LSU 使用 corrected_mem_addr
```

它和 EXU-local bypass 很像，但本质上更危险，因为 MEM 地址不是普通 ALU operand。普通 ALU operand 到 EXU 后再 mux 选择 bank data 是局部行为；MEM 地址会继续影响 LSU read/write request、misalign 判断、CLINT/APB/DTCM decode、store mask 和后续控制。这样一来，late correction 会把 load data、bypass select、地址加法、LSU 控制和外设/TCM decode 放进同一个后段组合锥。

因此这个设计虽然能补一部分性能，却破坏了我们后来确立的边界:

```text
MEM/JALR 地址 RAW:
  必须在 dispatch/shared_addr_sum 侧解决
  地址随 dispatch_pipe 固化
  EXU/LSU 不再重新修正地址

ALU/BRU/store-data operand RAW:
  可以在 EXU 内部用 bank bypass 解决
```

它的历史作用是帮助我们确认“load 结果作为 MEM base 地址”确实有性能价值，但后续 500-path 和 route 现象说明，这个补偿路径会让地址/控制压力重新回到 EXU/LSU/dispatch 边界。最终我们选择删除 late correction，接受少量 load->MEM 性能损失，并用更小、更干净的结构补偿性能，例如 loop predictor 和后来的 hot cache，而不是把地址加法重新搬回 EXU。

后来 `7fc15e5` 把正常 AGU packet 前移到 dispatch:

```text
dispatch:
  - mem_addr
  - store mask
  - store data packet
  - misalign sideband

dispatch_pipe:
  - 寄存完整 MEM packet

EXU/LSU:
  - 使用已寄存 packet
  - 不重新走完整地址加法
```

`31500c9` 进一步删除 EXU 侧 load-use late MEM address correction，使 `exu_lsu.mem_addr_i` 只来自 `dispatch_pipe.mem_addr_o`。代价是部分 load-use MEM 场景性能下降，需要用很小的 loop predictor 把分数补回:

```text
CoreMark = 291.076751
cycles   = 415602
IPC      = 0.7708
CRC      = 0xe714
```

这个案例很适合说明“资源复用的边界”。`shared_addr_sum` 复用 MEM/JALR/branch target 地址加法是合理的，因为这些地址都能在 dispatch 阶段形成并被 pipe 固化。相反，把 branch compare 也拉去复用 ALU carry-chain，或者把 MEM 地址重新搬回 EXU late correction，就会把数据旁路、地址加法和全局控制搅在一起。

### 5.6 C/A 扩展案例: 把 IFU 对齐和 RVC 解压拆成两段

C 扩展最开始的直觉实现是 IFU 一拍完成:

```text
fetch_data
  -> halfword select
  -> pending upper mux
  -> cross-word concat
  -> compressed length detect
  -> rvc_decompressor large case
  -> inst_o / valid / stall / PC control
  -> IF/ID pipeline
```

这条路径同时承担取指对齐、拼接、长度判断、C 解压和 PC/control 生成，组合锥太大。后续改成 two-stage C 处理:

```text
stage 1: ifu_c_stream
  - halfword stream align
  - pending upper halfword 管理
  - cross-word 32-bit 拼接
  - raw_is_c / inst_len_2
  - 输出 raw 16/32-bit 指令

IF/ID register

stage 2: ifu_pipe / ID 前端
  - raw_is_c ? rvc_decompressor(raw16) : raw32
  - 后级仍只看 32-bit instruction
```

这个拆分有两个收益。第一，`rvc_decompressor` 的大 case 不再直接压在 IFU PC/update 关键路径上。第二，ID/dispatch/EXU 的语义不需要理解原始 C 编码，只通过 `inst_len_2` 修正 link PC、RAS push 和分支返回地址。

C/A post-route checkpoint:

```text
CoreMark = 289.137675
ticks    = 346075
CRC      = 0xe714
u_core   = 4722 LUT / 2836 FF / 7 DSP
u_ifu    = 730 LUT
u_sbpu   = 196 LUT
WNS      = +0.306ns
WHS      = +0.068ns
```

500-path 聚类:

```text
imem_to_ifu_pc         count=278 worst=0.306
imem_to_ifu_axi        count=130 worst=0.307
imem_to_ifu_predtarget count=20  worst=0.352
other_id_dispatch      count=72  worst=0.409
```

这个结果刚好压过 C/A 目标线: CoreMark 放宽到 `>=289`，面积 `<=4750 LUT`，WNS `>=+0.3ns`。更重要的是，它没有使用 BPU PC_XOR 增强、BRU fast path、MEM/BRU 快速前递或新增 `max_fanout/keep` 属性。

这个阶段回退了几类看似合理但不达标的方案:

- IFU 1-word fetch buffer: 面积涨到 `4919 LUT`，WNS 只有 `+0.009ns`。
- C-stream raw mux 简化: 面积仍有 `4773 LUT`，不满足目标。
- loop count 4、loop/JALR 2-entry: CoreMark 跌破 `289`。
- BPU PC_XOR 增强和 BRU 快速路径: 能补性能，但直接影响 RV32IM 与 C/A 的关键路径，必须独立成性能增强而不是混入 PPA 收敛线。

### 5.7 C/A 和 RV32IM 基线的隔离经验

C/A 的功能增加很多信号:

- C: `inst_len_2`、halfword stream state、RVC decompressor、C-mode PC step。
- A: AMO decode/control、LR/SC reservation、AMO operation bus。
- RV64/Zb: 更宽数据通路、更高 decode bit、更复杂 ALU op。

如果只写成:

```systemverilog
assign optional = ENABLE_C ? real_value : 1'b0;
```

综合器经常能优化一部分，但这不是一个足够可靠的结构边界。我们后续把多处可选字段改成 generate-if:

```systemverilog
generate
    if (ENABLE_C) begin : gen_c_inst_len
        logic inst_len_2_q;
        always_ff @(posedge clk) begin
            if (reg_update_en) begin
                inst_len_2_q <= inst_len_2_i;
            end
        end
        assign inst_len_2_o = inst_len_2_q;
    end else begin : gen_no_c_inst_len
        assign inst_len_2_o = 1'b0;
    end
endgenerate
```

这个写法的重点不是“让输出为 0”，而是 C 关闭时不实例化 `inst_len_2_q`、不把它塞进 packed payload、不让它生成未使用寄存器和警告。同样，A 关闭时 AMO control 不应保留在普通 `pipe_payload_t` 中，否则 RV32IM macro-off 也会多出无意义 payload bit、mux 和 unused warning。

这类修改带来的收益常常不是单次 CoreMark 上能看出来的，而是在综合面积、unused warning 和 timing path 中体现。它也让“C/A 优化不能伤 RV32IM”从愿望变成结构事实: 关闭扩展时，相关寄存器和 mux 不存在。

一个小但重要的回退案例是 `inst_reserve_stack` no-C payload 压缩。把 no-C 模式下的 instruction address 存成 `[31:2]`、target 存成 `[31:1]` 看起来能省 FIFO bit，但它改变了边界语义，尤其和 misaligned fetch、branch target、参数组合有关。由于收益和风险不对称，这个压缩被回滚。经验是: 面积优化不能只看 bit 数，必须确认被裁掉的 bit 在所有配置下都确实是结构不变量。

### 5.8 非对齐访存案例: 保持 outstanding，用写法优化切关键路径

非对齐访存功能的约束很明确:

- 不能用状态机把 LSU 退化成单 outstanding。
- 必须保持现有 outstanding 能力。
- RV32IM macro-off 性能基线仍是 `293.703007`。
- macro-on 也不能为了功能牺牲大面积和时序。

在 500-path 报告中，反复出现的形态是:

```text
dispatch_pipe bypass_ctrl
  -> EXU bypass mux
  -> ALU/BRU compare
  -> jump_flag / misaligned_fetch
  -> IFU pc CE / inst_reserve_stack WE
```

一个正向改动是在 `ALKAID_ENABLE_MISALIGNED_DATA` 宏内重写 `exu_bypass_bank` 三源 mux 的关联形态。原来像是按源枚举:

```text
src == ALU ? alu_data :
src == LSU ? lsu_data :
src == MUL ? mul_data : reg_data
```

改成先用 `bypass_src[1]` 形成两个候选，再用 `bypass_src[0]` 选择:

```text
candidate0 = bypass_src[1] ? lsu_data : alu_data
candidate1 = bypass_src[1] ? mul_data : alu_data
result     = bypass_src[0] ? candidate1 : candidate0
```

这个改动没有新增 BRU 计算单元，也没有用 `max_fanout/keep` 属性，只是改变 mux tree 形态，让综合/布局更容易把高频路径收敛。

结果:

```text
rv32ui-p-ma_data PASS
CoreMark = 293.703007
cycles   = 401220
IPC      = 0.7979
CRC      = 0xe714

OOC synth:
u_core = 4318 LUT / 2700 FF / 7 DSP
WNS    = +0.886ns

full post-route physopt:
u_core = 4180 LUT / 2700 FF / 7 DSP
WNS    = +0.610ns
WHS    = +0.060ns
```

相对上一正向点 `u_core=4149 LUT/WNS +0.518ns`，这个版本用 `+31 LUT` 换到 `+0.092ns` WNS，且仍满足 `u_core <= 4400`、WNS `>= +0.6ns`、CoreMark `293.703007`。更关键的是，500-path 最差簇转移到 `IMEM RAMB -> IFU AXI/interconnect -> ifetch pc_r CE`，原 `bypass_ctrl -> branch compare` 簇不再在顶部。

这个案例说明: 面积有余量时，可以大胆做路径截断或 mux tree 改写，但要保证改的是真实 500-path 中的公共结构，而不是凭直觉改最显眼的逻辑。

### 5.9 RV32IM baseline 时序案例: FIFO flag 打拍与 route 分歧

在 RV32IM baseline 中，`exu_lsu` 输入 FIFO 的 `input_fifo_empty/full` 由 `input_fifo_count == 0/depth` 组合比较生成。500-path 里出现:

```text
u_lsu_lsu/input_fifo_count_reg
  -> CLINT/APB/dispatch control
```

于是我们把 empty/full 改成随 push/pop 同步维护的状态位。这个改动不改变 FIFO 深度、不改变 outstanding、不改变接口，也不使用属性。

结果:

```text
CoreMark = 293.703007
ticks    = 340563
cycles   = 401220
IPC      = 0.7979
CRC      = 0xe714

OOC synth:
u_core = 4197 LUT / 2585 FF / 7 DSP
WNS    = +0.967ns
WHS    = +0.153ns

full post-route:
u_core = 4041 LUT / 2585 FF / 7 DSP
WNS    = +0.481ns
WHS    = +0.073ns
```

这个结果是小幅正向，但仍低于 RV32IM 硬基线 WNS `+0.764ns`。它的意义在于清掉了一个已知顶部路径簇，同时暴露出下一组路径:

```text
IMEM RAMB -> IFU AXI/interconnect/SBPU branch target -> ifetch pc_r D/CE
dispatch_pipe bypass_ctrl -> dispatch mem_addr
inst_reserve_stack WE
```

也就是说，timing 优化不是一次性消灭所有问题，而是逐步把最大公共瓶颈剥掉。每剥掉一层，都要重新读 500-path，确认新的顶部是否是同一问题转移，还是新的真实瓶颈。

相反，IFU FIFO empty/full 打拍是负优化。它的目标是类似的，但 full 150MHz routed 结果变成:

```text
u_core = 4835 LUT / 2607 FF / 7 DSP
WNS    = -0.974ns
TNS    = -349.739ns
setup failing endpoints = 1192
```

路径中出现新增 `inst_fifo_empty_reg_*` 和 IFU AXI master 组合节点，说明这个写法把 IFU PC/update cone 变复杂了。经验是: 同样叫 FIFO flag 打拍，在 LSU 输入 FIFO 是正向，在 IFU fetch FIFO 可能是负向；必须结合路径所在模块、控制依赖和 route 结果判断。

### 5.10 hot cache 案例: 用窄判定和局部数据路径探索性能补偿

hot cache 是本轮最典型的“先定位性能瓶颈，再尝试局部结构补偿”的案例。需要注意的是，本节记录的是历史高收益检查点和设计方法，不代表当前默认配置应打开 hot cache。后续在更严格的面积和 WNS 约束下，hot cache 的收益会被容量、访问局部性、tag shadow 写法和布局时序共同限制，因此当前干净 RV32IM 基线仍默认关闭 `ENABLE_LSU_HOT_CACHE`。

问题来自 CoreMark timed 区间:

```text
baseline RV32IM:
CoreMark       = 293.703007
cycles         = 401220
IPC            = 0.7979
TIMED_LOAD_RAW q_bjp = 13806
CRC            = 0xe714
```

`q_bjp` 高说明很多条件分支在等前序 load。最直接的优化是恢复 LSU->BRU 快速组合路径:

```text
LSU read/tag/data
  -> HDU RAW ready
  -> dispatch issue
  -> BRU compare
  -> IFU redirect
```

这条路我们已经知道危险。它把 LSU、HDU、dispatch、BRU、IFU 串在一起，性能可能涨，但 WNS 很容易崩。

hot cache 的较优微结构改成:

```text
dispatch:
  - 维护 DTCM tag/valid shadow
  - 提前判定 hot hit
  - 只把 lsu_hot_cache_hit 这个 1-bit 控制随 dispatch_pipe 传下去

EXU LSU:
  - 保存 data byte RAM
  - hit 时不发 AXI read
  - 用 hot_data 走原 LSU load result/writeback/bypass 路径
  - fill/store/atomic 通过 metadata 更新或清空 dispatch shadow
```

关键连接:

```text
normal_arvalid = read_req_valid && ... && !lsu_hot_cache_hit
axi_read_data  = lsu_hot_cache_hit ? lsu_hot_cache_rdata : M_AXI_RDATA
```

注意这里没有把 data 送回 dispatch，也没有用 tag compare 反向控制 HDU。dispatch 只做窄 hit 判定，EXU 只做数据 body，二者通过 pipe bit 和 metadata 解耦。

历史检查点结果:

```text
CoreMark        = 304.699687
ticks           = 328258
cycles          = 388912
IPC             = 0.8240
CRC             = 0xe714
TIMED_LOAD_RAW q_bjp = 6673

full post-route:
u_core = 4314 LUT
WNS    = +0.532ns
WHS    = +0.072ns
```

`q_bjp` 从 `13806` 降到 `6673`，减少约 `51.7%`。CoreMark 增加 `+10.996680`，同时面积低于 `4600 LUT`、WNS 高于 `+0.3ns`。这个结果说明: 性能补偿不一定要恢复长组合快路径；如果能找到热点，可以用很小的局部结构把等待变成命中。但它也暴露了另一个工程事实: hot cache 对 workload 局部性和实现参数非常敏感，满足更高 WNS/更小 LUT 约束时，性能提升可能明显收窄。因此它应保留为可参数化实验/产品配置选项，而不是污染 RV32IM 基线的默认结构。

### 5.11 负优化案例: 为什么“看起来更省”反而更慢

很多负优化的共同特点是只看了逻辑等价或局部面积，没有看完整路径。

#### 5.11.1 BRU 复用 ALU carry-chain

尝试把 BEQ/BNE/BLT/BGE 判断改为复用 ALU SUB/SLT 结果。功能和 CoreMark 可以保持，但 OOC synth 10ns WNS 从正数恶化到 `-1.168ns`，最差路径为:

```text
dispatch_pipe/pass_ctrl_ff[7]
  -> dispatch_lsu_bypass_op1
  -> ALU carry/subtract
  -> branch / IFU control CE
```

这个方案把面积压到约 `4827 LUT`，但 timing 不可接受。结论: BRU compare 不应该为了少一份比较逻辑而挂到 ALU carry-chain，除非 branch compare result 能重新打拍或整个控制路径被重构。

#### 5.11.2 ALU equality 复用 adder result

另一次尝试让 `exu_alu.compare_eq` 复用 `adder_res == 0`，删除独立 XOR reduction。smoke 和 CoreMark 都通过，面积小降:

```text
u_core = 4311 LUT
```

但 OOC WNS 从 `+0.886ns` 掉到 `+0.315ns`，路径变为:

```text
mul_bank
  -> bypass_data_op2
  -> ALU carry-chain
  -> branch update
  -> inst_reserve_stack WE
```

这类负优化在综合阶段就能筛掉，不必等完整 impl。

#### 5.11.3 BPU/IFU target 改写

SBPU `branch_addr_o` non-taken 置零、target gating、恢复 e84c 式 target mux、页内低位近似 target 等都曾被试过。它们的问题不完全相同:

- 有些 OOC 正向，但 full impl WNS 回退。
- 有些 CoreMark 轻微下降，低于 RV32IM 硬底线。
- 有些需要完整 target miss 校正，导致 `req_bjp_q -> pred_branch_target_miss -> exu_jump/CLINT saved_pc -> ifetch pc_r` 控制锥变长。

这里的经验是: BPU/IFU 处在 PC 更新路径上，哪怕是“默认值 don't-care”或“低位 target 简化”，也必须用 full-route 验证。预测器增强应作为独立性能 commit，不应混入时序/面积收敛主线。

### 5.12 Vivado 流程和指标口径本身也是设计的一部分

有一段时间，Vivado GUI 里看不到真正的综合执行迹象，只显示 `clk_wiz` 和 `proc_sys_reset` 等 IP synth。根因不是 RTL，而是 project-mode 下 alkaid_soc custom IP、wrapper synth、generated ipshared RTL 和 DCP 缓存之间的流程不稳定。

工具流修复后，规则固定为:

```text
make vivado_alkaid_soc_sync_rtl
  -> 同步本仓 RTL 到外部 Vivado 工程 src

make vivado_alkaid_soc_sync_ip
  -> validate BD
  -> generate_target all
  -> export_ip_user_files
  -> 同步 ip_user_files 与 rv_test.gen 下当前 ipshared RTL
  -> 清理 stale DCP / done 标记 / wrapper synth DCP

make vivado_alkaid_soc_synth
  -> wrapper synth 物化 alkaid_soc OOC IP checkpoint

make vivado_alkaid_soc
  -> 完整 implementation / post-route physopt
```

参数也必须走完整链路:

```text
make.conf / VIVADO_VERILOG_DEFINE / Vivado IP GUI
  -> config.svh
  -> alkaid_soc_top
  -> core_top
  -> IFU/SBPU/dispatch/EXU/LSU
```

这不仅是工具问题，也影响设计可靠性。如果 GUI 参数、make 参数和 RTL 默认值不一致，Vivado 里看到的面积/时序可能根本不是正在仿真的配置。后来 BPU tuning、LSU hot cache、memory init 都通过 IP metadata、XGUI、BD CONFIG、generated wrapper 同步，目的就是让配置可见、可复现。

### 5.13 我们最终形成的优化经验

#### 经验 1: 先读 500-path 聚类，再改 RTL

只看 worst path 很容易误判。正确做法是把 500 条路径按 source/destination 和结构聚类:

```text
IMEM -> IFU PC CE
dispatch_pipe bypass_ctrl -> branch compare
LSU FIFO count -> CLINT/APB/dispatch control
inst_reserve_stack WE
WBU commit_id -> HDU latest scoreboard
```

如果 300 条路径都属于同一公共控制锥，改最差那一条的局部表达式通常没用。要改公共源、公共 CE、payload 控制或模块边界。

#### 经验 2: OOC synth 是筛选器，不是验收

OOC 可以快速筛负优化。例如 ALU equality 复用 carry-chain 在 OOC 就明显掉 WNS，可以立刻回退。但 OOC 正向也不代表 full-route 正向:

- bypass select 高/低半拆分: OOC WNS 看起来大涨，full impl 只有 `+0.403ns`。
- `dispatch_pipe` bypass control 解包: OOC 类似正向，full impl `+0.390ns`。
- CLINT jump fanout localize: OOC 中性，full impl `+0.162ns`。

最终验收必须看完整 `alkaid_soc_t1` routed/post-route physopt 报告。

#### 经验 3: 性能底线要按配置区分

RV32IM 硬底线:

```text
CoreMark = 293.703007
```

C/A 收敛阶段可以接受:

```text
CoreMark >= 289
```

这两个数字不能混用。C/A 的 `289` 是功能扩展开启后的面积/时序折中，不是 RV32IM baseline 或 RV32IM macro-on 功能的放宽标准。任何 macro-off 可见结构变化都要重新跑 RV32IM CoreMark。

#### 经验 4: 面积优化要保护热点路径

可以裁:

- CSR direct forwarding。
- DIV/CSR low-frequency pass。
- 无命中的 `forward_hold` source。
- 低收益表项或 debug/probe。
- optional extension 关闭后的 payload bit。

要谨慎裁:

- ALU->ALU RAW。
- load->BJP。
- MEM/JALR 地址 RAW。
- branch compare operand。
- MUL 结果与 WBU 仲裁相关路径。

如果裁掉热点后再用 BPU 扩表补分，往往会把问题转移到 IFU/SBPU/PC 路径。

#### 经验 5: 不用属性硬压时序，先改结构和写法

本轮明确不新增 `(* max_fanout = ... *)`、`keep` 之类属性。有效方向是:

- generate-if 让关闭功能不实例化结构。
- 拆 valid 和 payload 控制。
- 缩窄 dispatch_pipe sideband。
- 改 mux 关联形态。
- 把 data path 留在 EXU-local。
- 把 tag/data、control/data 解耦。
- 只在语义允许的位置加寄存器边界。

属性可能暂时缓解某条网，但会掩盖真正的架构问题，也会让不同 Vivado 版本和不同布局下结果更不可控。

#### 经验 6: checkpoint 要记录“为什么保留”和“为什么回退”

有效 checkpoint 不只是一个 commit。它应该写清楚:

- 修改目标。
- 路径形态。
- CoreMark/cycles/IPC/CRC。
- ISA smoke。
- `u_core` LUT/FF/DSP。
- WNS/WHS/TNS/失败端点。
- 500-path 聚类变化。
- 保留理由或回退理由。

这让后续遇到相似想法时能快速判断: 是新的机会，还是已经验证过的坑。

## 6. 综合设计方法总结

### 6.1 先定位瓶颈，再选择结构

不要先问“要不要加 cache/BTB/bypass”，而要先问:

- 当前 CoreMark/Dhrystone/ISA 中最大停顿是什么?
- 这个停顿是 RAW、控制、结构还是访存?
- 它发生在哪个消费者上?
- 它能否通过局部路径解决?
- 解决它会不会接入 IFU PC、dispatch issue 或全局 stall/flush 长路径?

LSU hot cache 的启发就在于先确认 `TIMED_LOAD_RAW q_bjp` 高，再设计只针对 DTCM 热点 load 的轻量结构，并通过参数保持默认基线干净。

### 6.2 把路径分成“必须提前”和“可以局部旁路”

必须提前的路径:

- MEM 地址。
- JALR target。
- 某些 dispatch 级发射/排队判断。

可以局部旁路的路径:

- ALU operand。
- BRU compare operand。
- MUL operand。
- store data。
- hot load data。

可以走慢路径的路径:

- CSR 低频 RAW。
- DIV 低频 RAW。
- 没有统计收益的 forwarding/hold。

这个分类比“全旁路”更重要。

### 6.3 用小结构解决高频热点

当前项目多次证明，小结构如果命中热点，收益可能超过大而全结构:

- 小型 agree BHT + 静态偏置，比无脑扩 BHT 更适合面积时序受限场景。
- 小型 loop predictor 能修正稳定循环退出。
- LSU hot cache 只存少量 DTCM beat；在热点稳定的检查点中可以砍掉大量 load->branch stall，但默认关闭，必须按目标 workload 和 PPA 重新证明。
- `forward_hold` 只保存 ALU/MUL，避免 LSU/CSR 无收益保持结构。

### 6.4 每个优化都要有 PPA 闭环

一次有效优化至少应记录:

- 修改动机。
- 改了哪条数据/控制路径。
- 预期改善哪个 metric。
- CoreMark/cycles/IPC/CRC。
- 相关 ISA smoke。
- Vivado core LUT。
- post-route WNS/WHS。
- 若未跑完整 implementation，必须明确说明只是中间筛选。

这能避免“仿真性能提升但 FPGA 不收敛”或“OOC 看似变好但完整工程变差”的误判。

### 6.5 更细的时序优化经验

本节把时序优化经验写得更具体一些，方便后续看到 timing report 时直接操作。

#### 6.5.1 先把 path 翻译成硬件语言

Vivado 报告里的 source/destination 往往只告诉我们寄存器名。真正有用的是把路径翻译成结构:

```text
u_dispatch/u_dispatch_pipe/bypass_ctrl
  -> EXU bypass data mux
  -> ALU/BRU compare
  -> exu_jump_flag / misaligned_fetch
  -> ctrl reg_update_en
  -> IFU pc CE or inst_reserve_stack WE
```

这样的描述比“某寄存器到某寄存器 WNS 不够”更有价值，因为它揭示了公共组合锥。优化时应问:

- source 是数据迟到，还是控制迟到?
- destination 是 payload D 端，还是 CE/WE/reset?
- 路径里有没有 carry-chain、wide mux、priority chain 或 memory output?
- 这条路径是不是 500-path 中反复出现的同一簇?
- route delay 占比高不高? 如果 route 远大于 logic，说明 fanout/跨层级/布局距离是主因。

例如 `dispatch_pipe bypass_ctrl -> branch compare -> IFU pc CE` 不是单纯的 BRU 问题。它同时包含 bypass 控制编码、EXU 本地 operand mux、比较逻辑、跳转控制和前端 CE。只重写 BRU 的一个布尔表达式，通常治不到根。

#### 6.5.2 对 500 条路径聚类，而不是追着 worst path 打补丁

推荐每次导出 500 条 max timing path，并按以下方式聚类:

| 聚类维度 | 观察点 | 常见处理 |
| --- | --- | --- |
| source hierarchy | 是否都从 `dispatch_pipe`、`ifu_axi`、`hdu`、`lsu_fifo` 出发 | 处理公共源控制或局部寄存 |
| destination type | D 端、CE、WE、reset、address FIFO | CE/WE/reset 路径优先拆控制 |
| common net | `bypass_ctrl`、`jump_flag`、`flush`、`stall`、`fifo_count` | 降 fanout 或改生成位置 |
| logic type | carry-chain、wide mux、case decode、RAM output | 改 mux 关联、拆 stage、裁输入 |
| route ratio | route 是否占大头 | 减少跨层级连接和高扇出 |

如果 500 条里大部分都是:

```text
IMEM RAMB -> IFU/SBPU -> ifetch pc_r
```

那么继续改 EXU bypass mux 可能收益很小。反之，如果路径顶部是:

```text
dispatch_pipe bypass_ctrl -> branch compare/misaligned_fetch -> reserve stack WE
```

就应该优先检查 bypass control 是否太宽、branch compare 是否接入 carry-chain、reserve stack WE 是否被 jump/flush 组合锥直接驱动。

#### 6.5.3 CE/WE/reset 路径常常比数据路径更危险

FPGA 上很多关键路径最终落在 CE/WE/reset，而不是 payload D 端。原因是 CE/WE/reset 往往:

- fanout 高，一个控制信号驱动几十到几百个寄存器。
- 组合条件复杂，混合 flush/stall/hazard/valid/ready。
- 跨模块传播，从 EXU/dispatch 一直影响 IFU/IDU/FIFO。
- 容易被综合器保留为控制集，影响布局和打包。

推荐写法是拆 valid 和 payload:

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        valid_q <= 1'b0;
    end else if (flush) begin
        valid_q <= 1'b0;
    end else if (accept) begin
        valid_q <= valid_d;
    end
end

always_ff @(posedge clk) begin
    if (accept) begin
        payload_q <= payload_d;
    end
end
```

不推荐让大 payload 在 flush 时清零:

```systemverilog
if (flush) begin
    payload_q <= '0;  // wide reset mux + high fanout flush
end
```

payload 无效时大多是 don't-care。只 reset valid，可以减少 reset mux、控制集和全局 flush fanout。`dispatch_pipe`、IF/ID pipe、reserve FIFO 都适合检查这个原则。

#### 6.5.4 wide mux 先问“输入是否真的都需要”

旁路网络、BPU target select、decode bus、payload pack 都容易生成 wide mux。处理 wide mux 的顺序应是:

1. 删除无收益输入。例如 CSR/DIV direct bypass 如果没有性能收益，就不要保留。
2. 把 feature-only 输入放进 generate-if，关闭配置中结构不存在。
3. 把选择控制压缩成 compact source/bank，而不是传一组 one-hot。
4. 在消费者本地解码，避免 source 控制跨层级高扇出。
5. 必要时改变 mux 关联形态，让高频/局部数据先成小候选。

三源 bypass mux 的关联改写就是例子。功能等价的 mux:

```text
flat:
  src selects ALU / LSU / MUL / reg

associated:
  candidate0 = select between ALU and LSU
  candidate1 = select between ALU and MUL
  final      = select candidate0/candidate1
```

在 misaligned macro-on 中，后一种写法让 full-route WNS 从 `+0.518ns` 提升到 `+0.610ns`。但这类技巧不能无条件扩散到所有配置；macro-off baseline 也必须单独验证。

#### 6.5.5 carry-chain 不是免费午餐

FPGA carry-chain 对加法/比较很快，但它会形成天然长链。一旦迟到数据或宽 bypass mux 进入 carry-chain，再把结果接到 branch/flush/PC CE，时序会很容易崩。

高风险写法:

```text
bypass data
  -> ALU adder/subtractor carry-chain
  -> equality/less-than
  -> branch taken
  -> IFU redirect / reserve stack WE
```

我们回退过两个典型实验:

- BRU compare 复用 ALU SUB/SLT，OOC WNS 恶化到 `-1.168ns`。
- ALU equality 复用 `adder_res == 0`，OOC WNS 从 `+0.886ns` 掉到 `+0.315ns`。

经验是:

- 地址加法可以复用，但输出最好进入寄存 payload。
- branch compare 不要为了省面积随便接 ALU carry-chain。
- equality 有时独立 XOR/reduction tree 比复用 adder 更好，因为它避免把 compare 接进长 carry 和全局控制。
- 如果必须用 carry-chain，尽量让输入来自已寄存数据，输出不要直接驱动远端 CE/WE。

#### 6.5.6 late data 不要直接生成 global control

最危险的结构通常长这样:

```text
late data
  -> operand mux
  -> compare/add
  -> jump/flush/hazard
  -> global CE/WE
```

典型 late data 包括:

- LSU load data。
- MUL result。
- WBU arbitration result。
- RAM output。
- unregistered forward data。

处理方式:

- 让 late data 写入 bypass bank 或 hold register。
- HDU/dispatch 只传 source/bank/hit 控制。
- consumer 下一拍在 EXU 本地 mux 选择数据。
- 对必须提前的地址类数据，走 registered dispatch forwarding/hold，而不是 EXU 事后修正。

LSU hot cache 也遵守这个原则。dispatch 只传 `lsu_hot_cache_hit` 一个 bit，EXU LSU 本地选择 hot data。它没有把 load data 送回 dispatch/HDU/BRU。

#### 6.5.7 地址路径要分清“前置地址”和“执行级 operand”

MEM/JALR 地址属于前置地址:

```text
rs1 + imm -> dispatch_pipe.mem_addr / jalr_target
```

这类值一旦被 pipe 固化，EXU-local bypass 就不能再修正。否则就会出现历史上的 late MEM address correction，把地址加法又搬回 EXU/LSU，带来 LSU decode、misalign、CLINT/APB、DTCM tag 等后段组合压力。

执行级 operand 则可以局部旁路:

```text
ALU input
BRU compare input
MUL input
store data
```

所以同一条指令可能同时有两类 RAW relay:

```text
branch:
  target address = PC + imm      // 前置地址
  compare data   = rs1/rs2       // 执行级 operand，可旁路

store:
  store address  = rs1 + imm     // 前置地址
  store data     = rs2           // 执行级 operand，可旁路
```

文档和 RTL 命名要保持这个区分。把所有东西都叫 bypass，会掩盖真正的时序边界。

#### 6.5.8 FIFO flag 打拍要看模块语义

把 `empty/full = count == 0/depth` 改成寄存 flag，理论上可以切掉 count compare。但它不是通用正向优化。

正向条件:

- `count_reg -> compare -> far control` 明确在 500-path 顶部。
- flag 更新只依赖本地 push/pop。
- 不改变 FIFO depth/outstanding/ordering。
- 新 flag 不进入更大的 PC/flush/AXI 控制锥。

LSU input FIFO 是正向例子，清掉了 `input_fifo_count` 顶部路径簇。IFU addr/inst FIFO 是负向例子，150MHz route 下 WNS 到 `-0.974ns`，因为新 flag 和 IFU PC/AXI 控制纠缠更深。

因此遇到 FIFO count 路径时，不能机械套模板。要先画出 flag 会驱动什么，再决定是否打拍。

#### 6.5.9 OOC 正向后必须检查 full-route 路径迁移

OOC synth 适合做三件事:

- 发现明显负优化。
- 检查面积方向。
- 看综合后结构有没有变成预期形态。

但 OOC 不能证明最终通过。full-route 后要特别看:

- WNS/TNS 是否真的改善。
- failing endpoints 是否减少。
- worst path 是否从一个 cone 转移到另一个更糟的 cone。
- `u_core` 面积是否因为 timing-driven 实现发生异常变化。
- hold 是否仍为正。

如果 OOC 提升但 full-route 路径变成:

```text
IMEM RAMB -> IFU PC CE
```

或者:

```text
WBU commit_id -> HDU latest scoreboard
```

就说明改动可能只是移动压力，不是解决压力。我们的负优化记录之所以有价值，就是让后续看到相同路径迁移时能快速回退。

#### 6.5.10 参数化要影响 elaboration，不要只影响值

时序优化里，参数化不只是功能开关，也是结构隔离。对于 C/A/RV64/Zb/misaligned/hot-cache 这类 feature，关闭时应该:

- 不生成专属寄存器。
- 不生成专属 mux 输入。
- 不增加 packed payload bit。
- 不拉宽 decode/control bus。
- 不留下 unused signal 和 synthesis warning。

推荐 `generate if`，不推荐到处写三目:

```systemverilog
// 推荐
if (ENABLE_A) begin : gen_a
    logic [`AMO_OP_WIDTH+1:0] amo_ctrl_q;
    ...
end else begin : gen_no_a
    assign mem_op_amo_o = 1'b0;
end

// 谨慎
assign amo_ctrl = ENABLE_A ? real_amo_ctrl : '0;
```

后者可能在小例子里被优化掉，但在真实工程里会改变公共表达式、payload 结构和 warning 状态。我们在 C/A 参数化整理中把 `inst_len_2` 和 `amo_ctrl` 从普通 payload 中移到 generate 块，就是为了让 RV32IM macro-off 不携带扩展结构。

#### 6.5.11 不要用 debug/probe 污染可综合 RTL

为了读 timing 和 performance，很容易临时加计数器、history、debug FIFO 或 probe 信号。但可综合 RTL 里的任何 debug 都是真硬件:

- counter 是加法器和寄存器。
- history 是 RAM/FF。
- probe fanout 可能改变布局。
- `ifndef SYNTHESIS` 容易制造仿真/综合分歧。

推荐把 probe 放在 testbench、bind 或专门非综合路径里。PPA checkpoint 前要确认没有 debug/probe 留在 core RTL。

#### 6.5.12 每个 timing 改动都要有回退标准

一个 timing 改动在开始前就要写清回退条件。例如:

```text
保留条件:
  - CoreMark 不低于配置底线
  - ISA smoke PASS
  - OOC WNS 不明显变差
  - full-route WNS/TNS 改善或至少不恶化
  - 500-path 顶部簇减少
  - u_core LUT 在预算内

回退条件:
  - CoreMark/CRC 变差
  - full-route WNS 明显下降
  - 路径迁移到更全局的 PC CE / reserve WE / HDU scoreboard
  - 面积增加但没有 WNS 或性能收益
  - 只对单 benchmark 有收益，却破坏默认配置
```

这样可以避免在一个大 diff 上继续叠补丁。时序优化尤其需要小步、可解释、可回退。

## 7. 面向后续开发的检查清单

### 7.1 时序检查

- 新增逻辑是否接入 IFU PC update、branch redirect、reserve stack WE 或全局 stall/flush?
- 新增 bypass 是否跨 dispatch、HDU、EXU、IFU 多层级?
- 是否把 wide data mux 放在 dispatch issue 关键路径?
- 是否把 load data/tag hit 反向送回 dispatch 组合控制?
- 是否复用了 carry-chain 但把控制流路径拉长?
- 是否只 reset valid，而不是 reset 大量 payload?
- 是否用真实 alkaid_soc post-route 结果确认，而不是只看 OOC?

### 7.2 冒险检查

- ALU->ALU RAW 是否无 qstall?
- MEM/JALR 地址 RAW 是否在 dispatch 阶段解决?
- EXU-local bypass release 是否等价于 bank write enable?
- LSU 是否没有用 AR handshake 或未稳定 read data 提前放行?
- WAW latest 是否不会让旧 producer 覆盖新 producer?
- wait-slot 是否能被 ALU/LSU/WBU commit 正确唤醒?
- flush 是否会清除 wait/scoreboard 中错误路径状态?
- 新增路径是否有命中统计和性能收益?

### 7.3 分支预测检查

- 新增预测策略是否有 branch profile 支撑?
- 是否区分方向预测、目标预测、loop 修正、return 预测?
- 是否避免默认扩大 BHT/PHT/RAS?
- 是否评估 IFU/SBPU/PC 关键路径?
- 预测训练信息是否与预测时索引/tag/history 一致?
- C/RV64 等配置下是否有 generate 隔离?

### 7.4 接口检查

- 端口 valid 与 payload 是否同周期稳定?
- stall 时后级是否不会看到半更新数据?
- flush 是否只清语义有效性，不制造宽控制网?
- commit-id、rd、data、bank id 是否跨模块一致?
- 参数默认值是否在 `make.conf`、`config.svh`、SoC top、Vivado IP GUI 中一致?
- 关闭功能后是否真正消除结构，而不是留下无用 mux?

## 8. 结论

Alkaid core 的优化经验可以概括为一句话: 性能路径必须精确，时序边界必须干净。

旁路网络和分支预测器都能显著提升 IPC，但它们也是 FPGA 时序最容易失控的模块。全旁路、大表预测、同周期 load 快路径看起来直接，实际经常把 dispatch、HDU、EXU、BRU、IFU 串成不可收敛的组合链。当前项目选择的是更细的折中:

- 用 `dispatch forwarding` 处理必须在发射前确定的地址。
- 用 `EXU-local bypass` 处理执行级 operand。
- 用 `forward_hold` 覆盖 ALU/MUL 完成到 commit 的短窗口。
- 用小型可调 BPU 处理控制冒险。
- 将 dispatch-tagged LSU hot cache 作为可选实验路径，评估高占比 load-dependent branch 是否值得用额外面积换性能。
- 用 commit-id 记分牌和 wait-slot 保持有限乱序发射的正确性。

这套方法的核心不是某一个模块，而是完整闭环: profile 找瓶颈，微结构切路径，接口约束保证正确性，Vivado post-route 验证 PPA。只有这样，才能在 Verilog/SystemVerilog/VHDL 的复杂 CPU RTL 中同时做到流水线效率、面积克制和 FPGA 时序收敛。
