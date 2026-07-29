# Alkaid CPU 验证报告

版本日期：2026-07-29

## 1. 验证目标与验证规则

验证环境维护五种互补配置：

| 配置 | 用途 | 使能项 | 互斥或关闭项 |
| --- | --- | --- | --- |
| 产品默认整核配置 | riscv-dv、Spike 差分、整核聚焦和 line coverage 验收 | RV32I、RV32M、Zicsr | RV64、C、A、Zba、Zbb、Zbs、非对齐数据、LSU hot cache、legacy/enhanced BPU |
| EXU 全功能配置 | 通过 `exu` 顶层接口验证全部 RV32 EXU feature | RV32、C、A、Zba、Zbb、Zbs、非对齐数据、LSU hot cache（4 entries、2 ways）、enhanced BPU 更新接口、TAGE 元数据接口 | RV64；与 enhanced 接口互斥的 legacy BPU |
| RV64 MUL 默认迭代配置 | 通过 `mul` 公开接口验证产品默认RV64乘法实现 | RV64、MUL、MULW、MULH、MULHSU、MULHU | RV32 EXU 与整核模块 |
| RV64 MUL 分段配置 | 验证16个部分积、行累加和64位结果选择 | RV64、`USE_SEGMENTED_RV64=1`、全部乘法操作 | RV32 EXU 与整核模块 |
| RV32 MUL 面积恢复配置 | 验证面积模式的未初始化状态恢复和基础乘法 | RV32、`AREA_OPT=1`、MUL | RV64 与整核模块 |

验收通过条件如下：

- EXU 正式模块级 DUT 为 `exu`，不以拆开的 EXU 子模块用例代替 EXU
  顶层行为；所有子模块功能均通过 `exu` 公开接口激励和检查。
- GPR、RVC decompressor、PLIC priority arbiter 使用隔离参考模型自检。
- `reg_wb_fifo`、`ifu_axi_master`、`dispatch_pipe`、`dispatch`、`hdu`、
  `sbpu` 的补充覆盖用例分别使用独立 testbench、日志、VDB 和 URG
  报告。
- EXU LSU 上电状态恢复使用独立运行参数、日志、VDB 和 URG 报告；首个
  时钟后执行正常复位及完整 EXU 用例，不写入内部状态。
- RV64 MUL 默认迭代配置与分段配置均使用`XLEN=64`独立编译，所有操作
  都通过模块端口提交，不使用`force`或内部状态写入。默认迭代配置单独
  报告；两个RV64配置不写入SoC版本，但均写入multi版本。
- IFU、IDU、Dispatch/HDU、EXU、CSR、WBU、GPR 和控制使用各自的聚焦
  test class、riscv-dv 程序和 Spike 架构差分共同验证。
- CPU 核心单独检查完整流水、双 AXI 接口、控制转移、依赖处理和执行结果。
- 每个 RTL 程序必须满足 `tohost=1`、`UVM_ERROR=0`、
  `UVM_FATAL=0`，并与 Spike 的 32/32 GPR 最终签名一致。
- 模块 VDB 与系统 VDB 先按 elaboration 分别合并。SoC代码覆盖 VDB
  以单独编译的 `alkaid_soc_top` 为参考设计，再通过 URG `-map` 逐项导入
  兼容模块的数据。该设计不含 testbench、UVM package 或非 RTL 源码。
- multi VDB通过URG `code_union`保存系统、EXU、UVM leaf、六个模块测试
  和三个MUL参数配置。RV64默认迭代与分段测试使用不同顶层，两个配置的
  设计和覆盖数据均保留。
- full-feature EXU、叶子模块和产品默认配置存在互斥 elaboration 参数。
  不兼容的数据不能计入产品默认 SoC 的原始分母，但可在multi版本中分别
  查看。SoC原始统计、RTL文件检查、waiver文件及其100%检查结果均写入
  manifest。
- Verilator `coverage.dat` 与 Synopsys VDB 分开保存和处理，不把不同
  工具的原始数据库或百分比混合。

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
| F-IFAXI-06 | `ifu_axi_master` | fast redirect 独立 AR 请求、地址和 request ID 更新 | TC-IFAXI-FAST-REDIRECT 检查握手与地址 | PASS-DIR/PASS-COV |
| F-IFAXI-07 | `ifu_axi_master` | instruction FIFO 同周期 push/pop 时保持占用数并更新读写位置 | TC-IFAXI-FIFO-SIMULTANEOUS 连续发出两个请求，并在第二个响应到达时解除暂停 | PASS-DIR/PASS-COV |
| F-IFPIPE-01 | `ifu_pipe` | 指令、PC、valid 和预测元数据寄存 | TC-IFU-SEQ、TC-IDU-DECODE | PASS-DIFF/PASS-COV |
| F-IFPIPE-02 | `ifu_pipe` | flush 即使与 downstream stall 同周期也必须清 valid | branch/jump 重定向程序 | PASS-COV |
| F-CSTREAM-01 | `ifu_c_stream` | 单个 32-bit AXI word 输出两个 16-bit 指令 | 产品默认 `ENABLE_C=0` | CFG-OFF |
| F-CSTREAM-02 | `ifu_c_stream` | 跨 AXI word 拼接 32-bit 指令 | 产品默认 `ENABLE_C=0` | CFG-OFF |
| F-RVC-01 | `rvc_decompressor` | C.NOP、C.EBREAK、C.JR、C.JALR、C.MV、C.ADD、C.LI、C.ADDI 定向解压 | TC-UNIT-RVC-DIRECTED | PASS-DIR |
| F-RVC-02 | `rvc_decompressor` | 三个 quadrant、全部 funct3、合法/非法输出和无 X 传播 | 遍历全部 65536 个 16-bit 编码 | PASS-DIR，functional 100% |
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
| F-HDU-04 | `hdu` | rollback 清 LSU/MUL owner | TC-HDU-ROLLBACK 分别建立 owner 后触发 `flush_pop_i` | PASS-DIR/PASS-COV |
| F-HDU-05 | `hdu` | 新 allocation 替换 LSU owner | TC-HDU-LSU-REALLOC 检查资源复用时旧 owner 清除 | PASS-DIR/PASS-COV |
| F-HDU-06 | `hdu` | 已保持的 rs2 与同周期新 allocation 关联后写入 one-hot owner | TC-HDU-HELD-RS2 检查 `rs2_dep_oh_q` | PASS-DIR/PASS-COV |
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
| F-BRU-03 | `exu_bru` | 方向预测错误恢复 | 检查 normal redirect 和 fast rollback metadata | PASS-DIR |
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

## 3. Test case list

### 3.1 EXU 顶层定向用例

| Case ID | DUT | Feature 对应 | Stimulus 与 corner | Scoreboard/通过条件 | 2026-07-29 结果 |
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
| TC-EXU-BRU-RECOVERY | `exu` | F-BRU-03～04 | direction miss、JALR target miss | normal/fast redirect 和 corrected target | PASS |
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

单次结果为 `EXU_FEATURE_TEST_PASS pass=488 fail=0`，`exu_cg` 命中
102/102 bins，functional/group coverage 均为 100.00%。独立恢复运行结果
为 `EXU_FEATURE_TEST_PASS pass=489 fail=0`。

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
| TC-MUL-RV64-SEGMENTED | `XLEN=64`、`USE_SEGMENTED_RV64=1` | F-MUL-12～18 | 复用上述全部操作、符号组合、写回暂停和复位场景 | 55项检查全部通过，64位行累加代码命中 | PASS |
| TC-MUL-AREA-RECOVERY | `XLEN=32`、`AREA_OPT=1` | F-MUL-19 | 首个时钟前保持复位无效，随后正常复位并执行MUL | 恢复赋值命中，7项检查全部通过 | PASS |

独立配置结果为 `COV_CASE_PASS module=mul_rv64 pass=55 fail=0`。`mul`
模块 raw line 为199/224=88.84%，condition为48/50=96.00%，FSM为
4/4=100%，branch为46/56=82.14%。
分段配置结果为`COV_CASE_PASS module=mul_rv64_segmented pass=55 fail=0`；
`mul`模块raw line为193/227=85.02%。面积配置恢复结果为
`COV_CASE_PASS module=mul_area_recovery pass=7 fail=0`，`mul`模块
raw line为112/127=88.19%。新增参数默认值为0，默认RV64迭代实现不变。
三个独立配置保留各自的原始统计。RV64数据库不导入RV32 SoC参考设计，
RV32面积恢复数据通过`mul`模块名称导入；三个配置都写入multi版本。

### 3.3 叶子模块定向用例

| Case ID | DUT | Feature 对应 | Stimulus 与 corner | Scoreboard/通过条件 | 2026-07-29 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-UNIT-GPR-RW | `gpr` | F-GPR-01 | x1～x31 唯一模式、双读口 | 两端口逐地址比较 | PASS |
| TC-UNIT-GPR-RAW | `gpr` | F-GPR-02 | 同周期 read/write 同地址 | 读口返回新写值 | PASS |
| TC-UNIT-GPR-X0 | `gpr` | F-GPR-03 | 向 x0 写全 1 | 两读口恒 0 | PASS |
| TC-UNIT-RVC-DIRECTED | `rvc_decompressor` | F-RVC-01 | 8 个代表编码 | 与期望 32-bit 指令比较 | PASS |
| TC-UNIT-RVC-EXHAUSTIVE | `rvc_decompressor` | F-RVC-02 | 0x0000～0xffff 全遍历 | 输出不得含 X；覆盖 quadrant/funct3/legal | PASS |
| TC-UNIT-PLIC-EMPTY | `plic_priority_arbiter` | F-PLICARB-01 | 无 request | valid=0 | PASS |
| TC-UNIT-PLIC-WINNER | `plic_priority_arbiter` | F-PLICARB-01～02 | single、8 winner、all request | software max-priority model | PASS |
| TC-UNIT-PLIC-TIE | `plic_priority_arbiter` | F-PLICARB-03 | 同优先级多 request | 最低 ID 获胜 | PASS |
| TC-UNIT-PLIC-RANDOM | `plic_priority_arbiter` | F-PLICARB-01～03 | 64 个随机事务 | 每项与参考模型比较 | PASS |
| TC-PLIC-PARAM17 | `plic_priority_arbiter` | F-PLICARB-04 | `NUM_SOURCES=17`、source16、tie、clear | source16 可获胜；tie 选 source0；clear 后 invalid | PASS |

三个正式 UVM leaf test 均为 functional 100.00%、
`UVM_ERROR=0`、`UVM_FATAL=0`；参数化用例输出
`PLIC_PARAMETER_TEST_PASS`。

### 3.4 按模块独立的 coverage 用例

以下六组用例各自编译，不共用顶层 testbench 或测试日志。

#### 3.4.1 `reg_wb_fifo` case list

| Case ID | DUT配置 | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-WBFIFO-DEPTH1-CONCURRENT | `FIFO_DEPTH=1` | F-WBFIFO-01 | 先填满，再同拍 push/pop，最后 pop | 新 data/rd/commit ID 保留，最终 empty | PASS，11项自检的一部分 |
| TC-WBFIFO-DEPTH2-CONCURRENT | `FIFO_DEPTH=2` | F-WBFIFO-02 | 写满、单独 pop、再次写满、full 状态同拍 push/pop、连续排空 | head/tail 顺序、full/empty 和保留数据正确 | PASS，11项自检的一部分 |

#### 3.4.2 `ifu_axi_master` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-IFAXI-FAST-REDIRECT | F-IFAXI-06 | `fast_redirect_valid_i=1` 且 ARREADY=1 | fire=1，ARADDR等于重定向地址 | PASS，6项自检的一部分 |
| TC-IFAXI-RRESP-ERROR | F-IFAXI-05 | 注入一次 `RRESP=SLVERR` | `read_resp_error_o`置位并保持 | PASS，6项自检的一部分 |
| TC-IFAXI-FIFO-SIMULTANEOUS | F-IFAXI-07 | 连续发出两个读请求；先暂停接收第一个响应，再在第二个响应到达时解除暂停 | `inst_fifo_op=2'b11`，同周期push/pop后占用数保持为1，line 371、392～394命中 | PASS，6/6 |

#### 3.4.3 `dispatch_pipe` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-DPIPE-HOT-STALE | F-DPIPE-04 | 先寄存hot-cache hit，再暂停Dispatch并更新metadata | 旧hit被抑制，stale状态置位，line 522命中 | PASS，3/3 |

#### 3.4.4 `dispatch` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-DSP-LSU-DELAYED | F-DSP-05 | 从普通LSU bypass端口提交valid和commit ID | 延迟一个周期后的valid和commit ID正确，line 476命中 | PASS，2/2 |

#### 3.4.5 `hdu` case list

| Case ID | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- |
| TC-HDU-ROLLBACK | F-HDU-04 | 分别建立LSU与MUL owner，再触发`flush_pop_i` | 两类one-hot owner均清除 | PASS，4项相关自检 |
| TC-HDU-LSU-REALLOC | F-HDU-05 | 建立LSU owner后执行新ALU allocation | 旧LSU one-hot owner清除 | PASS，2项相关自检 |
| TC-HDU-HELD-RS2 | F-HDU-06 | `held_rs2_alloc_match_i=1`并提交一次ALU allocation | `rs2_dep_oh_q`取得新owner，line 581命中 | PASS，7/7 |

#### 3.4.6 `sbpu` case list

| Case ID | DUT配置 | Feature 对应 | 激励 | 通过条件 | 结果 |
| --- | --- | --- | --- | --- | --- |
| TC-SBPU-RAS-DEPTH2 | `ENABLE_C=0`、`BPU_RAS_DEPTH=2` | F-SBPU-04 | 两条JAL依次压入返回地址，再执行两条`JALR x0, 0(x1)` | 首次压入非空、第二次压入置满；两次return依次预测新项和旧项；两次弹出后为空，line 520～522、524命中 | PASS，12/12 |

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
| TC-DV-CSR | `alkaid_csr` | stable machine CSR RMW 和定向 storage-enable | 4 | seed 1 的 1 个实例 | PASS，32/32 GPR |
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

## 4. 覆盖率结果

### 4.1 2026-07-29 当前结果

| 后端/范围 | line | 覆盖率调整 | 其他原始代码覆盖率 | 功能覆盖率 |
| --- | ---: | --- | --- | ---: |
| Synopsys/URG，EXU full-feature 顶层环境 | 96.13% | 无 | condition 82.12%，toggle 63.90%，FSM 64.29%，branch 89.68% | 102/102 bins，100.00% |
| Synopsys/URG，RV64 MUL默认迭代配置的`mul`模块 | **199/224 = 88.84%** | 无 | condition 96.00%，toggle 98.99%，FSM 100.00%，branch 82.14% | 55/55项自检通过 |
| Synopsys/URG，RV64 MUL分段配置的`mul`模块 | **193/227 = 85.02%** | 无 | condition 74.07%，toggle 96.62%，FSM 71.43%，branch 71.70% | 55/55项自检通过 |
| Synopsys/URG，RV32 MUL面积配置的`mul`模块 | **112/127 = 88.19%** | 无 | condition 55.00%，toggle 18.26%，FSM 46.15%，branch 61.54% | 7/7项自检通过 |
| Synopsys/URG，产品默认 functional core | **982/1070 = 91.78%** | 无 | condition 80.70%，toggle 69.02%，FSM 46.89%，branch 83.53% | group 100.00% |
| Synopsys/URG，仅含SoC RTL的最终VDB产品实例 | **1016/1070 = 94.95%** | 无 | condition 81.59%，toggle 69.17%，FSM 46.89%，branch 85.04% | 功能覆盖率在原始报告中检查 |
| Synopsys/URG，仅含SoC RTL的最终VDB模块定义 | **930/984 = 94.51%** | 无 | condition 81.82%，toggle 70.24%，FSM 46.89%，branch 83.85% | 产品默认未命中源码行补充检查88/88 |
| Verdi/URG，仅含SoC RTL的最终VDB产品实例 | **1016/1016 = 100.00%** | 自动载入54个line waiver目标 | 仅显示line | waiver目标均有其他配置的执行记录 |
| Verdi/URG，仅含SoC RTL的最终VDB模块定义 | **930/930 = 100.00%** | 同一`.el`文件 | 仅显示line | 39个URG基础块覆盖54个源码行 |
| Synopsys/URG，multi VDB全部顶层 | **5888/7356 = 80.04%** | 无 | condition 62.80%，toggle 49.03%，FSM 24.76%，branch 68.47% | 260/260 bins，100.00% |
| Synopsys/URG，multi VDB模块定义 | **4670/5756 = 81.13%** | 无 | condition 73.87%，toggle 56.79%，FSM 46.68%，branch 70.94% | 19个顶层、76个模块定义 |
| 普通 Verilator，core RTL | 235/301 = 78.07% | 无 | branch 79.52%，expr 90.97%，toggle 67.34% | 与 VDB 分开报告 |
| UVM package + Verilator，core RTL | 235/301 = 78.07% | 无 | branch 79.52%，expr 90.97%，toggle 67.34% | 与 VDB 分开报告 |

URG 合并流程：

| Stage | 输入 | 输出 |
| --- | --- | --- |
| SoC RTL reference | 只编译 `deps/hardware-level/src/alkaid/rtl/`，顶层为`alkaid_soc_top`，执行0 ps参考运行 | `soc_reference_merged.vdb` |
| first-stage system | system `compile.vdb` + manifest 精确列出的 13 个 passing `test.vdb` | `system_merged.vdb` |
| first-stage EXU | EXU `compile.vdb` + full-feature与LSU状态恢复两个`test.vdb` | `exu_merged.vdb` |
| first-stage leaf | unit `compile.vdb` + GPR/RVC/PLIC arbiter 三个 passing `test.vdb` | `unit_merged.vdb` |
| first-stage directed | 六个模块分别合并各自的 `compile.vdb` 与 passing `test.vdb` | 六个 `directed_*_merged.vdb` |
| first-stage multiplier | RV64默认迭代、RV64分段、RV32面积恢复分别合并`compile.vdb`与`test.vdb` | 三个`multiplier_*_merged.vdb` |
| SoC final import | 以SoC RTL reference为起点，按`core_top`、`exu_mul`和定向DUT名称依次执行URG `-flex_merge reference -map` | `module_system_union.vdb`、report、manifest |
| SoC waiver | 从当前原始报告生成`.el`，每个目标必须有补充测试记录，再以`-excl_strict`检查 | `soc_line_waivers.el`、`report_waived` |
| multi union | system、EXU、leaf、六个模块测试和三个MUL配置执行URG `-flex_merge code_union` | `module_system_multi.vdb`、`report_multi`、`manifest_multi.json` |

SoC VDB的唯一顶层为`alkaid_soc_top`，55个模块定义和80个源文件全部来自
SoC RTL目录。CPU核心实例raw line为1016/1070=94.95%，模块定义raw line
为930/984=94.51%。六个独立模块、EXU功能、LSU状态恢复、RV64分段乘法和
RV32面积配置恢复用例已在各自报告中命中产品默认配置的全部88个未命中
源码行。SoC任务进一步从原始报告选择54个未命中目标，生成39个URG基础块
记录；Verdi载入该文件后，实例line为1016/1016，模块定义line为930/930。

multi VDB不使用waiver，保留19个顶层、76个模块定义和263个源文件。
RV64默认迭代顶层为`mul_rv64_tb`，分段顶层为
`mul_rv64_segmented_tb`，两项数据均成功写入且没有instance mismatch。

### 4.2 SoC line waiver明细

`.el`调整的是SoC模块定义中的line coverage基础块，不是删除RTL，也不是
忽略整个信号。下表列出54个源码行目标涉及的功能和状态信号。一个URG
基础块可能包含相邻的多个源码行，因此54个源码行目标对应39个基础块。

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
| 合计 | `exu_alu` 22项、`exu_lsu` 32项 | 仅用于SoC Verdi line视图 | multi未载入waiver，54/54 PASS |

- SoC原始报告不载入`.el`，继续保存1016/1070和930/984两个原始值。
- SoC Verdi视图载入`.el`后只从line分母中去除上述39个基础块，结果为
  1016/1016和930/930。
- multi报告不使用任何waiver。合并脚本直接读取
  `report_multi/modinfo.txt`逐项检查54个源码行；任一项计数为0时命令返回
  非零状态，不生成通过的`manifest_multi.json`。
- `soc_line_waivers.json`为每个目标保存功能、受影响信号、SoC未命中原因、
  补充用例和multi命中模块定义；`manifest_multi.json`保存54/54检查结果。

### 4.3 可执行未命中 point 检查

| 模块 | 产品默认未命中源码行 | 检查结果 |
| --- | ---: | --- |
| `exu_alu` | 22 | EXU全功能与恢复运行均命中 |
| `exu_lsu` | 32 | split load、hot cache、队列反压和恢复运行命中 |
| `exu_mul` | 14 | 乘法本地buffer用例命中 |
| `reg_wb_fifo` | 6 | depth1同周期push/pop用例命中 |
| `ifu_axi_master` | 4 | fast redirect和FIFO同周期push/pop用例命中 |
| `dispatch_pipe` | 1 | hot-cache stale用例命中 |
| `dispatch` | 1 | LSU延迟token用例命中 |
| `hdu` | 1 | held rs2 allocation用例命中 |
| `sbpu` | 4 | 固定宽度、深度2 RAS用例命中 |
| `mul` | 3 | RV32面积配置恢复用例命中 |
| 合计 | 88 | 88/88 PASS |
| 最终SoC RTL模块定义 | 54 | 930/984；不同配置的补充检查为88/88 PASS |

完整的 source line、实例、point 数和检查结论见
`verif/coverage/LINE_COVERAGE_AUDIT.md`。检查没有发现可在所有支持配置下
直接删除的其他 RTL。SoC `.el`不提交到仓库，由合并任务读取当前
`modinfo.txt`和URG模板后重新生成；每个目标必须存在其他配置的执行记录
和原因说明，新增或移动后未说明的目标会使脚本失败。原始报告不载入该
文件，Verdi打开SoC版本时通过`-elfile`载入。Verilator仍只报告原始数据，
不使用该文件。

## 5. 缺陷发现与回归

| 缺陷 | 发现方式 | 修复结果 |
| --- | --- | --- |
| PLIC priority arbiter 在 17-source 非 2 次幂配置下丢失最高 source 并产生越界 | `TC-PLIC-PARAM17` | 修复 round-up 计算；commit `ce13f8e5`；参数用例 PASS |
| 长延迟 MUL/DIV 的 `rd=x0` completion 被丢弃，dispatch/WAW 记账不能释放 | riscv-dv stress + Spike 差分 | 保留 completion、只抑制 architectural write；commit `c2820fe7`；两项 stress PASS |
| RV32组合乘法输入和RV64配置缺少独立验收 | feature复查与新增定向用例 | 增加RV32公开输入、RV64默认迭代及分段配置用例；相关回归全部PASS |

RTL更新后，`dispatch`的LSU延迟状态改为valid与commit ID，
`hdu`改为one-hot owner并增加held operand输入，`ifu_axi_master`增加
FIFO并行操作实现，`sbpu`增加固定宽度深度2 RAS实现。对应定向用例已按
当前接口和状态组织更新：Dispatch为2/2、HDU为7/7、IFU AXI为6/6、
SBPU为12/12。

本轮还保留EXU队列backpressure、分段慢速MUL、`0011`乘法输入、
RV64 MUL默认迭代与分段配置、LSU状态恢复和RV32面积乘法恢复。两个RV64
配置分别完成55/55项自检，面积配置完成7/7项自检，EXU正常运行488项、
独立恢复运行489项自检通过；产品默认配置的补充源码行检查达到88/88。
SoC VDB通过RTL文件检查且不含testbench覆盖数据；multi VDB保留19个顶层，
并分别保存两个RV64测试顶层。

## 6. 复现命令与证据

```bash
# 重新生成并运行系统基础/聚焦回归；只报告 raw line
python3 verif/scripts/riscv_dv_regress.py --seed 1

# EXU、LSU状态恢复、两个RV64 MUL配置、面积恢复、叶子模块和独立模块回归
make -f verif/Makefile module-coverage

# 生成只含SoC RTL的VDB、waiver和100% line检查报告
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=soc

# 生成多配置及testbench版本
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=multi

# SoC版本自动载入waiver；multi版本不载入
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=soc
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=multi

# Verilator 两套独立验收（不与 URG/VDB 混合）
make riscv_dv_verilator
make riscv_dv_uvm
```

关键证据：

| 证据 | 路径 |
| --- | --- |
| 系统回归 manifest | `build/verif/riscv_dv/regression/manifest.json` |
| 系统 raw report | `build/verif/riscv_dv/regression/coverage/core_functional_raw/dashboard.txt` |
| EXU log/report | `build/verif/exu_feature/run.log`、`build/verif/coverage/exu/report/dashboard.txt` |
| EXU LSU状态恢复log/report | `build/verif/coverage_directed/exu_lsu_state_recovery/run.log`、`build/verif/coverage/coverage_directed/exu_lsu_state_recovery/report/dashboard.txt` |
| RV64 MUL log/report | `build/verif/mul_rv64/run.log`、`build/verif/coverage/mul_rv64/report/dashboard.txt` |
| RV64分段MUL log/report | `build/verif/mul_rv64_segmented/run.log`、`build/verif/coverage/mul_rv64_segmented/report/dashboard.txt` |
| RV32面积MUL恢复log/report | `build/verif/mul_area_recovery/run.log`、`build/verif/coverage/mul_area_recovery/report/dashboard.txt` |
| 六个独立模块日志/VDB/report | `build/verif/coverage_directed/<module>/`、`build/verif/coverage/coverage_directed/<module>/report/` |
| 可执行源码行检查 | `build/verif/coverage/module_system/non_dead_line_manifest.json` |
| SoC merge manifest/raw report | `build/verif/coverage/module_system/manifest.json`、`build/verif/coverage/module_system/report/dashboard.txt` |
| SoC waiver及检查报告 | `build/verif/coverage/module_system/soc_line_waivers.el`、`build/verif/coverage/module_system/soc_line_waivers.json`、`build/verif/coverage/module_system/report_waived/dashboard.txt` |
| multi manifest/report | `build/verif/coverage/module_system/manifest_multi.json`、`build/verif/coverage/module_system/report_multi/dashboard.txt` |
| 全部未命中 point 检查 | `verif/coverage/LINE_COVERAGE_AUDIT.md` |
| Spike 差分结果 | 系统 manifest 所列每个 `diff_report` |

产品默认 CPU 核心原始报告raw line为91.78%，只含SoC RTL的VDB实例
raw line为94.95%，模块定义raw line为94.51%，补充源码行检查为88/88。
Verdi载入SoC waiver后两项line均为100%；multi版本保持所有原始指标。
