# LSU Hot Cache Design

本文记录 Alkaid core 中 LSU hot cache 的设计动机、性能瓶颈分析、微结构实现、正确性边界和最终验证结果。它重点解释一个看起来反直觉的结论: 不做完整 D-cache，只做一个很轻的 DTCM hot-line cache，也能换到明显 CoreMark 性能。

## 1. 设计背景

当前 Alkaid core 为面积和 FPGA 时序收敛，已经统一采用真实同步 RAM/AXI-Lite 读响应模型。IFU/LSU 不能再依赖发出 read address 的同周期取得数据，也不能用早期 fast-response 或异步 RAM 假设来“借”一拍性能。

这个约束让 load-use 类 RAW 重新变成核心性能瓶颈。尤其在 CoreMark timed 区间，最重的不是普通 load->ALU，而是 load-dependent conditional branch:

```text
baseline RV32IM:
CoreMark        = 293.703007
ticks           = 340563
cycles          = 401220
IPC             = 0.7979
CRC             = 0xe714
TIMED_LOAD_RAW  q_bjp = 13806
```

`q_bjp` 表示条件分支因为依赖前序 load 结果而进入 queue stall 的次数。它不是单个冷门 corner case，而是 CoreMark 主循环里反复出现的稳定热点。

这种瓶颈也不是 RV64 独有问题。已有 RV64 分析显示，在同源 CoreMark 下 RV32/RV64 的 timed load RAW 统计几乎一样:

```text
RV32 TIMED_LOAD_RAW q_bjp = 13806
RV64 TIMED_LOAD_RAW q_bjp = 13806
```

因此 LSU->BJP 优化是一个 RV32/RV64 共享的结构性性能机会。RV64 相对 RV32 的额外低分主要来自 LP64 ABI 和编译器 codegen 带来的动态指令数增加，但 load-dependent branch 仍然是两者共同的大头气泡。

## 2. 为什么不是恢复旧快路径

最直接的想法是恢复 LSU load result 到 branch compare 的快速组合路径，或者在 HDU/dispatch 中用 LSU 即将返回的信息提前放行 BJP。这些方案性能直觉很强，但在当前工程里风险很大。

需要避免的路径包括:

- 用 LSU AR 握手或 TCM 读预判提前声明 load 已完成。
- 把 LSU data/tag compare 组合结果直接送回 dispatch/HDU/BRU。
- 让 load->branch 特殊控制跨 LSU、HDU、dispatch、EXU、IFU 形成长组合锥。
- 为了截断路径简单打一拍，但让 CoreMark 又回到等待同步 RAM 响应的慢路径。

这些方向的问题是，性能收益来自“少等一拍”，但代价通常是把最难收敛的数据/控制锥重新接到 branch/flush/PC 更新路径上。此前多次负优化已经证明，单点 OOC synth 看起来正向的 bypass/control 改写，在完整 alioth_soc place/route 下很容易把 WNS 转移到 dispatch_pipe bypass control、branch compare、reserve stack WE 或 IFU PC CE。

最终设计选择了另一个方向: 不恢复 LSU data 到 dispatch/BRU 的组合前递，而是在 load 数据已经被确认并缓存后，让下一次相同 DTCM beat 的 load 直接在 EXU LSU 内部命中，返回方式类似已有 EXU-local bypass。

## 3. 为什么轻量缓存能换性能

CoreMark 中很多 load-dependent branch 不是一次性随机访问。它们常来自链表节点、矩阵状态、循环控制字段、栈帧或小工作集数据的重复读取。关键现象是:

- 分支条件经常依赖刚从 DTCM 读取的数据。
- 相关地址在短时间窗口内重复出现，或落在很小的 DTCM 工作集里。
- 对 CoreMark 来说，消除一部分 q_bjp 气泡比提高普通 load 带宽更值钱。

传统 D-cache 会同时解决容量、冲突、miss refill、写策略、总线一致性等问题，但这不是当前瓶颈需要的全部能力。这里真正需要的是:

1. 判断这个 load 是否命中过去刚见过的 DTCM beat。
2. 如果命中，不再发 AXI read，不再等待同步 RAM 返回。
3. 让 LSU 在 EXU 内部直接拿到数据，沿原有 load writeback/EXU-local bypass 语义释放 dependent branch。

这就是 hot cache 的核心。它只缓存 DTCM 中少量最近访问过的 beat，不承担通用 cache 层级职责。因为目标 q_bjp 来自热点重复访问，而不是大容量数据复用，所以一个 direct-mapped、深度可参数化的小表就可以把相当一部分等待消掉。

最终 measured 结果也吻合这个判断:

```text
TIMED_LOAD_RAW q_bjp: 13806 -> 6673
```

减少了 `7133` 次 load->branch queue stall，降幅约 `51.7%`。CoreMark 提升约 `+10.99668` 分，核心原因就是这批分支不再等待普通 LSU read latency。

## 4. 总体微结构

hot cache 被拆成两半:

```text
dispatch:
  - DTCM cacheability 判断
  - tag/index 计算
  - tag/valid shadow
  - hit 提前判定
  - 只把 lsu_hot_cache_hit 随 dispatch_pipe 传给 EXU

EXU LSU:
  - data byte RAM
  - load hit 数据读取
  - fill/store 数据更新
  - 生成 metadata 回写 dispatch 的 tag/valid shadow
```

这个切分是整个设计的关键。

dispatch 阶段本来已经做 MEM 地址形成和 RAW/发射判断，因此把 tag compare 放在 dispatch 可以提前知道 load 是否能走 hot path。EXU LSU 阶段只保存数据，不再做 tag hit 的关键判断，避免在 LSU 内部把 tag compare、read FIFO、AXI 控制和 branch release 再串成一条长路径。

`dispatch_pipe` 只新增一个 `lsu_hot_cache_hit` 控制位。它不会携带 cache data，也不会把 tag compare 结果反向送回 HDU。这样 hit 信息随指令自然前进，和已有 pipe payload 一起进入 EXU。

## 5. 参数和配置入口

hot cache 由两个公开参数控制:

```text
ENABLE_LSU_HOT_CACHE
LSU_HOT_CACHE_DEPTH
```

参数路径:

```text
make.conf / VIVADO_VERILOG_DEFINE
  -> config.svh
  -> alkaid_soc_top
  -> core_top
  -> dispatch / exu / exu_lsu
```

`LSU_HOT_CACHE_DEPTH` 在 RTL 内部规整到 `1/2/4/8/16/32/64`。深度超过 64 时按 64 处理。当前验证重点使用 `LSU_HOT_CACHE_DEPTH=64`。

Vivado IP 侧在 `tools(vivado): expose LSU hot cache IP controls` 中加入了 GUI/BD 配置项，使 `ENABLE_LSU_HOT_CACHE` 和 `LSU_HOT_CACHE_DEPTH` 可以作为 alioth_soc custom IP 参数配置，并写入 BD/XCI/generated XML。

## 6. Dispatch 侧设计

### 6.1 地址、cacheability 和对齐检查

dispatch hot-cache control 使用已经形成或可形成的 MEM 地址信息，对 current issue 和 wait issue 分别计算:

- DTCM tag。
- beat index。
- hot cache index/tag。
- 是否 DTCM cacheable。
- 是否跨越保守边界。
- 是否 misaligned。
- 是否 AMO/atomic。

只允许满足以下条件的 load 参与 hot hit:

- 指令确实被本拍接受发射。
- 指令是 load。
- rs1 地址操作数已经 ready。
- 地址落在 DTCM 区间。
- 不属于 misaligned load。
- 不属于 AMO/atomic。
- LSU 通过 `lsu_hot_cache_ready_i` 表示当前可以安全走 hot path。

store 也在 dispatch 侧判断是否和当前 tag/valid 匹配，用于 EXU LSU 后续进行 partial update 或 full allocation。

### 6.2 Tag/Valid Shadow

dispatch 保存一份只含 tag/valid 的 shadow:

```text
hot_valid[depth]
hot_tag[depth]
```

数据本体不在 dispatch。这样做有两个好处:

- hit 判定提前，EXU 不必再承担 tag compare 关键路径。
- dispatch 不新增宽数据 RAM 或宽 mux，不把 32/64-bit load data 拉回发射控制路径。

EXU LSU 在 fill/store 更新数据后，通过 metadata 通道通知 dispatch 更新 shadow:

```text
lsu_hot_cache_meta_valid
lsu_hot_cache_meta_addr
lsu_hot_cache_meta_clear
```

`meta_valid` 置位时，dispatch 根据 `meta_addr` 计算 index/tag 并设置 valid。`meta_clear` 用于保守清空 shadow。

### 6.3 Hit 判定

dispatch 的最终 hit 是:

```text
issue_hot_match =
    issue_hot_cacheable &&
    hot_valid[issue_hot_idx] &&
    hot_tag[issue_hot_idx] == issue_hot_tag

issue_lsu_hot_hit =
    issue_hot_match &&
    (issue_hot_store ||
     (issue_hot_load && lsu_hot_cache_ready_i))
```

load hit 必须额外看 LSU ready。这是为了保证 hot hit 不会绕过 LSU 内部尚未完成的 read/write/atomic/split 状态。store hit 不表示跳过 store，它只用于告诉 LSU 数据 RAM 是否可以局部更新。

## 7. EXU LSU 侧设计

### 7.1 Data-only Cache Body

EXU LSU 内只保留数据数组:

```text
hot_data_byte[byte][entry]
```

数据按 byte 拆开存储，写入时使用 byte mask。这样 full store、partial store update、load fill 可以复用同一套 byte-granular 更新逻辑。

EXU LSU 同时为正常 read FIFO 记录该请求对应的 cacheable/index/tag。等 AXI read response 返回时，如果该请求可缓存且没有被冲突 store 覆盖，就把返回数据写入 data RAM，并通过 metadata 回写 dispatch shadow。

### 7.2 Load Hit Path

当 dispatch_pipe 传下来的 `lsu_hot_cache_hit_i` 表示本条 load 命中时:

- LSU 不发普通 AXI read。
- `lsu_hot_cache_hit` 选择 data RAM 输出作为 `axi_read_data`。
- load type、rd、commit_id 使用当前有效请求的信息。
- 后续 sign/zero extend、writeback、HDU release、EXU-local bypass 仍走原 LSU load 结果路径。

关键连接关系:

```text
normal_arvalid = read_req_valid && ... && !lsu_hot_cache_hit
axi_read_data  = lsu_hot_cache_hit ? lsu_hot_cache_rdata : M_AXI_RDATA
```

所以 hot hit 的意义不是给 dispatch 一个组合 load data，而是把“本来要等 AXI RVALID 的 load”变成“EXU LSU 当前周期可写回的 load”。

### 7.3 LSU Ready 条件

EXU LSU 只在内部状态干净时允许 dispatch 对 load 使用 hot hit:

```text
lsu_hot_cache_ready =
    input_fifo_empty &&
    read_fifo_empty &&
    read_after_write_clear &&
    !M_AXI_RVALID &&
    !atomic_busy &&
    !split_pending_busy &&
    (!valid_op || hot_load_dispatch_hit)
```

这个 ready 条件比较保守。它避免 hot hit 穿过已有 LSU outstanding/read FIFO/write-after-read/atomic/split 状态，从而不改变 LSU 原有顺序和异常语义。

## 8. Store、Atomic 和一致性边界

hot cache 不是通用一致性 cache，因此正确性策略必须保守。

### 8.1 DTCM Only

只有地址落在 DTCM tag 内的访问才 cacheable。外设、CLINT、PLIC、APB、普通 MMIO 等都不会进入 hot cache。

### 8.2 Misaligned 和 Atomic 排除

misaligned load/store 不参与 hot hit/fill。AMO/atomic 会触发 clear。这样避免 split transaction、read-modify-write 和宽度语义进入小缓存一致性问题。

RV64 已在 RTL 里覆盖:

- `LWU`
- `LD`
- `SD`
- 8-byte 对齐检查
- 64-bit read data align/select

是否默认启用 hot cache 是配置策略；RTL 结构本身是 XLEN-generic 的。

### 8.3 Store 处理

store 策略:

- full store: allocate 或覆盖整条 beat。
- partial store hit: 按 byte mask 更新 data RAM。
- partial store miss: clear shadow，避免保留可能被部分写破坏的数据。
- store 与 pending fill 冲突: fill 被抑制，避免旧 read response 覆盖更新后的 store data。

这种策略牺牲了一些命中率，但大幅降低了正确性风险和控制复杂度。

### 8.4 Atomic Clear

atomic request 或 atomic busy 时，不写 hot cache，并清空 dispatch shadow。AMO 的 read-modify-write 顺序由原 LSU atomic 状态机负责，hot cache 不插手。

## 9. 为什么它对时序友好

这个设计避免了两个常见陷阱。

第一，不把 load data 拉回 dispatch/BRU。hit 后的 data 只在 EXU LSU 内部选择，然后沿原 LSU load writeback/bypass 路径前进。dispatch 只看到 tag/valid 和一个 bit 的 hit 控制。

第二，不把 tag compare 放到 LSU late path。tag/valid shadow 在 dispatch，hit 结果随 `dispatch_pipe` 打拍进入 EXU。EXU LSU 的 data RAM 是 data-only，不需要在同一阶段再做 tag compare、LSU 队列判断和 branch 特殊控制。

最终关键路径压力从“LSU 数据/控制直接影响 BJP/IFU”变成:

```text
dispatch tag compare -> pipe bit -> EXU LSU data select -> normal LSU writeback
```

其中 tag compare 是窄 tag，data select 在 LSU 内局部完成，没有新增跨模块宽数据前递。设计也没有使用 `max_fanout`、`keep` 这类约束属性来强压工具，而是依靠结构分割降低真实路径复杂度。

## 10. 为什么面积可控

面积可控来自四个取舍:

- direct-mapped，而不是 set-associative。
- 深度最多 64 entry。
- dispatch 只存 tag/valid，不存 data。
- EXU data RAM 按 byte 分布式 RAM 推断，不复制 tag compare。

它不是完整 D-cache，因此没有:

- miss refill FSM。
- cache line burst。
- replacement policy。
- dirty bit/writeback。
- 多 master coherency。
- MMIO 属性表。

在当前目标下，这些功能都不能直接减少 CoreMark 的 `q_bjp` 热点，反而会扩大面积和时序风险。

## 11. 性能结果

最终 RV32IM + hot cache depth64 结果:

```text
command:
make coremark ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64

CoreMark        = 304.699687
ticks           = 328258
cycles          = 388912
IPC             = 0.8240
CRC             = 0xe714
TIMED_LOAD_RAW  q_bjp = 6673
```

与 RV32IM baseline 对比:

| 项目 | Baseline | Hot cache depth64 | 变化 |
|---|---:|---:|---:|
| CoreMark | 293.703007 | 304.699687 | +10.996680 |
| ticks | 340563 | 328258 | -12305 |
| cycles | 401220 | 388912 | -12308 |
| IPC | 0.7979 | 0.8240 | +0.0261 |
| TIMED_LOAD_RAW q_bjp | 13806 | 6673 | -7133 |

这个结果说明性能收益和设计目标高度一致: 主要提升来自 load-dependent branch stall 的减少，而不是修改 CoreMark 程序、扩大 BPU，或恢复不真实的同步 RAM fast path。

## 12. 功能验证结果

已记录的 smoke:

```text
rv32ui-p-st_ld PASS, cycle 724
rv32um-p-mul   PASS, cycle 784
```

`rv32ui-p-st_ld` 覆盖 load/store 相关基本正确性，尤其是 store->load 和 load/store 顺序场景。`rv32um-p-mul` 用于防止 LSU hot cache 改动干扰既有 MUL/RAW/bypass 仲裁。

CoreMark CRC:

```text
CRC = 0xe714
```

CoreMark 单 iteration 下看到的 `Errors detected` 是运行时间不足 10 秒的 benchmark 有效性提示，不是 CRC 错误。

## 13. Vivado PPA 结果

完整 alioth_soc `make vivado_alioth_soc` post-route physopt 结果:

```text
u_core = 4314 LUT
WNS    = +0.532 ns
WHS    = +0.072 ns
```

该结果满足当前验收线:

- CoreMark >= 300。
- u_core < 4600 LUT。
- WNS > +0.3 ns。

若按更严格的早期目标 `u_core < 4400 LUT, WNS > +0.65 ns` 衡量，面积满足，WNS 仍差约 `0.118 ns`。后续若重新追求 `+0.65 ns` 以上余量，应在保留当前 hot-cache 结构的基础上继续看 500-path 聚类，而不是把 tag/data 重新合并回 LSU 或恢复 LSU->BRU 组合前递。

## 14. 使用方式

仿真:

```sh
make coremark ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64
make test TEST_PROGRAM_NAME=rv32ui-p-st_ld ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64 DUMPWAVE=0
```

Vivado IP 同步:

```sh
make vivado_alioth_soc_sync_ip ENABLE_LSU_HOT_CACHE=1 LSU_HOT_CACHE_DEPTH=64
```

Vivado GUI/BD:

- `ENABLE_LSU_HOT_CACHE`: hot cache 开关。
- `LSU_HOT_CACHE_DEPTH`: entry 数，RTL 内部上限为 64。

## 15. 设计边界和后续方向

当前 hot cache 应被理解为 workload-guided micro-cache，不是通用 D-cache。后续修改需要保持以下边界:

- 不缓存 DTCM 以外的地址。
- 不让 misaligned/atomic 进入 hot hit/fill。
- 不用未完成的 LSU request 或 AR handshake 提前放行消费者。
- 不把 load data 组合送回 dispatch/HDU/BRU。
- 不把 dispatch tag shadow 和 EXU data RAM 合并成 LSU late hit。
- 不为了提高命中率引入大表、多路组相联或复杂 replacement，除非有 CoreMark/Dhrystone/ISA/PPA 证据。

可继续探索的方向:

- 用 profile 判断 depth 16/32/64 的收益曲线，寻找更低面积的 sweet spot。
- 对 RV64 单独跑 hot cache 后的 CoreMark 和 timed metrics，区分共同 `q_bjp` 收益与 LP64 codegen 开销。
- 在不改变 hit 分阶段的前提下优化 dispatch tag compare fanout。
- 如果 stricter WNS 目标恢复到 `+0.65 ns`，优先分析 full-route 500-path，而不是只看 OOC synth。

## 16. 一句话总结

LSU hot cache 的本质不是“加一个小 D-cache”，而是用非常小的 DTCM 热点数据保持结构，把 CoreMark 中高频 load->branch RAW 从同步 RAM 等待路径转成 EXU-local load hit 路径。dispatch 提前判 tag，EXU LSU 只存 data，二者用一个 pipe bit 和 metadata 解耦，因此能用可控面积和可收敛时序换到超过 10 分的 CoreMark 增益。
