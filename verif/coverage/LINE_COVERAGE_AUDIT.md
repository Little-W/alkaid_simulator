# Line coverage 未命中项检查

检查日期：2026-07-29

## 1. 检查对象与最终结果

本次检查未使用任何覆盖率调整：

| 项目 | 结果 |
| --- | --- |
| 产品默认 CPU 核心实例 raw line | 833/937 = 88.90% |
| 该实例未命中 point | 104 |
| 产品默认实例中经审核可执行 point | 102 |
| 合并模块定义新增审核 point | 5 |
| 定向用例执行结果 | 107/107 = 100.00% |
| 合并模块定义 raw line | 1074/1084 = 99.08% |
| 非`mul`模块定义 raw line | 982/982 = 100.00% |
| 合并模块定义中保留的`mul`未命中 point | 10 |
| `.el`、JSON exclusion | 无 |

产品默认 CPU 核心实例中的 104 个未命中 point，包含 102 个可由其他
功能配置或模块公开接口执行的 point，以及 2 个乘法状态机非法状态恢复
point。新增 EXU 与五个独立模块用例后，这 102 个可执行 point 已全部命中。
再次检查合并模块定义时发现4个分段乘法功能point和1个LSU AMO上电恢复
point；前4项通过EXU公开输入执行，后一项通过独立上电恢复运行执行。
最终结果为107/107。合并报告剩余10项全部属于`mul`，其他模块定义line
均已命中。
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
| `mul` 分段低位结果选择与无效操作保护 | 454、504～505、507 | 4 | `TC-EXU-MUL-SLOW-LOW`、`TC-EXU-MUL-COMBINED`、`TC-EXU-MUL-INVALID` | 4/4 PASS |
| `exu_lsu` AMO上电状态恢复 | 1829 | 1 | `TC-EXU-LSU-STATE-RECOVERY` | 1/1 PASS |
| `hdu` | 400、404、435 | 3 | `TC-HDU-ROLLBACK`、`TC-HDU-LSU-REALLOC` | 3/3 PASS |
| 合计 | — | 107 | EXU、LSU状态恢复加五个独立模块用例 | 107/107 PASS |

五个非 EXU 用例分别使用独立 testbench、独立 `simv`、独立日志和独立
VDB：

- `reg_wb_fifo_cov_tb.sv`
- `ifu_axi_master_cov_tb.sv`
- `dispatch_pipe_cov_tb.sv`
- `dispatch_cov_tb.sv`
- `hdu_cov_tb.sv`

这些用例不使用 `force`。激励从 DUT 端口进入，层次化名称只用于读取
内部状态并确认目标事务已经发生。

LSU状态恢复用例也不使用`force`或层次化写入。它只在首个时钟前保持
复位无效，使未初始化状态执行RTL已有的恢复赋值，随后施加正常复位并完成
全部EXU自检。

## 3. 保留的未命中代码

| RTL | source line | point 数 | 静态检查结果 | 处理 |
| --- | --- | ---: | --- | --- |
| `mul` RV32 area FSM | 398～399 | 2 | 合法转换只产生6个已声明状态，`default`只在状态位异常时进入 | 保留，不使用`force`制造命中 |
| `mul` 分段实现的`ST_ROW`控制 | 585 | 1 | RV32分段配置从`ST_MUL`直接进入`ST_RESULT` | 保留原设计 |
| `mul` 分段实现的64位行累加 | 656、659～661、664、673～674 | 7 | 仅`REG_DATA_WIDTH=64`时使用，但RV64配置选择独立的`gen_rv64_iter`实现 | 保留原设计 |

以上10个point全部位于`mul`。本轮按要求完整恢复`mul.sv`设计，没有删除
状态恢复、MULW或RV64功能代码。`0011`低位结果选择属于公开输入控制，已由
正常请求命中；RV64主实现保留在`gen_rv64_iter`中。

RV64独立配置使用合法操作、写回暂停和迭代期间复位完成55项检查，不使用
内部状态写入。`mul`模块line为64/67=95.52%，condition和FSM均为
100%。未命中的175行是MULW快速结果已有输出时不会再次执行的重复选择项；
232～233行是未声明状态编码的恢复赋值。三项都保留且不使用`force`制造
计数。

## 4. raw line 与源码行检查的关系

产品默认 CPU 核心实例关闭 C、A、Zba、Zbb、Zbs、非对齐数据和 LSU
hot cache，并采用固定的单发射 SoC 连接方式。其他配置和独立模块
testbench 属于不同设计展开结果，URG 不会把这些实例的计数写回产品默认
CPU 核心实例。因此：

- 产品默认 CPU 核心实例 raw line 仍为 833/937 = 88.90%；
- 合并 VDB 保留系统、EXU、LSU状态恢复、叶子模块和五个定向模块的原始数据；
- 逐源码行检查结果为107/107；
- 合并模块定义 raw line 为1074/1084=99.08%；
- 非`mul`模块定义 raw line 为982/982=100.00%；
- 剩余10个point全部位于保持原样的`mul`实现；
- 全程没有设置覆盖率调整。

## 5. 自动检查

```bash
make -f verif/Makefile non-dead-line-coverage
```

生成结果：

- `build/verif/coverage/non_dead_line/manifest.json`
- `build/verif/coverage/module_system/non_dead_line_manifest.json`

两个 manifest 都记录 `target_count=107`、`covered_count=107`、
`missing_count=0`。RTL 源码行变化后，旧行号不能静默通过，必须重新审核并
同步更新检查项。
