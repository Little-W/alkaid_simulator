# Alkaid UVM、riscv-dv 与 Spike 回归

本目录提供六类验证：

1. 以 `exu` 为唯一 DUT 范围的模块级自检，通过 EXU 公开接口覆盖
   ALU、BRU、MUL、DIV、LSU、CSR、旁路和顶层控制；非 EXU 的 `gpr`、
   `rvc_decompressor`、`plic_priority_arbiter` 保留隔离 UVM 测试。
2. RV64 MUL 独立配置，覆盖 MUL、MULW、MULH、MULHSU、MULHU、
   写回暂停和迭代期间复位。
3. `reg_wb_fifo`、`ifu_axi_master`、`dispatch_pipe`、`dispatch`、
   `hdu` 分别使用独立 coverage testbench、日志和 VDB。
4. IFU、IDU、Dispatch、ALU、Mul/Div、LSU、CSR/CLINT 和 WBU 的
   系统级聚焦 UVM 测试。
5. CPU 核心的完整流水、双 AXI 接口、控制转移、依赖处理和执行结果测试。
6. riscv-dv 随机程序、Spike 参考执行和 RTL 的 32 个 GPR 最终架构签名
   逐字比较。

完整的 RTL 文件到测试对应见
[`uvm/module_manifest.yaml`](uvm/module_manifest.yaml)。
模块 feature list、test case list、覆盖率统计方法和当前结果见
[`VALIDATION_REPORT.md`](VALIDATION_REPORT.md)。

## 主机与容器范围

回归编排、Python、riscv-dv、GCC/binutils、Spike、Make 和结果检查均在
主机执行。主机上的 `vcs` 是编译穿透入口；VCS 编译产生的 `simv` 只通过
`scripts/run_simv.sh`、URG 只通过 `scripts/run_urg.sh` 进入
`almalinux8` 工具容器执行。不要在容器内执行 riscv-dv、编译测试程序或
运行 Spike。

## 常用命令

完整模块级验收（EXU 顶层及三个非 EXU 隔离测试）：

```bash
make -f verif/Makefile module-coverage
```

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

只运行三个非 EXU 隔离 UVM 测试：

```bash
make -f verif/Makefile unit-coverage
```

运行五个按模块拆分的补充 coverage 用例：

```bash
make -f verif/Makefile coverage-directed-coverage
```

单独运行其中一个模块，例如 `hdu`：

```bash
make -f verif/Makefile coverage-directed-hdu-coverage
```

检查全部经审核可执行的未命中源码行：

```bash
make -f verif/Makefile non-dead-line-coverage
```

完整 riscv-dv、Spike 差分、系统聚焦测试和系统覆盖率门禁：

```bash
python3 verif/scripts/riscv_dv_regress.py
```

合并模块级与系统级 VDB，并检查所有非 `mul` 模块定义的 line 均已命中：

```bash
make -f verif/Makefile module-system-coverage
```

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

Synopsys 流程的 5 个基础差分用例和 8 个聚焦测试全部通过，功能核原始
line coverage 为833/937=88.90%，group coverage为100%。EXU、LSU
上电状态恢复和五个独立模块用例加入二级合并后，模块定义 raw line 为
1074/1084=99.08%。其中除`mul`外的模块定义为982/982=100.00%，所有
剩余未命中项均在保持原样的`mul`实现中。当前没有`.el`或JSON覆盖率调整
文件；经审核的补充项为107/107。完整检查结果见
`coverage/LINE_COVERAGE_AUDIT.md`。

RV64 MUL 使用单独的`XLEN=64`编译结果，不与RV32模块及系统VDB合并。
55/55项端口级检查全部通过；`mul`模块raw line为64/67=95.52%，
condition与FSM均为100%。剩余3个line point包括1个MULW重复结果选择项和
2个未声明状态编码的恢复赋值，均保留且不使用`force`制造命中。本轮未改动
`mul.sv`设计。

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

默认回归写出：

- `build/verif/riscv_dv/regression/manifest.json`：版本、seed、ELF、
  tohost、Spike/RTL 日志和差分报告；
- `build/verif/riscv_dv/regression/diff/*.txt`：逐程序 Spike 差分结论；
- `build/verif/logs/riscv_dv_seed_1.txt`：主机编排日志；
- `build/verif/coverage/exu/report/dashboard.txt`：EXU 顶层功能与代码
  覆盖率；
- `build/verif/coverage_directed/exu_lsu_state_recovery/run.log`：
  LSU 上电状态恢复补充用例的489项自检结果；
- `build/verif/coverage/coverage_directed/exu_lsu_state_recovery/report/`：
  LSU 上电状态恢复补充用例的URG报告；
- `build/verif/mul_rv64/run.log`：RV64 MUL 55项自检结果；
- `build/verif/coverage/mul_rv64/report/dashboard.txt`：RV64 MUL
  独立配置覆盖率；
- `build/verif/coverage/unit/report/dashboard.txt`：三个非 EXU 隔离
  UVM 测试覆盖率；
- `build/verif/coverage_directed/<module>/run.log`：五个独立模块日志；
- `build/verif/coverage/coverage_directed/<module>/report/`：五个独立
  模块 URG 报告；
- `build/verif/coverage/non_dead_line/manifest.json`：107项审核源码行
  的逐项检查结果；
- `build/verif/riscv_dv/regression/coverage/system/dashboard.txt`：
  系统原始覆盖率；
- `build/verif/riscv_dv/regression/coverage/core_functional_raw/dashboard.txt`：
  功能核原始覆盖率；
- `verif/coverage/LINE_COVERAGE_AUDIT.md`：全部 raw line 未命中 point
  的分类和检查结果。
