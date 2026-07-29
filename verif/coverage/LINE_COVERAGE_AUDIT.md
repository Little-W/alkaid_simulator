# Line coverage 未命中项检查

检查日期：2026-07-29

## 1. 检查对象与最终结果

当前 RTL 更新后，检查脚本直接读取产品默认配置、各补充配置和最终合并
报告的URG `modinfo.txt`，由报告内容确定检查目标。产品默认配置中每个
未命中源码行都必须在至少一个补充报告中命中。当前waiver目标的功能、
信号和原因按源码行分组审核；RTL变化产生未说明的新目标时脚本直接失败。
最终VDB还必须只有
`alkaid_soc_top`一个顶层，且全部源文件都来自SoC RTL目录。

原始报告不使用waiver；Verdi打开SoC版本时载入自动生成的line waiver：

| 项目 | 结果 |
| --- | --- |
| 产品默认 CPU 核心实例 raw line | 982/1070 = 91.78% |
| 该实例未命中源码行 | 88 |
| 补充报告命中结果 | 88/88 = 100.00% |
| 最终SoC RTL实例 raw line | 1016/1070 = 94.95% |
| 最终SoC RTL模块定义 raw line | 930/984 = 94.51% |
| SoC Verdi实例line | 1016/1016 = 100.00% |
| SoC Verdi模块定义line | 930/930 = 100.00% |
| 最终VDB中的testbench源文件 | 0 |
| SoC `.el` | 54个源码行目标、39个URG基础块 |
| multi VDB | 19个顶层、76个模块定义、263个源文件 |

产品默认 CPU 核心实例的 88 个未命中源码行，均可由已实现的其他功能配置
或模块公开接口执行。EXU 全功能配置、LSU 状态恢复、MUL 补充配置和六个
独立模块用例已全部执行这些源码行。检查脚本会在 RTL 行号变化、目标项
缺失时返回非零状态；合并脚本会在SoC VDB出现非RTL源文件或其他顶层时
返回非零状态。waiver生成脚本还要求54个目标均存在其他配置的执行记录，
随后使用`-excl_strict`生成独立报告并检查两个line总值均为100%。

### 1.1 SoC waiver内容、原因与multi检查

waiver对象是下列源码行中的line coverage基础块，不是整个RTL模块或整个
信号。受影响状态信号和选择结果仍保存在RTL中，并在multi原始报告中执行。

| 模块与源码行 | 功能及受影响信号 | SoC版本未命中的原因 | multi检查 |
| --- | --- | --- | ---: |
| `exu_alu` 650～654 | word位计数与循环移位；`word_res32`及五类word结果 | XLEN=32产品译码不会提交RV64 word类选择值 | 5/5 PASS |
| `exu_alu` 736～737、798 | CLZ、CTZ、CPOP；`normal_bitcount_res`、`normal_res` | 产品配置关闭Zbb | 3/3 PASS |
| `exu_alu` 748～761 | Zba/Zbb/Zbs扩展；`normal_rare_res`及14类扩展结果 | 产品配置关闭Zba、Zbb和Zbs | 14/14 PASS |
| `exu_lsu` 797～802 | 非对齐load第二拍；六个`split_load_*_q`状态寄存器 | 产品配置关闭`ENABLE_MISALIGNED_DATA` | 6/6 PASS |
| `exu_lsu` 1350、1352 | hot-cache与非对齐load写回；`current_reg_wdata` | 产品配置同时关闭hot cache和非对齐访存 | 2/2 PASS |
| `exu_lsu` 1423、1425～1428、1433～1436、1438 | 输入请求FIFO；读写指针、计数、空和满状态 | 固定DTCM响应及当前系统激励不产生独立push/pop反压状态 | 10/10 PASS |
| `exu_lsu` 1541～1542 | 写FIFO第二项；`write_fifo1_data`、`write_fifo1_strb` | 固定DTCM写响应不会使请求积累到第二项 | 2/2 PASS |
| `exu_lsu` 1559～1561、1565～1567、1571～1572 | 写FIFO；读写指针和计数 | 固定DTCM写通道不产生独立及同时push/pop的三类时序组合 | 8/8 PASS |
| `exu_lsu` 1588～1589、1593～1594 | 写响应计数；`write_resp_count` | 固定DTCM响应不产生地址接收与响应返回分离状态 | 4/4 PASS |
| 合计 | 54个源码行、39个URG基础块 | SoC Verdi视图载入`.el` | **54/54 PASS** |

EXU全功能测试执行ALU扩展选择、非对齐访存和hot-cache选择，LSU状态恢复
测试从公开接口控制请求及响应时序，执行FIFO和写响应状态。multi报告不
载入`.el`；脚本读取`report_multi/modinfo.txt`确认54项计数均大于0，
并把逐项目标、原因、受影响信号和命中模块定义写入
`soc_line_waivers.json`，把汇总写入`manifest_multi.json`。

## 2. 产品默认配置未命中源码行的用例结果

| 模块 | source line | 行数 | 独立用例 | 结果 |
| --- | --- | ---: | --- | --- |
| `exu_alu` | 650～654、736～737、748～761、798 | 22 | Zba/Zbb/Zbs ALU 用例 | 22/22 PASS |
| `exu_lsu` | 797～802、1350、1352、1423、1425～1428、1433～1436、1438、1541～1542、1559～1561、1565～1567、1571～1572、1588～1589、1593～1594 | 32 | split load、hot cache、队列反压和状态恢复用例 | 32/32 PASS |
| `exu_mul` | 194～197、199～202、208～213 | 14 | `TC-EXU-MUL-BUFFER` | 14/14 PASS |
| `reg_wb_fifo` | 72～75、99～100 | 6 | `TC-WBFIFO-DEPTH1-CONCURRENT` | 6/6 PASS |
| `ifu_axi_master` | 371、392～394 | 4 | fast redirect、错误响应、FIFO 同周期入队与出队 | 4/4 PASS |
| `dispatch_pipe` | 522 | 1 | `TC-DPIPE-HOT-STALE` | 1/1 PASS |
| `dispatch` | 476 | 1 | `TC-DSP-LSU-DELAYED` | 1/1 PASS |
| `hdu` | 581 | 1 | rs2 owner 保持后重新分配 | 1/1 PASS |
| `sbpu` | 520～522、524 | 4 | 固定宽度、深度 2 的 RAS 压入、满状态、弹出和次项提升 | 4/4 PASS |
| `mul` | 484～486 | 3 | `TC-MUL-AREA-RECOVERY` | 3/3 PASS |
| 合计 | — | 88 | EXU、恢复用例、MUL 补充配置和六个独立模块用例 | 88/88 PASS |

六个非 EXU 模块用例分别使用独立 testbench、独立 `simv`、独立日志和
独立 VDB：

- `reg_wb_fifo_cov_tb.sv`
- `ifu_axi_master_cov_tb.sv`
- `dispatch_pipe_cov_tb.sv`
- `dispatch_cov_tb.sv`
- `hdu_cov_tb.sv`
- `sbpu_cov_tb.sv`

MUL 使用两个额外配置：

- `mul_area_recovery_tb.sv`
- `mul_rv64_tb.sv` 的 `USE_SEGMENTED_RV64=1` 配置

全部用例都从 DUT 端口提供激励，不使用 `force`，也不写入内部状态。
层次化名称仅用于读取状态，以确认目标事务确实发生。

LSU 和 RV32 面积乘法状态恢复用例只在首个时钟前保持复位无效，使未初始
化状态执行 RTL 已有的恢复赋值；随后施加正常复位并完成全部端口级检查。

## 3. MUL 补充配置

| 配置 | 端口级检查 | `mul` raw line | 用途 |
| --- | ---: | ---: | --- |
| RV64 默认迭代，`USE_SEGMENTED_RV64=0` | 55/55 PASS | 199/224 = 88.84% | 验证默认 RV64 MUL、MULW、MULH、MULHSU、MULHU、反压和计算期间复位 |
| RV64 分段，`USE_SEGMENTED_RV64=1` | 55/55 PASS | 193/227 = 85.02% | 验证 64 位部分积、行累加、MULW 符号扩展和结果选择 |
| RV32 面积恢复，`AREA_OPT=1` | 7/7 PASS | 112/127 = 88.19% | 验证未初始化状态恢复、正常复位和基础 MUL |

`USE_SEGMENTED_RV64` 默认值为 0，产品默认 RV64 继续选择迭代实现。设置
为 1 时才选择分段实现；同一组 55 项端口级检查同时用于两个 RV64 配置。
默认迭代配置保持单独报告，不写入SoC版本。两个RV64配置使用不同测试顶层，
并与RV32面积配置一起写入multi版本。

单个补充配置的 raw line 不要求达到 100%，因为每个配置只包含并执行自己
可用的设计分支。SoC版本只使用RV32参考设计；multi版本使用`code_union`
同时保存不同XLEN、互斥参数和testbench定义。

## 4. raw line 与源码行检查的关系

产品默认 CPU 核心实例关闭 C、A、Zba、Zbb、Zbs、非对齐数据和 LSU
hot cache，并采用固定的单发射 SoC 连接方式。其他配置和独立模块
testbench 属于不同设计展开结果，URG 不会把这些实例的计数写回产品默认
CPU 核心实例。因此：

- 产品默认 CPU 核心实例 raw line 为 982/1070 = 91.78%；
- 最终 VDB 以 `alkaid_soc_top` 为唯一顶层，只保留SoC RTL设计；
- 兼容的系统、`exu_mul`、RV32 MUL恢复和六个独立模块数据按模块名称
  导入；
- 产品默认配置未命中源码行检查结果为 88/88；
- 最终SoC RTL实例raw line为1016/1070=94.95%；
- 最终SoC RTL模块定义raw line为930/984=94.51%；
- SoC waiver从当前raw report生成54个目标，并核对每项已有原因说明；
- Verdi载入waiver后，实例line为1016/1016，模块定义line为930/930；
- multi版本不载入waiver，保留多配置和testbench的原始数据。

## 5. 自动检查

先生成模块级和系统级报告，再执行：

```bash
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=soc
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=multi
make -f verif/Makefile non-dead-line-coverage
```

生成结果：

- `build/verif/coverage/module_system/non_dead_line_manifest.json`
- `build/verif/coverage/module_system/manifest.json`
- `build/verif/coverage/module_system/soc_line_waivers.el`
- `build/verif/coverage/module_system/soc_line_waivers.json`
- `build/verif/coverage/module_system/report_waived/dashboard.txt`
- `build/verif/coverage/module_system/manifest_multi.json`
- `build/verif/coverage/module_system/report_multi/dashboard.txt`

前一个 manifest 记录 `target_count=88`、`covered_count=88`、
`missing_count=0` 和 `union_uncovered_count=null`。RTL 更新后，脚本会
从当前产品报告重新取得目标行，再逐项检查全部补充报告；新增或移动的
waiver目标还必须补充功能、信号和原因说明。SoC manifest记录顶层、模块数、
RTL源文件数、每次URG导入结果和waiver文件；multi manifest记录全部输入
数据库、设计清单以及
`soc_waiver_coverage.target_count=54`、
`soc_waiver_coverage.covered_count=54`和`missing_count=0`。
