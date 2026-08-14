# RTL 结构检查器设计

## 1. 目标与边界

本工具在 RTL 修改后提供可复现的组合结构视图，用于尽早发现以下问题：

- 组合环、自反馈和部分字段反馈；
- 寄存器 D、寄存器控制端与模块边界之间的长组合路径；
- 高扇出控制、宽 mux、动态数组选择和跨模块未切断组合逻辑；
- 同一类位复制端点的结构深度变化；
- 源级结构报告与实际 Vivado 最差路径之间的覆盖关系。

它不是 STA、布局布线估计器，也不能替代 Vivado 的 WNS、TNS、逻辑级数或路由延迟。
特别是，RTL 图无法从源代码恢复 LUT 打包、BRAM 物理端口、跨 hierarchy 布局和路由拥塞。

设计目标是让检查器在这些限制下做到三件事：

1. 对同一 RTL 和参数给出稳定、可排序的多条路径；
2. 对同步存储宏和普通动态 mux 使用不同且可审计的深度模型；
3. 用实际 Vivado 报告显式验证其覆盖范围，绝不把“同端点”误说成“同完整路径”。

## 2. 总体流程

```text
RTL + 参数 + file list
        │
        ▼
Verilator --dump-tree-json ──► optimized tree JSON
        │                         │
        │                         └── tree 源文件表
        ▼
analyze_rtl_structure.py
        ├── structure.json
        └── timing_paths.md

完成同一快照的 Vivado AreaOptimized_high 综合后
        │
        ▼
timing_paths_max_2000.rpt ──► dedup_vivado_timing_paths.py
                                      │
                                      ▼
                          timing_paths_max_2000_dedup.rpt
                                      │
                                      ▼
                 correlate_rtl_structure_vivado_timing.py
                         ├── vivado_correlation.json
                         └── vivado_correlation.md
```

Make 入口：

```sh
make rtl-structure BUILD_DIR=<structure-build> <同一配置参数>

make rtl-vivado-correlation \
  BUILD_DIR=<structure-build> \
  RTL_VIVADO_TIMING_REPORT=<candidate>/alkaid_synth_reports/current/timing_paths_max_2000_dedup.rpt \
  <同一配置参数>
```

`rtl-vivado-correlation` 会先验证 Vivado 报告路径存在，再调用
`rtl-structure`。这避免在报告缺失时做无意义的完整 Verilator 展开。

## 3. 输入合同

### 3.1 RTL 结构输入

`analyze_rtl_structure.py` 接收 Verilator 的优化 tree JSON。Make 选择保留层次和
时序块信息的最后一个 DFG tree，而不是完全 inline 后丢失模块边界的最终树。

同目录的 `V<top>.tree.meta.json` 提供 Verilator 的源文件键到真实路径的对应。优化
tree 会丢失一部分用户属性，特别是 `ram_style`；检查器通过这份源文件表回到源代码
核实存储器声明。`--tree-meta` 在命令行上是可选的，但缺失、无法读取或无法定位声明时，
工具必须保守地把数组选择当普通逻辑，不能静默把它豁免为 RAM macro。

所有检查都必须用与综合相同的：

- 顶层模块；
- 参数、宏和 include 路径；
- 功能 profile；
- RTL 快照。

结构报告可以没有时钟约束，但与 Vivado 对照时必须使用相同目标时钟和综合配置。

当前 Make 入口要求调用者提供相同快照的报告，但还没有机器强制校验 git SHA、file-list
hash、参数、Vivado 版本、directive 和报告 hash。每个 checkpoint 必须人工留档这些值；
后续应加入可比较的 build manifest/fingerprint，拒绝树和报告不属于同一快照的对照。

### 3.2 Vivado 输入

相关性工具接收仓库的 `dedup_vivado_timing_paths.py` 生成的
`timing_paths_max_2000_dedup.rpt`。其 `Unique path summary` 提供：

- 原始 rank 与重复数；
- slack、总延迟、logic / route 延迟及 route ratio；
- Vivado logic levels；
- launch、destination 和路径类别。

不要把原始 `report_timing` 直接作为相关性输入；先去重可避免同一个总线位族淹没比较。

### 3.3 输出合同与版本

结构 JSON 顶层包含 `input`、`tree_meta`、`top`、`summary`、`hierarchical` 和 `modules`。
目标 module 的 `combination` 至少包括 `max_depth`、`raw_max_depth`、
`cross_register_path_max_depth`、`synchronous_macro_reads` 和 `timing_paths`。
`timing_paths` 当前为 schema v2，含 `raw_candidate_count`、`unique_path_count`、
`dedup_mode`、人读的 `paths` 与完整但紧凑的 `endpoint_catalog`；每条详细路径带 rank、
端点类别、logical/raw depth、全层级 start/end、signal sequence、位置和重复数。

相关性 JSON 当前为 schema v1，含比较数量、endpoint/full-path coverage、Spearman 值、
calibration、family 明细、endpoint-only 和 unmatched 列表。Markdown 是这些 JSON 的人读
视图，不能是唯一机器接口。读取方应检查主 schema 版本；不认识的 major version 应拒绝，
新增字段保持向后兼容。当前 Vivado 文本 parser 只支持仓库
`dedup_vivado_timing_paths.py` 产出的 `Unique path summary` 格式，格式改变时必须增加 fixture
并更新 parser。

## 4. 组合深度模型

### 4.1 普通组合逻辑

检查器从赋值 RHS、`if`/`case` guard、模块 cell pin 和过程敏感依赖建立有向图。它记录
运算符深度、信号依赖、寄存器 D 终点和寄存器控制终点。

动态数组选择、算术、比较、条件选择等被计为组合成本；固定 packed slice 和拼接视为
连线。长 AND/OR/XOR 归约按平衡树估算，而不是机械保留 RTL 左结合嵌套。这个模型用于
比较源级结构变化，不是 FPGA LUT 实现结果的承诺。

### 4.2 同步 block/ultra RAM 边界

不能把所有 `array[address]` 都当成普通 mux。检查器只在同时满足以下条件时把选择看作
同步存储宏边界：

1. 动态 `ARRAYSEL` 位于 `ASSIGNDLY` 的 RHS；
2. 被读取的 unpacked array 在源 RTL 紧邻声明处带
   `(* ram_style = "block" *)` 或 `(* ram_style = "ultra" *)`；
3. 属性通过 tree 源文件表指向的源文件和行号核实。

满足条件的 ARRAYSEL 对 **logical depth** 的贡献为零，但报告仍保留：

- `raw_array_select_depth`；
- RAM 风格、实例全名、entries、位宽和声明位置；
- 读取寄存器、地址位宽和赋值位置。

这避免把同步 BRAM 地址读误计为 `ceil(log2(entries))` 级 LUT mux，同时不隐藏原始
信息。它不会向顶层所有路径附加统一的 BRAM launch 罚分，因为“某处存在 BRAM”并不
意味着 PLIC、BRU 或 IFU 的无关路径都经过 BRAM C2Q。

异步 RAM、LUTRAM、无 `ram_style` 的寄存器数组和组合读仍按普通动态选择处理。不得仅
按模块名、数组名字或深度豁免 ARRAYSEL；那会掩盖真实的数据 mux。

### 4.3 双深度输出

结构 JSON 同时提供：

- `combination.max_depth`：将确认的同步 macro read 作为边界后的逻辑深度；
- `combination.raw_max_depth`：原始 AST 估算，保留 memory select 的成本；
- `synchronous_macro_reads`：被降为 macro 边界的每一项证据。

“逻辑组合深度 ≤ 13” 的项目门槛依据顶层
`summary.hierarchical_timing_endpoint_max_depth`，因为它覆盖 hierarchy 展开后的真实结构
时序端点；顶层 module 的 `combination.max_depth` 是同一分析中的局部诊断值。当前 P5
基线分别为 10 和 9，均已低于 13；其 module `raw_max_depth` 仍为 15。`raw_max_depth`
是该 module 的原始结构诊断最大值，并不等价于所有跨模块或所有实现路径的全局 STA
最大值，不能被删除或改写为零。

## 5. 多路径报告

### 5.1 端点类型

当前 `combination.timing_paths` 统一排序两类真正的时序端点：

- `register_d`：寄存器 D 输入的组合路径；
- `register_control`：寄存器 enable/reset/控制 guard 的组合路径。

模块输出和 child input 仍保留在原始结构统计中，但不与寄存器时序端点混排，防止把
组合 sink 误报为下一拍的时序终点。

### 5.2 排序、名称与去重

每个路径保留短名和 `qualified_name`。后者保留实例 hierarchy，避免 ITCM 与 DTCM 都
显示成模糊的 `mem_r -> data_r`。

默认排序键为：

```text
depth 降序 → endpoint kind → operator depth 降序 →
source hierarchy → destination hierarchy → signal sequence → source location
```

默认 `structural` 去重只归一化位号和 generate 索引，例如 `[17]` 与
`__BRA__17__KET__`，但不会删除普通 hierarchy 段。可选模式：

- `structural`：同一结构位族折叠；
- `endpoint`：按终点折叠；
- `none`：保留所有候选。

输出字段包括 rank、logical/raw depth、operator depth、source/end、完整信号序列、
位置、去重键和重复数。详细 `paths` 默认保存前 20 条；`endpoint_catalog` 保存全部
去重端点的紧凑记录，以支持后续 Vivado 对照而不使日常 JSON 膨胀为完整路径全集。

## 6. Vivado 相关性分析

### 6.1 名称归一化和路径族

Vivado 会在 RTL hierarchy 前添加 block-design wrapper，并把寄存器 cell、位号和
pin 写成不同形式。对照工具会：

- 删除 wrapper 到 `inst/` 之前的前缀；
- 归一化 `/` 与 `.`；
- 去除综合 cell 的 `_reg`、位号和 pin；
- 忽略 `gen_*` 展开名称，但保留普通实例 hierarchy。

随后将总线复制的 Vivado destination 汇总为 endpoint family。每个 family 只用其中
slack 最差的成员参与比较，同时报告其原始 ranks。

### 6.2 匹配等级

相关性工具区分三种结果：

1. **endpoint match**：结构目录含同一 destination family；
2. **完整起点至终点匹配**：launch 与 destination 都至少有三段 hierarchy 后缀相同；
3. **unmatched**：结构目录未找到相同 endpoint family。

同 destination 不意味着同一组合路径。只有完整起点至终点匹配才进入 rank Spearman
统计和 `full_path_coverage`。这条规则故意保守：宁可报告未校准，也不把同名寄存器当作
预测成功。

校准等级：

| 等级 | 条件 |
| --- | --- |
| `strong` | 至少 75% Vivado endpoint family 有完整起点至终点匹配，且至少两对可比较 rank |
| `partial` | 至少一条完整起点至终点匹配，但未满足 strong |
| `not_calibrated` | 没有完整起点至终点匹配 |

初始 P5 Area 基线的结果是 endpoint family 覆盖 24/26（92.3%），但完整起点至终点覆盖
0/26。因此当前工具是 `not_calibrated`：可检查源级路径和端点可见性，不能用来预测
Vivado WNS 或路线级数。

## 7. 验证与使用规则

每次修改检查器时至少执行：

1. `python3 -m py_compile` 检查两个 Python 工具；
2. 用 P5 目标配置执行 `make rtl-structure`；
3. 检查 JSON：同步 ITCM/DTCM read 出现在 macro 列表、顶层 hierarchical timing endpoint
   max 为 10、module logical max 为 9、raw max 仍为 15，且组合环数为 0；
4. 确认 async/LUTRAM 不被加入 `synchronous_macro_reads`；
5. 对已完成的同快照 `AreaOptimized_high` 报告运行
   `make rtl-vivado-correlation`；
6. 审查 Markdown 中的 endpoint-only 和 unmatched family，确认它们没有被误标为
   完整起点至终点匹配。

每个 RTL 候选的 PPA 记录应同时保存：

- CoreMark/功能结果；
- `rtl-structure` 的 logical/raw depth 与最差结构路径；
- Vivado WNS/TNS/WHS、面积和去重路径；
- 相关性等级与完整起点至终点覆盖。

如果相关性仍为 `not_calibrated`，RTL 优化选择必须直接依据 Vivado 路径，结构工具仅作
早期检查和回归告警。

## 8. 扩展规则

后续扩展必须保持以下原则：

- 新端点类型必须与真实时序行为对应，不能把普通组合 sink 混入 D/CE 排名；
- 新的 RAM 识别应先验证属性、读写时序和实际综合资源，不能按名称猜测；
- 不得用 `keep`、伪 XOR 或重复状态来制造“更好”的结构排名；
- Vivado 文本 parser 变更时，使用一份已归档的 dedup report 做回归；
- 名称归一化任何放宽都要避免 leaf-only 碰撞；
- 校准等级低时，应优先改善模型可观察性或直接读 Vivado 路径，不应把结构分数变成
  综合准入门槛。

## 9. 当前已知限制

- Verilator 优化树并不保留所有 RTL 条件结构；一些跨模块 register-to-register 路径会
  显示为深度 0 的端口直连。
- 检查器不估计 placement、route、LUT packing、control-set、BRAM C2Q 或时钟不确定度。
- Vivado 的完整起点至终点路径很可能穿过综合共享/复制后的中间逻辑，RTL 图未必存在同名节点。
- 目前关联对象是去重综合报告；post-route 报告可使用同一格式，但必须在结果中明确阶段。
- `tree_meta` 缺失时当前实现会保守地不识别 macro read；报告尚未单独统计“因源文件表
  缺失/属性不明而拒绝豁免”的候选数。
- 相关性 Make 入口无法证明 Vivado 报告和新生成的结构树来自同一 RTL 快照；每次对照
  都必须在 checkpoint 记录输入目录、commit、参数、directive、Vivado 版本和报告 hash。
- 当前 75% 完整起点至终点覆盖 / 至少两对 rank 的 calibration 阈值是固定策略，不是统计上的 WNS
  预测保证；若未来参数化，所用阈值必须写入相关性 JSON。

这些限制是设计上保留的可见边界，而不是通过更乐观的深度数字隐藏的问题。
