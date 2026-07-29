# Line coverage 未命中项检查

检查日期：2026-07-29

## 1. 检查对象

本次检查使用未应用任何覆盖率调整的 URG 报告：

| 项目 | 值 |
| --- | --- |
| 数据库 | module、EXU full-feature、system VDB 的 URG `code_union` 合并结果 |
| 统计范围 | `alkaid_system_uvm_top.u_tb.alkaid_soc_top_0.u_core` |
| line 结果 | 833/937 = 88.90% |
| 未命中 point | 104 |
| 覆盖率调整文件 | 无 |

104 个未命中 point 按产生原因分成四组。检查结果表明：只有非法状态的
恢复分支在正常工作条件下不可进入；其余代码属于其他配置、可复用模块
接口或当前测试尚未触发的合法行为。因此，本轮不删除 RTL。

## 2. 全部未命中 point 分类

| 分类 | point 数 | 检查结论 |
| --- | ---: | --- |
| 当前配置关闭、其他配置可用 | 38 | 不是无效代码；full-feature EXU 已执行其中大部分路径 |
| 当前 SoC 连接方式无法产生、模块接口允许产生 | 60 | 不是无效代码；需要模块级 backpressure/concurrency 测试 |
| 非法状态恢复 | 2 | 合法状态转换无法进入，但用于状态受扰后的恢复，不建议仅为覆盖率删除 |
| 当前测试未触发的合法路径 | 4 | 可通过新增定向测试命中 |
| 合计 | 104 | 与 URG 的 937-833 完全一致 |

## 3. 逐组检查

### 3.1 当前配置关闭、其他配置可用

| RTL/实例 | source line | point 数 | 当前配置为什么不执行 | 是否为无效代码 |
| --- | --- | ---: | --- | --- |
| `exu_alu` / system `u_alu` | 650～654、736～737、748～761、798 | 22 | system 配置关闭 Zba/Zbb/Zbs，decode 不会产生这些 result selector | 否；full-feature EXU 的 module definition 已达到 122/122 line |
| `exu_lsu` / system `u_lsu_lsu` | 797～802、1350、1352 | 8 | system 配置关闭非对齐数据和 hot cache | 否；EXU 定向用例已执行 split load 和 hot-cache fill/hit |
| `dispatch_pipe` | 522 | 1 | system 配置关闭 hot cache，stale token 不会置位 | 否；属于 hot-cache 配置 |
| `ifu_axi_master` | 266～272 | 7 | system 配置把 fast redirect valid 固定为 0 | 否；属于其他 IFU 配置 |

这 38 个 point 不能通过增加产品默认配置的随机程序命中。若要统计这些
代码，应分别运行对应参数配置并单独报告，不应把它们认定为无效代码。

### 3.2 当前 SoC 连接方式无法产生、模块接口允许产生

| RTL/实例 | source line | point 数 | 当前连接方式 | 是否为无效代码 |
| --- | --- | ---: | --- | --- |
| `reg_wb_fifo` / WBU ALU FIFO | 133～135、145～147、153～158、180、189 | 14 | 单发射 core 在 WBU 消费前不会形成第二个 deferred ALU entry | 否；depth-2 FIFO 接口允许第二项和 push+pop |
| `reg_wb_fifo` / WBU MUL FIFO | 72～75、99～100 | 6 | FIFO full 时 WBU 撤销 producer ready，不会在 full 状态同时 push+pop | 否；通用 depth-1 FIFO 的接口允许该组合 |
| `exu_lsu` / AXI input FIFO | 1423、1425～1428、1433～1436、1438 | 10 | 当前 DTCM 接受请求的时序固定，队列指针不推进到这些组合 | 否；外部 AXI backpressure 可触发 |
| `exu_lsu` / write FIFO 与 response count | 1541～1542、1559～1561、1565～1567、1571～1572、1588～1589、1593～1594 | 14 | 当前 DTCM 的 AW/W/B 接受和返回次序固定 | 否；解耦 AXI slave 可触发 |
| `dispatch` | 425～426 | 2 | 当前 DTCM 使用提前完成 token，不选择 delayed external-AXI payload | 否；外部存储接口可触发 |
| `exu_mul` | 194～197、199～202、208～213 | 14 | system 的顺序 dispatch 在 multiplier busy 时把下一项留在上游 | 否；EXU 定向用例已执行本地 buffer 的 capture 和 send/refill |

这 60 个 point 对当前 SoC 实例不可进入，但对模块公开接口可进入。后续
若保留通用能力，应增加可编程 backpressure 和连续请求测试；若产品决定
永久采用固定接口，再另行评估是否简化 RTL。

### 3.3 非法状态恢复

| RTL/实例 | source line | point 数 | 静态检查结果 | 处理决定 |
| --- | --- | ---: | --- | --- |
| `mul` RV32 area FSM | 398～399 | 2 | `state_q` 的合法转换只产生声明的状态值，`default` 仅在状态位受扰时进入 | 保留；不使用 force 伪造覆盖 |

这 2 个 point 在无故障状态机中不可进入，可以称为正常工作条件下的不可达
恢复代码。它们具有错误恢复作用，本轮不为提高 line 数值而删除。

### 3.4 当前测试未触发的合法路径

| RTL/实例 | source line | point 数 | 可达性检查 | 建议测试 |
| --- | --- | ---: | --- | --- |
| `ifu_axi_master` | 282 | 1 | `M_AXI_RRESP != OKAY` 时置 error；当前 memory model 永远返回 OKAY | 注入一次 read error，检查错误请求不会形成有效提交 |
| `hdu` | 400 | 1 | rollback 且 LSU bank owner valid 时清 owner | pending load 后在允许的中断时刻触发 rollback |
| `hdu` | 404 | 1 | rollback 且 MUL bank owner valid 时清 owner | pending multiply 后在允许的中断时刻触发 rollback |
| `hdu` | 435 | 1 | 新 allocation 复用相关资源时清旧 LSU owner | 定向构造 commit-ID 与 bank reuse |

这 4 个 point 是合法可达路径，不应删除。它们是下一轮优先增加的定向
测试。

## 4. 决定

| 项目 | 决定 |
| --- | --- |
| RTL 删除 | 本轮不删除；没有足够证据证明 104 个 point 对所有支持配置均无用 |
| 覆盖率调整 | 全部删除，不再生成或读取 `.el`/JSON 调整文件 |
| VCS/URG | 只报告未调整的 raw line 数据 |
| Verilator | 只报告 native raw line 数据 |
| 99.5% 目标 | 当前未达到；无覆盖率调整时为 88.90%，不得写成 99.5% |
| 后续工作 | 先补 4 个合法路径，再为可选配置和通用 AXI 行为建立独立测试与独立结果 |
