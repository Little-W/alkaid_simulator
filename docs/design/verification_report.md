# Alkaid CPU 验证报告

## 1. 验证目标、配置与证据

本报告定义 Alkaid CPU 当前设计的模块级、系统级、程序级和覆盖率验证环境、验证方法、用例清单与发布结果。每次运行的通过状态、VDB 输入、覆盖率分子与分母均由同次生成的 manifest、日志和 URG dashboard 提供依据。

验证环境支持三个独立 elaboration 的流水线 profile。每个 profile 使用单独的编译目录、仿真目录和 VDB，禁止跨 profile 复用 compile VDB 或 test VDB。

| Profile | 选择方式 | 设计重点 | 构建根目录 |
| --- | --- | --- | --- |
| p3 | PIPELINE_STAGES=3 | 三段路径、紧凑 decode/issue、stage-3 专用发射与写回处理 | build/verif/pipelines/p3 |
| p4 | PIPELINE_STAGES=4 | 四段 decode/issue、branch 与依赖相关的 dispatch/HDU 处理 | build/verif/pipelines/p4 |
| p5 | PIPELINE_STAGES=5 | 五段路径、LSU DTCM bypass lookahead、分离地址加法器和五段写回处理 | build/verif/pipelines/p5 |

Makefile 只接受 3、4、5 三个 PIPELINE_STAGES 值。默认 profile 为 p5。每个 profile 的系统回归均包含 42 类 riscv-dv 随机指令程序，每类运行两个固定种子，同时执行指令集定向程序、C 边界测试、汇编程序和排序编译组合；各 profile 的具体 case 选择由 `verif/tb_conf` 记录并写入本次 manifest。RTL 会针对 p3、p4、p5 及 RV32、RV64 功能集合分别编译，构建目录和覆盖率数据库互不共用。

回归编排、随机指令生成、GCC/binutils、Spike、Make 和结果检查在主机执行。随机指令生成程序位于 `verif/scripts/random_instruction_generator.py`，测试名称与指令数量位于 `verif/tb_conf/random_programs.json`；回归 manifest 记录生成程序、配置、公共运行代码和链接脚本的 SHA-256 摘要。VCS 从主机入口调用；simv 通过 verif/scripts/run_simv.sh 进入工具容器，URG 通过 verif/scripts/run_urg.sh 处理 VDB。

### 1.1 全自研 RTL 范围

正式 RTL 代码覆盖范围由合并脚本根据本次 VDB 动态生成，不使用仓库内固定的层级文件。自研范围位于 deps/hardware-level/src/alkaid/rtl，包含下列目录：

| 目录 | 纳入内容 |
| --- | --- |
| core | CPU 顶层、取指、译码、调度、执行、写回、CSR、CLINT、PLIC 与压缩指令逻辑 |
| subsys | AXI/APB 互连、缓存、计数器和总线辅助模块 |
| utils | RAM、FIFO、时钟门控、AXI 存储控制器和通用时序模块 |
| soc | alkaid_soc_top 及 SoC 组合逻辑 |
| perips | 自研的 perip_top.sv 与 jyd_perip_apb.sv |

以下 external peripheral IP 子目录不属于自研 RTL 代码覆盖范围：

    perips/apb_adv_timer
    perips/apb_gpio
    perips/apb_i2c
    perips/apb_spi_master
    perips/apb_uart

生成器读取 VDB 的 elaborated design 和 sourceinfo。层级文件以 `+tree` 保留 SoC 顶层实例，并以 `+module` 纳入每个已展开的自研模块；仅对实际展开的 external IP 实例写入 `-tree` 排除项。因此自研 RTL（包括 perip_top.sv）在 VDB 层级视图和 module-definition 报告中均可见。merge_all 还要求所有已检入的自研模块声明均出现在最终 raw union VDB；缺少声明时合并失败。

merge_all 生成下列文件：

    build/verif/coverage/merge_all/owned_soc.cm_hier
    build/verif/coverage/merge_all/owned_soc_hierarchy.json

每个 merge_soc profile 在其 coverage/module_system 目录生成同名文件。JSON 记录输入 VDB、SoC 顶层、纳入模块、external IP 实例以及未展开的自研声明。

### 1.2 辅助 elaboration 配置

产品 SoC 使用 RV32 默认配置。以下独立配置用于检验参数控制的 RTL；它们保留独立 VDB，并在适用时进入 multi VDB。

| 配置 | 主要内容 | 使用目的 |
| --- | --- | --- |
| EXU 全功能 | RV32、C、A、Zba、Zbb、Zbs、Zbc、非对齐访问、LSU hot cache、enhanced BPU/TAGE 接口 | 通过 exu 公开接口检查可选执行功能 |
| RV64 MUL 默认迭代 | XLEN=64 的乘法实现 | 检查 MUL、MULW、MULH、MULHSU、MULHU、暂停与复位 |
| RV64 MUL 分段 | XLEN=64 的分段乘法 elaboration | 检查部分积、行累加和结果选择 |
| RV32 MUL 面积恢复 | AREA_OPT 参数路径 | 检查上电恢复和迭代乘法 |
| RV32 MUL 单周期 | SINGLE_CYCLE_RV32 参数路径 | 检查结果选择和无效操作保护 |
| RV64 RVC | rvc_decompressor 的 RV32/RV64 参数实例 | 检查压缩指令全部编码空间 |
| EXU 性能探测 | exu_mul_perf_probe 与 exu_lsu_perf_probe | 检查计数器、响应延迟与 FIFO 事件 |

### 1.3 验证环境设计

验证环境采用“精简 Make 入口、声明式 case 配置、Python 编排、模块定向仿真、整核程序仿真、参考模型比较、VDB 合并与自动门禁”的结构。`verif/Makefile` 仅负责稳定的用户命令，`verif/tb_conf/*.json` 保存每个独立 case 的名称、支持 profile、工具和检查参数，`verif/tb_conf/filelists/*.f` 保存 RTL 与验证平台源码清单，`verif/scripts/verif_case_manager.py` 完成选择、参数校验、并行调度、日志归档、状态打印和进度统计，`verif/scripts/rtl_case_runner.py`、`verif/scripts/system_case_runner.py` 与 `verif/scripts/verif_regression.py` 直接执行配置并生成结果清单。

| 层次 | 主要组成 | 输入 | 自动检查 | 主要产物 |
| --- | --- | --- | --- | --- |
| 模块单元 | SystemVerilog 自检 testbench、参数化 elaboration | 端口事务、状态序列、协议等待、异常注入、参数组合 | 自检计数、断言、目标模块 line 报告 | compile VDB、test VDB、run.log、URG report |
| 整核系统 | `alkaid_system_tb_top`、SoC 内存与 MMIO 模型、直接信号观察器 | ELF 分段镜像、tohost 地址、流水线 profile、检查类别 | tohost、断言、PC 活性、指令族活动、架构签名 | 系统日志、功能覆盖、系统 VDB、manifest |
| 裸机程序 | 公共启动代码、程序内检查、排序/C 边界/汇编程序、GCC profile | C 或汇编源、编译参数、固定 seed、链接脚本 | 程序完成状态、检查计数、保护字、Spike/RTL 签名 | ELF、反汇编、Spike 日志、RTL 日志、VDB、program manifest |
| 随机指令参考模型对照 | 仓库内 riscv-dv 测试清单、Python 随机指令生成程序、GCC、Spike、RTL 系统仿真 | 测试名、seed、iteration、ISA | 八个架构签名字逐项比较、tohost、系统自检 | 生成汇编、ELF、对照报告、独立 VDB |
| 覆盖率 | VCS、URG、动态自研 RTL hierarchy、waiver 审计器 | p3/p4/p5 与模块/系统/程序 VDB | 输入完整性、源码摘要、层级范围、line、module-definition line、功能组 | profile VDB、merge_soc、merge_all、dashboard、审计 JSON |

当前环境全部采用普通 SystemVerilog 自检 testbench。整核测试平台直接观察提交、发射、执行单元活动和 tohost，程序镜像、SoC 存储模型与总线响应由 `tb_top` 提供；模块回归的 34 项正式 case 均使用独立自检 testbench，以便精确控制协议等待、错误响应、复位恢复和参数组合。随机汇编由 Python 生成程序直接产生，不需要额外的验证类库。

整核测试平台不替代软件结果计算，而是从提交接口观察已接受指令、提交编号、GPR 写回、各执行单元活动和 tohost。`retire_cg` 采样 opcode、合法 funct3、funct7、目的寄存器区间和写回属性，`stage_cg` 采样 IF、dispatch、ALU、MUL、DIV、LSU 活动及前端组合，`pipeline_cg` 记录 p3/p4/p5 elaboration。聚焦测试在通用整核检查之外分别要求 IFU 退休、IDU 指令族、dispatch 写回流量、ALU、MUL/DIV、LSU load/store、CSR 和 WBU 活动。

### 1.4 验证思想与方法

验证采用五层互补方法。第一层在模块公开端口上检查协议、状态和参数功能，便于准确定位 RTL 失效；第二层在完整 SoC 中运行确定性软件，确认模块组合后的架构行为；第三层用随机生成程序扩大指令、相关性和控制流组合；第四层对同一 ELF 分别执行 Spike 与 RTL，并以架构状态比较消除仅靠结束标志可能漏掉的数据错误；第五层以原始 VDB 合并检查未命中代码和功能 bin，并把缺口转化为新的定向激励。任何已启用功能的缺失覆盖都必须通过测试补齐，不能由 waiver 隐藏。

不同测试类型采用不同且互补的检查机制：协议类 testbench 对每次握手和返回数据即时检查；裸机程序维护失败数、完成数和确定性签名；整核测试平台检查 tohost 与执行活动；参考模型对照流程检查 Spike/RTL 架构状态；覆盖率脚本审核 VDB 来源、源码摘要、profile 归属和覆盖率分子/分母。一个 case 只有在其全部适用检查均通过后才写入 PASS manifest。

### 1.5 随机指令与 Spike 对照设计

随机指令生成程序读取仓库内 `verif/riscv_dv/generator` 的测试清单，并按 `verif/tb_conf/random_programs.json` 为当前设计已实现的 RV32 与 RV64 指令集生成程序。配置包含 21 类 RV32 程序和 21 类 RV64 程序，覆盖 I、M、A、C、Zicsr、Zifencei、Zba、Zbb、Zbs、Zbc，以及算术、混合指令、跳转、循环、随机跨子程序跳转、load/store 压力、无 FENCE、非法指令、EBREAK、CSR、非压缩指令、HINT、原子访存、位操作、FENCE、无效 CSR、非自然对齐访问、单核、机器模式和完整中断。seed 与 iteration 决定可复现的具体程序；默认每类使用两个固定种子，因此每个 profile 执行 84 个程序。

随机指令参考模型对照测试根据 JSON 配置和 seed 生成汇编，使用 `deps/software-level/bin/gcc_open` 中的 GCC 与 binutils 生成 ELF，再以同一 ELF 分别执行 Spike 与 p3、p4 或 p5 整核 RTL。脚本从 ELF 符号表取得八个架构签名字和 tohost 地址，分别采集 Spike 与 RTL 对这些地址的写入结果并逐字比较。通过条件为 8/8 签名字一致、RTL 写入成功 tohost、整核测试平台输出 `SYSTEM_CHECK_PASS`，并且仿真未触发程序计数器停滞或超时。非法指令、EBREAK、无效 CSR 和非自然对齐访问程序还检查异常处理后的继续执行结果，不能以发生异常本身作为通过条件。

浮点、监管者模式、物理内存保护、调试接口和多核测试不属于当前 RTL 已实现功能，因此不进入发布回归。单核与机器模式项目保留在随机程序集合中；不支持的 riscv-dv 项目不会被错误计入通过数。

定向裸机程序同样使用八个固定签名字。`program_regress.py` 从 ELF 符号表取得结果区、签名字和 tohost 地址，执行 Spike 时仅保留完成区相关的内存写事件，执行 RTL 时在相同地址范围采集 `MEM_WRITE_DBG`，随后逐字比较 8/8 结果。该流程同时要求程序内部失败数为零和 tohost 成功，因此 Spike 结果、程序内部预期与 RTL 运行状态三者必须一致。

## 2. Feature list

Feature list 将 RTL 功能、配置条件和主要验证来源关联起来。系统程序的正确性由程序内检查、tohost、整核测试平台状态和 Spike/RTL 架构签名比较共同确认。

| Feature ID | RTL 范围 | 功能内容 | 主要验证来源 |
| --- | --- | --- | --- |
| F-PIPE-01 | core_top、idu、dispatch、hdu、wbu | p3/p4/p5 的参数化流水级、发射、暂停、回滚与写回选择 | pipeline-module-coverage、pipeline-system-coverage、profile VDB |
| F-CORE-01 | core_top、ctrl | 指令与数据 AXI 主接口、取指至写回的数据流、控制转移与依赖暂停 | riscv-dv 随机指令程序、Spike 对照、整核程序测试 |
| F-IFU-01 | ifu、ifu_ifetch、ifu_axi_master、ifu_pipe | 程序计数器推进、控制转移修正、暂停、高级可扩展接口读请求与响应队列 | ifu_axi_master、ifu_enhanced_recovery 定向用例 |
| F-IFU-02 | ifu_c_stream、rvc_decompressor | C 指令流、半字对齐、RV32/RV64 解压缩选择 | RVC 编码枚举、ifu_c_stream 定向用例 |
| F-BPU-01 | sbpu、enhanced_bpu | BHT、loop、相关预测、JALR target、RAS、BTB、gshare、TAGE 和恢复接口 | sbpu、enhanced_bpu、ifu_enhanced_recovery 定向用例 |
| F-IDU-01 | idu、idu_decode、idu_id_pipe、inst_reserve_stack | opcode、immediate、寄存器读写使能、指令保留和 flush | 指令集定向程序、算术与分支程序 |
| F-DSP-01 | dispatch、dispatch_logic、dispatch_pipe、agu | 执行单元选择、源操作数、地址、提交编号、等待项与数据紧耦合存储旁路 | dispatch、dispatch_pipe 与 dispatch_hot_cache 定向用例 |
| F-HDU-01 | hdu、hot_cache_pending_match | 先读后写相关、先写后写相关、提交编号占用记录、资源释放、状态撤销、保持的源操作数与热缓存等待状态 | hdu 与 dispatch 定向用例、随机指令参考模型对照测试 |
| F-EXU-01 | exu、exu_alu、exu_bru、exu_bypass_bank | 执行单元顶层请求接收、算术逻辑运算、分支运算、旁路、暂停、异常与控制转移修正输出 | exu_feature_tb、alu/branch 系统测试 |
| F-ALU-01 | exu_alu、exu_alu_bitcount32 | RV32I 算术、逻辑、移位、比较、LUI/AUIPC、Zba/Zbb/Zbs/Zbc 选择 | EXU 全功能用例、算术程序 |
| F-BRU-01 | exu_bru | 条件分支、JAL/JALR、目标地址、预测恢复、FENCE 与对齐异常 | EXU 全功能用例、branch_jump 程序 |
| F-MUL-01 | exu_mul、mul | RV32M 与 RV64 乘法、低位/高位结果、迭代、分段、面积和单周期参数路径 | EXU 用例、独立 MUL 配置用例、算术程序 |
| F-DIV-01 | exu_div、div | DIV、DIVU、REM、REMU、除零、特殊溢出和完成编号 | EXU 用例、算术程序 |
| F-LSU-01 | exu_lsu | byte/halfword/word 访问、符号扩展、AXI 请求、队列、反压、LR/SC、AMO、非对齐与 hot cache | EXU 全功能、LSU 恢复、load_store 程序 |
| F-CSR-01 | exu_csr_unit、csr、clint、clint_swi | machine CSR 读改写、计数器、异常、中断、MRET 与 CLINT MMIO | csr_edges、clint_mmio 与 CSR 定向程序 |
| F-WBU-01 | wbu、reg_wb_fifo、gpr | 写回优先级、FIFO、WAW 过滤、x0 抑制、GPR 读写与旁路 | reg_wb_fifo、GPR 定向用例与汇编程序 |
| F-PLIC-01 | plic_priority_arbiter、plic、plic_top | 优先级选择、非二次幂 source 数、寄存器与 AXI-Lite 访问 | PLIC 单元用例、plic_mmio 定向用例 |
| F-SOC-01 | alkaid_soc_top、perip_top、jyd_perip_apb | SoC 顶层组合、APB 外设接入与 CPU/外设接口 | SoC reference VDB、jyd_perip 与 plic_mmio 定向用例 |
| F-SUBSYS-01 | axi2apb、axi_interconnect、axi_lite_*、bus_trans_cnt | AXI/APB 转接、交叉互连、读写缓存、重叠请求与总线事务计数 | AXI、缓存和 interconnect 定向用例 |
| F-UTIL-01 | gnrl_*、pdram_axi_controller、simple_axi_ram、e203_clkgate | RAM、FIFO、DFF、伪双端口存储、外部 RAM 控制器和时钟门控 | owned_leaf、gnrl_ram_axi、pdram_axi、simple_axi_ram 定向用例 |

## 3. Test case list

### 3.1 模块级与参数化用例

| Case ID | DUT 或配置 | 检查内容 |
| --- | --- | --- |
| TC-EXU-FEATURE | exu 全功能 elaboration | ALU、BRU、MUL、DIV、LSU、CSR、旁路、异常、可选 ISA 与可选 LSU 功能；只通过 exu 公开接口驱动和检查 |
| TC-EXU-LSU-STATE-RECOVERY | exu 全功能 elaboration | 首个时钟前不施加复位，随后执行正常复位和 EXU 测试，检查 LSU 状态恢复 |
| TC-MUL-RV64-ITER | XLEN=64 默认迭代 | MUL、MULW、MULH、MULHSU、MULHU、写回暂停、复位和无效操作 |
| TC-MUL-RV64-SEGMENTED | XLEN=64 分段 | 部分积、行累加、结果选择、写回暂停和复位 |
| TC-MUL-RV32-AREA | AREA_OPT 参数路径 | 初始状态恢复与 RV32 乘法 |
| TC-MUL-RV32-SINGLE | SINGLE_CYCLE_RV32 参数路径 | 乘法结果选择和无效操作保护 |
| TC-RVC-ENUM | rvc_decompressor 的 RV32/RV64 实例 | 全部 16-bit 压缩编码、合法性、参数相关输出和无 X 输出 |
| TC-PERF-PROBE | exu_mul_perf_probe、exu_lsu_perf_probe | MUL 请求/接收/写回计数、LSU 延迟、FIFO、store 阻塞和溢出计数 |
| TC-UNIT-GPR | gpr | 双读口、写后读、x0 写保护 |
| TC-UNIT-PLIC-ARBITER | plic_priority_arbiter | 空请求、winner、同优先级、随机事务与非二次幂 source 参数 |

### 3.2 独立 RTL 覆盖率用例

每个下列目标使用自己的 testbench、日志、compile VDB、test VDB 与 URG 报告。每个 profile/case 组合由 `list_case` 分配数字 ID 和唯一名称，并通过 `make -f verif/Makefile run_case <ID|名称>` 运行；单项 RTL 验证不提供独立的公开 Make 目标。

| 用例组 | 目标 |
| --- | --- |
| 写回、取指与调度 | reg_wb_fifo、ifu_axi_master、dispatch_pipe、dispatch、dispatch_hot_cache、hdu |
| 预测与取指恢复 | sbpu、enhanced_bpu、ifu_c_stream、ifu_enhanced_recovery、recovery_interface |
| AXI 与缓存子系统 | axi2apb、axi_buffer_cache、axi_buffer_cache_overlap、axi_interconnect、axi_interconnect_p2 |
| 中断、PLIC 与外设 | clint_mmio、plic_mmio、jyd_perip |
| 存储与通用 RTL | gnrl_ram_axi、owned_leaf、pdram_axi、simple_axi_ram |

### 3.3 系统级 riscv-dv 随机指令程序

系统级 riscv-dv 程序属于随机指令参考模型对照测试。生成器源码直接保存在当前仓库的 `verif/riscv_dv/generator`，`random_programs.json` 中的每个 `riscv_dv_test` 字段必须存在于仓库内 riscv-dv 测试清单。系统回归调用以下 42 类程序，每类默认使用两个固定种子；每个 profile 的完整集合为 84 个程序，p3、p4、p5 合计 252 次设计执行。具体项目、种子、架构、ELF、日志、对照报告和 VDB 均写入该次 manifest。

| Case ID 组 | 字长 | riscv-dv 主要项目 | 已实现指令扩展与检查重点 |
| --- | --- | --- | --- |
| TC-DV-RV32-BASE | RV32 | arithmetic_basic、rand_instr、jump_stress、loop、rand_jump、memory_stress、no_fence、illegal_instr、ebreak、csr | RV32I、RV32M、Zicsr、Zifencei、算术、控制转移、load/store、异常与机器模式控制寄存器 |
| TC-DV-RV32-FULL | RV32 | non_compressed、hint、compressed、amo、bitmanip、fence、invalid_csr、unaligned_load_store、single_hart、machine_mode、full_interrupt | RV32A、RV32C、Zba、Zbb、Zbs、Zbc、FENCE、FENCE.I、异常访问、单核、机器模式与机器软件中断 |
| TC-DV-RV64-BASE | RV64 | arithmetic_basic、rand_instr、jump_stress、loop、rand_jump、load_store、no_fence、illegal_instr、ebreak、csr | RV64I、RV64M、Zicsr、算术字操作、控制转移、宽数据 load/store、异常与机器模式控制寄存器 |
| TC-DV-RV64-FULL | RV64 | non_compressed、hint、compressed、amo、bitmanip、fence、invalid_csr、unaligned_load_store、single_hart、machine_mode、full_interrupt | RV64A、RV64C、Zba、Zbb、Zbs、Zbc、Zifencei、异常访问、单核、机器模式与机器软件中断 |

系统程序的检查条件如下：

- 程序写入成功 tohost；
- 整核测试平台输出 `SYSTEM_CHECK_PASS`，且断言没有失败；
- 不触发 PC stuck 检查；
- RTL 的八个架构签名字与 Spike 对应结果逐字一致；
- 运行目录、ELF、Spike 对照报告、RTL 日志和 VDB 写入 profile 独立目录。

### 3.4 指令程序、随机指令参考模型对照与编译组合

| Case ID | 命令或程序 | 检查内容 |
| --- | --- | --- |
| TC-PROG-ISA | program-isa | RV32I、RV32M、RV32A、RV32C、RV64I、RV64M、RV64A、RV64C、Zicsr、Zifencei、Zba、Zbb、Zbs 和 Zbc 的定向程序检查 |
| TC-PROG-RISCV-DV | riscv-dv-system-coverage | 42 类随机指令程序，每类两个固定种子；每轮保留独立目录，并对照 Spike 检查八个架构签名字 |
| TC-PROG-SORT | program-sort-matrix | bubble、heap、insertion、merge、quick、radix、selection、shell 八种排序；9 种生成数据模式和 10 个长度，再加固定 100 元素样本；每个算法、每个编译 profile 共 91 个内部检查组合 |
| TC-PROG-LIMIT | program-limit、program-boundary-matrix | 22 个 C 边界程序使用固定 O2 配置执行；其中 21 个程序进一步使用八种编译配置执行，共 168 个程序与编译配置组合 |
| TC-PROG-ASM | program-asm | 30 个自检汇编程序；覆盖立即数、地址、相关性、旁路、CSR、FENCE、子字节访问、M 扩展与 B 扩展 |
| TC-PROG-MATRIX | program-compiler-matrix、program-boundary-matrix | O0、O1、O2、O3、Os、Og、O2_noinline、O3_app_unroll 八种编译配置；排序形成 64 个算法与配置组合，C 边界测试形成 168 个程序与编译配置组合 |

排序长度为 0、1、2、3、31、32、33、99、100、101，最大长度为 101。每个排序 case 检查参考排序结果、排序性、多重集合和 guard word。program_regress.py 仅保留结果区和签名字范围内的 MEM_WRITE_DBG，以控制日志大小；排序输入不会因日志处理而缩短。

裸机程序在启动时清零 .bss，执行 main 后写入程序检查结果、八个 program_signature 字和 tohost。program_regress.py 从 ELF 取得符号地址，检查结果写入并调用 Spike/RTL 签名比较。

merge_all 要求指令集定向程序、42 类 riscv-dv 随机指令程序的两个固定种子、22 个固定 O2 配置的 C 边界程序、30 个汇编程序以及全部八个编译配置的排序清单均存在。合并前检查测试集合名称、编译选项、源程序清单、通过状态和覆盖率数据库列表；缩小后的开发组合不能作为 merge_all 输入。21 个 C 边界程序的八编译配置矩阵由 program-boundary-matrix 单独完成并保存 168 项结果，不与 merge_all 的固定程序输入清单混用。

#### 3.4.1 C 边界测试

固定 O2 集合包含 22 个 C 边界程序，用于检查当前设计在算术极值、控制转移、数据相关、CSR、异常、访存和流水控制条件下的行为。每个程序使用公共启动代码和完成协议，编译后同时运行 Spike 与 RTL；程序内失败计数必须为零，8 个 signature word 必须一致。

| 类别 | 程序 |
| --- | --- |
| 算术与执行 | `alu_edges`、`early_alu_edges`、`muldiv_edges` |
| 分支与预测 | `branch_predictor_pressure` |
| 完成事件与相关性 | `completion_broadcast_edges`、`completion_concurrency_edges`、`hazard_edges`、`producer_token_edges`、`hot_token_edges`、`lsu_queue_token_edges` |
| 流水控制 | `pipeline_edges`、`pipeline_drain_edges`、`writeback_pressure` |
| CSR 与异常 | `csr_counter_edges`、`csr_trap_edges`、`ebreak_trap_edges`、`exception_stress` |
| 访存与 trap 组合 | `memory_edges`、`mmio_dtcm_order_edges`、`trap_lsu_token_edges`、`trap_pipeline_edges` |
| 覆盖补充 | `coverage_closure_edges` |

`bitmanip_pressure` 只在 B 扩展配置下启用，不计入默认 22 项。当前设计还保留 `alu_branch_edges`、`dependency_memory_edges`、`csr_edges`、`x0_load_commit_id` 等补充程序，用于更细的架构结果和深流水完成编号检查；这些程序的结果单独进入 manifest，不替代默认集合。

C 边界测试编译组合从上述 22 项中选取 21 个架构程序，不包含只用于 O2 代码覆盖补充的 `coverage_closure_edges`。每个源程序分别使用 `O0`、`O1`、`O2`、`O3`、`Os`、`Og`、`O2_noinline` 和 `O3_app_unroll` 编译并执行，形成 168 个独立组合；每项都检查程序自检结果、tohost 状态以及 Spike 与被测设计的八个签名字。固定 O2 集合用于完整执行 22 个程序，八编译配置集合用于检查编译选项改变后的指令序列，两者均属于 C 边界测试。

#### 3.4.2 自检汇编用例

30 个汇编程序使用统一的测试宏、完成状态和 Spike 对照。基础 RV32IM、Zifencei 与 B 扩展源按各自 ISA 组独立编译，防止未启用扩展被错误加入默认配置。

| 类别 | 程序 |
| --- | --- |
| 数据、立即数与地址 | `sw_data_boundary`、`sw_immediate_boundary`、`sw_address_boundary`、`sw_immediate_matrix`、`sw_endian_readback`、`sw_address_alias`、`sw_subword_readback_matrix` |
| 相关性与旁路 | `sw_dependency_boundary`、`sw_producer_window`、`sw_load_interlock`、`sw_load_bypass_operands`、`sw_forwarding_alu`、`sw_forwarding_alu_extended`、`sw_forwarding_load`、`sw_forwarding_mul_div`、`sw_forwarding_csr` |
| 控制与密集序列 | `sw_stress`、`sw_register_matrix`、`sw_control_sequence`、`sw_dense_stress`、`sw_self_modify_exec`、`sw_unsigned_branch_jalr`、`sw_jalr_lui_bypass` |
| FENCE 与执行次序 | `sw_fence_stall`、`sw_fence_div_repro`、`sw_div_fence_independent` |
| M/B 扩展 | `sw_mul_div_edge_results`、`sw_forwarding_bitmanip`、`sw_bitmanip_address_data`、`sw_bitmanip_immediate` |

非对齐访问专用汇编程序由支持该功能的配置单独运行，不计入默认 30 项；`sw_dual_issue` 由多发射配置单独运行，也不计入本报告的默认单发射集合。

#### 3.4.3 排序编译组合

排序集合由 bubble、heap、insertion、merge、quick、radix、selection、shell 八种算法组成，每种算法分别用 O0、O1、O2、O3、Os、Og、O2_noinline、O3_app_unroll 编译，形成 64 个算法/编译 profile 组合。编译检查要求 ELF、反汇编和 manifest 完整；执行检查使用长度 0、1、2、3、31、32、33、99、100、101，输入包括升序、降序、全相等、周期重复、极值分布和固定 seed 数据，并额外运行固定 100 元素样本。每次执行同时检查参考结果、非降序、多重集合保持和两侧 guard word。

### 3.5 独立 case 调度

`verif/Makefile` 只提供单项调度、批量回归、覆盖率合并和 Verdi 的公开命令。独立验证 case 由 `verif/tb_conf/*.json` 中的声明式记录定义，每条记录给出逻辑名称、类别、支持的 pipeline profile、工具参数和检查参数；每项直接 RTL case 从 `verif/tb_conf/filelists/*.f` 读取源码清单。`verif/scripts/verif_case_manager.py` 将逻辑记录展开为具体 profile/case，分配数字 ID，负责选择校验、并行执行、日志归档、通过/失败状态和进度显示，并通过参数数组调用 Python case 运行器。

查看全部可运行 case：

    make -f verif/Makefile list_case

运行一个或多个 case：

    make -f verif/Makefile run_case 5001
    make -f verif/Makefile run_case 3001 5001
    make -f verif/Makefile run_case p5/module/directed/axi2apb

`list_case` 仅显示数字 ID 和带 profile 的唯一名称，profile 信息已经包含在两者中。`run_case` 后可直接追加一个或多个 ID 或名称，多个 case 并行执行；逻辑名称未指定 profile 时默认选择 p5，若该 case 不支持 p5，则选择首个可用 profile。每个 profile/case 组合拥有独立的编译目录、运行目录、VDB 和日志；默认构建目录位于 `build/verif/cases/p<profile>`，日志位于 `build/verif/case_manager/logs/p<profile>`。这些独立产物用于定向诊断，不属于 merge_soc 或 merge_all 的输入。默认终端显示 case 的 PASS、FAIL 和实时进度条。

## 4. 覆盖率、合并与 waiver 规则

### 4.1 代码与功能覆盖设置

VCS 编译和仿真启用下列代码覆盖 metric：

    -cm line+cond+branch+fsm+tgl+assert
    -cm_instr strict_check

Verilator 的 coverage.dat 仅由 verilator_coverage 处理，Synopsys VDB 仅由 URG 处理；两类原始数据库和它们的百分比不合并。

整核 SystemVerilog 测试平台的功能覆盖由以下 covergroup 组成：

| Covergroup | 采样内容 |
| --- | --- |
| retire_cg | 已接受指令的 opcode、功能字段、目的寄存器与写回属性 |
| stage_cg | 前端、dispatch、ALU、MUL、DIV 与 LSU 活动 |
| pipeline_cg | p3、p4、p5 profile 选择 |

单 profile 的功能组检查可忽略只用于 profile 标识的 pipeline_cg；跨 profile 的 merge_all 保留并检查全部 profile bin。function/group 指 SystemVerilog covergroup 覆盖，不是对 Verilog function 的单独排除。

### 4.2 merge_all

merge_all 是跨 profile 的 raw 覆盖率对象。它读取 p3、p4、p5 的 module_system_multi.vdb，并通过 URG code_union 合并模块、系统、参数配置和程序 VDB。正式 RTL line 检查使用动态生成的 owned_soc.cm_hier，并读取 Total Module Definition Coverage Summary；功能组检查读取 Total Groups Coverage Summary。

merge_all 的规则如下：

- 不加载 .el、.elfilelist、-excl_propagation 或 -excl_strict；
- 不使用 waiver，也不删除 raw bin；
- 所有不同配置的功能和代码均必须由验证 case 命中；
- 未命中的功能组或不属于功能 feature 的 RTL line 都必须增加或调整 coverage test case；
- line 和全部 function/group 的正式要求均为 100%；
- build/verif/coverage/merge_all/manifest.json、owned_soc_hierarchy.json 和 dashboard 是本次合并的唯一结果来源。

merge_all 还生成 raw_multi_soc_waiver_audit.json。该文件逐项记录产品参数关闭源码行在 raw multi VDB 中的命中情况；它不加载 exclusion 文件，也不改变 raw 覆盖率统计。

发布验证记录要求动态 owned hierarchy 下的 Total line、Total Module Definition line 与全部功能 group 实例均为 100%。具体输入、分子和分母以同次 manifest 与 dashboard 为准。

未筛选的 dashboard 总 line 可能包含 testbench 或非 RTL 实例，不能替代 owned_soc.cm_hier 范围内的 module-definition line。

### 4.3 批量回归输出与并行调度

`pipeline-coverage` 由 Python 协调程序并行调度 p3、p4、p5 的模块级、系统级和 SoC 参考采集；采集完成后按顺序执行产品视图和 raw multi 合并。启动时 `pipeline_task_plan.py` 生成 `build/verif/pipeline-coverage-task-plan.json`，其中逐项列出模块仿真、系统程序、程序源文件、SoC 参考和合并任务。进度条的分母取该计划的实际叶任务数，不按顶层 Make 目标数量计算；当前默认计划包含 757 项。

`PARALLEL_JOBS` 控制 Python 协调程序允许同时运行的独立任务数量。每个 profile 使用独立构建根，直接 RTL case 使用独立编译目录，系统程序使用不同运行名称和 VDB 目录。VCS 使用 `+vcs+lic+wait` 等待许可证，协调程序识别许可证暂不可用的错误后可按 `VCS_LICENSE_RETRIES` 重新执行。默认终端只显示计划任务的 `PASS`、`FAIL` 和错误摘要，完整输出写入 `build/verif/pipeline-coverage.log`，底部持续显示已完成、通过、失败和运行中的任务数。`PIPELINE_VERBOSE=1` 可同时显示完整输出，`PIPELINE_LOG` 可指定日志文件。

### 4.4 merge_soc 与 waiver

merge_soc 为 p3、p4、p5 分别生成产品 SoC 视图。每个 profile 使用其 alkaid_soc_top reference VDB 和兼容的模块 VDB，并保存 raw report、waived report、owned_soc.cm_hier、owned_soc_hierarchy.json、waiver 审计和 manifest。

waiver 只允许用于该 profile 参数明确关闭的功能。它不适用于可由产品软件到达的功能、失败的测试、缺失 VDB、整模块、整文件、covergroup 或 function/group。merge_soc 的 waived 结果不改变 merge_all 的 raw 结果。

对于同一源码行，生成器分别处理 line、condition、branch、FSM、toggle、 assert 六类对象：

- 对存在同源码行对象的每种 metric 生成独立 .el；
- 所有实际生成的 .el 写入 soc_line_waivers.elfilelist；SoC waived 报告和 Verdi waived view 使用该文件列表，而非单个 .el；
- URG waived 报告使用 -elfilelist、-excl_propagation 和 -excl_strict；
- -excl_propagation 只将 line exclusion 传递给 condition 与 branch；
- FSM、toggle、assert 只有在存在各自 .el 时才排除对象；
- 没有同源码行对象的 metric 在 soc_line_waivers.json 的 metric_elfiles 中记录 no_matching_objects，且不创建空 .el；
- group/function 不在 waiver 文件中，也不会因 waiver 改变。

每个 waiver 目标必须记录源码行、参数关闭原因、补充 case 和可用配置中的执行记录。生成器从本次 raw report 与 non_dead_line_manifest.json 中的补充执行记录审核这些信息。该要求防止 waiver 被用于掩盖缺失验证。

module-system-waiver-refresh 复用已有的 module_system_union_rv32_single.vdb 和 non_dead_line_manifest.json，重建 raw report、waiver 审计、各 metric .el、elfilelist 和 waived report。该目标不运行仿真，也不重新执行 VDB 合并；其 raw line 检查门槛为零，仅用于重建这些产物。merge_all 的正式要求不受影响。

## 5. Verdi 覆盖率打开方式

所有 Verdi 覆盖率目标载入 line、condition、branch、FSM、toggle、assert 和 group metric，并使用 group ratio。run_verdi_cov.sh 在缺少配置文件时创建 build/verif/verdi_cov/vdCov.conf；调用方未传入 -guiConf 时，脚本自动使用该文件。

打开跨 profile raw union：

    make -f verif/Makefile merge-all-verdi

该目标打开 build/verif/coverage/merge_all/pipeline_matrix.vdb，载入该次合并生成的 build/verif/coverage/merge_all/owned_soc.cm_hier，不载入 waiver。

打开 p4 的 SoC waived view：

    make -f verif/Makefile merge-soc-verdi \
      PIPELINE_STAGES=4 \
      VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

打开 p4 的 SoC raw view：

    make -f verif/Makefile merge-soc-raw-verdi \
      PIPELINE_STAGES=4 \
      VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

SoC 直接命令示例。将 p5 替换为目标 profile：

    verif/scripts/run_verdi_cov.sh -cov \
      -covdir "$PWD/build/verif/pipelines/p5/coverage/module_system/module_system_union_rv32_single.vdb" \
      -metric line -metric cond -metric branch -metric fsm -metric tgl \
      -metric assert -metric group -group ratio \
      -guiConf "$PWD/build/verif/verdi_cov/vdCov.conf" \
      -hier "$PWD/build/verif/pipelines/p5/coverage/module_system/owned_soc.cm_hier" \
      -elfilelist "$PWD/build/verif/pipelines/p5/coverage/module_system/soc_line_waivers.elfilelist" \
      -excl_propagation \
      -excl_strict

启动记录 build/verif/verdi_cov/vdCovLog/vdCov.cmd 应包含全部 metric 和 group ratio 选项。查看结果时应同时检查 Total Coverage Summary、Total Module Definition Coverage Summary、相应 manifest 和 owned_soc_hierarchy.json。

## 6. 验证结果总结

### 6.1 程序与组合测试结果

下表只记录当前源码与当前 RTL 的实际执行结果。构建与 Spike 列统计唯一程序或编译组合；当前 RTL 列统计 p3、p4、p5 三种配置的实际执行次数。随机指令集合包含 42 类程序和每类两个固定种子，84 个程序均由 `deps/software-level/bin/gcc_open` 编译，分别在 Spike 和当前 p3、p4、p5 Verilator 整核模型上执行，并完成八个架构签名字逐字对照。VCS/VDB 采集使用相同的 84 个程序清单，覆盖率结果仍以第 6.3 节规定的最终合并数据库为准。

| 测试集合 | 构建与 Spike | 当前 RTL 执行 | 当前状态 |
| --- | --- | --- | --- |
| riscv-dv 随机指令程序 | 84/84 通过 | 252/252 通过 | RV32 与 RV64 各 21 类程序分别运行两个固定种子，在 p3、p4、p5 均完成 8/8 架构签名字对照 |
| 排序编译组合 | 64/64 通过 | 2/192 通过 | 完整 RTL 执行尚未完成；已完成 p3、p5 的 O0 selection_sort，不能据此发布 64 项 RTL 通过结论 |
| C 边界测试（固定 O2 配置） | 22/22 通过 | 66/66 通过 | 22 项在 p3、p4、p5 均完成程序内检查和成功 tohost 写入 |
| C 边界测试（八种编译配置） | 168/168 通过 | 504/504 通过 | 21 项程序、八种编译配置和三种流水线配置全部完成 |
| 自检汇编测试 | 30/30 通过 | 90/90 通过 | 30 项在 p3、p4、p5 均完成；三项 B 扩展程序使用独立功能配置 |

本次 84 个随机程序的汇总文件为 `build/verif/riscv_dv_full_verilator_v2/summary.json`；Spike 日志、三个 profile 的 RTL 日志和逐项签名对照报告分别保存在同目录的 `spike`、`rtl` 和 `diff` 子目录。该结果确认当前 RTL 的程序功能，但不代替 Synopsys 覆盖率数据库。非自然对齐访问程序分别接受硬件正确完成访问或按当前配置进入异常处理程序；程序会检查所选方式的结果并在最终比较前统一可选行为的计数值。

### 6.2 功能验证覆盖矩阵

下表按当前设计支持的字长、指令集扩展和处理器功能汇总各类验证手段的检查深度。“完整检查”表示该手段覆盖该行列出的全部已实现操作并执行自动检查；“定向检查”表示该手段检查其中明确列出的操作；“随机检查”表示随机程序在多个指令和状态组合中执行该功能并对照八个架构签名字；“结果检查”表示该手段通过寄存器或存储器结果确认功能行为；“间接观察”表示该功能会在运行中被采样，但不是该手段的主要测试目标；“不适用”表示该手段不承担该功能的检查任务。设计未实现的浮点、向量、监管者模式、物理内存保护、调试和多核功能不列入验证对象。

| 功能对象 | 指令集定向程序 | Spike 对照 | riscv-dv 随机指令程序 | 模块定向测试 | C/汇编程序 | 代码与功能覆盖 |
| --- | --- | --- | --- | --- | --- | --- |
| RV32I | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| RV32M | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| RV32A | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32C | 完整检查 | 完整检查 | 随机检查 | 完整检查：全部 16 位编码 | 定向检查 | 待最终 VDB |
| RV32 Zba | 定向检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32 Zbb | 定向检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32 Zbs | 定向检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32 Zbc | 定向检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32 Zicsr | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| RV32 Zifencei | 定向检查 | 完整检查 | 随机检查 | 定向检查 | 定向检查 | 待最终 VDB |
| RV64I | 完整检查 | 完整检查 | 随机检查 | 定向检查 | 定向检查 | 待最终 VDB |
| RV64M | 完整检查 | 完整检查 | 随机检查 | 完整检查：MUL、MULW、MULH、MULHSU、MULHU | 定向检查 | 待最终 VDB |
| RV64A | 完整检查 | 完整检查 | 随机检查 | 定向检查 | 定向检查 | 待最终 VDB |
| RV64C | 完整检查 | 完整检查 | 随机检查 | 完整检查：全部 16 位编码 | 定向检查 | 待最终 VDB |
| RV64 Zba/Zbb/Zbs/Zbc | 完整检查 | 完整检查 | 随机检查 | 定向检查 | 定向检查 | 待最终 VDB |
| RV64 Zicsr/Zifencei | 完整检查 | 完整检查 | 随机检查 | 定向检查 | 定向检查 | 待最终 VDB |
| CSR、Trap 与中断返回 | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 定向检查 | 待最终 VDB |
| 分支预测与目标地址 | 结果检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| 数据冒险与指令退休 | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| 多执行单元完成顺序 | 结果检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| LSU 队列与反压 | 结果检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |
| LSU hot cache | 不适用 | 不适用 | 间接观察 | 完整检查 | 间接观察 | 待最终 VDB |
| MMIO、CLINT、PLIC 与自研外设 | 间接观察 | 不适用 | 不适用 | 完整检查 | 完整检查 | 待最终 VDB |
| Flush、异常恢复与程序计数器更新 | 完整检查 | 完整检查 | 随机检查 | 完整检查 | 完整检查 | 待最终 VDB |

该矩阵覆盖当前设计支持的 RV32 与 RV64 字长以及全部已实现指令扩展。随机指令完整集合已经在 p3、p4、p5 上完成 252 次八字签名对照；代码与功能覆盖状态仍须由第 6.3 节规定的 Synopsys VDB、manifest 和 dashboard 确认，不能由 Verilator 运行结果替代。

### 6.3 Synopsys 合并结果

正式发布的 `merge_all` 必须使用 p3、p4、p5 的 raw VDB，在不加载 waiver 的条件下达到 owned hierarchy Total line 100%、Total Module Definition line 100% 和全部功能 group 实例 100%；每个 `merge_soc` 必须在合法的 profile-local waiver 后达到 line 100%。当前 Synopsys 工具执行尚未生成与当前源码一致的完整合并结果，因此下表不填写示例百分比，也不把 Verilator 的 `coverage.dat` 代替 VDB 结果。

| 结果对象 | line | Module Definition line | 功能 group | waiver |
| --- | --- | --- | --- | --- |
| merge_all | 由最终 `pipeline-coverage` dashboard 填入 | 由最终 `pipeline-coverage` dashboard 填入 | 由最终 `pipeline-coverage` dashboard 填入 | 不加载 |
| merge_soc p3 | 由最终 `pipeline-coverage` dashboard 填入 | 不作为跨配置发布值 | 不使用 waiver | 仅参数关闭代码 |
| merge_soc p4 | 由最终 `pipeline-coverage` dashboard 填入 | 不作为跨配置发布值 | 不使用 waiver | 仅参数关闭代码 |
| merge_soc p5 | 由最终 `pipeline-coverage` dashboard 填入 | 不作为跨配置发布值 | 不使用 waiver | 仅参数关闭代码 |

## 7. 复现命令与结果位置

模块级与系统级矩阵：

    make -f verif/Makefile pipeline-module-coverage PARALLEL_JOBS=$(nproc)
    make -f verif/Makefile pipeline-system-coverage PARALLEL_JOBS=$(nproc)
    make -f verif/Makefile pipeline-soc-reference-coverage PARALLEL_JOBS=$(nproc)

三个 profile 使用独立构建根，采集任务由 Python 协调程序统一调度；`PARALLEL_JOBS` 默认取主机 CPU 数，可按 VCS 许可证数量下调。每个 case 使用独立编译目录和 VDB 目录，系统程序使用不同运行名称，SoC 产品合并和跨 profile 原始合并在采集完成后执行。

完整 p3、p4、p5 采集与两类合并：

    make -f verif/Makefile pipeline-coverage PARALLEL_JOBS=$(nproc)

仅重新执行已有 profile 结果的两类合并：

    make -f verif/Makefile merge-soc-existing PARALLEL_JOBS=$(nproc)
    make -f verif/Makefile merge-all-existing PARALLEL_JOBS=$(nproc)

仅重建已有 SoC union VDB 的 waiver 产物，例如 p3：

    make -f verif/Makefile module-system-waiver-refresh \
      PIPELINE_STAGES=3 \
      VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p3

单 profile 的随机指令与指令集定向程序回归：

    make -f verif/Makefile riscv-dv-system-coverage \
      PIPELINE_STAGES=5 \
      VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5

    make -f verif/Makefile program-isa \
      PIPELINE_STAGES=5 \
      VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5

三个 profile 的程序矩阵：

    make -f verif/Makefile program-compiler-matrix-pipelines

每个 profile 的主要证据文件位于 build/verif/pipelines/p{3,4,5}：

- riscv_dv/regression/manifest.json 和 diff/：随机指令测试和 Spike 对照记录；
- programs/：指令集定向、排序、C 边界和汇编程序的 manifest、ELF、日志和 VDB；
- coverage/module_system/manifest.json：SoC raw/waived 报告与 waiver 审计；
- coverage/module_system/manifest_multi.json：multi VDB 输入与合并记录；
- coverage/module_system/owned_soc.cm_hier 和 owned_soc_hierarchy.json：profile 动态 RTL 范围；
- coverage/module_system/owned_soc_import_roots.json：SoC VDB 的 RTL 导入记录；
- coverage/module_cases/manifest.json：当前 profile 正式模块 case 的结果清单；各 case 子目录保存 compile VDB、test VDB、日志和 URG 报告。

跨 profile 的正式证据位于 build/verif/coverage/merge_all：

- manifest.json：p3、p4、p5 输入与合并信息；
- owned_soc.cm_hier 和 owned_soc_hierarchy.json：动态 RTL 范围；
- raw_multi_soc_waiver_audit.json：产品参数关闭源码行在 raw multi VDB 中的执行记录；
- report_line/dashboard.txt：module-definition line 报告；
- report_multi/dashboard.txt：功能组和 multi 代码覆盖报告。

本报告规定的用例、合并规则和产物位置与本次 manifest、VDB 和 dashboard 一起构成发布验证记录。
