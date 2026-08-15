# AXI-Lite Cache 设计与性能分析报告

## 1. 设计结论

P5 perf、150 MHz 测试配置采用两路 ICache、两路 DCache，并在两侧各配置一级 pingpong 缓冲。Cache 命中数据由同步 BRAM 在地址握手后的下一周期给出，命中 `RVALID` 由 Cache 内部寄存器驱动。

关键结果如下：

| 项目 | 结果 | 目标状态 |
| --- | ---: | --- |
| ICache 总缓存行数 / 路数 / 组数 | 2048 / 2 / 1024 | 配置有效 |
| DCache 总缓存行数 / 路数 / 组数 | 1024 / 2 / 512 | 配置有效 |
| ICache 命中率 | 98.3412% | 高于 96% |
| DCache 命中率 | 99.2355% | 高于 96% |
| ICache 热命中响应 | 1 周期 | 达到要求 |
| DCache 热命中响应 | 1 周期 | 达到要求 |
| CoreMark | 390.234765 | 达到 390+ |
| CoreMark CRC | `e714` | 正确 |
| 150 MHz OOC WNS | `__FINAL_WNS__` | 与无 Cache 的 -0.33 ns 参考对比见第 10 节 |
| ICache LUT | `__ICACHE_LUT__` | 上限 300 LUT |
| DCache LUT | `__DCACHE_LUT__` | 上限 500 LUT |

无 Cache 的 CoreMark 基线为 411.184210，执行时间为 243451 ticks。Cache 配置的分数低 20.949445，比例为 5.094905%，执行时间增加 12948 ticks。390+ 目标已经达到；若严格使用“不超过 20 分”的要求，还差 0.949445 分。

## 2. 参数定义与容量计算

`CACHE_ENTRIES` 表示所有相联路合计的缓存行数，不表示单路深度。组数计算公式为：

```text
CACHE_SET_COUNT = CACHE_ENTRIES / CACHE_WAYS
```

参数约束如下：

| 参数 | 可选值 | 说明 |
| --- | --- | --- |
| `CACHE_WAYS` | 1、2 | 1 表示一路直接相联，2 表示两路组相联 |
| `CACHE_ENTRIES` | 2 到 2048 的二次幂 | 所有路合计的缓存行数 |
| 两路最小容量 | 4 行 | 每路至少包含 2 组 |
| 缓存行大小 | 4 B | P5 使用 32-bit AXI-Lite 数据宽度，每行保存一个数据字 |

容量和地址字段如下：

| Cache | 总缓存行数 | 路数 | 组数 | 数据容量 | 地址字段 |
| --- | ---: | ---: | ---: | ---: | --- |
| ICache | 2048 | 2 | 1024 | 8 KiB | 字节位 `[1:0]`、组索引 `[11:2]`、标签 `[16:12]` |
| DCache | 1024 | 2 | 512 | 4 KiB | 字节位 `[1:0]`、组索引 `[10:2]`、标签 `[15:11]` |

P5 的 ICache 地址范围宽度为 17 bit，DCache 地址范围宽度为 16 bit。高于该范围的地址位用于判断访问是否落入对应的片上存储区。

Make 参数检查、RTL elaboration 检查和 Vivado 批处理参数检查均限制总缓存行数不超过 2048。Vivado GUI 中 ICache 与 DCache 的 `CACHE_ENTRIES` 上限均为 2048，说明文字明确指出该数值是所有路合计的缓存行数。

## 3. 系统位置

```text
IFU M0 读请求
  -> ICache
  -> M0 一级 pingpong 缓冲
  -> AXI-Lite 互连
  -> IMEM / ITCM

LSU M1 读写请求
  -> DCache
  -> M1 一级 pingpong 缓冲
  -> AXI-Lite 互连
  -> DMEM / DTCM / 外设
```

Cache 命中在本地完成，不进入 pingpong 缓冲和 AXI-Lite 互连。未命中、不可缓存访问以及 DCache 写请求进入下游。pingpong 缓冲不判断 Cache 命中，也不改变替换状态。

M0 和 M1 均只使用标准 AXI-Lite 的 AW、W、B、AR、R 通道。接口中没有额外的读命中信号。

## 4. 子模块与功能定义

| 子模块 | 功能 |
| --- | --- |
| `axi_lite_dcache.sv` | 通用 Cache 入口，根据 `ENABLE_CACHE` 和 `READ_ONLY` 选择直通、只读 Cache 或读写 Cache |
| `axi_lite_read_cache.sv` | ICache AXI-Lite 包装，连接只读控制器 |
| `axi_lite_read_cache_ctrl.sv` | ICache 请求队列、命中判断、未命中访问、填充、失效和 LRU 控制 |
| `axi_lite_read_cache_ram.sv` | ICache 两路同步数据 BRAM |
| `axi_lite_read_cache_tag_valid_ram.sv` | ICache 标签、有效位和快速精确目录 |
| `axi_lite_rw_cache.sv` | DCache AXI-Lite 包装，连接读写控制器 |
| `axi_lite_rw_cache_ctrl.sv` | DCache 读写控制、写通、部分字节更新、填充和 LRU 控制 |
| `axi_lite_rw_cache_ram.sv` | DCache 两路同步数据 BRAM，支持逐字节写使能 |
| `axi_lite_rw_cache_tag_valid_ram.sv` | DCache 标签、有效位和快速精确目录 |
| `tag_ram_sync.sv` | 标签与有效位的同步 BRAM 基本单元 |
| `axi_lite_pingpong.sv` | 各 AXI-Lite 通道的两项弹性缓冲，级数支持 0、1、2 |
| `axi_interconnect.sv` | Cache、pingpong 缓冲和片上存储接口的连接与地址选择 |

Cache 关闭时，generate 分支只生成 AXI-Lite 直通连接，不生成 Cache 数据、标签、有效位或替换状态。

## 5. 存储组织

### 5.1 数据和标签 BRAM

最终配置的存储阵列如下：

| 结构 | 每路深度和宽度 | 路数 | 实现类型 |
| --- | --- | ---: | --- |
| ICache 数据 | 1024 x 32 bit | 2 | 同步 BRAM |
| ICache 标签和有效位 | 1024 x 6 bit | 2 | 同步 BRAM |
| DCache 数据 | 512 x 32 bit | 2 | 同步 BRAM |
| DCache 标签和有效位 | 512 x 6 bit | 2 | 同步 BRAM |

数据、完整标签和有效位均采用同步块存储器。每路数据 BRAM 独立读取，地址握手沿同时启动两路读取；下一周期使用已寄存的命中路号选择 32-bit 数据。

### 5.2 快速精确目录

同步标签 BRAM 无法在地址握手沿前给出标签，因此每路另有一份只含标签和有效位的异步快速目录。快速目录与标签 BRAM 在清除和填充时同时写入，用于在 AR 握手沿完成精确命中判断和选路。数据不在该目录中复制。

快速目录采用分布式 RAM：

| 结构 | 规模 |
| --- | --- |
| ICache 快速目录 | 每路 1024 x 6 bit，共两路 |
| DCache 快速目录 | 每路 512 x 6 bit，共两路 |

每次可缓存命中读取后，同步标签 BRAM 的标签和有效位都会与该次查询保存的快速目录内容逐路比较。不一致时，故障状态禁止后续本地命中和填充，访问转由下游存储器完成，直至下一次失效扫描重新建立一致状态。

这种组织同时满足以下条件：数据与完整标签由 BRAM 保存；命中判断在 AR 握手沿完成；命中数据在下一周期由同步数据 BRAM 给出；返回控制不依赖下游 AXI-Lite 响应选择。

## 6. ICache 设计

### 6.1 基本属性

| 属性 | 定义 |
| --- | --- |
| 功能 | 只读指令 Cache |
| 相联度 | 1 路或 2 路可配置，性能配置为 2 路 |
| 缓存行 | 单个 32-bit 指令字，4 B |
| 分配方式 | 读未命中且下游返回 `OKAY` 时填充 |
| 写功能 | 不接受本地写分配 |
| 替换方式 | 无效路优先，两路均有效时使用真 LRU |
| 外部未命中数 | 一次一笔 |
| 输入请求队列 | 两项 AR FIFO |

### 6.2 一周期命中响应

周期 N 的 AR 握手前，快速目录根据请求组索引给出两路标签和有效位。控制器比较标签并选择命中路。在周期 N 的上升沿：

1. 两路数据 BRAM 读取该组
2. `hit_response_valid_q` 保存命中状态
3. `hit_response_way_q` 保存命中路号

周期 N+1 中，`S_AXI_RVALID` 由 `hit_response_valid_q` 驱动，`S_AXI_RDATA` 从两路 BRAM 输出中按已寄存路号选择。因此命中不会在 AR 握手周期内产生同周期 `RVALID`，而是在下一周期准确返回。

若周期 N+1 的 `RREADY` 为 0，命中有效状态、路号和 BRAM 输出维持不变。若 `RREADY` 为 1，可在该周期接收下一笔热命中地址，实现每周期一笔的持续命中吞吐。

### 6.3 未命中与请求连续处理

两项 AR FIFO 吸收存储器未命中造成的 stall，`ARREADY` 只由 FIFO 计数决定，不含标签比较或下游 AXI-Lite 反馈。

普通未命中可在完成快速目录判断的同一周期发出下游 AR。如果下游 AR 地址通道未完成握手，请求保存在 `miss_ar_q`，接下来再次发出。一次只允许一笔存储器读未命中等待 R 响应。

当一笔未命中返回时，若 FIFO 队首是紧邻的下一字且也未命中，控制器可在该沿直接发出下一笔正常请求。该功能只处理已经由 IFU 提交的请求，不产生额外响应，也不增加存储器侧未完成读请求数。

下游 R 返回 `OKAY` 时，数据写入选定路的数据 BRAM，标签和有效位写入标签 BRAM 与快速目录。错误响应交付给 IFU，但不填充 ICache。

### 6.4 失效处理

M1 对 IMEM / ITCM 地址范围完成 AW 握手时触发 ICache 全部失效。控制器逐组清除两路有效位，避免给 2048 个有效位同时施加复位控制。

失效扫描期间请求仍可访问下游存储器，但不能本地命中或填充。失效发生前已经发出的未命中仍可交付 R 响应，其数据不会再次写入 ICache。

## 7. DCache 设计

### 7.1 基本属性

| 属性 | 定义 |
| --- | --- |
| 功能 | 数据读写 Cache |
| 相联度 | 1 路或 2 路可配置，性能配置为 2 路 |
| 缓存行 | 单个 32-bit 数据字，4 B |
| 读策略 | 读分配 |
| 写策略 | 写通，无脏位 |
| 整字写 | 下游 B 返回 `OKAY` 后可分配或更新缓存行 |
| 部分字节写命中 | 下游 B 返回 `OKAY` 后按 `WSTRB` 合并已有数据 |
| 部分字节写未命中 | 不分配缓存行，避免未知字节被视为有效数据 |
| 替换方式 | 无效路优先，两路均有效时使用真 LRU |
| 外部等待能力 | 最多一笔读未命中和一笔写请求可同时进行 |

### 7.2 一周期读命中响应

DCache 在 AR 握手沿完成快速目录标签比较、命中路保存和两路数据 BRAM 读取。下一周期由本地命中寄存器驱动 `RVALID`，由已寄存路号选择 BRAM 数据。

该行为与 ICache 相同：周期 N 完成 AR 握手，周期 N+1 给出 `RVALID` 和数据。定向仿真同时检查了同周期无 `RVALID`、下一周期有 `RVALID`、热命中不发出下游 AR，以及 R 通道 stall 时响应内容稳定。

### 7.3 读未命中

读未命中地址、保护位、组索引、标签和填充路保存在本地寄存器，再由寄存器驱动下游 AR。下游 R 响应先进入本地响应寄存器；`OKAY` 数据再进入填充寄存器，下一沿同时写数据 BRAM、标签 BRAM 与快速目录。

填充与写更新同时等待时，读填充优先，写更新在下一周期执行。这样两类写入不会同时驱动同一个 BRAM 写端口。

### 7.4 写通处理

AW 和 W 是独立 AXI-Lite 通道。DCache 分别保存 AW 地址与保护位、W 数据与字节使能，并独立向下游发出。B 响应只有在 AW、W 均完成下游握手且写标签检查结束后才会接收。

写请求的标签检查占用快速目录的一个周期，该周期暂停接收 AR。AW 和 W 发出后，读命中不需要等待 B 响应，可继续完成。这样避免用写响应状态串行限制全部读访问。

缓存内容只在下游 B 返回 `OKAY` 后更新。错误写响应不会改变标签、有效位或数据。整字写允许选择无效路或 LRU 路；部分字节写只有精确命中时才更新该行。

## 8. 两路替换算法

每组保存一位 `replacement_way_q`，表示两路都有效时下一次应替换的路。

选择顺序为：

1. 路 0 无效时选择路 0
2. 路 1 无效时选择路 1
3. 两路均有效时选择 `replacement_way_q`

命中、读填充或成功写更新某一路后，`replacement_way_q` 指向另一路。因此下一次冲突填充会替换较早访问的一路。一路配置不生成有效的路选择操作，索引直接选择唯一缓存行。

## 9. AXI-Lite 与 pingpong 缓冲

每个 AXI-Lite 通道遵守独立的 valid/ready 握手：

- AR 和 R 独立
- AW、W、B 独立
- AW 与 W 可以以任意先后顺序到达
- valid 在 ready 前持续有效
- R 和 B 在上游未接收时维持响应内容

pingpong 缓冲的每一级包含两个存储位置。性能配置对 M0 和 M1 都使用一级，`FALL_THROUGH=1`。空缓冲时请求可直接通过；发生下游 stall 时请求被本地寄存，避免 READY 反馈穿过多级互连。

pingpong 缓冲不使用全局读写串行控制。各通道由自身容量和握手状态决定是否接收请求，不额外等待另一通道完成。

## 10. 时序分析

### 10.1 测试配置

```text
器件：xc7a200tfbg484-3
流水线：P5 perf
目标频率：150 MHz
时钟周期：6.666667 ns
综合策略：Flow_AreaOptimized_high / AreaOptimized_high
ICache：ENABLE=1, CACHE_ENTRIES=2048, CACHE_WAYS=2
DCache：ENABLE=1, CACHE_ENTRIES=1024, CACHE_WAYS=2
M0 pingpong：STAGES=1, FALL_THROUGH=1
M1 pingpong：STAGES=1, FALL_THROUGH=1
```

### 10.2 关键时序边界

Cache 相关时序采用以下边界：

- 命中 `RVALID` 由 Cache 内部触发器驱动，不由 BRAM 标签输出或下游 R 通道直接驱动
- 命中路号在 AR 握手沿寄存，返回周期只执行两路 BRAM 数据选择
- DCache 未命中 AR 由本地地址寄存器驱动
- DCache 下游 R 和 B 响应先进入本地寄存器
- AW 与 W 的上游 READY 只依赖各自输入寄存器是否可接收
- ICache 的 `ARREADY` 只依赖两项 FIFO 计数
- pingpong 缓冲在 stall 时保存请求，避免 READY 反馈跨越互连

### 10.3 综合结果

150 MHz OOC 综合结果：

| 指标 | 结果 |
| --- | ---: |
| WNS | `__FINAL_WNS__` |
| TNS | `__FINAL_TNS__` |
| 失败端点 | `__FINAL_FAIL_ENDPOINTS__` |
| 无 Cache 参考 WNS | -0.33 ns |

`__FINAL_WORST_PATH__`

## 11. 面积分析

层次资源结果如下：

| 模块 | LUT | FF | RAMB36 | RAMB18 | 面积限制 |
| --- | ---: | ---: | ---: | ---: | ---: |
| ICache | `__ICACHE_LUT__` | `__ICACHE_FF__` | `__ICACHE_RAMB36__` | `__ICACHE_RAMB18__` | 300 LUT |
| DCache | `__DCACHE_LUT__` | `__DCACHE_FF__` | `__DCACHE_RAMB36__` | `__DCACHE_RAMB18__` | 500 LUT |

ICache 的两路 1024 x 32 数据表各使用一个 RAMB36，两路 1024 x 6 标签有效位表各使用一个 RAMB18。DCache 的两路 512 x 32 数据表和两路 512 x 6 标签有效位表各使用一个 RAMB18。

快速目录和 LRU 位使用分布式 RAM。它们只保存标签、有效位和下一替换路，不复制 32-bit 指令或数据。

## 12. CoreMark 与命中率

### 12.1 结果

| 配置 | CoreMark | ticks | 最终 CRC |
| --- | ---: | ---: | --- |
| 无 Cache 基线 | 411.184210 | 243451 | `e714` |
| ICache 2048/2 + DCache 1024/2 + 双侧一级 pingpong | 390.234765 | 256399 | `e714` |

列表、矩阵、状态和最终 CRC 均符合 CoreMark 参考值。单次迭代输出中的运行时长提示不是计算错误。

### 12.2 Cache 统计

| Cache | 可缓存读请求 | 命中 | 未命中 | 不可缓存读 | 命中率 |
| --- | ---: | ---: | ---: | ---: | ---: |
| ICache | 249286 | 245151 | 4135 | 0 | 98.3412% |
| DCache | 19491 | 19342 | 149 | 231 | 99.2355% |

ICache 的 4135 次未命中中，有 3633 次请求地址紧邻上次未命中地址，1673 次在前一笔返回沿直接接续下游 AR。DCache 的可缓存读未命中只有 149 次，表明两路 512 组容量足以覆盖 CoreMark 的主要数据访问集合。

相对无 Cache 基线增加的 ticks 主要来自初始有效位清除、ICache 未命中、DCache 写通，以及未命中响应和 BRAM 填充所需周期。热命中均为一周期，不存在额外的第二级命中寄存响应。

## 13. 验证内容

定向用例 `5002 p5/module/directed/axi_buffer_cache` 覆盖以下功能：

- ICache 与 DCache 的冷未命中和热命中
- AR 握手后严格一周期返回
- 热命中不发出下游 AR
- R 通道 stall 时数据与响应稳定
- 两路相同组索引并存
- 真 LRU 替换
- ICache 失效扫描
- 未命中等待期间失效时禁止旧数据重新填充
- DCache 写通
- 部分字节写命中合并
- 错误读写响应不填充或更新 Cache
- 缓存地址范围外访问直通
- Cache 关闭时的标准 AXI-Lite 直通

参数检查覆盖 1 路、2 路、2048 总缓存行数，以及两路容量小于 4 行的拒绝情况。源代码检查确认 Cache 与处理器核之间只存在标准 AXI-Lite 信号。

## 14. 推荐配置

性能测试使用以下关键参数：

```sh
make coremark \
  PIPELINE_STAGES=5 PIPELINE_TARGET_CLK_MHZ=150 \
  ENABLE_ICACHE=1 ICACHE_ENTRIES=2048 ICACHE_WAYS=2 \
  ENABLE_DCACHE=1 DCACHE_ENTRIES=1024 DCACHE_WAYS=2 \
  M0_AXI_PINGPONG_STAGES=1 M0_AXI_PINGPONG_FALL_THROUGH=1 \
  M1_AXI_PINGPONG_STAGES=1 M1_AXI_PINGPONG_FALL_THROUGH=1
```

GUI 中的 `ICACHE_ENTRIES=2048` 表示两路合计 2048 行，即每路 1024 组；`DCACHE_ENTRIES=1024` 表示两路合计 1024 行，即每路 512 组。选择一路时，组数与 `CACHE_ENTRIES` 相等。

## 15. 设计边界

- 缓存行固定为一个 AXI 数据字，不执行 burst 整行填充
- ICache 一次等待一笔存储器未命中，前端使用两项 AR FIFO
- DCache 一次等待一笔读未命中，并允许一笔写请求独立进行
- DCache 使用写通方式，没有脏位和写回过程
- ICache 通过 M1 写 IMEM / ITCM 的 AW 握手触发全部失效
- DCache 假定 DMEM / DTCM 写访问均经过 M1；若存在其他写端，需要额外失效输入或关闭 DCache
- 快速目录保存精确标签与有效位，任何 BRAM 校验不一致都会关闭本地命中，避免返回错误数据
