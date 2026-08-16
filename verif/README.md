# Alkaid 验证环境使用说明

本目录提供 p3、p4、p5 三种流水线配置的模块级验证、系统级验证、指令程序验证、覆盖率采集、覆盖率合并和 Verdi 查看功能。`verif/Makefile` 只保留稳定的用户命令，Python 程序负责读取配置、并行执行、保存日志、检查结果和调用覆盖率工具。

正式验证内容与结果要求见[验证报告](../docs/design/verification_report.md)。

## 1. 环境结构

| 路径 | 内容 |
| --- | --- |
| `verif/Makefile` | `list_case`、`run_case`、批量回归、覆盖率合并和 Verdi 入口。 |
| `verif/tb_conf/*.json` | 独立 case 的名称、支持配置、工具、顶层模块、编译参数、运行参数和检查器。 |
| `verif/tb_conf/filelists/*.f` | RTL、验证平台和 include 目录清单；嵌套清单使用 `-f` 引用。 |
| `verif/scripts/verif_case_manager.py` | 独立 case 的编号生成、选择、并行执行、日志保存和进度显示。 |
| `verif/scripts/rtl_case_runner.py` | 直接 RTL case 的 VCS 或 Verilator 编译、仿真、检查和结果清单生成。 |
| `verif/scripts/system_case_runner.py` | 整核 VCS 编译与程序运行；`simv` 始终通过 `run_simv.sh` 在工具容器中启动。 |
| `verif/scripts/verif_regression.py` | 批量回归、程序集合、覆盖率采集、覆盖率合并和 Verdi 操作。 |
| `verif/scripts/random_instruction_generator.py` | 读取仓库内 riscv-dv 测试清单，并按测试名称、种子、字长和已实现指令扩展生成 RV32 与 RV64 随机汇编程序。 |
| `verif/tb/directed`、`verif/tb/special` | 模块定向测试平台与特殊配置测试平台；`verif/tb` 目录树只保存 SystemVerilog 测试平台。 |
| `verif/tb/system`、`verif/tb/unit`、`verif/tb/equivalence` | 整核测试平台、模块单元测试平台与等价性测试平台。 |
| `verif/include`、`verif/data` | 测试平台公共任务与存储器初始化数据。 |

每个直接 RTL case 都由 JSON 配置与 `.f` 文件清单共同定义，不依赖额外的 Make 规则文件。JSON 只保存声明式参数，Python 运行器使用参数数组启动工具，不执行配置文件中的命令行脚本文本。

验证环境统一使用普通 SystemVerilog 自检 testbench。整核测试平台直接观察提交、执行单元活动和 tohost，并通过断言、计数器与 covergroup 检查运行结果；GPR、RVC、PLIC 仲裁器和其它模块 case 均使用独立自检 testbench。随机指令由仓库内 Python 程序按固定种子生成，程序结果由测试平台检查和 Spike 对照共同确认。

## 2. 独立 case

### 2.1 列出 case

`list_case` 只显示数字 ID 和唯一名称：

```bash
make -f verif/Makefile list_case
```

输出形式如下，ID 首位表示 p3、p4 或 p5：

```text
ID    NAME
3001  p3/module/directed/axi2apb
5001  p5/module/directed/axi2apb
```

### 2.2 运行 case

将 ID 或名称直接写在 `run_case` 后面，不需要配置 profile 参数：

```bash
make -f verif/Makefile run_case 3001
make -f verif/Makefile run_case 3001 5001
make -f verif/Makefile run_case p5/module/directed/axi2apb
```

也可以输入不含 profile 的逻辑名称。此时优先选择 p5；如果该 case 不支持 p5，则选择首个可用配置：

```bash
make -f verif/Makefile run_case module/directed/axi2apb
```

多个选择值按 `PARALLEL_JOBS` 并行执行。默认终端只显示每个 case 的 `PASS`、`FAIL` 和底部进度条；详细输出写入独立日志。需要同步显示详细输出时使用：

```bash
make -f verif/Makefile run_case 3001 5001 RUN_CASE_VERBOSE=1
```

只检查选择和实际 Python 参数而不启动工具时使用：

```bash
make -f verif/Makefile run_case 3001 RUN_CASE_DRY_RUN=1
```

独立 case 的构建目录位于 `build/verif/cases/p<profile>/<case>`，管理器日志位于 `build/verif/case_manager/logs/p<profile>/<case>.log`。这些结果用于单项诊断，不作为 `merge_all` 或 `merge_soc` 的正式输入。

## 3. 批量回归

### 3.1 完整覆盖率回归

以下命令运行 p3、p4、p5 的模块 case、riscv-dv 随机指令程序、整核检查、指令集程序、C 边界程序、汇编程序、排序编译组合和 SoC 参考仿真，随后生成三个产品结果和一个跨配置原始结果：

```bash
make -f verif/Makefile pipeline-coverage
```

默认并发数为主机处理器数量。可以明确指定并发数：

```bash
make -f verif/Makefile pipeline-coverage PARALLEL_JOBS=$(nproc)
```

默认终端只滚动显示子任务状态与错误摘要，完整输出写入 `build/verif/pipeline-coverage.log`，最下方进度条显示完成、通过、失败和运行中的实际任务数。进度总数由 `build/verif/pipeline-coverage-task-plan.json` 中的独立任务计算，不按顶层 Make 目标数量估算；当前 p3、p4、p5 默认集合为 757 项。

需要同步显示完整输出时使用：

```bash
make -f verif/Makefile pipeline-coverage PIPELINE_VERBOSE=1
```

需要只续跑部分配置时使用：

```bash
make -f verif/Makefile pipeline-coverage PIPELINE_COVERAGE_STAGES='5'
make -f verif/Makefile pipeline-coverage PIPELINE_COVERAGE_STAGES='3 5'
```

只选择部分配置时会生成这些配置的产品结果和单配置原始结果；只有 p3、p4、p5 全部存在时才生成最终 `merge_all` 结果。

### 3.2 模块、系统与 SoC 采集

| Make 目标 | 功能 |
| --- | --- |
| `module-coverage` | 运行当前配置的 34 项正式模块 case，并生成模块结果清单。 |
| `unit-regress`、`unit-coverage` | 运行当前配置的三个 SystemVerilog 单元 case。 |
| `coverage-directed-regress`、`coverage-directed-coverage` | 运行当前配置的 23 项直接 RTL case。 |
| `riscv-dv-system-coverage` | 运行当前配置的 42 类 riscv-dv 随机指令程序，每类使用两个固定种子，并执行八项整核检查。 |
| `pipeline-module-coverage` | 并行运行所选 p3、p4、p5 配置的模块 case。 |
| `pipeline-system-coverage` | 并行运行所选配置的完整系统与程序集合。 |
| `pipeline-soc-reference-coverage` | 并行生成所选配置的 SoC 参考 VDB。 |
| `pipeline-multi-collection` | 采集模块与系统结果，不生成 SoC 参考 VDB。 |
| `pipeline-collection` | 采集模块、系统和 SoC 参考结果。 |
| `module-system-coverage` | 为当前配置完成采集并生成产品覆盖率结果。 |

运行 p5 模块级覆盖率：

```bash
make -f verif/Makefile module-coverage \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5 \
  PARALLEL_JOBS=16
```

续跑 p4、p5 模块采集：

```bash
make -f verif/Makefile pipeline-module-coverage \
  PIPELINE_COVERAGE_STAGES='4 5' \
  PARALLEL_JOBS=16
```

### 3.3 程序集合

| Make 目标 | 功能 |
| --- | --- |
| `riscv-dv-system-coverage` | 运行 42 类随机指令程序的完整集合，每类使用两个固定种子，并将设计结果与 Spike 结果逐项比较。 |
| `program-limit` | 运行当前配置的 22 个 O2 C 边界程序。 |
| `program-asm` | 运行 27 个基础/Zifencei 汇编程序和 3 个 B 扩展汇编程序。 |
| `program-sort-matrix` | 运行八种排序算法与八种编译配置的 64 个组合。 |
| `program-boundary-matrix` | 运行 21 个 C 程序与八种编译配置的 168 个组合。 |
| `program-compiler-matrix` | 运行排序编译组合。 |
| 名称以 `-pipelines` 结尾的对应目标 | 对 p3、p4、p5 运行相同程序集合。 |

排序算法为 bubble、heap、insertion、merge、quick、radix、selection、shell。编译配置为 `O0`、`O1`、`O2`、`O3`、`Os`、`Og`、`O2_noinline`、`O3_app_unroll`。每次执行使用长度 0、1、2、3、31、32、33、99、100、101 的输入矩阵，并额外检查固定 100 元素样本；每个算法和编译配置执行 91 组程序内检查。

随机指令集合分别为 RV32 与 RV64 配置运行 21 类程序，覆盖 I、M、A、C、Zicsr、Zifencei、Zba、Zbb、Zbs 和 Zbc，并调用仓库内 riscv-dv 清单中适用于当前单核机器模式设计的算术、混合指令、跳转、循环、随机跨子程序跳转、load/store 压力、无 FENCE、非法指令、EBREAK、CSR、非压缩指令、HINT、原子访存、位操作、FENCE、无效 CSR、非自然对齐访问、单核、机器模式和完整中断等主要测试类别。浮点、监管者模式、物理内存保护、调试接口和多核项目不属于当前 RTL 已实现功能，因此不进入发布回归。42 类程序各运行两个固定种子，因此每个流水线配置执行 84 个随机指令程序，p3、p4、p5 合计执行 252 次；配置位于 `verif/tb_conf/random_programs.json`，每次运行的类别、种子、架构、ELF、日志、对照报告和 VDB 均写入 manifest。

默认 C 边界集合包含 22 个命名程序，汇编集合包含 30 个命名程序。每项执行都要求程序内检查通过、tohost 成功、Spike 与设计的八个签名字一致，并保存 ELF、Spike 日志、设计日志、对照报告和 VDB。

运行 p5 随机指令完整集合与边界程序：

```bash
make -f verif/Makefile riscv-dv-system-coverage \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5

make -f verif/Makefile program-limit \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

## 4. 覆盖率合并

### 4.1 merge_all

`merge_all` 采集 p3、p4、p5 的模块和系统结果，为每个配置生成 `module_system_multi.vdb`，再使用 URG `code_union` 生成 `build/verif/coverage/merge_all/pipeline_matrix.vdb`。

`merge_all` 不加载 `.el`、`.elfilelist`、`-excl_propagation` 或 `-excl_strict`。不同配置关闭的代码必须由其它配置或专用 case 执行；不属于功能 feature 的未执行 RTL line 也必须通过覆盖率 case 补足。最终检查要求动态自研 RTL 范围的 Total line、Total Module Definition line 和全部功能 group 实例均为 100%。

| Make 目标 | 功能 |
| --- | --- |
| `merge_all` | 重新采集 p3、p4、p5 模块和系统结果，再生成最终原始 VDB。 |
| `merge_profile_multi` | 使用当前配置的已有结果生成 `module_system_multi.vdb`。 |
| `merge-all-existing` | 使用已有结果重新生成三个配置的 multi VDB 和最终 VDB。 |
| `merge_all_vdb` | 只合并已有的三个 `module_system_multi.vdb`。 |
| `pipeline-coverage-merge` | 与 `merge-all-existing` 相同。 |

### 4.2 merge_soc

`merge_soc` 为每个 profile 生成产品 SoC 结果。该结果允许排除当前 profile 因参数固定而不可启用的代码对象。同一源码行存在 line、condition、branch、FSM、toggle 或 assertion 对象时，生成器为每种实际存在的对象产生排除记录；功能 group 不使用排除记录。

可以排除的内容只限当前产品参数明确关闭的功能。已启用且可由软件触发的代码、缺失验证、失败测试、整模块、整文件和功能 group 均不能排除。应用排除记录后，产品 line 必须达到 100%。

| Make 目标 | 功能 |
| --- | --- |
| `merge_soc` | 重新采集 p3、p4、p5 模块、系统和 SoC 参考结果，再生成三个产品结果。 |
| `merge-soc-existing` | 使用已有结果重新生成所选配置的产品结果。 |
| `module-system-waiver-refresh` | 使用当前产品 VDB 重新生成原始报告、排除文件和产品报告，不重新运行仿真。 |

只重新生成 p5 产品结果：

```bash
make -f verif/Makefile merge-soc-existing \
  PIPELINE_COVERAGE_STAGES='5' \
  PARALLEL_JOBS=8
```

## 5. Verdi

所有 Verdi 目标同时打开 line、condition、branch、FSM、toggle、assertion 和 group，并使用 `build/verif/verdi_cov/vdCov.conf`。

| Make 目标 | 数据库 | 排除文件 |
| --- | --- | --- |
| `merge-all-verdi` | `build/verif/coverage/merge_all/pipeline_matrix.vdb` | 不加载。 |
| `merge-soc-verdi` | 当前 profile 的 `module_system_union_rv32_single.vdb` | 加载当前 profile 的 `.elfilelist`。 |
| `merge-soc-raw-verdi` | 当前 profile 的相同 VDB | 不加载。 |
| `module-system-coverage-verdi` | 当前 profile 的产品 VDB | 加载当前 profile 的 `.elfilelist`。 |

打开最终原始结果：

```bash
make -f verif/Makefile merge-all-verdi
```

打开 p5 产品结果：

```bash
make -f verif/Makefile merge-soc-verdi \
  PIPELINE_STAGES=5 \
  VERIF_BUILD_ROOT=$PWD/build/verif/pipelines/p5
```

## 6. 常用变量

| 变量 | 默认值 | 功能 |
| --- | --- | --- |
| `PIPELINE_STAGES` | `5` | 单配置全局目标使用的流水线配置。 |
| `PIPELINE_COVERAGE_STAGES` | `3 4 5` | 多配置全局目标使用的配置集合。 |
| `VERIF_BUILD_ROOT` | `build/verif` | 单配置目标的构建根目录。 |
| `PARALLEL_JOBS` | 主机处理器数量 | 独立任务的最大并发数。 |
| `PIPELINE_VERBOSE` | `0` | 设为 `1` 时在终端同步显示详细输出。 |
| `PIPELINE_LOG` | `build/verif/pipeline-coverage.log` | 完整批量回归日志。 |
| `RUN_CASE_VERBOSE` | `0` | 设为 `1` 时显示独立 case 的详细输出。 |
| `RUN_CASE_DRY_RUN` | `0` | 设为 `1` 时只打印独立 case 的 Python 参数。 |
| `VCS_LICENSE_RETRIES` | `3` | 识别到许可证暂不可用时的最大尝试次数。 |

## 7. 结果目录

| 结果 | 路径 |
| --- | --- |
| pN 模块 case 清单 | `build/verif/pipelines/pN/coverage/module_cases/manifest.json` |
| pN 随机指令参考模型对照清单 | `build/verif/pipelines/pN/riscv_dv/regression/manifest.json` |
| pN 程序清单 | `build/verif/pipelines/pN/programs/<suite>/manifest.json` |
| pN 产品 VDB | `build/verif/pipelines/pN/coverage/module_system/module_system_union_rv32_single.vdb` |
| pN 原始 multi VDB | `build/verif/pipelines/pN/coverage/module_system/module_system_multi.vdb` |
| pN 产品报告 | `build/verif/pipelines/pN/coverage/module_system/report_waived/dashboard.txt` |
| pN 产品结果清单 | `build/verif/pipelines/pN/coverage/module_system/manifest.json` |
| pN multi 结果清单 | `build/verif/pipelines/pN/coverage/module_system/manifest_multi.json` |
| 最终原始 VDB | `build/verif/coverage/merge_all/pipeline_matrix.vdb` |
| 最终 line 报告 | `build/verif/coverage/merge_all/report_line/dashboard.txt` |
| 最终功能覆盖报告 | `build/verif/coverage/merge_all/report_multi/dashboard.txt` |
| 最终结果清单 | `build/verif/coverage/merge_all/manifest.json` |

最终 VDB 包含 `rtl/core`、`rtl/subsys`、`rtl/utils`、`rtl/soc` 和自研 `rtl/perips` 模块，并保留 `perip_top`。只排除 `rtl/perips/apb_adv_timer`、`rtl/perips/apb_gpio`、`rtl/perips/apb_i2c`、`rtl/perips/apb_spi_master`、`rtl/perips/apb_uart` 下的外部外设 IP。
