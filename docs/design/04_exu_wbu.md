[返回 SoC 系统级总索引](00_soc_system_overview.md)

# Alkaid 处理器执行与写回单元设计文档

## 1. 设计概述与架构协作

Alkaid 处理器采用“轻度乱序单发射、有限乱序完成”的主体微架构。在这一架构下，EXU（Execution Unit，执行单元）与 WBU（Write-Back Unit，写回单元）共同承担指令并发执行、快速结果前递、控制流修正、异常与中断协同以及多通道结果有序提交的职责。前端与派遣级每周期最多向 EXU 发射一条指令，EXU 内部划分出 ALU（Arithmetic Logic Unit，算术逻辑单元）、BRU（Branch Resolution Unit，分支判定单元）、MUL（Multiplier Unit，乘法单元）、DIV（Divider Unit，除法单元）、CSR（Control and Status Register，控制状态寄存器）执行单元以及 LSU（Load-Store Unit，加载存储单元）六条独立功能通道。单周期指令在当拍产生结果，而多周期乘法、长周期除法与可变延迟访存指令在各自通道内异步执行，执行期间不阻塞后续无数据冒险的短周期指令继续发射与完成。

为在多通道异步完成的前提下保持架构寄存器状态与程序次序一致，派遣级为每条需要写回通用寄存器的指令分配 2 位 `commit id`，由 HDU（Hazard Detection Unit，数据冒险检查单元）与 WBU 协同跟踪。EXU 各功能通道在结果就绪时携带对应的目的寄存器地址与 `commit id` 送入 WBU；WBU 对并发到达的多路写回请求进行固定优先级仲裁，通过写回队列吸收瞬时冲突，并利用 `commit id` 最新写回编号表过滤过期指令的写回，确保 WAW（Write-After-Write，写后写）场景下仅有最新指令能够更新 GPR（General-Purpose Register，通用寄存器堆），同时向 HDU 反馈 `commit_valid_o` 与 `commit_id_o` 释放记分牌槽位。

Alkaid 处理器通过 `PIPELINE_STAGES` 参数支持三级、四级和五级流水线配置，EXU 与 WBU 随流水级配置按以下方式组织：

- **三级流水线配置**：EXU 不例化本地旁路寄存器组，也不生成独立分支比较器，条件分支直接复用 ALU 比较标志；各功能单元采用紧凑写地址模式，仅携带 `commit id` 与有效标识，由 WBU 查询 HDU 编号表获取目的寄存器地址，并配置单项 ALU 暂存槽吸收同拍冲突。RV32 配置下的乘法器退化为单拍 33×33 有符号寄存实现，省略迭代状态机。
- **四级流水线配置**：EXU 例化本地旁路寄存器组以缓存最近完成的 ALU、LSU 与 MUL 结果，缩短数据冒险停顿；当 `ENABLE_PROFILE4_ALU_BRANCH_COMPARE` 置位时，条件分支继续复用 ALU 比较标志，否则启用旁路寄存器组内的本地条件分支比较器。WBU 启用深度为 1 的 MUL 写回队列、深度为 2 的 ALU 写回队列以及三份并行分布式最新写回编号表。
- **五级流水线配置（默认配置）**：EXU 完整启用旁路寄存器组与本地条件分支快速比较器，并在增强分支预测配置下向 WBU 提供预写抑制接口以配合前端冲刷。WBU 保持双队列缓冲、预寄存的 MUL 写回就绪标志、三份并行编号表以及打拍后 8:1 宽数据晚选结构，以支撑 150 MHz 高主频时序收敛。

![EXU 与 WBU 架构图](figures/exu_wbu_arch.png)

## 2. 执行单元微架构设计

EXU 顶层负责将派遣级送入的操作数、预译码控制位、预测信息与 `commit id` 分发至六个并行功能通道，并在内部汇合各通道的暂停请求、跳转修正信号、预测器训练信号与异常上报信号。所有功能单元的暂停标志经或逻辑合并为 `stall_flag_o` 送往全局控制单元 CTRL；所有写回使能均受中断取消信号 `int_assert_i` 屏蔽，确保异常或中断发生时错误路径指令不会修改架构状态。

### 2.1 算术逻辑单元（ALU）与 6:3 CSA 压缩树

ALU（`exu_alu.sv`）为纯组合单周期执行单元，支持 RV32I 与 RV64I 基础算术逻辑运算，并通过参数化条件生成块严格隔离 `Zba`（地址生成移位加法扩展）、`Zbb`（基础位操作扩展）、`Zbs`（单比特操作扩展）以及 RV64 的 32 位字运算通路，保证未启用扩展的配置不引入额外逻辑开销。

1. **共享加减法器与 Zba 移位加法**：单一主加减法器统一承担 `ADD`、`SUB`、`AUIPC`、`JAL` 以及 `Zba` 扩展的 `SH1ADD`、`SH2ADD`、`SH3ADD`。启用 `ENABLE_ZBA` 时，源操作数 1 在进入加法器前按指令类型左移 1 位、2 位或 3 位，再与源操作数 2 相加；RV64 模式下通过 `op_zext32` 对源操作数 1 执行低 32 位零扩展以支持 `ADD.UW` 与 `SH*ADD.UW`。
2. **分段并行比较器**：为缩短减法比较的进位传播延迟并绕开 `Zba` 移位多路器，ALU 独立于主加减法器构建分段并行无符号比较器。在 RV32 配置下，将 32 位操作数拆分为高 16 位 `[31:16]` 与低 16 位 `[15:0]` 并行执行 17 位补码减法与高半段相等判定，再合成无符号小于标志 `compare_lt_unsigned` 与有符号小于标志 `compare_lt_signed`；在 RV64 配置下，则拆分为高 32 位 `[63:32]` 与低 32 位 `[31:0]` 并行比较。相等标志 `compare_eq` 由两操作数按位异或后再执行按位或非（全零判定）直接产生。三组比较标志同时输出至 EXU 顶层，供三级流水线及启用 ALU 比较复用的四级流水线配置直接用于条件分支判定。
3. **共享基数 4 桶形移位器**：采用单一由粗到细的右移与循环移位数据通路，统一覆盖基础移位（`SLL`、`SRL`、`SRA`）、`Zbb` 循环移位（`ROL`、`ROR`）以及 `Zbs` 单比特提取（`BEXT`）。左移与左旋在输入端和输出端分别通过纯连线位反转函数 `bitrev32`/`bitrev_xlen` 复用同一右移器。在移位级联结构上，RV64 经过三级 4:1 多路选择（分别由 `shamt[5:4]`、`shamt[3:2]`、`shamt[1:0]` 控制），RV32 经过一级 2:1（`shamt[4]`）加两级 4:1 多路选择；`BEXT` 直接取右移结果的最低位 `bit[0]`，省去独立的 32:1 位提取多路器。
4. **共享按位逻辑单元**：通过参数控制将右操作数可选切换为单比特掩码 `1 << shamt`（用于 `Zbs`）及可选按位取反（用于 `Zbb` 的 `ANDN`/`ORN`/`XNOR` 和 `Zbs` 的 `BCLR`），使用单级 `AND`/`OR`/`XOR` 三选一逻辑统一实现 9 类按位运算（基础 `AND`/`OR`/`XOR`、`Zbb` 的 `ANDN`/`ORN`/`XNOR` 与 `Zbs` 的 `BSET`/`BCLR`/`BINV`）。
5. **6:3 CSA 压缩树 CPOP 与 Zbb 位计数子单元**：在 `ENABLE_ZBB` 启用时，位计数子模块 `exu_alu_bitcount32` 统一承担前导零（`CLZ`）、尾随零（`CTZ`）与置位比特计数（`CPOP`）。`CLZ` 与 `CTZ` 通过输入端 32 位纯连线位反转复用同一 4 级平衡树编码器（4→8→16→32）。`CPOP` 放弃了查找表 ROM 真值表与传统行波加法树，改由纯 3:2 全加器（`fa3`）与 2:2 半加器（`ha2`）构造 6:3 进位保留压缩器（`csa6to3`，每个单元包含 3 个全加器与 1 个半加器），不含厂商原语并按三级压缩完成 32 位计数：
   - **第 1 级压缩**：将 32 位输入划分为 5 组 6 位切片与 1 组 2 位切片（`[31:30]`），并行经 5 个 6:3 CSA 与 1 个 2:2 半加器输出 5 组 3 位和 `pop6[0:4]` 与 1 组 2 位和 `pop2`。
   - **第 2 级位列压缩**：按二进制权值 $2^0$、$2^1$、$2^2$ 将第 1 级输出重组为三列，并行经 3 个 6:3 CSA（权值 $2^2$ 列高位补 0 退化为 5:3 压缩）输出三列部分和 `col0[2:0]`、`col1[2:0]` 与 `col2[2:0]`。
   - **第 3 级归约与末级求和**：使用两级 3:2 全加器（`m2 = fa3(col0[2], col1[1], col2[0])`、`m3 = fa3(col1[2], col2[1], m2[1])`）将 `col0 + 2*col1 + 4*col2` 压缩为两个 6 位操作数 `final_a` 与 `final_b`，最后由单级 6 位加法器输出 `cpop_o[5:0]`。该结构在 ASIC 标准单元综合中将 CMOS2 门级深度由 34 降至 23，同时在 FPGA 上使 6 输入逻辑锥自动打包，将 32 位 `CPOP` 逻辑深度严格收敛至 4 级 6 输入 LUT（Look-Up Table，查找表）。RV64 配置下例化高低两套 `exu_alu_bitcount32` 并拼接结果。符号扩展（`SEXT.B`/`SEXT.H`）、零扩展（`ZEXT.H`）、按字节或（`ORC.B`）与字节序反转（`REV8`）以纯组合连线完成。
6. **两级晚选结果树与 AGU 快速前递**：ALU 先将加法、移位及杂项（按位逻辑、`LUI`、`Zbb` 计数与字节操作）汇总为非比较族结果，再在末级以单级选择逻辑与并行比较结果（`SLT`/`SLTU`/`MIN`/`MAX`/`MINU`/`MAXU`）汇合，缩短比较类指令的关键路径。同时，ALU 针对 `ADD`、`SUB`、`LUI`、`AUIPC` 与 `Zba` 移位加法单独引出快速结果 `agu_forward_result_o`、有效标志 `agu_forward_valid_o` 及架构有效标志 `agu_forward_arch_valid_o`，直接送往 AGU（Address Generation Unit，地址生成单元）以加速基址加偏移访存地址计算。

### 2.2 分支判定单元（BRU）

BRU（`exu_bru.sv`）负责所有条件分支（`BEQ`、`BNE`、`BLT`、`BLTU`、`BGE`、`BGEU`）、无条件直接跳转（`JAL`）、间接跳转（`JALR`）以及 `FENCE.I` 刷新的解析、取指修正与预测器训练。派遣级已预先计算 `PC + imm` 作为 `bjp_adder_result_i` 输入，BRU 内部计算 `JALR` 的目标地址 `(rs1 + imm) & ~1`（按 RISC-V 规范清除最低位），并依据 `ENABLE_C` 选择 2 字节或 4 字节步长生成顺序下一条 PC（Program Counter，程序计数器）。

为收敛高主频下的分支重定向路径，BRU 在结构上实施了三项关键组合路径优化：

1. **3:2 CSA 免进位传播 JALR 预测目标比较**：校验 `((bru_op1 + dec_imm_i) & ~1) != pred_target_i` 时，不等待 32 位加法器进位链完成，而是直接将 `jalr_a`、`jalr_b` 与按位取反后的 `~pred_target_i` 送入 3:2 进位保留加法器生成按位传播 `jalr_csa_p` 与进位 `jalr_csa_g`，经左移一位（最低位注入 `jalr_a[0] & jalr_b[0]`）后与 `jalr_csa_p` 按位异或再归约或，配合 `pred_target_i[0]` 检查在 2 级逻辑内直接得出 `jalr_eq_mismatch`。
2. **分支比较结果末级 2:1 晚选**：将较晚到达的 `cond_branch_taken_i` 推至最终单级 2:1 多路器，提前并行计算 `cond_branch_taken = 0`（`jump_flag_t0`）与 `cond_branch_taken = 1`（`jump_flag_t1`）两种情况下的重定向标志，缩短条件分支误预测恢复路径。
3. **预测器模式隔离与并行顺序地址计算**：通过 `ENABLE_BPU_ENHANCED` 与 `ENABLE_BPU_LEGACY` 参数隔离增强 BPU（Branch Prediction Unit，分支预测单元）、传统 BPU 与无预测器三种模式。增强 BPU 模式下并行计算 `jalr_target_next_pc`（基于 `dec_imm_i + 4`）与折叠的 `bjp_next_next_pc`（`PC + 6` 或 `PC + 8`），并将条件分支与 `JAL`/`JALR` 的目标比较分离；在固定 32 位指令宽度的增强 BPU 配置下，条件分支方向失配通过专用单比特信号 `cond_taken_redirect_o` 和 `cond_rollback_redirect_o` 通知 IFU（Instruction Fetch Unit，取指单元），其余控制转移走通用修正通道 `ifu_generic_redirect_o`。送往 BPU 的全部训练信号（传统 BPU 的 `bp_update_*`/`jalr_update_*` 与增强 BPU 的 `bp_enh_update_*`）均在 EXU 顶层打拍输出，切断跨模块组合路径。

在跳转目标地址边界检查方面，BRU 严格区分压缩指令与固定宽度指令配置：

- 启用 `C` 扩展（`ENABLE_C = 1`）时，指令地址要求满足 2 字节边界：`JAL` 与已跳转条件分支检查 `bjp_adder_result_i[0]`，`JALR` 检查清零最低位后的 `jalr_target_addr[0]`。
- 未启用 `C` 扩展（`ENABLE_C = 0`）时，指令地址要求满足 4 字节边界：`JAL` 与已跳转条件分支检查 `bjp_adder_result_i[1]`；对于间接跳转 `JALR`，BRU 直接由基址与立即数的最低 2 位组合判定目标地址第 1 位，即 `bru_op1[1] ^ dec_imm_i[1] ^ (bru_op1[0] & dec_imm_i[0])`，将地址边界异常判定从宽进位链中解耦。
- 一旦检测到跳转目标地址越界，BRU 置位 `misaligned_fetch_o`（若为 `JAL`/`JALR` 则同时置位 `link_misaligned_o`，用于屏蔽 ALU 对链接寄存器的写入），保持 `flush_flag_o` 有效以立即冲刷错误路径指令，同时抑制 `jump_flag_o`，将异常入口跳转控制权移交给 CLINT（Core-Local Interruptor，核内本地中断控制器）。

### 2.3 乘法单元、发射逻辑锥优化与 Zbc 指令集扩展

乘法执行通路分为外层控制封装（`exu_mul.sv`）与底层多架构乘法器（`mul.sv`）两层，支持 RV32M/RV64M 的 `MUL`、`MULH`、`MULHSU`、`MULHU`、`MULW` 指令，并可选集成 `Zbc` 无进位乘法指令集扩展（`CLMUL`、`CLMULH`、`CLMULR`）。

外层控制封装按配置参数选择三种输入暂存策略：

- **面积优先配置（`AREA_OPT = 1`，未启用 LSU L0 Cache）**：设置单项等待槽，在乘法器忙碌期间锁存首次观察到的旁路后源操作数与目的寄存器地址，防止等待期间旁路寄存器被后续指令覆盖；`commit id` 在实际接收拍直接采样实时值，省去冗余编号寄存器。
- **三级流水线 RV32 配置（`SINGLE_CYCLE_RV32 = 1`）**：省略输入暂存，直接透传操作数。
- **高性能吞吐配置（`AREA_OPT = 0`，`SINGLE_CYCLE_RV32 = 0`）**：设置单项吞吐缓冲。在 RV32 模式下，为缩短操作数高 16 位符号/零扩展检测的逻辑深度，将 `[31:16]` 拆分为 3 组 5~6 位并行归约（`[21:16]`、`[26:22]`、`[31:27]`）计算 `current_fast_low_op`。当新乘法指令使用旁路操作数且不符合快速低位条件时先存入缓冲以隔开宽旁路延迟，同时在乘法器忙碌期间吸收一条待执行请求，减少发射级停顿。

底层乘法器按字长与配置参数隔离生成以下四种硬件实现：

| 配置模式 | 适用条件 | 快速低位通道 | 慢速通道结构 | 典型延迟（拍） |
| --- | --- | --- | --- | --- |
| RV32 分段吞吐模式 | RV32 且 `AREA_OPT = 0`、`SINGLE_CYCLE_RV32 = 0` | 17×17 有符号快速通道（覆盖高 16 位为符号或零扩展的 `MUL`） | `ST_IDLE`→`ST_MUL`（2×2 并行 17×17 部分积）→`ST_RESULT` | 快速 2 拍 / 慢速 3 拍 |
| RV32 面积优先模式 | RV32 且 `AREA_OPT = 1`、`SINGLE_CYCLE_RV32 = 0` | 17×17 有符号快速通道 | 复用单个 17×17 DSP（Digital Signal Processor，数字信号处理单元），按 `ST_P00`→`ST_P01`→`ST_P10`→`ST_P11` 4 拍迭代累加 | 快速 2 拍 / 慢速 5 拍 |
| RV32 三级流水线单周期模式 | RV32 且 `SINGLE_CYCLE_RV32 = 1` | 统一单拍 33×33 有符号乘积寄存 | 无独立慢速状态机 | 1 拍 |
| RV64 迭代模式（默认） | RV64 且 `USE_SEGMENTED_RV64 = 0` | `MULW` 走 32×32 单拍快速通道并符号扩展至 64 位 | 16×16 流水化对角线分块迭代（16 次部分积 + 36 位列累加器），末拍利用 64 位前缀递增器完成高位符号恢复 | `MULW` 1 拍 / 64 位乘法 19 拍 |

此外，在 RV64 下若置位 `USE_SEGMENTED_RV64`，乘法器将切换为 4×4 并行 17×17 部分积加 `ST_ROW` 行累加流水级的分段并行模式。在所有模式下，乘法单元均落实了两项发射侧时序收敛机制：

1. **DSP 时钟使能解耦**：快速低位通道与慢速输入级均由无操作数依赖的宽松使能 `operand_capture_i` 驱动输入寄存器，切断宽操作数范围检测逻辑（`current_fast_low_op`）至 DSP 时钟使能端（`CEA2`/`CEB2`）的组合路径。
2. **写回与旁路非零标志预寄存**：底层 `mul.sv` 新增预寄存输出 `valid_nonzero_o`（内部寄存器 `valid_nonzero_q`），在请求接收拍即完成 5 位目的寄存器非零判定并随请求锁存（`reg_waddr_nonzero_q`、`fast_reg_waddr_nonzero_q`、`input_reg_waddr_nonzero_q`），在结果有效拍直接置位 `valid_nonzero_q`。外层 `exu_mul.sv` 的普通乘法与 `Zbc`（同步新增预寄存标志 `zbc_bypass_valid_q`）直接将该单比特寄存器输出驱动至 `normal_mul_bypass_valid_o`、`zbc_bypass_valid_o` 与 `reg_we_o`，完全消除乘法完成发射侧的 5 位非零比较 LUT 逻辑锥。

当 `ENABLE_ZBC` 置位时，乘法控制封装内部例化基于 GF(2) 域的霍纳（Horner）分块迭代异或引擎，每拍按 `ZBC_CHUNK_BITS`（支持 4、8 或 16 位，默认 16 位）推进部分无进位积；4 位粒度下自动检测乘数高 12 位全零并跳过前 3 轮迭代。`Zbc` 引擎与普通整数乘法共用写回端口与旁路完成通知接口，两者在执行期间互斥调度。

### 2.4 迭代除法器（DIV）

除法执行通路（`exu_div.sv` 与 `div.sv`）支持 `DIV`、`DIVU`、`REM`、`REMU` 以及 RV64 的 32 位字操作 `DIVW`、`DIVUW`、`REMW`、`REMUW`。外层封装在启动拍（`div_start`）锁存目的寄存器地址、`commit id` 与三级流水线有效标识；当底层除法器处于空闲状态（`!div_busy && !div_valid`），或上一条除法结果恰在当拍被 WBU 接收（`div_valid && wb_ready`）时，允许无气泡连续启动下一条除法指令，否则置位 `div_stall_flag_o` 暂停发射。当目的寄存器为 `x0` 时，除法器照常完成运算但屏蔽 `reg_we_o`；下游 WBU 严格依据 `reg_we_o` 采样数据与地址，因此输出数据总线省略冗余清零门控。

底层 `div.sv` 采用串行恢复除法状态机，并在预处理阶段内置除零快速路径：检测到除数为零时，按 RISC-V 规范单拍直接返回全 1（求商）或被除数原值（求余，RV64 字操作执行 32 位符号扩展），不进入迭代循环。两种字长实现按 `REG_DATA_WIDTH` 严格隔离：

- **RV32 实现**：采用 5 状态机（`STATE_IDLE`、`STATE_ABS_DIVIDEND`、`STATE_ABS_DIVISOR`、`STATE_CALC`、`STATE_SIGN`），时分复用单条 33 位减法器先后完成被除数取绝对值、除数取绝对值、32 拍逐位试减与结果符号恢复，同时将逐拍生成的商位直接移入 `dividend_r` 低位，省去独立 32 位商寄存器。
- **RV64 实现**：采用 5 状态机（`STATE_IDLE`、`STATE_START`、`STATE_STEP_LO`、`STATE_STEP_HI`、`STATE_END`），每个商位的试减拆分为低 32 位减法（锁存低位差与借位）与高 33 位带借位减法两拍，有效控制 64 位进位链长度；64 位运算迭代 64 轮，32 位字运算迭代 32 轮，同样将商位收集并入 `dividend_r` 并复用单一 64 位补码取反器。

### 2.5 CSR 执行单元、预译码因式分解与调试异常协同

CSR 执行单元（`exu_csr_unit.sv`）为纯组合逻辑模块，负责 `CSRRW`、`CSRRS`、`CSRRC` 及其立即数变体的三选一新值计算（直接写入 `csr_op1_i`、按位置位 `csr_rdata_i | csr_op1_i` 或按位清零 `csr_rdata_i & ~csr_op1_i`），并将当前读出的旧 CSR 值直通输出至 GPR 写回通道。数据通路省略冗余零门控，写使能 `csr_we_o` 与 `csr_reg_we_o` 统一由 `req_csr_i && !int_assert_i` 门控；当 WBU 无法在当拍接收 CSR 读回结果时，置位 `csr_stall_o` 反压发射级。

CSR 寄存器堆（`csr.sv`）维护机器模式（M 模式）标准架构寄存器，包括 `mstatus`、`misa`、`mie`、`mtvec`、`mscratch`、`mepc`、`mcause`、`mtval`、`mcountinhibit`、`mcycle`/`minstret`（RV32 下配高 32 位 `mcycleh`/`minstreth`，采用单加法器同时支持软件写覆盖与低位溢出进位，且 `cycle`/`time` 复用 `mcycle`），并在支持 S/U 模式配置下条件生成 `medeleg`、`mideleg` 与 `mcounteren`。在仅实现 M 模式的配置中，写入 `mstatus` 时通过 `normalize_mstatus_mpp` 自动将 `MPP[12:11]` 规范化为 `2'b11`。

围绕 150 MHz 高主频时序收敛与 JTAG 调试能力，CSR 通路具备三项关键结构设计：

1. **CSR 读预译码因式分解与前移**：启用 `ENABLE_CSR_READ_PREDECODE` 时，将原本 12 位扁平 `case` 译码重构为按高 8 位地址组（`8'h30`、`8'h32`、`8'h34`、`8'hB0`、`8'hB8`、`8'hC0`、`8'hC8`、`8'hF1`）与低 4 位偏移（`csr_addr[3:0]`）两级并行因式分解（`encode_csr_read_sel`），压缩优先级链深度；同时将该预译码由 `dispatch_pipe` 前移至 `dispatch` 级的等待槽选择（`issue_from_wait`）之前，等待槽仅额外寄存 5 位 `wait_csr_read_sel_q`，再经 `dispatch_pipe` 条件生成的 5 位流水寄存器 `csr_read_sel_q` 送入 `csr.sv` 的 `rsel_i` 端口。`csr.sv` 据此以 5 位编码替代 12 位地址比较，并合并复用相同源寄存器的别名分支（如 `mcycle`/`cycle`/`time`），缩小读多路器面积与延迟。
2. **双写端口优先级与四级读前递**：EXU 软件写端口与 CLINT 硬件异常写端口（收窄至 `mepc`、`mstatus`、`mtval`、`mcause` 4 个寄存器）并发有效时，EXU 写优先于 CLINT 写。读端口按“同拍 EXU 写 > 同拍 CLINT 写 > 上一拍 EXU 写历史寄存器（12 位地址） > CSR 寄存器当前值”的顺序前递输出，确保背靠背访问同一 CSR 无需插入停顿。
3. **调试模式 CSR（`dcsr`/`dpc`/`dscratch0`/`dscratch1`）与异常/中断协同**：处理器顶层（`core_top.sv`）配合 JTAG 调试模块维护 4 个调试模式专用 CSR（地址 `12'h7B0`–`12'h7B3`）。复位时 `dcsr` 默认置为 `xdebugver = 4`（RISC-V Debug v0.13）、`ebreakm = 1`、`prv = 3`（M 模式），`dpc` 初始化为 `reset_pc`，`dscratch0` 与 `dscratch1` 清零。运行时调试状态机（`DBG_RUN`、`DBG_HALTING`、`DBG_HALTED`、`DBG_PROGBUF`、`DBG_RESUME_SYNC`）与 EXU 及 CLINT 协同如下：
   - **断点拦截与异常屏蔽**：在 `DBG_RUN` 状态下，若 `dcsr.ebreakm`（`dcsr_q[15]`）为 1 且执行级有效指令为 `EBREAK`，触发 `dbg_ebreak_hit` 并拉高 `dbg_suppress_clint_ebreak` 屏蔽 CLINT 的常规断点异常处理，同时将当前指令 PC 锁存至 `dpc`，写入 `dcsr.cause[8:6] = 3'd1`（ebreak）并转入 `DBG_HALTING`。
   - **单步执行与异步暂停**：当 `dcsr.step`（`dcsr_q[2]`）置位恢复运行后，每执行完一条有效指令即触发 `dbg_step_hit`，将下一条 PC 锁存至 `dpc` 并写入 `dcsr.cause[8:6] = 3'd4`（step）；收到外部异步 `haltreq` 时写入 `dcsr.cause[8:6] = 3'd3`（haltreq），在 `DBG_HALTING` 阶段等待在途访存、原子操作、长指令与写回全部排空后，将最近退休指令的下一条 PC（`last_valid_next_pc_q`）写入 `dpc` 并进入 `DBG_HALTED`。
   - **暂停态抽象访问与恢复跳转**：在 `DBG_HALTED` 状态下，JTAG 调试抽象指令可直接读写 `dcsr`（允许修改 `ebreakm[15]` 与 `step[2]`）、`dpc`、`dscratch0`、`dscratch1` 及常规 M 模式 CSR，并可执行 4 条指令的程序缓冲（Program Buffer）。恢复执行（`DBG_RESUME_SYNC`）时，通过 `dbg_resume_jump` 将取指目标地址由常规跳转地址切换为 `dpc_q`。

### 2.6 CLINT、PLIC 与 CTRL 全局控制通路

中断与异常的精确响应由 PLIC（`plic_top.sv`）、CLINT（`clint.sv`）与全局控制单元 CTRL（`ctrl.sv`）共同完成：

- **PLIC 外部中断汇聚（`plic_top.sv`）**：通过 AXI4-Full 从接口与伪双端口打拍寄存器接收软件对中断优先级、使能与阈值的配置，内部例化 `plic` 模块对外部中断源 `irq_sources` 进行仲裁，输出单比特 `irq_valid` 连接至 CLINT 的 `ext_int_req_i`。
- **CLINT 异常中断仲裁与 CSR 写回状态机（`clint.sv`）**：内部例化 `clint_swi` 提供 AXI4-Full 映射的 `msip`/`mtime`/`mtimecmp` 寄存器并产生 `soft_irq` 与 `timer_irq`。CLINT 结合直连的 `csr_mstatus[3]`（全局中断使能 `MIE`）与 `csr_mie`（`MEIE[11]`、`MTIE[7]`、`MSIE[3]`）判定中断有效，并与 EXU/IDU 上报的同步异常（`ECALL`、`EBREAK`、非法指令、取指/加载/存储地址边界异常）统一进行固定优先级编码：同步异常优先于异步中断（`ECALL` 编码 11、`EBREAK` 编码 3、取指未对齐编码 0、加载未对齐编码 4、存储未对齐编码 6、非法指令编码 2），异步中断按外部中断（11）、定时器中断（7）、软件中断（3）依次编码。为消除高扇出冲刷信号的组合延迟，CLINT 将 `int_assert_o` 寄存打拍输出（`int_assert_q`），在事件触发首拍立即屏蔽 EXU 写回与新发射；待在途原子与写缓冲排空（`pending_release = int_assert_q && !atom_opt_busy_i`）后，驱动 6 状态机（`S_INT_IDLE`→`S_INT_MEPC`→`S_INT_MSTATUS`→可选 `S_INT_MTVAL`→`S_INT_MCAUSE`→`S_INT_IDLE`；`MRET` 走 `S_INT_MSTATUS_MRET`）顺序写回 CSR。目标入口地址支持 `mtvec[0] = 0` 直接模式与 `mtvec[0] = 1` 向量模式（`{mtvec[31:2], 2'b00} + {cause[3:0], 2'b00}`）。
- **CTRL 全局停顿与重定向合成（`ctrl.sv`）**：汇总 EXU 跳转 `jump_flag_i`、执行级停顿 `stall_flag_ex_i`、CLINT 冲刷 `flush_flag_clint_i`、HDU 冒险停顿 `stall_flag_hdu_i` 与 IRS（Instruction Reserve Stack，指令保留栈）停顿 `stall_flag_irs_i`，组合输出控制总线 `stall_flag_o`（含 `CU_STALL_IF`、`CU_STALL_ID`、`CU_FLUSH`、`CU_STALL_DISPATCH`）及重定向信号 `jump_flag_o`/`jump_addr_o`。当 `stall_flag_ex_i` 有效时，CTRL 通过 `jump_flag_i & ~stall_flag_ex_i` 抑制本拍跳转重定向，避免执行级尚未完成握手时误冲刷流水线。

## 3. 旁路寄存器组设计

旁路寄存器组（`exu_bypass_bank.sv`）在四级与五级流水线配置下例化（三级流水线配置省略该模块并直接透传源操作数），用于缓存执行级最近完成的运算结果，在不等待结果写入 GPR 的前提下向紧随其后的指令提供零停顿前递，同时为五级流水线及未启用 ALU 比较复用的四级流水线配置提供本地条件分支快速比较通路。

旁路寄存器组内部维护 4 组结果寄存单元：

- **ALU 双 Bank 乒乓寄存器（`alu_bank0`、`alu_bank1`）**：在 `alu_write_en_i` 有效时，依据派遣级分配的 `alu_write_bank_i` 交替写入两个 Bank。双 Bank 结构允许连续两条 ALU 指令的结果同时驻留，使后续指令的两个源操作数可分别前递前一条和前两条 ALU 指令的结果而不互相覆盖。
- **LSU 单 Bank 寄存器（`lsu_bank0`）**：在 `lsu_write_en_i` 有效时锁存最新访存写回数据，并直接输出 `lsu_bypass_data_o`。其字节 1（`[15:8]`）及高位字（`[XLEN-1:16]`）保留异步复位，避免字节加载符号扩展全 1 被综合工具转换为高建立时间的同步置位端。
- **MUL 单 Bank 寄存器（`mul_bank0`）**：在 `mul_bypass_valid_o` 有效（即普通乘法或 `Zbc` 完成且 WBU 就绪）时锁存最新乘法结果。

操作数前递选择采用**两级 6-LUT 折叠结构**。派遣级送入 2 位前递来源编码 `bypass_src_op1/2_i`（`2'b00` 表示无旁路原操作数，`2'b01` 表示 ALU，`2'b10` 表示 LSU，`2'b11` 表示 MUL）及 1 位 ALU Bank 选择位 `bypass_bank_op1/2_i`。第一级并行利用单级 LUT5 完成 `NONE/ALU0/ALU1` 三选一与 LUT3 完成 `LSU/MUL` 二选一，第二级利用单级 LUT3 依据 `bypass_src[1]` 输出最终操作数 `bypass_data_op1/2_o`，直接送入 ALU、MUL 及 LSU 存储数据通道，消除 ALU 内部再串联第三级旁路选择器的组合延迟。

在 `ENABLE_LOCAL_BRANCH_COMPARE = 1` 时，旁路寄存器组内部生成本地条件分支快速比较器。该比较器直接复用第一级 `NONE/ALU0/ALU1` 预选结果并结合 `lsu_bank0` 完成分支操作数前递（HDU 确保乘法到分支的数据冒险在写回前停顿，因此分支比较无需 MUL 前递）。在 RV32 配置下，比较器采用**原生 32 位进位链并行比较**（面向 7-Series `CARRY4` 硬件进位链）：相等比较直接使用 `branch_compare_op1 == branch_compare_op2`，有符号小于比较通过翻转两个操作数的最高位 MSB（`op[31] ^ branch_is_lt_signed`）复用同一条无符号 32 位比较链，消除字节分段比较后的 4 级 LUT 归约树；在 RV64 配置下，则采用通用宽度减法比较器实现。

## 4. 写回单元与写回队列设计

WBU（`wbu.sv`）接收来自 EXU 的 ALU、MUL、DIV、CSR 与 LSU 五大通道的写回请求，完成多路冲突缓冲、优先级仲裁、WAW 过期过滤、寄存打拍以及向 GPR、CSR 和 HDU 的统一输出。

### 4.1 写回缓冲队列结构

在四级与五级流水线配置下，WBU 内部例化深度为 1 的 MUL 写回 FIFO（First-In First-Out，先进先出队列）与深度为 2 的 ALU 写回 FIFO，每条队列记录包含写回数据 `wdata`、目的寄存器地址 `waddr` 与 2 位 `commit id`：

- **深度 1 写回队列（服务 MUL）**：由单组寄存器与 1 位有效标志实现，支持入队（`push`）与出队（`pop`）同拍发生时直接替换队首内容，维持无空泡单拍吞吐。
- **深度 2 写回队列（服务 ALU）**：为平衡 FPGA 触发器资源与时序，将高位字段（`commit id`、`waddr` 及 `wdata` 高位）存入 2 项分布式 RAM（Random Access Memory，随机存取存储器），将最低 6 位 `wdata[5:0]` 拆分为两个显式寄存器槽，由 1 位环形读指针、1 位写指针与 2 位计数器维护空满状态，同样支持非空状态下同拍读写连续推进。

在三级流水线紧凑配置下，WBU 省略多深度队列，仅在内部保留单项 ALU 暂存槽（仅存 `wdata` 与 `commit id`，无需存 `waddr`），用于吸收单周期 ALU 与多周期长指令同拍完成时的写回冲突。

### 4.2 优先级仲裁、预寄存就绪与反压机制

多路写回请求并发到达 WBU 时，采用确定性固定优先级仲裁，无需循环状态机且无饥饿风险：

- **四级与五级流水线七路仲裁优先级**：**LSU > MUL 写回队列 > ALU 写回队列 > ALU 直通 > MUL 直通 > DIV 直通 > CSR 读回**。LSU 拥有最高优先级以尽快释放访存响应通道；写回队列中已排队的旧结果优先于同通道的新直通结果，保证单通道内部次序不反转。非 LSU 的六路候选提前独立完成仲裁，末级再与 LSU 执行二选一。若当拍 ALU 或 MUL 直通请求未能胜出且对应队列未满，则自动压入各自写回队列，避免反压执行级；仅当队列已满时才拉低 `alu_ready_o` 或 `mul_ready_o`。DIV 与 CSR 不设独立队列，未胜出时通过拉低 `div_ready_o` 或 `csr_ready_o` 保持结果至下一拍。
- **四级与五级流水线发射侧逻辑锥优化**：WBU 为 MUL 通道维护预寄存的写回就绪标志 `mul_ready_q`（复位为 1，`mul_fifo_push` 置 0，`mul_fifo_pop` 置 1），直接驱动 `mul_ready_o`，消除 `!mul_fifo_full` 反相 LUT 对上游乘法器握手路径的延迟；同时将 LSU 挂起路径与 LSU L0 Cache 命中路径的 5 位目的寄存器非零判定（`lsu_pending_waddr_nonzero`、`lsu_hot_waddr_nonzero`）提前并行计算，用于 `lsu_owner_match` 与 `commit_valid_sel`，缩短最终仲裁输出级的组合深度。
- **三级流水线六路仲裁优先级**：**LSU > MUL > DIV > CSR > ALU 暂存槽 > ALU 直通**。由于三级流水线中长指令通道无独立队列，故给予 LSU、MUL、DIV、CSR 更高优先级，冲突的 ALU 结果写入单项暂存槽等待空闲拍写回。

### 4.3 基于 commit id 的有限乱序完成与 WAW 过期过滤

在“轻度乱序单发射、有限乱序完成”架构下，较早发射的慢速指令（如 DIV 或慢速访存）可能在较晚发射的同目的寄存器快速指令（如 ALU）之后完成写回。若不加过滤，较晚完成的旧指令将覆盖较新指令写入的架构寄存器值，破坏程序次序。

WBU 在四级与五级流水线配置下通过**三份并行分布式最新写回编号表**（非 LSU 路径表 `wb_reg_owner`、LSU 挂起路径表 `wb_reg_owner_lsu_pending`、LSU L0 Cache 命中路径表 `wb_reg_owner_lsu_hot`，每表 32 项，每项宽 2 位 `commit id`）解决该问题：

1. **发射侧编号登记与回滚**：每当派遣级为目的寄存器分配新的 `commit id` 时，通过 `alloc_valid_i`、`alloc_waddr_i`、`alloc_commit_id_i` 送入 WBU。为降低对三份分布式 RAM 写使能的扇出延迟，WBU 先将分配信息寄存一拍（`wb_alloc_*_q`），并在下一拍同步写入三份编号表。若分支误预测冲刷触发 `alloc_rollback_i`（或在五级流水线增强 BPU 配置下触发 `alloc_prewrite_inhibit_i`）且 `commit id` 匹配，则取消该延迟写入。同拍读表若命中当前延迟寄存器的寄存器号，则直接前递 `wb_alloc_commit_id_q`。
2. **并行查表与 WAW 过滤**：LSU 挂起路径、LSU L0 Cache 命中路径与非 LSU 路径各自独立并行查询对应编号表，避免晚到的来源选择控制串入 RAM 读地址路径。仲裁胜出后，仅当胜出项的目的寄存器非 `x0` 且其 `commit id` 与编号表中记录的最新 `commit id` 一致时，才置位 `reg_we_r` 允许写入 GPR；若不匹配，则说明该寄存器已被更年轻的指令重新定义，WBU 屏蔽本次 GPR 写使能，但仍向 HDU 输出 `commit_valid_o` 与 `commit_id_o` 释放该旧指令占用的记分牌项。
3. **打拍后 8:1 宽数据晚选**：仲裁与编号比对完成后，WBU 将 3 位来源选择码 `wb_src_sel_r`、写使能与目的地址寄存至写回输出级，同时将 7 路宽数据各自打拍寄存，在寄存器输出端通过 8:1 多路器选出最终写回数据 `reg_wdata_o`（并同步导出 `reg_wdata_src_sel_o` 与 `reg_wdata_candidates_o`），有效压缩写回级前向组合路径的逻辑深度。

在三级流水线配置下，WBU 不维护分布式编号表，而是通过 `stage3_tag_query_valid_o` 与 `stage3_tag_query_id_o` 向 HDU 查询胜出 `commit id` 对应的目的寄存器地址，并直接读取 HDU 提供的架构存活位向量 `stage3_arch_live_i[commit_id]` 判定是否允许写入 GPR，以最小面积实现同等正确性。

## 5. 关键机制时序说明与指令执行实例

### 5.1 多功能单元并发执行与有限乱序写回时序

下图展示了四级与五级流水线配置下，长周期 DIV、多周期快速低位 MUL 与单周期 ALU 并发执行，结合旁路寄存器组零停顿前递、预寄存 `mul_ready_o` 握手及 WBU 有限乱序完成写回的精确时钟周期行为。

![EXU 多功能单元执行与 WBU 写回时序图](figures/exu_wbu_timing.png)

典型执行节拍如下：

1. **T0 拍**：发射长周期指令 `DIV x5`（`commit id = 0`），除法器启动并置位 `div_busy`，不阻塞后续发射。
2. **T1 拍**：发射快速低位乘法指令 `MUL x6`（`commit id = 1`），与在途除法并发执行。
3. **T2 拍**：发射单周期指令 `ADD x7`（`commit id = 2`），ALU 当拍输出有效结果 `alu_reg_we`，WBU 仲裁选中 ALU 直通。
4. **T3 拍**：上一拍的 `ADD x7` 完成写回（`reg_we_o = 1`，`commit_id_o = 2`）并更新 `ALU Bank 0`；同拍发射依赖 `x7` 的 `SUB x8`（`commit id = 3`），旁路寄存器组通过 `bypass_src_op1 = ALU(B0)` 零停顿前递 `x7`。同拍 `MUL x6`（`commit id = 1`）完成运算，与 `SUB x8` 并发到达 WBU；按优先级规则，`ALU` 直通胜出，`MUL x6` 自动压入深度 1 的 MUL 写回队列并写入 `MUL Bank 0`，同时将下一拍的预寄存 `mul_ready_o` 置为 0。
5. **T4 拍**：WBU 将 `SUB x8`（`commit id = 3`）写入 GPR 并更新 `ALU Bank 1`，同时仲裁选中 MUL 写回队列弹出 `x6`，预寄存 `mul_ready_o` 于下一拍恢复为 1。
6. **T5 拍**：WBU 将 `MUL x6`（`commit id = 1`）写入 GPR。同拍发射依赖 `x6` 的 `ADD x9`（复用已在 T3 拍释放的 `commit id = 2`），由 `MUL Bank 0` 零停顿前递 `x6`，并经 ALU 直通进入 WBU。
7. **T6 至 T7 拍**：T6 拍 WBU 将 `ADD x9`（`commit id = 2`）写入 GPR，同拍 `DIV x5`（`commit id = 0`）迭代完成并胜出仲裁；T7 拍 WBU 将 `DIV x5` 写入 GPR 并释放 `commit id = 0`。整个过程中指令按 `id = 2 → 3 → 1 → 2 → 0` 有限乱序完成，而架构状态与数据相关性保持一致。

### 5.2 分段乘法器快慢通道周期对比与吞吐缓冲反压时序

在 RV32 高性能吞吐配置（`AREA_OPT = 0`、`SINGLE_CYCLE_RV32 = 0`）下，分段乘法器依据操作数高 16 位是否为符号或零扩展自动选择 17×17 快速通道（2 拍完成）或 32 位全宽慢速通道（3 拍完成），并配合外层单项吞吐缓冲吸收连续慢速乘法请求，底层通过 `valid_nonzero_q` 预寄存结果有效与目的寄存器非零标志。下图对比了两条通道的执行延迟差异及缓冲满时的流水线反压行为。

![分段乘法器快慢通道执行周期对比与反压时序图](figures/exu_mul_fast_slow_timing.png)

典型执行节拍如下：

1. **T0 至 T2 拍（17×17 快速低位通道，2 拍完成）**：T0 拍派遣级发射低位有符号乘法 `MUL x5`（`fast_17x17 = 1`），请求直接进入 17×17 快速通道而不占用慢速状态机，同时锁存 `fast_reg_waddr_nonzero_q = 1`；经过 2 个时钟周期后于 T2 拍拉高 `valid_nonzero_q` 与 `mul_bypass_vld` 输出结果 `x5`。
2. **T2 至 T3 拍（全宽慢速通道启动与缓冲零停顿吸收）**：T2 拍同拍发射全宽 32 位乘法 `MUL x6`（`fast_17x17 = 0`），慢速状态机于 T3 拍转入 `ST_MUL` 计算 2×2 并行部分积。T3 拍派遣级继续发射全宽乘法 `MUL x7`；尽管慢速通道正忙，但外层单项吞吐缓冲空闲，于 T3 拍末吸收 `MUL x7`（T4 拍起驻留缓冲），`mul_stall_o` 保持低电平，不阻塞上游发射。
3. **T4 拍（缓冲满触发反压）**：慢速状态机进入 `ST_RES` 合并 `x6` 部分积；同拍派遣级再发射全宽乘法 `MUL x8`。由于慢速通道忙碌且单项吞吐缓冲正保存 `x7`，外层封装拉高 `mul_stall_o`（汇入 `stall_flag_o`）反压派遣级，将 `MUL x8` 稳定保持在发射口。
4. **T5 至 T8 拍（反压释放与连续接续）**：T5 拍 `MUL x6` 经 3 拍完成并拉高 `valid_nonzero_q` 输出 `x6`，慢速通道恢复就绪；吞吐缓冲在 T5 拍弹出 `MUL x7` 送入慢速通道（T6 拍进入 `ST_MUL`、T7 拍进入 `ST_RES`、T8 拍完成写回），同时将保持中的 `MUL x8` 写入吞吐缓冲（T6 至 T8 拍驻留），`mul_stall_o` 同步拉低解除流水线暂停。

### 5.3 旁路寄存器组零停顿前递与 WAW 过期写回过滤时序

在“轻度乱序单发射、有限乱序完成”架构下，连续相关短指令依靠 ALU 双 Bank 旁路实现零停顿前递；当较晚发射的短指令与在途长指令写入同一目的寄存器时，WBU 依据最新 `commit id` 表自动过滤旧指令的过期写回，确保架构寄存器状态与程序次序一致。

![旁路寄存器组零停顿前递与 WBU WAW 过滤时序图](figures/exu_bypass_waw_timing.png)

典型执行节拍如下：

1. **T0 至 T1 拍（长指令在途与首条短指令前递准备）**：T0 拍发射长周期 `DIV x5`（`commit id = 0`），WBU 登记 `latest_id[x5] = 0`，除法器进入忙碌状态。T1 拍发射单周期 `ADD x6`（`commit id = 1`），ALU 当拍输出结果并写入 `ALU Bank 0`（T2 拍起可读），WBU 仲裁选中 `ALU(x6)` 并于 T2 拍写回 GPR。
2. **T2 拍（零停顿前递并刷新最新写回编号）**：发射依赖 `x6` 且覆盖 `x5` 的 `SUB x5`（`commit id = 2`），旁路寄存器组经 `bypass_src_op1 = ALU(B0)` 零停顿前递 `x6`；同时发射侧通知 WBU 将 `latest_id[x5]` 经延迟写表前递刷新为 `2`，`SUB x5` 结果写入 `ALU Bank 1` 并于 T3 拍写回 GPR。
3. **T3 拍（双 Bank 并行前递）**：发射同时依赖 `x5` 与 `x6` 的 `XOR x7`（`commit id = 3`），旁路寄存器组在同拍分别通过 `bypass_src_op1 = ALU(B1)` 与 `bypass_src_op2 = ALU(B0)` 零停顿前递两个源操作数，结果于 T4 拍写回 GPR。
4. **T5 至 T6 拍（WAW 过期写回屏蔽与记分牌释放）**：T5 拍先发射的 `DIV x5`（`commit id = 0`）迭代完成并胜出 WBU 仲裁，WBU 查询 `latest_id[x5] = 2`，比对 `0 != 2` 判定为过期写回；T6 拍 WBU 屏蔽 GPR 写使能（`reg_we_o = 0`），防止旧值覆盖新 `x5`，但仍拉高 `commit_valid_o` 并输出 `commit_id_o = 0`，通知 HDU 正常释放该旧指令占用的记分牌槽位。

### 5.4 精确异常、中断响应与调试模式协同流程

当外部中断（经 PLIC 仲裁输出 `irq_valid`）、定时器/软件中断（由 `clint_swi` 产生）或同步异常（如 `ECALL`、非法指令、取指/访存地址未对齐）到达时，处理器按以下五步完成精确现场保存与入口切换：

1. **事件采样与当拍写回屏蔽**：CLINT 在 `S_INT_IDLE` 状态采样当前执行级 PC、下一条 PC、跳转目标 PC 以及异常/中断原因标志；若事件有效（且异步中断满足 `mstatus.MIE = 1` 及对应 `mie` 位使能），立即在下一拍拉高已寄存的 `int_assert_o`，屏蔽 EXU 各功能单元的写回使能与新请求启动。
2. **在途事务排空**：CLINT 等待 `atom_opt_busy_i` 清零（即在途访存写缓冲与原子事务全部提交）后拉高 `pending_release`，在四级与五级流水线配置下先锁存入口目标地址 `int_addr_q`（直接模式取 `mtvec`，向量中断模式取 `{mtvec[31:2], 2'b00} + 4 × cause[3:0]`；`MRET` 取 `mepc`）。
3. **CSR 顺序写回**：CLINT 状态机依次经历 `S_INT_MEPC`（写入 `saved_pc`：同步异常取当前指令 PC，异步中断取下一条待执行 PC）、`S_INT_MSTATUS`（将 `MIE` 备份至 `MPIE` 并将 `MIE` 清零）、可选 `S_INT_MTVAL`（非法指令写入指令编码，访存/取指未对齐写入对应值）、`S_INT_MCAUSE`（写入最高位为中断标志的异常原因编码）。
4. **冲刷与入口跳转**：四级与五级流水线在 `S_INT_MCAUSE`（或 `S_INT_MSTATUS_MRET`）拍拉高 `int_jump_o`，经 CTRL 合并为 `CU_FLUSH` 冲刷前端错误路径指令，并由 IFU 独立中断通道切换至 `int_addr_o`。
5. **调试模式优先拦截**：当处于 `DBG_RUN` 状态且 `dcsr.ebreakm = 1` 时，`EBREAK` 由调试状态机优先截获并置位 `dbg_suppress_clint_ebreak` 屏蔽 CLINT 响应，直接锁存 `dpc`、更新 `dcsr.cause = 1` 并经 `DBG_HALTING` 排空流水线后进入 `DBG_HALTED`，等待 JTAG 抽象指令访问或恢复至 `dpc`。

### 5.5 数值级指令执行与写回实例

#### 实例一：6:3 CSA 位计数、快慢乘法与 WAW 过期过滤混合执行

设 RV32 五级流水线高性能吞吐配置（`ENABLE_ZBB = 1`、`AREA_OPT = 0`、`SINGLE_CYCLE_RV32 = 0`），初始寄存器值为 `x1 = 0x0000_0064`（100）、`x2 = 0x0000_0007`（7）、`x3 = 0xA55A_3C0F`、`x4 = 0x0001_0003`、`x10 = 0x0000_0004`。连续发射如下 4 条指令：

1. `I0`（T0 拍发射，`id = 0`）：`DIV x5, x1, x2`（计算 `100 / 7 = 14`，RV32 迭代除法约 36 拍完成）。
2. `I1`（T1 拍发射，`id = 1`）：`MUL x6, x2, x10`（两操作数高 16 位全 0，`current_fast_low_op = 1`，走 17×17 快速通道 2 拍完成，乘积 `7 × 4 = 28`）。
3. `I2`（T2 拍发射，`id = 2`）：`CPOP x5, x3`（统计 `0xA55A_3C0F` 的置位比特数，同时覆写目的寄存器 `x5`）。
4. `I3`（T3 拍发射，`id = 3`）：`MUL x7, x4, x5`（源操作数 `x5` 依赖 `I2` 的结果，且 `x4` 高 16 位为 `0x0001` 非符号/零扩展，走 32 位全宽慢速通道）。

各指令在执行与写回阶段的逐拍数值流转如下表所示：

| 节拍 | 发射与旁路动作 | 功能单元内部计算与状态 | WBU 仲裁、编号表与写回输出 |
| --- | --- | --- | --- |
| T0 | 发射 `I0: DIV x5 (id=0)` | `div` 启动进入 `STATE_ABS_DIVIDEND`，`div_busy = 1` | 登记延迟分配 `wb_alloc[x5] = 0` |
| T1 | 发射 `I1: MUL x6 (id=1)` | `current_fast_low_op = 1`，`mul` 17×17 快速级锁存 `7` 与 `4`，`fast_reg_waddr_nonzero_q = 1` | 三份编号表写入 `owner[x5] = 0`；登记 `wb_alloc[x6] = 1` |
| T2 | 发射 `I2: CPOP x5 (id=2)` | `exu_alu_bitcount32` 对 `0xA55A_3C0F`（由低到高 6 位分组为 `001111`、`110000`、`100011`、`010110`、`100101` 与高 2 位 `10`）执行第 1 级 5 组 6:3 CSA（分段计数 `4,2,3,3,3`）与 1 组 2:2 HA（计数 `1`），经第 2 级位列压缩与第 3 级 3:2 FA 归约，末级求和输出 `16`（`0x10`）；ALU 当拍输出 `alu_reg_we = 1` | 延迟表登记 `wb_alloc[x5] = 2`（前递覆盖 `owner[x5]`）；WBU 选中 ALU 直通，比对 `id = 2` 匹配 |
| T3 | 发射 `I3: MUL x7 (id=3)`，`bypass_src_op2 = ALU(B0)` 零停顿前递 `x5 = 16` | `I1` 快速通道 2 拍完成，`valid_nonzero_q = 1` 输出 `x6 = 28`；`I3` 因使用旁路且 `current_fast_low_op = 0`，置位 `current_requires_buffer = 1`，将 `x4 = 0x10003` 与 `x5 = 16` 压入单项吞吐缓冲隔开旁路延迟 | `I2` 写回 GPR（`x5 <= 16`，`commit_id_o = 2`）并更新 `ALU Bank 0`；三份编号表正式写入 `owner[x5] = 2`；同拍 `I1` 经 MUL 直通胜出仲裁并写入 `MUL Bank 0` |
| T4 至 T7 | 无新乘法冲突 | T4 拍 `I3` 从吞吐缓冲弹出进入慢速通道，T5 拍 `ST_MUL` 计算 2×2 部分积，T6 拍 `ST_RES` 合并，T7 拍 `valid_nonzero_q = 1` 输出 `x7 = 0x0010_0030` | T4 拍 `I1` 写回 GPR（`x6 <= 28`，`commit_id_o = 1`）；T8 拍 `I3` 写回 GPR（`x7 <= 0x0010_0030`，`commit_id_o = 3`） |
| T36 至 T37 | `I0` 迭代完成 | T36 拍 `div` 输出 `x5 = 14`（`id = 0`）并胜出 WBU 仲裁 | WBU 查询 `owner[x5] = 2`，比对 `0 != 2` 判定过期；T37 拍拉低 `reg_we_o = 0` 保护 `x5 = 16` 不被覆写，同时拉高 `commit_valid_o = 1`、`commit_id_o = 0` 释放记分牌 |

#### 实例二：在途访存排空下的精确外部中断与调试断点协同

设处理器运行在 RV32 五级流水线模式，`mtvec = 0x8000_0101`（最低位为 1，向量中断模式），`mstatus = 0x0000_1808`（`MPP = 2'b11`，`MIE = 1`），`mie = 0x0000_0800`（`MEIE = 1`），`dcsr = 0x4000_8003`（`xdebugver = 4`，`ebreakm = 1`，`prv = 3`）：

1. **场景 A（外部中断响应与在途访存排空）**：
   - **T0 拍**：PC = `0x8000_0020` 处的 4 字节指令 `SW x8, 0(x9)` 进入执行级（触发写缓冲忙碌 `atom_opt_busy_i = 1`），同拍下一指令 PC = `0x8000_0024` 处的 `ADD x10, x11, x12` 在前端待发射；此时 PLIC 拉高 `irq_valid = 1`。
   - **T1 拍**：`SW` 退休后下一条 `ADD`（PC = `0x8000_0024`）进入执行级，CLINT 在 `S_INT_IDLE` 检测到 `ext_irq_en & global_int_en = 1` 且 `atom_opt_busy_i` 清零，采样 `saved_next_pc = 0x8000_0028`（因 `ADD` 未跳转）与 `cause_ext_irq_r = 1`，在下一拍拉高已寄存的 `int_assert_o = 1` 屏蔽后续指令发射与写回。
   - **T2 拍**：`pending_release = 1`，CLINT 计算向量模式入口地址 `int_addr_q = 0x8000_0100 + 4 × 11 = 0x8000_012C`，状态机进入 `S_INT_MEPC`。
   - **T3 至 T5 拍**：CLINT 依次向 `csr.sv` 写入 `mepc = 0x8000_0028`（`S_INT_MEPC`）、`mstatus = 0x0000_1880`（`MPIE <= 1, MIE <= 0`，`S_INT_MSTATUS`）、`mcause = 0x8000_000B`（`S_INT_MCAUSE`，跳过 `S_INT_MTVAL`）。
   - **T5 拍末至 T6 拍**：CLINT 在 `S_INT_MCAUSE` 拉高 `int_jump_o = 1`，经 CTRL 置位 `CU_FLUSH` 冲刷流水线，IFU 从 `0x8000_012C` 开始取指执行外部中断服务程序。
2. **场景 B（调试模式 `EBREAK` 拦截）**：
   - 中断服务程序执行至 PC = `0x8000_0140` 处的软件断点 `EBREAK` 时，由于 `dcsr.ebreakm = 1`，`core_top` 立即置位 `dbg_ebreak_hit = 1` 与 `dbg_suppress_clint_ebreak = 1`，屏蔽 CLINT 的常规断点异常路径。
   - 调试状态机将 `dpc` 锁存为 `0x8000_0140`，将 `dcsr.cause[8:6]` 更新为 `3'd1`（ebreak），转入 `DBG_HALTING` 等待在途访存与写回全部排空后进入 `DBG_HALTED` 并拉高 `dbg_halted_o = 1`；此后外部调试器通过 JTAG 读取 `dpc` 与 `dscratch0`/`dscratch1`，并在恢复命令下通过 `DBG_RESUME_SYNC` 从 `dpc` 处继续执行。

## 6. 主要接口端口说明

### 6.1 EXU 主要端口表

下表列出 EXU 顶层的时钟复位、发射输入、旁路控制、写回输出、分支预测更新及异常控制主要端口。EXU 顶层透传的 LSU AXI4（Advanced eXtensible Interface 4，高级可扩展接口第四版）全功能（AXI4-Full）主接口读写通道（`M_AXI_AW*`、`M_AXI_W*`、`M_AXI_B*`、`M_AXI_AR*`、`M_AXI_R*`）及 LSU L0 Cache 辅助控制端口详见加载存储单元专项设计文档。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 系统主时钟 | 上升沿触发内部时序逻辑 | 持续提供，无复位值 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位 | 低电平时复位控制状态机与有效标志 | 复位后清除在途有效位、暂停与分支更新有效位 |
| `inst_addr_i` | 模块输入 | `INST_ADDR_WIDTH` | 当前执行级指令 PC | 随当前发射指令有效 | 暂停时由派遣级保持；复位后为 0 |
| `inst_len_2_i` | 模块输入 | 1 | 压缩指令 2 字节长度标志 | 启用 `C` 扩展且当前指令为 16 位时为 1 | 暂停时保持；未启用 `C` 扩展时忽略 |
| `reg_we_i` | 模块输入 | 1 | 通用寄存器写使能输入 | 当前指令需要写回 GPR 时为 1 | `int_assert_i` 为 1 时在各子单元屏蔽写回 |
| `reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | 目的通用寄存器编号 | 随 `reg_we_i` 有效 | 指向 `x0` 时不更新架构寄存器 |
| `commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 当前指令 `commit id` | 随发射指令有效 | 暂停时保持；随结果传递至 WBU |
| `stage3_issue_ticket_valid_i` | 模块输入 | 1 | 三级流水线或在途架构结果分配有效位 | 当前发射指令已分配有效写回编号槽位时为 1 | 用于防止 `x0` 或冲刷复用编号误唤醒 |
| `int_assert_i` | 模块输入 | 1 | CLINT 中断与异常屏蔽信号 | CLINT 触发中断或异常时为 1 | 置 1 时屏蔽当拍 ALU/BRU/MUL/DIV/CSR 写回与启动 |
| `int_jump_i` | 模块输入 | 1 | CLINT 异常入口跳转标志 | CLINT 接管取指 PC 时为 1 | 置 1 时强制拉高 `jump_flag_o` 与 `flush_flag_o` |
| `hazard_stall_i` | 模块输入 | 1 | 来自 HDU 的数据冒险暂停标志 | HDU 检测到未解除的数据冒险时为 1 | 参与执行级接口保持，复位后为 0 |
| `req_alu_i` | 模块输入 | 1 | ALU 执行请求有效 | 派遣级发射 ALU 类指令时为 1 | 受 `int_assert_i` 屏蔽写回；`alu_wb_ready_i` 为 0 时反压 |
| `alu_op1_i` | 模块输入 | `REG_DATA_WIDTH` | ALU 源操作数 1（或分支原操作数 1） | 随 `req_alu_i` 或 `req_bjp_i` 有效 | 暂停时保持；经旁路寄存器组按需替换 |
| `alu_op2_i` | 模块输入 | `REG_DATA_WIDTH` | ALU 源操作数 2（或分支原操作数 2） | 随 `req_alu_i` 或 `req_bjp_i` 有效 | 暂停时保持；经旁路寄存器组按需替换 |
| `alu_op_info_i` | 模块输入 | `ALU_OP_WIDTH` | 统一 ALU 操作码位向量 | 随 `req_alu_i` 有效 | 暂停时保持 |
| `alu_result_sel_i` | 模块输入 | `ALU_RESULT_SEL_WIDTH` | 预译码 ALU 结果选择编码 | 随 `req_alu_i` 有效 | 暂停时保持 |
| `bypass_src_op1_i` | 模块输入 | `BYPASS_SRC_WIDTH` | 操作数 1 旁路来源选择（00 无旁路、01 ALU、10 LSU、11 MUL） | 四级与五级流水线配置下随发射指令有效 | 三级流水线配置下忽略；暂停时保持 |
| `bypass_src_op2_i` | 模块输入 | `BYPASS_SRC_WIDTH` | 操作数 2 旁路来源选择（00 无旁路、01 ALU、10 LSU、11 MUL） | 四级与五级流水线配置下随发射指令有效 | 三级流水线配置下忽略；暂停时保持 |
| `bypass_bank_op1_i` | 模块输入 | 1 | 操作数 1 读取 ALU 旁路 Bank 编号 | `bypass_src_op1_i == 2'b01` 时有效 | 三级流水线配置下忽略 |
| `bypass_bank_op2_i` | 模块输入 | 1 | 操作数 2 读取 ALU 旁路 Bank 编号 | `bypass_src_op2_i == 2'b01` 时有效 | 三级流水线配置下忽略 |
| `alu_result_bank_i` | 模块输入 | 1 | 本拍 ALU 结果写入旁路 Bank 编号 | `alu_reg_we_o` 有效时写入对应 Bank | 三级流水线配置下忽略 |
| `req_bjp_i` | 模块输入 | 1 | 分支与跳转执行请求有效 | 派遣级发射分支或跳转指令时为 1 | 受 `int_assert_i` 屏蔽冲刷与预测器更新 |
| `bjp_adder_result_i` | 模块输入 | `INST_ADDR_WIDTH` | 预计算的 `PC + imm` 跳转目标 | 随 `req_bjp_i` 有效 | 用于条件分支与 `JAL` 目标输出及边界检查 |
| `pred_taken_i` | 模块输入 | 1 | 前端分支预测跳转方向 | 随 `req_bjp_i` 有效 | 与实际方向比对以决定是否冲刷 |
| `pred_target_i` | 模块输入 | `INST_ADDR_WIDTH` | 前端预测跳转目标地址 | `pred_taken_i` 有效时用于目标核对 | 目标失配时触发取指修正与冲刷 |
| `req_mul_i` | 模块输入 | 1 | 乘法或 `Zbc` 执行请求有效 | 派遣级发射乘法类指令时为 1 | 乘法器满或互斥忙碌时置位 `stall_flag_o`；受 `int_assert_i` 屏蔽 |
| `mul_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 乘法指令专用 `commit id` | 随 `req_mul_i` 有效 | 随乘法请求锁存至结果完成拍输出 |
| `req_div_i` | 模块输入 | 1 | 除法执行请求有效 | 派遣级发射除法类指令时为 1 | 除法器忙碌且未完成握手时置位 `stall_flag_o`；受 `int_assert_i` 屏蔽 |
| `div_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 除法指令专用 `commit id` | 随 `req_div_i` 有效 | 随除法请求锁存至迭代结束输出 |
| `req_csr_i` | 模块输入 | 1 | CSR 指令执行请求有效 | 派遣级发射 CSR 指令时为 1 | `csr_wb_ready_i` 为 0 时置位 `stall_flag_o`；受 `int_assert_i` 屏蔽 |
| `csr_rdata_i` | 模块输入 | `REG_DATA_WIDTH` | 来自 CSR 寄存器堆的当前读值 | 随 `req_csr_i` 有效 | 直接作为旧值送往 GPR 写回通道 |
| `alu_wb_ready_i` | 模块输入 | 1 | WBU 接收 ALU 写回就绪信号 | 高电平表示 WBU 可接收 ALU 结果 | 低电平且 `alu_reg_we_o` 为 1 时触发 `stall_flag_o` |
| `mul_wb_ready_i` | 模块输入 | 1 | WBU 接收 MUL 写回就绪信号 | 高电平表示 WBU 可接收 MUL 结果 | 低电平时乘法器保持输出有效并停止接收新请求 |
| `div_wb_ready_i` | 模块输入 | 1 | WBU 接收 DIV 写回就绪信号 | 高电平表示 WBU 可接收 DIV 结果 | 低电平时除法器保持输出有效并阻断连续接续 |
| `csr_wb_ready_i` | 模块输入 | 1 | WBU 接收 CSR 写回就绪信号 | 高电平表示 WBU 可接收 CSR 读回结果 | 低电平且 `req_csr_i` 为 1 时触发 `stall_flag_o` |
| `alu_reg_we_o` | 模块输出 | 1 | ALU 寄存器写回使能 | `!int_assert_i && req_alu_i && reg_we_i` | 复位或中断屏蔽时为 0 |
| `alu_reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | ALU 计算结果输出 | `alu_reg_we_o` 为 1 时有效 | 同步写入旁路寄存器组与 WBU |
| `alu_reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH` | ALU 写回目的寄存器地址 | `alu_reg_we_o` 为 1 时有效 | 三级流水线紧凑模式下恒为 0；跳转越界异常时清 0 |
| `alu_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH` | ALU 写回 `commit id` | `alu_reg_we_o` 为 1 时有效 | 透传当前发射 `commit_id_i` |
| `alu_agu_forward_valid_o` | 模块输出 | 1 | ALU 至 AGU 快速前递有效 | 加减/`LUI`/`AUIPC`/`Zba` 有效写回时为 1 | 中断屏蔽时为 0 |
| `alu_agu_forward_data_o` | 模块输出 | `BUS_ADDR_WIDTH` | ALU 至 AGU 快速前递数据 | `alu_agu_forward_valid_o` 为 1 时有效 | 绕过移位与比较选择树，降低地址路径延迟 |
| `mul_reg_we_o` | 模块输出 | 1 | 乘法或 `Zbc` 寄存器写回使能 | 运算完成且目的寄存器非零（预寄存 `valid_nonzero_o`/`zbc_bypass_valid_q`）时为 1 | `mul_wb_ready_i` 为 0 时保持；复位后为 0 |
| `mul_reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 乘法或 `Zbc` 写回结果 | `mul_reg_we_o` 为 1 时有效 | 等待握手期间保持不变 |
| `mul_reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH` | 乘法或 `Zbc` 目的寄存器地址 | `mul_reg_we_o` 为 1 时有效 | 等待握手期间保持不变 |
| `mul_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH` | 乘法或 `Zbc` 写回 `commit id` | `mul_reg_we_o` 为 1 时有效 | 等待握手期间保持不变 |
| `mul_bypass_valid_o` | 模块输出 | 1 | 乘法完成旁路通知有效 | 四级与五级流水线配置下乘法完成且 `mul_wb_ready_i` 为 1 | 同步触发写入旁路寄存器组 `MUL Bank 0` |
| `div_reg_we_o` | 模块输出 | 1 | 除法寄存器写回使能 | 除法完成且目的寄存器有效时为 1 | `div_wb_ready_i` 为 0 时保持；复位后为 0 |
| `div_reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 除法商或余数结果输出 | `div_reg_we_o` 为 1 时有效 | 等待握手期间保持不变 |
| `div_reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH` | 除法目的寄存器地址 | `div_reg_we_o` 为 1 时有效 | 三级流水线紧凑模式下恒为 0；等待握手期间保持 |
| `div_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH` | 除法写回 `commit id` | `div_reg_we_o` 为 1 时有效 | 等待握手期间保持不变 |
| `csr_we_o` | 模块输出 | 1 | CSR 寄存器写使能 | `req_csr_i && !int_assert_i && csr_we_i` | 中断屏蔽时为 0 |
| `csr_waddr_o` | 模块输出 | `BUS_ADDR_WIDTH` | CSR 写地址输出 | `csr_we_o` 为 1 时有效 | 低 12 位为标准 CSR 地址 |
| `csr_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 计算后的 CSR 写数据 | `csr_we_o` 为 1 时有效 | 经 `CSRRW`/`CSRRS`/`CSRRC` 组合逻辑生成 |
| `csr_reg_we_o` | 模块输出 | 1 | CSR 旧值写回 GPR 使能 | `req_csr_i && !int_assert_i && reg_we_i` | 中断屏蔽时为 0 |
| `csr_reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | CSR 旧值写回 GPR 数据 | `csr_reg_we_o` 为 1 时有效 | 直通 `csr_rdata_i` |
| `stall_flag_o` | 模块输出 | 1 | EXU 汇总流水线暂停请求 | 任一子单元暂停标志置 1 时有效 | 送往全局控制单元 CTRL 冻结前端与派遣级 |
| `jump_flag_o` | 模块输出 | 1 | 取指 PC 修正有效标志 | `bru_jump_flag` 或 `int_jump_i` 为 1 | 跳转目标越界时抑制 BRU 跳转，由 CLINT 接管 |
| `flush_flag_o` | 模块输出 | 1 | 流水线冲刷标志 | `bru_flush_flag` 或 `int_jump_i` 为 1 | 跳转越界时仍置 1 以取消错误路径指令 |
| `bru_jump_addr_o` | 模块输出 | `INST_ADDR_WIDTH` | BRU 修正后的目标地址 | `bru_jump_flag_o` 为 1 时有效 | 不含 CLINT 中断入口地址 |
| `exu_op_ecall_o` | 模块输出 | 1 | `ECALL` 系统调用指示 | 当前指令为 `ECALL` 时为 1 | 送往 CLINT 触发环境调用异常 |
| `exu_op_ebreak_o` | 模块输出 | 1 | `EBREAK` 断点异常指示 | 当前指令为 `EBREAK` 时为 1 | 送往 CLINT 或在 `dcsr.ebreakm = 1` 时由调试状态机截获 |
| `exu_op_mret_o` | 模块输出 | 1 | `MRET` 异常返回指示 | 当前指令为 `MRET` 时为 1 | 送往 CLINT 恢复 `mstatus` 并返回 `mepc` |
| `misaligned_fetch_o` | 模块输出 | 1 | 跳转目标地址边界异常 | 跳转目标不满足 2 字节或 4 字节边界时为 1 | 送往 CLINT 上报取指地址边界异常 |
| `misaligned_load_o` | 模块输出 | 1 | 加载访存地址边界异常 | 有效加载请求地址越界时为 1 | 送往 CLINT 上报加载地址边界异常 |
| `misaligned_store_o` | 模块输出 | 1 | 存储访存地址边界异常 | 有效存储请求地址越界时为 1 | 送往 CLINT 上报存储地址边界异常 |

### 6.2 WBU 主要端口表

下表列出 WBU 的全部主要接口信号，涵盖派遣侧编号登记与回滚、三级流水线目的寄存器地址查询接口、五路执行结果握手以及打拍后的 GPR、CSR 与 HDU 输出。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | 1 | 系统主时钟 | 上升沿更新队列、编号表与输出寄存器 | 持续提供，无复位值 |
| `rst_n` | 模块输入 | 1 | 异步低有效全局复位 | 低电平时复位有效标志、队列指针与输出使能 | 复位后 `reg_we_o`、`csr_we_o`、`commit_valid_o` 为 0，`mul_ready_q` 为 1 |
| `alloc_valid_i` | 模块输入 | 1 | 发射侧 `commit id` 分配有效 | 派遣级分配新的寄存器写回编号时为 1 | 四级与五级流水线寄存一拍后写入三份编号表；复位后延迟有效位清 0 |
| `alloc_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | 发射侧分配的目的寄存器地址 | 随 `alloc_valid_i` 有效 | 指向 `x0` 时不影响架构写回 |
| `alloc_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 发射侧分配的 `commit id` | 随 `alloc_valid_i` 有效 | 用于刷新对应寄存器的最新写回编号 |
| `alloc_rollback_i` | 模块输入 | 1 | 发射侧编号回滚有效 | 分支冲刷取消上一拍发射指令时为 1 | 匹配 `wb_alloc_commit_id_q` 时取消延迟写表 |
| `alloc_rollback_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 需回滚取消的 `commit id` | 随 `alloc_rollback_i` 有效 | 仅作用于同拍延迟写表寄存器 |
| `alloc_prewrite_inhibit_i` | 模块输入 | 1 | 五级流水线增强 BPU 预写抑制有效 | 五级流水线且启用增强 BPU 时有效 | 匹配时抑制延迟写表；其余配置下忽略 |
| `alloc_prewrite_inhibit_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | 需抑制写表的 `commit id` | 随 `alloc_prewrite_inhibit_i` 有效 | 非五级流水线增强 BPU 配置下忽略 |
| `stage3_arch_live_i` | 模块输入 | `1 << COMMIT_ID_WIDTH` | 三级流水线各 `commit id` 架构存活位向量 | 三级流水线配置下持续有效 | 对应位为 0 时屏蔽写回 GPR；四级与五级流水线忽略 |
| `stage3_tag_valid_i` | 模块输入 | 1 | 三级流水线 HDU 编号表查询命中有效 | 三级流水线配置下响应 `stage3_tag_query_valid_o` | 四级与五级流水线配置下忽略 |
| `stage3_tag_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | 三级流水线 HDU 编号表返回的目的寄存器地址 | 随 `stage3_tag_valid_i` 有效 | 四级与五级流水线配置下忽略 |
| `stage3_tag_query_valid_o` | 模块输出 | 1 | 三级流水线向 HDU 发起目的寄存器地址查询有效 | 三级流水线仲裁胜出且非同拍分配时为 1 | 四级与五级流水线配置下恒为 0 |
| `stage3_tag_query_id_o` | 模块输出 | `COMMIT_ID_WIDTH` | 三级流水线向 HDU 查询的 `commit id` | 随 `stage3_tag_query_valid_o` 有效 | 四级与五级流水线配置下恒为 0 |
| `alu_reg_we_i` | 模块输入 | 1 | 来自 EXU 的 ALU 写回请求有效 | ALU 完成有效写回时为 1 | 未胜出时压入 ALU 写回队列或三级流水线暂存槽 |
| `alu_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | ALU 写回数据 | 随 `alu_reg_we_i` 有效 | 直通或入队寄存 |
| `alu_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | ALU 目的寄存器地址 | 随 `alu_reg_we_i` 有效 | 三级流水线配置下忽略，由 HDU 目的寄存器地址查询提供 |
| `alu_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | ALU 写回 `commit id` | 随 `alu_reg_we_i` 有效 | 参与 WAW 过滤并送往 HDU |
| `alu_ticket_valid_i` | 模块输入 | 1 | 三级流水线 ALU 写回有效标识 | 三级流水线配置下随 `alu_reg_we_i` 有效 | 四级与五级流水线配置下忽略 |
| `alu_ready_o` | 模块输出 | 1 | WBU 接收 ALU 写回就绪 | 四级与五级流水线队列未满或三级流水线暂存槽可写时为 1 | 满时拉低反压 EXU |
| `mul_reg_we_i` | 模块输入 | 1 | 来自 EXU 的 MUL 写回请求有效 | 乘法或 `Zbc` 完成写回时为 1 | 四级与五级流水线未胜出时压入 MUL 写回队列 |
| `mul_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | MUL 写回数据 | 随 `mul_reg_we_i` 有效 | 直通或入队寄存 |
| `mul_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | MUL 目的寄存器地址 | 随 `mul_reg_we_i` 有效 | 三级流水线配置下忽略 |
| `mul_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | MUL 写回 `commit id` | 随 `mul_reg_we_i` 有效 | 参与 WAW 过滤并送往 HDU |
| `mul_ticket_valid_i` | 模块输入 | 1 | 三级流水线 MUL 写回有效标识 | 三级流水线配置下随 `mul_reg_we_i` 有效 | 四级与五级流水线配置下忽略 |
| `mul_ready_o` | 模块输出 | 1 | WBU 接收 MUL 写回就绪 | 四级与五级流水线由预寄存 `mul_ready_q` 直接驱动；三级流水线无 LSU 冲突时为 1 | 为 0 时反压乘法器保持结果 |
| `div_reg_we_i` | 模块输入 | 1 | 来自 EXU 的 DIV 写回请求有效 | 除法完成写回时为 1 | 无队列缓冲，未胜出时由 `div_ready_o` 反压 |
| `div_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | DIV 写回数据 | 随 `div_reg_we_i` 有效 | 胜出后打拍寄存 |
| `div_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | DIV 目的寄存器地址 | 随 `div_reg_we_i` 有效 | 三级流水线配置下忽略 |
| `div_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | DIV 写回 `commit id` | 随 `div_reg_we_i` 有效 | 参与 WAW 过滤并送往 HDU |
| `div_ticket_valid_i` | 模块输入 | 1 | 三级流水线 DIV 写回有效标识 | 三级流水线配置下随 `div_reg_we_i` 有效 | 四级与五级流水线配置下忽略 |
| `div_ready_o` | 模块输出 | 1 | WBU 接收 DIV 写回就绪 | 无请求或 DIV 仲裁胜出时为 1 | 为 0 时除法器保持输出等待下一拍 |
| `csr_we_i` | 模块输入 | 1 | 来自 EXU 的 CSR 写使能 | CSR 指令写 CSR 时为 1 | 存在 GPR 写回冲突时随 `csr_en` 门控后打拍输出 |
| `csr_waddr_i` | 模块输入 | `BUS_ADDR_WIDTH` | CSR 写地址输入 | 随 `csr_we_i` 有效 | 内部仅寄存低 12 位有效地址 |
| `csr_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | CSR 写数据输入 | 随 `csr_we_i` 有效 | 打拍输出至 CSR 寄存器堆 |
| `csr_reg_we_i` | 模块输入 | 1 | CSR 旧值写回 GPR 使能 | CSR 指令写回 GPR 时为 1 | 无队列缓冲，未胜出时由 `csr_ready_o` 反压 |
| `csr_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | CSR 旧值写回 GPR 数据 | 随 `csr_reg_we_i` 有效 | 胜出后打拍寄存 |
| `csr_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | CSR 指令目的通用寄存器地址 | 随 `csr_reg_we_i` 有效 | 三级流水线配置下忽略 |
| `csr_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | CSR 指令 `commit id` | 随 `csr_reg_we_i` 有效 | 参与 WAW 过滤并送往 HDU |
| `csr_ticket_valid_i` | 模块输入 | 1 | 三级流水线 CSR 写回有效标识 | 三级流水线配置下随 `csr_reg_we_i` 有效 | 四级与五级流水线配置下忽略 |
| `csr_ready_o` | 模块输出 | 1 | WBU 接收 CSR 写回就绪 | 无请求或 CSR 仲裁胜出时为 1 | 为 0 时反压 EXU 暂停发射 |
| `lsu_reg_we_i` | 模块输入 | 1 | 来自 EXU 的 LSU 写回有效 | 访存加载或原子指令返回结果时为 1 | 仲裁拥有最高优先级，无需反压 |
| `lsu_reg_hot_we_i` | 模块输入 | 1 | LSU L0 Cache 命中路径选择 | 本拍 LSU 写回来自 LSU L0 Cache 时为 1 | 选择 `lsu_hot_*` 端口及对应编号表，否则选 `lsu_pending_*` |
| `lsu_reg_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | LSU 写回数据 | 随 `lsu_reg_we_i` 有效 | 五级流水线配置下带异步复位寄存 |
| `lsu_pending_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | LSU 挂起路径目的寄存器地址 | `lsu_reg_we_i && !lsu_reg_hot_we_i` 时有效 | 并行查询 LSU 挂起编号表与预计算非零标志 |
| `lsu_pending_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | LSU 挂起路径 `commit id` | `lsu_reg_we_i && !lsu_reg_hot_we_i` 时有效 | 用于 WAW 过滤与提交释放 |
| `lsu_pending_ticket_valid_i` | 模块输入 | 1 | 三级流水线 LSU 挂起路径有效标识 | 三级流水线配置下随挂起写回有效 | 四级与五级流水线配置下忽略 |
| `lsu_hot_reg_waddr_i` | 模块输入 | `REG_ADDR_WIDTH` | LSU L0 Cache 路径目的寄存器地址 | `lsu_reg_we_i && lsu_reg_hot_we_i` 时有效 | 并行查询 LSU L0 Cache 编号表与预计算非零标志 |
| `lsu_hot_commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH` | LSU L0 Cache 路径 `commit id` | `lsu_reg_we_i && lsu_reg_hot_we_i` 时有效 | 用于 WAW 过滤与提交释放 |
| `lsu_hot_ticket_valid_i` | 模块输入 | 1 | 三级流水线 LSU L0 Cache 路径有效标识 | 三级流水线配置下随命中写回有效 | 四级与五级流水线配置下忽略 |
| `commit_valid_o` | 模块输出 | 1 | 向 HDU 汇报指令完成提交有效 | 仲裁胜出且目的寄存器非 `x0` 时下一拍置 1 | 即使 WAW 屏蔽 GPR 写使能仍置 1 以释放记分牌；复位后为 0 |
| `commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH` | 向 HDU 汇报的完成 `commit id` | 随 `commit_valid_o` 有效 | 通知 HDU 释放对应在途记录 |
| `reg_we_o` | 模块输出 | 1 | 通用寄存器堆最终写使能 | 仲裁胜出且通过 `commit id` 过滤时下一拍置 1 | WAW 过期或指向 `x0` 时为 0；复位后为 0 |
| `reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH` | 通用寄存器堆最终写地址 | 随 `reg_we_o` 有效 | 寄存打拍输出 |
| `reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 通用寄存器堆最终写数据 | 随 `reg_we_o` 有效 | 四级与五级流水线经打拍后 8:1 晚选多路器输出 |
| `reg_wdata_src_sel_o` | 模块输出 | 3 | 写回数据来源选择编码 | 与 `reg_wdata_candidates_o` 同步有效 | 编码 0 至 7 对应空、LSU、MUL 队列、ALU 队列、MUL、DIV、ALU、CSR；复位为 0 |
| `reg_wdata_candidates_o` | 模块输出 | `8 × REG_DATA_WIDTH` | 打拍后的 8 路候选写回数据阵列 | 与 `reg_wdata_src_sel_o` 同步有效 | 供下游按需折叠晚选逻辑 |
| `csr_we_o` | 模块输出 | 1 | CSR 寄存器堆最终写使能 | CSR 写请求被接收后的下一拍置 1 | 复位后为 0 |
| `csr_waddr_o` | 模块输出 | `BUS_ADDR_WIDTH` | CSR 寄存器堆最终写地址 | 随 `csr_we_o` 有效 | 高位补 0，低 12 位为寄存的 CSR 地址 |
| `csr_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | CSR 寄存器堆最终写数据 | 随 `csr_we_o` 有效 | 寄存打拍输出 |

### 6.3 CTRL、CLINT 与 CSR 协同端口表

下表补充列出 CTRL、CLINT、PLIC 与 CSR 寄存器堆之间用于精确异常、中断响应与全局流水线流控的主要协同信号。

| 所属模块 | 信号 | 方向 | 位宽 | 功能说明 |
| --- | --- | --- | ---: | --- |
| `csr` | `rsel_i` | 输入 | `CSR_READ_SEL_WIDTH` (5) | 来自 `dispatch_pipe` 的因式分解预译码 CSR 读选择编码 |
| `csr` | `clint_we_i` / `clint_waddr_i` / `clint_data_i` | 输入 | 1 / `BUS_ADDR_WIDTH` / `REG_DATA_WIDTH` | CLINT 专用异常 CSR 写通道（仅写 `mepc`/`mstatus`/`mtval`/`mcause`） |
| `csr` | `clint_csr_mtvec` / `mepc` / `mstatus` / `mie` | 输出 | `REG_DATA_WIDTH` | 向 CLINT 直连输出关键机器模式状态寄存器 |
| `plic_top` | `irq_sources` / `irq_valid` | 输入 / 输出 | `PLIC_NUM_SOURCES` / 1 | 汇总外部中断源并经优先级仲裁后输出至 CLINT 的 `ext_int_req_i` |
| `clint` | `int_assert_o` | 输出 | 1 | 寄存打拍的中断与异常屏蔽信号，抑制 EXU 当拍写回与新发射 |
| `clint` | `int_jump_o` / `int_addr_o` | 输出 | 1 / `INST_ADDR_WIDTH` | 异常/中断/MRET 入口跳转脉冲与目标 PC（支持直接与向量模式） |
| `ctrl` | `stall_flag_ex_i` / `stall_flag_hdu_i` / `stall_flag_irs_i` | 输入 | 1 | 分别来自 EXU、HDU 与 IRS 的流水线停顿请求 |
| `ctrl` | `flush_flag_clint_i` | 输入 | 1 | 来自 CLINT 的异常/中断冲刷请求 |
| `ctrl` | `stall_flag_o` | 输出 | `CU_BUS_WIDTH` | 输出至各流水级的停顿与冲刷控制总线（`CU_STALL_IF`/`ID`/`DISPATCH` 与 `CU_FLUSH`） |
| `ctrl` | `jump_flag_o` / `jump_addr_o` | 输出 | 1 / `INST_ADDR_WIDTH` | 经执行级停顿门控（`jump_flag_i & ~stall_flag_ex_i`）后的前端 PC 重定向接口 |
