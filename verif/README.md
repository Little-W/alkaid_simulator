# Alkaid UVM、riscv-dv 与 Spike 回归

本目录提供六类验证，并对当前支持的 p3/p4/p5 三种流水线 profile 分别编译
和回归：

1. 以 `exu` 为唯一 DUT 范围的模块级自检，通过 EXU 公开接口覆盖
   ALU、BRU、MUL、DIV、LSU、CSR、旁路和顶层控制；非 EXU 的 `gpr`、
   `rvc_decompressor`、`plic_priority_arbiter` 保留隔离 UVM 测试。
2. RV64 MUL 默认迭代配置与分段配置，以及 RV32 面积恢复和单周期选择配置，
   覆盖 MUL、MULW、MULH、MULHSU、MULHU、写回暂停、计算期间复位和无效操作
   保护分支。
3. `reg_wb_fifo`、`ifu_axi_master`、`dispatch_pipe`、`dispatch`、
   `hdu`、`sbpu` 分别使用独立 coverage testbench、日志和 VDB。
4. IFU、IDU、Dispatch、ALU、Mul/Div、LSU、CSR/CLINT 和 WBU 的
   系统级聚焦 UVM 测试。
5. CPU 核心的完整流水、双 AXI 接口、控制转移、依赖处理和执行结果测试。
6. riscv-dv 随机程序、Spike 参考执行和 RTL 的 32 个 GPR 最终架构签名
   逐字比较。

流水线 profile 通过 `PIPELINE_STAGES` 选择，合法值为 `3`、`4`、`5`，默认
为 `5`。p3 为紧凑三段路径，p4 为四段 branch/dependency 路径，p5 为完整
五段 lookahead/写回路径。每个 profile 的结果分别写入
`build/verif/pipelines/p3`、`p4`、`p5`，不会共享 compile/test VDB。

## 最终 VDB 源码范围

最终 `merge_all` VDB 必须包含全部自研 RTL：`rtl/core`、`rtl/subsys`、
`rtl/utils`、`rtl/soc`以及分类为自研的`rtl/perips`文件。第三方 perip 仅可
按明确的文件清单排除；不能按`rtl/perips`目录整体排除，
`rtl/perips/perip_top.sv`必须进入最终 VDB。

在引用最终覆盖率前，执行 `TC-RTL-SCOPE-AUDIT`：对照编译文件清单、第三方
perip排除清单和VDB `modinfo.txt`，逐项确认自研 RTL 的文件与模块定义均存在。
当前 `merge_all_line.cm_hier`以`u_core`和指定模块树为主要选择对象，因此现有
覆盖率数字只能描述该已声明层级；完成source inventory并重建后，才可作为全部
自研 RTL 的最终结果。

完整的 RTL 文件到测试对应见
[`uvm/module_manifest.yaml`](uvm/module_manifest.yaml)。
模块 feature list、test case list、覆盖率统计方法和当前结果见
[`docs/design/verification_report.md`](../docs/design/verification_report.md)。

## 主机与容器范围

回归编排、Python、riscv-dv、GCC/binutils、Spike、Make 和结果检查均在
主机执行。主机上的 `vcs` 是编译穿透入口；VCS 编译产生的 `simv` 只通过
`scripts/run_simv.sh`、URG 只通过 `scripts/run_urg.sh` 进入
`almalinux8` 工具容器执行。不要在容器内执行 riscv-dv、编译测试程序或
运行 Spike。

## 常用命令

完整模块级验收（EXU 顶层、MUL 补充配置、三个隔离 UVM 测试和六个
独立模块用例）：

```bash
make -f verif/Makefile module-coverage
```

单独运行某个流水线 profile 的模块级回归：

```bash
make -f verif/Makefile module-coverage \
  PIPELINE_STAGES=3 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p3
```

一次运行三个 profile 的模块级回归和系统级差分：

```bash
make -f verif/Makefile pipeline-module-coverage
make -f verif/Makefile pipeline-system-coverage

# 只生成 p3/p4/p5 的 SoC reference VDB（merge_soc 会自动调用）
make -f verif/Makefile pipeline-soc-reference-coverage
```

`pipeline-system-coverage` 每个 profile 运行 5 个 riscv-dv 基础用例和 8 个
聚焦 UVM 用例。p3 单配置的 `retire_cg` 原始值为 97.98%，p4/p5 为 100%；
检查时排除仅用于矩阵标识的 `pipeline_cg`。`pipeline-coverage` 会先生成
三个 profile 的 `merge_soc` 产品视图，再运行不带 waiver 的 `merge_all`。
后者通过 URG `code_union` 合并 p3/p4/p5，并强制最终 merged line 和
function/group coverage 均为 100%。在把该结果写作全部自研 RTL 覆盖率前，
还必须通过上述source inventory检查，并确认`perip_top.sv`已进入最终 VDB。

覆盖率合并分为两个 Make 对象。它们的输入和 waiver 规则不同：

```bash
# merge_all：合并 p3/p4/p5 的全部配置；不允许任何 waiver；line/function 必须 100%
make -f verif/Makefile merge_all

# 仅重试已经生成的 p3/p4/p5 VDB 合并；不重新运行仿真
make -f verif/Makefile merge_all_vdb

# 仅重试一个 profile 的 multi VDB 合并；例如 p4
make -f verif/Makefile merge_profile_multi \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

# 仅刷新已有 SoC union VDB 的 raw report、waiver audit 和 elfilelist
# p3
make -f verif/Makefile module-system-waiver-refresh \
  PIPELINE_STAGES=3 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p3

# p4
make -f verif/Makefile module-system-waiver-refresh \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

# p5
make -f verif/Makefile module-system-waiver-refresh \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5

# merge_soc：分别生成 p3/p4/p5 的产品 SoC VDB，可使用各自关闭功能的代码 coverage waiver
make -f verif/Makefile merge_soc
```

`module-system-waiver-refresh` 只读取所选 profile 已有的
`coverage/module_system/module_system_union_rv32_single.vdb`，重建 raw
`report/`、waiver audit、各 metric 的 `.el` 文件和
`soc_line_waivers.elfilelist`，随后生成 waived report。它不启动仿真，也不
重新执行任何 VDB merge。该目标内部将实例和模块定义 raw line 门槛均设为 0，
仅用于重新生成报告与 waiver 文件；`merge_all` 仍使用全部 profile 的 raw
`code_union`，其 module-definition line 与 group/function 门禁不受影响。

`merge_all` 的证据写入 `build/verif/coverage/merge_all/manifest.json`。它读取
每个 profile 的 `module_system_multi.vdb`，使用 URG `code_union` 合并全部
模块、系统和参数配置；line、condition、branch、FSM、toggle、assertion 以及
function/group 均来自这个 raw union。该对象不读取 `.el` 或
`soc_line_waivers.elfilelist`，不传 `-elfile`、`-elfilelist`、
`-excl_propagation` 或 `-excl_strict`，也不删除任何 raw bin。p3、p4、p5
metadata、源文件版本、profile bins 和所有输入 VDB 缺一项都会使命令失败。
最终结果还要求source inventory包含全部自研 RTL，并以明确文件清单排除第三方
perip；`perip_top.sv`不属于可排除项。

`merge_soc` 不创建跨 profile 的总报告。它先确保三个 profile 的模块/系统
VDB 和 SoC reference VDB 已生成，再对每个 profile 调用
`module-system-merge-existing COVERAGE_VARIANT=soc`，因此重试合并不会重新
仿真。每个 profile 都有自己的 `alkaid_soc_top` reference VDB、raw report、
`soc_line_waivers.json`、`soc_line_waivers.elfilelist` 和 waived report，文件
位于 `build/verif/pipelines/p*/coverage/module_system/`。`elfilelist` 列出按
metric 生成的 `.el` 文件；它从同一份已审计源码行目标中选择
line、condition、branch、FSM、toggle、assert 的可覆盖对象。加载时
`-excl_propagation` 只把 line exclusion 传播到 condition/branch；FSM、toggle
和 assert 仍仅由各自的 `.el` 记录处理。waiver 仅用于该 profile 的 SoC 代码覆盖视图，且
只能对应确实由参数关闭的 RTL 分支；raw report 仍须保留，function/group 不
使用 waiver。

某个目标在某一 metric 没有同源码行对象时，生成器不创建该 metric 的空 `.el`
文件，并在 `soc_line_waivers.json` 的 `metric_elfiles` 中记录
`status: no_matching_objects`。这种记录不允许扩大排除范围，也不影响其他
metric 或 function/group。

以下情况禁止使用 waiver：隐藏失败的功能用例或缺失 VDB，排除已开启且软件
可到达的 RTL，排除 covergroup/group/function，按模块或文件大范围排除，或者
把 `merge_soc` 的 waived 100% 当作 `merge_all` 的 raw 100%。waiver 生成器
要求每个目标包含源码行、关闭原因和补充 case，并在 multi `modinfo.txt`
中确认该目标至少由一个兼容配置命中；任一目标缺失时返回失败。

功能覆盖率设置固定在 `verif/Makefile` 和 `alkaid_system_pkg.sv`：VCS 编译与
仿真使用 `-cm line+cond+branch+fsm+tgl+assert` 和
`-cm_instr strict_check`；系统 UVM 采样 `retire_cg`（已接受指令的
opcode/功能字段）、`stage_cg`（前端、分发和各执行单元活动）以及
`pipeline_cg`（p3/p4/p5 profile）。单 profile group 门禁只排除用于 profile
标识的 `pipeline_cg`，跨 profile `merge_all` 保留并检查全部 group；任何
waiver 都不作用于 function/group。

本文的 `function/group` 指 SystemVerilog covergroup 的功能组覆盖，正式数值
来自 URG 的 `Total Groups Coverage Summary`，不是对某个 Verilog function
单独做排除。`merge_all` 的功能组门禁为 `263/263`；源码 line 门禁单独读取
`Total Module Definition Coverage Summary`。

只运行 EXU 顶层功能与覆盖率门禁：

```bash
make -f verif/Makefile exu-coverage
```

只运行 EXU LSU 上电状态恢复补充用例：

```bash
make -f verif/Makefile exu-lsu-state-recovery-coverage
```

只运行 RV64 MUL 独立配置：

```bash
make -f verif/Makefile mul-rv64-coverage
```

运行用于合并line统计的RV64分段配置：

```bash
make -f verif/Makefile mul-rv64-segmented-coverage
```

运行RV32面积配置上电恢复用例：

```bash
make -f verif/Makefile mul-area-recovery-coverage
```

运行RV32单周期选择和无效操作覆盖用例：

```bash
make -f verif/Makefile mul-rv32-single-coverage
```

只运行三个非 EXU 隔离 UVM 测试：

```bash
make -f verif/Makefile unit-coverage
```

运行六个按模块拆分的补充 coverage 用例：

```bash
make -f verif/Makefile coverage-directed-coverage
```

单独运行其中一个模块，例如 `hdu`：

```bash
make -f verif/Makefile coverage-directed-hdu-coverage
```

在生成 module + system 合并报告后，检查产品默认配置的全部未命中
源码行是否均由补充用例执行：

```bash
make -f verif/Makefile non-dead-line-coverage
```

完整 riscv-dv、Spike 差分、系统聚焦测试和系统覆盖率门禁（默认 p5）：

```bash
python3 verif/scripts/riscv_dv_regress.py
```

直接运行单个 profile 的系统回归：

```bash
python3 verif/scripts/riscv_dv_regress.py \
  --pipeline-stages 4 \
  --build-root $PWD/build/verif/pipelines/p4
```

默认生成产品 SoC 版本。针对某个 profile 时，应把构建根目录指向该 profile；例如
p5：

```bash
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=soc \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

该数据库以单独编译的 `alkaid_soc_top` 作为参考设计，自动拒绝 testbench、
UVM package 和其他非 RTL 源码。生成保留多种参数配置、模块测试顶层和功能
覆盖定义的版本：

```bash
make -f verif/Makefile module-system-coverage COVERAGE_VARIANT=multi \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

使用主机脚本进入工具容器，打开某个 profile 的 SoC 版本并自动载入代码 coverage waiver：

```bash
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=soc \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

打开该 profile 的多配置版本：

```bash
make -f verif/Makefile module-system-coverage-verdi COVERAGE_VARIANT=multi \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

覆盖率合并完成后，也可以分别打开两个最终对象。以下目标只读取已有 VDB，
不会重新仿真；SoC 目标中的 `PIPELINE_STAGES` 和 `VERIF_BUILD_ROOT` 必须
指向同一个 profile：

```bash
# p3/p4/p5 的 raw merge_all VDB；不载入 waiver
make -f verif/Makefile merge-all-verdi

# p4 SoC waived view
make -f verif/Makefile merge-soc-verdi \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4

# p4 SoC raw view，不载入 waiver，便于核对原始分母
make -f verif/Makefile merge-soc-raw-verdi \
  PIPELINE_STAGES=4 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p4
```

`merge-all-verdi` 打开
`build/verif/coverage/merge_all/pipeline_matrix.vdb`，使用
`verif/coverage/merge_all_line.cm_hier`；`merge-soc-verdi` 和
`merge-soc-raw-verdi` 打开 profile 目录下的
`module_system_union_rv32_single.vdb`，前者自动载入该 profile 的
`soc_line_waivers.elfilelist`，并传入 `-excl_propagation` 和
`-excl_strict`；后者不载入任何 waiver。也可使用下划线别名
`merge_all_verdi`、`merge_soc_verdi`、`merge_soc_raw_verdi`，或带
`-coverage-verdi` 的别名 `merge-all-coverage-verdi`、
`merge-soc-coverage-verdi`。

SoC 版本对应的直接命令（将 `p5` 替换为目标 profile）为：

```bash
verif/scripts/run_verdi_cov.sh -cov \
  -covdir "$PWD/build/verif/pipelines/p5/coverage/module_system/module_system_union_rv32_single.vdb" \
  -metric line -metric cond -metric branch -metric fsm -metric tgl \
  -metric assert -metric group -group ratio \
  -guiConf "$PWD/build/verif/verdi_cov/vdCov.conf" \
  -hier "$PWD/verif/coverage/soc_core.cm_hier" \
  -elfilelist "$PWD/build/verif/pipelines/p5/coverage/module_system/soc_line_waivers.elfilelist" \
  -excl_propagation \
  -excl_strict
```

所有 Make 的 Verdi 目标都传入 line、condition、branch、FSM、toggle、assert
和 group metric，并用 `-group ratio` 计算功能组总分。`run_verdi_cov.sh` 会在
`build/verif/verdi_cov/vdCov.conf` 不存在时自动创建空配置，并在调用方未传入
`-guiConf` 时自动追加该路径；上述直接命令显式给出相同路径，便于复查。因此
启动时不会再查找工作目录或用户目录下的同名文件。
Verdi 生成的 `build/verif/verdi_cov/vdCovLog/vdCov.cmd` 应包含
`-metric {line cond branch fsm tgl assert group }` 和
`-compute_group_by_ratio`。

SoC waived view 使用 `-elfilelist`。`-excl_propagation` 把 line exclusion
传播到 condition/branch；同一源码行的 FSM、toggle、assert 对象仅在相应 `.el`
存在时排除。group/function 不在该文件列表中，也不会因 waiver 改变。`merge_all` 始终以
raw VDB 打开，不传任何 waiver 文件或排除参数。

该命令只打开已有 VDB，不会重新运行回归。截图时查看
`Total Coverage Summary` 和 `Total Module Definition Coverage Summary`，
载入该 profile 的 waiver 后，p3、p4、p5 的实例 line 分别为
`810/810`、`1047/1047`、`1108/1108`，模块定义 line 分别为
`722/722`、`979/979`、`1021/1021`。对应的 raw 模块定义 line 为
`722/778 = 92.80%`、`979/1049 = 93.33%`、`1021/1091 = 93.58%`；
实例 raw line 为 `810/866 = 93.53%`、`1047/1117 = 93.73%`、
`1108/1178 = 94.06%`。各数据库顶层为 `alkaid_soc_top`，RTL 源文件数为
82；模块定义数按 profile 为 p3=57、p4=56、p5=59。waiver 审计目标/基础
块分别为 p3 `56/40`、p4 `70/53`、p5 `70/53`。

多配置 VDB 为 `module_system_multi.vdb`，包含产品系统、EXU 全功能、
UVM leaf、六个模块测试、RV64默认迭代、RV64分段、RV32面积恢复和RV32
单周期选择、RV64 RVC 全编码和 EXU 性能探测配置。p3、p4、p5 的
`manifest_multi.json` 均记录 15 个输入 VDB；其 metadata 分别为
`23/84/269`、`23/80/269`、`23/83/269`（顶层/模块定义/源文件记录）。
multi 合并不载入 waiver。各 profile 的 multi 原始 group 为 p3 `259/263`、
p4 `261/263`、p5 `261/263`，跨 profile 的 `merge_all` 才是完整的
`263/263 = 100.00%`。

### 当前覆盖率合并结果

结果以 2026-08-03 生成的 manifest 和 dashboard 为准：

| Make 对象 | 输入与报告 | line 结果 | group/function 结果 | waiver |
| --- | --- | --- | --- | --- |
| `merge_soc` p3 | `build/verif/pipelines/p3/coverage/module_system/` | raw module `722/778 = 92.80%`; waived `722/722 = 100.00%` | 不使用 waiver 检查功能组 | 56 个目标，40 个基础块 |
| `merge_soc` p4 | `build/verif/pipelines/p4/coverage/module_system/` | raw module `979/1049 = 93.33%`; waived `979/979 = 100.00%` | 不使用 waiver 检查功能组 | 70 个目标，53 个基础块 |
| `merge_soc` p5 | `build/verif/pipelines/p5/coverage/module_system/` | raw module `1021/1091 = 93.58%`; waived `1021/1021 = 100.00%` | 不使用 waiver 检查功能组 | 70 个目标，53 个基础块 |
| `merge_all` | `build/verif/coverage/merge_all/manifest.json` | module-definition `1939/1939 = 100.00%`（raw、无 waiver） | group `263/263 = 100.00%` | 禁止使用 |

`merge_all/report_line/dashboard.txt` 的总 line 是 `3280/3561 = 92.11%`，其中
包括各 testbench top；正式 line 门禁使用 `merge_all_line.cm_hier` 的
module-definition scope，因此门禁值为上表的 `1939/1939`，不能用 dashboard
总行数代替 RTL 模块定义结果。完整的 `merge_all` 输入清单和报告路径均记录
在 `build/verif/coverage/merge_all/manifest.json`。

脚本对Verdi coverage设置
`VCS_USE_MALLOC=1`，避免 W-2024.09-SP1 使用默认分配器读取合并 VDB
时发生段错误；运行日志写入 `build/verif/verdi_cov/`。

主仓库中的普通 Verilator 回归和移植 UVM 包后的 Verilator 回归：

```bash
make riscv_dv_verilator
make riscv_dv_uvm
```

失败后复用已经生成并编译的 ELF：

```bash
python3 verif/scripts/riscv_dv_regress.py --resume
```

单个系统镜像也可直接运行：

```bash
make -f verif/Makefile system-run \
  IMAGE_PREFIX=/absolute/path/to/test \
  TOHOST=80100000 \
  RUN_NAME=my_test \
  UVM_TEST=alkaid_core_system_test
```

Spike 可重建到 `verif/tools/spike`：

```bash
verif/scripts/build_spike.sh
```

## 相同用例与覆盖率统计方法

三个系统级后端统一从
[`deps/tools/alkaid_coverage_suite.json`](../deps/tools/alkaid_coverage_suite.json)
读取五个 riscv-dv 基础用例以及八个聚焦测试对应。它们使用相同的
测试定义，但每个后端独立生成、执行并保存结果，不能把不同工具生成的
原始覆盖率数据库混在一起。

覆盖率后处理明确分成两条流水线：

| 仿真后端 | 原始数据 | 合并与报告工具 | 可交换报告 |
| --- | --- | --- | --- |
| 普通 Verilator、UVM+Verilator | `coverage.dat` | `verilator_coverage` | LCOV `merged.info`、JSON |
| Synopsys 工具链 | `compile.vdb`、`test.vdb` | `urg` | URG text/HTML、合并 VDB |

[Verilator 官方覆盖率工具文档](https://verilator.org/guide/latest/exe_verilator_coverage.html)
规定 `coverage.dat` 由 `verilator_coverage` 读取；`--write` 合并为
Verilator 数据格式，`--write-info` 导出 LCOV。
[Synopsys 官方验证方法手册](https://www.synopsys.com/content/dam/synopsys/partners/document/synopsys-verification-reference-methodology-cookbook-for-bluespec-risc-v-processors.pdf)
则使用 URG 合并 VCS 产生的 VDB。因此：

- 不向 URG 传入 `coverage.dat` 或 LCOV；
- 不向 `verilator_coverage` 传入 VDB；
- 不生成跨工具的“合并覆盖率百分比”；
- 只在 RTL 文件范围、宏配置和指标名称一致时并排比较最终统计值，并注明
  line、branch、FSM、toggle 的插桩行为仍可能不同。

2026-07-29 回归中，普通 Verilator 与 UVM+Verilator 的五个基础
用例均与 Spike 32/32 GPR 签名一致；UVM+Verilator 的八个聚焦测试也
全部通过。两者的 core native line 原始覆盖率均为 235/301=78.07%，
当前不应用覆盖率调整，也不设置 line 门禁。

Synopsys 流程的每个 profile 均完成 5 个基础差分用例和 8 个聚焦测试；每个
基础用例的 Spike/RTL 结果为 32/32 GPR 签名一致。功能核 raw line（实例）
分别为 p3 `89.61%`、p4 `89.35%`、p5 `90.83%`，对应 module-definition
line 分别为 `88.43%`、`88.66%`、`90.10%`。系统 group 门禁排除仅用于
profile 标识的 `pipeline_cg`，p3 的 `retire_cg` 为 `97.98%`，p4/p5 为
`100.00%`。

SoC 版本只保留 RTL 参考设计；每个 profile 的 raw 与 waiver 后数值见上方
“当前覆盖率合并结果”表。功能组检查在各自系统和模块报告中进行，testbench
代码与 covergroup 定义不进入 SoC 代码覆盖 VDB。profile 的非 dead line
补充检查均通过：p3 `88/88`、p4 `104/104`、p5 `93/93`，完整结果记录在
各 profile 的 `non_dead_line_manifest.json`。

RV64默认迭代配置使用单独的`XLEN=64`编译结果，不写入SoC版本。
三个 profile 均完成 `61/61` 项端口级检查；`mul` 模块 raw line 为
`215/237 = 90.72%`，该独立报告与分段配置均写入 multi 版本，并使用不同
测试顶层保存各自的设计和覆盖数据。

`USE_SEGMENTED_RV64=1`选择原有64位分段计算代码，默认值为0，因此产品
默认RV64迭代实现不变。该配置复用同一组55项端口级检查并单独报告；
分段配置 raw line 为 `193/227 = 85.02%`。RV32 面积配置恢复用例完成
7 项检查，raw line 为 `116/131 = 88.55%`；RV32 单周期选择用例完成
2/2 项检查，raw line 为 `50/53 = 94.34%`。RV64 RVC 全编码用例完成
`65545/65545` 项检查，`rvc_decompressor` 模块 line 为 `67/67`；EXU
性能探测完成 `20/20` 项检查，探测 scope line 为 `87/87`。这些配置的
兼容数据写入各 profile 的 multi VDB；只有兼容的 RV32 数据进入对应 SoC
参考设计。

若 URG 报告阶段异常，可先运行完全不含 UVM、riscv-dv 和 Verilator 的
单模块自检：

```bash
make -f verif/Makefile urg-smoke
```

W-2024.09-SP1 在当前 AlmaLinux 8 容器中使用默认 Synopsys allocator
读取 VDB 时，会在 `libsnpsmalloc.so:mem_malloc()` 与 UCAPI/SQLite
调用链中段错误。`scripts/run_urg.sh` 仅对 URG 设置
`VCS_USE_MALLOC=1`，不会改变 VCS 编译或 `simv` 环境。修复后，完全不含
UVM、riscv-dv 和 Verilator 的 VCS-only 自检可以正常生成 URG 报告。

## 默认与压力测试

默认回归包含：

- `alkaid_arithmetic`
- `alkaid_random`
- `alkaid_branch_jump`
- `alkaid_load_store`
- `alkaid_csr`

`alkaid_random` 和 `alkaid_load_store` 是长度受控的可重复回归，长延迟
M 指令由 arithmetic 回归以及 EXU 顶层的 MUL/DIV 路径测试覆盖。

`testlist.yaml` 还保留了非默认压力项
`alkaid_random_stress`、`alkaid_load_store_stress` 和
`alkaid_illegal_ebreak`。前两项曾发现 `rd=x0` 的长延迟 MUL/DIV 完成
事件未释放 dispatch 记账的问题；RTL 修复后，load/store stress
（seed 20260730）和 random stress（seed 20260731）均已通过 Spike
32/32 GPR 差分。它们因运行时间较长仍不进入默认快速门禁。

## 可追溯结果

每个 profile 的回归和覆盖率文件都位于独立的
`build/verif/pipelines/p{3,4,5}/` 根目录：

- `riscv_dv/regression/manifest.json`：版本、seed、ELF、tohost、
  Spike/RTL 日志和 5 个基础及 8 个聚焦用例结果；
- `riscv_dv/regression/diff/*.txt`：逐程序 Spike 差分结论；
- `riscv_dv/regression/coverage/system/dashboard.txt`：系统 raw 报告；
- `riscv_dv/regression/coverage/core_functional_raw/dashboard.txt`：
  功能核 raw 报告；
- `coverage/exu/report/dashboard.txt`：EXU 顶层功能与代码覆盖率；
- `coverage_directed/<module>/run.log` 和
  `coverage/coverage_directed/<module>/report/`：六个独立模块用例日志与
  URG 报告；
- `coverage_directed/exu_lsu_state_recovery/run.log` 和对应报告：LSU 上电
  状态恢复补充用例；
- `mul_rv64/run.log`、`mul_rv64_segmented/run.log`、`mul_area_recovery/run.log`、
  `mul_rv32_single/run.log`：MUL 各配置自检日志；
- `coverage/mul_rv64/report/`、`coverage/mul_rv64_segmented/report/`、
  `coverage/mul_area_recovery/report/`、`coverage/mul_rv32_single/report/`：
  对应 URG 报告；
- `rvc_rv64/run.log` 与 `coverage/rvc_rv64/report/`：65545 项 RVC 编码检查；
- `perf_probe/run.log` 与 `coverage/perf_probe/report/`：20 项 EXU 性能探测；
- `coverage/module_system/manifest.json`：该 profile SoC 合并元数据、raw/waived
  报告和 waiver 审计结果；
- `coverage/module_system/manifest_multi.json`：该 profile 的 15 个输入 VDB
  及 multi 合并元数据；
- `coverage/module_system/non_dead_line_manifest.json`：该 profile 的未命中
  RTL 源码行补充检查。

三个 profile 的跨配置合并证据集中在：

- `build/verif/coverage/merge_all/manifest.json`：p3/p4/p5 `code_union` 的
  输入清单、`report_line/dashboard.txt` 和 `report_multi/dashboard.txt`；
- `docs/design/line_coverage_audit.md`：raw line 未命中点的分类和检查结果。
