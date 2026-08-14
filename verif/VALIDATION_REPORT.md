# Alkaid CPU 验证报告

版本日期：2026-08-03（最终`merge_all` 于 22:02:23 生成）；覆盖率数值以当前
`merge_all/manifest.json` 和各 profile report 为准。

## 1. 验证目标与验证规则

验证环境先按 `PIPELINE_STAGES` 维护三种可综合、可独立编译的流水线
profile，再在每个 profile 下运行相同的模块级和系统级用例。当前设计只
接受 `PIPELINE_STAGES=3/4/5`；每个 profile 使用独立的 build root 和
VDB，禁止不同 elaboration 的 coverage 数据互相覆盖。

| Profile | 编译宏 | 设计差异和验证重点 | 构建目录 |
| --- | --- | --- | --- |
| p3 | `+define+PIPELINE_STAGES=3` | 紧凑三段流水；decode/issue 与 execute 合并，stage-3 interlock、紧凑写回和异常/rollback 优先级 | `build/verif/pipelines/p3` |
| p4 | `+define+PIPELINE_STAGES=4` | 四段 profile；独立的 branch compare/依赖选择和对应 dispatch/HDU 路径 | `build/verif/pipelines/p4` |
| p5 | `+define+PIPELINE_STAGES=5`（默认） | 完整五段流水；LSU lookahead、split address adder、五段写回路径 | `build/verif/pipelines/p5` |

三种 profile 均使用相同的 5 个 riscv-dv 基础程序和 8 个系统聚焦 UVM
测试，riscv-dv 生成的 ELF 通过 Spike 与 RTL 的最终 32 个 GPR 签名比较。
模块级 `module-coverage` 也在三个独立 build root 重复执行，最后通过
URG `code_union` 合并。默认 profile 仍为 p5；可用
`PIPELINE_STAGES=3|4|5` 单独选择配置。

在每个流水线 profile 内，验证环境还维护以下六种互补配置：

| 配置 | 用途 | 使能项 | 互斥或关闭项 |
| --- | --- | --- | --- |
| 产品默认整核配置（p3/p4/p5） | riscv-dv、Spike 差分、整核聚焦和 line coverage 验收 | RV32I、RV32M、Zicsr；流水线由 `PIPELINE_STAGES` 选择 | RV64、C、A、Zba、Zbb、Zbs、非对齐数据、LSU hot cache、legacy/enhanced BPU |
| EXU 全功能配置 | 通过 `exu` 顶层接口验证全部 RV32 EXU feature | RV32、C、A、Zba、Zbb、Zbs、非对齐数据、LSU hot cache（4 entries、2 ways）、enhanced BPU 更新接口、TAGE 元数据接口 | RV64；与 enhanced 接口互斥的 legacy BPU |
| RV64 MUL 默认迭代配置 | 通过 `mul` 公开接口验证产品默认RV64乘法实现 | RV64、MUL、MULW、MULH、MULHSU、MULHU | RV32 EXU 与整核模块 |
| RV64 MUL 分段配置 | 验证16个部分积、行累加和64位结果选择 | RV64、`USE_SEGMENTED_RV64=1`、全部乘法操作 | RV32 EXU 与整核模块 |
| RV32 MUL 面积恢复配置 | 验证面积模式的未初始化状态恢复和基础乘法 | RV32、`AREA_OPT=1`、MUL | RV64 与整核模块 |
| RV32 MUL 单周期选择配置 | 补足单周期 MULW 结果选择和无效操作保护分支 | RV32、`SINGLE_CYCLE_RV32=1`、MULW/invalid | RV64 与面积迭代配置 |

验收通过条件如下：

- EXU 正式模块级 DUT 为 `exu`，不以拆开的 EXU 子模块用例代替 EXU
  顶层行为；所有子模块功能均通过 `exu` 公开接口激励和检查。
- GPR、RVC decompressor、PLIC priority arbiter 使用隔离参考模型自检。
- `reg_wb_fifo`、`ifu_axi_master`、`dispatch_pipe`、`dispatch`、`hdu`、
  `sbpu` 的补充覆盖用例分别使用独立 testbench、日志、VDB 和 URG
  报告。
- EXU LSU 上电状态恢复使用独立运行参数、日志、VDB 和 URG 报告；首个
  时钟后执行正常复位及完整 EXU 用例，不写入内部状态。
- RV64 MUL 默认迭代配置与分段配置均使用`XLEN=64`独立编译，正常功能
  case 的操作都通过模块端口提交。仅覆盖率补充 case 对不可达的防御性
  source branch 使用局部 `force`，不计入产品功能结果。默认迭代配置单独
  报告；两个RV64配置不写入SoC版本，但均写入multi版本。
- IFU、IDU、Dispatch/HDU、EXU、CSR、WBU、GPR 和控制使用各自的聚焦
  test class、riscv-dv 程序和 Spike 架构差分共同验证。
- CPU 核心单独检查完整流水、双 AXI 接口、控制转移、依赖处理和执行结果。
- 每个 RTL 程序必须满足 `tohost=1`、`UVM_ERROR=0`、
  `UVM_FATAL=0`，并与 Spike 的 32/32 GPR 最终签名一致。
- 模块 VDB 与系统 VDB 先按 elaboration 分别合并。SoC代码覆盖 VDB
  以单独编译的 `alkaid_soc_top` 为参考设计，再通过 URG `-map` 逐项导入
  兼容模块的数据。该设计不含 testbench、UVM package 或非 RTL 源码。
- 最终 VDB 的源码范围必须包含全部自研 RTL：`rtl/core`、`rtl/subsys`、
  `rtl/utils`、`rtl/soc`以及分类为自研的`rtl/perips`文件。第三方 perip
  仅可按明确的文件清单排除；目录名不是排除条件，`rtl/perips/perip_top.sv`
  必须作为自研 RTL 保留。每次最终合并前均须以编译文件清单和VDB source
  inventory核对该要求。
- multi VDB通过URG `code_union`保存系统、EXU、UVM leaf、六个模块测试、
  四个MUL参数配置、RVC双参数配置和performance probe。RV64默认迭代与
  分段测试使用不同顶层，RV32单周期选择用例单独保存，所有配置的设计和
  覆盖数据均保留。
- full-feature EXU、叶子模块和产品默认配置存在互斥 elaboration 参数。
  不兼容的数据不能计入产品默认 SoC 的原始分母，但可在multi版本中分别
  查看。SoC原始统计、RTL文件检查、各metric waiver文件及其检查结果均写入
  manifest。
- Verilator `coverage.dat` 与 Synopsys VDB 分开保存和处理，不把不同
  工具的原始数据库或百分比混合。
- p3、p4、p5 的编译均必须显式传递 `PIPELINE_STAGES`；Makefile 拒绝其他
  数值。系统 covergroup 记录 `pipeline_cg` 的 profile bin。`merge_all`
  将三个 profile 的全部模块、系统和参数配置数据使用 URG `code_union`
  合并，不加载任何 waiver，并要求 line 与 function/group 均为 100%。
  `merge_soc` 只检查指定 profile 的产品配置。对同一源码行的
  line、condition、branch、FSM、toggle 和 assertion 分别生成
  metric-specific `.el`，通过 `.elfilelist` 一并导入，并使用
  `-excl_propagation -excl_strict`；waiver 不得用于 `merge_all`。
- VCS 的代码覆盖率选项固定为 `line+cond+branch+fsm+tgl+assert`，并使用
  `-cm_instr strict_check`。系统 UVM 的 `retire_cg` 从已接受的 dispatch
  指令采样 opcode、funct、rd 和写回属性，`stage_cg` 采样前端、dispatch
  及 ALU/MUL/DIV/LSU 活动，`pipeline_cg` 记录 p3/p4/p5 profile。单 profile
  group 门禁排除仅用于 profile 标识的 `pipeline_cg`，矩阵合并保留并检查
  三个 profile bin；waiver 不作用于 function/group。
- Verdi 浏览覆盖率时逐项传入 `-metric line -metric cond -metric branch
  -metric fsm -metric tgl -metric assert -metric group -group ratio`。包装脚本
  在 `build/verif/verdi_cov/vdCov.conf` 创建或保留配置，并通过 `-guiConf`
  显式指定该文件，保证 GUI 使用 VDB 中的完整 metric 集合。启动记录中的
  `build/verif/verdi_cov/vdCovLog/vdCov.cmd` 应出现
  `-metric {line cond branch fsm tgl assert group }` 和
  `-compute_group_by_ratio`。
- 本报告中的 `function/group` 指 SystemVerilog covergroup 的功能组覆盖，
  正式数值来自 URG 的 `Total Groups Coverage Summary`，不是单独排除某个
  Verilog function。`merge_all` 功能组门禁为 `263/263`；源码 line 门禁单独
  使用 `Total Module Definition Coverage Summary`。
- p3 单配置的原始 `retire_cg` 可以低于 100%：retire 采样点位于写回型
  提交接口，当前接口不会为无 GPR 写回的 `jalr` 和 `misc_mem` 产生采样。
  这两个架构类别由 p4/p5 或其他定向路径补齐；它们不是 p3 功能失败。
- CSR 差分用例只生成稳定的 machine CSR RMW 和 storage-enable 访问，明确
  排除 MUL/DIV 长延迟指令。M 扩展行为由 `TC-DV-ARITH`、
  `TC-MULDIV-SYSTEM` 及 EXU MUL/DIV 定向用例覆盖，CSR case 的签名差分不
  作为乘法流水路径的验收范围。

主机负责回归编排、Python、riscv-dv、GCC/binutils、Spike、Make 和结果
检查。Synopsys 编译从主机穿透执行；`simv` 只通过
`verif/scripts/run_simv.sh` 进入工具容器；URG 只通过
`verif/scripts/run_urg.sh` 处理 VDB。

## 2. Feature list

表中结果含义：

| 标记 | 含义 |
| --- | --- |
| PASS-DIR | 已由定向自检逐项比较预期值 |
| PASS-DIFF | 已在整核实际执行并通过 Spike 32/32 GPR 差分 |
| PASS-COV | 已在对应的 URG 报告中命中 line 或功能覆盖点 |
| PARTIAL | 主要数据通路已验证，但列出的 corner 尚未形成独立验收用例 |
| CFG-OFF | RTL 已实现，但在产品默认配置中关闭，且当前没有对应模块内部验收 |

### 2.1 IFU 与分支预测

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-IFU-01 | `ifu` | 组合 PC、取指 AXI、IF/ID pipe 和预测器模式；默认配置选择无预测器的 area 路径 | TC-IFU-SEQ、TC-IFU-BRANCH、TC-CORE-E2E | PASS-DIFF |
| F-IFU-02 | `ifu` | redirect、stall 和 AXI backpressure 的优先级 | branch/jump 程序最终签名；IFU 聚焦门槛 | PASS-DIFF |
| F-IFETCH-01 | `ifu_ifetch` | 复位 PC、顺序 PC+4、redirect PC | TC-IFU-SEQ、TC-IFU-BRANCH | PASS-DIFF/PASS-COV |
| F-IFETCH-02 | `ifu_ifetch` | C 关闭时 4-byte 对齐；C 打开时 2-byte 对齐 | 默认配置检查 4-byte 路径；EXU 检查 C 分支目标范围 | PARTIAL，`ifu_ifetch` 的 C 配置未独立验收 |
| F-IFETCH-03 | `ifu_ifetch` | stall 时 PC 保持，恢复后继续推进 | TC-IFU-STALL | PASS-COV |
| F-IFAXI-01 | `ifu_axi_master` | AXI AR/R 握手和 request/response batch 对应 | 所有系统程序均从 AXI ITCM 取指 | PASS-DIFF/PASS-COV |
| F-IFAXI-02 | `ifu_axi_master` | 2-entry address FIFO、instruction FIFO 和 request-ID FIFO | 长程序、branch flush 和前端 stall 共同覆盖 | PASS-COV |
| F-IFAXI-03 | `ifu_axi_master` | stall 时响应进入 instruction FIFO，解除 stall 后按序弹出 | TC-IFU-STALL、TC-DV-RANDOM | PASS-COV |
| F-IFAXI-04 | `ifu_axi_master` | redirect 丢弃旧批次响应，避免错误路径指令提交 | TC-IFU-BRANCH | PASS-DIFF/PASS-COV |
| F-IFAXI-05 | `ifu_axi_master` | AXI read response error sticky 状态 | TC-IFAXI-RRESP-ERROR 注入 `RRESP=SLVERR` 并检查错误保持输出 | PASS-DIR/PASS-COV |
| F-IFAXI-06 | `ifu_axi_master` | 常规取指请求使用当前 PC 作为 AR 地址 | TC-IFAXI-AR-REQUEST 检查 ARVALID 与 ARADDR | PASS-DIR/PASS-COV |
| F-IFAXI-07 | `ifu_axi_master` | instruction FIFO 同周期 push/pop 时保持占用数并更新读写位置 | TC-IFAXI-FIFO-SIMULTANEOUS 连续发出两个请求，并在第二个响应到达时解除暂停 | PASS-DIR/PASS-COV |
| F-IFPIPE-01 | `ifu_pipe` | 指令、PC、valid 和预测元数据寄存 | TC-IFU-SEQ、TC-IDU-DECODE | PASS-DIFF/PASS-COV |
| F-IFPIPE-02 | `ifu_pipe` | flush 即使与 downstream stall 同周期也必须清 valid | branch/jump 重定向程序 | PASS-COV |
| F-CSTREAM-01 | `ifu_c_stream` | 单个 32-bit AXI word 输出两个 16-bit 指令 | 产品默认 `ENABLE_C=0` | CFG-OFF |
| F-CSTREAM-02 | `ifu_c_stream` | 跨 AXI word 拼接 32-bit 指令 | 产品默认 `ENABLE_C=0` | CFG-OFF |
| F-RVC-01 | `rvc_decompressor` | C.NOP、C.EBREAK、C.JR、C.JALR、C.MV、C.ADD、C.LI、C.ADDI，以及同一编码在RV64的C.ADDIW与RV32的C.JAL | TC-UNIT-RVC-DIRECTED；`16'h2085`在RV32输出`32'h060000ef` | PASS-DIR |
| F-RVC-02 | `rvc_decompressor` | 三个quadrant、全部funct3、合法/非法输出和无X传播；`ENABLE_RV64=0/1`同时实例化 | 两个参数实例遍历全部65536个16-bit编码；p3/p4/p5各65545项通过；`merge_all`源码line 67/67 | PASS-DIR/PASS-COV |
| F-SBPU-01 | `sbpu` | BHT 两位计数器和静态/动态 taken 选择 | 产品默认 `ENABLE_BPU_LEGACY=0` | CFG-OFF |
| F-SBPU-02 | `sbpu` | loop predictor、correlating PHT 和全局历史 | 产品默认 legacy BPU 关闭 | CFG-OFF |
| F-SBPU-03 | `sbpu` | JALR target cache 的 tag、valid 和目标查询 | 产品默认 legacy BPU 关闭，当前独立用例未训练 target cache | CFG-OFF |
| F-SBPU-04 | `sbpu` | 固定宽度、深度2的 return-address stack；JAL压入、满状态、JALR return弹出和旧项提升 | TC-SBPU-RAS-DEPTH2 逐项检查两个返回地址和预测输出 | PASS-DIR/PASS-COV |
| F-EBPU-01 | `enhanced_bpu` | BTB、gshare、GHR 和分支类型预测 | 产品默认 `ENABLE_BPU_ENHANCED=0` | CFG-OFF |
| F-EBPU-02 | `enhanced_bpu` | 可选 TAGE 多表查询、provider/alternate 和训练 | 产品默认 enhanced/TAGE 关闭 | CFG-OFF |
| F-EBPU-03 | `enhanced_bpu` | JALR target、RAS、redirect recovery 和 lookahead lane | EXU 已检查 enhanced update 接口，但未实例化 predictor 内部 | PARTIAL |

### 2.2 IDU、GPR 和指令保留栈

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-IDU-01 | `idu` | IF/ID 输入、decode、GPR 地址和 ID pipe 集成 | TC-IDU-DECODE、TC-DV-ARITH | PASS-DIFF/PASS-COV |
| F-DECODE-01 | `idu_decode` | LUI/AUIPC/JAL/JALR/BRANCH/LOAD/STORE/OP-IMM/OP/SYSTEM/MISC-MEM opcode 分类 | retire covergroup 11 类 opcode；Spike 差分 | PASS-DIFF，line 100% |
| F-DECODE-02 | `idu_decode` | I/S/B/U/J immediate 拼接和符号扩展 | arithmetic、branch、load/store 程序 | PASS-DIFF |
| F-DECODE-03 | `idu_decode` | rs1/rs2 read-enable、rd write-enable 和 x0 行为 | TC-IDU-DECODE、TC-UNIT-GPR-X0 | PASS-DIFF/PASS-DIR |
| F-DECODE-04 | `idu_decode` | RV32M、CSR 和 SYSTEM 执行单元选择 | arithmetic 和 CSR 程序 | PASS-DIFF |
| F-DECODE-05 | `idu_decode` | 非法 opcode/funct 识别 | 默认验收不含 experimental illegal/EBREAK test | PARTIAL |
| F-IDPIPE-01 | `idu_id_pipe` | instruction、PC、immediate、decode bus 和寄存器地址寄存 | TC-IDU-DECODE | PASS-COV，line 100% |
| F-IDPIPE-02 | `idu_id_pipe` | stall 保持，flush 清 valid/非法标志 | branch/jump 与 dependency 程序 | PASS-COV |
| F-IDPIPE-03 | `idu_id_pipe` | CSR write、预测元数据和执行信息随指令对齐 | CSR 和 branch 程序 | PASS-COV |
| F-GPR-01 | `gpr` | x1–x31 双读口读写 | 每个寄存器写入唯一模式并从两个端口读回 | PASS-DIR |
| F-GPR-02 | `gpr` | 同周期 RAW write-through | 对两个读口分别制造写后读 | PASS-DIR |
| F-GPR-03 | `gpr` | x0 恒零和写保护 | 向 x0 写全 1 后双口读回 | PASS-DIR，functional 100% |
| F-IRS-01 | `inst_reserve_stack` | 空 FIFO 直通和 hazard 时保留指令 | random dependency 程序 | PASS-DIFF/PASS-COV |
| F-IRS-02 | `inst_reserve_stack` | push/pop、full/empty 和按序恢复 | dispatch 聚焦和 random 程序 | PASS-COV，line 100% |
| F-IRS-03 | `inst_reserve_stack` | redirect/interrupt flush 清 occupancy | branch redirect 已覆盖；interrupt flush 未独立定向 | PARTIAL |
| F-IRS-04 | `inst_reserve_stack` | C 指令长度和 enhanced BPU 元数据保留 | 产品默认 C/enhanced BPU 关闭 | CFG-OFF |

### 2.3 Dispatch、AGU、HDU 和 bypass 记账

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-DSP-01 | `dispatch` | GPR/IRS 输入、dispatch logic、dispatch pipe 和 HDU 集成 | TC-DSP-ISSUE、TC-DV-RANDOM | PASS-DIFF |
| F-DSP-02 | `dispatch` | ALU/BRU/MUL/DIV/CSR/LSU/SYSTEM 七类请求分发 | 五个基础程序与执行单元 activity coverpoint | PASS-DIFF/PASS-COV |
| F-DSP-03 | `dispatch` | 正常 LSU completion、hot-cache token 和多 bank bypass metadata | 默认 LSU completion 已覆盖；hot cache 由 EXU 顶层覆盖 | PASS-COV/PASS-DIR |
| F-DSP-04 | `dispatch` | commit ID 分配、释放和 interrupt rollback | 普通分配/释放及 HDU owner 清除均通过；整核 interrupt 程序仍待补充 | PARTIAL |
| F-DSP-05 | `dispatch` | 普通外部 AXI LSU 完成 token 延迟寄存 | TC-DSP-LSU-DELAYED 检查延迟 valid 与 commit ID | PASS-DIR/PASS-COV |
| F-DSP-06 | `dispatch` | DTCM bypass commit ID、ALU/LSU AGU forward、wait-slot wakeup/readiness；p4/p5 的 HDU sidecar ID | TC-DSP-DTCM-BYPASS、TC-DSP-AGU-FORWARD、TC-DSP-WAIT-WAKEUP、TC-DSP-HDU-SIDECAR；p3 11/11，p4/p5 13/13 | PASS-DIR/PASS-COV |
| F-DLOGIC-01 | `dispatch_logic` | ALU operand1/operand2、result select 和 base opcode 控制 | arithmetic 程序和 EXU ALU 定向用例 | PASS-DIFF/PASS-DIR |
| F-DLOGIC-02 | `dispatch_logic` | 六类 branch、JAL/JALR target operand 生成 | branch/jump 程序和 EXU BRU 用例 | PASS-DIFF/PASS-DIR |
| F-DLOGIC-03 | `dispatch_logic` | MUL/DIV 四类 operation decode | arithmetic 程序和 EXU MUL/DIV 用例 | PASS-DIFF/PASS-DIR |
| F-DLOGIC-04 | `dispatch_logic` | CSR op、地址和 operand 生成 | CSR 程序和 EXU CSR 用例 | PASS-DIFF/PASS-DIR |
| F-DLOGIC-05 | `dispatch_logic` | load/store size、signedness 和 byte mask 前置信息 | load/store 程序和 EXU LSU 用例 | PASS-DIFF/PASS-DIR |
| F-AGU-01 | `agu` | base+offset 地址生成 | byte/halfword/word load/store | PASS-DIFF/PASS-COV |
| F-AGU-02 | `agu` | SB/SH/SW byte-enable 和 data-lane 移位 | EXU aligned store 逐 lane 比较 | PASS-DIR |
| F-AGU-03 | `agu` | load/store misalignment 判断 | EXU full-feature 导出检查 | PASS-DIR |
| F-DPIPE-01 | `dispatch_pipe` | 七类执行请求和 payload 寄存 | 所有基础程序 | PASS-COV，line 100% |
| F-DPIPE-02 | `dispatch_pipe` | stall hold、redirect/interrupt kill | branch redirect 和依赖 stall | PASS-COV |
| F-DPIPE-03 | `dispatch_pipe` | bypass source/bank 和 commit ID 与 payload 同步 | EXU bypass 与系统依赖程序 | PASS-DIR/PASS-DIFF |
| F-DPIPE-04 | `dispatch_pipe` | hot-cache metadata 更新后清除暂停指令的旧命中 | TC-DPIPE-HOT-STALE 检查旧命中失效和 stale 状态 | PASS-DIR/PASS-COV |
| F-HDU-01 | `hdu` | RAW/WAW dependency 和结构冒险 stall | random、load/store stress 和 dispatch focus | PASS-DIFF |
| F-HDU-02 | `hdu` | ALU 双 bank、LSU、MUL、DIV outstanding owner 记账 | mixed arithmetic/load-store | PASS-COV |
| F-HDU-03 | `hdu` | writeback/EXU bypass release 后解除依赖 | random dependency 程序 | PASS-DIFF/PASS-COV |
| F-HDU-04 | `hdu` | rollback 清 LSU/MUL owner | TC-HDU-ROLLBACK 分别建立 owner 后触发 `flush_pop_i`；p3/p4/p5 各4/4 | PASS-DIR/PASS-COV |
| F-HDU-05 | `hdu` | 新 allocation 替换 LSU owner | TC-HDU-LSU-REALLOC 检查资源复用时旧 owner 清除；p3/p4/p5 各2/2 | PASS-DIR/PASS-COV |
| F-HDU-06 | `hdu` | 已保持的 rs2 与同周期新 allocation 关联后写入 one-hot owner | TC-HDU-HELD-RS2 检查响应清除和两个 one-hot decode；p3/p4/p5 各3/3 | PASS-DIR/PASS-COV |
| F-HOTMATCH-01 | `hot_cache_pending_match` | valid/index/tag/way 关联命中 | RTL 存在调试用叶子 test，但不在正式 module gate | PARTIAL |
| F-HOTMATCH-02 | `hot_cache_pending_match` | pending clear/full 和 split beat metadata | EXU LSU 覆盖 hot-cache fill/hit，dispatch matcher 未独立验收 | PARTIAL |

### 2.4 EXU 顶层、ALU、BRU 与 bypass

本节所有 PASS-DIR 项都由同一 `exu_feature_tb`、同一 `exu` DUT 完成，
没有直接驱动或强制内部子模块信号。

| Feature ID | RTL 模块 | Feature 与配置限制 | 定向检查 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-EXU-TOP-01 | `exu` | 七类执行请求、写回 ready 和 stall 汇总 | 分别激活各单元并检查顶层输出 | PASS-DIR |
| F-EXU-TOP-02 | `exu` | interrupt 抑制 ALU/CSR architectural write | 同周期发请求和中断 | PASS-DIR |
| F-EXU-TOP-03 | `exu` | interrupt redirect 优先级 | 检查 jump valid/address | PASS-DIR |
| F-EXU-TOP-04 | `exu` | ECALL、EBREAK、MRET 和 misaligned 状态导出 | 逐项检查顶层 pin | PASS-DIR |
| F-ALU-01 | `exu_alu` | ADD、SUB | 正数加法和负结果减法；检查 rd/commit/AGU forward | PASS-DIR |
| F-ALU-02 | `exu_alu` | SLL、SRL、SRA | 检查补零、符号扩展和 shamt | PASS-DIR |
| F-ALU-03 | `exu_alu` | SLT、SLTU | 同一负数位模式分别按 signed/unsigned 比较 | PASS-DIR |
| F-ALU-04 | `exu_alu` | XOR、OR、AND | 逐 bit 参考值 | PASS-DIR |
| F-ALU-05 | `exu_alu` | LUI、AUIPC、JUMP link | 检查 immediate、PC+imm、link 和 forward 属性 | PASS-DIR |
| F-ALU-06 | `exu_alu` | Zba SH1ADD、SH2ADD、SH3ADD | 三种 shift-add 分别比较 | PASS-DIR |
| F-ALU-07 | `exu_alu` | Zbb ANDN、ORN、XNOR | 分别检查 operand2 反相逻辑 | PASS-DIR |
| F-ALU-08 | `exu_alu`/`exu_alu_bitcount32` | Zbb CLZ、CTZ、CPOP | 前导零、尾随零、popcount | PASS-DIR |
| F-ALU-09 | `exu_alu` | Zbb MIN、MAX、MINU、MAXU | signed/unsigned corner | PASS-DIR |
| F-ALU-10 | `exu_alu` | Zbb SEXT.B、SEXT.H、ZEXT.H | 符号/零扩展 | PASS-DIR |
| F-ALU-11 | `exu_alu` | Zbb ORC.B、REV8、ROL、ROR | byte reduction/reverse 和 rotate | PASS-DIR |
| F-ALU-12 | `exu_alu` | Zbs BSET、BEXT、BCLR、BINV | 同一 bit index 四种操作 | PASS-DIR |
| F-ALU-13 | `exu_alu` | ALU writeback backpressure | ready=0 时顶层 stall | PASS-DIR |
| F-BRU-01 | `exu_bru` | BEQ、BNE、BLT、BGE、BLTU、BGEU | 六类分支分别检查 taken/target | PASS-DIR |
| F-BRU-02 | `exu_bru` | JALR target 和 bit0 清零 | 检查 redirect 和 target update | PASS-DIR |
| F-BRU-03 | `exu_bru` | 方向预测错误后的取指地址修正 | 检查分支目标地址、提交编号和预测器更新信息 | PASS-DIR |
| F-BRU-04 | `exu_bru` | JALR target miss 恢复 | 检查 corrected target 和 sequential PC | PASS-DIR |
| F-BRU-05 | `exu_bru` | basic/enhanced predictor update | PC、target、next、kind、taken、GHR | PASS-DIR |
| F-BRU-06 | `exu_bru` | C 半字对齐和奇地址异常 | bit1 合法、bit0 异常且抑制 redirect | PASS-DIR |
| F-BRU-07 | `exu_bru` | FENCE 顺序 redirect | 检查 current+length 和 next address | PASS-DIR |
| F-BYP-01 | `exu_bypass_bank` | ALU bank0/bank1 写入和选择 | 两 bank 分别产生值并读取 | PASS-DIR |
| F-BYP-02 | `exu_bypass_bank`/`exu` | LSU/MUL operand source mux | 两个 operand 选择不同 source | PASS-DIR |
| F-BYP-03 | `exu_bypass_bank`/`exu_bru` | branch compare 双 operand bypass | bypass 后检查 taken/redirect | PASS-DIR |

### 2.5 MUL 与 DIV

| Feature ID | RTL 模块 | Feature 与配置限制 | 定向检查 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-MUL-01 | `exu_mul`/`mul` | MUL 低 32-bit | signed negative × positive | PASS-DIR |
| F-MUL-02 | `exu_mul`/`mul` | MULH signed×signed | 高 32-bit 参考值 | PASS-DIR |
| F-MUL-03 | `exu_mul`/`mul` | MULHSU signed×unsigned | 高 32-bit 参考值 | PASS-DIR |
| F-MUL-04 | `exu_mul`/`mul` | MULHU unsigned×unsigned | 高 32-bit 参考值 | PASS-DIR |
| F-MUL-05 | `mul` | throughput profile 的 fast-low pipeline | 连续周期提交两个窄 MUL，连续完成 | PASS-DIR |
| F-MUL-06 | `exu_mul` | result ready backpressure 保持 | result/rd/commit 稳定，恢复 ready 后消费 | PASS-DIR |
| F-MUL-07 | `exu_mul` | 本地 bypass buffer send/refill | 连续 MULH/MULHU 且 source 来自 ALU bank | PASS-DIR |
| F-MUL-08 | `exu_mul`/`mul` | `rd=x0` 完成但不写 GPR/bypass | 四个观察周期均无 write | PASS-DIR |
| F-MUL-09 | `mul` | throughput profile 的分段慢速 MUL 低位结果 | 两个操作数均不能缩减为16位，检查完整低32位 | PASS-DIR/PASS-COV |
| F-MUL-10 | `exu_mul`/`mul` | 未选择乘法类型时的保护处理 | 通过 EXU 公开输入提交无效操作，检查零结果、rd、commit 和 bypass | PASS-DIR/PASS-COV |
| F-MUL-11 | `exu_mul`/`mul` | RV32 公开输入同时选择 MUL 与 MULH 时形成 `0011` 操作码 | 大操作数进入分段计算，检查低32位、rd、commit 和 bypass | PASS-DIR/PASS-COV |
| F-MUL-12 | `mul` | RV64 MUL 低64位与16次迭代部分积累加 | 非对称64位操作数，检查完整低64位 | PASS-DIR |
| F-MUL-13 | `mul` | RV64 MULW 低32位乘积符号扩展 | bit31为1的结果扩展为64位负数 | PASS-DIR/PASS-COV |
| F-MUL-14 | `mul` | RV64 MULH、MULHSU、MULHU 高64位 | 正负、负正、负负和无符号全1组合 | PASS-DIR |
| F-MUL-15 | `mul` | RV64 result backpressure、rd 与 commit 保持 | 暂停两个周期逐项检查结果及附属信息，恢复后消费 | PASS-DIR |
| F-MUL-16 | `mul` | RV64 迭代期间复位取消请求 | 执行三个周期后复位，检查 valid 清除及 ready 恢复 | PASS-DIR |
| F-MUL-17 | `mul` | RV64 未选择操作时返回零 | 非零操作数配合 `op=0000`，检查零结果与附属信息 | PASS-DIR/PASS-COV |
| F-MUL-18 | `mul` | RV64分段配置的16个部分积、4个行和与最终累加 | `USE_SEGMENTED_RV64=1`复用全部55项RV64端口检查 | PASS-DIR/PASS-COV |
| F-MUL-19 | `mul` | RV32面积配置上电未知状态恢复 | 首个时钟前保持复位无效，随后正常复位并执行MUL | PASS-DIR/PASS-COV |
| F-MUL-20 | `mul` | RV32单周期配置的MUL/MULW结果选择和无效操作保护 | `SINGLE_CYCLE_RV32=1`；覆盖低32位选择和 `default` 零结果分支 | p3/p4/p5均PASS-DIR/PASS-COV，各2/2 |
| F-DIV-01 | `exu_div`/`div` | DIV、DIVU | signed 向零取整和 unsigned 商 | PASS-DIR |
| F-DIV-02 | `exu_div`/`div` | REM、REMU | signed/unsigned 余数 | PASS-DIR |
| F-DIV-03 | `div` | 除零 | quotient 全 1；remainder 返回 dividend | PASS-DIR |
| F-DIV-04 | `div` | `INT_MIN/-1` signed overflow | DIV 返回 INT_MIN，REM 返回 0 | PASS-DIR |
| F-DIV-05 | `exu_div` | busy/valid、rd/commit metadata 和超时 | 每项等待完成并检查 token | PASS-DIR |
| F-DIV-06 | `div` | RV64 small-div/word operation | 当前架构为 RV32 | CFG-OFF |

### 2.6 LSU、原子、非对齐和 hot cache

| Feature ID | RTL 模块 | Feature 与配置限制 | 定向检查 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-LSU-01 | `exu_lsu` | LB/LBU | 不同 byte offset，最高位为 1 | PASS-DIR/PASS-DIFF |
| F-LSU-02 | `exu_lsu` | LH/LHU | halfword signed/unsigned 扩展 | PASS-DIR/PASS-DIFF |
| F-LSU-03 | `exu_lsu` | LW | data、rd、commit ID | PASS-DIR/PASS-DIFF |
| F-LSU-04 | `exu_lsu` | SB | AXI address/data lane/strobe | PASS-DIR/PASS-DIFF |
| F-LSU-05 | `exu_lsu` | SH | AXI address/data lane/strobe | PASS-DIR/PASS-DIFF |
| F-LSU-06 | `exu_lsu` | SW | full word 和全 strobe | PASS-DIR/PASS-DIFF |
| F-LSU-07 | `exu_lsu` | 非对齐 LW index 1/2/3 | 每项两个 AR address 和重组结果 | PASS-DIR |
| F-LSU-08 | `exu_lsu` | 非对齐 SW index 1 | 两个 AW/W beat 的 data/strobe 分割 | PASS-DIR |
| F-LSU-09 | `exu_lsu` | 非对齐 SH index 3 | 两个 AW/W beat 的 data/strobe 分割 | PASS-DIR |
| F-LSU-10 | `exu_lsu` | hot-cache fill metadata | valid/address/way/ready | PASS-DIR |
| F-LSU-11 | `exu_lsu` | hot-cache hit | cache data 写回且 AXI read count 不增加 | PASS-DIR |
| F-LSU-12 | `exu_lsu` | LR.W reservation | 返回旧值且不发 write | PASS-DIR |
| F-LSU-13 | `exu_lsu` | SC.W success/failure | success 返回 0 并写；failure 返回 1 且不写 | PASS-DIR |
| F-LSU-14 | `exu_lsu` | AMOSWAP.W、AMOADD.W | old value 和 new store data | PASS-DIR |
| F-LSU-15 | `exu_lsu` | AMOXOR.W、AMOAND.W、AMOOR.W | 三类逻辑 RMW | PASS-DIR |
| F-LSU-16 | `exu_lsu` | AMOMIN.W、AMOMAX.W | signed min/max | PASS-DIR |
| F-LSU-17 | `exu_lsu` | AMOMINU.W、AMOMAXU.W | unsigned min/max | PASS-DIR |
| F-LSU-18 | `exu_lsu` | AMO read-modify-write AXI FSM | 九类 AMO 均检查 read、write、completion | PASS-DIR |
| F-LSU-19 | `exu_lsu` | interrupt 清 LR reservation | AMO idle 时跨时钟保持 interrupt | PASS-DIR |
| F-LSU-20 | `exu_lsu`/`exu` | misaligned load/store 状态导出 | 检查顶层 pin | PASS-DIR |
| F-LSU-21 | `exu_lsu` | AR/W backpressure 下输入队列、读队列、写队列和写响应计数 | TC-EXU-LSU-QUEUE-BP 连续提交两项并检查 full、同拍 push/pop 和排空 | PASS-DIR/PASS-COV |
| F-LSU-22 | `exu_lsu` | AXI read/write error response | 当前响应器只返回 OKAY | PARTIAL |
| F-LSU-23 | `exu_lsu` | AMO 状态寄存器上电未知值恢复 | 独立运行在首个时钟前不施加复位，检查已有 `default` 恢复赋值执行，随后完成正常复位与全部 EXU 自检 | PASS-DIR/PASS-COV |
| F-PERF-01 | `exu_mul_perf_probe`、`exu_lsu_perf_probe` | MUL请求/接收/写回计数，以及LSU响应延迟、FIFO反压、store阻塞和溢出计数 | `TC-PERF-PROBE` 使用`+lsu_dbg`和公开probe端口逐项检查20个计数器；module-definition line 87/87 | p3/p4/p5均PASS-DIR/PASS-COV，各20/20 |

### 2.7 CSR、CLINT 和控制

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-EXUCSR-01 | `exu_csr_unit` | CSRRW old-value return 和 full write | EXU 定向 RMW | PASS-DIR |
| F-EXUCSR-02 | `exu_csr_unit` | CSRRS OR、CSRRC AND-not | EXU 定向 RMW | PASS-DIR |
| F-EXUCSR-03 | `exu_csr_unit` | CSR writeback backpressure | ready=0 时顶层 stall | PASS-DIR |
| F-CSR-01 | `csr` | MSTATUS、MIE、MTVEC、MSCRATCH、MEPC、MCAUSE、MTVAL、MIP machine CSR | riscv-dv CSR 程序与 Spike 差分 | PASS-DIFF |
| F-CSR-02 | `csr` | MISA、vendor/arch/implementation/hart ID read-only CSR | CSR program/privileged init | PASS-DIFF |
| F-CSR-03 | `csr` | MCYCLE/MINSTRET/TIME 及 RV32 high halves | counter 值不纳入 Spike 最终签名；line 路径覆盖 | PASS-COV |
| F-CSR-04 | `csr` | MCOUNTINHIBIT counter gating | 定向 `CSRRW x0,0x320,x0` 激活 write enable | PASS-DIFF/PASS-COV |
| F-CSR-05 | `csr` | MTVAL、MIP writable storage-enable | 定向零值 CSRRW；无 interrupt side effect | PASS-DIFF/PASS-COV |
| F-CSR-06 | `csr` | RV64 counter alias 和 supervisor delegation storage | 当前 RV32 machine-only 配置 | CFG-OFF |
| F-CLINT-01 | `clint` | synchronous exception、interrupt entry 和 MEPC/MCAUSE/MSTATUS 更新状态机 | 基础程序完成 machine init；完整异常/中断矩阵未纳入默认 suite | PARTIAL |
| F-CLINT-02 | `clint` | external/timer/software interrupt arbitration 与 safe-point 等待 | 默认程序关闭 MIE | CFG-OFF |
| F-CLINT-03 | `clint` | MRET 恢复 | EXU 导出已定向；整核 trap-return 未验收 | PARTIAL |
| F-CLINTSWI-01 | `clint_swi` | AXI-Lite AW/W/B 和 AR/R 状态机 | 当前 core line scope 不包含 SoC CLINT slave | PARTIAL |
| F-CLINTSWI-02 | `clint_swi` | MSIP、MTIMECMP、MTIME byte-strobe 读写 | 当前默认软件未访问 CLINT MMIO | PARTIAL |
| F-CTRL-01 | `ctrl` | EXU redirect 在无 hazard 时输出 | branch/jump 程序 | PASS-DIFF/PASS-COV |
| F-CTRL-02 | `ctrl` | IF/ID/Dispatch stall 向量组合 | dependency、long-latency 和前端 traffic | PASS-COV |
| F-CTRL-03 | `ctrl` | EXU redirect 与 CLINT flush 合并 | redirect 已覆盖；CLINT 同周期优先级未定向 | PARTIAL |

### 2.8 WBU

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-WBU-01 | `wbu` | LSU > MUL FIFO > ALU FIFO > ALU > MUL > DIV > CSR 写回优先级 | arithmetic/random/load-store 程序 | PASS-DIFF/PASS-COV |
| F-WBU-02 | `wbu` | ALU depth-2 FIFO 和 MUL depth-1 FIFO | mixed long/short latency traffic | PASS-COV |
| F-WBU-03 | `wbu` | youngest commit-ID ownership 过滤 WAW stale result | random dependency 和 stress | PASS-DIFF |
| F-WBU-04 | `wbu` | x0 write suppression | system arithmetic 和 EXU MUL x0 | PASS-DIFF/PASS-DIR |
| F-WBU-05 | `wbu` | CSR state write 与 GPR write 分离 | CSR 程序 | PASS-DIFF |
| F-WBU-06 | `wbu` | LSU normal/AMO pending completion metadata | normal LSU system程序；AMO EXU 顶层 | PASS-DIFF/PASS-DIR |
| F-WBFIFO-01 | `reg_wb_fifo` depth 1 | full 状态同拍 push/pop 后保留新 data、rd、commit ID | TC-WBFIFO-DEPTH1-CONCURRENT | PASS-DIR/PASS-COV |
| F-WBFIFO-02 | `reg_wb_fifo` depth 2 | 第二项写入、pop 移位、full 同拍 push/pop 和顺序排空 | TC-WBFIFO-DEPTH2-CONCURRENT | PASS-DIR/PASS-COV |

### 2.9 CPU 核心

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-CORE-01 | `core_top` | IFU→IDU→Dispatch→EXU→WBU→GPR 完整流水 | 五个基础程序 | PASS-DIFF |
| F-CORE-02 | `core_top` | instruction/data 双 AXI master | instruction 与 load/store 程序 | PASS-DIFF |
| F-CORE-03 | `core_top` | branch redirect、dependency stall、long-latency completion | branch、random、arithmetic | PASS-DIFF |
| F-CORE-04 | `core_top` | CSR 和 SoC interrupt 接口集成 | CSR 路径通过；interrupt 完整时序未验收 | PARTIAL |
| F-CORE-05 | `core_top` | `tohost` completion、无 PC stuck、无 UVM error/fatal | 全部 13 个 system runs | PASS-DIFF |

### 2.10 PLIC

| Feature ID | RTL 模块 | Feature 与配置限制 | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-PLICARB-01 | `plic_priority_arbiter` | empty/single/multiple/all request | 参考模型逐事务比较 valid/winner | PASS-DIR |
| F-PLICARB-02 | `plic_priority_arbiter` | 8 个 source 分别获胜 | 每个 winner 独立 bin | PASS-DIR |
| F-PLICARB-03 | `plic_priority_arbiter` | 同优先级选择最低 source ID | directed tie | PASS-DIR |
| F-PLICARB-04 | `plic_priority_arbiter` | 非 2 次幂参数化输入 | `NUM_SOURCES=17` 检查 source 16 | PASS-DIR |
| F-PLIC-01 | `plic` | source enable、priority、vector、object argument register bank | arbiter 已验收；完整 register map 未在正式 module gate | PARTIAL |
| F-PLIC-02 | `plic` | irq source pipeline、valid mask 和 winner capture | arbiter isolation 已覆盖选择逻辑 | PARTIAL |
| F-PLICTOP-01 | `plic_top` | AXI-Lite AW/W/B 和 AR/R 握手 | 当前 system 程序未访问 PLIC MMIO | PARTIAL |
| F-PLICTOP-02 | `plic_top` | byte strobe、同步读返回和 `plic` bridge | 当前未形成正式定向 case | PARTIAL |

### 2.11 流水线 profile 矩阵

这些 feature 在 p3、p4、p5 中分别 elaboration；同一个 case 不复用另一
profile 的 compile/test VDB。系统 covergroup 将 profile 和 stage-sensitive
retire activity 分开记录。

| Feature ID | RTL 范围 | Profile-specific feature | 检查和覆盖证据 | 当前结果 |
| --- | --- | --- | --- | --- |
| F-PIPE-01 | `core_top`/所有参数化 core 模块 | `PIPELINE_STAGES` 仅允许 3、4、5，宏值从 Make 到 VCS/UVM 一致传递 | p3/p4/p5 compile log、manifest metadata | PASS-DIR |
| F-PIPE-02 | `idu`、`dispatch`、`hdu`、`wbu` | p3 decode/issue 合并、stage-3 interlock、紧凑写回和 rollback | `TC-PIPE-P3-SYSTEM`、p3 riscv-dv signature、stage bins | PASS-DIFF/PASS-COV |
| F-PIPE-03 | `idu`、`dispatch`、`exu`、`hdu` | p4 独立 branch compare、dependency 和四段 dispatch/写回路径 | `TC-PIPE-P4-SYSTEM`、p4 riscv-dv signature、stage bins | PASS-DIFF/PASS-COV |
| F-PIPE-04 | `dispatch`、`exu_lsu`、`core_top` | p5 五段 lookahead、split address adder 和完整写回路径 | `TC-PIPE-P5-SYSTEM`、p5 riscv-dv signature、stage bins | PASS-DIFF/PASS-COV |
| F-PIPE-05 | `alkaid_system_pkg` covergroups | p3/p4/p5 profile bins 合并；retire opcode/activity 在各 profile 独立统计 | `TC-PIPE-MATRIX-COVERAGE`、URG `code_union`；raw group 与 profile bin 不得被 waiver 改写 | PASS-COV，raw module-definition line 1939/1939，group 263/263 |

### 2.12 覆盖率合并与 waiver 使用规则

| Feature ID | 覆盖对象 | 允许的处理 | 禁止的处理 | 证据和通过条件 |
| --- | --- | --- | --- | --- |
| F-COV-RTL-SCOPE | 最终 VDB 的 RTL 源文件集合 | 纳入全部自研 RTL，包含`rtl/perips/perip_top.sv`；第三方 perip 仅按明确文件清单排除 | 不得按`rtl/perips`目录整体排除，不得以模块层级筛选替代 source inventory | 编译文件清单、VDB `modinfo.txt`和合并manifest的source inventory；每个自研文件和模块定义均可追溯 |
| F-COV-MERGE-ALL | p3/p4/p5 的全部模块、系统和参数配置 | 使用 URG `code_union` 合并独立 VDB；保留 raw line、condition、branch、FSM、toggle、assertion 和 group 数据 | 不得加载 `.el`、`.elfilelist`、`-excl_propagation`、`-excl_strict`或任何手工排除；不得把单 profile SoC 结果代替矩阵结果 | `merge_all/manifest.json`；line 100%、function/group 100%、三个 profile bin 均命中 |
| F-COV-MERGE-SOC | 单一 p3、p4 或 p5 的产品 SoC RTL 视图 | 以 `alkaid_soc_top` reference VDB 为起点导入兼容模块；同一源码行按 line、condition、branch、FSM、toggle、assertion 分别生成 `.el`，由 `.elfilelist` 与 `-excl_propagation -excl_strict` 装入 | 不得排除已开启功能、可由产品程序到达的代码、UVM/group、任意错误响应；不得把 p5 waiver复制到其他 profile | 每个 profile 的 raw report、metric-specific `.el`、`.elfilelist`、审计记录和 waived report；line 结果保持100%，其他 metric 逐项报告 |
| F-COV-WAIVER-AUDIT | SoC waiver 目标 | 目标必须来自当前 raw `modinfo.txt`，有功能说明、源码行、关闭原因和补充 case；multi report 必须命中每一目标 | 不得手写宽范围排除、删除 RTL、隐藏 test failure 或缺少 VDB 的问题；waiver 不能改变 raw report | `soc_line_waivers.json`、各 metric 审计和`manifest_multi.json`；每个无匹配对象的 metric 明确记为`no_matching_objects`，任一未审计目标使命令失败 |

`merge_all` 是矩阵覆盖率的唯一总 gate。`merge_soc` 只生成 profile-local
产品视图，raw 和 waived 两份报告都必须保留。每个 code metric 的 waiver
对象必须按 metric 独立处理，生成的`.el`写入同一 `.elfilelist`，由
`-excl_propagation`把 line exclusion 传播到 condition/branch；FSM、toggle 和
assertion 只由各自的`.el`处理。没有相应对象时不创建空`.el`，审计结果必须为
`no_matching_objects`。waiver 不参与 function/group
统计，也不能降低
p3/p4/p5 系统 group 的最低要求。只有在`pipeline-coverage-merge`生成通过
manifest后，才可在报告中将矩阵raw union写成最终结果；单profile的waived
百分比仍不得替代它。

`merge_all` 没有 waiver 使用场景：所有 profile、模块和参数配置的 raw VDB
必须进入同一个 `code_union`，未命中的 RTL line 或功能组只能通过新增或
调整验证 case 命中；不能通过 `.el`、`.elfilelist`、exclusion选项或修改分母来达到
门禁。`merge_soc` 只针对一个指定 profile 的产品 SoC 视图，允许为该 profile
确实由参数常量关闭、且已在其他兼容配置中执行过的源码对象生成 waiver；功能
已开启、软件可到达、功能组或缺少验证证据的内容都必须继续由 case 覆盖。

最终 `merge_all` 的 line 和 function/group 数值只能在 source inventory通过
`F-COV-RTL-SCOPE`后作为全自研 RTL 的结果引用。当前
`merge_all_line.cm_hier`以`u_core`及部分模块树为主要选择对象，因此其现有
数字不能代替`perip_top.sv`和其他自研外设包装逻辑的source inventory审计。

## 3. Test case list

### 3.1 EXU 顶层定向用例

| Case ID | DUT | Feature 对应 | Stimulus 与 corner | Scoreboard/通过条件 | 2026-08-03 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-EXU-ALU-BASE | `exu` | F-ALU-01～05 | base ALU、负数、signed/unsigned、shift、PC relative、link | result、rd、commit ID、AGU forward | PASS |
| TC-EXU-ALU-ZBA | `exu` | F-ALU-06 | SH1ADD/SH2ADD/SH3ADD | 独立参考值和 forward | PASS |
| TC-EXU-ALU-ZBB-LOGIC | `exu` | F-ALU-07 | ANDN/ORN/XNOR | 逐 bit 参考值 | PASS |
| TC-EXU-ALU-ZBB-COUNT | `exu` | F-ALU-08 | CLZ/CTZ/CPOP | 32-bit 软件参考 | PASS |
| TC-EXU-ALU-ZBB-MINMAX | `exu` | F-ALU-09 | MIN/MAX/MINU/MAXU | signed/unsigned corner | PASS |
| TC-EXU-ALU-ZBB-EXT | `exu` | F-ALU-10～11 | sign/zero extend、ORC.B、REV8、rotate | 独立参考值 | PASS |
| TC-EXU-ALU-ZBS | `exu` | F-ALU-12 | BSET/BEXT/BCLR/BINV | 同一 bit index 四项比较 | PASS |
| TC-EXU-ALU-BP | `exu` | F-ALU-13 | `alu_wb_ready_i=0` | `stall_flag_o=1` | PASS |
| TC-EXU-BRU-COND | `exu` | F-BRU-01、05 | 六类 branch，正/负和 signed/unsigned | taken、redirect、basic/enhanced update | PASS |
| TC-EXU-BRU-JALR | `exu` | F-BRU-02 | odd `rs1+imm` | target bit0=0、update metadata | PASS |
| TC-EXU-BRU-RECOVERY | `exu` | F-BRU-03～04 | 条件分支方向预测错误、JALR 目标地址预测错误 | 跳转地址和修正后的目标地址 | PASS |
| TC-EXU-BRU-ALIGN | `exu` | F-BRU-06～07 | odd target、C halfword target、FENCE | exception/redirect/sequential address | PASS |
| TC-EXU-BYPASS | `exu` | F-BYP-01～03 | ALU 双 bank、LSU+MUL source、branch compare | bypass result 与 branch target | PASS |
| TC-EXU-MUL-ISA | `exu` | F-MUL-01～04 | MUL/MULH/MULHSU/MULHU | result、rd、commit、bypass、timeout | PASS |
| TC-EXU-MUL-FAST | `exu` | F-MUL-05 | 连续两周期 fast-low MUL | 填管后连续两周期完成且 token 不串项 | PASS |
| TC-EXU-MUL-BP | `exu` | F-MUL-06 | completion 前撤销 ready | data/token 保持、bypass 抑制、恢复后消费 | PASS |
| TC-EXU-MUL-BUFFER | `exu` | F-MUL-07 | ALU bypass 连续 MULH/MULHU | buffer send/refill 两次有序完成 | PASS |
| TC-EXU-MUL-X0 | `exu` | F-MUL-08 | `rd=x0` | 无 GPR write、无 bypass completion | PASS |
| TC-EXU-MUL-SLOW-LOW | `exu` | F-MUL-09 | 两个大操作数使 MUL 进入分段慢速路径 | 低32位结果、rd、commit、bypass | PASS |
| TC-EXU-MUL-INVALID | `exu` | F-MUL-10 | `req_mul_i=1` 且四个类型输入均为0 | 返回零，rd、commit 和 bypass 信息正确 | PASS |
| TC-EXU-MUL-COMBINED | `exu` | F-MUL-11 | 同时置位 `mul_op_mul_i` 与 `mul_op_mulh_i` | 返回低32位乘积，rd、commit 和 bypass 信息正确 | PASS |
| TC-EXU-P3-TICKET | `exu`，仅 p3 | F-PIPE-02、F-MUL-10 | 设置 stage-3 issue ticket 后提交一次 MUL，并检查 ticket 化完成 | 结果有效且乘积为323；p3 line 分支命中 | PASS |
| TC-EXU-DIV-ISA | `exu` | F-DIV-01～02、05 | DIV/DIVU/REM/REMU | result、rd、commit、timeout | PASS |
| TC-EXU-DIV-CORNER | `exu` | F-DIV-03～04 | divide-by-zero、`INT_MIN/-1` | RISC-V 定义结果 | PASS |
| TC-EXU-CSR-RMW | `exu` | F-EXUCSR-01～02 | CSRRW/CSRRS/CSRRC | old value、address、new value、valid | PASS |
| TC-EXU-CSR-BP | `exu` | F-EXUCSR-03 | `csr_wb_ready_i=0` | `stall_flag_o=1` | PASS |
| TC-EXU-LSU-ALIGNED | `exu` | F-LSU-01～06 | LB/LBU/LH/LHU/LW、SB/SH/SW | extend 或 AXI address/data/strobe | PASS |
| TC-EXU-LSU-SPLIT-LD | `exu` | F-LSU-07 | LW byte index 1/2/3 | 两个 AR 和三种重组 | PASS |
| TC-EXU-LSU-SPLIT-ST | `exu` | F-LSU-08～09 | SW index1、SH index3 | 两个 AW/W beat 的 data/strobe | PASS |
| TC-EXU-LSU-HOT | `exu` | F-LSU-10～11 | DTCM fill 后命中 load | fill metadata、hit data、AXI read count 不变 | PASS |
| TC-EXU-LSU-QUEUE-BP | `exu` | F-LSU-21 | AR暂停时连续两个load；W暂停时连续两个store；恢复后同拍push/pop | 输入/读/写FIFO full与排空、写响应计数归零 | PASS |
| TC-EXU-LSU-LRSC | `exu` | F-LSU-12～13 | LR、同地址 SC、异地址 SC | reservation 和是否产生 AXI write | PASS |
| TC-EXU-LSU-AMO | `exu` | F-LSU-14～18 | 九类 AMO.W | old value、new data、address/strobe、completion | PASS |
| TC-EXU-LSU-STATE-RECOVERY | `exu` | F-LSU-23 | 仅首个时钟前保持复位无效，随后执行正常复位与完整 EXU 用例 | `exu_lsu` AMO 恢复赋值命中，489项自检全部通过 | PASS |
| TC-EXU-TOP-INTSYS | `exu` | F-EXU-TOP-02～04、F-LSU-19～20 | interrupt、ECALL/EBREAK/MRET、misaligned | 顶层 pin 和 write suppression | PASS |

p3/p4/p5 结果分别为 `EXU_FEATURE_TEST_PASS pass=492/490/490 fail=0`，
`exu_cg` 均命中 102/102 bins，functional/group coverage 均为 100.00%。
独立恢复运行 p3 结果为 `EXU_FEATURE_TEST_PASS pass=493 fail=0`。

### 3.2 RV64 MUL 独立配置用例

| Case ID | DUT配置 | Feature 对应 | Stimulus 与 corner | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-MUL-RV64-MUL | `XLEN=64` | F-MUL-12 | 两个非对称64位操作数 | 完整低64位、rd、commit、完成后valid清除 | PASS |
| TC-MUL-RV64-MULW | `XLEN=64` | F-MUL-13 | `0x80000001 × 3` | 结果为`0xffffffff80000003` | PASS |
| TC-MUL-RV64-MULH-SIGN | `XLEN=64` | F-MUL-14 | 负×正、正×负、负×负 | 三种结果的高64位分别与128位参考值一致 | PASS |
| TC-MUL-RV64-MULHSU | `XLEN=64` | F-MUL-14 | `-2 × UINT64_MAX` | 高64位为`0xfffffffffffffffe` | PASS |
| TC-MUL-RV64-MULHU-BP | `XLEN=64` | F-MUL-14～15 | 两个`UINT64_MAX`且暂停写回两周期 | 高64位、valid、rd、commit保持，恢复后消费 | PASS |
| TC-MUL-RV64-RESET | `XLEN=64` | F-MUL-16 | MUL迭代三个周期后复位 | 请求取消、valid清零、ready恢复 | PASS |
| TC-MUL-RV64-INVALID | `XLEN=64` | F-MUL-17 | 非零操作数且`op=0000` | 零结果及正确rd、commit | PASS |
| TC-MUL-RV64-SLOW-SELECTOR | `XLEN=64`、默认迭代 | F-MUL-13 | 强制一次慢速 MULW 选择，验证 `select_result64` 的 32-bit 符号扩展 | 结果为`0xffffffff80000003`，并恢复 ready/valid | PASS-COV，计入最终raw union |
| TC-MUL-RV64-STATE-DEFAULT | `XLEN=64`、默认迭代 | F-MUL-16 | 驱动非法状态值后时钟推进 | valid 清零且状态回到 idle | PASS-COV，计入最终raw union |
| TC-MUL-RV64-SEGMENTED | `XLEN=64`、`USE_SEGMENTED_RV64=1` | F-MUL-12～18 | 复用上述全部操作、符号组合、写回暂停和复位场景 | 55项检查全部通过，64位行累加代码命中 | PASS |
| TC-MUL-AREA-RECOVERY | `XLEN=32`、`AREA_OPT=1` | F-MUL-19 | 首个时钟前保持复位无效，随后正常复位并执行MUL | 恢复赋值命中，7项检查全部通过 | PASS |
| TC-MUL-RV32-SINGLE | `XLEN=32`、`SINGLE_CYCLE_RV32=1` | F-MUL-20 | MULW 选择和 `op=0000` 无效选择 | 323 与零结果分别正确 | p3/p4/p5均PASS，各2/2 |

三个 profile 的默认迭代结果均为 `COV_CASE_PASS module=mul_rv64 pass=61
fail=0`；`mul` 模块 raw line 为215/237=90.72%，condition为48/50=96.00%，
toggle为2456/2466=99.59%，FSM为4/4=100%，branch为49/56=87.50%。
分段配置结果为`COV_CASE_PASS module=mul_rv64_segmented pass=55 fail=0`；
`mul`模块raw line为193/227=85.02%。面积配置恢复结果为
`COV_CASE_PASS module=mul_area_recovery pass=7 fail=0`，`mul`模块
raw line为116/131=88.55%。新增参数默认值为0，默认RV64迭代实现不变。
四个独立配置保留各自的原始统计。RV64数据库不导入RV32 SoC参考设计，
RV32面积恢复和单周期选择数据通过`mul`模块名称导入；四个配置都写入
multi版本。

### 3.3 叶子模块定向用例

| Case ID | DUT | Feature 对应 | Stimulus 与 corner | Scoreboard/通过条件 | 2026-08-03 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-UNIT-GPR-RW | `gpr` | F-GPR-01 | x1～x31 唯一模式、双读口 | 两端口逐地址比较 | PASS |
| TC-UNIT-GPR-RAW | `gpr` | F-GPR-02 | 同周期 read/write 同地址 | 读口返回新写值 | PASS |
| TC-UNIT-GPR-X0 | `gpr` | F-GPR-03 | 向 x0 写全 1 | 两读口恒 0 | PASS |
| TC-UNIT-RVC-DIRECTED | `rvc_decompressor` | F-RVC-01 | 9个代表编码；`16'h2085`分别检查RV64 C.ADDIW和RV32 C.JAL | 与期望32-bit指令比较；RV32 C.JAL结果为`32'h060000ef` | PASS，计入65545项 |
| TC-UNIT-RVC-EXHAUSTIVE | `rvc_decompressor` | F-RVC-02 | `ENABLE_RV64=0/1`两个实例均遍历0x0000～0xffff | 两个参数配置均完成全编码枚举；p3/p4/p5各`COV_CASE_PASS pass=65545 fail=0`，最终源码line 67/67 | PASS |
| TC-UNIT-PLIC-EMPTY | `plic_priority_arbiter` | F-PLICARB-01 | 无 request | valid=0 | PASS |
| TC-UNIT-PLIC-WINNER | `plic_priority_arbiter` | F-PLICARB-01～02 | single、8 winner、all request | software max-priority model | PASS |
| TC-UNIT-PLIC-TIE | `plic_priority_arbiter` | F-PLICARB-03 | 同优先级多 request | 最低 ID 获胜 | PASS |
| TC-UNIT-PLIC-RANDOM | `plic_priority_arbiter` | F-PLICARB-01～03 | 64 个随机事务 | 每项与参考模型比较 | PASS |
| TC-PLIC-PARAM17 | `plic_priority_arbiter` | F-PLICARB-04 | `NUM_SOURCES=17`、source16、tie、clear | source16 可获胜；tie 选 source0；clear 后 invalid | PASS |

三个正式 UVM leaf test 均为 functional 100.00%、
`UVM_ERROR=0`、`UVM_FATAL=0`；参数化用例输出
`PLIC_PARAMETER_TEST_PASS`。

### 3.4 按模块独立的 coverage 用例

以下七组用例各自编译，不共用顶层 testbench 或测试日志。

#### 3.4.1 `reg_wb_fifo` case list

| Case ID | DUT配置 | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-WBFIFO-DEPTH1-CONCURRENT | `FIFO_DEPTH=1` | F-WBFIFO-01 | 先填满，再同拍 push/pop，最后 pop | 新 data/rd/commit ID 保留，最终 empty | PASS，11项自检的一部分 |
| TC-WBFIFO-DEPTH2-CONCURRENT | `FIFO_DEPTH=2` | F-WBFIFO-02 | 写满、单独 pop、再次写满、full 状态同拍 push/pop、连续排空 | head/tail 顺序、full/empty 和保留数据正确 | PASS，11项自检的一部分 |

#### 3.4.2 `ifu_axi_master` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-IFAXI-AR-REQUEST | F-IFAXI-06 | `pc_i=0x8000_0000` 且 ARREADY=1 | ARVALID=1，ARADDR等于当前 PC | PASS，6项自检的一部分 |
| TC-IFAXI-RRESP-ERROR | F-IFAXI-05 | 注入一次 `RRESP=SLVERR` | `read_resp_error_o`置位并保持 | PASS，6项自检的一部分 |
| TC-IFAXI-FIFO-SIMULTANEOUS | F-IFAXI-07 | 连续发出两个读请求；先暂停接收第一个响应，再在第二个响应到达时解除暂停 | `inst_fifo_op=2'b11`，同周期push/pop后占用数保持为1，line 371、392～394命中 | PASS，6/6 |

#### 3.4.3 `dispatch_pipe` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-DPIPE-HOT-STALE | F-DPIPE-04 | 先寄存hot-cache hit，再暂停Dispatch并更新metadata | 旧hit被抑制，stale状态置位，line 522命中 | PASS，3/3 |

#### 3.4.4 `dispatch` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-DSP-LSU-DELAYED | F-DSP-05 | 从普通LSU bypass端口提交valid和commit ID | 延迟一个周期后的valid和commit ID正确 | p3/p4/p5均PASS，各2/2 |
| TC-DSP-DTCM-BYPASS | F-DSP-03、06 | 提交DTCM bypass completion | commit ID正确 | p3/p4/p5均PASS，各1/1 |
| TC-DSP-AGU-FORWARD | F-DSP-06 | 分别提交ALU与LSU AGU forward数据 | 两个valid和两个data均正确 | p3/p4/p5均PASS，各4/4 |
| TC-DSP-WAIT-WAKEUP | F-DSP-06 | 在wait-slot中写入相同wakeup数据 | RS1/RS2数据和ready均正确 | p3/p4/p5均PASS，各4/4 |
| TC-DSP-HDU-SIDECAR | F-DSP-06 | 读取HDU sidecar的RS1/RS2 ID | 两个sidecar ID均正确 | p4/p5 PASS，各2/2；p3不生成该参数路径 |

#### 3.4.5 `hdu` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-HDU-ROLLBACK | F-HDU-04 | 分别建立LSU与MUL owner，再触发`flush_pop_i` | 两类one-hot owner的安装与清除均正确 | p3/p4/p5均PASS，各4/4 |
| TC-HDU-LSU-REALLOC | F-HDU-05 | 建立LSU owner后执行新ALU allocation | 旧LSU one-hot owner清除 | p3/p4/p5均PASS，各2/2 |
| TC-HDU-HELD-RS2 | F-HDU-06 | `held_rs2_alloc_match_i=1`并提交一次ALU allocation | held-rs2响应清除，slot 2与slot 3分别产生正确one-hot值 | p3/p4/p5均PASS，各3/3 |

#### 3.4.6 `sbpu` case list

| Case ID | DUT配置 | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-SBPU-RAS-DEPTH2 | `ENABLE_C=0`、`BPU_RAS_DEPTH=2` | F-SBPU-04 | 两条JAL依次压入返回地址，再执行两条`JALR x0, 0(x1)` | 首次压入非空、第二次压入置满；两次return依次预测新项和旧项；两次弹出后为空，line 520～522、524命中 | PASS，12/12 |

#### 3.4.7 performance probe case list

| Case ID | DUT | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-PERF-PROBE | `exu_mul_perf_probe`、`exu_lsu_perf_probe` | F-PERF-01 | `+lsu_dbg`；MUL两次请求及back-to-back接收；LSU 1/2/3/4/5+周期响应、读FIFO满、ARREADY等待、store同字/异字阻塞、写响应和pending-store溢出 | 20个probe计数器与参考值逐项相等 | p3/p4/p5均PASS，各20/20；module-definition line 87/87 |

### 3.5 IFU、IDU、Dispatch、EXU 与 CSR 聚焦用例

聚焦 test 证明目标模块在真实整核中被激活；功能正确性仍由同一程序的
`tohost`、UVM summary 和 Spike 差分判定，不能用一次 activity hit
替代结果检查。

| Case ID | Test class/镜像 | 主要 RTL 模块 | 详细检查内容 | Activity 门槛 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-IFU-SEQ | `alkaid_ifu_test` / branch_jump | `ifu`、`ifu_ifetch`、`ifu_axi_master`、`ifu_pipe` | 复位取指、顺序推进、AXI response 与 PC/指令对应 | 至少一条 dispatch/commit | PASS-DIFF |
| TC-IFU-BRANCH | 同上 | IFU、BRU、`ctrl` | 六类 branch、JAL/JALR、loop、call/return 和 redirect flush | branch family 被执行 | PASS-DIFF |
| TC-IFU-STALL | `alkaid_dispatch_test` / random | IFU FIFO、`inst_reserve_stack` | 后端 dependency stall 时保持前端并按序恢复 | ≥8 GPR writes | PASS-DIFF |
| TC-IDU-DECODE | `alkaid_idu_test` / arithmetic | `idu`、`idu_decode`、`idu_id_pipe` | OP/OP-IMM、immediate、rs/rd、执行单元选择 | 至少一条 OP/OP-IMM | PASS-DIFF |
| TC-DSP-ISSUE | `alkaid_dispatch_test` / random | `dispatch`、`dispatch_logic`、`dispatch_pipe` | mixed ALU/branch/load/store、payload 与 commit ID | ≥8 GPR writes | PASS-DIFF |
| TC-HDU-DEPENDENCY | 同上 | `hdu`、IRS、bypass | RAW/WAW、load-use、长延迟等待和解除 | dependency traffic | PASS-DIFF |
| TC-ALU-SYSTEM | `alkaid_alu_test` / arithmetic | dispatch ALU path、`exu_alu`、WBU | base RV32I arithmetic、shift、compare 和 x0 | 至少一条 non-M ALU | PASS-DIFF |
| TC-MULDIV-SYSTEM | `alkaid_muldiv_test` / arithmetic | `exu_mul`、`mul`、`exu_div`、`div` | 八条 RV32M、busy/ready、写回 | 至少一条 M instruction | PASS-DIFF |
| TC-LSU-SYSTEM | `alkaid_lsu_test` / load_store | `agu`、`exu_lsu`、D-AXI、WBU | 五类 load、三类 store、signedness、byte lane 和 dependency | load/store 各至少一次 | PASS-DIFF |
| TC-CSR-SYSTEM | `alkaid_csr_clint_test` / CSR | `exu_csr_unit`、`csr`、CSR WBU | CSRRW/CSRRS/CSRRC 及 immediate form、machine CSR | 至少一条 SYSTEM/CSR | PASS-DIFF |
| TC-CSR-LINE-WRITE | CSR 生成器定向 stream | `csr` storage enable | 对 MCOUNTINHIBIT、MTVAL、MIP 执行零值 CSRRW | 三个 DFF load-enable line 命中 | PASS-DIFF/PASS-COV |

### 3.6 WBU 用例

| Case ID | Test class/镜像 | DUT | 详细检查内容 | Activity 门槛 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-WBU-SYSTEM | `alkaid_wbu_test` / arithmetic | `wbu`、GPR | ALU/MUL/DIV completion、FIFO 和 GPR write | 至少一次 GPR write | PASS-DIFF |

### 3.7 CPU 核心用例

| Case ID | Test class/镜像 | DUT | 详细检查内容 | Activity 门槛 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-CORE-E2E | `alkaid_core_system_test` / 五个基础程序 | `core_top` 全流水 | `tohost=1`、无 PC stuck、最终 32 GPR | ≥16 commits | PASS-DIFF |

### 3.8 riscv-dv 与 Spike 差分用例

| Case ID | 生成用例 | 主要 feature | 默认 iterations | 当前合并 VDB 输入 | 结果 |
| --- | --- | --- | ---: | --- | --- |
| TC-DV-ARITH | `alkaid_arithmetic` | RV32IM arithmetic、shift、compare、M extension、numeric corner | 4 | seed 1 的 1 个实例 | PASS，32/32 GPR |
| TC-DV-RANDOM | `alkaid_random` | mixed arithmetic、branch、load/store、dependency、loop | 8 | seed 1 的 1 个实例 | PASS，32/32 GPR |
| TC-DV-BRANCH | `alkaid_branch_jump` | 六类 branch、JAL/JALR、loop、subroutine return | 6 | seed 1 的 1 个实例 | PASS，32/32 GPR |
| TC-DV-LSU | `alkaid_load_store` | aligned byte/halfword/word load/store | 6 | seed 1 的 1 个实例 | PASS，32/32 GPR |
| TC-DV-CSR | `alkaid_csr` | stable machine CSR RMW 和定向 storage-enable；生成器排除 MUL/DIV 长延迟指令 | 4 | seed 1 的 1 个实例 | PASS，32/32 GPR |
| TC-DV-LSU-STRESS | `alkaid_load_store_stress` | 3000 instructions、4 subprograms、LSU hazard/WAW | 2 | 不纳入本次 13-VDB 默认 merge | 历史 seed 20260730 PASS |
| TC-DV-RANDOM-STRESS | `alkaid_random_stress` | 4000 instructions、4 subprograms、mixed hazard/loop | 2 | 不纳入本次 13-VDB 默认 merge | 历史 seed 20260731 PASS |

每个基础程序的判定链为：生成汇编 → GCC/objcopy → Spike
`--log-commits` → RTL 执行至 `tohost` → 检查 `tohost=1` → 提取 RTL
32 个 GPR 最终值 → 与 Spike 最终值逐字比较。

### 3.9 当前仍需补充的定向用例

| Gap Case ID | 目标模块 | 缺少的场景 | 对 99.5% line 门禁的影响 | 建议实现 |
| --- | --- | --- | --- | --- |
| TC-GAP-LSU-ERROR | `exu_lsu` | AXI RRESP/BRESP error 功能反应 | 对当前已审核可执行 line 无影响 | EXU响应器注入读写错误并检查完成与错误状态 |
| TC-GAP-BPU-LEGACY | `sbpu` | BHT、loop、correlation和JALR target cache状态；固定宽度深度2 RAS已验收 | 不属于默认配置 denominator | 单独legacy-BPU elaboration和predictor reference model |
| TC-GAP-BPU-ENH | `enhanced_bpu` | BTB/gshare/TAGE/RAS 内部训练 | 不属于默认配置 denominator | 单独 enhanced-BPU elaboration 和 trace scoreboard |
| TC-GAP-CLINT | `clint`/`clint_swi` | software/timer/external interrupt、MMIO 和 MRET | 不属于 functional-core line scope | system interrupt image 与 AXI MMIO sequence |
| TC-GAP-PLIC | `plic`/`plic_top` | register map、AXI bridge、mask→winner→vector | 不属于 functional-core line scope | 完整 PLIC module environment；保留已通过的 arbiter test |

### 3.10 PIPELINE_STAGES=3/4/5 矩阵用例

矩阵用例使用相同的程序定义，但每个 profile 都重新编译 RTL、UVM
package、`simv` 和 VDB。每个 profile 的系统回归包含 5 个基础差分用例和
8 个聚焦 UVM 用例，共 13 个 test VDB；所有基础程序均要求
`tohost=1`、`UVM_ERROR=0`、`UVM_FATAL=0` 和 32/32 GPR 签名一致。

| Case ID | 配置/命令 | 主要 feature | 检查内容 | 结果 |
| --- | --- | --- | --- | --- |
| TC-PIPE-P3-SYSTEM | `PIPELINE_STAGES=3`；`riscv_dv_regress.py --pipeline-stages 3` | F-PIPE-01～02、F-CORE-01～05 | 五个 riscv-dv 基础程序、IFU/IDU/Dispatch/ALU/MULDIV/LSU/CSR/WBU 聚焦 test；Spike 差分 | PASS，5/5 基础程序 32/32，8/8 聚焦；`retire_cg=97.98%` |
| TC-PIPE-P4-SYSTEM | `PIPELINE_STAGES=4`；`riscv_dv_regress.py --pipeline-stages 4` | F-PIPE-01、03、F-CORE-01～05 | 与 p3 相同的系统 case set，检查四段 branch/dependency 路径 | PASS，5/5 基础程序 32/32，8/8 聚焦；`retire_cg=100%` |
| TC-PIPE-P5-SYSTEM | `PIPELINE_STAGES=5`（默认）；`riscv_dv_regress.py --pipeline-stages 5` | F-PIPE-01、04、F-CORE-01～05 | 与 p3/p4 相同的系统 case set，检查五段 lookahead/写回路径 | PASS，5/5 基础程序 32/32，8/8 聚焦；`retire_cg=100%` |
| TC-PIPE-MODULE-MATRIX | `make -f verif/Makefile pipeline-module-coverage` | F-PIPE-01～04 及全部模块 feature | 对p3/p4/p5分别执行leaf、EXU、六个directed module、RV64 MUL默认/分段、RV32面积恢复、RV32单周期选择、RVC双参数和performance probe用例；VDB按profile隔离 | 三个profile的multi VDB已生成，并作为`merge_all`输入 |
| TC-PIPE-SYSTEM-MATRIX | `make -f verif/Makefile pipeline-system-coverage` | F-PIPE-02～05 | 逐 profile 合并 13 个 system test VDB，排除 `pipeline_cg` 后执行 group gate | p3 raw `retire_cg=97.98%`，p4/p5 raw `retire_cg=100%`；profile bins 单独记录 |
| TC-PIPE-MATRIX-COVERAGE | `make -f verif/Makefile pipeline-coverage` | F-PIPE-05、F-COV-MERGE-ALL、F-COV-MERGE-SOC | 先生成每profile raw/module VDB，再分别执行`merge_soc`和`merge_all`；`merge_all`使用raw `code_union`，`merge_soc`保存profile-local waiver report | `merge_all` raw module-definition line 1939/1939，group 263/263，均为100%，无waiver |
| TC-RTL-SCOPE-AUDIT | 最终`merge_all`前执行source inventory核对 | F-COV-RTL-SCOPE | 对照编译文件清单、第三方perip排除清单和VDB `modinfo.txt`，确认全部自研 RTL 均在最终 VDB，且包含`rtl/perips/perip_top.sv` | source inventory记录尚待写入最终manifest；在完成前，不把当前line百分比表述为全部自研 RTL 覆盖率 |
| TC-MERGE-ALL | `make -f verif/Makefile merge_all` | F-COV-RTL-SCOPE、F-COV-MERGE-ALL、F-PIPE-05 | source inventory通过后读取p3/p4/p5的`module_system_multi.vdb`，检查profile metadata、源码版本、VDB完整性，再执行URG `code_union` | 不读取`.el`、`.elfilelist`、`-excl_propagation`或`-excl_strict`；现有raw module-definition line 1939/1939、group 263/263为已声明层级结果，最终全自研 RTL 结果还需source inventory记录 |
| TC-MERGE-SOC | `make -f verif/Makefile merge_soc` | F-COV-MERGE-SOC | 每个profile单独编译`alkaid_soc_top` reference，导入兼容模块；六个code metric模板生成的`.el`通过`.elfilelist`配合`-excl_propagation -excl_strict`生成raw、审计和waived报告 | p3/p4/p5已保留line raw/waived结果；其他metric逐项读取各自报告，不把line 100%写作其他metric 100%；该结果不是`merge_all`结果 |
| TC-WAIVER-AUDIT | `merge_module_system_coverage.py --variant soc`、`merge_pipeline_coverage.py --mode all` | F-COV-WAIVER-AUDIT | 从当前 SoC raw report 为每个code metric生成waiver，逐项检查补充module case、其他profile原始报告及`no_matching_objects`；最终 raw union 不加载 waiver | 目标均有原因、case和metric审计；配置关闭项才允许排除；可达功能、缺失 VDB、未匹配未记录或覆盖率失败不得生成通过 waiver |

`TC-DV-CSR` 的生成器在本矩阵中显式排除 MUL/DIV 长延迟指令，以避免把
算术流水路径的时序差异误判成 CSR 行为差异。CSR case 仍覆盖 machine CSR
RMW、counter/storage-enable 和 Spike 最终签名；MUL/DIV 由
`TC-DV-ARITH`、`TC-MULDIV-SYSTEM`、`TC-EXU-MUL-*` 和独立 MUL profile
用例验收。

## 4. 覆盖率结果

### 4.1 2026-08-03 当前结果

下表中的独立模块数字来自各自原始VDB；SoC和矩阵数字来自2026-08-03的
最终报告。`merge_all`使用p3/p4/p5的raw `code_union`，不加载waiver。
`report_line`的Total Coverage Summary包含testbench实例，源码门禁使用
Total Module Definition Coverage Summary；`report_multi`的group统计单独检查。

| 后端/范围 | line | 覆盖率调整 | 其他原始代码覆盖率 | 功能覆盖率 |
| --- | ---: | --- | --- | ---: |
| Synopsys/URG，EXU full-feature 顶层环境 | 96.13% | 无 | condition 82.12%，toggle 63.90%，FSM 64.29%，branch 89.68% | 102/102 bins，100.00% |
| Synopsys/URG，RV64 MUL默认迭代配置的`mul`模块 | **215/237 = 90.72%** | 无 | condition 96.00%，toggle 99.59%，FSM 100.00%，branch 87.50% | p3/p4/p5各61/61项自检通过 |
| Synopsys/URG，RV64 MUL分段配置的`mul`模块 | **193/227 = 85.02%** | 无 | condition 74.07%，toggle 96.62%，FSM 71.43%，branch 71.70% | 55/55项自检通过 |
| Synopsys/URG，RV32 MUL面积配置的`mul`模块 | **116/131 = 88.55%** | 无 | condition 55.00%，toggle 20.44%，FSM 46.15%，branch 61.54% | p3/p4/p5各7/7项自检通过 |
| Synopsys/URG，RV32 MUL单周期选择配置的`mul`模块 | **50/53 = 94.34%** | 无 | condition 50.00%，toggle 11.01%，branch 53.85% | p3/p4/p5均2/2项自检通过 |
| Synopsys/URG，RVC双参数配置的`rvc_decompressor` | **67/67 = 100.00%** | 无 | branch 48/48 = 100.00% | p3/p4/p5各65545项自检通过 |
| Synopsys/URG，performance probe配置 | **87/87 = 100.00%** | 无 | branch 42/42 = 100.00% | p3/p4/p5各20项自检通过 |
| Synopsys/URG，merge_soc p3产品实例raw/waived | raw **810/866 = 93.53%**；waived **810/810 = 100.00%** | 56个p3 profile-local源码行目标 | line结果；condition、branch、FSM、toggle、assertion按各自`.el`报告，不以line结果推断；module-definition raw **722/778 = 92.80%**，waived **722/722 = 100.00%** | waiver不参与`merge_all` |
| Synopsys/URG，merge_soc p4产品实例raw/waived | raw **1047/1117 = 93.73%**；waived **1047/1047 = 100.00%** | 70个p4 profile-local源码行目标 | line结果；condition、branch、FSM、toggle、assertion按各自`.el`报告，不以line结果推断；module-definition raw **979/1049 = 93.33%**，waived **979/979 = 100.00%** | waiver不参与`merge_all` |
| Synopsys/URG，merge_soc p5产品实例raw/waived | raw **1108/1178 = 94.06%**；waived **1108/1108 = 100.00%** | 70个p5 profile-local源码行目标 | line结果；condition、branch、FSM、toggle、assertion按各自`.el`报告，不以line结果推断；module-definition raw **1021/1091 = 93.58%**，waived **1021/1021 = 100.00%** | waiver不参与`merge_all` |
| Synopsys/URG，merge_all report_line全部实例 | **3280/3561 = 92.11%** | 无 | 包含testbench实例，非源码门禁分母 | module-definition **1939/1939 = 100.00%** |
| Synopsys/URG，merge_all report_multi全部配置 | **6794/8298 = 81.88%** | 无 | condition 64.78%，toggle 48.66%，FSM 22.02%，branch 70.74% | group **263/263 = 100.00%** |
| 普通 Verilator，core RTL | 235/301 = 78.07% | 无 | branch 79.52%，expr 90.97%，toggle 67.34% | 与 VDB 分开报告 |
| UVM package + Verilator，core RTL | 235/301 = 78.07% | 无 | branch 79.52%，expr 90.97%，toggle 67.34% | 与 VDB 分开报告 |

本表的`merge_all`数值对应当前报告层级。最终VDB扩大到全部自研 RTL 后，
必须先完成`TC-RTL-SCOPE-AUDIT`，再重新采集并报告最终范围的统计；不得把
本表中仅覆盖`u_core`和指定模块树的数字替代该统计。

URG 合并流程：

| Stage | 输入 | 输出 |
| --- | --- | --- |
| SoC RTL reference | 编译`deps/hardware-level/src/alkaid/rtl/`中的全部自研 RTL，顶层为`alkaid_soc_top`，执行0 ps参考运行；第三方perip按文件清单排除，`perip_top.sv`保留 | `soc_reference_merged.vdb`；source inventory待核对 |
| first-stage system | system `compile.vdb` + manifest 精确列出的 13 个 passing `test.vdb` | `system_merged.vdb` |
| first-stage EXU | EXU `compile.vdb` + full-feature与LSU状态恢复两个`test.vdb` | `exu_merged.vdb` |
| first-stage leaf | unit `compile.vdb` + GPR/RVC/PLIC arbiter 三个 passing `test.vdb` | `unit_merged.vdb` |
| first-stage directed | 六个模块分别合并各自的 `compile.vdb` 与 passing `test.vdb` | 六个 `directed_*_merged.vdb` |
| first-stage multiplier | RV64默认迭代、RV64分段、RV32面积恢复、RV32单周期选择分别合并`compile.vdb`与`test.vdb` | 四个`multiplier_*_merged.vdb` |
| first-stage RVC | `rvc_rv64`的`compile.vdb`与`test.vdb`；同一testbench实例化RV32/RV64两个参数配置 | `rvc_rv64_merged.vdb` |
| first-stage performance probe | `perf_probe`的`compile.vdb`与`test.vdb` | `perf_probe_merged.vdb` |
| SoC final import | 以SoC RTL reference为起点，按`core_top`、`exu_mul`和定向DUT名称依次执行URG `-flex_merge reference -map` | `module_system_union_rv32_single.vdb`、report、manifest |
| SoC waiver | 从当前原始报告为line、condition、branch、FSM、toggle、assertion分别生成`.el`；汇总到`.elfilelist`，以`-excl_propagation -excl_strict`检查；没有对应对象的metric不创建空`.el`，但记录`no_matching_objects` | `soc_*_waivers.el`、`soc_line_waivers.elfilelist`、metric审计、`report_waived` |
| SoC waiver refresh | 已有`module_system_union_rv32_single.vdb`；执行`module-system-waiver-refresh`，raw line和module-definition line最低值均为0 | 仅重建raw/waived报告、metric-specific waiver和审计；不运行仿真，不重建first-stage或SoC union VDB | 当前profile的`report`、`report_waived`、`.elfilelist`和审计记录 |
| multi union | system、EXU、leaf、六个模块测试、四个MUL配置、RVC双参数配置和performance probe执行URG `-flex_merge code_union` | `module_system_multi.vdb`、`report_multi`、`manifest_multi.json` |

`module-system-waiver-refresh`的最低值为0仅用于保留已有产品 SoC raw报告的
原始分母，避免raw结果阻止waiver和审计报告重建。该命令不重新执行任何case，
也不生成或替换VDB；`merge_all`仍读取全部profile的raw multi VDB，并保持
line和function/group的既有门禁，绝不读取refresh产生的`.el`或`.elfilelist`。

SoC VDB的唯一顶层为`alkaid_soc_top`，其模块与源文件数随profile
elaboration变化。p3、p4、p5分别从当前原始报告选择56、70、70个配置关闭
的line目标；载入各自metric-specific `.elfilelist`后，实例与模块定义line
均为100%。三个profile的
raw实例和模块定义line分别为810/866、722/778；1047/1117、979/1049；
1108/1178、1021/1091，原始分母始终保留。

multi VDB不使用waiver，保留各 profile 的测试顶层、模块定义和源文件；
四个MUL配置、RVC双参数配置和performance probe均单独保留，覆盖数据只
通过 raw `code_union` 合并。
RV64默认迭代顶层为`mul_rv64_tb`，分段顶层为
`mul_rv64_segmented_tb`，两项数据均成功写入且没有instance mismatch。

### 4.2 SoC metric-specific waiver明细

每个`.el`只调整本 metric 的 coverage object，不删除RTL，也不忽略整个
模块或信号。对同一源码行，line、condition、branch、FSM、toggle、assertion
分别从当前 SoC raw VDB 的`-dump full_exclusions`模板筛选可排除对象；存在对象时
生成对应`.el`。已生成的文件由`soc_line_waivers.elfilelist`装入同一次URG报告，固定传入
`-excl_propagation -excl_strict`。p3当前line清单有56个源码行目标；p4/p5各
有70个目标和53个基础块，其中包含由`PIPELINE_STAGES`常量关闭的P3专用功能。

metric审计逐个记录目标数、已写入对象数和未匹配对象数。目标源码行在某个
metric没有可排除对象时，该项必须写为`no_matching_objects`，并且不创建空
`.el`；不能通过复制line对象、手工缩小分母或未审计的文件缺失来掩盖。
`-excl_propagation`只处理
line关联的 condition/branch；FSM、toggle和assertion仍以各自模板和审计结果为准。
group/function不在`.elfilelist`中，也不受任何 waiver 影响。

本次同源码行其他 code metric 的实测结果如下。所有数字来自每个profile的
`report/dashboard.txt`与`report_waived/dashboard.txt`；前者不加载waiver，
后者加载`-elfilelist`、`-excl_propagation`和`-excl_strict`。

| Profile | condition raw -> waived | branch raw -> waived | FSM raw -> waived | toggle raw -> waived | assertion raw -> waived |
| --- | --- | --- | --- | --- | --- |
| p3 | 3386/4328 -> 3386/4324 | 843/1030 -> 843/996 | 395/972 -> 395/972 | 40941/65090 -> 40941/65090 | 0/0 -> 0/0 |
| p4 | 3661/4772 -> 3661/4755 | 901/1139 -> 901/1099 | 403/985 -> 403/985 | 45319/67766 -> 45319/67766 | 0/0 -> 0/0 |
| p5 | 3995/4905 -> 3995/4888 | 1029/1218 -> 1029/1178 | 403/985 -> 403/985 | 48329/71122 -> 48329/71122 | 0/0 -> 0/0 |

p3由line `.el`的`-excl_propagation`对同一源码行的condition和branch对象
生效；p4/p5除line对象外还生成condition `.el`。FSM、toggle和assertion的
审计均为`no_matching_objects`，因此不创建对应`.el`，统计保持不变。上述
结果只说明各metric分母的实际变化，不表示condition、branch、FSM、toggle或
assertion已达到100%。

| 模块与源码行 | 涉及功能与信号 | SoC版本未命中的原因 | multi原始报告 |
| --- | --- | --- | --- |
| `exu_alu` 650～654 | RV64 word位计数与循环移位选择；`word_res32`、`word_clz_res`、`word_ctz_res`、`word_cpop_res`、`word_rol_res`、`word_ror_res` | 产品SoC使用XLEN=32，译码器不会提交RV64 word类选择值 | EXU全功能测试从公开输入提交相应选择值，5/5 PASS |
| `exu_alu` 736～737、798 | CLZ、CTZ、CPOP结果选择；`normal_bitcount_res`、`normal_result_family`、`normal_res` | 产品SoC关闭Zbb，不会提交位计数结果选择值 | EXU全功能测试启用Zbb并执行三种结果，3/3 PASS |
| `exu_alu` 748～761 | Zba、Zbb、Zbs扩展结果；`normal_rare_res`及ANDN、SEXT_H、ZEXT_H、BSET、BEXT、BCLR、BINV、ORN、XNOR、SEXT_B、ORC_B、REV8、ROL、ROR结果 | 产品SoC关闭Zba、Zbb和Zbs，不会提交这些扩展选择值 | EXU全功能测试启用扩展并执行全部结果，14/14 PASS |
| `exu_lsu` 797～802 | 非对齐load第二拍保存；`split_load_first_data_q`、`split_load_second_data_q`、`split_load_index_q`、`split_load_type_q`、`split_load_rd_addr_q`、`split_load_commit_id_q` | 产品SoC关闭`ENABLE_MISALIGNED_DATA`，不会产生第二拍保存事件 | EXU全功能与LSU状态恢复测试启用非对齐访存，6/6 PASS |
| `exu_lsu` 1350、1352 | hot-cache与非对齐load写回选择；`current_reg_wdata`、`hot_load_data`、`split_load_result` | 产品SoC关闭`ENABLE_LSU_HOT_CACHE`和`ENABLE_MISALIGNED_DATA`，只选择普通load数据 | EXU全功能测试执行两种补充选择，2/2 PASS |
| `exu_lsu` 1423、1425～1428、1433～1436、1438 | 输入请求FIFO独立push与pop；`input_fifo_wr_ptr`、`input_fifo_rd_ptr`、`input_fifo_count`、`input_fifo_empty`、`input_fifo_full` | 产品SoC的固定DTCM响应及当前系统激励不产生独立反压所需的两类FIFO状态 | LSU状态恢复测试控制请求与响应时序，10/10 PASS |
| `exu_lsu` 1541～1542 | 写FIFO第二项数据和字节使能；`write_fifo1_data`、`write_fifo1_strb` | 产品SoC的固定DTCM写响应不会使请求积累到第二项 | LSU状态恢复测试施加写通道反压，2/2 PASS |
| `exu_lsu` 1559～1561、1565～1567、1571～1572 | 写FIFO独立及同时push/pop；`write_fifo_wr_ptr`、`write_fifo_rd_ptr`、`write_fifo_count` | 产品SoC的固定DTCM写通道不产生三类反压时序组合 | LSU状态恢复测试分别执行push、pop和同时push/pop，8/8 PASS |
| `exu_lsu` 1588～1589、1593～1594 | 待处理写响应计数；`write_resp_count`、`write_addr_fire`、`write_resp_fire` | 产品SoC的固定DTCM响应不产生地址接收与响应返回分离的状态 | LSU状态恢复测试独立控制地址接收和响应返回，4/4 PASS |
| p3当前合计 | `core_top` 2项、`exu_alu` 21项、`exu_lsu` 33项 | 仅用于p3 SoC line报告 | 不载入waiver的最终raw union负责所有配置执行检查 |
| p4/p5专用项 | `core_top` 542～548、`dispatch` 875/877～879、`exu_mul` 252～255 | P3专用同步陷阱保持、直接请求消费与RV32单周期乘法票据在P4/P5由参数关闭 | P3原始报告提供执行记录；仅用于P4/P5 SoC视图 |

- SoC原始报告不载入`.el`或`.elfilelist`，p3/p4/p5分别保留各自的raw实例和
  模块定义分母。
- SoC Verdi和URG waived视图只在当前profile载入metric-specific
  `.elfilelist`，并传递`-excl_propagation -excl_strict`。当前已列出的
  810/810和722/722、1047/1047和979/979、1108/1108和1021/1021均为line
  结果；condition、branch、FSM、toggle、assertion的结果必须独立读取各自
  报告，不将line的100%扩展为其他metric的100%。
- 单profile multi报告不使用waiver，也不要求覆盖其他profile的专用分支；
  p3/p4/p5的单profile group分别为259/263、261/263、261/263，最终
  `merge_all`以不加载`.el`的三profile raw `code_union`检查模块定义line和
  group均为100%。
- `soc_line_waivers.json`为每个目标保存功能、受影响信号、SoC未命中原因和
  补充执行记录；最终矩阵manifest已记录raw union结果。

### 4.3 可执行未命中 point 检查

| 模块 | 产品默认未命中源码行 | 检查结果 |
| --- | ---: | --- |
| `exu_alu` | 22 | EXU全功能与恢复运行均命中 |
| `exu_lsu` | 32 | split load、hot cache、队列反压和恢复运行命中 |
| `exu_mul` | 14 | 乘法本地buffer用例命中 |
| `reg_wb_fifo` | 6 | depth1同周期push/pop用例命中 |
| `ifu_axi_master` | 4 | 普通 AXI 读地址请求、错误响应和 FIFO 同周期入队/出队用例命中 |
| `dispatch_pipe` | 1 | hot-cache stale用例命中 |
| `dispatch` | 1 | LSU延迟token用例命中 |
| `hdu` | 1 | held rs2 allocation用例命中 |
| `sbpu` | 4 | 固定宽度、深度2 RAS用例命中 |
| `mul` | 3 | RV32面积配置恢复用例命中 |
| p3 profile 合计 | 88 | 88/88 PASS |
| p4 profile 合计 | 104 | 104/104 PASS |
| p5 profile 合计 | 93 | 93/93 PASS |
| `merge_all`当前模块定义 | 1939 | 1939/1939；无waiver，当前已声明层级的所有profile raw union已覆盖；全自研 RTL source inventory尚待记录 |

完整的 source line、实例、point 数和检查结论见
`verif/coverage/LINE_COVERAGE_AUDIT.md`。检查没有发现可在所有支持配置下
直接删除的其他 RTL。SoC `.el`不提交到仓库，由合并任务读取当前
`modinfo.txt`和各metric URG模板后重新生成；每个目标必须存在其他配置的
执行记录和原因说明，新增或移动后未说明的目标会使脚本失败。原始报告不载入
这些文件，Verdi打开SoC版本时通过`-elfilelist`载入。Verilator仍只报告
原始数据，不使用这些文件。

本轮发现的非功能性源码行继续由覆盖率 test case 补充，不放入 waiver：

| RTL/source line | 行类型 | 补充 case | 当前证据 |
| --- | --- | --- | --- |
| `hdu.sv:199` | one-hot依赖ID组合编码 | `TC-HDU-ONEHOT-DECODE` | 已加入slot2、slot3公开函数检查；p3/p4/p5各9项HDU自检通过 |
| `mul.sv:182` | RV64 `select_result64` 的 MULW 结果选择 | `TC-MUL-RV64-SLOW-SELECTOR` | 已加入并由最终raw union覆盖 |
| `mul.sv:184`、`mul.sv:239` | RV64 非法操作结果保护和非法 FSM 状态恢复 | `TC-MUL-RV64-INVALID`、`TC-MUL-RV64-STATE-DEFAULT` | 原有55项检查已通过，最终raw union已覆盖 |
| `mul.sv:323`、`mul.sv:327` | RV32 单周期 MULW 选择和无效操作 default | `TC-MUL-RV32-SINGLE` | p3/p4/p5各2/2项自检通过 |

这些行属于配置选择和防御性状态处理，不构成功能 feature 的新增范围；
`merge_all` 仍要求 raw union 命中它们，`merge_soc` 也不能用 waiver
替代可执行的补充 case。

### 4.4 2026-08-03 流水线矩阵结果

以下是已生成的 p3/p4/p5 系统报告。`system` dashboard 的总 group 分数
包含只用于 profile 追踪的 `pipeline_cg`（每个单 profile 只有 p3、p4 或
p5 一个 bin），因此功能门禁按 `retire_cg` 和 `stage_cg` 检查并排除
`pipeline_cg`。p3 的两个未命中 retire bins 是 `jalr` 和 `misc_mem`，因为
当前 retire interface 只对产生写回的提交采样；p4/p5 以及最终矩阵由其他
profile 的对应 activity 补齐。

| Profile | 编译宏/数据库根 | 系统 VDB | 功能核 raw line | `retire_cg` | `stage_cg` | 基础/聚焦结果 |
| --- | --- | --- | ---: | ---: | ---: | --- |
| p3 | `PIPELINE_STAGES=3`；`build/verif/pipelines/p3` | 13 test VDB | 89.61% | 97.98% | 100% | 5/5 32/32 GPR；8/8 focused PASS |
| p4 | `PIPELINE_STAGES=4`；`build/verif/pipelines/p4` | 13 test VDB | 89.35% | 100% | 100% | 5/5 32/32 GPR；8/8 focused PASS |
| p5 | `PIPELINE_STAGES=5`；`build/verif/pipelines/p5` | 13 test VDB | 90.83% | 100% | 100% | 5/5 32/32 GPR；8/8 focused PASS |

三个profile的模块multi报告保留各自原始group结果：p3为259/263=98.48%，
p4和p5均为261/263=99.24%；跨profile `merge_all` raw union补齐为
263/263=100.00%，不使用waiver。

模块矩阵由 `pipeline-module-coverage` 逐配置执行，系统矩阵由
`pipeline-system-coverage` 逐配置执行；`pipeline-soc-reference-coverage`
单独生成三个 SoC reference VDB。`merge_all` 写入
`build/verif/coverage/merge_all/manifest.json`；`merge_soc` 在每个 profile
的 `coverage/module_system` 下写入产品 VDB、waiver 和报告。两个对象的
输入和覆盖率要求如下：

| 合并指标 | 输入 | 目标/结果 |
| --- | --- | --- |
| `merge_all` RTL line（无 waiver） | p3/p4/p5全部配置VDB，URG `code_union`；以`Total Module Definition Coverage Summary`为当前声明层级的源码union gate | 当前结果：raw module-definition line **1939/1939 = 100.00%**；无waiver。`report_line`实例总览3280/3561=92.11%含testbench，不作为源码门禁；全自研 RTL 结果需在source inventory通过后重新报告 |
| UVM function/group（retire、stage、profile bins） | p3/p4/p5 system/module VDB，URG `code_union` | 已完成：`report_multi` group **263/263 = 100.00%**，不加载waiver |
| `merge_soc` code metrics | 单一 profile 的 SoC VDB，line、condition、branch、FSM、toggle、assertion的`.el`经`.elfilelist`导入 | 仅排除明确关闭的参数功能；原始报告和各metric waiver后报告同时保存，group/function不使用waiver |

当前`merge_all/manifest.json`已记录p3/p4/p5输入、raw module-definition line
1939/1939和group 263/263。最终raw union已于2026-08-03 22:02:23重新生成；
该次合并未加载`.el`、`.elfilelist`、`-excl_propagation`或`-excl_strict`。
后续若缺少profile VDB、profile bin或可执行覆盖点，覆盖率检查仍必须失败；
`merge_soc`的waiver结果不能替代raw union。

不同 profile 的 elaboration 会让 URG 在 `code_union` 时提示少量实例对象
数量差异；矩阵仍以各 profile 独立通过的 VDB、raw module-definition scope
和 263 个功能组为正式检查范围。

合并对象的使用条件如下：

- `merge_all` 必须同时提供 p3、p4、p5 的 `manifest_multi.json` 和
  `module_system_multi.vdb`。同一 raw `code_union` 同时用于 group/function
  和源码 module-definition line；不加载 waiver，也不以单 profile SoC
  分母代替配置 union。profile metadata 不一致、VDB 缺失、源文件版本不
  一致或 profile bin 未命中时立即失败。
- `merge_soc` 由 Makefile 对三个 profile 分别执行，不跨 profile 共享
  compile VDB，也不把一个 profile 的 raw report 当作另一个 profile 的
  产品结果。生成的 metric-specific `.el` 与`.elfilelist`只能用于当前
  profile 的 SoC/Verdi 视图，并固定传递`-excl_propagation -excl_strict`。
- waiver 的候选行必须来自当前 SoC raw report，且对应 feature 在该 profile
  的参数确实关闭；补充 EXU、directed module 或其他 profile 的 raw VDB
  必须证明这段 RTL 在可用配置中执行过。waiver 生成器会保存模块、源码行、
  原因、case、metric-specific对象和`no_matching_objects`记录，并检查实际
  目标。
- 以下情况不得使用 waiver：隐藏未通过的功能 case，绕过缺失的 test VDB，
  排除已开启且软件可到达的功能，排除 covergroup/group/functional 数据，
  对整个模块或文件做宽范围排除，或者将 `merge_soc` 的 100% 写入
  `merge_all` 的 raw line 结果。

## 5. 缺陷发现与回归

| 缺陷 | 发现方式 | 修复结果 |
| --- | --- | --- |
| PLIC priority arbiter 在 17-source 非 2 次幂配置下丢失最高 source 并产生越界 | `TC-PLIC-PARAM17` | 修复 round-up 计算；commit `ce13f8e5`；参数用例 PASS |
| 长延迟 MUL/DIV 的 `rd=x0` completion 被丢弃，dispatch/WAW 记账不能释放 | riscv-dv stress + Spike 差分 | 保留 completion、只抑制 architectural write；commit `c2820fe7`；两项 stress PASS |
| RV32组合乘法输入和RV64配置缺少独立验收 | feature复查与新增定向用例 | 增加RV32公开输入、RV64默认迭代及分段配置用例；相关回归全部PASS |

RTL更新后，`dispatch`的LSU延迟状态改为valid与commit ID，
`hdu`改为one-hot owner并增加held operand输入，`ifu_axi_master`增加
FIFO并行操作实现，`sbpu`增加固定宽度深度2 RAS实现。对应定向用例已按
当前接口和状态组织更新：Dispatch为p3 11/11、p4/p5 13/13，HDU三个
profile均为9/9，IFU AXI为6/6、SBPU为12/12。

本轮还保留EXU队列backpressure、分段慢速MUL、`0011`乘法输入、
RV64 MUL默认迭代与分段配置、LSU状态恢复、RV32面积乘法恢复和RV32单周期
选择补充。两个RV64配置分别完成61/61与55/55项自检，面积配置完成7/7项
自检，RV32单周期选择在p3/p4/p5均完成2/2项自检；EXU正常运行和独立恢复
运行分别为492/490/490及493/491/491项自检通过。Dispatch定向用例为
p3 11项、p4/p5 13项，HDU定向用例三个profile均为9项。p3/p4/p5的SoC VDB
通过RTL文件检查且不含testbench覆盖数据，waived line均为100%。当前
`merge_all`的已声明层级raw module-definition line为1939/1939=100%，
`report_multi` group为263/263=100%，全程未加载waiver。全自研 RTL 结果仍须
完成source inventory，其中必须包含`perip_top.sv`并仅排除清单所列第三方perip。
`merge_soc`的profile-local结果仍单独保存，不能替代或改变上述raw union统计。

## 6. 复现命令与证据

```bash
# 重新生成并运行系统基础/聚焦回归；只报告 raw line
python3 verif/scripts/riscv_dv_regress.py --seed 1

# EXU、LSU状态恢复、四个MUL配置、叶子模块和独立模块回归
make -f verif/Makefile module-coverage

# 依次验证 p3/p4/p5 的全部模块级回归（每个 profile 独立 VDB）
make -f verif/Makefile pipeline-module-coverage

# 依次验证 p3/p4/p5 的 5 个基础 + 8 个聚焦系统用例
make -f verif/Makefile pipeline-system-coverage

# merge_all：所有 profile、模块、系统和参数配置合并；不允许 waiver
make -f verif/Makefile merge_all

# merge_soc：逐 profile 生成产品 SoC VDB；code metric waiver 只用于当前 profile
make -f verif/Makefile merge_soc

# 生成只含SoC RTL的VDB、metric-specific waiver和line检查报告
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=soc

# 快速重建已有p4 SoC union VDB的raw/waived报告和waiver审计；不运行仿真或重建VDB
# `--minimum-line 0 --minimum-module-line 0`仅用于保留raw分母，merge_all门禁不变
make -f verif/Makefile module-system-waiver-refresh \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT="$PWD/build/verif/pipelines/p4"

# 生成多配置及testbench版本
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=multi

# SoC版本从`.elfilelist`自动载入当前profile的code metric waiver；multi版本不载入
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=soc
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=multi

# 打开最终 merge_all VDB（无 waiver，使用 module-definition hierarchy）
make -f verif/Makefile merge-all-verdi

# 打开指定 profile 的 SoC waived/raw VDB；以下示例为 p4
make -f verif/Makefile merge-soc-verdi \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4
make -f verif/Makefile merge-soc-raw-verdi \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

# Verdi coverage metric set used by all GUI entry points
# run_verdi_cov.sh creates or retains this file and passes it through -guiConf
verif/scripts/run_verdi_cov.sh -cov \
  -covdir "$PWD/build/verif/coverage/merge_all/pipeline_matrix.vdb" \
  -hier "$PWD/verif/coverage/merge_all_line.cm_hier" \
  -metric line -metric cond -metric branch -metric fsm -metric tgl \
  -metric assert -metric group -group ratio \
  -guiConf "$PWD/build/verif/verdi_cov/vdCov.conf"

# Verilator 两套独立验收（不与 URG/VDB 混合）
make riscv_dv_verilator
make riscv_dv_uvm
```

关键证据：

| 证据 | 路径 |
| --- | --- |
| p3/p4/p5 系统 manifest | `build/verif/pipelines/p{3,4,5}/riscv_dv/regression/manifest.json` |
| p3/p4/p5 系统 URG report | `build/verif/pipelines/p{3,4,5}/riscv_dv/regression/coverage/{system,core_functional_raw}/` |
| p3/p4/p5 模块 VDB/manifest | `build/verif/pipelines/p{3,4,5}/coverage/module_system/` |
| p3/p4/p5 最终 `merge_all` manifest/report | `build/verif/coverage/merge_all/manifest.json`、`report_line/`、`report_multi/` |
| `merge_all` Verdi 入口 | `make -f verif/Makefile merge-all-verdi`；VDB `pipeline_matrix.vdb`，hierarchy `merge_all_line.cm_hier` |
| profile-local SoC Verdi 入口 | `make -f verif/Makefile merge-soc-verdi` 或 `merge-soc-raw-verdi`；VDB `module_system_union_rv32_single.vdb` |
| p3/p4/p5 EXU log/report | `build/verif/pipelines/p{3,4,5}/exu_feature/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/exu/report/dashboard.txt` |
| p3/p4/p5 EXU LSU状态恢复log/report | `build/verif/pipelines/p{3,4,5}/coverage_directed/exu_lsu_state_recovery/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/coverage_directed/exu_lsu_state_recovery/report/dashboard.txt` |
| p3/p4/p5 RV64 MUL log/report | `build/verif/pipelines/p{3,4,5}/mul_rv64/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/mul_rv64/report/dashboard.txt` |
| p3/p4/p5 RV32单周期 MUL log/report | `build/verif/pipelines/p{3,4,5}/mul_rv32_single/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/mul_rv32_single/report/dashboard.txt` |
| p3/p4/p5 RVC双参数 log/report | `build/verif/pipelines/p{3,4,5}/rvc_rv64/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/rvc_rv64/report/dashboard.txt` |
| p3/p4/p5 performance probe log/report | `build/verif/pipelines/p{3,4,5}/perf_probe/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/perf_probe/report/dashboard.txt` |
| p3/p4/p5 RV64分段MUL log/report | `build/verif/pipelines/p{3,4,5}/mul_rv64_segmented/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/mul_rv64_segmented/report/dashboard.txt` |
| p3/p4/p5 RV32面积MUL恢复log/report | `build/verif/pipelines/p{3,4,5}/mul_area_recovery/run.log`、`build/verif/pipelines/p{3,4,5}/coverage/mul_area_recovery/report/dashboard.txt` |
| p3/p4/p5 六个独立模块日志/VDB/report | `build/verif/pipelines/p{3,4,5}/coverage_directed/<module>/`、`build/verif/pipelines/p{3,4,5}/coverage/coverage_directed/<module>/report/` |
| p3/p4/p5 可执行源码行检查 | `build/verif/pipelines/p{3,4,5}/coverage/module_system/non_dead_line_manifest.json` |
| Verdi GUI 配置 | `build/verif/verdi_cov/vdCov.conf`；由 `run_verdi_cov.sh` 通过 `-guiConf` 指定 |
| Verdi 覆盖率启动记录 | `build/verif/verdi_cov/vdCovLog/vdCov.cmd`；记录完整 metric 集合 |
| p3/p4/p5 SoC raw/waiver报告 | `build/verif/pipelines/p{3,4,5}/coverage/module_system/{report,report_waived,soc_line_waivers.json}`；metric-specific `.el`、`.elfilelist`和`no_matching_objects`审计保存在同一目录 |
| p3/p4/p5 multi manifest/report | `build/verif/pipelines/p{3,4,5}/coverage/module_system/manifest_multi.json`、`report_multi/` |
| 全部未命中 point 检查 | `verif/coverage/LINE_COVERAGE_AUDIT.md` |
| Spike 差分结果 | 系统 manifest 所列每个 `diff_report` |

当前`merge_all`已声明层级的源码模块定义raw line为1939/1939=100%，
report_line实例总览为3280/3561=92.11%（包含testbench），report_multi group
为263/263=100%。全自研 RTL source inventory通过后必须重新生成并报告最终统计。
p3/p4/p5 `merge_soc`分别保留810/866、1047/1117、1108/1178的实例raw
line，并在各自profile-local waiver后达到100%；这些waived数字不计入
`merge_all`。
