# Alkaid UVM、riscv-dv 与 Spike 回归

本目录提供三层验证：

1. 七个叶子模块隔离 UVM 测试：`mul`、`div`、`gpr`、`agu`、
   `rvc_decompressor`、`hot_cache_pending_match` 和
   `plic_priority_arbiter`。
2. IFU、IDU、Dispatch、ALU、Mul/Div、LSU、CSR/CLINT、WBU 以及整核的
   系统级聚焦 UVM 测试。
3. riscv-dv 随机程序、Spike 参考执行和 RTL 的 32 个 GPR 最终架构签名
   逐字比较。

完整的 RTL 文件到测试映射见
[`uvm/module_manifest.yaml`](uvm/module_manifest.yaml)。

## 主机与容器边界

回归编排、Python、riscv-dv、GCC/binutils、Spike、Make 和结果检查均在
主机执行。主机上的 `vcs` 是编译穿透入口；VCS 编译产生的 `simv` 只通过
`scripts/run_simv.sh`、URG 只通过 `scripts/run_urg.sh` 进入
`almalinux8` 工具容器执行。不要在容器内执行 riscv-dv、编译测试程序或
运行 Spike。

## 常用命令

叶子模块隔离回归与覆盖率门禁：

```bash
make -f verif/Makefile unit-coverage
```

完整 riscv-dv、Spike 差分、系统聚焦测试和系统覆盖率门禁：

```bash
python3 verif/scripts/riscv_dv_regress.py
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

## 相同用例与覆盖率口径

三个系统级后端统一从
[`deps/tools/alkaid_coverage_suite.json`](../deps/tools/alkaid_coverage_suite.json)
读取五个 riscv-dv 基础用例以及八个聚焦测试映射。它们使用相同的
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
  line、branch、FSM、toggle 的插桩语义仍可能不同。

当前已验证的普通 Verilator 与 UVM+Verilator 回归均为五个基础用例
32/32 GPR 签名与 Spike 完全一致；UVM+Verilator 的八个聚焦测试也全部
`tohost PASS`、`UVM_ERROR=0`、`UVM_FATAL=0`。UVM+Verilator 的 RTL
覆盖率为：全 RTL line 69.48%、branch 58.50%，core RTL line 76.89%、
branch 63.77%。这些是未做不可达点豁免的原始数据，尚未达到 98%。

Verilator 当前运行中的 SystemVerilog covergroup 汇总为 0%，所以不把
它作为功能覆盖率签核来源。功能覆盖率由 Synopsys 流程及 UVM 日志负责；
最后一次可用报告中，隔离 UVM 和系统 UVM 合并 group coverage 均为
100%。全 SoC 代码覆盖率当时为 line 67.74%、condition 69.26%、
toggle 43.33%、FSM 26.83%、branch 62.25%、assertion 66.67%。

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
M 指令仍由 arithmetic 回归以及 mul/div 隔离测试覆盖。

`testlist.yaml` 还保留了非默认压力项
`alkaid_random_stress`、`alkaid_load_store_stress` 和
`alkaid_illegal_ebreak`。它们目前能暴露已有 RTL 问题：长 WAW/依赖流
中，紧邻的 `AUIPC rd; ADDI rd, rd` 可能丢失高位，随后产生非映射访存并
触发 PC stuck。运行 `--test all` 会包含这些预期暴露问题的压力项，因此
不属于通过门禁的默认集合。

## 可追溯结果

默认回归写出：

- `build/verif/riscv_dv/regression/manifest.json`：版本、seed、ELF、
  tohost、Spike/RTL 日志和差分报告；
- `build/verif/riscv_dv/regression/diff/*.txt`：逐程序 Spike 差分结论；
- `build/verif/logs/riscv_dv_seed_1.txt`：主机编排日志；
- `build/verif/coverage/unit/report/dashboard.txt`：隔离测试覆盖率；
- `build/verif/riscv_dv/regression/coverage/system/dashboard.txt`：
  系统覆盖率。
