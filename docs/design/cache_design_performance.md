# Cache 设计与性能报告

## 设计范围

本设计在 AXI-Lite 主端与 AXI 互连之间插入 ICache、DCache 和可选的 pingpong 缓冲。ICache 服务于 IFU 的取指读请求，DCache 服务于 LSU 的数据读写请求。两个缓存只对各自配置的片上存储地址范围生效，范围外访问仍按 AXI-Lite 请求交给下游。

设计目标是让读命中在本地一拍返回，同时把未命中的下游 AR 地址保存在寄存器中。预测 PC、地址范围判断和标签比较不会延伸到 AXI 互连的 AR 通道。

本报告对应 P5、32 位数据总线、150 MHz OOC 综合条件。综合只执行 IP 的 OOC synthesis，没有执行 Vivado implementation。

## 配置与容量

| 项目 | 当前性能配置 | 说明 |
| --- | --- | --- |
| ICache | ENABLE_ICACHE=1 | IFU 的只读缓存 |
| ICache 组数 | ICACHE_ENTRIES=1024 | 每一路标签表和数据表的深度均为 1024 |
| ICache 路数 | ICACHE_WAYS=2 | 每组保存两条缓存项 |
| ICache 数据容量 | 8 KiB | 1024 组 × 2 路 × 4 字节 |
| DCache | ENABLE_DCACHE=1 | LSU 的读写直写缓存 |
| DCache 项数 | DCACHE_ENTRIES=1024 | 直接索引，共 4 KiB 数据容量 |
| 缓存项大小 | 4 字节 | 每项对应一个 32 位 AXI 数据字 |
| M0 pingpong | 1 级，FALL_THROUGH=1 | ICache 已将未命中 AR 地址寄存 |
| M1 pingpong | 1 级，FALL_THROUGH=1 | 用于性能测试。写通道固定使用非直通方式 |

ICache 的组索引使用地址的低位字索引。两路 ICache 先选择无效路；两路都有效时，替换位指出下一次填充的候选路。每次命中或填充后，替换位改为另一条路，因此两路结构会优先替换较早未访问的一条路。

DCache 是直接索引结构。DCache 使用地址的低位字索引定位缓存项，标签和有效位确认该项是否对应当前读写地址。

ICACHE_ENTRIES 和 DCACHE_ENTRIES 均限制为 2 至 1024 的二次幂。设计没有未命中并发参数，也没有 ENABLE_ICACHE_MISS_OVERLAP 或 ENABLE_MISS_OVERLAP。

## 模块结构

| 模块 | 职责 |
| --- | --- |
| axi_lite_cache | 根据 ENABLE_CACHE 和 READ_ONLY 选择直通、ICache 或 DCache |
| axi_lite_read_cache | ICache 外层接口 |
| axi_lite_read_cache_ctrl | ICache 请求队列、同步查询、单项未命中记录、填充和替换控制 |
| axi_lite_read_cache_ram | ICache 各路的数据 RAM |
| axi_lite_read_cache_tag_valid_ram | ICache 各路的同步标签和有效位 RAM |
| tag_ram_sync | ICache 标签 RAM 使用的同步读写 RAM 单元 |
| axi_lite_cache_rw | DCache 外层接口 |
| axi_lite_cache_rw_ctrl | DCache 的读命中、未命中、直写和失效控制 |
| axi_lite_cache_rw_ram | DCache 的同步数据 RAM |
| axi_lite_cache_rw_tag_valid_ram | DCache 的标签和有效位 RAM |
| axi_lite_pingpong | AXI-Lite 的 AR、AW、W、R、B 通道缓冲 |

控制模块不直接保存整张数据表。数据 RAM 只承担同步读写，标签 RAM 只承担标签和有效位保存。控制模块只保存当前请求、未命中地址、组索引、标签、替换路和握手状态。

## 存储阵列与综合实现

ICache 的每一路数据表是 1024×32 位同步 RAM。两路数据表在 150 MHz OOC 综合中使用 2 个 RAMB36。每一路标签表把标签、有效位和一位奇偶校验位写入同步 RAM，两路标签表使用 2 个 RAMB18。

标签奇偶校验失败时，ICache 将该路按未命中处理。这样，损坏的标签不会与当前地址比较后形成错误命中。

DCache 数据表是 1024×32 位同步 RAM，在 OOC 综合中使用 1 个 RAMB36。DCache 标签表使用 distributed RAM，而不是 BRAM。原因是 S_AXI_READ_HIT_O 需要在 LSU 接收读地址的同一周期给出命中判断，LSU 据此选择固定一拍的本地读返回。若将 DCache 标签改为同步 BRAM，命中判断会额外延后一拍，LSU 的读返回时序将改变。

设计没有调用 xpm_memory。数据 RAM 和 ICache 标签 RAM 均使用一维数组和时钟沿读取的写法，使 Vivado 能识别同步 RAM。DCache 标签 RAM 的异步读取是为 S_AXI_READ_HIT_O 保留的一项有意选择。

| 模块 | 总 LUT | 逻辑 LUT | LUTRAM | FF | RAMB36 | RAMB18 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ICache | 210 | 178 | 32 | 174 | 2 | 2 |
| DCache | 449 | 193 | 256 | 149 | 1 | 0 |

ICache 小于 300 LUT，DCache 小于 500 LUT。DCache 的 256 个 LUTRAM 来自必须同周期读取的标签表，不是数据表。

## ICache 读时序

### 命中

| 时刻 | ICache 动作 |
| --- | --- |
| 周期 N 的时钟沿 | S_AXI_ARVALID 和 S_AXI_ARREADY 握手。控制器保存请求，并将组索引送入每一路数据 RAM 和标签 RAM |
| 周期 N 的时钟沿后 | 同步 RAM 输出该组的两路数据、标签和有效位。控制器比较标签，选择命中路，并置高 S_AXI_RVALID |
| 周期 N+1 的时钟沿 | 上游在 S_AXI_RREADY 有效时接收返回数据 |

因此，从 AR 握手到 RVALID 可见为一拍。数据 RAM、标签 RAM 和标签比较都在这一个命中周期内完成。命中时不会置高 M_AXI_ARVALID。

### 未命中

| 时刻 | ICache 动作 |
| --- | --- |
| 周期 N 的时钟沿 | ICache 接收上游 AR，并启动同步标签和数据读取 |
| 周期 N 的时钟沿后 | 标签比较确认未命中。控制器确定填充组、标签和替换路 |
| 周期 N+1 的时钟沿 | 控制器将 AR 地址和保护属性写入 miss_ar_q，并保存填充所需的组索引、标签和替换路 |
| 周期 N+1 之后 | miss_ar_q 驱动 M_AXI_ARADDR，控制器置高 M_AXI_ARVALID，等待下游 ARREADY |
| 下游 R 返回时 | 控制器将 RDATA 返回上游。RRESP 为 OKAY、缓存未失效且地址可缓存时，控制器同时填充数据 RAM、标签 RAM 和有效位 |

miss_ar_q 是未命中路径的时序边界。下游 ARREADY 只影响已保存请求是否发出，不会回到预测 PC、标签比较或上游 AR 地址。

ICache 一次只保留一笔未命中。此前的两笔未命中试验会在第一笔响应尚未交给上游时发出第二笔下游 AR，而本地只有一项 R 响应缓冲。CoreMark 可复现取指停止，因此该试验已删除。安全支持多笔未命中需要为每笔请求提供独立的响应数据保存、顺序控制和背压处理；这些控制会增加面积和时序压力，不符合本设计的目标。

### 失效

ICache 收到 IMEM 写入导致的失效请求后，标签表每周期清除一组有效位。已经完成同步标签读取的当前取指可以按原结果结束；后续访问在清除完成前都按未命中处理。失效期间返回的旧未命中数据仍交给请求方，但不会写回缓存。

这种处理避免 IMEM 写控制直接进入 32 位读数据选择和 IFU 的地址计算。

## DCache 读写时序

### 读命中与读未命中

DCache 使用标签表的异步读取生成 request_hit 和 S_AXI_READ_HIT_O。LSU 在读地址握手周期看到 S_AXI_READ_HIT_O 后，按固定一拍等待 DCache 的同步数据 RAM 输出。控制器在该周期后把数据写入响应槽并置高 S_AXI_RVALID。因此，DCache 的命中返回也是一拍。

DCache 在本地接收未命中 AR 后，把地址和保护属性写入 miss_ar_addr_q 和 miss_ar_prot_q。下一周期才由这两个寄存器驱动 M_AXI_ARADDR 和 M_AXI_ARPROT。下游 RRESP 为 OKAY 且该项未失效时，控制器将返回数据、标签和有效位写入本地 RAM。

该寄存器级切断了 LSU 读地址、DCache 标签比较、全局 AXI 仲裁和下游 AR 的组合路径。S_AXI_READ_HIT_O 只用于 LSU 的本地读时序选择，不会传到下游 M_AXI_ARVALID。

### 写入

DCache 采用直写。AW 和 W 可以在不同周期抵达，控制器分别保存已接受的地址和写数据。两者齐备后，DCache 等待下游 B 返回。

下游 BRESP 为 OKAY 时，整字写直接更新本地数据项。部分字节写只有在标签已匹配时才更新已有缓存项；若该项没有对应标签，控制器保持它无效，避免未写字节被错误当成已填充数据。

读请求与未完成写事务互斥。这样，同一个 DCache 项不会被读未命中填充和直写操作同时更新。

## pingpong 缓冲与时序边界

每级 pingpong 缓冲最多保存两笔 AXI-Lite 通道记录。FALL_THROUGH=0 时，空缓冲也会先在时钟沿保存输入，再从输出端发出，因此输入的 VALID 和数据不会直接到达下游。FALL_THROUGH=1 时，空缓冲允许本拍输入直接到输出；若下游没有接收，该笔记录会在时钟沿保存。

M1 的 AW 和 W 通道固定使用非直通方式。这样，LSU 写请求不会经过 pingpong 直接驱动下游写通道。

性能配置中，M0 和 M1 的 AR pingpong 使用 FALL_THROUGH=1。这里不会恢复预测 PC 到下游 AR 的组合路径，原因如下。

1. ICache 未命中的 M0 AR 地址来自 miss_ar_q
2. DCache 未命中的 M1 AR 地址来自 miss_ar_addr_q
3. ICache 和 DCache 命中都不会驱动下游 AR

M1 改为 FALL_THROUGH=0 后，pingpong 会对 DCache 未命中和范围外读额外加入一拍。该配置的 OOC WNS 仍为 -0.823 ns，但 CoreMark 从 312.750 降为 312.250。因此性能配置保留 M1 的 FALL_THROUGH=1。

## 验证结果

### 定向协议测试

axi_buffer_cache_cov_tb 使用 Icarus 编译并运行通过，共 136 项检查。检查覆盖 ICache 和 DCache 的首次未命中、命中返回、响应背压、失效后的旧返回、两路替换、直写、错误响应、范围外访问和 pingpong 握手。

### CoreMark

以下结果使用 P5、ICACHE_ENTRIES=1024、ICACHE_WAYS=2、DCACHE_ENTRIES=1024、M0/M1 各一级 pingpong 和两端 FALL_THROUGH=1。仿真设置 DUMPWAVE=0，输出确认 Trace is disabled。

| 指标 | 结果 |
| --- | ---: |
| CoreMark | 312.750200 Iterations/Sec |
| 无 Cache 对照 | 332.446808 Iterations/Sec |
| 分数差 | 19.696608 |
| ICache 请求数 | 343891 |
| ICache 命中数 | 336870 |
| ICache 命中率 | 97.958365% |
| DCache 请求数 | 57780 |
| DCache 命中数 | 56827 |
| DCache 命中率 | 98.350640% |

ICache 和 DCache 命中率均高于 96%。CoreMark 分数差小于 20。该运行只执行一轮，运行时间不足十秒，因此 CoreMark 自身打印 Errors detected；四项 CRC 为 e714、1fd7、8e3a、e714，与正确值一致。正式发布成绩需要增加迭代次数，使有效运行时间达到 CoreMark 的要求。

### 150 MHz OOC 综合

综合条件为 xc7a200tfbg484-3、6.667 ns 时钟周期、Flow_RuntimeOptimized 和 RuntimeOptimized。M0 使用一级 FALL_THROUGH=1，M1 使用一级 FALL_THROUGH=0 的当前 OOC 综合结果如下。

| 指标 | Cache 加 pingpong | 无 Cache 对照 |
| --- | ---: | ---: |
| WNS | -0.823 ns | -0.823 ns |
| TNS | -58.790 ns | -5.416 ns |
| 违反端点数 | 309 | 41 |

Cache 和 pingpong 没有使 WNS 低于无 Cache 对照，但当前 WNS 没有优于无 Cache 对照。最差路径位于 EXU 旁路寄存器到 dispatch 有效位寄存器的核心内部控制路径，延迟为 7.449 ns。该路径不经过 Cache 或 pingpong。

ICache 的最差路径从标签 BRAM 的输出到 IFU 的预测 PC 寄存器，延迟为 7.139 ns，WNS 为 -0.513 ns。它比全局最差路径短 0.310 ns，说明未命中 AR 寄存和同步 BRAM 结构已经将原先的预测 PC 到下游 AR 路径移出最差路径。

在不改变核心旁路和 dispatch 结构的前提下，Cache 侧无法继续降低全局 WNS。若必须让 WNS 严格优于 -0.823 ns，需要单独优化 EXU 旁路到 dispatch 的核心路径，这超出 Cache 和 pingpong 的修改范围。

## 复现命令

定向测试：

    iverilog -g2012 -s axi_buffer_cache_cov_tb -I deps/hardware-level/src/alkaid/rtl/core ...
    vvp /tmp/axi_buffer_cache_cov.vvp

CoreMark 性能配置：

    make DUMPWAVE=0 SIM_TOOL=verilator5 VERILATOR_COMPILE_JOBS=1 \
      XLEN=32 PIPELINE_STAGES=5 ENABLE_ICACHE=1 ICACHE_ENTRIES=1024 \
      ICACHE_WAYS=2 ENABLE_DCACHE=1 DCACHE_ENTRIES=1024 \
      M0_AXI_PINGPONG_STAGES=1 M0_AXI_PINGPONG_FALL_THROUGH=1 \
      M1_AXI_PINGPONG_STAGES=1 M1_AXI_PINGPONG_FALL_THROUGH=1 \
      SIM_OPTIONS_COMMON='+define+ALKAID_CACHE_STATS' coremark

150 MHz OOC 综合：

    make vivado_alkaid_soc_ip_synth VIVADO_MAX_THREADS=3 \
      PIPELINE_TARGET_CLK_MHZ=150 XLEN=32 PIPELINE_STAGES=5 \
      ENABLE_ICACHE=1 ICACHE_ENTRIES=1024 ICACHE_WAYS=2 \
      ENABLE_DCACHE=1 DCACHE_ENTRIES=1024 \
      M0_AXI_PINGPONG_STAGES=1 M0_AXI_PINGPONG_FALL_THROUGH=1 \
      M1_AXI_PINGPONG_STAGES=1 M1_AXI_PINGPONG_FALL_THROUGH=0 \
      VIVADO_SYN_STRATEGY=Flow_RuntimeOptimized \
      VIVADO_SYN_DIRECTIVE=RuntimeOptimized
