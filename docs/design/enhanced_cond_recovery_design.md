# 增强 BPU 条件恢复

## 目的

增强 BPU 在固定 32 位指令配置中为每个条件分支保存相反方向的预测结果。执行级发现方向预测错误时，IFU 用两个窄事件选择这份已保存的预测结果，并复用 BRU 已有的 `jump_addr_o` 作为恢复地址。

该实现不增加恢复地址寄存器，不把条件比较结果接入新的宽地址选择器，也不改变备用 PC 和 GHR 在 `dispatch_pipe` 中的寄存位置。

## 启用条件

条件专用恢复由下列已有配置直接决定：

| `ENABLE_BPU_ENHANCED` | `ENABLE_C` | 条件专用恢复 |
|---:|---:|---|
| 0 | 0 或 1 | 关闭 |
| 1 | 0 | 打开 |
| 1 | 1 | 关闭 |

压缩指令打开时，顺序地址可能为 `PC+2` 或 `PC+4`，条件方向错误继续走原有通用恢复。

`P5_ENHANCED_BPU_MODE` 仍只服务于 P5 的中断和退休控制，不参与条件恢复选择。

## 事件与统一地址

`exu_bru` 保留两个互斥的条件事件：

| 事件 | 条件 | `jump_addr_o` |
|---|---|---|
| `cond_taken_redirect_o` | 预测不跳、实际跳转 | `bjp_adder_result_i` |
| `cond_rollback_redirect_o` | 预测跳转、实际不跳转 | `bjp_next_pc` |

条件事件有效时，`ifu_generic_redirect_o` 必须为低。目标地址错误、JAL、JALR 和 `fence` 保持通用恢复；中断有独立地址且优先级最高。

统一地址的传递如下：

```text
exu_bru.jump_addr_o
        ↓
exu.bru_jump_addr_o
        ↓
core_top.ifu_bru_jump_addr
        ↓
ifu.resolved_jump_addr_i
        ↓
ifu_ifetch
```

不可将 EXU 汇合中断后的总地址用于条件恢复，因为中断在 IFetch 中有单独的最高优先级输入。

## IFU 行为

在增强、非压缩配置下，IFU 内部以两个条件事件驱动 `enhanced_bpu` 的备用选择输入。该选择只作用于已寄存的备用预测数据；它不改变 BPU RAM 的读取地址，也不新增状态。

`ifu_ifetch` 使用一个 `bru_recovery_fire` 汇总两个条件事件和通用 BRU 恢复事件，并保持以下 PC 优先级：

```text
中断
  > 统一 BRU 恢复
  > 普通预测
  > AXI 背压或暂停时保持
  > 顺序 PC
```

因此，恢复请求在 AXI 地址通道未就绪时仍优先更新 PC；无恢复、无预测时才保持 PC。`M_AXI_ARADDR` 仍直接接收当前 `pc_i`。

## 预测器训练

增强 BPU 的条件 BHT 和 GHR 训练默认随 `ENABLE_BPU_ENHANCED` 生效。条件分支实际跳转和实际不跳转都会更新 BHT；GHR 继续由控制转移训练。`ENABLE_BPU_TAGE` 和 `ENABLE_BPU_LOOP_PRED` 仍是独立能力。

旧版 BPU 的 `ENABLE_BPU_CORR_PRED`、`BPU_CORR_*` 等参数没有改变。旧版 BPU、压缩指令和无 BPU 配置继续使用各自原有的恢复行为。

## 断言与验证

在非综合仿真中，`exu_bru` 检查：

- 两个条件事件不能同时有效；
- 条件实际跳转时统一地址等于 `bjp_adder_result_i`；
- 条件回滚时统一地址等于 `bjp_next_pc`；
- 条件方向错误时通用恢复事件无效。

`ifu_ifetch` 还检查条件事件互斥及中断、统一恢复的 PC 优先级。验证覆盖 P3、P4、P5，增强和旧版 BPU，压缩指令开关，方向错误、目标错误、JAL、JALR、`fence`、中断、未对齐、暂停和 AXI 背压。
