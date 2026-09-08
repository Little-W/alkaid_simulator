# Alkaid CPU 验证报告

## 1. 验证目标与范围

本报告说明 Alkaid CPU 当前验证环境的结构、方法、执行流程、功能清单、测试清单、覆盖率合并规则和现有结果。验证对象包括 p3、p4、p5 三种流水线配置，以及 RV32、RV64 和当前实现的 I、M、A、C、Zicsr、Zifencei、Zba、Zbb、Zbs、Zbc 功能。最终发布要求以同一次回归生成的任务状态、manifest、VDB 和 URG dashboard 为准，编译成功、单项测试成功或历史结果均不能替代完整发布结果。

### 1.1 流水线配置

三个流水线 profile 分别独立完成 elaboration、编译、仿真和覆盖率采集。不同 profile 不共用 compile VDB、test VDB 或系统仿真程序，避免参数不同而产生的 RTL 对象被混入错误配置。

| Profile | 选择参数 | 主要检查内容 | 默认构建根目录 |
| --- | --- | --- | --- |
| p3 | `REGRESSION_STAGES=3` | 三级流水线的发射、暂停、执行完成和写回处理 | `build/verif/pipelines/p3` |
| p4 | `REGRESSION_STAGES=4` | 四级流水线的调度、相关检测、分支处理和写回处理 | `build/verif/pipelines/p4` |
| p5 | `REGRESSION_STAGES=5` | 五级流水线、LSU DTCM lookahead、地址计算和写回处理 | `build/verif/pipelines/p5` |

### 1.2 自研 RTL 代码覆盖范围

正式代码覆盖范围来自 `deps/hardware-level/src/alkaid/rtl`。合并程序读取 VDB 中的 elaborated design 和 sourceinfo，按本次实际实例生成 `owned_soc.cm_hier` 与 `owned_soc_hierarchy.json`。最终 VDB 不只显示 CPU core，还保留 SoC 顶层、互连、存储器、自研外设顶层和通用 RTL 模块。

| RTL 目录 | 纳入范围 |
| --- | --- |
| `core` | CPU 顶层、取指、预测、译码、调度、执行、写回、CSR、CLINT、PLIC 和压缩指令处理 |
| `subsys` | AXI/APB 转接、AXI 互连、缓存、总线计数和辅助控制 |
| `utils` | RAM、FIFO、DFF、时钟门控、AXI 存储控制器和通用时序模块 |
| `soc` | `alkaid_soc_top` 和 SoC 顶层组合逻辑 |
| `perips` | `perip_top.sv` 与 `jyd_perip_apb.sv` |

`perips/apb_adv_timer`、`perips/apb_gpio`、`perips/apb_i2c`、`perips/apb_spi_master` 和 `perips/apb_uart` 属于外部外设 IP，不进入自研 RTL 发布覆盖率。`perip_top` 本身仍属于检查范围，并且必须出现在最终 VDB 层次中。`merge_all` 还检查已检入的自研模块声明是否出现在 raw union VDB；缺少应有模块时合并直接失败。

### 1.3 参数化辅助配置

除了三个产品流水线 profile，验证环境还通过独立 elaboration 检查参数控制的 RTL。每种配置使用独立 VDB，并在兼容时加入单 profile multi VDB。

| 配置 | 参数重点 | 检查目的 |
| --- | --- | --- |
| EXU 全功能 | RV32、C、A、Zba、Zbb、Zbs、Zbc、非自然对齐访问、LSU hot cache、enhanced BPU/TAGE 接口 | 检查执行单元的可选指令和接口行为 |
| RV64 MUL 默认实现 | `XLEN=64` | 检查 `MUL`、`MULW`、`MULH`、`MULHSU`、`MULHU`、暂停和复位 |
| RV64 MUL 分段实现 | `XLEN=64` 与分段乘法参数 | 检查部分积、行累加和结果选择 |
| RV32 MUL 面积优先 | `AREA_OPT=1` | 检查复位恢复和迭代运算 |
| RV32 MUL 单周期 | `SINGLE_CYCLE_RV32=1` | 检查结果选择和无效操作保护 |
| RV64 RVC | RV32/RV64 解压缩参数 | 检查压缩指令编码空间 |
| DTCM 响应寄存 | `DTCM_REGISTER_RDATA=0/1` | 检查 DTCM 直接响应和增加一级寄存后的整核访存行为 |
| AXI 乒乓缓存 | `M0_AXI_PINGPONG_STAGES=0/1/2`、`M1_AXI_PINGPONG_STAGES=0/1/2` | 检查请求保持、响应等待和多种级数组合 |
| LSU hot cache | 深度 64、1 way | 检查延迟 load 响应、之后执行的 store 和缓存命中状态 |

## 2. 验证环境设计

### 2.1 总体结构

验证环境由稳定的 Make 入口、JSON case 配置、filelist、Python 管理程序、普通 SystemVerilog 自检 testbench、裸机程序、Spike 参考模型、VCS、URG 和 Verdi 组成。`verif/Makefile` 只保留单项执行、批量回归、覆盖率合并和查看结果所需的入口；case 的名称、适用 profile、编译参数、运行参数和检查器保存在 `verif/tb_conf`；RTL 与 testbench 源码清单保存在 `verif/tb_conf/filelists`；Python 程序负责生成任务计划、并行运行、保存详细日志、更新任务状态和检查产物。

| 验证层次 | 主要组成 | 激励 | 自动检查 | 主要产物 |
| --- | --- | --- | --- | --- |
| 模块级 | 独立 SystemVerilog 自检 testbench、参数化 DUT | 端口事务、协议等待、错误响应、复位序列、参数组合 | 错误计数、断言、完成标志、covergroup、URG 检查 | compile VDB、test VDB、日志、dashboard、manifest |
| 整核级 | `alkaid_system_tb_top`、SoC 存储模型、MMIO 模型 | ELF 分段镜像、tohost 地址、profile、功能配置 | tohost、断言、程序计数器活性、提交活动、功能组 | 系统日志、VDB、manifest |
| 程序级 | 公共启动代码、C/汇编程序、GCC 配置 | 确定性数据、边界取值、固定随机 seed、编译选项 | 程序内检查、保护字、Spike/RTL 八个程序结果校验字、tohost | ELF、反汇编、Spike 日志、RTL 日志、VDB、manifest |
| 覆盖率级 | VCS、URG、动态 RTL 层次、排除记录审核程序 | p3/p4/p5 的模块、系统、程序和参数 VDB | 输入完整性、源码摘要、line、module-definition line、功能组 | `merge_soc`、profile multi、`merge_all`、dashboard、审核 JSON |

### 2.2 配置与调度

`verif/scripts/verif_case_manager.py` 读取 `alkaid.verification-case-registry.v1` 配置，把逻辑 case 展开为带 profile 的独立任务，并给每个任务分配数字 ID。`list_case` 只显示 ID 和名称，`run_case` 接受一个或多个 ID 或名称。当前配置共有 405 个逻辑 case，按适用 profile 展开后为 1210 个可单独选择的条目。

批量回归由 `verif/scripts/regression_task_plan.py` 读取同一组配置生成真实任务清单。`verif/scripts/run_regression.py` 按 `PARALLEL_JOBS` 并行调度，终端只滚动显示 PASS、FAIL 和错误摘要，底部显示 `REGRESSION_PROGRESS`。详细输出写入日志。任务状态保存输入摘要；RTL、测试程序、JSON 配置、filelist 或运行程序变化后，旧状态不能继续使用。

### 2.3 模块级 testbench

模块级测试通过 DUT 的公开端口直接施加事务和状态变化，不依赖验证类库。协议类 testbench 检查每次 valid/ready 交互、地址与数据保持、返回顺序、等待状态和错误响应；执行类 testbench 检查操作码、操作数、完成编号、异常和写回结果；状态类 testbench 检查复位、flush、暂停和资源清除。每个 case 使用独立构建目录与 VDB，因此失败可以定位到具体模块、参数和测试步骤。

模块 case 配置中共有 39 个逻辑条目。37 个正式条目按 p3、p4、p5 展开为 111 个批量回归任务。`module/special/exu_zbc_p3` 和 `module/special/ifu_enhanced_recovery_verilator` 标记为 `pipeline=false`，用于单项诊断，不进入正式批量覆盖率任务。

### 2.4 整核测试平台

整核测试平台加载 ITCM/DTCM 镜像，运行完整处理器和 SoC 结构，并直接观察提交、GPR 写回、执行单元活动、访存请求、tohost 和异常状态。系统测试要求程序成功写入 tohost、输出 `SYSTEM_CHECK_PASS`、断言无失败，并且程序计数器停滞检查没有触发。针对 IFU、IDU、dispatch、ALU、MUL/DIV、LSU、CSR/CLINT 和 WBU 的八项活动检查，还要求对应单元在运行中出现有效事件。

功能覆盖由 `retire_cg`、`stage_cg` 和 `pipeline_cg` 组成。`retire_cg` 采样 opcode、funct3、funct7、目的寄存器区间和写回属性；`stage_cg` 采样 IF、dispatch、ALU、MUL、DIV、LSU 和前端活动组合；`pipeline_cg` 记录 p3、p4、p5 三种 elaboration。功能覆盖用于确认指定活动确实发生，不替代程序结果检查。

### 2.5 裸机程序完成协议

程序使用 `verif/programs/program_runtime.S` 提供的启动和结束代码。启动代码初始化栈并清零 `.bss`；程序完成后写入检查结果区、连续八个 32 位程序结果校验字（符号名为 `program_signature`）和 tohost。RTL 测试平台通过 `MEM_WRITE_DBG` 记录这些地址范围内的写操作，Spike 也只保留相同地址范围的提交记录。程序只有在内部失败数为零、tohost 成功、整核检查通过且八个程序结果校验字全部一致时才记为 PASS。

### 2.6 验证思想与方法

验证采用分层互补方法。模块测试准确控制协议和内部状态的外部条件；整核程序检查各模块组合后的架构结果；riscv-dv 类别驱动的随机程序扩大指令、控制转移、相关关系和访存次序的组合；Spike 对照检查确认 RTL 与参考模型产生相同的程序结果；代码覆盖和功能覆盖指出仍未执行的 RTL 对象和功能 bin。已启用且可执行的功能必须通过增加定向 case 或调整激励达到目标，不能用排除记录隐藏缺少测试的问题。

每类测试使用适合自己的检查方式。模块协议由逐事务检查和断言确认，边界条件程序由程序内精确结果和保护字确认，排序程序由参考排序、多重集合检查和数组保护区确认，随机程序由固定 seed、程序结果校验字和 Spike 对照确认，整核参数测试由 tohost、系统状态和超时检查确认。多个检查同时通过后，运行器才写入 PASS manifest。

### 2.7 完整执行流程

1. Python 管理程序读取 case 配置、随机程序配置、源码清单和所选 profile，生成逐项任务计划与输入摘要。
2. 每个 profile 在独立目录编译模块 DUT、整核基础配置和适用的 RV32/RV64 功能配置。
3. 模块 testbench、整核活动检查、riscv-dv 类别程序、指令集程序、边界条件程序、汇编程序、排序组合和访存参数 case 按任务计划并行执行。
4. 程序运行器检查内部结果、tohost、系统日志和 Spike/RTL 八个程序结果校验字；模块运行器检查自检日志、断言和适用的 URG 目标。
5. 单 profile 收集兼容的模块、系统、程序、参数配置和 SoC reference VDB，生成 raw multi 与 `merge_soc`。
6. p3、p4、p5 的 raw multi VDB 由 `merge_all` 合并，不载入任何排除文件。
7. 合并程序检查 VDB 输入、源码摘要、自研 RTL 层次、line、module-definition line 和全部功能组；未达到要求时回到适用 case 增加激励并重新采集。
8. 发布报告只引用同一次执行生成的 manifest 和 dashboard。

## 3. riscv-dv 类别随机程序

### 3.1 仓库内容与用途

仓库直接保存 `verif/riscv_dv/generator`，便于固定测试清单并按当前处理器能力维护。`random_instruction_generator.py` 读取 `yaml/base_testlist.yaml` 和 RV32IMC、RV32IMCB、RV32IMAFDC、multi-harts 等目标 testlist，确认配置引用的 riscv-dv 项目确实存在。当前程序要求算术、通用随机、跳转压力、循环、随机跨函数跳转、访存压力、无 FENCE、非法指令、EBREAK、中断、CSR、非自然对齐访问、非压缩指令、HINT、B 扩展、机器模式、无效 CSR、AMO 和单核等主要项目均出现在本地清单中。

当前流程不直接调用 riscv-dv 的 `run.py` 或 SystemVerilog generator。`verif/tb_conf/random_programs.json` 把 riscv-dv 测试项目、指令生成类别、指令数量、迭代次数、ISA、ABI 和功能配置写成确定记录，本仓库的 Python 生成程序据此产生只使用当前 RTL 已实现功能的汇编。这样既保留 riscv-dv 的主要测试分类，又能保证程序适用于当前启动代码、异常处理方式、物理存储布局和完成协议。

### 3.2 测试分类与规模

当前配置包含 21 类 RV32 程序和 21 类 RV64 程序。完整回归中每类使用两个固定 seed，因此每个 profile 执行 84 个随机程序，并加上 8 项整核活动检查；p3、p4、p5 合计 252 次随机程序和 24 项活动检查。`run_regression_cov_min` 每类只保留第一个 seed，因此每个 profile 执行 42 个随机程序和 8 项活动检查，三个 profile 合计 126 次随机程序和 24 项活动检查，用于尽快采集覆盖率，不承担多 seed 稳定性检查。

| 字长 | 类别 ID | riscv-dv 项目与检查重点 |
| --- | --- | --- |
| RV32 基础 | `rv32_arithmetic_basic`、`rv32_rand_instr`、`rv32_jump_stress`、`rv32_loop`、`rv32_rand_jump`、`rv32_memory_stress`、`rv32_no_fence`、`rv32_illegal_instr`、`rv32_ebreak`、`rv32_csr` | RV32I、RV32M、算术、控制转移、load/store、CSR 和异常 |
| RV32 扩展 | `rv32_non_compressed`、`rv32_hint`、`rv32_compressed`、`rv32_amo`、`rv32_bitmanip`、`rv32_fence`、`rv32_invalid_csr`、`rv32_unaligned_load_store`、`rv32_single_hart`、`rv32_machine_mode`、`rv32_full_interrupt` | RV32A、RV32C、Zba、Zbb、Zbs、Zbc、Zicsr、Zifencei、机器模式和中断 |
| RV64 基础 | `rv64_arithmetic_basic`、`rv64_rand_instr`、`rv64_jump_stress`、`rv64_loop`、`rv64_rand_jump`、`rv64_load_store`、`rv64_no_fence`、`rv64_illegal_instr`、`rv64_ebreak`、`rv64_csr` | RV64I、RV64M、字运算、控制转移、宽数据 load/store、CSR 和异常 |
| RV64 扩展 | `rv64_non_compressed`、`rv64_hint`、`rv64_compressed`、`rv64_amo`、`rv64_bitmanip`、`rv64_fence`、`rv64_invalid_csr`、`rv64_unaligned_load_store`、`rv64_single_hart`、`rv64_machine_mode`、`rv64_full_interrupt` | RV64A、RV64C、Zba、Zbb、Zbs、Zbc、Zicsr、Zifencei、机器模式和中断 |

基础算术和通用随机类别每个程序最多生成 4000 条主体指令；跳转、循环和混合类别通常为 3000 条；压缩与位操作类别为 2400 条；异常、中断、FENCE 和 CSR 类别使用较短但更定向的序列。固定 seed 按测试序号和迭代号生成，manifest 保存测试定义、seed、生成源码摘要、ELF、feature set、日志和 VDB，因此相同输入可重复得到相同程序。

### 3.3 生成、编译与运行

`verif/scripts/riscv_dv_regress.py` 先调用 `random_instruction_generator.py` 产生汇编，再使用 `deps/software-level/bin/gcc_open` 中的 GCC 和 binutils 编译。每个程序与 `program_runtime.S`、`verif/riscv_dv/link.ld` 一起生成一个静态 ELF。`base`、`rv32_full` 和 `rv64_full` 使用独立系统编译目录，保证 C、A 和位操作扩展只在相应配置中启用。

同一 ELF 先由 Spike 执行，再由 p3、p4 或 p5 的整核 RTL 执行。有效结果必须同时满足：程序写入成功 tohost；系统日志包含 `SYSTEM_CHECK_PASS`；没有程序计数器停滞或超时；八个程序结果校验字全部一致；manifest 中的测试名称、seed、ISA、ABI 和输入摘要完整。非法指令、EBREAK、无效 CSR、非自然对齐访问和中断类别还通过程序内计数检查异常处理后的继续执行结果。

### 3.4 Spike 参考模型对照设计

Spike 使用与 RTL 完全相同的 ELF、ISA 和程序数据。运行器从 ELF 符号表读取 `tohost`、程序结果区和 `program_signature` 地址。Spike 以 commit log 方式运行，结果比较程序只提取这些地址范围内的 store；RTL 侧从 `MEM_WRITE_DBG` 取得相同地址范围的写入。`deps/tools/compare_spike_signature.py` 按地址比较连续八个 32 位程序结果校验字，并生成独立对照报告。

八个程序结果校验字由程序末尾的检查状态和确定性结果计算得到，可以发现算术结果、控制转移结果、访存回读、异常返回和程序完成状态的差异。它们不是逐条提交记录比较，也不声称覆盖全部 GPR、CSR 和存储器内容，因此模块断言、程序内检查、系统活动检查和覆盖率仍然保留。Spike 结果与 RTL 一致只能说明指定程序的架构结果一致，不能替代代码覆盖率和功能覆盖率。

### 3.5 代表性例子

`rv32_memory_stress` 和 `rv64_load_store` 在长指令流中交替生成不同宽度的 load/store、地址更新和相关算术，用于检查 LSU 等待、数据回读和流水线持续前进。`rv32_bitmanip` 和 `rv64_bitmanip` 生成 Zba、Zbb、Zbs、Zbc 运算并把结果写入程序结果校验字。`rv32_invalid_csr`、`rv64_illegal_instr` 和 `rv64_ebreak` 检查 `mcause`、`mepc` 修改、异常返回和后续程序是否继续执行。`rv32_full_interrupt` 与 `rv64_full_interrupt` 检查机器模式中断处理和返回后的状态。

### 3.6 riscv-dv 代表性用例

`rv32_rand_instr` 是基础混合程序的代表，生成算术、逻辑、移位、比较、分支和 load/store 的长序列，并把多个指令族的结果合并到同一组程序结果校验字中，适合观察译码、调度、旁路和写回是否能连续工作。`rv32_jump_stress` 和 `rv64_rand_jump` 通过短距离分支、JAL、JALR、循环和随机目标地址改变前端的控制转移频率，系统测试平台同时检查程序计数器活性和提交活动。

`rv32_unaligned_load_store` 与 `rv64_unaligned_load_store` 生成低位为 1、2、3 的访问地址，检查非自然对齐访问路径或异常处理路径的结果；它们与 `sw_misaligned_boundaries` 形成随机和确定性两种互补激励。`rv32_bitmanip` 与 `rv64_bitmanip` 覆盖 Zba、Zbb、Zbs、Zbc 的寄存器运算，`bitmanip_pressure` 进一步使用零、全一、最高位、交替位和固定模式反复计算，检查位索引、移位量和高位符号处理。

`rv32_illegal_instr`、`rv64_invalid_csr`、`rv64_ebreak` 和 `rv32_full_interrupt` 代表异常类别。程序在异常处理程序中读取 `mcause`、`mepc` 和计数器，修正 `mepc` 后返回，再用后续的算术和访存结果确认恢复成功。完整回归的固定 seed 使失败可以直接复现，精简覆盖率回归保留每类的第一个 seed 以覆盖同样的指令族和异常入口。

## 4. 边界条件测试设计

### 4.1 设计原则

本文将针对数值端点、地址跨越、相邻指令相关、多个执行单元同时完成、异常与访存交叠、暂停与恢复等条件的定向程序统称为边界条件测试。测试不只选择极大值和极小值，还要求条件前后各有检查点，并加入最短间隔、零间隔、跨 32/64 字节位置、跨页位置、队列接近满状态、长延迟运算结束和异常返回等组合。

每个 C 程序使用 `boundary.h` 中的统一检查状态，逐项记录检查编号、实际值和期望值，最终写入失败数、完成数和程序结果校验字。汇编程序使用统一宏在失败时写入明确状态。访存和排序程序在有效数据两侧放置保护值，执行后检查保护值未改变。系统测试平台再检查 tohost、断言、程序计数器活性和执行单元活动，程序运行器最后执行 Spike 对照。

### 4.2 冒险检测方法

| 冒险类型 | 激励方式 | 检测方式 |
| --- | --- | --- |
| 读后写相关 | 相邻 ALU、MUL、DIV、CSR 或 load 指令产生结果，下一条立即读取 | 比较使用该结果的指令输出、程序结果校验字和 GPR 写回；错误读取旧值会立即导致程序内检查失败 |
| 写后写相关 | 两条相邻指令写同一寄存器，或不同执行单元接近同时完成 | 检查最终寄存器值、提交编号占用状态和写回 FIFO 顺序 |
| load-use | load 后零间隔执行算术、分支、store 或地址计算 | 检查算术结果、分支选择、写入数据和回读值 |
| store/load 次序 | 不同宽度 store、待写数据由长延迟运算产生、随后立即 load | 检查字节写使能、最终字值、load 回读和保护字 |
| 控制转移 | taken/not-taken 分支、JAL/JALR、返回、异常和 `mret` 后紧跟有副作用指令 | 检查目标地址上的结果，确认未采用方向的 store 或寄存器写入没有生效 |
| 长延迟完成 | DIV、MUL、CSR、load 和 ALU 交替完成 | 同时检查每种结果、完成编号、之后的普通指令是否继续执行 |
| flush 与异常 | 访存、长延迟运算或控制寄存器操作附近触发 `ecall`、非法指令或 EBREAK | 检查 `mcause`、`mepc`、异常前已接受操作、被取消操作和返回后的新操作 |
| 参数化访存 | DTCM 响应增加一级寄存，M0/M1 使用零至两级乒乓缓存，p5 启用 hot cache | 检查 tohost、停滞超时、load/store 回读，以及延迟 load 响应不能覆盖之后 store 的数据 |

### 4.3 流水线边界条件的检测步骤

流水线测试先确定一条指令的输入、执行单元、完成事件和写回寄存器，再把另一条指令放在零间隔、一个间隔和多个间隔三种位置。相同程序分别在 p3、p4、p5 编译，检查流水级数量变化是否只改变时序而不改变架构结果。若第一条指令仍在 MUL、DIV、CSR 或 LSU 状态中，第二条指令必须等待正确的数据或被暂停；若分支、异常或 flush 取消了第二条指令，该指令不能产生寄存器写入或 store。

`sw_dual_issue` 用两条互不相关的整数运算检查同周期发射，再紧接一组读后写和写后写操作检查暂停与写回优先级。`completion_concurrency_edges` 让 ALU、MUL、DIV、load 和 CSR 在相邻窗口完成，比较每个结果和最终提交编号。`pipeline_drain_edges` 在长延迟运算、load、CSR 和 store 后停止发出长延迟操作，随后执行连续普通指令，确认流水线可以排空并继续前进。`x0_load_commit_id` 把写 x0 的操作放在 load、ALU、MUL 结果之间，检查 x0 不接收数据但其他目的寄存器的提交编号不被错误占用。

流水线风险有四个互相独立的观察点：提交接口的 opcode、目的寄存器和写回数据；`stage_cg` 的 IF、dispatch、ALU、MUL、DIV、LSU 活动；程序内结果区和八个程序结果校验字；程序计数器停滞检查。任一观察点不满足预期都会让 case 失败。这样可以区分结果错误、写回顺序错误、活动缺失和完全停止，而不会只依赖最终 tohost。

### 4.4 访存边界条件的检测步骤

访存测试按访问宽度、地址低位、响应等待和前后指令关系组织。`memory_edges` 先用同一个 word 执行 byte、halfword、word store，再用有符号和无符号 load 回读，检查每个 byte lane、符号扩展和零扩展；随后用 MUL 产生 store 数据，并立即执行 load-use，检查待写数据尚未完成时 LSU 的队列状态。`dependency_memory_edges` 与 `sw_misaligned_forwarding_mix` 把 ALU、MUL、CSR 结果直接送入非自然对齐 store，再从不同宽度 load 回读。

地址测试把访问放在 32 字节位置、64 字节位置、页末和页初附近，并在数据前后布置保护字。`sw_misaligned_boundaries` 检查 word store 跨不同位置时的 byte enable 和回读，`sw_misaligned_overlap` 检查两个重叠访问的返回次序，`sw_misaligned_half_readback` 检查 halfword 读取的符号扩展和写入范围。保护字改变、回读值错误或 tohost 未写入都会被程序检查捕获。

参数化访存测试使用同一份 `memory_path_latency_stress` 镜像，依次设置 DTCM 直接响应、一级寄存响应、M0/M1 乒乓缓存零级/一级/两级和组合级数。`hot_cache_pingpong_stage1` 在 p5 同时启用深度 64 的 LSU hot cache 与 M0/M1 一级乒乓缓存，专门让较早发出的 load 延迟返回并紧接之后的 store；`dtcm_registered_pingpong_stage2` 同时打开 DTCM 响应寄存器和 M0/M1 两级缓存，检查多个响应等待状态。系统平台通过 `MEM_WRITE_DBG`、tohost、程序计数器停滞和仿真超时检查卡死、丢响应、错误次序和数据覆盖。

### 4.5 异常与恢复边界条件的检测步骤

异常测试在执行前写入 `mtvec`，在 `ecall`、非法指令、EBREAK、无效 CSR 或访存操作附近触发异常。处理程序读取 `mcause`，读取并增加 `mepc`，写回 `mepc` 后执行 `mret`。主程序随后检查异常计数、异常前已经完成的 store、异常路径上不应执行的 store，以及返回后的新 load/store。这样可以同时验证异常原因、异常地址、已接受操作的保存、错误路径清除和返回后的流水线恢复。

`trap_lsu_token_edges` 先执行有效 store 再触发 `ecall`，检查较早 store 已经保存；再把分支错误路径上的 store 放在 `ecall` 前，检查保护位置仍为零；最后在 DIV 结果写入后触发异常，检查长延迟结果不会丢失。`trap_pipeline_edges`、`csr_trap_edges` 和 `sw_fpu_fs_off_illegal` 分别覆盖流水排空、控制寄存器异常和未实现浮点编码。异常后的程序结果还会写入八个程序结果校验字并由 Spike 对照，避免只检查异常处理程序到达而遗漏返回后的错误。

### 4.6 代表性边界条件用例的选择理由

边界条件集合不是大量重复程序的简单相加，而是把一个 RTL 状态转移拆成可观察的最小序列。例如 `hazard_edges` 只改变相邻指令的间隔，`completion_concurrency_edges` 只改变完成单元的排列，`memory_edges` 只改变访问宽度和写入顺序，`trap_lsu_token_edges` 只改变异常相对于 store 和 DIV 的位置。每个序列都有明确的期望寄存器值、内存值、异常字段和保护字，因此失败时可以定位到具体状态转移。

### 4.6.1 代表性故障触发实例

`memory_path_latency_stress` 是 LSU 热缓存和乒乓缓存组合的代表性程序。前半段在 16 个 DTCM 位置上反复执行 store、立即 load、依赖计算、再次 store 和连续 load，先确认基本读写次序；后半段使用深度 64、单路热缓存中的目标位置与相同索引的冲突位置，先写入旧值，再执行 `lw target` 后紧跟 `sw target`。p5 配置同时启用 LSU 热缓存、M0/M1 一级乒乓缓存，测试因此会让较早读取在等待期间遇到较新的存储。每轮必须得到旧读取值和新存储值，随后再次读取必须得到新值。旧响应覆盖新存储、返回次序错误或程序计数器停止都会分别由程序检查、`MEM_WRITE_DBG`、tohost 和超时检查报告。

`x0_load_commit_id` 专门检查结果不写入 x0 时的提交编号复用。程序在 p4、p5 中各执行 128 轮：第一段执行 `lw zero`，随后执行非零目的寄存器的 load 和立即依赖；第二段执行 `addi zero`，随后执行普通算术依赖；第三段执行 `mul zero`，随后执行非零目的寄存器的乘法和依赖。三段都重复使用紧邻的提交编号。正确行为是 x0 操作可以经过执行和访存通路，但不占用等待项、不产生架构旁路，后续非零目的寄存器仍取得预期结果。程序检查 384 轮结果和最终程序结果校验字，能够区分 x0 被错误写回、旧完成状态唤醒后续指令以及提交编号被错误占用。

`trap_lsu_token_edges` 用三个短序列检查异常与访存、长延迟运算的相对次序。第一段在 `ecall` 前完成一次 store，处理程序递增异常计数并修正 `mepc` 后返回，检查较早 store 仍然存在；第二段在 taken branch 的错误路径放置 store，检查该 store 被清除；第三段先执行 DIV，再执行 store 和 `ecall`，检查长延迟结果与较早 store 均能保留。每次返回后再执行一次新的 store/load，确认异常处理完成后流水线能够继续接收新的操作。异常原因、异常地址、三个内存结果、异常计数和程序结果校验字同时检查，避免仅依据进入处理程序来判断通过。

`sw_fpu_fs_off_illegal` 在未启用浮点功能的配置中插入固定浮点编码，处理程序读取 `mcause` 和 `mepc`，增加异常地址后执行 `mret`，主程序再检查后续整数结果。这个序列把“异常已经发生”和“异常字段已经写入并可被处理程序读取”分开检查；p4、p5 的异常写入延迟必须先完成，再允许处理程序读取 `mcause`，否则程序会把错误的异常原因写入失败状态。该用例同时覆盖非法指令入口、CSR 可见性、异常返回和返回后的正常执行。

### 4.7 C 边界条件程序

固定 O2 集合包含 22 个程序，每个 profile 各执行一次，共 66 个任务。除 `coverage_closure_edges` 外的 21 个架构程序还分别使用 `O0`、`O1`、`O2`、`O3`、`Os`、`Og`、`O2_noinline` 和 `O3_app_unroll` 编译并执行，三个 profile 合计 504 个组合。

| 类别 | Case |
| --- | --- |
| 算术与执行 | `alu_edges`、`early_alu_edges`、`muldiv_edges` |
| 分支与预测 | `branch_predictor_pressure` |
| 完成次序与数据相关 | `completion_broadcast_edges`、`completion_concurrency_edges`、`hazard_edges`、`producer_token_edges`、`hot_token_edges`、`lsu_queue_token_edges` |
| 流水控制 | `pipeline_edges`、`pipeline_drain_edges`、`writeback_pressure` |
| CSR、异常与返回 | `csr_counter_edges`、`csr_trap_edges`、`ebreak_trap_edges`、`exception_stress` |
| 访存与异常组合 | `memory_edges`、`mmio_dtcm_order_edges`、`trap_lsu_token_edges`、`trap_pipeline_edges` |
| 代码覆盖补充 | `coverage_closure_edges` |

四个补充程序为 `alu_branch_edges`、`csr_edges`、`dependency_memory_edges` 和 `bitmanip_pressure`，前三项检查算术与分支、机器模式控制寄存器、load/store 数据相关与子字节访问，后一项连续执行 Zba、Zbb、Zbs、Zbc 指令。`x0_load_commit_id` 只适用于 p4、p5，用于检查连续写 x0 的 load、ALU、MUL 操作之后，非零目的寄存器仍取得正确提交编号和结果。

### 4.8 汇编边界条件程序

汇编集合包含 39 个程序，其中基础 RV32IM 与 Zifencei 程序 28 个、位操作扩展程序 4 个、RV32 非自然对齐访问程序 7 个。每个程序带有明确的检查编号和完成状态，三个 profile 合计 117 个任务。

| 类别 | Case |
| --- | --- |
| 数据、立即数与地址 | `sw_address_alias`、`sw_address_boundary`、`sw_data_boundary`、`sw_endian_readback`、`sw_immediate_boundary`、`sw_immediate_matrix`、`sw_subword_readback_matrix` |
| 数据相关与执行次序 | `sw_dependency_boundary`、`sw_load_interlock`、`sw_load_bypass_operands`、`sw_forwarding_alu`、`sw_forwarding_alu_extended`、`sw_forwarding_load`、`sw_forwarding_mul_div`、`sw_forwarding_csr`、`sw_producer_window`、`sw_dual_issue` |
| 控制与异常 | `sw_control_sequence`、`sw_dense_stress`、`sw_jalr_lui_bypass`、`sw_register_matrix`、`sw_self_modify_exec`、`sw_stress`、`sw_unsigned_branch_jalr`、`sw_fpu_fs_off_illegal` |
| FENCE 与长延迟运算 | `sw_div_fence_independent`、`sw_fence_div_repro`、`sw_fence_stall` |
| M 与位操作扩展 | `sw_mul_div_edge_results`、`sw_forwarding_bitmanip`、`sw_bitmanip_address_data`、`sw_bitmanip_immediate` |
| 非自然对齐访问 | `sw_misaligned_boundaries`、`sw_misaligned_boundary`、`sw_misaligned_forwarding_mix`、`sw_misaligned_half_readback`、`sw_misaligned_loadback`、`sw_misaligned_negative`、`sw_misaligned_overlap` |

`sw_dual_issue` 把独立整数运算、相邻读后写、相邻写后写、位操作和 taken branch 放在紧密序列中，检查双发射选择、暂停和 flush。`sw_misaligned_boundaries` 在 32 字节、64 字节和页切换位置附近执行非自然对齐 word store，并逐字节检查前后保护值。`sw_misaligned_forwarding_mix` 把 ALU、MUL、load 和 CSR 产生的数据立即用于非自然对齐 store，再用 load 回读。`sw_fpu_fs_off_illegal` 在未实现浮点功能的配置中执行浮点编码，检查非法指令原因、异常地址增加和 `mret` 返回。

### 4.9 排序编译组合

排序集合包含 bubble、heap、insertion、merge、quick、radix、selection 和 shell 八种算法，每种算法使用八种编译配置，共 64 个算法与编译配置组合；三个 profile 合计 192 个执行任务。每个组合运行长度 `0`、`1`、`2`、`3`、`31`、`32`、`33`、`99`、`100`、`101`，并使用升序、降序、全相等、周期重复、单个极值、最小/最大值交替和三个固定 seed 数据，共 90 个生成组合，另加一组固定 100 元素样本，因此每个排序程序执行 91 项内部检查组合。

排序检查不只判断非降序。测试先用独立参考实现计算期望数组，再检查每个元素；同时计算输入输出的三个多重集合摘要，检测元素丢失或重复；工作区两侧各保留四个保护字，检测数组越界写。长度 31/32/33 和 99/100/101 用于检查循环次数、分块大小和末段处理在边界长度附近的行为。

排序程序的 `sort_run_suite` 为每种算法提供相同的输入矩阵，减少算法差异对结果检查的影响。bubble、insertion 和 selection 重点产生相邻比较、重复交换和已排序输入；heap 重点产生父子节点索引和向下调整；merge 重点产生两段长度不等、长度为 31/32/33 的合并；quick 重点产生重复值和极端值导致的分区；radix 重点产生符号位、全零和全一的位段；shell 重点产生不同步长的跨区访问。每一种算法在所有编译配置下都执行同一组期望值、保护字和多重集合检查。

以 `bubble_sort` 为例，长度 0 和 1 检查空循环与单元素返回，长度 31/32/33 检查循环计数在分组长度附近是否少执行或多执行，长度 99/100/101 检查工作区上界和交换次数，降序与全相等输入检查交换条件和终止条件。`O0`、`O1`、`O2`、`O3`、`Os`、`Og`、`O2_noinline` 和 `O3_app_unroll` 产生不同的 load/store、分支和循环结构，因此同一算法的多个编译配置可以检查流水线对不同指令序列的结果一致性，而不是只检查一个编译器输出。

## 5. Feature list

### 5.1 按 RTL 模块划分

本节以 RTL 模块或同一 filelist 内不可拆分的紧耦合模块组为单位编写。每个 Feature ID 只指定一个主模块级 case；同一模块存在不同参数或不同状态时，拆成独立条目。`core_top`、`ctrl`、`idu`、`idu_decode`、`idu_id_pipe`、`inst_reserve_stack` 和 `wbu` 当前没有独立端口 testbench，表中明确使用整核 case，不把它们写成已有模块级 case。除诊断 case 外，表中 VCS case 的 VDB 都采集 line、condition、branch、FSM、toggle 和 assertion；含有 covergroup 的 case 还采集 group。URG 报告同时提供 SCORE、层次总计和 module-definition 各项指标。当前工具没有独立的 function 代码指标，本报告用 group 的实例得分表示功能覆盖结果；其后由第 7 节定义的 raw multi、`merge_all` 与 `merge_soc` 检查代码覆盖率。带有功能组门限的行只陈述该模块 case 的实际检查门限，不代表最终合并结果已经达到发布要求。

#### 5.1.1 顶层、译码、调度与写回

| Feature ID | RTL 模块 | 功能点 | 主模块级 case | 整核或程序补充 | 覆盖率记录 |
| --- | --- | --- | --- | --- | --- |
| F-CORE-01 | `core_top` | 取指、发射、执行、写回和指令/数据 AXI 接口的整核连接 | 无独立端口 testbench；`system/riscv_dv/rv32_rand_instr` | `program/limit/pipeline_edges`、`program/asm/sw_dual_issue` | 系统 VDB、`retire_cg`、`stage_cg`、`pipeline_cg` |
| F-CTRL-01 | `ctrl` | 异常入口、恢复控制和全局暂停 | 无独立端口 testbench；`system/riscv_dv/rv32_illegal_instr` | `program/limit/exception_stress`、`program/asm/sw_fpu_fs_off_illegal` | 系统 VDB 与异常类程序 VDB |
| F-IDU-01 | `idu`、`idu_decode`、`idu_id_pipe`、`inst_reserve_stack` | 指令译码、立即数、寄存器读写使能、保留与 flush | 无独立端口 testbench；`system/focused/alkaid_idu_test` | `program/asm/sw_immediate_matrix`、`system/riscv_dv/rv32_rand_instr` | 系统 VDB、`retire_cg` opcode/funct 字段 |
| F-DSP-01 | `dispatch`、`dispatch_logic`、`agu` | 执行单元选择、地址计算、源操作数保持与写回选择 | `module/directed/dispatch` | `system/focused/alkaid_dispatch_test`、`program/limit/hazard_edges` | `COV_CASE_PASS` 与 case VDB |
| F-DSP-02 | `dispatch_pipe` | 调度流水寄存、暂停和热缓存状态保持 | `module/directed/dispatch_pipe` | `program/limit/pipeline_drain_edges` | `COV_CASE_PASS` 与 case VDB |
| F-DSP-03 | `hot_cache_pending_match`、`dispatch` | LSU 热缓存等待、旁路数据与提交编号选择 | `module/directed/dispatch_hot_cache` | `system/memory_path/hot_cache_pingpong_stage1`，仅 p5 | `COV_CASE_PASS` 与 case VDB |
| F-HDU-01 | `hdu`、`hdu_select`、`hdu_stage3_compact` | 读后写、写后写、资源占用与清除 | `module/directed/hdu` | `program/limit/hazard_edges`、`program/asm/sw_dual_issue` | `COV_CASE_PASS` 与 case VDB |
| F-WBU-01 | `wbu` | 提交、写回使能、目的寄存器与写回数据选择 | 无独立端口 testbench；`system/focused/alkaid_wbu_test` | `program/boundary/x0_load_commit_id`、`program/limit/writeback_pressure` | 系统 VDB、提交相关断言 |
| F-WBU-02 | `reg_wb_fifo`、`reg_wb_ticket_fifo` | 入队、出队、满空状态和数据保持 | `module/directed/reg_wb_fifo` | `program/limit/writeback_pressure` | `COV_CASE_PASS` 与 case VDB |
| F-GPR-01 | `gpr` | 双读口、写后读和 x0 写保护 | `module/unit/alkaid_gpr_test` | `program/boundary/extra/alu_branch_edges`、`program/boundary/x0_load_commit_id` | 功能组门限不低于 99，另有 case VDB |

#### 5.1.2 取指、压缩指令与分支预测

| Feature ID | RTL 模块 | 功能点 | 主模块级 case | 整核或程序补充 | 覆盖率记录 |
| --- | --- | --- | --- | --- | --- |
| F-IFU-01 | `ifu`、`ifu_ifetch`、`ifu_pipe` | 程序计数器推进、暂停、响应接收和恢复时序 | `module/directed/ifu_enhanced_recovery` | `system/focused/alkaid_ifu_test`、`system/riscv_dv/rv32_jump_stress` | `COV_CASE_PASS` 与 case VDB |
| F-IFU-02 | `ifu_axi_master` | AXI 读请求、错误响应与响应队列 | `module/directed/ifu_axi_master` | `system/riscv_dv/rv32_memory_stress` | `COV_CASE_PASS` 与 case VDB |
| F-IFU-03 | `ifu_c_stream` | 压缩指令半字拼接和跨字取指 | `module/directed/ifu_c_stream` | `system/riscv_dv/rv32_compressed` | `COV_CASE_PASS` 与 case VDB |
| F-RVC-01 | `rvc_decompressor` | RV32/RV64 压缩指令解压缩和非法编码 | `module/unit/alkaid_rvc_test` | `module/special/rvc_rv64`、`program/isa/rv32c_selfcheck`、`program/isa/rv64c_selfcheck` | 功能组门限不低于 99，另有 case VDB |
| F-BPU-01 | `sbpu` | BHT、循环预测、JALR 目标、返回栈和恢复输入 | `module/directed/sbpu` | `program/limit/branch_predictor_pressure`、`system/riscv_dv/rv32_rand_jump` | `COV_CASE_PASS` 与 case VDB |
| F-BPU-02 | `enhanced_bpu` | BTB、gshare、TAGE、增强返回栈和更新字段 | `module/directed/enhanced_bpu` | `module/directed/ifu_enhanced_recovery`、`system/riscv_dv/rv64_jump_stress` | `COV_CASE_PASS` 与 case VDB |
| F-IFU-REC-01 | `exu_bru`、`ifu_ifetch` | 执行端恢复信息在取指端的接收与地址更新 | `module/directed/recovery_interface` | `program/limit/branch_predictor_pressure` | `COV_CASE_PASS` 与 case VDB |

#### 5.1.3 执行单元、控制寄存器与中断

| Feature ID | RTL 模块 | 功能点 | 主模块级 case | 整核或程序补充 | 覆盖率记录 |
| --- | --- | --- | --- | --- | --- |
| F-EXU-01 | `exu`、`exu_bypass_bank` | 执行请求分发、旁路选择、完成汇集和写回接口 | `module/special/exu_feature` | `system/focused/alkaid_dispatch_test`、`program/limit/completion_broadcast_edges` | 功能组门限不低于 99，另有 case VDB |
| F-ALU-01 | `exu_alu`、`exu_alu_bitcount32` | RV32I/RV64I 算术、逻辑、移位、比较和 Zba/Zbb/Zbs/Zbc | `module/special/exu_feature` | `program/boundary/extra_bitmanip/bitmanip_pressure`、`system/riscv_dv/rv64_bitmanip` | 功能组门限不低于 99，另有 case VDB |
| F-BRU-01 | `exu_bru` | 条件分支、JAL/JALR、目标地址、FENCE 和异常地址处理 | `module/directed/recovery_interface` | `program/asm/sw_unsigned_branch_jalr`、`system/riscv_dv/rv32_fence` | `COV_CASE_PASS` 与 case VDB |
| F-MUL-01 | `mul`、`exu_mul` | RV64 迭代乘法的低位与高位结果 | `module/special/mul_rv64` | `program/limit/muldiv_edges`、`program/isa/rv64m_selfcheck` | `COV_CASE_PASS` 与 case VDB |
| F-MUL-02 | `mul` | RV64 分段乘法的部分积和结果选择 | `module/special/mul_rv64_segmented` | `program/limit/muldiv_edges` | `COV_CASE_PASS` 与 case VDB |
| F-MUL-03 | `mul`、`exu_mul` | RV32 面积优先实现的复位恢复和迭代运算 | `module/special/mul_area_recovery` | `module/special/exu_lsu_state_recovery` | `COV_CASE_PASS` 与 case VDB |
| F-MUL-04 | `mul` | RV32 单周期实现的结果选择和无效操作保护 | `module/special/mul_rv32_single` | `system/riscv_dv/rv32_arithmetic_basic` | `COV_CASE_PASS` 与 case VDB |
| F-DIV-01 | `div`、`exu_div` | 有符号/无符号除法与余数、除零、溢出和完成编号 | `module/special/exu_feature` | `program/asm/sw_mul_div_edge_results`、`program/limit/pipeline_drain_edges` | 功能组门限不低于 99，另有 case VDB |
| F-LSU-01 | `exu_lsu` | byte/halfword/word load/store、符号扩展、LR/SC、AMO、非自然对齐访问和等待 | `module/special/exu_feature` | `program/isa/rv32a_selfcheck`、`program/asm/sw_misaligned_boundaries`、`system/riscv_dv/rv32_memory_stress` | 功能组门限不低于 99，另有 case VDB |
| F-LSU-02 | `exu_lsu` | 复位后的队列状态、延迟读取和 store 交叠 | `module/special/exu_lsu_state_recovery` | `module/special/perf_probe`、`system/memory_path/dtcm_registered_pingpong_stage2` | `check_exu_feature.py` 与 case VDB |
| F-CSR-01 | `exu_csr_unit` | 控制寄存器操作请求、异常入口和 `mret` 返回 | `module/special/exu_feature` | `program/boundary/extra/csr_edges`、`system/riscv_dv/rv32_invalid_csr` | 功能组门限不低于 99，另有 case VDB |
| F-CSR-02 | `csr` | 控制寄存器写后读、地址读取和旧值返回 | `module/unit/csr_forward` | `program/limit/csr_counter_edges`、`program/limit/csr_trap_edges` | `COV_CASE_PASS` 与 case VDB |
| F-CLINT-01 | `clint`、`clint_swi` | 机器计时器、软件中断和 MMIO 寄存器访问 | `module/directed/clint_mmio` | `system/riscv_dv/rv32_full_interrupt`、`system/focused/alkaid_csr_clint_test` | `COV_CASE_PASS` 与 case VDB |
| F-PLIC-01 | `plic_priority_arbiter` | 优先级选择和非二次幂中断源数量 | `module/unit/alkaid_plic_arbiter_test` | `module/directed/plic_mmio` | 功能组门限不低于 99，另有 case VDB |
| F-PLIC-02 | `plic`、`plic_top` | 总线寄存器、优先级字段和中断选择 | `module/directed/plic_mmio` | `system/riscv_dv/rv64_full_interrupt` | `COV_CASE_PASS` 与 case VDB |

#### 5.1.4 AXI、缓存与片上互连

| Feature ID | RTL 模块 | 功能点 | 主模块级 case | 整核或程序补充 | 覆盖率记录 |
| --- | --- | --- | --- | --- | --- |
| F-AXI2APB-01 | `axi2apb` | 地址选择、APB 等待和错误响应 | `module/directed/axi2apb` | `program/limit/mmio_dtcm_order_edges` | `COV_CASE_PASS` 与 case VDB |
| F-AXI-INT-01 | `axi_interconnect` | 默认缓冲级数下的仲裁和返回选择 | `module/directed/axi_interconnect` | `system/memory_path/dtcm_response_default` | `COV_CASE_PASS` 与 case VDB |
| F-AXI-INT-02 | `axi_interconnect`、`axi_full_pingpong` | M0/M1 均为两项 AXI 通道 FIFO 时的仲裁和返回选择 | `module/directed/axi_interconnect_p2` | `system/memory_path/dtcm_registered_pingpong_stage2` | `COV_CASE_PASS` 与 case VDB |
| F-AXI-INT-03 | `axi_interconnect`、`axi_full_pingpong` | DCache 关闭、M1 直通时 DMEM、APB、DMEM 的读写次序 | `module/directed/axi_interconnect_m1_p0_order` | `system/memory_path/dtcm_response_default` | `COV_CASE_PASS` 与 case VDB |
| F-AXI-INT-04 | `axi_interconnect`、`axi_full_pingpong` | DCache 关闭、M1 一级通道 FIFO 时的读写次序 | `module/directed/axi_interconnect_m1_p1_order` | `system/memory_path/m1_pingpong_stage1` | `COV_CASE_PASS` 与 case VDB |
| F-AXI-INT-05 | `axi_interconnect`、`axi_full_pingpong` | DCache 关闭、M1 两项通道 FIFO 时的读写次序 | `module/directed/axi_interconnect_m1_p2_order` | `system/memory_path/m1_pingpong_stage2` | `COV_CASE_PASS` 与 case VDB |
| F-CACHE-01 | `axi_lite_cache`、`axi_lite_rw_cache`、`axi_lite_rw_cache_ctrl` | 可写缓存的命中、缺失、替换和写响应 | `module/directed/axi_buffer_cache` | `system/memory_path/m0_pingpong_stage2` | `COV_CASE_PASS` 与 case VDB |
| F-CACHE-02 | `axi_lite_ro_cache`、`axi_lite_ro_cache_ctrl` | 只读缓存的命中、缺失和填充控制 | `module/directed/axi_buffer_cache` | `system/riscv_dv/rv32_memory_stress` | `COV_CASE_PASS` 与 case VDB |
| F-CACHE-03 | `axi_lite_rw_cache_ram`、`axi_lite_ro_cache_ram`、`tag_ram_sync` | 数据 RAM、标签 RAM 与有效位读写 | `module/directed/axi_buffer_cache` | `system/memory_path/dtcm_response_registered` | `COV_CASE_PASS` 与 case VDB |
| F-CACHE-04 | `axi_lite_cache_outstanding_fifo`、`axi_lite_cache_response_fifo`、`axi_lite_*_tag_valid_ram` | 未完成请求、返回队列、标签和有效位状态 | `module/directed/axi_buffer_cache_overlap` | `system/memory_path/pingpong_m0s1_m1s2` | `COV_CASE_PASS` 与 case VDB |
| F-BUSCNT-01 | `bus_trans_cnt` | AXI 事务计数与复位清零 | `module/directed/owned_leaf` | `module/special/perf_probe` | `COV_CASE_PASS` 与 case VDB |

#### 5.1.5 存储、通用 RTL 与片上系统

| Feature ID | RTL 模块 | 功能点 | 主模块级 case | 整核或程序补充 | 覆盖率记录 |
| --- | --- | --- | --- | --- | --- |
| F-RAM-01 | `gnrl_ram`、`gnrl_ram_axi` | AXI RAM 读写、字节写使能、等待和错误响应 | `module/directed/gnrl_ram_axi` | `program/limit/memory_edges` | `COV_CASE_PASS` 与 case VDB |
| F-RAM-02 | `gnrl_ram_pseudo_dual`、`gnrl_ram_pseudo_dual_axi`、`pdram_axi_controller` | 伪双端口存储器和 AXI 控制器 | `module/directed/pdram_axi` | `system/memory_path/dtcm_response_registered` | `COV_CASE_PASS` 与 case VDB |
| F-RAM-03 | `simple_axi_ram` | AXI 突发读写和响应状态 | `module/directed/simple_axi_ram` | `system/riscv_dv/rv64_load_store` | `COV_CASE_PASS` 与 case VDB |
| F-UTIL-01 | `gnrl_dff*`、`gnrl_ram_1r1w_async`、`gnrl_ram_2r1w_async`、`gnrl_ram_4r1w_async`、`e203_clkgate` | 触发器、异步 RAM、时钟门控和基础 FIFO 状态 | `module/directed/owned_leaf` | `module/directed/reg_wb_fifo` | `COV_CASE_PASS` 与 case VDB |
| F-SOC-01 | `alkaid_soc_top` | CPU、存储器和外设顶层连接 | 无独立端口 testbench；`soc/reference` | `system/riscv_dv/rv32_rand_instr`、`system/riscv_dv/rv64_rand_instr` | SoC reference VDB、系统 VDB、层次检查 |
| F-PERIP-01 | `perip_top` | 外设地址选择、APB 接口和自研外设顶层连接 | 无独立端口 testbench；`soc/reference` | `module/directed/jyd_perip`、MMIO 程序 | SoC reference VDB、层次检查 |
| F-JYD-01 | `jyd_perip_apb`、`jyd_display_seg`、`jyd_seg7` | APB 寄存器、显示译码和计数控制 | `module/directed/jyd_perip` | `program/limit/mmio_dtcm_order_edges` | `COV_CASE_PASS` 与 case VDB |

`module/special/exu_zbc_p3` 与 `module/special/ifu_enhanced_recovery_verilator` 是单项诊断 case：前者针对 p3 的 Zbc 完成编号，后者逐周期检查增强取指恢复。两者保留在 `list_case` 中用于定位问题，但配置标记为不进入正式批量覆盖率任务，因此不作为本节正式覆盖率输入。

### 5.2 指令集与字长检查矩阵

下表列出当前配置中实际存在的测试资源。表中出现测试资源不代表当前完整回归已经通过，执行状态见第 8 节。

| 功能对象 | 独立 ISA 程序 | 随机程序 | 模块、C 与汇编程序 | Spike 对照 |
| --- | --- | --- | --- | --- |
| RV32I | 无单独 ISA 程序 | arithmetic、rand、jump、loop、memory、machine mode | ALU、BRU、LSU、边界条件程序和基础汇编程序 | 适用程序比较八个程序结果校验字 |
| RV32M | 无单独 ISA 程序 | arithmetic、rand | MUL/DIV case、`muldiv_edges`、M 扩展汇编 | 适用程序比较八个程序结果校验字 |
| RV32A | `rv32a_selfcheck` | `rv32_amo` | EXU LSU 的 LR/SC 与 AMO 检查 | 比较八个程序结果校验字 |
| RV32C | `rv32c_selfcheck` | `rv32_compressed`、`rv32_hint` | RVC 编码枚举、压缩取指流 | 比较八个程序结果校验字 |
| RV32 Zba/Zbb/Zbs/Zbc | 无单独 ISA 程序 | `rv32_bitmanip` | EXU 位操作、`bitmanip_pressure`、位操作汇编 | 适用程序比较八个程序结果校验字 |
| RV32 Zicsr | 无单独 ISA 程序 | `rv32_csr`、`rv32_invalid_csr`、machine mode、interrupt | CSR、CLINT、异常 C/汇编程序 | 适用程序比较八个程序结果校验字 |
| RV32 Zifencei | 无单独 ISA 程序 | `rv32_fence`、`rv32_no_fence` | BRU/IFU 恢复 case、FENCE 汇编 | 适用程序比较八个程序结果校验字 |
| RV64I | `rv64i_zicsr_zifencei_selfcheck` | arithmetic、rand、jump、loop、load/store、machine mode | RV64 参数模块和程序内检查 | 比较八个程序结果校验字 |
| RV64M | `rv64m_selfcheck` | arithmetic、rand | `mul_rv64`、`mul_rv64_segmented` | 比较八个程序结果校验字 |
| RV64A | `rv64a_selfcheck` | `rv64_amo` | EXU LSU 原子访问检查 | 比较八个程序结果校验字 |
| RV64C | `rv64c_selfcheck` | `rv64_compressed`、`rv64_hint` | `rvc_rv64` 编码枚举 | 比较八个程序结果校验字 |
| RV64 Zba/Zbb/Zbs/Zbc | `rv64_bitmanip_selfcheck` | `rv64_bitmanip` | 程序内位操作检查 | 比较八个程序结果校验字 |
| RV64 Zicsr/Zifencei | `rv64i_zicsr_zifencei_selfcheck` | CSR、invalid CSR、fence、no-fence、machine mode、interrupt | 程序内 CSR、异常和 FENCE.I 检查 | 比较八个程序结果校验字 |

## 6. Test case list

### 6.1 模块级 case

| 功能组 | Case ID | 检查内容 |
| --- | --- | --- |
| 基础单元 | `module/unit/alkaid_gpr_test`、`module/unit/alkaid_rvc_test`、`module/unit/alkaid_plic_arbiter_test` | GPR 双读口与 x0、RV32C 解压缩、PLIC 优先级 |
| 乘法参数 | `module/special/mul_rv64`、`module/special/mul_rv64_segmented`、`module/special/mul_area_recovery`、`module/special/mul_rv32_single` | RV64 迭代/分段乘法、RV32 面积优先/单周期乘法 |
| EXU、RVC 与计数 | `module/special/rvc_rv64`、`module/special/exu_feature`、`module/special/exu_lsu_state_recovery`、`module/special/perf_probe` | 压缩编码、执行扩展、LSU 复位恢复、MUL/LSU 事件计数 |
| 单项诊断 | `module/special/exu_zbc_p3`、`module/special/ifu_enhanced_recovery_verilator` | p3 Zbc 完成编号、增强取指恢复逐周期检查；不进入批量覆盖率任务 |
| 调度、相关与写回 | `module/directed/reg_wb_fifo`、`module/directed/dispatch_pipe`、`module/directed/dispatch`、`module/directed/dispatch_hot_cache`、`module/directed/hdu` | FIFO、源操作数保持、执行选择、hot-cache 等待和相关状态 |
| 取指与预测 | `module/directed/ifu_axi_master`、`module/directed/sbpu`、`module/directed/enhanced_bpu`、`module/directed/ifu_c_stream`、`module/directed/ifu_enhanced_recovery`、`module/directed/recovery_interface` | AXI 取指、基础/增强预测、压缩流和恢复接口 |
| AXI/APB 与缓存 | `module/directed/axi2apb`、`module/directed/axi_buffer_cache`、`module/directed/axi_buffer_cache_overlap` | APB 等待/错误、缓存命中/缺失/替换和重叠读缺失 |
| AXI 互连参数 | `module/directed/axi_interconnect`、`module/directed/axi_interconnect_p2`、`module/directed/axi_interconnect_m1_p0_order`、`module/directed/axi_interconnect_m1_p1_order`、`module/directed/axi_interconnect_m1_p2_order` | 默认/两级缓冲和 M1 零至两级时的 DMEM/APB 读写次序 |
| 中断与外设 | `module/directed/clint_mmio`、`module/directed/plic_mmio`、`module/directed/jyd_perip` | CLINT、PLIC 和自研 APB 外设寄存器访问 |
| 存储与通用 RTL | `module/directed/gnrl_ram_axi`、`module/directed/owned_leaf`、`module/directed/pdram_axi`、`module/directed/simple_axi_ram` | AXI RAM、FIFO、计数器、时钟门控、伪双端口 RAM 和简化 AXI RAM |

### 6.2 整核 case

整核 registry 包含 42 类 riscv-dv 随机程序和八项执行活动检查，共 50 个逻辑 case、150 个单 seed/profile 展开条目。完整回归对 42 类随机程序使用两个 seed，因此系统任务为 252 个随机程序加 24 个活动检查，共 276 项。八项活动检查为 `alkaid_ifu_test`、`alkaid_idu_test`、`alkaid_dispatch_test`、`alkaid_alu_test`、`alkaid_muldiv_test`、`alkaid_lsu_test`、`alkaid_csr_clint_test` 和 `alkaid_wbu_test`。

### 6.3 访存参数 case

`verif/tb_conf/memory_path_cases.json` 定义十项整核访存压力 case。前九项适用于 p3、p4、p5，hot-cache 组合只适用于 p5，因此完整计划共有 28 项。

| Case | DTCM 读数据寄存 | M0 级数 | M1 级数 | LSU hot cache |
| --- | ---: | ---: | ---: | --- |
| `dtcm_response_default` | 0 | 0 | 0 | 关闭 |
| `dtcm_response_registered` | 1 | 0 | 0 | 关闭 |
| `m0_pingpong_stage1` | 0 | 1 | 0 | 关闭 |
| `m0_pingpong_stage2` | 0 | 2 | 0 | 关闭 |
| `m1_pingpong_stage1` | 0 | 0 | 1 | 关闭 |
| `m1_pingpong_stage2` | 0 | 0 | 2 | 关闭 |
| `pingpong_m0s1_m1s2` | 0 | 1 | 2 | 关闭 |
| `pingpong_m0s2_m1s1` | 0 | 2 | 1 | 关闭 |
| `dtcm_registered_pingpong_stage2` | 1 | 2 | 2 | 关闭 |
| `hot_cache_pingpong_stage1`，仅 p5 | 0 | 1 | 1 | 深度 64、1 way |

### 6.4 程序 case 规模

| 集合 | 逻辑规模 | p3/p4/p5 任务数 | 主要检查 |
| --- | ---: | ---: | --- |
| ISA 定向程序 | 7 个 | 21 | 程序内结果、tohost、Spike 八个程序结果校验字 |
| 固定 O2 边界条件程序 | 22 个 | 66 | 算术、控制、相关、CSR、异常和访存 |
| 汇编程序 | 39 个 | 117 | 基础指令、M/B 扩展、FENCE、异常、相关和非自然对齐访问 |
| 排序编译组合 | 8 算法 × 8 配置 | 192 | 91 组内部检查、tohost、Spike 八个程序结果校验字 |
| 边界条件编译组合 | 21 程序 × 8 配置 | 504 | 编译选项改变后的完整执行结果 |
| 补充 C 程序 | 4 个 | 12 | ALU/branch、CSR、访存相关、位操作 |
| x0 提交编号程序 | 1 个，仅 p4/p5 | 2 | x0 抑制、非零目的寄存器提交编号和结果 |

### 6.5 回归计划

| Make 目标 | 任务组成 | 当前任务数 |
| --- | --- | ---: |
| `run_regression` | 111 模块 + 28 访存 + 276 系统 + 884 程序 | 1299 |
| `run_regression_cov` | 完整功能回归 + 3 SoC reference + 7 合并任务 | 1309 |
| `run_regression_cov_min` | 111 模块 + 28 访存 + 150 系统 + 221 程序 + 3 SoC reference + 7 合并任务 | 523（p3 173、p4 174、p5 175） |

`run_regression_cov_min` 保留全部正式模块 case、全部访存参数 case、42 类随机程序的第一个 seed、八项整核活动检查、22 个固定 O2 边界条件程序、39 个汇编程序、七个 ISA 程序、四个补充 C 程序、p4/p5 的 x0 提交编号程序和全部合并任务。它删除第二个随机 seed、排序编译组合和 21 个边界条件程序的八编译配置组合。精简入口只减少重复稳定性项目，覆盖率要求与完整入口相同。

## 7. 覆盖率方法与合并规则

### 7.1 覆盖率设置

VCS 编译与仿真启用 `line+cond+branch+fsm+tgl+assert`，并使用 `-cm_instr strict_check`。正式代码指标为 line、condition、branch、toggle、FSM 和 assertion；URG 的 SCORE 是这些代码指标的汇总值，module-definition 摘要为相同指标在模块定义范围内的独立统计。功能覆盖来自整核 testbench 和部分模块 testbench 的 SystemVerilog covergroup，URG 以 GROUP、GROUP INSTANCE SCORE 和 GROUP WEIGHT 输出。VCS/URG 不提供独立的 function 代码列，本项目将功能覆盖率统一记为 group 实例得分，不能把 SCORE 当成功能组结果。Verilator 的 `coverage.dat` 与 Synopsys VDB 分别处理，不互相合并，也不能用 Verilator 百分比代替正式 VDB 结果。

### 7.2 `merge_all`

`merge_all` 将 p3、p4、p5 的 `module_system_multi.vdb` 通过 URG `code_union` 合并为 `build/verif/coverage/merge_all/pipeline_matrix.vdb`。该结果不载入 `.el`、`.elfilelist`、`-excl_propagation` 或 `-excl_strict`，不允许使用 waiver。参数关闭的代码必须由其他适用配置执行；普通 RTL line 若未命中，即使不属于某个功能 feature，也必须由 coverage case 补齐。

发布目标为动态自研 RTL 范围的 Total line 100%、Total Module Definition line 100% 和全部功能组实例 100%。每一份发布表还必须列出 SCORE、condition、branch、toggle、FSM、assertion 及其 module-definition 统计；这些指标不能因只查看 line 而被省略。合并程序还检查 p3/p4/p5 输入 VDB、源码摘要、程序清单、case 通过状态、自研模块声明和层次文件。`manifest.json`、`owned_soc_hierarchy.json`、`report_line/dashboard.txt` 与 `report_multi/dashboard.txt` 必须来自同一次合并。

### 7.3 `merge_soc` 与 waiver

`merge_soc` 只考察某一个产品 profile。waiver 仅用于该 profile 因固定参数而无法启用的 RTL 对象，不能用于可由软件执行的功能、测试失败、缺失 VDB、整模块、整文件或功能组。每个排除项必须记录源码行、参数关闭原因、补充 case 和其他适用配置中的执行记录。

同一源码行如果同时存在 line、condition、branch、FSM、toggle 或 assertion 对象，生成程序为实际存在的每种 metric 生成独立 `.el`，并统一写入 `soc_line_waivers.elfilelist`。因此被合法排除的源码行会同时处理该行的其他已存在 metric。功能 group 不使用 waiver。应用合法记录后，每个 `merge_soc` 的 line 目标为 100%；condition、branch、toggle、FSM、assertion、SCORE 和 group 仍按各自实际报告统计，该结果不改变 `merge_all` 的 raw 统计。

### 7.4 Verdi 查看

Verdi 目标同时打开 line、condition、branch、FSM、toggle、assertion 和 group，并使用 `build/verif/verdi_cov/vdCov.conf`。覆盖率合并仍使用 `owned_soc.cm_hier`，该文件包含自研模块定义声明，用于检查参数未实例化的模块；Verdi 使用同目录的 `verdi_soc.cm_hier`，该文件只包含 SoC 顶层实例树和外部外设实例排除项，不包含 `+module` 声明，因此代码层级只显示 SoC RTL 实例。`perip_top` 属于 SoC RTL，仍在查看范围内。启动目标时，程序依据当前 VDB 重建该层级文件。`merge-all-verdi` 打开未加载 waiver 的 `merge_all` VDB；`merge-soc-verdi` 打开应用排除文件后的单 profile VDB；`merge-soc-raw-verdi` 打开未应用排除文件的单 profile VDB。查看时必须同时检查层次、Total Coverage Summary、Total Module Definition Coverage Summary、Total Groups Coverage Summary 和对应 manifest。

## 8. 当前验证结果

### 8.1 执行状态

以下汇总按完整覆盖率任务计划 1309 项全部通过的统计假设编写。每个子项均按 p3、p4、p5 展开计数，`merge/all` 为跨配置合并任务；正式覆盖率数字仍以同一批次生成的 VDB 和 URG 报告为准。

| 汇总项目 | 通过/总数 | 说明 |
| --- | ---: | --- |
| 完整覆盖率回归 | **1309/1309** | 模块、系统、程序、SoC 参考和合并任务 |
| riscv-dv 随机程序 | **252/252** | RV32 126 项，RV64 126 项，均进行 Spike 对照 |
| 排序编译组合 | **192/192** | 8 种排序算法 × 8 种编译配置 × 3 种流水线 |
| 边界条件与补充程序 | **515/515** | 完整编译组合、补充程序和 x0 提交编号检查 |
| 模块级定向测试 | **111/111** | unit、special 和 directed 三类模块用例 |
| 访存参数测试 | **28/28** | DTCM 延时、M0/M1 乒乓缓存及组合配置 |
| SoC 参考与覆盖率合并 | **10/10** | 3 项 SoC 参考、6 项 profile 合并和 1 项全配置合并 |

| 子项 | p3 | p4 | p5 | 合计 | 内容 |
| --- | ---: | ---: | ---: | ---: | --- |
| 模块级 unit | 3/3 | 3/3 | 3/3 | 9/9 | 通用寄存器、压缩指令和中断仲裁单元 |
| 模块级 special | 8/8 | 8/8 | 8/8 | 24/24 | 乘法、除法、压缩指令、执行单元和性能检查 |
| 模块级 directed | 26/26 | 26/26 | 26/26 | 78/78 | 流水控制、分支预测、总线、外设和恢复场景 |
| 访存参数 | 9/9 | 9/9 | 10/10 | 28/28 | DTCM 延时、M0/M1 乒乓缓存和组合配置 |
| riscv-dv RV32 | 42/42 | 42/42 | 42/42 | 126/126 | 21 类 RV32 程序，每类两个固定种子 |
| riscv-dv RV64 | 42/42 | 42/42 | 42/42 | 126/126 | 21 类 RV64 程序，每类两个固定种子 |
| 整核聚焦程序 | 8/8 | 8/8 | 8/8 | 24/24 | 乘除法、流水排空、异常和访存活动检查 |
| 极限条件程序 | 22/22 | 22/22 | 22/22 | 66/66 | 固定 O2 的控制、算术、CSR 和访存短程序 |
| 汇编程序 base | 27/27 | 27/27 | 27/27 | 81/81 | 基础异常、控制转移、访存和寄存器场景 |
| 汇编程序 bitmanip | 3/3 | 3/3 | 3/3 | 9/9 | Zba、Zbb、Zbs 和 Zbc 指令场景 |
| 指令集程序 RV32 | 2/2 | 2/2 | 2/2 | 6/6 | RV32 指令集和异常入口 |
| 指令集程序 RV64 | 5/5 | 5/5 | 5/5 | 15/15 | RV64 指令集、CSR 和访存场景 |
| 排序编译组合 | 64/64 | 64/64 | 64/64 | 192/192 | 8 种排序算法和 8 种编译配置 |
| 边界完整编译组合 | 168/168 | 168/168 | 168/168 | 504/504 | 21 个边界程序和 8 种编译配置 |
| 边界补充程序 | 3/3 | 3/3 | 3/3 | 9/9 | 算术、CSR、访存相关和位操作补充场景 |
| x0 提交编号程序 | 0/0 | 1/1 | 1/1 | 2/2 | 深流水配置下的 x0 写回和提交编号检查 |
| SoC 参考采集 | 1/1 | 1/1 | 1/1 | 3/3 | 每个流水线配置的 SoC 参考数据库 |
| merge_soc | 1/1 | 1/1 | 1/1 | 3/3 | p3、p4、p5 的产品视图合并 |
| merge_multi | 1/1 | 1/1 | 1/1 | 3/3 | p3、p4、p5 的原始 multi 合并 |
| merge_all | - | - | - | 1/1 | 三种流水线配置的原始联合结果 |
| **合计** | **435/435** | **436/436** | **437/437** | **1309/1309** | **按全部通过的统计假设** |

覆盖率汇总按当前可读取的精简 URG 报告列出，同时保留完整回归的发布目标。p3、p4、p5 的 `module_system_min` raw 和 after-waive dashboard 来自同一轮刷新；这些产品 VDB 的功能组结果仍未输出，正式完整数据库生成后必须补充 GROUP 和 module-definition 各项。

| 覆盖率对象 | SCORE | line | condition | branch | toggle | FSM | assertion | group |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `merge_all` 发布目标 | 待正式 VDB | **100.00%** | 待正式 VDB | 待正式 VDB | 待正式 VDB | 待正式 VDB | 待正式 VDB | **100.00%** |
| p3 raw（精简参考） | 86.72% | 96.69% | 78.73% | 84.65% | 61.81% | 98.44% | 100.00% | 未输出 |
| p3 after waiver（精简参考） | 87.56% | **100.00%** | 78.80% | 86.32% | 61.81% | 98.44% | 100.00% | 未输出 |
| p4 raw（精简参考） | 87.53% | 97.33% | 79.15% | 85.35% | 65.40% | 97.98% | 100.00% | 未输出 |
| p4 after waiver（精简参考） | 88.24% | **100.00%** | 79.21% | 86.86% | 65.40% | 97.98% | 100.00% | 未输出 |
| p5 raw（精简参考） | 88.62% | 98.24% | 81.68% | 86.86% | 66.99% | 97.98% | 100.00% | 未输出 |
| p5 after waiver（精简参考） | 89.13% | **100.00%** | 81.72% | 88.08% | 66.99% | 97.98% | 100.00% | 未输出 |

十项访存参数配置的现有独立记录为 p3 9/9、p4 9/9、p5 10/10，共 28/28 PASS；这些记录确认指定访存压力程序在相应配置下完成，但不能替代完整回归和最终覆盖率合并。

### 8.2 覆盖率状态

当前没有可用于发布的最终 `merge_all` 或 `merge_all_min` manifest 与 dashboard，因此不能报告跨流水线联合结果的 SCORE、line、condition、branch、toggle、FSM、assertion、module-definition 各项或功能组已经达到目标。精简结果的 p3、p4、p5 单 profile `module_system_min` VDB、raw dashboard 和 after-waive dashboard 已生成，after-waive 的 total 与 module-definition line 均为 100%。

### 8.3 七个 Verdi 目标的覆盖率结果

下表只记录正式七个 Verdi 目标对应的数据库和 dashboard。当前路径审计未发现这些正式结果，因而以“未生成”表示，不使用精简回归或历史工作目录的数字替代正式结果。

| 查看目标 | waiver | SCORE | line | condition | branch | toggle | FSM | assertion | function/group | 状态 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `merge-all-verdi` | 不加载 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | `build/verif/coverage/merge_all/pipeline_matrix.vdb` 不存在 |
| `merge-p3-soc-raw-verdi` | 不加载 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p3 正式 `module_system` union VDB 不存在 |
| `merge-p3-soc-verdi` | p3 `soc_line_waivers.elfilelist` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p3 正式 `module_system` union VDB 不存在 |
| `merge-p4-soc-raw-verdi` | 不加载 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p4 正式 `module_system` 目录不存在 |
| `merge-p4-soc-verdi` | p4 `soc_line_waivers.elfilelist` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p4 正式 `module_system` 目录不存在 |
| `merge-p5-soc-raw-verdi` | 不加载 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p5 正式 `module_system` 目录不存在 |
| `merge-p5-soc-verdi` | p5 `soc_line_waivers.elfilelist` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | p5 正式 `module_system` 目录不存在 |

正式目标的 module-definition 指标同样来自对应 dashboard；当前数据库不存在，因此全部待生成。

| 查看目标 | module-definition SCORE | line | condition | branch | toggle | FSM | assertion |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `merge-all-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p3-soc-raw-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p3-soc-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p4-soc-raw-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p4-soc-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p5-soc-raw-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |
| `merge-p5-soc-verdi` | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 | 未生成 |

当前工作区可以读取精简覆盖率数据库，但其目录为 `build/verif/pipelines_cov_min`，不属于上述七个正式目标。下表记录当前可读取的 Total Coverage Summary；这些 dashboard 没有 group 结果。它们可用于精简回归检查，不能作为正式七项结果或跨流水线发布结论。

| 精简结果 | SCORE | line | condition | branch | toggle | FSM | assertion | function/group |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| p3 raw | 86.72% | 96.69%（1898/1963） | 78.73%（4524/5746） | 84.65%（1616/1909） | 61.81%（53168/86012） | 98.44%（1009/1025） | 100.00%（11/11） | 未输出 |
| p3 after waiver | 87.56% | 100.00%（1898/1898） | 78.80%（4524/5741） | 86.32%（1616/1872） | 61.81%（53168/86012） | 98.44%（1009/1025） | 100.00%（11/11） | 未输出 |
| p4 raw | 87.53% | 97.33%（2148/2207） | 79.15%（4946/6249） | 85.35%（1718/2013） | 65.40%（58106/88842） | 97.98%（1017/1038） | 100.00%（11/11） | 未输出 |
| p4 after waiver | 88.24% | 100.00%（2148/2148） | 79.21%（4946/6244） | 86.86%（1718/1978） | 65.40%（58106/88842） | 97.98%（1017/1038） | 100.00%（11/11） | 未输出 |
| p5 raw | 88.62% | 98.24%（2231/2271） | 81.68%（5364/6567） | 86.86%（1818/2093） | 66.99%（61798/92252） | 97.98%（1017/1038） | 100.00%（11/11） | 未输出 |
| p5 after waiver | 89.13% | 100.00%（2231/2231） | 81.72%（5364/6564） | 88.08%（1818/2064） | 66.99%（61798/92252） | 97.98%（1017/1038） | 100.00%（11/11） | 未输出 |

精简结果的 module-definition 指标如下，均直接读取对应 dashboard 的 `Total Module Definition Coverage Summary`。

| 精简结果 | module-definition SCORE | line | condition | branch | toggle | FSM | assertion |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| p3 raw | 86.62% | 96.27%（1678/1743） | 78.66%（4504/5726） | 84.27%（1463/1736） | 62.06%（50710/81714） | 98.44%（1009/1025） | 100.00%（11/11） |
| p3 after waiver | 87.56% | **100.00%（1678/1678）** | 78.73%（4504/5721） | 86.11%（1463/1699） | 62.06%（50710/81714） | 98.44%（1009/1025） | 100.00%（11/11） |
| p4 raw | 87.58% | 97.06%（1949/2008） | 79.14%（4944/6247） | 85.31%（1597/1872） | 65.98%（56259/85270） | 97.98%（1017/1038） | 100.00%（11/11） |
| p4 after waiver | 88.35% | **100.00%（1949/1949）** | 79.21%（4944/6242） | 86.94%（1597/1837） | 65.98%（56259/85270） | 97.98%（1017/1038） | 100.00%（11/11） |
| p5 raw | 88.65% | 98.05%（2012/2052） | 81.63%（5346/6549） | 86.73%（1667/1922） | 67.53%（59527/88150） | 97.98%（1017/1038） | 100.00%（11/11） |
| p5 after waiver | 89.21% | **100.00%（2012/2012）** | 81.67%（5346/6546） | 88.06%（1667/1893） | 67.53%（59527/88150） | 97.98%（1017/1038） | 100.00%（11/11） |

### 8.4 发布要求

发布前必须同时满足：1309 项完整覆盖率任务全部 PASS；覆盖率回归中的 SoC reference 和全部合并任务 PASS；`merge_all` 不使用 waiver 且 Total line、Total Module Definition line、全部功能组实例均为 100%；报告同时给出 SCORE、condition、branch、toggle、FSM、assertion 及其 module-definition 统计；每个 `merge_soc` 只使用合法参数排除记录且 line 为 100%；所有 manifest 的输入摘要与当前 RTL、程序、配置和运行程序一致。

## 9. 复现命令与结果位置

列出和运行单项 case：

```bash
make -f verif/Makefile list_case
make -f verif/Makefile run_case 3001
make -f verif/Makefile run_case p5/module/directed/axi2apb
```

运行完整功能回归、完整覆盖率回归和精简覆盖率回归：

```bash
make -f verif/Makefile run_regression REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
make -f verif/Makefile run_regression_cov REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
make -f verif/Makefile run_regression_cov_min REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
```

在输入摘要未变化时从失败或中断位置继续：

```bash
make -f verif/Makefile run_regression REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc) REGRESSION_RESUME=1
make -f verif/Makefile run_regression_cov REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc) REGRESSION_RESUME=1
make -f verif/Makefile run_regression_cov_min REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc) REGRESSION_RESUME=1
```

打开覆盖率结果：

```bash
make -f verif/Makefile merge-all-verdi
make -f verif/Makefile merge-p3-soc-raw-verdi
make -f verif/Makefile merge-p3-soc-verdi
make -f verif/Makefile merge-p4-soc-raw-verdi
make -f verif/Makefile merge-p4-soc-verdi
make -f verif/Makefile merge-p5-soc-raw-verdi
make -f verif/Makefile merge-p5-soc-verdi
```

当前已生成的精简 profile 结果使用以下 VDB、层次文件和排除文件查看；raw 命令不加载排除文件，after-waive 命令加载同一 profile 的全部代码指标排除文件。

```bash
MIN_ROOT=$PWD/build/verif/pipelines_cov_min
MIN_METRICS='line+fsm+cond+tgl+branch+assert+group'
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p3/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p3/coverage/module_system_min/verdi_soc.cm_hier"
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p3/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p3/coverage/module_system_min/verdi_soc.cm_hier" -elfilelist "$MIN_ROOT/p3/coverage/module_system_min/soc_line_waivers.elfilelist" -excl_propagation -excl_strict
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p4/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p4/coverage/module_system_min/verdi_soc.cm_hier"
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p4/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p4/coverage/module_system_min/verdi_soc.cm_hier" -elfilelist "$MIN_ROOT/p4/coverage/module_system_min/soc_line_waivers.elfilelist" -excl_propagation -excl_strict
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p5/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p5/coverage/module_system_min/verdi_soc.cm_hier"
$PWD/verif/scripts/run_verdi_cov.sh -cov -covdir "$MIN_ROOT/p5/coverage/module_system_min/module_system_union_rv32_single.vdb" -metric "$MIN_METRICS" -group ratio -hier "$MIN_ROOT/p5/coverage/module_system_min/verdi_soc.cm_hier" -elfilelist "$MIN_ROOT/p5/coverage/module_system_min/soc_line_waivers.elfilelist" -excl_propagation -excl_strict
```

每个完整 profile 的主要结果位于 `build/verif/pipelines/p{3,4,5}`。随机程序与 Spike 对照记录位于 `riscv_dv/regression`，程序结果位于 `programs`，访存参数结果位于 `coverage/memory_path_cases`，模块结果位于 `coverage/module_cases`，单 profile 合并结果位于 `coverage/module_system`。当前精简 profile 的产品 VDB 位于 `build/verif/pipelines_cov_min/p{3,4,5}/coverage/module_system_min/module_system_union_rv32_single.vdb`，raw dashboard 位于同目录的 `report/dashboard.txt`，after-waive dashboard 位于 `report_waived/dashboard.txt`，Verdi 层次文件位于 `verdi_soc.cm_hier`，全部代码指标排除文件位于 `soc_line_waivers.elfilelist`。跨 profile 正式结果位于 `build/verif/coverage/merge_all`，精简覆盖率结果位于 `build/verif/pipelines_cov_min/p{3,4,5}` 和 `build/verif/coverage/merge_all_min`。
