# Alkaid 缓存设计说明

本文说明当前 RTL 中的三类缓存结构、访问流程、失效条件和配置边界。本文以 deps/hardware-level/src/alkaid/rtl/ 下的实现为准，不将早期试验方案或历史性能记录视为当前设计的一部分。

## 1. 设计范围与结论

当前设计没有一个统一的多级缓存层次，而是包含三项可以分别关闭的局部优化：

| 结构 | 服务对象 | 存放位置 | 默认状态 | 主要目的 |
| --- | --- | --- | --- | --- |
| ICache | IFU 的 M0 只读 AXI-Lite 访问 | axi_interconnect 内 | 关闭 | 复用 IMEM 或 ITCM 中重复读取的指令字 |
| DCache | LSU 的 M1 读写 AXI-Lite 访问 | axi_interconnect 内 | 关闭 | 复用 DMEM 或 DTCM 中重复读取的数据字，并在写入时保持本地副本正确 |
| LSU 热点缓存 | 已发射的、对齐的 DTCM load | Dispatch 和 EXU LSU 之间 | 关闭 | 在 LSU 空闲时直接给出近期 DTCM 数据，减少 load 等待普通 AXI 读返回的次数 |

这三项结构彼此独立。ICache 和 DCache 位于 CPU 核外的 AXI-Lite 入口处，属于总线访问前端；LSU 热点缓存位于 CPU 核内，专门缩短部分 DTCM load 的完成路径。它们可以同时启用，但不共享标签、有效位或替换状态。

当前默认配置关闭三项缓存功能。因此，默认的 M0 与 M1 请求只经过各自可选的 AXI 乒乓缓冲，再进入互连。开启缓存后，CPU 核的 M0/M1 端口定义不变。

## 2. 系统位置与访问范围

整体位置如下。

    IFU 的 M0 读请求
      → 可选 ICache
      → 可选 M0 AXI 乒乓缓冲
      → axi_interconnect 的地址选择与 IMEM/ITCM

    LSU 的 M1 读写请求
      → 可选 DCache
      → 可选 M1 AXI 乒乓缓冲
      → axi_interconnect 的地址选择与 DMEM/DTCM、APB、CLINT、PLIC、调试模块

    Dispatch 的 DTCM load 地址与标签查询
      → dispatch_pipe 中的命中位和路号
      → EXU LSU 的热点数据阵列
      → 原有的 LSU 写回和 EXU 局部旁路

ICache 只把 IMEM 或 ITCM 地址范围内的 M0 读请求写入本地表项。DCache 只把 DMEM 或 DTCM 地址范围内的 M1 读写请求写入本地表项。其他 M1 访问，包括 IMEM、APB、CLINT、PLIC、调试模块和未落入 DMEM/DTCM 范围的地址，仍然按普通 AXI-Lite 事务完成。

在没有额外地址定义时，配置文件给出的默认范围为：

| 存储器 | 基地址 | 地址宽度 | 默认容量 |
| --- | --- | ---: | ---: |
| ITCM | 0x8000_0000 | 17 | 128 KiB |
| DTCM | 0x8010_0000 | 16 | 64 KiB |

axi_interconnect 会优先使用 IMEM_BASE_ADDR、IMEM_ADDR_WIDTH、DMEM_BASE_ADDR 和 DMEM_ADDR_WIDTH。未提供这些定义时，模块才使用上表对应的 ITCM 与 DTCM 定义。因此，缓存的实际地址范围应以当前构建传入的宏为准。

## 3. 配置参数与组合关系

| 参数 | 默认值 | 作用 |
| --- | ---: | --- |
| ENABLE_ICACHE | 0 | 生成或移除 M0 侧只读 ICache |
| ICACHE_ENTRIES | 64 | ICache 表项数 |
| ENABLE_DCACHE | 0 | 生成或移除 M1 侧读写 DCache |
| DCACHE_ENTRIES | 64 | DCache 表项数 |
| ENABLE_LSU_HOT_CACHE | 0 | 生成或移除 Dispatch 与 EXU LSU 内的热点缓存结构 |
| LSU_HOT_CACHE_DEPTH | 2 | 热点缓存全部表项数 |
| LSU_HOT_CACHE_WAYS | 1 | 热点缓存的路数，请求值小于 2 时为单路，否则为双路 |
| M0_AXI_PINGPONG_STAGES | 0 | M0 入口的两项弹性缓冲级数，与 ICache 独立 |
| M1_AXI_PINGPONG_STAGES | 0 | M1 入口的两项弹性缓冲级数，与 DCache 独立 |

ICache、DCache 和两个乒乓缓冲开关互不隐含。设置 M0_AXI_PINGPONG_STAGES 不会开启 ICache，设置 M1_AXI_PINGPONG_STAGES 也不会开启 DCache。

SoC 顶层还依据 M1 的配置决定是否允许固定的一拍 DTCM load 前瞻：

    ENABLE_DTCM_LOAD_LOOKAHEAD =
        M1_AXI_PINGPONG_STAGES 等于 0，且 ENABLE_DCACHE 等于 0

只要启用 M1 乒乓缓冲或 DCache，DTCM 读返回就不再被 CPU 核当作固定一拍事件。此时依赖该 load 的指令必须等待普通 LSU 完成信号。这条规则避免相关指令在数据尚未返回时读取错误值。

## 4. AXI-Lite 入口缓存的共同组织

### 4.1 表项格式与地址拆分

ICache 和 DCache 都使用每个表项保存一个 AXI 数据字的组织方式，不使用多字缓存行，也不发出整行填充请求。RV32 构建中一个表项的数据宽度通常为 32 位，RV64 构建中通常为 64 位，具体宽度由 C_AXI_DATA_WIDTH 决定。

每个表项包含以下内容：

| 内容 | 作用 |
| --- | --- |
| cache_data_q | 保存一个 AXI 数据字 |
| cache_tag_q | 保存该数据字所在地址范围的高位标签 |
| cache_valid_q | 指出该表项中的标签和数据是否可用于命中 |

地址按以下方式拆分：

    字节偏移 = 地址最低的 log2 每字节数 位
    索引 = 字节偏移之上的 log2 表项数 位
    标签 = 缓存地址范围内、索引之上的其余地址位
    可缓存判断 = 地址范围以上的高位等于缓存基地址的相同高位

因此，ICache 与 DCache 均为单路、直接索引结构。同一索引只能保存一个标签；新填充或完整字写入会覆盖该索引原有内容。CACHE_ENTRIES 必须是大于等于 2 的二的幂。RTL 的检查不限定最大表项数，但表项数会直接增加数据、标签和比较逻辑的资源占用。

#### 外部缓存的关键参数

| 项目 | ICache | DCache |
| --- | --- | --- |
| 服务地址范围 | IMEM 或 ITCM | DMEM 或 DTCM |
| 表项数 | ICACHE_ENTRIES，默认 64 | DCACHE_ENTRIES，默认 64 |
| 组数 | 等于表项数 | 等于表项数 |
| 每组路数 | 1 路 | 1 路 |
| 组织方式 | 单路直接索引 | 单路直接索引 |
| 块大小 | 一个 C_AXI_DATA_WIDTH 数据字 | 一个 C_AXI_DATA_WIDTH 数据字 |
| 默认 RV32 块大小 | 4 字节 | 4 字节 |
| RV64 块大小 | 8 字节 | 8 字节 |
| 数据容量 | 表项数乘以块大小 | 表项数乘以块大小 |
| 读未命中分配 | 成功读返回覆盖对应索引 | 成功读返回覆盖对应索引 |
| 写未命中分配 | 不适用，M0 没有写通道 | 仅完整字成功写入分配，部分字节写入不分配 |
| 冲突替换 | 新标签覆盖同一索引的旧表项 | 新标签或完整字写入覆盖同一索引的旧表项 |

外部缓存没有多路组相联结构，也没有 LRU、随机或 FIFO 替换状态。单路结构中，索引本身唯一决定表项位置；两个不同标签落在同一索引时，后到的成功填充或完整字写入直接取代原表项。

在默认 RV32、默认地址宽度、表项数为 64 且缓存已启用的情况下，几何参数如下。数据容量只统计数据字，不包含标签、有效位、请求 FIFO 和返回寄存器。

| 结构 | 地址宽度 | 字节偏移 | 索引位数 | 标签位数 | 数据容量 |
| --- | ---: | ---: | ---: | ---: | ---: |
| ICache | 17 位 ITCM 范围 | 2 | 6 | 9 | 256 字节 |
| DCache | 16 位 DTCM 范围 | 2 | 6 | 8 | 256 字节 |

例如，默认 ICache 的一个请求地址以低 2 位选中 4 字节内的字节位置，以其后的 6 位选择 64 个表项之一，再用 9 位标签判断该表项是否属于当前指令存储器地址。DCache 使用相同索引宽度，但默认 DTCM 地址范围较小，因此标签为 8 位。

### 4.2 读请求与读返回

读缓存不会把 AR 通道的输入直接组合到 R 通道输出。无论命中还是未命中，返回数据都会先保存到 response_data_q、response_resp_q 和 response_valid_q，再向上游给出 RVALID。这个寄存器边界使 AR 到 R 没有同拍组合返回。

当地址命中时，模块从 cache_data_q 读出数据，并在下一个时钟沿将数据和 OKAY 响应写入返回寄存器。当地址未命中、地址不属于缓存范围，或 invalidate_i 有效时，模块向下游发出 AR 请求，并保存本次请求的可缓存标志、索引和标签。下游 R 通道返回后，模块总会把该返回交给上游；只有同时满足下列条件时，返回数据才会写入缓存：

* 本次请求属于缓存地址范围
* 返回响应为 OKAY
* 请求发出后没有发生 invalidate_i

已发出的未命中请求尚未返回时，后来的本地命中不会越过它直接返回。该限制保持 AXI-Lite 读返回与 AR 请求的先后顺序一致。

### 4.3 单未命中实现与可选双未命中实现

axi_lite_read_cache_single 是当前 ICache 使用的读缓存实现。该模块具有两项 AR 请求 FIFO，FIFO 保存 ARADDR 和 ARPROT。FIFO 用于吸收下游 ARREADY 暂时拉低或已有未命中尚未结束时的新读请求，但模块同一时刻只允许一笔外部读未命中。

axi_lite_read_cache_overlap 是另一种可复用实现。它可记录两笔已发出的读未命中，并按发出顺序保存两笔索引、标签和失效标志。AXI-Lite 从端按顺序返回 R 通道数据，因此队首记录始终对应当前返回。该实现同样不允许命中越过已发出的未命中。

当前 axi_interconnect 实例化 ICache 时没有传入 ENABLE_READ_MISS_OVERLAP，因而采用默认值 0，即当前 SoC 中实际生成的是单未命中实现。DCache 使用独立的读写缓存实现，也只保留一笔读未命中。

### 4.4 响应延迟的定义和数值

本节以 AXI 时钟沿定义延迟。设上游 AR 在时钟沿 N 完成握手，且上游 RREADY 始终为 1。这里的响应延迟指从该 AR 握手到对应 R 握手之间经过的时钟周期数，而不是 RVALID 在时钟沿之后出现的组合时间。

| 场景 | 最早上游 R 握手 | 缓存带来的固定延迟 | 说明 |
| --- | --- | ---: | --- |
| ICache 本地命中 | N+1 | 1 周期 | 命中数据在 N 时钟沿写入 response 寄存器，RVALID 在该时钟沿之后有效，最早在 N+1 完成 R 握手 |
| DCache 本地命中 | N+1 | 1 周期 | 与 ICache 相同，读命中经过 response 寄存器返回 |
| ICache 或 DCache 未命中 | N+s+L+1 | 1 周期 | s 为该请求经过的 AXI 乒乓缓冲级数，L 为下游从 AR 握手到 R 握手的实际周期数 |
| LSU 热点缓存命中 | 当前 EXU LSU 执行周期 | 0 周期 | 热点数据阵列直接送入 LSU 的 load 格式化与写回选择，不经过 AXI AR/R 和额外返回寄存器 |

未命中时，缓存本身不会在下游 AR 前额外插入寄存器。若 AXI 乒乓缓冲关闭，s 等于 0，上游 AR 与下游 AR 可在 N 的同一时钟沿握手。下游 R 在 N+L 完成握手后，缓存于该时钟沿保存返回数据，上游最早在 N+L+1 完成 R 握手。因此，缓存对未命中的固定代价是下游 R 握手之后的一拍返回寄存器。

M0_AXI_PINGPONG_STAGES 和 M1_AXI_PINGPONG_STAGES 分别可取 0、1、2。每个已启用的乒乓缓冲级保存请求字段，因而在缓冲为空且下游始终 READY 的条件下，每一级会使未命中请求到达下游 AR 的最早时刻延后一拍。当前互连没有传入 RESPONSE_STAGES，R 与 B 的乒乓缓冲级数保持为 0，所以乒乓缓冲不会在返回方向增加固定周期。

上表只描述无排队和无 back-pressure 的最早响应时间。下列情况会增加不固定的等待时间：

* 下游 ARREADY 为低，或下游 RVALID 晚于预期到达
* 只读缓存的两项请求 FIFO 已有等待请求，或者前一笔未命中尚未返回
* 上游 RREADY 为低，导致 response 寄存器保持有效，后续读请求不能按最早时刻完成
* DCache 已保存 AW 或 W，或者正在等待 B 响应，导致新的 AR 被读写互斥规则阻止
* LSU 热点缓存的输入 FIFO、读 FIFO、写 FIFO、原子状态或拆分访存状态不满足直接服务条件，此时命中候选退回普通 AXI 读

DCache 的 B 响应不使用 response 寄存器。地址和数据都已保存后，S_AXI_BVALID 直接由 M_AXI_BVALID 给出，并由上游 BREADY 反向控制 M_AXI_BREADY。因此，在 AW/W 已经抵达 DCache 且上游 BREADY 为 1 的前提下，下游 B 握手与上游 B 握手可以发生在同一个时钟沿；DCache 不在 B 返回方向增加固定周期。

### 4.5 缓存是否使用 BRAM

当前 RTL 没有把任何缓存数据阵列指定为块 RAM。ICache 和 LSU 热点缓存明确要求使用分布式 RAM，DCache 没有指定存储资源类型。因此，不能把设计报告中出现的 RAMB36 数量当作缓存使用 BRAM 的证据；这些 RAMB36 主要来自 ITCM 和 DTCM 的存储器实现。

| 缓存结构 | 数据与标签阵列的 RTL 指定 | 当前应如何理解 |
| --- | --- | --- |
| 当前 ICache | axi_lite_read_cache_single 的 cache_data_q 和 cache_tag_q 使用 ram_style = distributed | Vivado 按分布式 RAM 请求实现，不使用 BRAM |
| 可选双未命中只读缓存 | axi_lite_read_cache_overlap 的数据和标签也使用 ram_style = distributed | 该结构当前未在 SoC 中生成，启用后同样请求分布式 RAM |
| DCache | axi_lite_cache_rw 的 cache_data_q 和 cache_tag_q 没有 ram_style = block 或 ram_style = distributed | RTL 不承诺使用 BRAM，最终资源类型必须以当前参数下的综合报告为准 |
| LSU 热点缓存数据 | exu_lsu 的每字节 hot_data_byte 使用 ram_style = distributed | 使用分布式 RAM，不使用 BRAM |
| LSU 热点缓存标签 | dispatch 的 hot_tag0、hot_tag1 和前递查询标签副本均使用 ram_style = distributed | 使用分布式 RAM，不使用 BRAM |

ICache 的有效位、DCache 的有效位、LSU 热点缓存的有效位和双路替换位都是小型寄存器数组，不是 BRAM。读缓存的请求 FIFO、返回寄存器和 DCache 的 AW/W 保存寄存器同样由触发器实现。

DCache 的数组没有资源属性，并且当前读命中和部分字节写都直接按索引读取数组。综合工具可能依据目标器件、CACHE_ENTRIES、数据宽度和读写结构选用分布式 RAM 或寄存器实现。除非 RTL 明确加入 ram_style = block 并配合适合块 RAM 的读口时序，否则不能承诺 DCache 会使用 BRAM。

u_imem 和 u_dmem 是缓存之后的实际指令和数据存储器，不是 ICache 或 DCache 的表项。它们使用 gnrl_ram_pseudo_dual 中 ram_style = block 的存储阵列，因此在容量满足器件要求时会请求块 RAM。检查缓存资源时，应按层次分别查看 axi_lite_read_cache_single、axi_lite_cache_rw、dispatch、exu_lsu 与 u_imem、u_dmem，避免将存储器本体的 BRAM 计入缓存。

要确认一次具体构建的最终结果，应在综合后的层次资源报告中分别查看 LUTRAM、FF、RAMB18 和 RAMB36。这个检查必须使用与 ENABLE_ICACHE、ICACHE_ENTRIES、ENABLE_DCACHE、DCACHE_ENTRIES、ENABLE_LSU_HOT_CACHE、LSU_HOT_CACHE_DEPTH、LSU_HOT_CACHE_WAYS 相同的参数；仅从 RTL 或其他参数组合的报告不能得出该构建的资源结论。

## 5. ICache 设计

### 5.1 位置与数据流

当 ENABLE_ICACHE 为 1 时，axi_interconnect 在 M0 与 M0 乒乓缓冲之间插入 axi_lite_cache，并固定以下选择：

| 选择 | 固定值 | 原因 |
| --- | ---: | --- |
| ENABLE_CACHE | 1 | 该生成分支只在 ICache 已启用时出现 |
| READ_ONLY | 1 | M0 是 IFU 的只读主端 |
| CACHE_ENTRIES | ICACHE_ENTRIES | 由顶层参数控制容量 |
| CACHE_ADDR_WIDTH | IMEM_ADDR_WIDTH_L | 只缓存 IMEM 或 ITCM 范围 |
| CACHE_BASE_ADDR | IMEM_BASE_ADDR_L | 使用当前指令存储器基地址 |

M0 没有写通道。通用缓存包装模块仍保留完整的 AXI-Lite 端口，但 ICache 实例将写侧输入固定为无效，真正参与缓存的只有 AR 和 R 通道。

ICache 命中时不向 M0 之后的乒乓缓冲和互连发出 AR 请求。ICache 未命中时，AR 请求经过可选 M0 乒乓缓冲后进入互连；返回的单个指令字先交给 ICache，再返回 IFU，并在条件允许时填充 ICache。

### 5.2 指令存储器写入与全表失效

ICache 的 invalidate_i 由 M1 向指令存储器范围发出的写地址握手产生。判断条件精确为：m1_fabric_axi_awvalid 与 m1_fabric_axi_awready 同时为 1，且写地址落在 IMEM 或 ITCM 范围。

这里的 m1_fabric 端口位于 M1 的 DCache 和乒乓缓冲之后，因此它表示该 AW 请求已经进入互连的实际握手点。此时 ICache 会执行以下动作：

1. 立即禁止本拍查询命中
2. 在时钟沿清零全部 cache_valid_q 位
3. 仍让已经发出的读请求完成并把返回送给 IFU
4. 标记失效期间仍在等待的未命中，使该返回不能重新填入缓存

这项措施处理 CPU 经 M1 修改指令存储器的情况。它不侦测绕开 M1 的外部写入，例如独立 DMA 或调试主端直接改写 IMEM。若系统存在这类写入者，应在写入前后关闭 ICache，或补充与该写入路径相连的失效控制。

### 5.3 ICache 的时序特征

ICache 为命中路径增加一个寄存器化的 R 返回步骤，不能将命中数据在 AR 握手的同一拍送回 IFU。其收益来自减少到 IMEM 或 ITCM 的外部 AXI-Lite 读次数，而不是形成零周期取指。

当 M0 乒乓缓冲也启用时，未命中请求还会经过该缓冲；命中请求不经过该缓冲。是否启用两项功能需要依据完整系统的指令存储器延迟、访问重复程度和实现报告决定。

## 6. DCache 设计

### 6.1 位置与写策略

axi_interconnect 始终实例化 M1 的 axi_lite_cache 包装模块，并把 READ_ONLY 固定为 0。ENABLE_DCACHE 为 0 时，包装模块把 AW、W、B、AR 和 R 通道全部直接连接；ENABLE_DCACHE 为 1 时，包装模块生成 axi_lite_cache_rw。

DCache 对 DMEM 或 DTCM 范围采用直写策略：写请求仍会下传到存储器，从不只修改本地副本。模块只在下游 B 通道返回 OKAY 后更新或清除相应的本地表项。

### 6.2 读流程

DCache 对每次 AR 请求依次检查地址范围、有效位和标签：

* 读命中时，DCache 把本地数据写入 R 返回寄存器，并返回 OKAY
* 读未命中时，DCache 向下游发出 AR，请求返回后再写入 R 返回寄存器
* 属于 DMEM 或 DTCM 范围的成功读未命中会填充 cache_data_q、cache_tag_q 和 cache_valid_q
* 不属于该范围的读请求仍由 DCache 转发，但返回不会填入任何表项

读返回寄存器尚未释放时，DCache 不接受新的读请求，即使上游在同一拍拉高 RREADY。这样保留了当前读事务与下一次读事务之间的明确寄存器边界。

### 6.3 写流程

AXI-Lite 允许 AW 与 W 在不同时钟周期握手。DCache 因此用 aw_addr_q 保存写地址，用 w_data_q 和 w_strb_q 保存写数据与字节写使能。只有地址和数据均已被下游接收后，模块才把 B 通道响应交给上游。

写完成后的本地处理如下：

| 写入情形 | B 响应为 OKAY 时的本地处理 | B 响应非 OKAY 时的本地处理 |
| --- | --- | --- |
| 完整字写入，地址在 DMEM/DTCM 范围 | 写入标签和完整数据，并置有效位 | 若该表项原本标签匹配，则清除有效位 |
| 部分字节写入，地址在 DMEM/DTCM 范围且标签匹配 | 只按 WSTRB 指定的字节更新 cache_data_q | 若标签匹配，则清除有效位 |
| 部分字节写入，地址在 DMEM/DTCM 范围但标签不匹配 | 不分配新表项，原索引的有效位保持为无效 | 不改变无效状态 |
| 地址不在 DMEM/DTCM 范围 | 不修改 DCache | 不修改 DCache |

完整字写入能够分配表项，因为写数据包含整个 AXI 数据字。部分字写未命中时，模块不知道未写入字节的正确值，所以不会建立一个包含未知字节的新表项。

### 6.4 读写互斥与一致性边界

当前读写 DCache 不让读请求与写请求并行启动：

* 已有读未命中或 R 返回寄存器有效时，AW 和 W 的 READY 维持为低
* 已保存 AW 或 W、或者上游正在请求写入时，新的 AR 不会启动
* 当前写事务的 B 响应未被上游接收前，下一笔写事务不能占用保存寄存器

这项互斥避免读填充与存储更新交叉发生，也使 AXI-Lite 地址和返回的对应关系保持简单。

当前 SoC 将 DCache 的 invalidate_i 固定为 0。因而 DCache 假定 DMEM 或 DTCM 的写入都经由 M1 完成。如果外部 DMA、调试主端或其他总线主端可以直接写 DTCM，而 DCache 同时开启，DCache 可能保留旧数据；此类系统应保持 ENABLE_DCACHE 为 0，或在 RTL 中补充可靠的失效输入。

## 7. LSU 热点缓存设计

### 7.1 目标与结构边界

LSU 热点缓存不是通用 DCache，也不负责提高所有 load 的并行度。它只服务近期访问过的、对齐的 DTCM load。命中时，LSU 不再发出普通 AXI AR 请求，而是在 EXU 内部读取小型数据阵列，并走现有 load 写回和 EXU 局部旁路。

该结构被拆分在两个位置：

| 位置 | 保存内容 | 作用 |
| --- | --- | --- |
| Dispatch | 每组每路的有效位和标签 | 在指令进入 EXU 前判断地址是否命中，并选出路号 |
| dispatch_pipe | 命中位、路号和冲突取消条件 | 让命中判断随访存指令进入 EXU |
| EXU LSU | 按字节保存的热点数据阵列和双路替换位 | 提供命中数据，处理填充、完整字存储和清除 |

Dispatch 不保存热点数据，EXU LSU 也不在命中路径重新比较标签。宽数据始终留在 LSU 内部，命中数据不会返回 Dispatch 参与分支比较。

### 7.2 容量、路数和地址组织

LSU_HOT_CACHE_DEPTH 的请求值会归整为 1、2、4、8、16、32、64 或 128。小于 1 的值按 1 处理，大于 64 的值按 128 处理。LSU_HOT_CACHE_WAYS 小于 2 时使用单路，其他值使用双路；当总深度为 1 时强制使用单路。

组数等于总表项数除以路数。对一个 DTCM 地址，模块先去掉一个 AXI 数据字内的字节偏移，再取低位作为组索引，剩余的 DTCM 内地址位作为标签。地址高位还必须匹配 DTCM_BASE_ADDR 所在的 DTCM 范围。

单路配置中，一个组只有一个表项。双路配置中，一个组有两个表项，并使用每组一个 hot_victim_way 位记录下一次分配应选择的路。完整填充或命中读取后，该位改为另一条路，使最近访问的路不成为下一次优先替换对象。

热点缓存的关键参数如下。这里的块仍然是一个 AXI 数据字；按字节保存只是为了让存储掩码能分别写入字内的每个字节，并不把一个表项拆成多个缓存块。

| 项目 | 单路配置 | 双路配置 |
| --- | --- | --- |
| 总表项数 | LSU_HOT_CACHE_DEPTH 归整后的值 | LSU_HOT_CACHE_DEPTH 归整后的值 |
| 每组路数 | 1 路 | 2 路 |
| 组数 | 总表项数 | 总表项数除以 2 |
| 组织方式 | 单路直接索引 | 两路组相联 |
| 块大小 | 一个 BUS_DATA_WIDTH 数据字 | 一个 BUS_DATA_WIDTH 数据字 |
| 默认 RV32 块大小 | 4 字节 | 4 字节 |
| RV64 块大小 | 8 字节 | 8 字节 |
| 读未命中分配 | 覆盖当前索引的唯一表项 | 选择 hot_victim_way 指出的路 |
| 完整字存储分配 | 覆盖当前索引的唯一表项 | 选择 hot_victim_way 指出的路 |
| 部分字节或拆分存储 | 清除相关索引，不分配 | 清除相关索引的两路有效位，不分配 |
| 替换记录 | 不需要 | 每组一个 hot_victim_way 位 |

双路热点缓存的 hot_victim_way 是一位最近使用记录。一次命中读取、普通读填充或完整字存储写入某一路后，该位改为另一条路。因此下次发生分配时，模块选择较久未被访问或更新的路。该规则对两路结构足以表示最近使用顺序，不需要额外的多位替换表。

默认 RV32、DTCM 地址宽度为 16 位时，热点缓存的代表性几何参数如下：

| DEPTH | WAYS | 组数 | 索引位数 | 每路标签位数 | 数据容量 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 1 | 2 | 1 | 13 | 8 字节 |
| 64 | 1 | 64 | 6 | 8 | 256 字节 |
| 64 | 2 | 32 | 5 | 9 | 256 字节 |

无论单路还是双路，热点缓存只接受对齐的 DTCM load。DTCM 范围检查位于标签查询之前，因此 APB、CLINT、PLIC、调试模块和其他非 DTCM 访问不占用热点缓存表项。

### 7.3 命中资格与 LSU 就绪条件

Dispatch 会针对寄存器堆读值、当拍写回值、AGU 前递值和等待槽中的地址来源计算 DTCM 地址、索引和标签。只有以下访问能够成为热点缓存候选：

* 指令是 load
* 地址位于 DTCM 范围内，且地址加法未发生范围回绕
* load 按访问宽度自然对齐
* 指令不是 A 扩展的 AMO 操作
* Dispatch 中的标签和有效位查询命中

仅有标签命中仍不足以立即完成。EXU LSU 还要求内部处于可直接服务的状态：输入 FIFO、读 FIFO 和写 FIFO 均为空；没有原子操作；没有拆分访存等待；没有等待写回的拆分 load；并且当前没有中断取消请求。若这些条件之一不满足，LSU 会把该指令按普通 load 执行，继续使用 AXI 读路径。

这种限制保证热点读不会跨越 LSU 已保存的读写事务，也不会穿过原子或拆分访问的控制状态。

### 7.4 命中数据流

热点 load 的数据流如下：

    Dispatch 计算 DTCM 地址、索引和标签
      → Dispatch 标签目录命中，给出命中位和路号
      → dispatch_pipe 将该信息与访存指令一起保存
      → EXU LSU 确认内部 FIFO、原子和拆分状态均允许直接服务
      → 按路号和索引读取 hot_data_byte
      → 根据 load 类型完成符号扩展或零扩展
      → 使用原有 LSU 写回、提交编号和 EXU 局部旁路输出结果

当 lsu_hot_cache_hit 为 1 时，normal_arvalid 的条件会排除该访问，因此该次 load 不会再向 M1 发出普通 AXI AR 请求。热点数据与普通 M_AXI_RDATA 分别在 LSU 内部完成格式化，随后由 current_reg_wdata 选择其中之一。写回目的寄存器、commit_id 和有效位仍使用原有 LSU 通路。

### 7.5 填充、存储和清除

普通非拆分 DTCM 读返回时，LSU 已在读 FIFO 中保存该请求的索引、标签、可缓存标志和候选分配路。若该返回允许填充，M_AXI_RDATA 会写入 EXU LSU 的按字节数据阵列，同时通知 Dispatch 更新相同表项的有效位和标签。

存储操作的处理规则更保守：

| 访问情形 | EXU LSU 数据阵列动作 | Dispatch 标签目录动作 |
| --- | --- | --- |
| DTCM 完整字存储 | 用存储数据覆盖选定表项 | 写入对应标签并置有效位 |
| DTCM 部分字节存储 | 不建立不完整的新数据字 | 清除该索引的有效位 |
| 拆分存储的任一写入 | 不保留可能跨越两个数据字的局部副本 | 清除相关索引的有效位 |
| 普通 DTCM 读返回 | 写入返回数据 | 写入标签并置有效位 |
| 原子请求或原子操作进行中 | 不写入热点数据阵列 | 清除全部有效位 |

完整字存储和普通读返回在同一拍竞争时，存储更新优先。这样旧的读返回不会覆盖已经发生的存储。部分字写和拆分写选择清除而非合并，是因为该热点结构不承担复杂的跨字一致性维护。

热点缓存的完整字存储更新由 LSU 的 AW 握手触发，不等待 M1 的 B 返回；读填充仅依据读 FIFO 记录和 R 通道握手，不检查 M_AXI_RRESP。这与外部 DCache 只在 OKAY 响应后更新不同。当前结构据此假定 DTCM 的正常访问不会返回错误响应；若目标系统可能返回 DTCM 读写错误，应关闭热点缓存或为该结构补充错误响应处理。

### 7.6 标签目录的更新可见性

EXU LSU 通过一组更新事件通知 Dispatch：事件包含待更新或待清除的 DTCM 数据字位置及其路号。Dispatch 先将事件保存一拍，再写入分布式标签 RAM 和有效位。

标签 RAM 的写入需要一个时钟沿。为避免刚填充或刚清除的表项在下一拍查询中仍被视为旧状态，hot_cache_pending_match 会把尚未写入 RAM 的事件叠加到当前查询结果。清除事件遮蔽旧命中；写入事件以新标签替换相同索引、相同路的旧查询结果。

另外，dispatch_pipe 会记录当前访存命令与当拍热点更新是否使用相同索引。存在这种情况时，命令中的热点命中会被保守取消，避免使用可能已经过期的数据。

### 7.7 与外部 DCache 的关系

LSU 热点缓存位于 DCache 之前。普通 DTCM load 会先由 LSU 发起 M1 AR，再由外部 DCache 决定本地命中或向 DMEM/DTCM 发起访问。最终回到 LSU 的 M_AXI_RDATA，无论源自外部 DCache 还是存储器，都可以成为热点缓存的填充数据。

热点缓存命中时则完全绕过外部 DCache，因为 LSU 根本不发出该次 M1 AR。两项缓存没有共享失效控制：DCache 的有效位、标签和数据不会直接改变 LSU 热点缓存，LSU 热点缓存的填充也不会直接改变 DCache。

因此，若 DTCM 可被 M1 之外的主端写入，开启 LSU 热点缓存同样可能读到旧数据。当前 RTL 没有外部 DTCM 写入触发的热点缓存失效端口，应限制外部写入，或在这类系统中关闭 ENABLE_LSU_HOT_CACHE。

## 8. 复位、错误响应和维护限制

各缓存复位时只清除有效位。数据和标签阵列不需要复位，因为有效位为 0 时其中的内容不会被读取为命中结果。全表失效同样只清除有效位。

外部 ICache 与 DCache 只在下游返回 OKAY 时填充或更新。读返回为错误时，错误响应仍会原样返回给请求方，但不会写入缓存。DCache 的写返回为错误时，若本地存在同标签表项，模块会清除该表项，避免继续使用可能与存储器不一致的数据。

当前设计不提供软件可见的缓存维护寄存器，也没有自动侦测 DMA、调试主端或其他外部主端对 IMEM/DTCM 的写入。ICache 仅观察 M1 到指令存储器的 AW 握手；DCache 与 LSU 热点缓存均不观察 M1 之外的写入。系统集成时应据此限制共享写入路径。

## 9. RTL 对应关系

| 文件 | 当前职责 |
| --- | --- |
| rtl/subsys/axi_interconnect.sv | 插入 ICache、DCache 与 M0/M1 乒乓缓冲，并给出 ICache 的 M1 写入失效条件 |
| rtl/subsys/axi_lite_dcache.sv | 在直通、只读缓存和读写缓存之间进行条件生成选择 |
| rtl/subsys/axi_lite_read_cache.sv | 在单未命中与双未命中只读实现之间选择 |
| rtl/subsys/axi_lite_read_cache_single.sv | 当前 ICache 所用的两项请求 FIFO 与单未命中读缓存 |
| rtl/subsys/axi_lite_read_cache_overlap.sv | 可选的双未命中只读缓存实现，当前 SoC 未启用 |
| rtl/subsys/axi_lite_cache_rw.sv | DCache 的直写、读写互斥和部分字节写处理 |
| rtl/core/dispatch.sv | LSU 热点缓存标签目录、命中查询、更新事件旁路和冲突取消 |
| rtl/core/dispatch_pipe.sv | 将热点命中位、路号和冲突条件与访存命令一同保存 |
| rtl/core/exu_lsu.sv | LSU 热点数据阵列、填充、完整字存储、部分字清除和命中写回 |
| rtl/core/hot_cache_pending_match.sv | 将尚未写入标签 RAM 的更新事件叠加到当前命中查询 |
| rtl/core/config.svh | 缓存默认参数和 ITCM/DTCM 地址范围定义 |

## 10. 使用建议

默认配置保持三项缓存关闭，适合验证基础流水线和最小资源配置。若需要评估某项缓存，应只改变与该缓存相关的参数，并同时检查以下项目：

* 指令集与软件回归是否通过
* 自修改代码、调试写入或 DMA 写入是否绕开了当前失效机制
* M1 读返回延迟变化后，依赖 load 的指令是否仍只由普通 LSU 完成信号释放
* 启用组合下的完整实现报告是否满足目标时钟与资源限制

LSU 热点缓存尤其应依据 DTCM 访问重复程度和 load 依赖情况决定是否开启。它的适用目标是短工作集中的对齐 DTCM load，不应用于替代具备共享写入支持、维护指令和完整一致性控制的通用数据缓存。
