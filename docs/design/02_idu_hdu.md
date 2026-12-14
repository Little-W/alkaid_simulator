[返回 SoC 系统级总索引](00_soc_system_overview.md)

# 译码、通用寄存器堆与数据冒险检查单元设计文档

## 1. 总体架构与流水线配置

Alkaid 处理器采用单发射、有限乱序完成的流水线微架构。指令经由取指单元（IFU，Instruction Fetch Unit）送入后端处理流程后，由指令译码单元（IDU，Instruction Decode Unit）、通用寄存器堆（GPR，General Purpose Register）、数据冒险检查单元（HDU，Hazard Detection Unit）与流水线控制单元（CTRL，Control Unit）协同完成指令暂存与译码、源操作数读取、在途指令提交编号（`commit id`）管理、数据与结构冒险检查、旁路结果选择以及全局停顿与冲刷控制。

![IDU、GPR 与 HDU 微架构图](figures/idu_hdu_arch.png)

在处理器顶层互联中，IFU 输出的 32 位指令码、程序计数器（PC，Program Counter）及分支预测单元（BPU，Branch Prediction Unit）预测元数据首先进入 IDU 内部的指令保留栈（IRS，Instruction Reserve Stack）。当译码级未发生停顿时，IRS 处于直通旁路状态以消除额外拍数延迟；当译码级发生停顿时，IRS 吸收新到达的取指载荷，并在队列蓄满时拉高背压信号 `irs_stall_flag_o` 通知 CTRL 暂停前端取指。纯组合译码器 `idu_decode` 将 32 位指令码译码为 43 位统一控制字、扩展立即数、3 位执行单元路由编码与寄存器读写使能，同时将未打拍的下一条指令寄存器编号提前送往 HDU 进行依赖预查询。在五级流水线配置下，ID/EX 级间寄存模块 `idu_id_pipe` 采用共享双 Bank（Bank 0 与 Bank 1）乒乓寄存器组与 22 位冒险及地址字段直出提升结构，兼顾 150 MHz 频率下的低停顿使能扇出与零多路选择器输出延迟。GPR 接收来自写回单元（WBU，Write-Back Unit）的同步写回端口，并直接由 IDU 输出的已寄存指令位段 `inst_o[19:15]` 与 `inst_o[24:20]` 驱动双异步读端口，避免与 HDU 依赖查询路径争用高扇出地址线。HDU 维护 4 槽记分牌、双源最近分配表、二级均衡写后写（WAW，Write-After-Write）检测树以及各执行单元旁路归属掩码，向派遣级输出新分配的 `commit_id_o`、旁路来源编码及阻塞标志。CTRL 综合执行单元（EXU，Execution Unit）、核内本地中断控制器（CLINT，Core-Local Interruptor）、HDU 与 IRS 的请求，统一合成 4 位停顿与冲刷控制总线 `stall_flag_o` 及 PC 重定向信号。

Alkaid 处理器通过参数 `PIPELINE_STAGES` 支持三级、四级与五级三种流水线配置，各配置在级间寄存器例化、IRS 缓存深度及 HDU 结构上存在如下差异：

| 流水线配置 | 译码级输出寄存结构 | IRS 缓存深度与存储组织 | HDU 记分牌与旁路架构 | 关键电路差异 |
| --- | --- | --- | --- | --- |
| 三级流水线（`PIPELINE_STAGES = 3`） | 不例化 `idu_id_pipe`，组合译码结果经 `fifo_inst_valid` 门控后直接输出至派遣与执行边界 | 深度为 1 的单项暂存器（`gen_depth1_skid`），空闲直通，阻塞时锁存 1 条指令 | 例化紧凑型 4 槽内容可寻址存储器（CAM，Content-Addressable Memory）记分牌 `hdu_stage3_compact` | 不支持执行级旁路前递，写后读依赖直接停顿等待写回；物理槽位有效位 `slot_valid` 与架构存活位 `arch_live` 分离，冲刷时不提前释放长指令物理槽位 |
| 四级流水线（`PIPELINE_STAGES = 4`） | 不例化 `idu_id_pipe`，组合译码结果经 `fifo_inst_valid` 门控后直接输出 | 深度为 3 的分体环形先入先出队列（FIFO，First-In First-Out，`gen_depth3_ring`），指令码与侧带元数据分体存储 | 例化完整旁路感知记分牌 `hdu`，采用组合直连方式查询当前指令依赖 | 具备算术逻辑单元（ALU，Arithmetic Logic Unit）双 Bank 乒乓旁路、加载存储单元（LSU，Load-Store Unit）与乘法单元（MUL，Multiplier Unit）旁路归属管理，以及地址生成单元（AGU，Address Generation Unit）统一早期基址转发 |
| 五级流水线（`PIPELINE_STAGES = 5`） | 例化 `idu_id_pipe`，采用共享双 Bank 乒乓宽载荷与 22 位关键字段直出提升结构 | 深度为 3 的分体环形 FIFO（`gen_depth3_ring`），支持单拍冲刷挂起 `flush_pending_q` 与空态读指针无条件对齐 | 例化完整旁路感知记分牌 `hdu`，启用 `rs*_dep` 时钟使能解耦、停顿覆盖机制 `rs*_held_override` 与粘滞退休标志 | 将宽载荷完全移出 `CU_STALL_ID` 扇出网络，同时消除冒险与地址字段的输出多路选择器延迟，满足 150 MHz 静态时序收敛目标 |

## 2. 指令译码单元（IDU）设计

指令译码单元顶层模块 `idu` 整合了指令保留栈 `inst_reserve_stack`、纯组合译码器 `idu_decode` 与可选的级间寄存模块 `idu_id_pipe`。通过 `ENABLE_RV64`、`ENABLE_ZBA`、`ENABLE_ZBB`、`ENABLE_ZBS`、`ENABLE_ZBC`、`ENABLE_C`、`ENABLE_A` 与 `ENABLE_BPU_ENHANCED` 等编译参数，IDU 在综合阶段自动裁剪未启用扩展对应的组合译码分支与寄存器位宽。顶层常量 `USE_REGISTERED_ID_PIPE = (PIPELINE_STAGES != 3) && (PIPELINE_STAGES != 4)` 决定是否例化 `idu_id_pipe`。

### 2.1 组合译码与指令集扩展支持

纯组合译码器 `idu_decode` 依据标准 RISC-V 指令集架构（ISA，Instruction Set Architecture）编码规则提取 `opcode`、`funct3`、`funct7`、`funct6`、`funct5`、`rd`、`rs1` 与 `rs2` 位段，覆盖以下指令集合：

- **基础整数与乘除法指令集（RV32I/RV64I 与 M 扩展）**：完整支持算术逻辑、移位、条件分支、无条件跳转、加载与存储以及系统控制指令。当 `ENABLE_RV64` 为高时，启用 64 位宽访存指令（`LWU`、`LD`、`SD`）、32 位字宽算术与移位指令（`ADDIW`、`SLLIW`、`SRLIW`、`SRAIW`、`ADDW`、`SUBW`、`SLLW`、`SRLW`、`SRAW`）以及 32 位字宽乘除法指令（`MULW`、`DIVW`、`DIVUW`、`REMW`、`REMUW`），并将立即数移位与位操作指令的高位编码校验从 7 位 `funct7` 切换为 6 位 `funct6`。
- **位操作指令集扩展（`Zba`、`Zbb`、`Zbs`、`Zbc`）**：由 4 个独立参数控制。`Zba` 覆盖地址计算移位加指令（`SH1ADD`、`SH2ADD`、`SH3ADD` 以及 RV64 下的 `ADD.UW`、`SLLI.UW`、`SH1ADD.UW`、`SH2ADD.UW`、`SH3ADD.UW`）；`Zbb` 覆盖基本位操作指令（`ANDN`、`ORN`、`XNOR`、`CLZ`、`CTZ`、`CPOP`、`MIN`、`MINU`、`MAX`、`MAXU`、`SEXT.B`、`SEXT.H`、`ZEXT.H`、`ORC.B`、`REV8`、`ROL`、`ROR`、`RORI` 及 RV64 对应的字宽变体，其中 `ZEXT.H` 在 RV32 与 RV64 下按标准切换不同 `opcode`，`REV8` 切换不同 `funct7`）；`Zbs` 覆盖单比特置位、清零、翻转与提取指令（`BSET`、`BCLR`、`BINV`、`BEXT` 及其立即数形式）；`Zbc` 无进位乘法扩展（`CLMUL`、`CLMULH`、`CLMULR`）在译码阶段划归乘除法分组，并路由至 `EX_INFO_MUL` 执行类别。
- **控制状态寄存器（CSR，Control and Status Register）合法性检查**：组合译码器内置已实现 CSR 地址白名单，覆盖机器模式控制与陷阱寄存器（`mstatus`、`misa`、`medeleg`、`mideleg`、`mie`、`mtvec`、`mcounteren`、`mscratch`、`mepc`、`mcause`、`mtval`、`mip`、`mcountinhibit`）、性能与时间计数器（`mcycle`、`minstret`、`cycle`、`time`，RV32 模式下额外开放高位计数器 `mcycleh`、`minstreth`、`cycleh`、`timeh`）及只读标识寄存器（`mvendorid`、`marchid`、`mimpid`、`mhartid`）。对于地址高两位为 `2'b11` 的只读 CSR，若指令实际发起写操作（`CSRRW`/`CSRRWI`，或 `rs1 != 0` 的 `CSRRS`/`CSRRC`/`CSRRSI`/`CSRRCI`），或访问地址未命中白名单，均置位 `unsupported_csr` 并触发非法指令异常。
- **A 扩展原子指令译码**：在并发执行环境与中断抢占场景下，软件依赖原子读改写指令实现自旋锁与互斥锁原语。当 `ENABLE_A` 置位时，组合译码器识别主操作码 `7'b0101111`，依据 `funct3` 校验操作字宽（`3'b010` 对应 32 位字宽，`ENABLE_RV64` 有效时 `3'b011` 对应 64 位双字宽），并依据 `funct5` 译码为 4 位 `AMO_OP` 编码，覆盖保留加载指令 `LR`（同时校验 `rs2 == 5'b00000`）、条件存储指令 `SC` 以及 9 类原子内存操作指令（`AMOSWAP`、`AMOADD`、`AMOXOR`、`AMOAND`、`AMOOR`、`AMOMIN`、`AMOMAX`、`AMOMINU`、`AMOMAXU`）。所有原子指令统一归入访存控制字分组并路由至 `EX_INFO_LOAD` 执行类别，其中 `LR` 仅置位加载标志，`SC` 仅置位存储标志，9 类读改写指令同时置位加载与存储标志。

系统指令分组覆盖 `ECALL`、`EBREAK`、`NOP`、`WFI`（按 `NOP` 译码处理）、`MRET`、`DRET` 以及 `FENCE`/`FENCE.I` 屏障指令。所有未命中六大合法分组的指令编码均由 `illegal_inst_o = !valid_inst` 统一置位非法指令标志。

### 2.2 按位共享折叠立即数生成与译码控制字

为压缩现场可编程门阵列（FPGA，Field-Programmable Gate Array）中查找表（LUT，Look-Up Table）与多级多路选择器（MUX，Multiplexer）的组合深度，`idu_decode` 将 `JALR` 并入常规 I 型立即数通道，归纳出 U、J、B、S、I、CSR、移位及字宽移位 8 组使能信号，并按 RISC-V 各指令格式位段的重合规律合成为 `imm_sel_bsi`、`imm_sel_jbsi`、`imm_sel_uj`、`imm_sel_jis_low`、`imm_sel_bs` 与 `imm_sel_is_bit0` 等中间控制位，逐位段直接生成 32 位低位立即数 `dec_imm_low32`。在 RV64 配置下，高 32 位仅在 U、J、B、S、I 五类带符号立即数有效时复制 `inst[31]` 完成符号扩展，其余无符号立即数高位恒补零。

译码输出采用 43 位统一控制字总线 `dec_info_bus_o`，低 3 位 `DECINFO_GRP_BUS` 标识功能分组，高 40 位按分组复用：

| 分组名称 | 低 3 位分组编码 | 有效位宽（含分组码） | 主要控制字段内容 |
| --- | --- | ---: | --- |
| ALU 分组 | `3'd1` | 43 位 | `LUI`/`AUIPC`、基础算术逻辑移位、`OP2IMM`、`OP1PC`、`WORD`、`ZEXT32`、`Zba`/`Zbb`/`Zbs` 专属操作位 |
| 分支跳转（BJP）分组 | `3'd2` | 11 位 | 无条件跳转标志、6 种条件分支类型、`OP1RS1`（区分 `JALR` 与 `JAL`） |
| 乘除法（MULDIV）分组 | `3'd3` | 17 位 | `MUL`/`MULH`/`MULHSU`/`MULHU`、`DIV`/`DIVU`/`REM`/`REMU`、`OP_MUL`、`OP_DIV`、`WORD`、`CLMUL`/`CLMULH`/`CLMULR` |
| CSR 分组 | `3'd4` | 19 位 | `CSRRW`/`CSRRS`/`CSRRC`、立即数操作标志 `RS1IMM`、12 位 CSR 地址 |
| 访存（MEM）分组 | `3'd5` | 23 位 | 各字宽加载与存储标志、`OP_LOAD`、`OP_STORE`、`WORD64`、`AMO` 标志、4 位 `AMO_OP`、64 位原子标志 `AMO_D` |
| 系统（SYS）分组 | `3'd6` | 9 位 | `ECALL`、`EBREAK`、`NOP`（含 `WFI`）、`MRET`、`FENCE`（含 `FENCE.I`）、`DRET` |

在合并六路控制字时，`idu_decode` 对 ALU 精确操作位（13 位）与系统指令操作位（6 位）应用自限定掩码 `ALU_SELF_QUALIFIED_MASK` 与 `SYS_SELF_QUALIFIED_MASK`。由于这些操作位本身已由完整合法译码条件直接产生，允许其绕过公共分组有效位的二次门控，从而缩短从 IRS 输出到 `idu_id_pipe` 输入的组合路径，且不改变非法编码的全零输出行为。

除 `dec_info_bus_o` 外，组合译码器同步输出 3 位执行单元路由编码 `ex_info_bus_o`：`3'b000` 为 `EX_INFO_ALU`，`3'b001` 为 `EX_INFO_MUL`（含 `Zbc` 无进位乘法），`3'b010` 为 `EX_INFO_DIV`，`3'b011` 为 `EX_INFO_CSR`，`3'b100` 为 `EX_INFO_BJP`，`3'b101` 为 `EX_INFO_LOAD`（含原子指令），`3'b110` 为 `EX_INFO_OTHER`（含存储与系统指令）。在寄存器访问控制方面，`reg1_raddr_o`、`reg2_raddr_o` 与 `reg_waddr_o` 直接保留原始 5 位指令字段，省去清零多路选择器，实际读写有效性由 `rs1_re_o`、`rs2_re_o` 与 `reg_we_o` 门控并在寄存器编号为 `x0` 时强制为低。同时，`idu` 将未打拍的 `id_reg_waddr`、`id_reg1_raddr` 与 `id_reg2_raddr` 直接经由 `next_reg_waddr_o`、`next_reg1_raddr_o` 与 `next_reg2_raddr_o` 提前送往 HDU。

### 2.3 指令保留栈（IRS）的压栈、出栈与冲刷机制

当译码级因数据冒险或下游阻塞收到 `stall_flag_i[CU_STALL_ID]` 停顿信号时，IFU 在当拍输出的取指指令无法继续进入下游。指令保留栈 `inst_reserve_stack` 位于 IF/ID 边界与 `idu_decode` 之间，在停顿期间吸收涌入的指令流并在停顿解除后按程序顺序排出，避免取指流水线产生额外气泡或丢失指令。模块针对不同流水线配置提供参数化深度实现（三级流水线配置 `FIFO_DEPTH = 1`，四级与五级流水线配置 `FIFO_DEPTH = 3`，同时保留深度 2 与通用深度分支），并在写入时自动裁剪恒零地址低位（定宽模式下裁剪 `inst_addr_i[1:0]`，`ENABLE_C = 1` 时裁剪 `inst_addr_i[0]`；预测目标地址恒裁剪 `pred_target_i[0]`），读出时低位补零还原。

#### 1. 深度 1 单项暂存器（三级流水线配置，`gen_depth1_skid`）

深度 1 模式仅例化 1 位有效寄存器 `skid_valid_q` 与 1 组暂存载荷寄存器：

- **直通与出栈**：定义排空允许条件 `skid_can_drain = !fifo_stall_i`。当 `skid_valid_q == 0` 时，输出端直接旁路输入载荷（`inst_o = inst_i`，`inst_valid_o = inst_valid_i`）；当 `skid_valid_q == 1` 时，输出端提供暂存寄存器内容（`inst_valid_o = 1'b1`）。
- **压栈与背压**：捕获使能 `skid_capture_i = inst_valid_i && (skid_valid_q ? skid_can_drain : !skid_can_drain)`。当暂存器为空且下游停顿时，将当前有效输入锁存至暂存器并置位 `skid_valid_q`；当暂存器非空且下游继续停顿时，拉高 `fifo_full_o = skid_valid_q && !skid_can_drain` 反压前端；当暂存器非空且下游放行同时有新指令到达时，同拍排出旧项并捕获新项。
- **冲刷清空**：`fifo_flush_i` 有效时，时钟上升沿直接将 `skid_valid_q` 清零并屏蔽数据写入，立即丢弃错误路径指令。

#### 2. 深度 3 分体环形 FIFO（四级与五级流水线配置，`gen_depth3_ring`）

深度 3 模式将 32 位指令码存储体 `fifo_inst_mem[0:2]` 与侧带元数据存储体 `fifo_sideband_mem[0:2]`（打包存储裁剪后的 PC、`pred_target`、`is_pred_jalr`、`is_pred_branch` 及按参数隔离的 `inst_len_2` 与 `pred_taken`）分离实现，并为指令存储体设置独立读指针 `inst_rd_ptr`，降低读地址扇出与分布式存储器端口复制开销：

- **写使能解耦与压栈/出栈规则**：空满状态定义为 `fifo_empty = flush_pending_q || (fifo_count == 2'd0)` 与 `fifo_full = !flush_pending_q && (fifo_count == 2'd3)`。存储体写使能 `fifo_mem_wr_en = inst_valid_i && !fifo_full` 脱离了 `push_req_i`（即 `CU_STALL_ID`）的组合控制，只要输入有效且队列未满即可提前写入 `wr_ptr` 槽位；实际推进写指针的条件为 `push_do = inst_valid_i && (push_req_i || !fifo_empty) && !fifo_full`，采用模 3 函数 `ptr_inc3` 循环递增。队列为空时输出直接旁路输入；队列非空且 `fifo_stall_i == 0` 时，读指针按模 3 递增排出队首指令，支持同拍入队与出队。
- **空态读指针无条件对齐与单级 LUT 计数更新**：为缩短 `fifo_stall_i` 到读指针和计数器的时序路径，深度 3 实现在空态下无条件将下一拍读指针与写指针对齐（`rd_ptr_nxt = fifo_empty ? wr_ptr : (fifo_stall_i ? rd_ptr : ptr_inc3(rd_ptr))`，`inst_rd_ptr_nxt` 相同），完全消除 `inst_valid_i` 与 `push_req_i` 进入读指针逻辑；同时 `fifo_count_nxt` 按空态、满态、仅压栈、仅出栈与保持五种互斥分支显式生成次态值直接驱动触发器 D 端，将 `fifo_stall_i` 到计数触发器的组合深度压缩为单级 LUT。
- **单拍延迟冲刷挂起（`flush_pending_q`）**：为切断高扇出 `fifo_flush_i` 直连存储体与计数清零的组合路径，深度 3 模式先将 `fifo_flush_i` 寄存一拍得到 `flush_pending_q`。冲刷次拍 `flush_pending_q` 置高，使 `fifo_empty` 强制为 1、`fifo_full` 强制为 0，在当拍立即撤销 `irs_stall_flag_o` 并将输出切换为直通，同时在次拍时钟沿将 `rd_ptr`、`inst_rd_ptr` 对齐至 `wr_ptr` 并将 `fifo_count` 归零（或在新路径指令遇停顿时置 1）。

### 2.4 ID/EX 级间寄存与 150 MHz 乒乓直出优化

在五级流水线配置下，`idu_id_pipe` 位于 `idu_decode` 与下游派遣级之间。随着时钟频率收敛目标提升至 150 MHz，若全部宽载荷触发器共用 `stall_flag_i[CU_STALL_ID]` 作为时钟使能（CE，Clock Enable），会形成超过 200 位的重负载高扇出控制网络；反之，若将全部信号均放入双 Bank 乒乓寄存器并在输出端增加 2:1 多路选择器，又会给直连 HDU、派遣级与数据紧耦合存储器（DTCM，Data Tightly Coupled Memory）的冒险及地址路径引入额外 LUT 延迟。经过两次连续时序收敛迭代，`idu_id_pipe` 在五级流水线分支（`gen_p5_pingpong_pipe`）采用“共享双 Bank 乒乓宽载荷 + 22 位关键字段直出提升”的混合结构：

1. **共享双 Bank 乒乓宽载荷与零停顿使能路径**：模块仅例化 1 位乒乓选择触发器 `payload_bank_sel_q`，采用显式 D 端反馈更新（`payload_bank_sel_q <= stall_en ? payload_bank_sel_q : ~payload_bank_sel_q`）。其余全部宽载荷字段——包括 `dec_info_bus_q[42:3]`（40 位，其中 RV32 模式下 `DECINFO_ALU_WORD` 与 `DECINFO_ALU_ZEXT32` 恒置为 0）、`inst_addr`（`XLEN` 位）、`csr_we`（1 位）、`dec_imm`（`XLEN` 位）、`is_pred_branch`（1 位）、`is_pred_jalr`（1 位）、`pred_target`（`XLEN` 位）、`inst`（32 位）以及按参数例化的 `inst_len_2`（1 位）与 `pred_taken`（1 位）——均采用 Bank 0 与 Bank 1 两套物理寄存器组。当 `payload_bank_sel_q == 1'b1` 时，Bank 0 在时钟上升沿采样新译码输入，输出端选择 Bank 1；当 `payload_bank_sel_q == 1'b0` 时，Bank 1 采样新输入，输出端选择 Bank 0。两套宽载荷的写控制仅依赖已寄存的 `payload_bank_sel_q`，与 `stall_flag_i` 完全解耦；一旦发生停顿，`payload_bank_sel_q` 保持不变，正在输出的 Bank 维持冻结指令的载荷，空闲 Bank 则持续预采样下一条输入而不影响输出，从而完全切断了 `stall_flag_i` 到全部宽载荷触发器 CE 与复位引脚的组合路径。
2. **22 位冒险与地址关键字段直出提升（Direct-Register Promotion）**：针对处于 HDU 冒险判定、派遣路由与 DTCM 早期寻址关键路径上的 8 组控制与地址字段，模块将其从双 Bank 乒乓结构提升为独立单 Bank 直出触发器，输出端不经过 2:1 乒乓多路选择器，实现零 LUT 直接驱动下游：
   - 寄存器写使能与读写地址：`reg_we_direct_q`（1 位）、`reg_waddr_direct_q`（5 位）、`reg1_raddr_direct_q`（5 位）、`reg2_raddr_direct_q`（5 位），共计 16 位；
   - 源寄存器读使能、执行单元类别与非法指令标志：`rs1_re_direct_q`（1 位）、`rs2_re_direct_q`（1 位）、`ex_info_bus_direct_q`（3 位）、`illegal_inst_direct_q`（1 位），共计 6 位。
   上述 22 位直出字段加上直出分组编码 `DECINFO_GRP_BUS`（3 位）与 `payload_bank_sel_q`（1 位），整个 `idu_id_pipe` 内受 `stall_en` 控制的载荷与选择触发器严格收敛在 **26 位**（另加 1 位 `inst_valid`），在保持较低 `stall_en` 扇出的同时，消除了 HDU、派遣级与 DTCM 关键入口的 1 级输出 MUX 延迟。
3. **显式 D 端反馈有效位与单拍延迟冲刷屏蔽**：冲刷信号 `flush_en = stall_flag_i[CU_FLUSH]` 经单拍触发器寄存为 `flush_pending`，输出端的指令有效位与所有有副作用的控制使能（`inst_valid_o`、`reg_we_o`、`csr_we_o`、`pred_taken_o`、`is_pred_branch_o`、`is_pred_jalr_o`、`illegal_inst_o`、`rs1_re_o`、`rs2_re_o`）均受 `visible_inst_valid = inst_valid && !flush_pending` 门控。指令有效位触发器采用显式 D 端反馈表达 `inst_valid <= stall_en ? (inst_valid & ~flush_pending) : inst_valid_i`，由单级 LUT 直接驱动触发器 D 端，避免综合工具将 `stall_en` 与 `flush_pending` 映射至 FDCE/CE 建立惩罚路径。

当 `PIPELINE_STAGES` 不等于 5 但仍需例化 `idu_id_pipe` 时，模块回退至单 Bank 标准寄存分支 `gen_standard_pipe`，由 `payload_update_en = ~stall_en` 统一控制载荷更新。

### 2.5 IDU 接口端口表

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 处理器主时钟信号 | 上升沿触发内部时序逻辑 | 持续提供系统时钟 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位信号 | 低电平有效 | 低电平时复位 IRS 状态机、乒乓选择位、冲刷挂起标志及指令有效位寄存器 |
| `inst_i` | 模块输入 | 32 | 来自 IF/ID 级的 32 位指令码 | `inst_valid_i` 为高时有效 | 暂停时存入 IRS；冲刷时随 IRS 清空丢弃；复位不要求清零 |
| `inst_addr_i` | 模块输入 | `XLEN` | 来自 IF/ID 级的指令 PC 地址 | `inst_valid_i` 为高时有效 | 暂停时裁剪恒零低位后存入 IRS；冲刷时丢弃；复位不要求清零 |
| `inst_len_2_i` | 模块输入 | 1 | 16 位压缩指令长度标志 | `ENABLE_C = 1` 且 `inst_valid_i` 为高时有效 | 暂停时存入 IRS；未启用压缩扩展时忽略；复位不要求清零 |
| `pred_taken_i` | 模块输入 | 1 | 增强分支预测跳转方向标志 | `ENABLE_BPU_ENHANCED = 1` 且 `inst_valid_i` 为高时有效 | 暂停时存入 IRS；未启用增强预测时忽略；复位不要求清零 |
| `is_pred_branch_i` | 模块输入 | 1 | 预测条件分支指令标志 | `inst_valid_i` 为高时有效 | 暂停时存入 IRS；冲刷时随有效位清除；复位不要求清零 |
| `is_pred_jalr_i` | 模块输入 | 1 | 预测 `JALR` 间接跳转标志 | `inst_valid_i` 为高时有效 | 暂停时存入 IRS；冲刷时随有效位清除；复位不要求清零 |
| `pred_target_i` | 模块输入 | `XLEN` | 分支预测目标地址 | `inst_valid_i` 为高时有效 | 暂停时裁剪最低位后存入 IRS；冲刷时丢弃；复位不要求清零 |
| `inst_valid_i` | 模块输入 | 1 | 来自 IF/ID 级的指令有效标志 | 高电平有效 | 暂停时触发 IRS 写入暂存；冲刷时在 IRS 中被清空；复位期间忽略 |
| `stall_flag_i` | 模块输入 | 4 | 来自 CTRL 的停顿与冲刷控制总线 | 位 2（`CU_STALL_ID`）高有效控制暂停，位 0（`CU_FLUSH`）高有效控制冲刷 | 暂停时冻结 `idu_id_pipe` 输出并令 IRS 暂存新指令；冲刷时清空 IRS 并在五级流水线配置下于次拍屏蔽输出 |
| `inst_addr_o` | 模块输出 | `XLEN` | 送往下游派遣与执行级的指令地址 | `inst_valid_o` 为高时有效 | 五级流水线经双 Bank 乒乓寄存器在暂停时保持；三/四级流水线随 IRS 队首保持 |
| `inst_len_2_o` | 模块输出 | 1 | 压缩指令长度标志输出 | `ENABLE_C = 1` 且 `inst_valid_o` 为高时有效 | 未启用压缩扩展时恒为 0；暂停时保持 |
| `reg_we_o` | 模块输出 | 1 | 写通用寄存器使能标志 | 高电平有效，且仅在 `inst_valid_o` 为高且 `rd != x0` 时有效 | 五级流水线为直出触发器经 `visible_inst_valid` 门控；冲刷屏蔽或复位时为 0 |
| `reg_waddr_o` | 模块输出 | 5 | 目的寄存器编号 | `reg_we_o` 为高时有效 | 保留指令原始 `rd` 字段；五级流水线采用直出触发器，暂停时保持 |
| `reg1_raddr_o` | 模块输出 | 5 | 源寄存器 `rs1` 编号 | `rs1_re_o` 为高时有效 | 保留指令原始 `rs1` 字段；五级流水线采用直出触发器，暂停时保持 |
| `reg2_raddr_o` | 模块输出 | 5 | 源寄存器 `rs2` 编号 | `rs2_re_o` 为高时有效 | 保留指令原始 `rs2` 字段；五级流水线采用直出触发器，暂停时保持 |
| `next_reg_waddr_o` | 模块输出 | 5 | 提前送往 HDU 的组合译码 `rd` 编号 | 组合直出，随 IRS 队首指令实时更新 | 暂停时随 IRS 队首保持，不经 `idu_id_pipe` 打拍 |
| `next_reg1_raddr_o` | 模块输出 | 5 | 提前送往 HDU 的组合译码 `rs1` 编号 | 组合直出，供 HDU 预查询分布式 RAM | 暂停时随 IRS 队首保持，不经 `idu_id_pipe` 打拍 |
| `next_reg2_raddr_o` | 模块输出 | 5 | 提前送往 HDU 的组合译码 `rs2` 编号 | 组合直出，供 HDU 预查询分布式 RAM | 暂停时随 IRS 队首保持，不经 `idu_id_pipe` 打拍 |
| `csr_we_o` | 模块输出 | 1 | 写 CSR 寄存器使能标志 | 合法 CSR 指令且 `inst_valid_o` 为高时有效 | 暂停时保持；非法 CSR 访问或冲刷屏蔽时为 0；复位输出 0 |
| `dec_imm_o` | 模块输出 | `XLEN` | 扩展后的指令立即数 | `inst_valid_o` 为高时有效 | 五级流水线通过共享双 Bank 乒乓寄存器保持当前值 |
| `dec_info_bus_o` | 模块输出 | 43 | 统一译码控制信息总线 | `inst_valid_o` 为高时有效 | 低 3 位分组码直出，高 40 位双 Bank 乒乓存储；非法指令时全为 0；RV32 下字宽与零扩展位恒为 0 |
| `pred_taken_o` | 模块输出 | 1 | 预测跳转方向标志输出 | `ENABLE_BPU_ENHANCED = 1` 且 `inst_valid_o` 为高时有效 | 未启用增强预测或冲刷屏蔽时恒为 0；暂停时保持 |
| `is_pred_branch_o` | 模块输出 | 1 | 预测条件分支标志输出 | `inst_valid_o` 为高时有效 | 暂停时保持；冲刷屏蔽或指令无效时为 0；复位输出 0 |
| `is_pred_jalr_o` | 模块输出 | 1 | 预测 `JALR` 标志输出 | `inst_valid_o` 为高时有效 | 暂停时保持；冲刷屏蔽或指令无效时为 0；复位输出 0 |
| `pred_target_o` | 模块输出 | `XLEN` | 分支预测目标地址输出 | `inst_valid_o` 为高时有效 | 暂停时经双 Bank 乒乓寄存器保持当前值 |
| `inst_valid_o` | 模块输出 | 1 | 输出指令有效标志 | 高电平有效 | 暂停时保持当前指令有效态；冲刷屏蔽或复位时输出 0 |
| `illegal_inst_o` | 模块输出 | 1 | 非法指令异常标志 | `inst_valid_o` 为高且指令未命中任何合法编码时为高 | 五级流水线采用直出触发器并受 `visible_inst_valid` 门控；冲刷屏蔽或复位时为 0 |
| `inst_o` | 模块输出 | 32 | 原始 32 位指令码输出 | `inst_valid_o` 为高时有效 | 供 GPR 读地址驱动与非法指令陷入值记录；暂停时保持 |
| `rs1_re_o` | 模块输出 | 1 | 源寄存器 `rs1` 实际读使能 | `inst_valid_o` 为高、指令需读 `rs1` 且 `rs1 != x0` 时为高 | 五级流水线采用直出触发器；冲刷屏蔽或复位时为 0 |
| `rs2_re_o` | 模块输出 | 1 | 源寄存器 `rs2` 实际读使能 | `inst_valid_o` 为高、指令需读 `rs2` 且 `rs2 != x0` 时为高 | 五级流水线采用直出触发器；冲刷屏蔽或复位时为 0 |
| `ex_info_bus_o` | 模块输出 | 3 | 执行单元路由类别编码 | `inst_valid_o` 为高时有效 | 五级流水线采用直出触发器；指示 ALU、MUL、DIV、CSR、BJP、LOAD 或 OTHER 类别 |
| `irs_stall_flag_o` | 模块输出 | 1 | IRS 满背压信号 | IRS 达到最大深度且无法排空时为高 | 送往 CTRL 产生 `CU_STALL_IF`；冲刷次拍或复位后清零 |

## 3. 通用寄存器堆（GPR）设计

通用寄存器堆 `gpr` 实现 RISC-V 架构规定的 32 个 `XLEN` 位通用整数寄存器（`x0` 至 `x31`），提供 1 个同步写端口与 2 个异步读端口，在满足 FPGA 分布式存储器综合效率的同时控制专用集成电路（ASIC，Application-Specific Integrated Circuit）标准单元面积。

在存储阵列结构上，`gpr` 例化单份 32 项存储数组 `regs_rp1[0:31]` 支持 1 写 2 异步读访问，在 FPGA 上可直接映射为单组 1W2R 分布式查找表存储器（LUTRAM，Look-Up Table Random Access Memory），避免双份镜像导致存储资源翻倍。写端口在时钟上升沿受 `write_en = rst_n && (we_i == WriteEnable) && (waddr_i != ZeroReg)` 保护，确保复位期间或目的寄存器为 `x0` 时均不会改写存储阵列。存储阵列本身不设全局异步复位，以保证分布式 RAM 正确推断。

在读出与同拍写回前递路径上，`gpr` 预先归约非零地址判定（`raddr1_nz = |raddr1_i`、`raddr2_nz = |raddr2_i`）及同拍写回旁路条件（`fwd1_en = raddr1_nz && (we_i == WriteEnable) && (raddr1_i == waddr_i)`，`fwd2_en` 同理）。输出端口 `rdata1_o` 与 `rdata2_o` 仅根据 `fwd*_en` 与 `raddr*_nz` 在 `wdata_i`、存储体原始读数据及常量零之间执行单级选择，使每位读数据收敛为单一 4 输入 LUT 逻辑，严格实现 `x0` 恒零与同拍写后读前递。此外，`gpr` 额外引出未经写回旁路多路选择的原始读数据端口 `rdata1_raw_o`，供下游派遣级在 AGU 基址生成与并行前递网络中合并多路选择，进一步压缩读端口至执行级入口的组合级数。在处理器顶层 `core_top` 集成中，`gpr` 的两个读地址 `raddr1_i` 与 `raddr2_i` 直接取自 IDU 输出的已寄存指令字段 `idu_inst_o[19:15]` 与 `idu_inst_o[24:20]`（调试停机模式下由调试接口覆盖端口 2 读地址与写端口），使寄存器堆读地址完全来自触发器输出，避免与 HDU 地址查询路径共享高扇出网络。

### 3.1 GPR 接口端口表

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 处理器主时钟信号 | 上升沿执行同步写操作 | 持续提供系统时钟 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位信号 | 低电平有效 | 低电平时屏蔽 `write_en` 禁止写入；存储体不设全局异步复位以支持分布式 RAM 综合 |
| `we_i` | 模块输入 | 1 | 来自 WBU（或调试口）的寄存器写使能 | 高电平有效且 `waddr_i != 5'd0` 时写入 | 流水线暂停不影响已完成在途指令的写回；复位期间写入被屏蔽 |
| `waddr_i` | 模块输入 | 5 | 来自 WBU（或调试口）的目的寄存器写地址 | `we_i` 为高时有效 | 地址为 `5'd0` 时硬件自动屏蔽写入 |
| `wdata_i` | 模块输入 | `XLEN` | 来自 WBU（或调试口）的写回数据 | `we_i` 为高时有效 | 读地址命中非零写地址时同拍旁路至 `rdata1_o` 或 `rdata2_o` |
| `raddr1_i` | 模块输入 | 5 | 源寄存器 `rs1` 异步读地址 | 组合读取，始终有效 | 顶层直连 `idu_inst_o[19:15]`，暂停时保持不变；地址为 `5'd0` 时 `rdata1_o` 输出全 0 |
| `rdata1_o` | 模块输出 | `XLEN` | 源寄存器 `rs1` 读出数据（含 `x0` 恒零与同拍写回旁路） | 组合输出，随读地址与写回端口实时更新 | 同拍写回命中非零地址时输出 `wdata_i`；地址为 `5'd0` 时恒输出 0 |
| `rdata1_raw_o` | 模块输出 | `XLEN` | 源寄存器 `rs1` 存储体原始异步读数据 | 组合输出，不含 `x0` 门控与同拍写回旁路 | 供派遣级并行前递复用，由下游结合旁路条件完成最终选择 |
| `raddr2_i` | 模块输入 | 5 | 源寄存器 `rs2` 异步读地址 | 组合读取，始终有效 | 顶层直连 `idu_inst_o[24:20]`（调试停机时切至调试地址），暂停时保持不变 |
| `rdata2_o` | 模块输出 | `XLEN` | 源寄存器 `rs2` 读出数据（含 `x0` 恒零与同拍写回旁路） | 组合输出，随读地址与写回端口实时更新 | 同拍写回命中非零地址时输出 `wdata_i`；地址为 `5'd0` 时恒输出 0 |

## 4. 数据冒险检查单元（HDU）设计

数据冒险检查单元通过封装选择器 `hdu_select` 按流水线级数路由实例：四级与五级流水线例化完整的旁路感知 4 槽记分牌 `hdu`，三级流水线例化紧凑型 4 槽 CAM 记分牌 `hdu_stage3_compact`。在处理器顶层中，`hdu_select` 例化于 `dispatch` 内部，且设置参数 `LSU_BYPASS_COMMITS_NEXT_CYCLE = 1'b1` 以与集成 WBU 的 LSU 完成寄存语义对齐。

### 4.1 4 槽记分牌、多周期指令与原子指令锁机制

完整型 `hdu` 维护深度为 4 的记分牌，为每条需要写回通用寄存器的在途指令分配 2 位提交编号 `commit id`（取值 0 至 3）。由于 AGU 早期基址转发已统一支持 ALU 与 LSU 两类就绪结果，记分牌移除了早期版本的 `fifo_is_alu` 字段，仅保留 4 项精简状态：4 位槽位有效向量 `fifo_valid`、4 项 5 位目的寄存器地址 `fifo_rd_addr[0:3]`、4 位写后写阻塞属性向量 `fifo_waw_block` 以及预合并寄存器向量 `fifo_waw_active_q`。

空闲槽位分配依据 `slot_free = ~fifo_valid` 采用固定优先级编码，从槽 0 到槽 3 选择首个空闲编号输出为 `commit_id_o`；当全部 4 个槽位均有效时拉高 `fifo_full_o`。槽位释放与冲刷回滚统一经由 4 位独热掩码处理：WBU 提交生成 `commit_oh`，流水线冲刷且存在最近一次入队记录（`rollback_last_push = flush_pop_i && prev_fifo_push_valid`）时生成 `rollback_oh`，两者按位或形成统一退休掩码 `retire_oh = commit_oh | rollback_oh`。次态有效向量按 `fifo_valid_n = (fifo_valid & ~retire_oh) | alloc_set_oh` 更新。最近入队记录 `prev_fifo_push_valid` 与 `prev_fifo_push_id` 按“新分配 > 冲刷回滚 > 同编号提交清除 > 保持”的顺序更新，确保分支预测错误冲刷时准确撤销刚分配的错误路径槽位。

基于 4 槽记分牌，`hdu` 并行生成四类阻塞信号并汇总为 `hazard_blocked_o`，同时为多周期指令与原子指令提供硬件序列化锁：

1. **写后读（RAW，Read-After-Write）冒险阻塞（`raw_hazard_o`）**：当前有效指令的 `rs1` 或 `rs2` 存在未提交依赖，且既未命中可用旁路来源也未在当拍满足无冲突提交释放条件。
2. **写后写（WAW）冒险阻塞（`waw_blocked_o`）**：当前有效写寄存器指令的目的寄存器命中记分牌中未提交且 `fifo_waw_active_q` 为高的槽位。
3. **结构冒险阻塞（`struct_hazard_o`）**：`inst_valid_i && rd_we && fifo_full_o`，表明记分牌 4 个槽位已满，无法为当前写寄存器指令分配新的 `commit id`。
4. **多周期与原子指令锁机制（`barrier_hazard_o` 与 `long_inst_atom_lock_o`）**：记分牌忙信号定义为 `scoreboard_busy = |fifo_valid`。只要记分牌中仍有任意未提交的在途长延迟指令（如多周期乘除法、未返回访存或乱序执行指令），`scoreboard_busy` 便保持为高，并产生两路同步控制作用：一方面通过 `barrier_hazard_o = inst_valid_i && full_barrier_i && scoreboard_busy` 阻塞携带全记分牌屏障标志 `full_barrier_i` 的指令（覆盖系统指令、CSR 序列化指令、`FENCE`/`FENCE.I` 以及 A 扩展 `LR`/`SC`/`AMO` 原子事务），强制等待全部在途多周期指令排空后再发射，防止乱序完成破坏原子语义或特权状态一致性；另一方面直接输出为 `long_inst_atom_lock_o`，通知 CLINT 与原子仲裁逻辑当前记分牌非空，在多周期或原子事务未排空前抑制非安全中断抢占。

### 4.2 预合并 `fifo_waw_active_q` 与二级均衡 WAW 检测树

在 4 槽记分牌中，只有可能与后继短延迟指令发生乱序写回覆盖的指令类别需要置位 `fifo_waw_block`。`hdu` 在分配阶段计算 `alloc_waw_block = alloc_ex_info_bus_i[1] || (alloc_ex_info_bus_i == EX_INFO_BJP)`，精确覆盖 `EX_INFO_DIV`（`3'b010`）、`EX_INFO_CSR`（`3'b011`）、`EX_INFO_OTHER`（`3'b110`）与 `EX_INFO_BJP`（`3'b100`）四类在途指令。

若在派遣级将 `fifo_valid[i]`、`fifo_waw_block[i]`、`!commit_oh[i]`、5 位 `fifo_rd_addr[i] == rd_addr` 以及 `rd_we` 串联在同一组合链中扫描 4 个槽位，会在 150 MHz 频率下形成过深的 LUT 级联。当前 RTL 采用“次态预合并 + 二级均衡比较树”结构对其进行拆分优化：

- **次态预合并寄存器 `fifo_waw_active_q[3:0]`**：在记分牌次态逻辑中提前计算 `fifo_waw_active_n = fifo_valid_n & fifo_waw_block_n` 并随上升沿寄存为 `fifo_waw_active_q`，在比较路径前级省去 1 个输入变量。
- **第 1 级（4 槽 5 位拆分并行比较）**：将每个槽位的 5 位目的寄存器比较拆分为低 3 位与高 2 位两个并行单 LUT6 节点：
  - `rd_waw_lo_eq[i] = (fifo_rd_addr[i][2:0] == rd_addr[2:0])`（6 输入：3 位槽地址与 3 位 `rd_addr`）；
  - `rd_waw_hi_eq[i] = fifo_waw_active_q[i] && !commit_oh[i] && (fifo_rd_addr[i][4:3] == rd_addr[4:3])`（6 输入：2 位槽地址、2 位 `rd_addr`、`fifo_waw_active_q[i]` 与 `commit_oh[i]`）。
- **第 2 级（成对归约）**：将 4 槽比较结果两两归约为 `rd_waw_pair01 = (rd_waw_lo_eq[0] && rd_waw_hi_eq[0]) || (rd_waw_lo_eq[1] && rd_waw_hi_eq[1])` 与 `rd_waw_pair23 = (rd_waw_lo_eq[2] && rd_waw_hi_eq[2]) || (rd_waw_lo_eq[3] && rd_waw_hi_eq[3])`，各占 1 个 4 输入 LUT。
- **第 3 级（末级合流）**：合并得到 `rd_waw_any_hit = rd_waw_pair01 || rd_waw_pair23`，并在末级分别与 `rd_we` 及 `inst_valid_i` 合流输出 `waw_hazard_o = rd_we && rd_waw_any_hit` 与 `waw_blocked_o = inst_valid_i && rd_we && rd_waw_any_hit`。该结构使 4 槽 WAW 扫描的组合深度均衡收敛，并使晚到的 `commit_oh` 与 `rd_we` 各自落在最优级次。

### 4.3 双源最近分配表、`rs*_dep` 时钟使能解耦与 `rs*_held_override` 机制

为避免在派遣级对 4 槽记分牌逐槽搜索最新写入者，`hdu` 为 `rs1` 与 `rs2` 分别例化一张 32×2 位分布式 LUTRAM 最近分配表 `latest_owner_rs1` 与 `latest_owner_rs2`。新分配槽位的目的寄存器编号与 `commit_id_o` 先打一拍寄存至 `owner_alloc_valid_q`、`owner_alloc_addr_q` 与 `owner_alloc_id_q`，下一周期再写入两张 LUTRAM，从而缩短发射控制到 LUTRAM 写使能的扇出路径；若发生冲刷回滚且 `prev_fifo_push_id == owner_alloc_id_q`，则由 `owner_alloc_live_q` 屏蔽该延迟表项的写入与转发。

对下一条指令（`next_rs1_addr_i` 与 `next_rs2_addr_i`）的依赖预查询按三级优先级合并：本拍同寄存器分配命中（`next_rs*_alloc_match`）优先于延迟写表寄存器前递命中（`next_rs*_owner_forward`），否则读取 LUTRAM 表项，并以 `fifo_valid_post_retire` 与 `fifo_rd_addr` 校验该槽位是否仍存活且归属相同寄存器。四级流水线直接使用上述组合预查询结果；五级流水线则例化 `gen_p5_perf_sticky_retire` 侧带依赖保持结构，并通过以下三项电路设计解除高扇出 CE 耦合：

1. **主依赖寄存器与多条件 CE 解耦**：主侧带寄存器 `rs1_dep_id_q`、`rs2_dep_id_q`、`rs1_dep_live_q` 与 `rs2_dep_live_q` 的更新条件仅保留单一信号 `id_payload_advance_i`（即 `else if (id_payload_advance_i)`），不再在停顿分支内混入提交退休或覆盖写入条件，使主依赖寄存器的时钟使能引脚完全脱离多条件组合逻辑。
2. **停顿覆盖寄存器 `rs*_held_override_id_q` 独立捕获**：在 ID 级停顿期间（`id_payload_advance_i == 0`），若下游等待队列中的较早指令被发射分配并写回当前冻结指令所需的源寄存器（`rs*_held_alloc_hit = sidecar_alloc_valid && held_rs*_alloc_match_i`），新分配的 `commit_id_o` 直接锁存进专用覆盖编号寄存器 `rs1_held_override_id_q` 或 `rs2_held_override_id_q`。这两个覆盖寄存器的写使能仅依赖 `rs*_held_alloc_hit`，完全脱离 `id_payload_advance_i`。
3. **无 CE 覆盖标志与粘滞退休标志**：覆盖有效标志 `rs*_held_override_q` 与粘滞退休标志 `rs*_dep_retire_q` 均不设 CE 门控，`id_payload_advance_i` 仅经单级 LUT 驱动触发器 D 端：
   - `rs*_held_override_q <= !id_payload_advance_i && (rs*_held_override_q || rs*_held_alloc_hit)`；
   - `rs*_dep_retire_q <= !id_payload_advance_i && !rs*_held_alloc_hit && (rs*_dep_retire_q || rs*_dep_retire)`。
   当 `id_payload_advance_i` 恢复为高、指令推进至下一条时，上述覆盖标志与粘滞退休标志在同拍清零；停顿期间若发生新的覆盖分配（`rs*_held_alloc_hit` 为高），`rs*_dep_retire_q` 同步清零以使新依赖生效。查询输出端通过 `rs*_eff_dep_id = rs*_held_override_q ? rs*_held_override_id_q : rs*_dep_id_q` 与 `rs*_dep_visible_live = (rs*_held_override_q || rs*_dep_live_q) && !rs*_dep_retire_q` 合成当前有效依赖编号与存活状态。

### 4.4 旁路归属掩码、AGU 统一转发与末端阻塞选择

`hdu` 为 ALU、LSU 与 MUL 分别维护 4 位独热旁路归属掩码向量：

- **ALU 双 Bank 乒乓归属（`alu_bank_owner_oh[0:1]`）**：由 1 位翻转指针 `alu_alloc_bank`（输出为 `alu_result_bank_o`）交替指向当前分配的 Bank。每当 ALU 或 BJP 写回指令分配槽位时，对应 `alloc_slot_oh` 写入当前所选 ALU Bank 的归属向量并翻转指针，支持连续两条单周期指令的结果同时驻留双 Bank 旁路缓冲。
- **LSU 与 MUL 归属（`lsu_bank_owner_oh` 与 `mul_bank_owner_oh`）**：当 LSU 或 MUL 实时旁路有效、槽位存活且未在当拍提交时，记入对应归属向量；当参数 `LSU_BYPASS_COMMITS_NEXT_CYCLE = 1'b1` 时，由于集成 WBU 在次拍直接提交相同加载数据，`lsu_bank_owner_oh` 无需锁存跨拍状态。
- **统一清除与 AGU 早期转发**：每拍更新全部四个归属向量前，均先按 `clear_bank_oh = retire_oh | alloc_set_oh` 清除已提交、已回滚及即将复用的槽位归属。对于访存指令的基址操作数 `rs1`，只要满足 `rs1_agu_forward_candidate = is_mem_inst_i && rs1_re && rs1_still_live` 且下游 AGU 转发有效位向量 `agu_forward_valid_i[rs1_latest_id]` 为高（同时覆盖已就绪的 ALU 与 LSU 结果），即拉高 `agu_forward_op1_o` 直接向地址生成路径转发。

在关键路径压缩方面，`hdu` 将晚到的 WBU 提交编号（`commit_valid_i`、`commit_id_i`）与乘法实时旁路（`mul_bypass_i`、`mul_bypass_id_i`）均推迟至末级注入：先独立于提交信号与乘法实时旁路并行算出存活就绪标志 `rs*_ready_if_live_no_mul`，再结合 2 位提交比较 `rs*_commit_hit_raw` 得到 `rs*_dep_blocked_no_mul`，最后在输出端通过 `rs*_dep_blocked_o = rs*_dep_blocked_no_mul && (rs*_commit_hit_raw || !rs*_mul_bypass_hit)` 合并晚到的乘法实时旁路，缩短乘法旁路至发射仲裁的组合深度。

旁路来源编码 `bypass_src_op1_o` 与 `bypass_src_op2_o` 及 Bank 选择输出如下：

| `bypass_src_op1/2_o` 编码 | 含义 | `bypass_bank_op1/2_o` 取值 | 说明 |
| --- | --- | --- | --- |
| `2'b00`（`BYPASS_SRC_NONE`） | 不使用执行级旁路 | `1'b0` | 直接使用 GPR 读出数据（含 GPR 内部 WBU 同拍写回前递） |
| `2'b01`（`BYPASS_SRC_ALU`） | 选择 ALU 旁路 Bank | `0` 选择 Bank 0，`1` 选择 Bank 1 | 依据 `rs*_live_oh & alu_bank_owner_oh[1]` 选中对应乒乓 Bank |
| `2'b10`（`BYPASS_SRC_LSU`） | 选择 LSU 加载旁路 | `1'b0` | 包含实时加载旁路、锁存 LSU 归属 Bank 及同拍提交可见旁路 |
| `2'b11`（`BYPASS_SRC_MUL`） | 选择 MUL 乘法旁路 | `1'b0` | 仅对 ALU 与 MUL 后继指令使能，涵盖实时旁路与锁存归属 Bank |

### 4.5 三级流水线紧凑型 HDU

当 `PIPELINE_STAGES = 3` 时，`hdu_select` 例化 `hdu_stage3_compact`。该模块去除分布式 LUTRAM 最近分配表与全部旁路归属逻辑，改用 4 槽并行 CAM 结构维护 4 位物理槽位有效位 `slot_valid`、4 项 5 位目的寄存器地址 `slot_rd_addr` 与 4 位架构存活位 `arch_live`。发生冲刷（`flush_pop_i = 1`）时，仅将 `arch_live` 归零以消除新路径与已废弃旧指令之间的伪冒险，而 `slot_valid` 保持不变，直至在途长延迟指令返回 `commit_valid_i` 后再释放物理槽位。同时通过 `stage3_tag_query_valid_i`/`stage3_tag_query_id_i` 为写回路径提供物理槽位有效标志 `stage3_tag_valid_o` 与目的寄存器编号 `stage3_tag_waddr_o`。

### 4.6 指令序列逐拍推演与时序分析

为说明 `idu_id_pipe` 乒乓缓冲解耦、IRS 缓存与冲刷恢复、二级 WAW 检测树、RAW 旁路解除以及原子屏障锁的协同过程，下文给出三组具体指令序列的逐拍推演实例。

#### 实例一：RAW 写后读暂停、乒乓寄存保持与 LSU 实时旁路解除

考虑五级流水线顺序流入如下指令序列：
- `I0`: `lw x1, 0(x10)`（长延迟访存加载，目的寄存器 `x1`，路由 `EX_INFO_LOAD`）
- `I1`: `addi x3, x2, 4`（单周期 ALU 指令，无依赖，目的寄存器 `x3`）
- `I2`: `add x4, x1, x2`（源操作数 `rs1 = x1` 存在对 `I0` 的 RAW 依赖）
- `I3` 至 `I7`：`sub`、`xor`、`or`、`and`、`sll` 等无依赖后续指令

![五级流水线数据冒险检测、乒乓寄存保持与 LSU 实时旁路解除时序图](figures/idu_hdu_timing.png)

各周期状态变化如下：

- **T0 至 T1（乒乓翻转与正常流水发射）**：T0 拍 `payload_bank_sel_q = 0`，`idu_id_pipe` 由 Bank 0 输出 `I0`（同时 Bank 1 采样 `I1`），记分牌全空（`fifo_valid = 4'b0000`），HDU 分配 `commit_id_o = 0`。T1 拍 `payload_bank_sel_q` 翻转为 `1`，由 Bank 1 输出 `I1`（Bank 0 采样 `I2`），`I1` 无依赖并分配 `commit_id_o = 1`，此时 `fifo_valid = 4'b0001`，IRS 队列计数为 0 处于直通状态。
- **T2 至 T3（RAW 写后读阻塞、`payload_bank_sel_q` 保持与 IRS 暂存）**：T2 拍 `payload_bank_sel_q` 翻转为 `0`，由 Bank 0 输出 `I2`，HDU 侧带寄存器 `rs1_dep_valid_o = 1`、`rs1_dep_id_o = 0`。由于 `I0` 加载数据尚未返回，HDU 拉高 `raw_hazard_o`，CTRL 置位 `CU_STALL_ID = 1`。受停顿控制，`payload_bank_sel_q` 在 T3 拍保持为 `0` 冻结 Bank 0 输出，22 位直出触发器同步保持 `I2` 的地址与使能字段；同拍 WBU 提交 `I1`（`commit_valid_i = 1`、`commit_id_i = 1`），T3 拍 `fifo_valid` 释放槽 1 回退为 `4'b0001`。停顿期间 IRS 于 T2、T3 拍上升沿依次将 `I3` 与 `I4` 压入分体环形存储体，队列计数升至 2，前端取指未产生气泡。
- **T4（LSU 实时旁路解除阻塞）**：LSU 返回 `I0` 加载数据并置位 `lsu_load_bypass_i = 1`（携带编号 0）。HDU 匹配 `rs1_latest_id == 0`，当拍将 `bypass_src_op1_o` 切换为 `2'b10`（`LSU`），撤销 `raw_hazard_o` 与 `CU_STALL_ID`。`I2` 携带 LSU 旁路数据发射并分配当前最低空闲槽 `commit_id_o = 1`；同时 IRS 排出队首 `I3` 并在同拍压入 `I5`。
- **T5 至 T8（提交释放与队列排空）**：T5 拍 `payload_bank_sel_q` 恢复翻转至 `1` 输出 `I3`，同拍 `I0` 正式提交（`commit_id_i = 0`）释放槽 0，而 `I3` 分配空闲槽 `commit_id_o = 2`，次拍 `fifo_valid` 更新为 `4'b0110`。T6 拍 `I2` 提交释放槽 1，`I4` 分配新释放的槽 0；伴随 IF/ID 侧 2 拍间隙，IRS 依次排出 `I4` 与 `I5` 后于 T7 拍归零恢复直通，流水线回到全速单周期发射。

#### 实例二：长延迟除法触发二级 WAW 检测树阻塞与原子指令全屏障锁

考虑五级流水线顺序流入如下包含多周期除法、同目的寄存器写后写与原子读改写的指令序列：
- `J0`: `div x8, x9, x10`（多周期除法，`ex_info = EX_INFO_DIV = 3'b010`，`rd = x8`，发射时置位 `alloc_waw_block = 1`）
- `J1`: `addi x8, x11, 1`（单周期 ALU 指令，`rd = x8`，与在途 `J0` 产生 WAW 冒险）
- `J2`: `amoadd.w x12, x13, (x14)`（A 扩展原子指令，携带 `full_barrier_i = 1`）

各周期记分牌与冒险信号逐拍推演如下表所示：

| 周期 | ID/EX 指令 | `fifo_valid` | `fifo_waw_active_q` | 关键比较与冒险信号状态 | 发射与锁行为说明 |
| --- | --- | --- | --- | --- | --- |
| C0 | `J0: div x8` | `4'b0000` | `4'b0000` | 无冒险，`commit_id_o = 0`，`alloc_waw_block = 1` | `J0` 正常发射进入除法单元；上升沿置位 `fifo_valid[0]` 与 `fifo_waw_active_q[0]`，`fifo_rd_addr[0] <= x8` |
| C1 | `J1: addi x8` | `4'b0001` | `4'b0001` | 将 `x8`（`5'b01000`）按低 3 位 `3'b000` 与高 2 位 `2'b01` 拆分，槽 0 满足 `rd_waw_lo_eq[0] = 1`、`rd_waw_hi_eq[0] = 1` 且 `fifo_waw_active_q[0] & !commit_oh[0] = 1`，经 `rd_waw_pair01` 归约拉高 `waw_blocked_o = 1` | 触发 `CU_STALL_ID = 1` 冻结 `J1`，防止 `addi` 先于 `div` 写入 `x8` 后被旧除法结果覆盖；`long_inst_atom_lock_o = 1` |
| C2..Ck-1 | `J1: addi x8` | `4'b0001` | `4'b0001` | `commit_oh[0] = 0`，`waw_blocked_o` 保持为 1 | `J1` 持续冻结在 `idu_id_pipe` 中，后续 `J2` 暂存于 IRS 槽 0；`long_inst_atom_lock_o` 保持为 1 |
| Ck | `J1: addi x8` | `4'b0001` | `4'b0001` | `J0` 除法完成提交：`commit_valid_i = 1`、`commit_id_i = 0`，`commit_oh[0] = 1` 在第 1 级屏蔽 `rd_waw_hi_eq[0] = 0` | `waw_blocked_o` 当拍降为 0，`J1` 立即解除阻塞发射并分配槽 1（`ex_info = ALU`，`alloc_waw_block = 0`）；上升沿释放槽 0、置位槽 1 |
| Ck+1 | `J2: amoadd.w` | `4'b0010` | `4'b0000` | `full_barrier_i = 1` 且 `scoreboard_busy = 1`，拉高 `barrier_hazard_o = 1` | `J2` 虽无 RAW/WAW 冒险，但因记分牌尚有在途 `J1` 而被屏障阻塞；`long_inst_atom_lock_o = 1` 同步屏蔽不安全中断 |
| Ck+2 | `J2: amoadd.w` | `4'b0010` | `4'b0000` | `J1` 在 Ck+1 拍结束提交或本拍提交释放槽 1；待 Ck+2 拍 `fifo_valid = 4'b0000` 时 `scoreboard_busy = 0` | `barrier_hazard_o` 降为 0，`J2` 分配 `commit_id_o = 0` 独占发射执行原子读改写事务 |

补充说明（ID 停顿期间的 `/CE` 解耦与 `rs*_held_override` 捕获）：在五级流水线中，当主指令停顿于 `idu_id_pipe`（`id_payload_advance_i = 0`）而等待槽中的更早指令恰于同拍发射并写入当前停顿指令的源寄存器（例如停顿指令读取 `rs1 = x6`，等待槽指令本拍发射并分配 `commit_id_o = 3` 写 `x6`）时，主依赖寄存器 `rs1_dep_id_q` 的时钟使能保持关闭，不参与停顿期间的切换；此时外部比较脉冲 `held_rs1_alloc_match_i = 1` 仅触发独立小寄存器组置位 `rs1_held_override_q = 1` 并锁存 `rs1_held_override_id_q = 2'd3`，下一拍再与主寄存器输出选择合流，确保依赖追踪准确且主寄存器 `/CE` 扇出不被停顿覆盖路径污染。

#### 实例三：IRS 蓄满背压、单拍延迟冲刷屏蔽与 HDU 记分牌回滚

当后端长时间停顿导致深度为 3 的 IRS 蓄满，且随后由执行级判定分支预测失败并触发全局冲刷时，IRS、`idu_id_pipe` 与 HDU 的协同恢复时序如下图所示：

![IDU 指令保留栈蓄满背压、单拍延迟冲刷屏蔽与 HDU 记分牌回滚时序图](figures/idu_irs_flush_timing.png)

各周期关键行为如下：

- **T0 至 T2（后端停顿与 IRS 逐拍缓存）**：T0 拍更早的合法在途指令 `I0` 占用记分牌槽 0（`fifo_valid = 4'b0001`），错误预测路径上的 `I1` 在 T0 拍发射并分配槽 1，使 T1 拍 `fifo_valid` 变为 `4'b0011` 且 `prev_fifo_push_id = 1`。T1 拍后端拉高 `CU_STALL_ID`，ID/EX 级冻结在 `I2`，同时 IF/ID 到达的 `I3` 在 T1 拍上升沿压入 IRS（T2 拍 `fifo_count = 1`）；T2 拍上升沿继续压入 `I4`（T3 拍 `fifo_count = 2`）。
- **T3 至 T4（IRS 蓄满并反压前端取指）**：T3 拍上升沿 IRS 吸收 `I5` 后达到最大深度 3（T4 拍 `fifo_count = 3`），组合输出立即拉高 `irs_stall_flag_o`，CTRL 同步置位 `CU_STALL_IF` 暂停 IFU 取指，使 `I6` 保持在 IF/ID 边界而不丢失。
- **T5（执行级冲刷与未提交 `commit id` 回滚）**：执行级判定分支预测失败，拉高 `CU_FLUSH` 与 `flush_pop_i`。HDU 依据最近入队记录（`prev_fifo_push_valid = 1`、`prev_fifo_push_id = 1`）在当拍拉高 `rollback_last_push`，生成 `rollback_oh = 4'b0010`，准确撤销错误路径指令 `I1` 占用的槽 1 并保留合法指令 `I0` 的槽 0（同时由 `dispatch` 通知 WBU 同步撤销对应的写回编号表项）。
- **T6 至 T8（保留栈清空、单拍输出屏蔽与恢复发射）**：T6 拍 IRS 内的 `flush_pending_q` 与 `idu_id_pipe` 内的 `flush_pending` 同步置高。IRS 逻辑强制置空并撤销 `irs_stall_flag_o` 与 `CU_STALL_IF`，ID/EX 输出 `inst_valid_o` 被单拍屏蔽为 0，记分牌有效槽回退为 `4'b0001`。T7 拍旧指令 `I0` 正常提交（`commit_valid_i = 1`、`commit_id_i = 0`）释放槽 0，新路径恢复指令 `R0` 经 IF/ID 到达并直通空 IRS；T8 拍 `R0` 进入 ID/EX 级以 `inst_valid_o = 1` 与 `fifo_valid = 4'b0000` 恢复全速发射。

### 4.7 HDU 接口端口表

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 处理器主时钟信号 | 上升沿更新记分牌、归属向量与依赖寄存器 | 持续提供系统时钟 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位信号 | 低电平有效 | 复位清零槽位有效位、`fifo_waw_active_q`、归属向量、最近入队标志、侧带依赖及覆盖/退休标志 |
| `rd_we_valid` | 模块输入 | 1 | 派遣级请求分配记分牌槽位信号 | 高电平有效 | 暂停阻塞时下游拉低该信号，不执行槽位分配 |
| `alloc_cancel_i` | 模块输入 | 1 | 本拍指令因异常或取消而撤销分配标志 | 高电平有效 | 为高时抑制本拍 `alloc_valid` 与延迟写表更新 |
| `id_payload_advance_i` | 模块输入 | 1 | ID/EX 级指令推进使能 | 高电平有效 | 作为五级流水线主依赖寄存器唯一 CE；为低（暂停）时启用覆盖与粘滞退休跟踪 |
| `next_rs1_addr_i` | 模块输入 | 5 | 下一条待译码指令的 `rs1` 地址 | 组合预查询输入 | 暂停时随 IDU 组合输出保持，供 `latest_owner_rs1` 提前读取 |
| `next_rs2_addr_i` | 模块输入 | 5 | 下一条待译码指令的 `rs2` 地址 | 组合预查询输入 | 暂停时随 IDU 组合输出保持，供 `latest_owner_rs2` 提前读取 |
| `held_rs1_alloc_match_i` | 模块输入 | 1 | ID 停顿期间本拍分配目的寄存器命中等待指令 `rs1` 标志 | 高电平有效 | 五级流水线触发 `rs1_held_override_id_q` 独立捕获新 `commit_id_o` 并置位 `rs1_held_override_q` |
| `held_rs2_alloc_match_i` | 模块输入 | 1 | ID 停顿期间本拍分配目的寄存器命中等待指令 `rs2` 标志 | 高电平有效 | 五级流水线触发 `rs2_held_override_id_q` 独立捕获新 `commit_id_o` 并置位 `rs2_held_override_q` |
| `rd_addr` | 模块输入 | 5 | 当前指令目的寄存器编号 | `rd_we` 为高时有效 | 输入二级均衡 WAW 比较树（按 `[2:0]` 与 `[4:3]` 拆分比较） |
| `rs1_addr_i` | 模块输入 | 5 | 当前指令源寄存器 `rs1` 编号 | `rs1_re` 为高时有效 | 三级流水线用于 4 槽 CAM 匹配；四/五级流水线由预查询与侧带依赖承接 |
| `rs2_addr_i` | 模块输入 | 5 | 当前指令源寄存器 `rs2` 编号 | `rs2_re` 为高时有效 | 三级流水线用于 4 槽 CAM 匹配；四/五级流水线由预查询与侧带依赖承接 |
| `rd_we` | 模块输入 | 1 | 当前指令写通用寄存器使能 | 高电平有效 | 在 WAW 比较树末级合流并参与结构冒险判定 |
| `rs1_re` | 模块输入 | 1 | 当前指令读 `rs1` 使能 | 高电平有效（`x0` 已在译码屏蔽） | 为低时屏蔽 `rs1` 依赖与旁路请求 |
| `rs2_re` | 模块输入 | 1 | 当前指令读 `rs2` 使能 | 高电平有效（`x0` 已在译码屏蔽） | 为低时屏蔽 `rs2` 依赖与旁路请求 |
| `ex_info_bus` | 模块输入 | 3 | 当前指令执行单元路由类别 | `inst_valid_i` 为高时有效 | 决定后继指令是否允许使用 ALU、LSU 或 MUL 旁路 |
| `inst_valid_i` | 模块输入 | 1 | 当前查询指令有效标志 | 高电平有效 | 为低时所有阻塞汇总输出强制为 0 |
| `is_mem_inst_i` | 模块输入 | 1 | 当前指令为访存指令标志 | 高电平有效 | 决定是否启用 `rs1` 的 AGU 早期基址转发候选路径 |
| `is_mem_store_i` | 模块输入 | 1 | 当前指令为存储指令标志 | 高电平有效 | 为高时允许 `rs2` 写数据使用 ALU 与 LSU 旁路 |
| `bjp_cond_compare_i` | 模块输入 | 1 | 当前指令为条件分支比较标志 | 高电平有效 | 为高时允许条件分支双源操作数使用 ALU 与 LSU 旁路 |
| `full_barrier_i` | 模块输入 | 1 | 当前指令需要全记分牌屏障标志 | 高电平有效 | 记分牌非空时触发 `barrier_hazard_o` 阻塞 |
| `agu_forward_valid_i` | 模块输入 | 4 | 下游 AGU 早期结果有效位向量（按 `commit id` 索引） | 对应位为高表示该 ALU 或 LSU 槽位结果已就绪 | 与 `rs1_agu_forward_candidate` 联合判定 `agu_forward_op1_o` |
| `lsu_load_bypass_i` | 模块输入 | 1 | LSU 加载实时旁路有效标志 | 高电平有效 | 命中当前依赖编号时解除写后读阻塞并输出 LSU 旁路选择 |
| `lsu_load_bypass_commit_now_i` | 模块输入 | 1 | LSU 旁路与本拍 WBU 提交同拍同步标志 | 高电平有效 | 用于在同拍提交时保持对后继指令的 LSU 旁路可见性 |
| `lsu_load_bypass_id_i` | 模块输入 | 2 | LSU 实时旁路对应的 `commit id` | `lsu_load_bypass_i` 为高时有效 | 与 `rs1_latest_id`/`rs2_latest_id` 比较并更新 LSU 归属向量 |
| `mul_bypass_i` | 模块输入 | 1 | MUL 乘法实时旁路有效标志 | 高电平有效 | 在 `rs*_dep_blocked_o` 末级注入，命中 ALU/MUL 后继指令依赖时解除阻塞 |
| `mul_bypass_id_i` | 模块输入 | 2 | MUL 实时旁路对应的 `commit id` | `mul_bypass_i` 为高时有效 | 与依赖编号比较并更新 MUL 归属向量 |
| `alloc_rd_addr_i` | 模块输入 | 5 | 本拍实际发射分配的目的寄存器地址 | `rd_we_valid && !alloc_cancel_i` 时有效 | 写入选中的空槽 `fifo_rd_addr` 及延迟写表寄存器 |
| `alloc_rd_we_i` | 模块输入 | 1 | 本拍实际发射分配的写寄存器使能 | 高电平有效 | 门控延迟写表更新、WAW 阻塞标志及 ALU 旁路归属置位 |
| `alloc_ex_info_bus_i` | 模块输入 | 3 | 本拍实际发射分配的执行单元类别 | 分配有效时有效 | 决定新分配槽位的 `fifo_waw_block`、`fifo_waw_active_q` 与 ALU 乒乓体归属 |
| `commit_valid_i` | 模块输入 | 1 | 来自 WBU 的在途指令提交有效标志 | 高电平有效 | 释放对应 `commit_id_i` 槽位、清除旁路归属并参与 WAW/RAW 末端解除 |
| `commit_id_i` | 模块输入 | 2 | 来自 WBU 的提交编号 | `commit_valid_i` 为高时有效 | 定位待释放记分牌槽位与末级 2:1 阻塞选择 |
| `commit_reg_we_i` | 模块输入 | 1 | 提交指令写通用寄存器使能（封装兼容端口） | `commit_valid_i` 为高时有效 | 保留 `hdu_select` 接口兼容，槽位释放以 `commit_valid_i` 与 `commit_id_i` 为准 |
| `commit_reg_waddr_i` | 模块输入 | 5 | 提交指令目的寄存器地址（封装兼容端口） | `commit_valid_i` 为高时有效 | 保留 `hdu_select` 接口兼容，不参与四/五级流水线槽位释放比较 |
| `flush_pop_i` | 模块输入 | 1 | 流水线冲刷回滚信号 | 高电平有效 | 四/五级流水线撤销最近入队槽位并屏蔽匹配延迟写表；三级流水线仅清零 `arch_live` |
| `commit_id_o` | 模块输出 | 2 | 新分配的在途提交编号 | 存在空闲槽位时为最低编号空槽 | 记分牌满时默认输出 `2'd0` 且 `fifo_full_o` 为高 |
| `long_inst_atom_lock_o` | 模块输出 | 1 | 记分牌非空忙锁信号 | 任意记分牌槽位有效时为高 | 供 CLINT 中断裁决与原子操作序列化使用；复位输出 0 |
| `non_alu_busy_o` | 模块输出 | 1 | 保留状态输出 | 恒为 0 | 固定输出 0 |
| `bypass_src_op1_o` | 模块输出 | 2 | 操作数 1 旁路来源编码 | `inst_valid_i` 且 `rs1_re` 有效时生效 | 编码见 4.4 节表；三级流水线恒为 `2'b00`；复位输出 `2'b00` |
| `bypass_src_op2_o` | 模块输出 | 2 | 操作数 2 旁路来源编码 | `inst_valid_i` 且 `rs2_re` 有效时生效 | 编码见 4.4 节表；三级流水线恒为 `2'b00`；复位输出 `2'b00` |
| `bypass_bank_op1_o` | 模块输出 | 1 | 操作数 1 ALU 旁路 Bank 选择 | `bypass_src_op1_o == 2'b01` 时有效 | `0` 选择 Bank 0，`1` 选择 Bank 1；其余来源或三级流水线恒为 0 |
| `bypass_bank_op2_o` | 模块输出 | 1 | 操作数 2 ALU 旁路 Bank 选择 | `bypass_src_op2_o == 2'b01` 时有效 | `0` 选择 Bank 0，`1` 选择 Bank 1；其余来源或三级流水线恒为 0 |
| `alu_result_bank_o` | 模块输出 | 1 | 本拍 ALU 新分配结果的写入 Bank 编号 | 发射分配 ALU/BJP 写回指令时有效 | 随每次 ALU 写回分配自动翻转；三级流水线恒为 0；复位输出 0 |
| `waw_hazard_o` | 模块输出 | 1 | WAW 冒险原始检测标志 | `rd_we && rd_waw_any_hit` 时为高 | 不受 `inst_valid_i` 门控；复位输出 0 |
| `waw_blocked_o` | 模块输出 | 1 | WAW 冒险有效阻塞标志 | `inst_valid_i && rd_we && rd_waw_any_hit` 时为高 | 汇总至 `hazard_blocked_o`；复位输出 0 |
| `fifo_full_o` | 模块输出 | 1 | 记分牌 4 槽全满标志 | 4 个槽位全部有效时为高 | 参与结构冒险判断；复位输出 0 |
| `struct_hazard_o` | 模块输出 | 1 | 结构冒险阻塞标志 | `inst_valid_i && rd_we && fifo_full_o` 时为高 | 汇总至 `hazard_blocked_o`；复位输出 0 |
| `barrier_hazard_o` | 模块输出 | 1 | 全记分牌屏障冒险阻塞标志 | `inst_valid_i && full_barrier_i && scoreboard_busy` 时为高 | 汇总至 `hazard_blocked_o`；复位输出 0 |
| `raw_hazard_o` | 模块输出 | 1 | RAW 数据冒险阻塞标志 | `inst_valid_i && (rs1_dep_blocked_o \|\| rs2_dep_blocked_o)` 时为高 | 汇总至 `hazard_blocked_o`；复位输出 0 |
| `hazard_blocked_o` | 模块输出 | 1 | 任意冒险汇总阻塞标志 | 四类冒险任一有效时为高 | 送往派遣级与 CTRL 触发流水线停顿；复位输出 0 |
| `rs1_dep_blocked_o` | 模块输出 | 1 | 源寄存器 `rs1` 未就绪阻塞标志 | `rs1` 存在未就绪依赖时为高 | 经末端提交选择与晚到乘法旁路注入生成；复位输出 0 |
| `rs2_dep_blocked_o` | 模块输出 | 1 | 源寄存器 `rs2` 未就绪阻塞标志 | `rs2` 存在未就绪依赖时为高 | 经末端提交选择与晚到乘法旁路注入生成；复位输出 0 |
| `agu_forward_op1_o` | 模块输出 | 1 | `rs1` 启用 AGU 早期基址转发标志 | 满足候选条件且 `agu_forward_valid_i[rs1_latest_id]` 有效时为高 | 统一支持 ALU 与 LSU 就绪结果；三级流水线恒为 0；复位输出 0 |
| `agu_forward_candidate_op1_o` | 模块输出 | 1 | `rs1` 具备 AGU 早期转发候选条件标志 | 访存指令依赖未提交槽位（`is_mem_inst_i && rs1_re && rs1_still_live`）时为高 | 三级流水线恒为 0；复位输出 0 |
| `rs1_dep_valid_o` | 模块输出 | 1 | `rs1` 存在未提交在途依赖标志 | `rs1_re && rs1_latest_live` 为高时有效 | 复位输出 0 |
| `rs1_dep_id_o` | 模块输出 | 2 | `rs1` 依赖的在途 `commit id` | 直接输出 `rs1_latest_id`，由消费端按 `rs1_dep_valid_o` 或候选标志门控 | 避免 `lsu_bypass_commit_same` 串入 AGU 基址选择 |
| `rs1_dep_has_older_o` | 模块输出 | 1 | 保留输出 | 恒为 0 | 固定输出 0 |
| `rs2_dep_valid_o` | 模块输出 | 1 | `rs2` 存在未提交在途依赖标志 | `rs2_re && rs2_latest_live` 为高时有效 | 复位输出 0 |
| `rs2_dep_id_o` | 模块输出 | 2 | `rs2` 依赖的在途 `commit id` | 直接输出 `rs2_latest_id`，由消费端按 `rs2_dep_valid_o` 门控 | 保持与寄存依赖编号一致 |
| `rs2_dep_has_older_o` | 模块输出 | 1 | 保留输出 | 恒为 0 | 固定输出 0 |
| `stage3_arch_live_o` | 模块输出 | 4 | 三级流水线架构存活槽位掩码 | 三级流水线有效，四/五级流水线恒为 `4'b0000` | `flush_pop_i` 为高时组合清零；复位输出 `4'b0000` |
| `stage3_tag_query_valid_i` | 模块输入 | 1 | 三级流水线写回编号查询有效请求 | 三级流水线高电平有效 | 四/五级流水线忽略 |
| `stage3_tag_query_id_i` | 模块输入 | 2 | 三级流水线写回编号查询槽位号 | `stage3_tag_query_valid_i` 为高时有效 | 四/五级流水线忽略 |
| `stage3_tag_valid_o` | 模块输出 | 1 | 三级流水线写回编号查询命中标志 | 三级流水线且查询槽位物理有效时为高 | 四/五级流水线恒为 0 |
| `stage3_tag_waddr_o` | 模块输出 | 5 | 三级流水线写回编号对应的目的寄存器编号 | `stage3_tag_valid_o` 为高时有效 | 未命中或四/五级流水线恒为 `5'd0` |

## 5. 流水线控制单元（CTRL）设计

流水线控制单元 `ctrl` 为纯组合逻辑模块，集中接收来自 EXU 的分支跳转与执行级停顿请求、CLINT 的异常与中断冲刷请求、HDU 的数据冒险停顿请求以及 IRS 的保留栈满背压请求，生成全局 4 位控制总线 `stall_flag_o` 以及送往取指级的 PC 重定向控制信号。

控制合成遵循分级优先级与逐级背压原则：

- **执行级停顿抑制本拍分支跳转**：当执行级处于停顿状态（`stall_flag_ex_i = 1`）时，CTRL 通过 `jump_flag_o = jump_flag_i & ~stall_flag_ex_i` 屏蔽本拍跳转输出，避免基于尚未稳定的执行结果触发误冲刷；`jump_addr_o` 组合透传 `jump_addr_i`。
- **全局冲刷标志（`stall_flag_o[0]`，`CU_FLUSH`）**：由有效跳转输出与 CLINT 中断或异常冲刷请求按位或合成（`jump_flag_o | flush_flag_clint_i`），拉高时触发 IRS 与 `idu_id_pipe` 的单拍延迟冲刷以及 HDU 记分牌回滚。
- **分层级停顿控制**：取指级停顿 `stall_flag_o[1]`（`CU_STALL_IF`）由 `stall_flag_irs_i` 驱动，仅在 IRS 蓄满无法吸收新取指项（或三级流水线处于异常保持状态）时暂停取指；译码级停顿 `stall_flag_o[2]`（`CU_STALL_ID`）由 `stall_flag_ex_i | stall_flag_hdu_i` 合成，冻结 `idu_id_pipe` 并驱动 IRS 暂存新指令；派遣级停顿 `stall_flag_o[3]`（`CU_STALL_DISPATCH`）仅由 `stall_flag_ex_i` 驱动，使数据冒险停顿严格局限在译码与派遣边界，不阻塞已在执行单元内运行的多周期指令推进与写回。

### 5.1 CTRL 接口端口表

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 处理器主时钟信号 | 保留接口，内部为纯组合逻辑 | 无时序状态 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位信号 | 保留接口，内部为纯组合逻辑 | 复位期间随各源请求信号复位而输出全 0 |
| `jump_flag_i` | 模块输入 | 1 | 来自 EXU 的分支或跳转冲刷请求 | 高电平有效 | 当 `stall_flag_ex_i` 为高时被屏蔽抑制 |
| `jump_addr_i` | 模块输入 | `XLEN` | 来自 EXU 的分支或跳转目标地址 | `jump_flag_i` 为高时有效 | 直接透传至 `jump_addr_o` |
| `stall_flag_ex_i` | 模块输入 | 1 | 来自 EXU 的执行级停顿请求 | 高电平有效 | 置位 `CU_STALL_DISPATCH` 与 `CU_STALL_ID`，同时抑制 `jump_flag_o` |
| `atom_opt_busy_i` | 模块输入 | 1 | 原子操作与记分牌忙状态输入 | 高电平有效 | 保留接口，当前流水线停顿由 HDU 屏障与 EXU 停顿显式控制 |
| `flush_flag_clint_i` | 模块输入 | 1 | 来自 CLINT 的异常或中断冲刷请求 | 高电平有效 | 直接置位 `CU_FLUSH`，不受 `stall_flag_ex_i` 抑制 |
| `stall_flag_hdu_i` | 模块输入 | 1 | 来自派遣级与 HDU 的数据冒险停顿请求（三级流水线含异常保持） | 高电平有效 | 仅置位 `CU_STALL_ID`，不阻塞下游执行级与未满 IRS |
| `stall_flag_irs_i` | 模块输入 | 1 | 来自 IRS 的满背压请求（三级流水线含异常保持） | 高电平有效 | 置位 `CU_STALL_IF` 暂停前端取指 |
| `stall_flag_o` | 模块输出 | 4 | 全局停顿与冲刷控制总线 | `[0]=CU_FLUSH`、`[1]=CU_STALL_IF`、`[2]=CU_STALL_ID`、`[3]=CU_STALL_DISPATCH`，均高电平有效 | 纯组合合成输出；所有请求无效时输出 `4'b0000` |
| `jump_flag_o` | 模块输出 | 1 | 送往取指级的有效跳转控制标志 | `jump_flag_i && !stall_flag_ex_i` 时为高 | 执行级停顿时强制输出 0 |
| `jump_addr_o` | 模块输出 | `XLEN` | 送往取指级的跳转目标地址 | `jump_flag_o` 为高时有效 | 组合直通 `jump_addr_i` |
