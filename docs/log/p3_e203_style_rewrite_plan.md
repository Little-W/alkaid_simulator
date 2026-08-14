# P3 的 E203 风格面积重写计划

本计划只适用于 `PIPELINE_STAGES==3` 的静态 elaboration。目标是把 E203 的小面积
写法转换为 Alkaid 的现有协议，而不是复制 E203 接口、缓存配置或 FPGA 原语。P4/P5/P6
必须保持原有实现和性能。

## 可复用的 E203 模式

参考实现位于
`/home/etc/FPGA/e203_simulator/deps/hardware-level/src/e203/hbirdv2/rtl/core/`：

| E203 代码 | 可迁移模式 | P3 中的落点 |
| --- | --- | --- |
| `e203_exu_oitf.v` | 每个槽只有 valid 可清；payload 只在 allocation 写入；固定 pointer/slot 直接寻址 | P3 HDU 固定 producer lane：明确的 named lane、静态 completion decode，避免通用 free-list、动态 index 和多重 CAM。 |
| `e203_exu_alu.v` + `e203_exu_alu_lsuagu.v` | ALU、BRU、AGU 对同一组合 datapath 提供互斥请求，AGU 不保留独立的地址加法器 | P3 的 load/store issue 使用 ALU adder 计算 `rs1 + imm`；P3 已经共享 ALU/分支比较器，继续消除 dispatch/AGU 的重复 address-adder。 |
| `e203_lsu_ctrl.v` | request/response 的 owner metadata 随握手保存；状态机只保留未完成事务真正需要的位 | 仅在保持两笔 load 吞吐的前提下，压缩 P3 LSU 的重复控制；不能退化成单未完成事务（已实测 CoreMark 279.817）。 |

## P3 shared-AGU 的实现约束

1. 只在 P3 generate 分支中选择共享 ALU adder；P4/P5/P6 继续使用现有预计算 AGU。
2. `mem_fire` 是唯一的 AGU 动作 qualifier。它选择 `{rs1, imm, add}` 到已有 ALU
   组合 datapath；ALU 结果直接连接给 LSU 本周期请求，不新增跨周期宽 payload。
3. P3 数据相关在 WBU 前互锁，因此不得重新引入 AGU-forward bank、early wakeup 或
   late bypass；依赖 load/store 在 WBU 写回后从 GPR 读取。
4. 不对无效宽数据复位：仅 reset valid/state，地址/操作数在 `mem_fire` 时写入或使用。
5. 明确命名 `*_fire`、`*_set`、`*_clear`、`*_hold`，以固定优先级表达 flush、response
   和新请求；不得靠多处对同一数组的隐式写优先级。
6. 不使用 `CARRY4`、RAM/综合强制属性、`KEEP`、`DONT_TOUCH`、`max_fanout` 或
   `FORCE_MAX_FANOUT`。面积接受只看 A200T 实测 `u_core`，不是局部 RTL 估算。

## 验证次序

每个候选按以下顺序推进：P3 定向 load/store、RAW/WAW、branch/flush → 从候选真实目录
运行 default O0 CoreMark（`crcfinal=0xe714`、Program Done、分数超过 P4）→ A200T
50 MHz `AreaOptimized_high` OOC（记录 `u_core`、HDU/IDU/EXU/LSU、LUTRAM、WNS）→
仅在总面积有净收益且 WNS 为正时进行 full route。任何降低到 P4 以下的候选直接拒绝。

## shared-AGU 实测结论

`p3_e203_shared_agu` 已按上述方式完成候选本地验证。它保持 default P3
CoreMark `348.772321 Iter/s`、`crcfinal=0xe714`，但 A200T 50 MHz
`AreaOptimized_high` OOC 为 `u_core=3423 LUT`（3137 logic + 286 LUTRAM）、
WNS `+0.414 ns`，比 `p3_ticket_sidecar` 的 3354 LUT 多69 LUT。说明在当前
Alkaid P3 中，AGU 请求选择、store mask 和结果回接的控制成本超过了删除的一条地址
加法器；该改写作为功能正确但面积负优化的候选被拒绝，不进入 route 或主线。
