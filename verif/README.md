# Alkaid 验证环境使用说明

本目录提供 p3、p4、p5 三种流水线配置的模块级验证、系统级验证、程序验证、覆盖率采集、覆盖率合并和 Verdi 查看功能。`verif/Makefile` 提供稳定入口，Python 程序负责读取用例配置、生成任务计划、并行执行、保存日志和检查结果。

正式验证范围、检查方法与发布要求见[验证报告](../docs/design/verification_report.md)。

## 1. Make 命令总览

### 1.1 常用入口

| Make 目标 | 用途 |
| --- | --- |
| `list_case` | 只显示可独立运行的单项 case，输出数字 ID 和名称，不显示回归、覆盖率合并或 Verdi 操作。 |
| `run_case` | 按 ID 或名称运行一个或多个明确选择的 case。 |
| `run_regression` | 运行所选流水线配置的完整功能回归，不执行 SoC 参考采集和覆盖率合并。 |
| `run_regression_cov` | 运行完整功能回归，采集覆盖率，并生成所选配置的 `merge_soc` 和 multi 结果；p3、p4、p5 全选时继续生成 `merge_all`。 |
| `run_regression_cov_min` | 运行面向覆盖率的精简组合，生成独立的 `merge_soc`、multi 和 `merge_all_min` 结果。 |

首次使用时先列出单项 case：

```bash
make -f verif/Makefile list_case
```

### 1.2 单配置专项目标

下表目标使用 `PIPELINE_STAGES` 选择一个配置。`all` 是默认 Make 目标，其用途与完整回归不同。

| Make 目标 | 用途 |
| --- | --- |
| `all` | 运行当前配置的正式模块 case 并编译基础整核仿真程序。 |
| `module-coverage` | 运行当前配置的正式模块 case 并生成模块结果清单。 |
| `unit-regress`、`unit-coverage` | 运行三个模块单元 case，两个名称执行相同内容。 |
| `coverage-directed-regress`、`coverage-directed-coverage` | 运行 26 个模块定向 case，两个名称执行相同内容。 |
| `non-dead-line-coverage` | 运行模块 case 和随机指令程序，并检查未执行且不能按当前配置排除的 RTL line。 |
| `riscv-dv-system-coverage` | 编译当前配置的整核仿真程序并运行 42 类随机指令程序及八项整核检查。 |
| `program-limit` | 运行 22 个固定 O2 配置的 C 极限条件测试程序。 |
| `program-asm` | 运行 39 个基础、Zifencei、位操作扩展和 RV32 未对齐访存汇编程序。 |
| `program-isa` | 分别编译完整 RV32 与 RV64 配置并运行七个指令集程序。 |
| `program-sort-matrix`、`program-compiler-matrix` | 运行八种排序算法与八种编译配置形成的 64 个组合，两个名称执行相同内容。 |
| `program-boundary-matrix` | 运行 21 个 C 极限条件程序与八种编译配置形成的 168 个组合，并运行四个补充程序。 |
| `module-system-coverage` | 采集当前配置的模块、访存配置、系统、程序和 SoC 参考结果，再生成 `merge_soc`。 |

### 1.3 多配置专项目标

下表目标使用 `REGRESSION_STAGES` 选择 p3、p4、p5 中的一个或多个配置。

| Make 目标 | 用途 |
| --- | --- |
| `pipeline-module-coverage` | 并行运行所选配置的正式模块 case。 |
| `pipeline-system-coverage` | 并行运行所选配置的整核检查、随机指令程序和全部程序集合。 |
| `pipeline-soc-reference-coverage` | 并行生成所选配置的 SoC 参考 VDB。 |
| `pipeline-multi-collection` | 采集所选配置的模块、访存配置、系统和程序结果，不生成 SoC 参考 VDB，也不执行合并。 |
| `pipeline-collection` | 采集所选配置的模块、访存配置、系统、程序和 SoC 参考结果，不执行合并。 |
| `program-limit-pipelines`、`program-asm-pipelines`、`program-isa-pipelines` | 对所选配置运行相应程序集合。 |
| `program-sort-pipelines`、`program-compiler-matrix-pipelines` | 对所选配置运行排序编译组合，两个名称执行相同内容。 |
| `program-boundary-pipelines` | 对所选配置运行 C 极限条件编译组合和补充程序。 |

### 1.4 覆盖率与 Verdi 目标

| Make 目标 | 用途 |
| --- | --- |
| `merge_soc` | 重新采集所选配置需要的全部结果，再为每个配置生成应用合法排除记录的产品 VDB。 |
| `merge_all` | 重新采集 `REGRESSION_STAGES` 选择的配置，生成 p3、p4、p5 的 multi VDB，并生成最终 `merge_all` VDB；未选择的配置必须已有完整输入。 |
| `merge-soc-existing` | 使用已有结果重新生成所选配置的 `merge_soc`。 |
| `merge-all-existing` | 使用已有结果重新生成 p3、p4、p5 的 multi VDB 和最终 `merge_all` VDB。 |
| `merge_profile_multi` | 使用当前 `PIPELINE_STAGES` 配置的已有结果生成该配置的 multi VDB。 |
| `merge_all_vdb` | 只把已有的三个 multi VDB 合并为最终 `merge_all` VDB。 |
| `module-system-merge-existing` | 使用当前配置的已有结果重新生成 `COVERAGE_VARIANT` 指定的产品或 multi 结果，默认生成产品结果。 |
| `module-system-waiver-refresh` | 使用当前配置已有的产品 VDB 重新生成原始报告、排除文件和应用排除后的报告，不重新仿真。 |
| `merge-all-verdi` | 打开最终 `merge_all` VDB。 |
| `merge-soc-verdi`、`module-system-coverage-verdi` | 打开当前配置应用排除文件后的产品 VDB。 |
| `merge-soc-raw-verdi` | 打开当前配置未应用排除文件的产品 VDB。 |
| `merge-p3-soc-raw-verdi`、`merge-p4-soc-raw-verdi`、`merge-p5-soc-raw-verdi` | 打开指定流水线配置应用 waiver 前的产品 VDB。 |
| `merge-p3-soc-verdi`、`merge-p4-soc-verdi`、`merge-p5-soc-verdi` | 打开指定流水线配置应用 waiver 后的产品 VDB。 |
| `clean-generated` | 只显示生成结果所在目录，不删除文件。 |

## 2. 环境结构

| 路径 | 内容 |
| --- | --- |
| `verif/Makefile` | 独立 case、完整回归、覆盖率合并和 Verdi 入口。 |
| `verif/tb_conf/*_cases.json` | 可独立运行 case 的名称、适用配置、工具、顶层模块、编译参数、运行参数和检查器。 |
| `verif/tb_conf/random_programs.json`、`verif/tb_conf/system_case.json` | 随机程序类别、迭代次数和整核公共编译配置，不直接加入 `list_case`。 |
| `verif/tb_conf/filelists/*.f` | RTL、测试平台和 include 目录清单。 |
| `verif/scripts/verif_case_manager.py` | 独立 case 的编号生成、选择、并行执行、日志保存和进度显示。 |
| `verif/scripts/rtl_case_runner.py` | 直接 RTL case 的编译、仿真、检查和结果清单生成。 |
| `verif/scripts/system_case_runner.py` | 整核编译与程序运行；`simv` 通过 `run_simv.sh` 在工具容器中启动。 |
| `verif/scripts/regression_task_plan.py` | 按配置文件生成完整回归任务计划及输入摘要。 |
| `verif/scripts/run_regression.py` | 显示任务状态和 `REGRESSION_PROGRESS` 进度条，并维护续跑状态。 |
| `verif/scripts/verif_regression.py` | 执行模块、系统、程序、覆盖率采集与合并任务。 |
| `verif/scripts/random_instruction_generator.py` | 按测试名称、种子、字长和已实现指令扩展生成 RV32 与 RV64 随机汇编程序。 |
| `verif/tb/directed`、`verif/tb/special` | 模块定向测试平台与特殊配置测试平台。 |
| `verif/tb/system`、`verif/tb/unit`、`verif/tb/equivalence` | 整核测试平台、模块单元测试平台与等价性测试平台。 |
| `verif/include`、`verif/data` | 测试平台公共任务与存储器初始化数据。 |

`verif/tb` 目录树只保存 SystemVerilog testbench。每个直接 RTL case 都由 JSON 配置和 `.f` 文件清单定义，不依赖额外的 Make 规则文件。整核测试平台检查提交、执行单元活动、tohost、断言和 covergroup；程序测试还检查程序内部结果，并将设计输出与 Spike 输出逐项比较。

## 3. 独立 case

### 3.1 Case 配置分类

| 配置文件 | Case 内容 |
| --- | --- |
| `pipeline_module_cases.json` | 26 项模块定向 case、10 项特殊参数 case 和三个模块单元 case。 |
| `pipeline_system_cases.json` | 八项整核功能检查和 42 类随机指令程序。 |
| `memory_path_cases.json` | 九种通用 DTCM 响应时间与 M0/M1 乒乓缓存级数组合，以及一项仅适用于 p5 的 LSU 热缓存组合，共十项。 |
| `pipeline_isa_cases.json` | 两个 RV32 与五个 RV64 指令集定向程序。 |
| `pipeline_limit_cases.json` | 22 个固定 O2 配置的 C 极限条件测试程序。 |
| `pipeline_asm_cases.json` | 39 个基础、Zifencei、B 扩展和 RV32 未对齐访存汇编程序。 |
| `pipeline_program_cases.json` | 64 个排序编译组合和 168 个 C 极限条件编译组合。 |
| `pipeline_boundary_extra_cases.json`、`x0_load_commit_id_cases.json` | 四个架构结果补充程序和一个适用于 p4、p5 的 load 提交编号程序。 |
| `pipeline_soc_cases.json` | SoC 参考覆盖率采集 case。 |

### 3.2 列出 case

`list_case` 只读取 `alkaid.verification-case-registry.v1` 配置并展开为单项操作，不会列出 `run_regression`、覆盖率合并或 Verdi 目标。当前 405 个逻辑 case 按适用配置展开为 1210 个条目，输出只包含数字 ID 和唯一名称，ID 首位表示 p3、p4 或 p5：

```bash
make -f verif/Makefile list_case
```

```text
ID    NAME
3001  p3/module/directed/axi2apb
5001  p5/module/directed/axi2apb
```

数字 ID 按当前配置中的 case 名称排序生成；增加、删除或重命名 case 后，后续数字 ID 可能变化。自动化命令需要长期保存选择值时应使用完整名称，交互运行可在每次更新配置后重新执行 `list_case` 查询 ID。

### 3.3 运行 case

将一个或多个 ID 或名称直接写在 `run_case` 后面：

```bash
make -f verif/Makefile run_case 3001
make -f verif/Makefile run_case 3001 5001
make -f verif/Makefile run_case p5/module/directed/axi2apb
```

也可以输入不含 profile 的逻辑名称。此时优先选择 p5；如果该 case 不支持 p5，则选择首个可用配置：

```bash
make -f verif/Makefile run_case module/directed/axi2apb
```

多个选择值按 `PARALLEL_JOBS` 并行执行。默认终端只显示每个 case 的 `PASS`、`FAIL` 和进度条，详细输出写入独立日志。需要同步显示详细输出时使用：

```bash
make -f verif/Makefile run_case 3001 5001 RUN_CASE_VERBOSE=1
```

只检查选择结果和 Python 参数而不启动工具时使用：

```bash
make -f verif/Makefile run_case 3001 RUN_CASE_DRY_RUN=1
```

独立 case 的构建目录位于 `build/verif/cases/p<profile>/<case>`，其中 case 名称中的 `/` 写为 `__`；管理器日志位于 `build/verif/case_manager/logs/p<profile>/<case>.log`。这些结果用于单项诊断，不作为正式 `merge_all` 或 `merge_soc` 输入。

## 4. 完整回归

### 4.1 功能回归

`run_regression` 运行模块 case、十项访存配置 case、整核功能检查、随机指令程序、指令集程序、C 极限条件测试程序、汇编程序、排序编译组合和补充程序：

```bash
make -f verif/Makefile run_regression
```

p3、p4、p5 默认功能任务计划当前包含 1299 项，其中模块任务 111 项、访存配置任务 28 项、系统任务 276 项、程序任务 884 项。p3 包含 432 项，p4 包含 433 项，p5 包含 434 项；p4、p5 增加只适用于深流水的 load 提交编号程序，p5 还增加 LSU 热缓存与一级乒乓缓存组合。任务总数由 `regression_task_plan.py` 按当前配置文件逐项生成，不按顶层 Make 目标数估算。

### 4.2 回归与覆盖率合并

`run_regression_cov` 执行同一功能回归，并增加三个 SoC 参考采集任务、六个单配置合并任务和一个跨配置合并任务：

```bash
make -f verif/Makefile run_regression_cov
```

p3、p4、p5 默认覆盖率任务计划当前包含 1309 项，在功能回归的 1299 项基础上增加三个 SoC 参考采集任务、三个 `merge_soc`、三个 multi 合并和一个 `merge_all`。全部任务通过后，三个 profile 分别生成 `merge_soc` 和原始 multi VDB；选择完整的 p3、p4、p5 时还生成 `merge_all`。

### 4.3 精简覆盖率回归

`run_regression_cov_min` 用于尽快完成覆盖率采集，不承担多 seed 和多编译配置的长期稳定性检查。它保留全部 111 项模块任务、28 项访存配置任务、42 类随机指令程序的首个 seed、八项整核检查、22 个固定 O2 C 程序、39 个汇编程序、七个指令集程序、四个补充 C 程序、p4 与 p5 的 load 提交编号程序、三个 SoC 参考采集任务和七个合并任务；它不运行第二个随机 seed、64 项排序编译组合和 168 项 C 多编译配置组合。

```bash
make -f verif/Makefile run_regression_cov_min PARALLEL_JOBS=$(nproc)
```

p3、p4、p5 全选时，任务计划为 523 项，其中模块任务 111 项、访存配置任务 28 项、系统任务 150 项、程序任务 221 项、SoC 参考任务三项、单配置合并任务六项和跨配置合并任务一项。任务数量由当前配置生成；用例增减后，终端进度条和任务计划会采用新的实际数量。

精简结果使用 `build/verif/pipelines_cov_min/p3`、`p4`、`p5` 三个独立构建根，最终 VDB 写入 `build/verif/coverage/merge_all_min/pipeline_matrix.vdb`，不会覆盖完整回归结果。`merge_all_min` 不加载 waiver，仍要求动态自研 RTL 范围的 Total line、Total Module Definition line 与全部功能组实例达到 100%；精简组合未达到要求时必须补充覆盖率 case，不能降低检查值。

### 4.4 配置选择与并行度

`REGRESSION_STAGES` 选择要执行的流水线配置，`PARALLEL_JOBS` 控制最大并发数：

```bash
make -f verif/Makefile run_regression REGRESSION_STAGES='5' PARALLEL_JOBS=$(nproc)
make -f verif/Makefile run_regression_cov REGRESSION_STAGES='3 5' PARALLEL_JOBS=$(nproc)
make -f verif/Makefile run_regression_cov_min REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
```

仅选择部分配置时，`run_regression_cov` 生成所选配置的 `merge_soc` 与 multi VDB，不生成要求 p3、p4、p5 全部输入的 `merge_all`。

默认终端滚动显示子任务的 `PASS`、`FAIL` 和错误摘要，最下方持续显示 `REGRESSION_PROGRESS` 进度条。完整输出写入日志。需要同步显示详细输出时使用：

```bash
make -f verif/Makefile run_regression REGRESSION_VERBOSE=1
make -f verif/Makefile run_regression_cov REGRESSION_VERBOSE=1
make -f verif/Makefile run_regression_cov_min REGRESSION_VERBOSE=1
```

### 4.5 从失败点继续

每次正常启动都会创建新的任务状态；任务通过或失败后，状态文件立即以原子替换方式更新。处理失败原因后，使用相同目标、相同 `REGRESSION_STAGES` 和相同验证输入继续执行：

```bash
make -f verif/Makefile run_regression REGRESSION_RESUME=1
make -f verif/Makefile run_regression_cov REGRESSION_RESUME=1
make -f verif/Makefile run_regression_cov_min REGRESSION_RESUME=1
```

续跑会复用任务计划中已通过且结果文件仍满足检查要求的任务，并重新执行失败或未完成任务。覆盖率合并任务会重新执行，以保证合并结果采用本次有效输入。三个回归目标使用不同的日志、计划和状态文件，不能互换。如果源码、用例配置、测试数据或运行脚本发生变化，输入摘要会变化；此时续跑会拒绝旧状态，应不带 `REGRESSION_RESUME=1` 启动新一轮回归。

### 4.6 访存配置 case

`system/memory_path` 包含九个适用于 p3、p4、p5 的通用 case 和一个仅适用于 p5 的 LSU 热缓存 case，共十项配置、28 项任务。每项都运行同一访存压力程序，检查成功 tohost、`SYSTEM_CHECK_PASS`、仿真超时以及 DTCM 与 AXI 访问行为。

| Case 名称 | DTCM 读数据寄存 | M0 乒乓级数 | M1 乒乓级数 |
| --- | ---: | ---: | ---: |
| `dtcm_response_default` | 0 | 0 | 0 |
| `dtcm_response_registered` | 1 | 0 | 0 |
| `m0_pingpong_stage1` | 0 | 1 | 0 |
| `m0_pingpong_stage2` | 0 | 2 | 0 |
| `m1_pingpong_stage1` | 0 | 0 | 1 |
| `m1_pingpong_stage2` | 0 | 0 | 2 |
| `pingpong_m0s1_m1s2` | 0 | 1 | 2 |
| `pingpong_m0s2_m1s1` | 0 | 2 | 1 |
| `dtcm_registered_pingpong_stage2` | 1 | 2 | 2 |
| `hot_cache_pingpong_stage1`，仅 p5 | 0 | 1 | 1 |

可先用 `list_case` 查询具体数字 ID，再单独执行任一配置。例如：

```bash
make -f verif/Makefile run_case p5/system/memory_path/dtcm_response_registered
make -f verif/Makefile run_case p3/system/memory_path/m0_pingpong_stage2 p5/system/memory_path/dtcm_registered_pingpong_stage2
```

## 5. 程序集合

排序集合包含 bubble、heap、insertion、merge、quick、radix、selection、shell 八种算法和 `O0`、`O1`、`O2`、`O3`、`Os`、`Og`、`O2_noinline`、`O3_app_unroll` 八种编译配置。每个组合执行长度 0、1、2、3、31、32、33、99、100、101 的输入矩阵，并额外检查固定 100 元素样本。

随机指令集合为 RV32 与 RV64 各运行 21 类程序，每类使用两个固定种子。程序覆盖 I、M、A、C、Zicsr、Zifencei、Zba、Zbb、Zbs 和 Zbc，并包含算术、混合指令、跳转、循环、随机跨子程序跳转、load/store 压力、无 FENCE、非法指令、EBREAK、CSR、非压缩指令、HINT、原子访存、位操作、FENCE、无效 CSR、非自然对齐访问、单核、机器模式和机器软件中断类别。每个 profile 执行 84 个随机程序，p3、p4、p5 合计 252 次。

固定 O2 的 C 极限条件测试集合包含 22 个程序，八编译配置集合包含 21 个 C 极限条件程序与八种配置形成的 168 个组合，汇编集合包含 39 个程序，补充 C 集合包含 3 个基础程序和 1 个位操作程序。每项程序测试都要求内部检查通过、tohost 成功，并将 Spike 与设计的八个签名字逐项比较。

## 6. 覆盖率合并

### 6.1 merge_all

`merge_all` 将 p3、p4、p5 的模块、系统、程序和参数配置 VDB 合并为 `build/verif/coverage/merge_all/pipeline_matrix.vdb`。该结果不加载 `.el`、`.elfilelist`、`-excl_propagation` 或 `-excl_strict`，不存在 waiver 使用空间。不同配置关闭的代码和其它未执行 RTL line 必须由适用配置或专用 coverage case 执行。最终要求动态自研 RTL 范围的 Total line、Total Module Definition line 和全部功能 group 实例均为 100%；报告同时必须保留 SCORE、condition、branch、toggle、FSM 和 assertion 的总计与 module-definition 统计，不能只查看 line。

从仿真开始重新采集 p3、p4、p5 并合并：

```bash
make -f verif/Makefile merge_all REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
```

`merge_all` 最终始终需要 p3、p4、p5 三个 multi VDB。`REGRESSION_STAGES` 只选择本次重新采集的配置；如果未选择全部配置，其余配置必须已有满足检查要求的结果。

### 6.2 merge_soc

`merge_soc` 为每个 profile 生成产品 SoC 结果，只允许排除当前 profile 因参数固定而不可启用的代码对象。已启用且可由软件触发的代码、缺失验证、失败测试、整模块、整文件和功能 group 均不能排除。同一源码行存在 line、condition、branch、FSM、toggle 或 assertion 对象时，生成器为每种实际存在的对象生成独立排除记录；功能 group 不使用排除记录。应用合法记录后，产品 line 必须达到 100%，并在报告中同时查看 SCORE、condition、branch、toggle、FSM、assertion 和 group。URG 没有独立的 function 代码指标，本项目以 group 实例得分表示功能覆盖率。

从仿真开始重新采集所选配置并生成产品结果：

```bash
make -f verif/Makefile merge_soc REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
```

使用已有结果重新合并：

```bash
make -f verif/Makefile merge-soc-existing REGRESSION_STAGES='3 4 5' PARALLEL_JOBS=$(nproc)
make -f verif/Makefile merge-all-existing PARALLEL_JOBS=$(nproc)
```

## 7. Verdi

所有 Verdi 目标同时打开 URG 支持的全部覆盖率指标：line、condition、branch、FSM、toggle、assertion 和 group，并使用 `build/verif/verdi_cov/vdCov.conf`。SCORE 是代码指标的汇总值，module-definition 摘要分别给出 line、condition、branch、FSM、toggle 和 assertion。URG 不提供独立的 function 代码指标，本项目把 group 实例得分作为功能覆盖率，不能用 SCORE 代替 group 结果。覆盖率检查继续使用 `owned_soc.cm_hier`，其中的模块声明用于检查当前参数下没有实例化的自研 RTL 定义；Verdi 单独使用 `verdi_soc.cm_hier`，该文件只选择 SoC 顶层实例树并去除外部外设 IP，因此代码层级只显示 SoC RTL，不显示模块 testbench 或独立模块定义。`perip_top` 属于 SoC RTL，仍保留在查看范围内。下列 7 个目标分别对应最终总库以及 p3、p4、p5 应用 waiver 前后的产品结果。

| URG 指标 | 报告位置 | 说明 |
| --- | --- | --- |
| `SCORE` | `Total Coverage Summary`、`Total Module Definition Coverage Summary` | 代码指标汇总值，不代表功能组结果。 |
| `LINE` | 两个代码摘要 | 语句行覆盖率；`merge_all` 和 `merge_soc` 的发布目标分别检查对应层次。 |
| `COND` | 两个代码摘要 | 条件结果覆盖率。 |
| `BRANCH` | 两个代码摘要 | 分支覆盖率。 |
| `TOGGLE` | 两个代码摘要 | 触发器和信号翻转覆盖率。 |
| `FSM` | 两个代码摘要 | 状态机状态和转移覆盖率。 |
| `ASSERT` | 两个代码摘要 | 断言覆盖率。 |
| `GROUP` | `Total Groups Coverage Summary`、`groups.txt` | 功能覆盖组及其实例得分；不使用 waiver。 |

```bash
make -f verif/Makefile merge-all-verdi
make -f verif/Makefile merge-p3-soc-raw-verdi
make -f verif/Makefile merge-p3-soc-verdi
make -f verif/Makefile merge-p4-soc-raw-verdi
make -f verif/Makefile merge-p4-soc-verdi
make -f verif/Makefile merge-p5-soc-raw-verdi
make -f verif/Makefile merge-p5-soc-verdi
```

| Make 目标 | VDB | Verdi 层级文件 | Waiver |
| --- | --- | --- | --- |
| `merge-all-verdi` | `build/verif/coverage/merge_all/pipeline_matrix.vdb` | `build/verif/coverage/merge_all/verdi_soc.cm_hier` | 不加载 |
| `merge-p3-soc-raw-verdi` | `build/verif/pipelines/p3/coverage/module_system/module_system_union_rv32_single.vdb` | `build/verif/pipelines/p3/coverage/module_system/verdi_soc.cm_hier` | 不加载 |
| `merge-p3-soc-verdi` | 同一 p3 VDB | 同一 p3 层级文件 | 加载 p3 `soc_line_waivers.elfilelist` |
| `merge-p4-soc-raw-verdi` | `build/verif/pipelines/p4/coverage/module_system/module_system_union_rv32_single.vdb` | `build/verif/pipelines/p4/coverage/module_system/verdi_soc.cm_hier` | 不加载 |
| `merge-p4-soc-verdi` | 同一 p4 VDB | 同一 p4 层级文件 | 加载 p4 `soc_line_waivers.elfilelist` |
| `merge-p5-soc-raw-verdi` | `build/verif/pipelines/p5/coverage/module_system/module_system_union_rv32_single.vdb` | `build/verif/pipelines/p5/coverage/module_system/verdi_soc.cm_hier` | 不加载 |
| `merge-p5-soc-verdi` | 同一 p5 VDB | 同一 p5 层级文件 | 加载 p5 `soc_line_waivers.elfilelist` |

这 7 个目标读取正式完整回归目录。启动时程序会依据对应 VDB 重建 `verdi_soc.cm_hier`；仍需先确认 VDB 已由当前 RTL 与验证程序生成，应用 waiver 的三个目标还需要对应 waiver 文件。`merge-all-verdi` 不允许加载任何 waiver。

正式结果的文本报告位置如下：单 profile 未应用 waiver 的完整 metric 报告为 `build/verif/pipelines/pN/coverage/module_system/report/dashboard.txt`，应用 waiver 后的报告为同目录的 `report_waived/dashboard.txt`；`merge_all` 的完整代码摘要（SCORE、line、condition、branch、toggle、FSM、assertion）和 module-definition 摘要位于 `build/verif/coverage/merge_all/report_multi/dashboard.txt`，line 层次检查及 `modinfo.txt` 位于 `build/verif/coverage/merge_all/report_line/dashboard.txt`，功能组明细位于 `report_multi/groups.txt`。这些报告必须与对应 VDB、`verdi_soc.cm_hier`、manifest 和输入摘要来自同一次合并。

当前已生成的精简 profile 结果位于 `build/verif/pipelines_cov_min/p{3,4,5}/coverage/module_system_min`。精简结果没有专用 Make Verdi 目标，使用下列命令打开 raw 和 after-waive VDB；两类命令均打开 line、condition、branch、FSM、toggle、assertion 和 group，after-waive 命令额外加载该 profile 的 `soc_line_waivers.elfilelist`。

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

## 8. 常用变量

| 变量 | 默认值 | 功能 |
| --- | --- | --- |
| `PIPELINE_STAGES` | `5` | 单配置专项、合并或 Verdi 目标使用的流水线配置。 |
| `REGRESSION_STAGES` | `3 4 5` | 完整回归、多配置采集和多配置合并目标使用的配置集合。 |
| `VERIF_BUILD_ROOT` | `build/verif` | `run_case` 和单配置目标使用的构建根目录。 |
| `PARALLEL_JOBS` | 主机处理器数量 | 独立任务的最大并发数。 |
| `REGRESSION_VERBOSE` | `0` | 设为 `1` 时在终端同步显示完整回归或专项目标的详细输出。 |
| `REGRESSION_RESUME` | `0` | 设为 `1` 时使用对应目标的状态文件继续执行。 |
| `REGRESSION_LOG` | `build/verif/run_regression.log` | 功能回归完整日志。 |
| `REGRESSION_TASK_PLAN` | `build/verif/run_regression-task-plan.json` | 功能回归任务计划。 |
| `REGRESSION_STATE` | `build/verif/run_regression-state.json` | 功能回归续跑状态。 |
| `REGRESSION_COV_LOG` | `build/verif/run_regression_cov.log` | 覆盖率回归完整日志。 |
| `REGRESSION_COV_TASK_PLAN` | `build/verif/run_regression_cov-task-plan.json` | 覆盖率回归任务计划。 |
| `REGRESSION_COV_STATE` | `build/verif/run_regression_cov-state.json` | 覆盖率回归续跑状态。 |
| `REGRESSION_COV_MIN_LOG` | `build/verif/run_regression_cov_min.log` | 精简覆盖率回归完整日志。 |
| `REGRESSION_COV_MIN_TASK_PLAN` | `build/verif/run_regression_cov_min-task-plan.json` | 精简覆盖率回归任务计划。 |
| `REGRESSION_COV_MIN_STATE` | `build/verif/run_regression_cov_min-state.json` | 精简覆盖率回归续跑状态。 |
| `RUN_CASE_VERBOSE` | `0` | 设为 `1` 时显示独立 case 的详细输出。 |
| `RUN_CASE_DRY_RUN` | `0` | 设为 `1` 时只打印独立 case 的 Python 参数。 |
| `COVERAGE_VARIANT` | `soc` | `module-system-merge-existing` 使用的结果类型，可设为 `soc` 或 `multi`。 |
| `VCS_LICENSE_RETRIES` | `3` | 识别到许可证暂不可用时的最大尝试次数。 |

完整多配置执行程序固定使用 `build/verif/pipelines/p3`、`build/verif/pipelines/p4`、`build/verif/pipelines/p5`，最终合并写入 `build/verif/coverage/merge_all`。精简覆盖率回归使用 `build/verif/pipelines_cov_min/p3`、`p4`、`p5`，最终合并写入 `build/verif/coverage/merge_all_min`。`VERIF_BUILD_ROOT` 不改变这些多配置目录。打开单个产品 VDB 时，应像第 7 节示例一样把 `VERIF_BUILD_ROOT` 指向对应构建根中的 `pN`。

## 9. 结果目录

| 结果 | 路径 |
| --- | --- |
| pN 模块 case 清单 | `build/verif/pipelines/pN/coverage/module_cases/manifest.json` |
| pN 访存配置清单 | `build/verif/pipelines/pN/coverage/memory_path_cases/manifest.json` |
| pN 随机指令对照清单 | `build/verif/pipelines/pN/riscv_dv/regression/manifest.json` |
| pN 程序清单 | `build/verif/pipelines/pN/programs/<suite>/manifest.json` |
| pN 产品 VDB | `build/verif/pipelines/pN/coverage/module_system/module_system_union_rv32_single.vdb` |
| pN 原始 multi VDB | `build/verif/pipelines/pN/coverage/module_system/module_system_multi.vdb` |
| pN 产品报告 | `build/verif/pipelines/pN/coverage/module_system/report_waived/dashboard.txt` |
| pN 产品结果清单 | `build/verif/pipelines/pN/coverage/module_system/manifest.json` |
| pN multi 结果清单 | `build/verif/pipelines/pN/coverage/module_system/manifest_multi.json` |
| 最终原始 VDB | `build/verif/coverage/merge_all/pipeline_matrix.vdb` |
| 最终 line 层次检查报告 | `build/verif/coverage/merge_all/report_line/dashboard.txt` |
| 最终全部代码指标与功能组报告 | `build/verif/coverage/merge_all/report_multi/dashboard.txt`、`groups.txt` |
| 最终结果清单 | `build/verif/coverage/merge_all/manifest.json` |
| 精简 pN 产品与 multi 结果 | `build/verif/pipelines_cov_min/pN/coverage/module_system_min` |
| 精简 pN 产品 VDB | `build/verif/pipelines_cov_min/pN/coverage/module_system_min/module_system_union_rv32_single.vdb` |
| 精简 pN raw dashboard | `build/verif/pipelines_cov_min/pN/coverage/module_system_min/report/dashboard.txt` |
| 精简 pN after-waive dashboard | `build/verif/pipelines_cov_min/pN/coverage/module_system_min/report_waived/dashboard.txt` |
| 精简 pN Verdi 层次文件 | `build/verif/pipelines_cov_min/pN/coverage/module_system_min/verdi_soc.cm_hier` |
| 精简 pN 全部代码指标排除文件 | `build/verif/pipelines_cov_min/pN/coverage/module_system_min/soc_line_waivers.elfilelist` |
| 精简最终原始 VDB | `build/verif/coverage/merge_all_min/pipeline_matrix.vdb` |
| 精简最终 line 层次检查报告 | `build/verif/coverage/merge_all_min/report_line/dashboard.txt` |
| 精简最终全部代码指标与功能组报告 | `build/verif/coverage/merge_all_min/report_multi/dashboard.txt`、`groups.txt` |
| 精简最终结果清单 | `build/verif/coverage/merge_all_min/manifest.json` |
