# Line coverage 未命中项检查

检查日期：2026-07-29

## 1. 检查对象与最终结果

本次检查未使用任何覆盖率调整：

| 项目 | 结果 |
| --- | --- |
| 产品默认 CPU 核心实例 raw line | 833/937 = 88.90% |
| 该实例未命中 point | 104 |
| 产品默认实例中经审核可执行 point | 102 |
| 合并模块定义新增可执行 point | 1 |
| 定向用例执行结果 | 103/103 = 100.00% |
| 合并模块定义中已审核不可达 point | 16 |
| `.el`、JSON exclusion | 无 |

产品默认 CPU 核心实例中的 104 个未命中 point，包含 102 个可由其他
功能配置或模块公开接口执行的 point，以及 2 个乘法状态机非法状态恢复
point。新增 EXU 与五个独立模块用例后，这 102 个可执行 point 已全部命中。
再次检查合并模块定义时发现分段乘法器的慢速低位结果还有 1 个可执行
point，增加大操作数 MUL 用例后也已命中。因此最终结果为 103/103。
检查脚本逐模块、逐源码行读取 URG `modinfo.txt`，任何一项未命中都会返回
非零状态。

## 2. 可执行 point 的用例结果

| 模块或配置 | source line | point 数 | 独立用例 | 结果 |
| --- | --- | ---: | --- | --- |
| `exu_alu` 全功能配置 | 650～654、736～737、748～761、798 | 22 | `exu_feature_tb` 的 Zba/Zbb/Zbs ALU 用例 | 22/22 PASS |
| `exu_lsu` 全功能配置 | 797～802、1350、1352 | 8 | split load 与 hot-cache 用例 | 8/8 PASS |
| `exu_lsu` 输入队列 | 1423、1425～1428、1433～1436、1438 | 10 | `TC-EXU-LSU-QUEUE-BP` | 10/10 PASS |
| `exu_lsu` 写队列与响应计数 | 1541～1542、1559～1561、1565～1567、1571～1572、1588～1589、1593～1594 | 14 | `TC-EXU-LSU-QUEUE-BP` | 14/14 PASS |
| `dispatch_pipe` | 522 | 1 | `TC-DPIPE-HOT-STALE` | 1/1 PASS |
| `ifu_axi_master` | 266～272、282 | 8 | `TC-IFAXI-FAST-REDIRECT`、`TC-IFAXI-RRESP-ERROR` | 8/8 PASS |
| `reg_wb_fifo` depth 1 | 72～75、99～100 | 6 | `TC-WBFIFO-DEPTH1-CONCURRENT` | 6/6 PASS |
| `reg_wb_fifo` depth 2 | 133～135、145～147、153～158、180、189 | 14 | `TC-WBFIFO-DEPTH2-CONCURRENT` | 14/14 PASS |
| `dispatch` | 425～426 | 2 | `TC-DSP-LSU-DELAYED` | 2/2 PASS |
| `exu_mul` | 194～197、199～202、208～213 | 14 | `TC-EXU-MUL-BUFFER` | 14/14 PASS |
| `mul` 分段慢速低位结果 | 504 | 1 | `TC-EXU-MUL-SLOW-LOW` | 1/1 PASS |
| `hdu` | 400、404、435 | 3 | `TC-HDU-ROLLBACK`、`TC-HDU-LSU-REALLOC` | 3/3 PASS |
| 合计 | — | 103 | EXU 加五个独立模块用例 | 103/103 PASS |

五个非 EXU 用例分别使用独立 testbench、独立 `simv`、独立日志和独立
VDB：

- `reg_wb_fifo_cov_tb.sv`
- `ifu_axi_master_cov_tb.sv`
- `dispatch_pipe_cov_tb.sv`
- `dispatch_cov_tb.sv`
- `hdu_cov_tb.sv`

这些用例不使用 `force`。激励从 DUT 端口进入，层次化名称只用于读取
内部状态并确认目标事务已经发生。

## 3. 已审核不可达代码

| RTL | source line | point 数 | 静态检查结果 | 处理 |
| --- | --- | ---: | --- | --- |
| `mul` RV32 area FSM | 398～399 | 2 | `state_q` 的合法转换只能产生已声明状态，`default` 只在状态位受扰时进入 | 保留，不使用 `force` 制造命中 |
| `exu_lsu` AMO FSM | 1829 | 1 | 合法 AMO 状态转换只能产生已声明状态，`default` 只在状态位受扰时进入 | 保留 |
| `mul` 分段路径 MULW 处理 | 454、505 | 2 | 分段路径只在 RV32 展开，RV32 指令接口不产生 MULW 编码；RV64 选择另一 generate 分支 | 保留现有参数化代码 |
| `mul` 分段路径无效操作 | 507 | 1 | EXU 只产生四种 one-hot RV32M 乘法操作，不产生 `default` 输入 | 保留防御性赋值 |
| `mul` 分段路径 ST_ROW | 585、656、659～661、664、673～674 | 8 | 分段路径只在非 RV64 时展开，`ST_MUL` 仅在 RV64 时转入 `ST_ROW`，两个条件不能同时成立 | 保留现有参数化代码 |
| `mul` 分段路径 FSM | 594～595 | 2 | 合法状态转换只能产生已声明状态，`default` 只在状态位受扰时进入 | 保留 |

这 16 个 point 不属于当前 RTL 参数组合下的可执行功能代码。其中 5 个是
非法状态或无效操作恢复，11 个来自互斥的 generate 条件。它们仍保留，
本轮不为提高数值删除 RTL。

## 4. raw line 与源码行检查的关系

产品默认 CPU 核心实例关闭 C、A、Zba、Zbb、Zbs、非对齐数据和 LSU
hot cache，并采用固定的单发射 SoC 连接方式。其他配置和独立模块
testbench 属于不同设计展开结果，URG 不会把这些实例的计数写回产品默认
CPU 核心实例。因此：

- 产品默认 CPU 核心实例 raw line 仍为 833/937 = 88.90%；
- 合并 VDB 保留系统、EXU、叶子模块和五个定向模块的原始数据；
- 逐源码行检查结果为 103/103，证明全部可执行未命中项已经运行；
- 合并模块定义 raw line 为 1068/1084 = 98.52%；
- 剩余 16 个 point 均为已审核不可达代码；
- 全程没有设置覆盖率调整。

## 5. 自动检查

```bash
make -f verif/Makefile non-dead-line-coverage
```

生成结果：

- `build/verif/coverage/non_dead_line/manifest.json`
- `build/verif/coverage/module_system/non_dead_line_manifest.json`

两个 manifest 都记录 `target_count=103`、`covered_count=103`、
`missing_count=0`。RTL 源码行变化后，旧行号不能静默通过，必须重新审核并
同步更新检查项。
