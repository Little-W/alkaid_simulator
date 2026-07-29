# Alkaid CPU 验证报告

版本日期：2026-07-29

## 1. 验证目标与签核口径

本验证环境面向默认 RV32IM_Zicsr Alkaid SoC 配置，采用“EXU 顶层模块
验证、非 EXU 叶子模块隔离验证、整核模块聚焦验证、riscv-dv 随机程序、
Spike 架构差分、代码与功能覆盖率”策略。验证目标如下：

- EXU 模块验证只实例化 `exu` 顶层作为 DUT，所有激励、检查和覆盖采样
  均经 EXU 公开接口完成，同时覆盖其 ALU、BRU、MUL、DIV、LSU、CSR、
  bypass 和顶层控制功能，功能覆盖率不低于 99%；
- GPR、RVC decompressor 和 PLIC arbiter 等非 EXU 叶子模块采用参考
  模型逐事务自检，功能覆盖率不低于 99%；
- IFU、IDU、Dispatch、ALU、Mul/Div、LSU、CSR/CLINT、WBU 均有命名的
  整核聚焦用例；
- riscv-dv 生成程序在 RTL 与 Spike 上执行，32 个 GPR 最终架构签名
  逐字一致；
- 默认回归必须满足 `tohost=1`、`UVM_ERROR=0`、`UVM_FATAL=0`；
- 功能核审计后 line coverage 不低于 98%，并同时保留原始覆盖率；
- Verilator `coverage.dat` 与 Synopsys VDB 分开保存、分开处理，不合并
  两种工具的原始数据库或百分比。

回归编排、Python、riscv-dv、GCC/binutils、Spike、Make 和结果检查在
主机运行。Synopsys 编译通过主机穿透入口执行，生成的 `simv` 仅通过
`verif/scripts/run_simv.sh` 在工具容器内运行，URG 仅通过
`verif/scripts/run_urg.sh` 处理 VDB。

## 2. Feature list

### 2.1 EXU 顶层模块功能清单

下表所有功能使用同一个 `exu_feature_tb`，DUT 始终为 `exu`，不直接驱动
或强制其子模块端口，也不以内部信号作为 pass 判据。

| Feature ID | EXU 内部功能块 | 经 EXU 顶层施加的场景 | 经 EXU 顶层检查的结果 | 功能覆盖点 |
| --- | --- | --- | --- | --- |
| F-EXU-ALU | `exu_alu` | ADD、SUB、SLL、SLT、SLTU、XOR、SRL、SRA、OR、AND、LUI、AUIPC、JUMP link，含有/无符号与负数输入 | `reg_result_valid/data/rd/cid`、AGU forward valid/data；backpressure 时 `stall` | 13 个 ALU kind |
| F-EXU-BRU | `exu_bru` | BEQ、BNE、BLT、BGE、BLTU、BGEU、JALR、预测 rollback、FENCE、JALR 预测目标错误、非对齐分支 | redirect/fast-rollback valid 与地址、预测器更新、JALR bit0 清零、非对齐抑制 | 11 个 branch kind |
| F-EXU-MUL | `exu_mul`→`mul` | MUL、MULH、MULHSU、MULHU，覆盖低位积和有符号/混合/无符号高位积 | 长延迟完成后的 result、rd、commit ID，且无超时 | 4 个 MUL kind |
| F-EXU-DIV | `exu_div`→`div` | DIV、DIVU、REM、REMU，含负数商/余数、除零及 `INT_MIN/-1` 溢出 | 长延迟完成后的 result、rd、commit ID；除零和溢出返回规范值 | 4 个 DIV kind、divzero 0/1 |
| F-EXU-CSR | `exu_csr_unit` | CSRRW、CSRRS、CSRRC，对同一 CSR 施加写、置位和清位数据 | GPR 返回旧 CSR 值；CSR 写回地址、新值和 valid | 3 个 CSR kind |
| F-EXU-LSU | `exu_lsu` | LB、LBU、LH、LHU、LW 与 SB、SH、SW；不同地址低位和符号位数据 | AXI 地址/握手；load 符号扩展、result/rd/cid；store data/strb/address | 8 个 LSU kind |
| F-EXU-BYPASS | `exu_bypass_bank` | ALU 双 bank、LSU/MUL 源选择及分支比较旁路 | ALU/LSU/MUL 旁路数据和旁路后的分支 redirect | unit=bypass |
| F-EXU-TOP | `exu` 控制 | ALU/CSR backpressure、外部中断、访存/取指非对齐、ECALL、EBREAK、MRET | `stall`、中断 redirect/地址、写回抑制、非对齐及异常/返回导出信号 | unit=top、backpressure 0/1 |

`exu_cg` 对 8 类功能单元、13 类 ALU、11 类分支、4 类乘法、4 类除法、
除零、8 类 LSU、3 类 CSR 和 backpressure 建立覆盖点。当前报告命中
64/64 bins，group coverage 为 100.00%。

### 2.2 非 EXU 叶子模块功能清单

| Feature ID | 模块 | 待验证功能 | 检查方法 | 功能覆盖点 |
| --- | --- | --- | --- | --- |
| F-GPR-01 | `gpr` | x1–x31 双读口读写；同周期 RAW forwarding；x0 恒零和写保护 | 对每个寄存器写入唯一模式并检查两个读口、直通值和 x0 | 32 个地址、两个读口、forwarding、x0 |
| F-RVC-01 | `rvc_decompressor` | C.NOP、C.EBREAK、C.JR、C.JALR、C.MV、C.ADD、C.LI、C.ADDI；三个压缩 quadrant；合法/非法输出；无 X 传播 | 8 个定向编码比较，并遍历全部 65536 个 16 位编码 | quadrant、funct3、legal、quadrant×funct3 |
| F-PLIC-01 | `plic_priority_arbiter` | 无请求、单请求、多请求、全请求；8 个 source 获胜；同优先级 tie；随机优先级 | 仲裁软件模型计算最高优先级及最低 ID tie-break，检查 valid/id | winner、valid count、tie、empty |
| F-PLIC-02 | 参数化优先级仲裁器 | `NUM_SOURCES=17` 时最高编号 source 参与仲裁；同优先级时选择低 ID；请求清空后 valid 撤销 | 17-source 定向 `_tb.sv`，流水级延迟后检查 valid 和 max ID | 参数边界、source 16、tie-break 和 empty |

### 2.3 整核模块功能清单

| Feature ID | 模块组 | 待验证功能 | 聚焦检查与架构判定 |
| --- | --- | --- | --- |
| F-IFU-01 | IFU/IFetch/AXI master/BPU/BRU | 复位取指、顺序 PC、JAL/JALR、条件分支、循环和返回、跳转刷新、前后端有效握手 | `alkaid_ifu_test` 要求实际提交指令；`alkaid_branch_jump` 覆盖控制流，最终与 Spike 32/32 GPR 签名比较 |
| F-IDU-01 | IDU/decode/ID pipe/RVC | RV32IM/Zicsr opcode、funct3/funct7、立即数、源/目的寄存器与执行单元选择 | `alkaid_idu_test` 要求观察到 OP/OP-IMM；arithmetic 镜像由 Spike 判定 |
| F-DISPATCH-01 | Dispatch/HDU/reserve stack/bypass | 发射、结构冒险、RAW/WAW 依赖、长延迟操作等待、旁路、flush、commit ID 生命周期 | `alkaid_dispatch_test` 要求至少 8 次 GPR 写回；mixed random 包含依赖/访存/循环，Spike 差分判定 |
| F-ALU-01 | EXU/ALU | ADD/SUB、逻辑、移位、有/无符号比较、LUI/AUIPC、x0 目的寄存器 | `alkaid_alu_test` 要求非 M 扩展整数 ALU 活动；arithmetic 覆盖数值 corner，Spike 差分判定 |
| F-MULDIV-01 | EXU MUL/DIV | 8 条 RV32M 指令、长延迟 busy/ready、结果写回、rd=x0 时完成与流水线释放 | `alkaid_muldiv_test` 要求实际发射 M 扩展指令；EXU 顶层自检、arithmetic 及两项 stress Spike 差分共同检查 |
| F-LSU-01 | LSU/AGU/hot-cache match | LB/LBU/LH/LHU/LW、SB/SH/SW、符号扩展、byte-enable、DTCM 请求/响应、load-use 与 WAW 依赖 | `alkaid_lsu_test` 要求 load/store 均出现；load_store 与 stress 程序用 Spike 签名判定 |
| F-CSR-01 | CSR/CSR EXU/CLINT | CSRRW/CSRRS/CSRRC 及立即数形式、trap 类 SYSTEM 指令、mcycle/minstret、CLINT 交互 | `alkaid_csr_clint_test` 要求 SYSTEM/CSR 发射；稳定 CSR 程序与 Spike 差分 |
| F-WBU-01 | WBU/GPR/writeback FIFO | ALU、LSU、MUL/DIV 多源写回；仲裁；FIFO；rd/commit ID；x0 写抑制；RAW/WAW 最终值 | `alkaid_wbu_test` 要求 GPR 写回；所有生成程序都检查 32 个 GPR 最终签名 |
| F-CORE-01 | core_top/ctrl | 至少 16 条指令提交、前后端推进、执行单元活动、`tohost` 协议、无超时 | `alkaid_core_system_test`、五个基础生成程序、两项 stress 共同检查 |

整核功能 covergroup 记录 11 类 opcode、六类 branch funct3、五类 load、
三类 store、八类整数 ALU funct3、七类 SYSTEM funct3、funct7 分类、rd
寄存器组、GPR write enable，以及 IF/Dispatch/ALU/MUL/DIV/LSU 活动和
IF×Dispatch 交叉覆盖。

## 3. Test case list

### 3.1 EXU 顶层与非 EXU 叶子模块用例

EXU 用例按 feature 拆分以便追踪，但由同一次 `exu_feature_tb` 运行、同一个
`exu` DUT 实例完成。

| Case ID | DUT/test | 激励规模与关键场景 | Pass criteria |
| --- | --- | --- | --- |
| TC-EXU-ALU | `exu`/`exu_feature_tb` | 13 类基础 ALU/link 操作、AGU forward 及输出 backpressure | result/rd/cid、forward valid/data 和 stall 全部正确 |
| TC-EXU-BRU | `exu`/`exu_feature_tb` | 6 类条件分支、JALR、预测回滚/目标错误、FENCE、非对齐 | redirect/rollback、预测器更新、目标地址和非对齐抑制正确 |
| TC-EXU-MUL | `exu`/`exu_feature_tb` | MUL/MULH/MULHSU/MULHU | 长延迟结果、rd/cid 正确且无超时 |
| TC-EXU-DIV | `exu`/`exu_feature_tb` | DIV/DIVU/REM/REMU、除零和 `INT_MIN/-1` 溢出 | 商/余数、特殊结果、rd/cid 正确且无超时 |
| TC-EXU-CSR | `exu`/`exu_feature_tb` | CSRRW/CSRRS/CSRRC | 旧值返回和 CSR 新值/地址正确 |
| TC-EXU-LSU | `exu`/`exu_feature_tb` | 5 类 load、3 类 store、AXI 响应 | load 扩展值与 store address/data/strb 正确 |
| TC-EXU-BYPASS | `exu`/`exu_feature_tb` | ALU 双 bank、LSU/MUL 旁路、旁路分支比较 | 三类来源数据和分支结果正确 |
| TC-EXU-TOP | `exu`/`exu_feature_tb` | ALU/CSR backpressure、中断、非对齐、ECALL、EBREAK、MRET | stall、写回抑制、redirect、异常/返回导出正确 |
| TC-UNIT-GPR | `gpr`/`alkaid_gpr_test` | x1–x31 双口读写和 forwarding，x0 写入全 1 | 双口读回/直通正确、x0=0；功能覆盖率≥99% |
| TC-UNIT-RVC | `rvc_decompressor`/`alkaid_rvc_test` | 8 个定向编码和全部 65536 个输入编码 | 定向解压值正确、任何输入均无 X 输出；功能覆盖率≥99% |
| TC-UNIT-PLIC | `plic_priority_arbiter`/`alkaid_plic_arbiter_test` | empty、single、8 个 winner、tie、64 个随机事务 | valid 与 winner ID 正确；功能覆盖率≥99% |
| TC-PLIC-PARAM17 | `plic_priority_arbiter_parameter_tb` | `NUM_SOURCES=17`，source 16 最高优先级、source 0 同优先级、清空请求 | 无数组越界；依次得到 max ID 16、低 ID 0 和 valid=0；测试日志 PASS |

统一命令：

```bash
make -f verif/Makefile module-coverage
```

### 3.2 riscv-dv 与 Spike 差分用例

| Case ID | 生成用例 | 主要内容 | 默认 iterations | 2026-07-29 结果 |
| --- | --- | --- | ---: | --- |
| TC-DV-ARITH | `alkaid_arithmetic` | RV32IM 算术、移位、比较、乘除法和数值 corner | 4 | PASS，32/32 GPR match |
| TC-DV-RANDOM | `alkaid_random` | 有界混合算术、分支、load/store、依赖和循环 | 8 | PASS，32/32 GPR match |
| TC-DV-BRANCH | `alkaid_branch_jump` | 六类条件分支、JAL/JALR、循环、子程序调用与返回 | 6 | PASS，32/32 GPR match |
| TC-DV-LSU | `alkaid_load_store` | 对齐 byte/halfword/word load/store 与依赖 | 6 | PASS，32/32 GPR match |
| TC-DV-CSR | `alkaid_csr` | 已实现 machine CSR 的稳定读改写序列 | 4 | PASS，32/32 GPR match |
| TC-DV-LSU-STRESS | `alkaid_load_store_stress` | 3000 指令、4 子程序、LSU hazard/WAW 压力 | 2 | seed 20260730 PASS，32/32 GPR match |
| TC-DV-RANDOM-STRESS | `alkaid_random_stress` | 4000 指令、4 子程序、混合 hazard/loop 压力 | 2 | seed 20260731 PASS，32/32 GPR match |

每个程序的判定链为：生成汇编 → GCC/objcopy → Spike `--log-commits` →
RTL 执行至 `tohost` → 检查 `tohost=1` → 提取 RTL 32 个 GPR 最终值 →
与 Spike 最终值逐字比较。提交日志条数仅作为诊断信息，不要求 RTL
微架构事件数与 Spike 指令日志数相同。

### 3.3 整核聚焦用例

| Case ID | Test class | riscv-dv 镜像 | 聚焦门槛 |
| --- | --- | --- | --- |
| TC-FOCUS-IFU | `alkaid_ifu_test` | `alkaid_branch_jump` | 至少一条指令提交 |
| TC-FOCUS-IDU | `alkaid_idu_test` | `alkaid_arithmetic` | 至少观察到一条 OP/OP-IMM |
| TC-FOCUS-DISPATCH | `alkaid_dispatch_test` | `alkaid_random` | 至少 8 次 GPR writeback |
| TC-FOCUS-ALU | `alkaid_alu_test` | `alkaid_arithmetic` | 至少一条非 M 扩展整数 ALU 指令 |
| TC-FOCUS-MULDIV | `alkaid_muldiv_test` | `alkaid_arithmetic` | 至少一条 M 扩展指令 |
| TC-FOCUS-LSU | `alkaid_lsu_test` | `alkaid_load_store` | load 和 store 均至少一次 |
| TC-FOCUS-CSR | `alkaid_csr_clint_test` | `alkaid_csr` | 至少一条 SYSTEM/CSR 指令 |
| TC-FOCUS-WBU | `alkaid_wbu_test` | `alkaid_arithmetic` | 至少一次 GPR writeback |
| TC-FOCUS-CORE | `alkaid_core_system_test` | 五个基础用例 | 至少 16 条提交且程序 `tohost=1` |

聚焦用例不是以“出现过一次”替代功能正确性检查；聚焦门槛证明目标模块
确实被激活，程序结果仍必须通过 Spike 架构签名差分，且 UVM error/fatal
计数必须为 0。

### 3.4 后端执行矩阵

| 后端 | 基础差分 | 聚焦用例 | 覆盖率原始格式 | 结果 |
| --- | ---: | ---: | --- | --- |
| 普通 Verilator | 5 | 0 | `coverage.dat` | 5/5 PASS |
| UVM package + Verilator | 5 | 8 | `coverage.dat` | 5/5 差分及 8/8 聚焦 PASS |
| Synopsys 系统环境 | 5 | 8 | `compile.vdb` + 13 个 `test.vdb` | 5/5 差分及 8/8 聚焦 PASS |

## 4. 覆盖率结果

### 4.1 2026-07-29 签核结果

| 后端/范围 | 原始 line | 审计后 line | 其他原始代码覆盖率 | 功能覆盖率 |
| --- | ---: | ---: | --- | ---: |
| Synopsys/URG，EXU 顶层模块环境 | 90.47% | 不使用排除 | condition 73.04%，toggle 52.18%，FSM 68.75%，branch 78.57% | 64/64 bins，group 100.00% |
| 普通 Verilator，core RTL | 235/301 = 78.07% | 235/235 = 100.00% | branch 79.52%，expr 90.97%，toggle 67.34% | 不作为签核源 |
| UVM package + Verilator，core RTL | 235/301 = 78.07% | 235/235 = 100.00% | branch 79.52%，expr 90.97%，toggle 67.34% | 不作为签核源 |
| Synopsys/URG，functional core | 88.58% | 99.16% | condition 78.81%，toggle 72.82%，FSM 68.75%，branch 80.48% | group 100.00% |

EXU 顶层回归完成 204 项自动检查，结果为 `pass=204 fail=0`，功能覆盖率
100.00%，URG group coverage 为 100.00%。三个非 EXU 隔离 UVM test
class 均为 `UVM_ERROR=0`、`UVM_FATAL=0`，功能覆盖率均为 100.00%，
合并 URG group coverage 也为 100.00%。17-source PLIC 参数用例单独
重编译运行并输出 `PLIC_PARAMETER_TEST_PASS`。

早期的 `alkaid_mul_test`、`alkaid_div_test`、`alkaid_agu_test` 和
`alkaid_hot_cache_test` 仍保留为问题定位用调试资产，但不再作为模块级
签核 DUT。MUL/DIV 等 EXU 子模块的正式判据来自 `exu_feature_tb` 的
EXU 顶层可见行为。

本项目的“代码覆盖率达到 98%”明确指**默认 RV32IM 配置下功能核、经过
审计的 line coverage 门禁**。branch、condition/expression、toggle 和
FSM 仍保留原始值，当前不宣称这些指标达到 98%。

### 4.2 不可达项处理原则

原始报告始终保留。只有以下类别可从 line signoff 分母中排除：

- 默认配置关闭的 RV64、Zba/Zbb/Zbs、misaligned data、LSU hot cache、
  fast redirect 代码；
- 闭合状态机的非法编码恢复分支；
- elaboration-time 常量构造函数；
- 由 `alkaid_soc_top` 单发射和固定 DTCM 握手契约证明不可达的复用 IP
  路径。

每条 Verilator 排除规则绑定 RTL 文件 SHA-256、行号和 native point
kind；每条 URG 排除规则绑定 RTL 文件 SHA-256，生成的 `.el` 文件自身
也绑定 SHA-256。脚本拒绝源文件变化、规则未命中、重复命中、排除已覆盖
点或 `.el` 被手工修改的情况。URG 使用 `-excl_strict` 再检查排除项。
VCS functional-core 层级还从统计范围中移除了四个仅用于测试平台性能
采样的 probe 实例。

相关策略文件：

- `verif/coverage/verilator_core_line_exclusions.json`
- `verif/coverage/vcs_core_line_exclusions.json`
- `verif/coverage/vcs_core_line_exclusions.el`
- `verif/coverage/core_functional.cm_hier`

## 5. 缺陷发现与回归

随机与参数验证发现并修复了两项 RTL 问题：

1. 参数化 PLIC 优先级仲裁器在 17 source 配置下存在 source 数量不是
   二次幂时的数组越界问题；由 `NUM_SOURCES=17` 定向测试复现并修复
   （commit `ce13f8e5`）。
2. 长延迟 MUL/DIV 指令以 `rd=x0` 为目的寄存器时，完成事件被错误丢弃，
   会使 dispatch/WAW 记账不能释放并最终卡住；由 riscv-dv stress 与
   Spike 差分定位并修复（commit `c2820fe7`）。

修复后两个 stress 用例均通过 32/32 GPR Spike 差分。

## 6. 复现命令与证据

```bash
# Synopsys 系统回归、功能覆盖率和审计后 98% line 门禁
python3 verif/scripts/riscv_dv_regress.py --resume --seed 1

# 普通 Verilator：五个 riscv-dv/Spike 差分与 98% line 门禁
make riscv_dv_verilator

# UVM package + Verilator：相同基础用例、八个聚焦用例与 98% line 门禁
make riscv_dv_uvm

# EXU 顶层及非 EXU 叶子模块回归与 99% 功能覆盖率门禁
make -f verif/Makefile module-coverage
```

关键结果文件：

- Synopsys manifest：`build/verif/riscv_dv/regression/manifest.json`
- EXU 顶层日志：`build/verif/exu_feature/run.log`
- EXU 顶层 URG 报告：`build/verif/coverage/exu/report/dashboard.txt`
- Synopsys 原始功能核报告：
  `build/verif/riscv_dv/regression/coverage/core_functional_raw/dashboard.txt`
- Synopsys 审计后功能核报告：
  `build/verif/riscv_dv/regression/coverage/core_functional_adjusted/dashboard.txt`
- Verilator manifest：
  `build/riscv_dv/verilator_signoff_current/manifest.json`
- UVM package + Verilator manifest：
  `build/riscv_dv/uvm_signoff_current/manifest.json`
- 每个程序的差分结论：各 manifest 所列 `diff_report`

当前尚未达到 98% 的 branch、condition/expression、toggle、FSM 指标是
后续覆盖率优化项。建议优先增加异常/中断时序、不同总线 backpressure、
分支预测状态转换、写回 FIFO 边界和 LSU 可选配置的独立配置回归；如果
要把这些指标也纳入签核，应分别设门禁，不能用 line coverage 代替。
