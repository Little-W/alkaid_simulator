# Alkaid多核模式设计

## 1. 设计概述

Alkaid SoC（片上系统）支持单hart与双hart两种配置。双hart模式采用私有一级存储结构、共享存储器和集中式一致性控制：每个CPU保留独立的流水线、ICache、可选DCache与LSU L0 Cache，系统层负责AXI4-Full（完整AXI4协议）仲裁、跨核失效、原子操作和共享外设访问。当前设计不包含共享L1或共享L2；未来增加共享L2时，可以保持CPU接口不变。

完整方案覆盖RTL（寄存器传输级）、BSP（板级支持包）、RT-Thread SMP（对称多处理）端口、AMP（非对称多处理）启动服务和验证环境。核心保持`轻度乱序单发射、有限乱序完成`，Zba（地址生成）、Zbb（基础位操作）、Zbs（单比特操作）与Zbc（无进位乘法）仅作为ISA（指令集架构）扩展使用，其中Zbc不作为核内微结构创新点。硬件也支持C（压缩指令）扩展，但公平性能程序保持32位定长指令。

> [!NOTE]
> 单核与双核性能测试使用完全相同的编译参数、ISA、测试源码和迭代配置。硬件可以支持C压缩指令扩展，但公平性能程序没有生成压缩指令，以排除ISA差异对比较结果的影响。

## 2. 系统结构

### 2.1 层次职责

`core_top`是单个hart的完整边界，内部包含CPU流水线、私有ICache、可选私有DCache、LSU L0 Cache接口和CLINT（核心本地中断控制器）。`alkaid_soc_top`保留双hart共享功能，包括取指读仲裁、数据一致性控制、AXI4-Lite Cache与乒乓缓存、共享IMEM、共享数据存储和公共外设。

这一边界让单核配置与双核配置复用同一个`core_top`。hart编号、hart数量、Cache容量、流水线级数、RV32（32位RISC-V）或RV64（64位RISC-V）以及各ISA扩展均由参数确定。非法hart数量或不支持的组合应在硬件展开时报告错误。

```text
hart0 core_top ── 私有ICache ──┐
                               ├─ 取指读仲裁 ── 共享IMEM
hart1 core_top ── 私有ICache ──┘

hart0 core_top ── 私有DCache/LSU L0 Cache ──┐
                                             ├─ 数据一致性控制 ── 共享存储与外设
hart1 core_top ── 私有DCache/LSU L0 Cache ──┘
```

### 2.2 私有与共享资源

每个hart具有独立PC（程序计数器）、GPR（通用寄存器）、CSR（控制与状态寄存器）、流水线暂停状态、异常状态、ICache、LSU L0 Cache和栈。两个hart共享物理地址空间、IMEM、数据存储器、外设寄存器、全局时间计数与一致性控制。

双hart默认配置为每核私有2048项、2路ICache，取指侧允许4笔未完成读事务。私有DCache提供1024项、2路配置能力，但当前性能配置默认关闭；数据低延迟访问由每核独立的LSU L0 Cache承担，其配置为1024项、1路。两个CPU绝不共用同一个L1 Cache。

### 2.3 CLINT归属

每个`core_top`都包含CLINT控制功能。hart0内部的CLINT负责共享MMIO寄存器组，并输出各hart的软件中断和定时器中断；hart1接收属于自己的中断位，其CLINT MMIO请求保持无效。这样既把异常控制放在核边界内，又避免出现两套可写的共享时间寄存器。

## 3. 流水线组织

### 3.1 核心特征

CPU保持`轻度乱序单发射、有限乱序完成`。IFU（取指单元）一次提供一条指令，IDU（译码单元）产生操作信息，IRS（发射保留站）保存等待执行的操作，EXU（执行单元）完成计算，WBU（写回单元）提交结果。HDU（数据冒险检查单元）负责检查数据冒险，并依据流水线级数选择紧凑比较或近期commit id跟踪。

BPU（分支预测单元）提供预测方向与目标，BJP（分支跳转处理单元）给出已解析的控制流请求。CLINT只检查BJP的请求状态以确定可靠的下一条PC，不再增加一套臃肿的指令类型解码。

### 3.2 P3、P4与P5

下表使用IF（取指）、ID（译码）、Dispatch（发射准备）、EX（执行）和WB（写回）表示各阶段职责。

| 配置 | 阶段划分 | 主要寄存器边界 | IRS容量 | 数据冒险处理 | 适用重点 |
| --- | --- | --- | ---: | --- | --- |
| P3 | IF；ID、Dispatch与EX；WB | `ifu_pipe`；WBU结果寄存器 | 1项 | HDU执行4组紧凑比较，不使用EXU局部旁路 | 低延迟与较小面积 |
| P4 | IF；ID与Dispatch；EX；WB | `ifu_pipe`；`dispatch_pipe`；WBU结果寄存器 | 3项 | 近期commit id表与局部旁路 | 面积和频率平衡 |
| P5 | IF；ID；Dispatch；EX；WB | `ifu_pipe`；`idu_id_pipe`；`dispatch_pipe`；WBU结果寄存器 | 3项 | 近期commit id表与局部旁路 | 更清晰的时序边界 |

`ifu_pipe`和WBU结果寄存器在三种配置中始终存在。`idu_id_pipe`只用于P5数据通路；`dispatch_pipe`在P4与P5中为寄存器边界，在P3中直接通过。P3用更短的数据通路减少等待，P4与P5用更多寄存器边界改善时序收敛。

```systemverilog
if (PIPELINE_STAGES == 5) begin
    id_to_dispatch = idu_id_pipe;
end else begin
    id_to_dispatch = idu_result;
end

if (PIPELINE_STAGES >= 4) begin
    exu_request = dispatch_pipe;
end else begin
    exu_request = dispatch_result;
end
```

### 3.3 固定宽度取指

IFU在硬件支持C扩展时仍保留固定宽度快速取指。对已经确认的32位指令流，取指继续使用早期预测和普通发出条件；只有遇到16位指令或跨32位边界的指令时，才进入半字拼接处理。这样使支持C扩展的硬件不会让未使用压缩指令的软件承担明显额外等待。

### 3.4 控制流与异常进入

中断请求到达时，CLINT不能仅使用当前取指PC，因为BJP可能正在更正下一条PC。控制逻辑等待BJP请求可确认后再保存`mepc`，并在原子操作或存储操作繁忙时推迟异常进入。这能避免把中断插入LR/SC或AMO序列中间。

## 4. 原生AXI4-Full

### 4.1 接口原则

取指与数据接口原生使用AXI4-Full，地址宽度为32位，数据宽度跟随XLEN（整数寄存器宽度），当前性能配置为32位，ID（标识号）宽度为2位。接口完整保留`ID`、`LEN`、`SIZE`、`BURST`、`LOCK`、`CACHE`、`PROT`、`QOS`与`LAST`。原子请求另带4位ATOP（原子操作编码）；ATOP是Alkaid内部控制字段，在一致性控制处使用，不要求外部从设备解释它。

AXI4-Lite Cache与乒乓缓存仍可优化普通单拍访问，并完整保留AXI4-Full控制字段。突发、lock或ATOP非零的访问从Cache查找旁路通过，错误响应保持原值返回CPU。

AXI4-Full的五个独立通道分别为AW（写地址）、W（写数据）、B（写响应）、AR（读地址）和R（读响应）。各通道只在自身`VALID`与`READY`同时为1时完成一次握手。

### 4.2 取指读仲裁

`axi_dual_read_arbiter`为两个hart提供4个读事务记录，使用2位共享侧ID区分请求。每项记录保存来源hart与原始本地ID。两个hart同时请求时采用轮换优先级；返回顺序可以与发出顺序不同，仅在`RVALID && RREADY && RLAST`时释放记录。

```systemverilog
assign shared_arid = free_slot;

if (shared_arvalid && shared_arready) begin
    read_valid[free_slot] <= 1'b1;
    read_hart[free_slot]  <= selected_hart;
    read_local_id[free_slot] <= selected_arid;
end

if (shared_rvalid && shared_rready && shared_rlast) begin
    read_valid[shared_rid] <= 1'b0;
end
```

### 4.3 数据一致性控制

`axi_dual_coherency_manager`分别保存4笔读事务和4笔写事务。读写仲裁独立轮换，AW与W可以在不同周期握手。每笔记录包含来源hart、原始ID以及覆盖的8字节范围。新读请求若与当前或未完成写事务的范围重叠，则暂缓发出；无冲突请求仍可并行。

AW握手时产生监听失效请求，携带来源hart和地址。系统只把失效请求送给另一个hart，接收方清除私有ICache、私有DCache和LSU L0 Cache中的相关状态。写响应返回后释放写事务记录。

### 4.4 关键端口

下表以CPU侧面向一致性控制的接口为准。每个信号单独一行；数组形式信号的位宽还需乘以hart数量。

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `AWID` | CPU输出 | 2位 | 写事务本地ID | `AWVALID=1` | `AWREADY=0`时保持；复位后无待处理请求 |
| `AWADDR` | CPU输出 | 32位 | 写起始地址 | `AWVALID=1` | 暂停时保持；地址错误由`BRESP`报告 |
| `AWLEN` | CPU输出 | 8位 | 写突发拍数减一 | `AWVALID=1` | 暂停时保持；与`WLAST`不一致时报告协议错误 |
| `AWSIZE` | CPU输出 | 3位 | 每拍字节数 | `AWVALID=1` | 暂停时保持；不支持的大小返回错误 |
| `AWBURST` | CPU输出 | 2位 | 写突发类型 | `AWVALID=1` | 暂停时保持；不支持的类型返回错误 |
| `AWLOCK` | CPU输出 | 1位 | 标记排他写 | `AWVALID=1` | 暂停时保持，并穿过仲裁与Cache旁路 |
| `AWCACHE` | CPU输出 | 4位 | 写Cache属性 | `AWVALID=1` | 暂停时保持；复位后清零 |
| `AWPROT` | CPU输出 | 3位 | 写保护属性 | `AWVALID=1` | 暂停时保持；从设备按属性检查访问 |
| `AWQOS` | CPU输出 | 4位 | 写服务等级 | `AWVALID=1` | 暂停时保持；不参与响应成功判断 |
| `AWATOP` | CPU输出 | 4位 | 指示内部原子写类型 | `AWVALID=1` | 非零时绕过Cache；暂停时保持；复位后清零 |
| `AWVALID` | CPU输出 | 1位 | 指示写地址有效 | 高电平有效 | 等待`AWREADY`期间保持为1；复位后清零 |
| `AWREADY` | CPU输入 | 1位 | 接受写地址 | 与`AWVALID`同时为1时握手 | 记录满或冲突时拉低；复位期间拉低 |
| `WDATA` | CPU输出 | XLEN位 | 写数据 | `WVALID=1` | `WREADY=0`时保持；错误由写响应报告 |
| `WSTRB` | CPU输出 | XLEN/8位 | 写字节使能 | `WVALID=1` | 暂停时保持；无效组合不更改未选字节 |
| `WLAST` | CPU输出 | 1位 | 标记写突发最后一拍 | `WVALID=1` | 暂停时保持；最后一拍握手后结束写数据 |
| `WVALID` | CPU输出 | 1位 | 指示写数据有效 | 高电平有效 | 等待`WREADY`期间保持为1；复位后清零 |
| `WREADY` | CPU输入 | 1位 | 接受写数据 | 与`WVALID`同时为1时握手 | 无可接收写事务时拉低；复位期间拉低 |
| `BID` | CPU输入 | 2位 | 返回原始写事务ID | `BVALID=1` | `BREADY=0`时保持；未知ID作为内部错误 |
| `BRESP` | CPU输入 | 2位 | 返回写结果 | `BVALID=1` | `SLVERR`与`DECERR`保持为错误；条件写成功可返回`EXOKAY` |
| `BVALID` | CPU输入 | 1位 | 指示写响应有效 | 高电平有效 | 等待`BREADY`期间保持响应；复位后清零 |
| `BREADY` | CPU输出 | 1位 | 接受写响应 | 与`BVALID`同时为1时握手 | CPU暂停时可拉低；复位后清零 |
| `ARID` | CPU输出 | 2位 | 读事务本地ID | `ARVALID=1` | `ARREADY=0`时保持；复位后无待处理请求 |
| `ARADDR` | CPU输出 | 32位 | 读起始地址 | `ARVALID=1` | 暂停时保持；地址错误由`RRESP`报告 |
| `ARLEN` | CPU输出 | 8位 | 读突发拍数减一 | `ARVALID=1` | 暂停时保持；返回拍数与`RLAST`一致 |
| `ARSIZE` | CPU输出 | 3位 | 每拍字节数 | `ARVALID=1` | 暂停时保持；不支持的大小返回错误 |
| `ARBURST` | CPU输出 | 2位 | 读突发类型 | `ARVALID=1` | 暂停时保持；不支持的类型返回错误 |
| `ARLOCK` | CPU输出 | 1位 | 标记排他读 | `ARVALID=1` | 暂停时保持，并穿过仲裁与Cache旁路 |
| `ARCACHE` | CPU输出 | 4位 | 读Cache属性 | `ARVALID=1` | 暂停时保持；复位后清零 |
| `ARPROT` | CPU输出 | 3位 | 读保护属性 | `ARVALID=1` | 暂停时保持；从设备按属性检查访问 |
| `ARQOS` | CPU输出 | 4位 | 读服务等级 | `ARVALID=1` | 暂停时保持；不参与响应成功判断 |
| `ARATOP` | CPU输出 | 4位 | 指示内部原子读类型 | `ARVALID=1` | 非零时绕过Cache；暂停时保持；复位后清零 |
| `ARVALID` | CPU输出 | 1位 | 指示读地址有效 | 高电平有效 | 等待`ARREADY`期间保持为1；复位后清零 |
| `ARREADY` | CPU输入 | 1位 | 接受读地址 | 与`ARVALID`同时为1时握手 | 记录满、写冲突或原子互斥时拉低 |
| `RID` | CPU输入 | 2位 | 返回原始读事务ID | `RVALID=1` | `RREADY=0`时保持；未知ID作为内部错误 |
| `RDATA` | CPU输入 | XLEN位 | 返回读数据 | `RVALID=1` | `RREADY=0`时保持；错误数据被阻止提交到GPR |
| `RRESP` | CPU输入 | 2位 | 返回读结果 | `RVALID=1` | 错误状态保持；保留读成功可返回`EXOKAY` |
| `RLAST` | CPU输入 | 1位 | 标记读突发最后一拍 | `RVALID=1` | 暂停时保持；握手后释放读事务记录 |
| `RVALID` | CPU输入 | 1位 | 指示读响应有效 | 高电平有效 | 等待`RREADY`期间保持全部响应字段；复位后清零 |
| `RREADY` | CPU输出 | 1位 | 接受读响应 | 与`RVALID`同时为1时握手 | CPU暂停时可拉低；复位后清零 |
| `SNOOP_VALID` | 一致性控制输出 | 1位 | 指示跨hart失效请求 | 共享侧AW握手 | 接收端当拍处理；复位后清零 |
| `SNOOP_HART` | 一致性控制输出 | 1位 | 指示写请求来源hart | `SNOOP_VALID=1` | 与有效信号同步保持；不回送来源hart |
| `SNOOP_ADDR` | 一致性控制输出 | 32位 | 给出失效地址 | `SNOOP_VALID=1` | 与有效信号同步保持；接收端清除命中项与相关填充 |

> [!WARNING]
> AXI4的AW与W相互独立。控制逻辑分别记住两个通道是否握手，不限定它们在同一周期完成，也不会在只收到其中一个通道后提前产生B响应。

## 5. Cache结构

### 5.1 私有ICache

每个hart拥有独立只读ICache。双hart默认每核2048项、2路，并允许4笔取指读事务。共享侧写IMEM时，写地址会使两个hart中相关ICache项失效，防止自修改代码或程序下载完成后仍然执行旧指令。

### 5.2 私有DCache

私有DCache采用写穿透方式，提供1024项、2路配置能力，CPU侧默认只保留1笔未完成数据事务。普通单拍访问可使用Cache，突发、lock和原子访问直接旁路。当前双核CoreMark性能配置关闭DCache，因此性能结果主要反映LSU L0 Cache与共享总线行为。

### 5.3 LSU L0 Cache

两个CPU各自使用独立LSU L0 Cache，深度允许1至1024项，组相联度允许1路或2路。当前性能配置使用1024项、1路，只缓存DTCM（数据紧耦合存储器）区域。其他hart写入相关地址时，本hart清除命中项；本地写可以更新或清除对应项。原子操作期间禁止使用相关命中或填充，避免普通缓存状态干扰原子指令。

```systemverilog
l0_hit = l0_valid[index] &&
         l0_tag[index] == request_tag &&
         request_in_dtcm &&
         !atomic_busy;

if (peer_snoop_valid && peer_snoop_match) begin
    l0_valid[peer_index] <= 1'b0;
end
```

### 5.4 AXI4-Lite Cache与乒乓缓存

`axi_lite_cache`保留其正式模块名，但端口已经携带完整AXI4-Full字段。旁路模式逐项传递全部控制字段；只读模式按ID跟踪多笔响应；读写模式仅优化普通单拍请求。乒乓缓存继续降低普通访问的等待周期，同时保持lock、突发、ATOP、响应ID和错误状态不变。

## 6. 原子操作

### 6.1 支持范围

Alkaid实现RISC-V A（原子操作）扩展的LR/SC（保留读/条件写），并支持AMO（原子存储器操作）交换、加、异或、与、或、有符号最小值、有符号最大值、无符号最小值和无符号最大值。LSU用`AWLOCK`与`ARLOCK`标识原子阶段，用4位ATOP指出具体操作。

### 6.2 保留监视

每个hart保存独立的保留有效位与8字节粒度地址。任意hart成功写入同一8字节范围时，两个hart中匹配的保留都被清除。SC仅在当前hart保留有效且地址相同时向存储器发出写请求。

SC成功时一致性控制返回`EXOKAY`，LSU向目的寄存器写0；SC失败时不发出共享写请求，由控制逻辑产生成功完成形式的内部响应，LSU向目的寄存器写1。无论成功或失败，本hart保留都会清除。

```systemverilog
sc_success = reservation_valid[hart] &&
             reservation_addr[hart] == request_addr[ADDR_WIDTH-1:3];

if (is_sc && !sc_success) begin
    suppress_shared_write = 1'b1;
    cpu_sc_result = 1'b1;
end
```

### 6.3 AMO互斥

AMO从原子读开始到对应写响应结束期间占用全局原子互斥状态。存在普通写事务时暂缓新的AMO，AMO进行期间也不接受可能破坏原子读改写的冲突请求。原子读返回旧值，LSU计算新值，原子写完成后将旧值提交到目的寄存器。

> [!NOTE]
> `AWLOCK`和`ARLOCK`用于传递排他属性，但仅有lock信号不足以实现RISC-V原子操作。保留监视、SC失败处理、冲突写清除、Cache失效和软件存储顺序缺一不可。

## 7. CLINT与多hart异常

### 7.1 寄存器组织

| 寄存器 | 地址偏移 | hart步长 | 功能 |
| --- | ---: | ---: | --- |
| `MSIP` | `0x0000` | 4字节 | 对应hart的软件中断位 |
| `MTIMECMP`低32位 | `0x4000` | 8字节 | 对应hart定时器比较值低半部分 |
| `MTIMECMP`高32位 | `0x4004` | 8字节 | 对应hart定时器比较值高半部分 |
| `MTIME`低32位 | `0xBFF8` | 共享 | 全局时间低半部分 |
| `MTIME`高32位 | `0xBFFC` | 共享 | 全局时间高半部分 |

RV32读取64位时间时使用“高、低、高”次序并在两个高值不同后重读。写`MTIMECMP`时先写高32位全1，再写低32位，最后写目标高32位，以免更新中途提前触发定时器中断。

### 7.2 异常控制

CLINT异常控制依次更新`mepc`、`mstatus`、可选`mtval`和`mcause`，`mret`时恢复`mstatus`。BJP请求用于确认控制流已经解析出的下一条PC。原子操作或存储尚未结束时，异常请求保持等待，直至当前操作可以安全结束。

### 7.3 软件中断

`MSIP`用于IPI（核间中断）。主hart写目标hart的`MSIP`后，从hart进入软件中断处理；处理程序完成本地动作并清除自己的`MSIP`。每个hart的定时器比较值独立，因此RT-Thread可以为两个CPU分别维护调度节拍。

## 8. 启动与AMP

### 8.1 汇编启动

所有hart首先读取`mhartid`并选择独立且按ABI（应用二进制接口）对齐的栈，同时初始化保存寄存器。hart0清零全局未初始化数据区、设置异常入口并完成全局初始化；hart1在等待区检查启动标志，不重复清零全局状态。

hart0发布启动参数前执行`fence rw, rw`。hart1观察到启动标志后执行`fence r, rw`，设置异常入口并进入从hart函数。双hart各预留8 KiB栈空间，总栈空间为16 KiB。

### 8.2 AMP服务

AMP服务为每个hart保存离线、等待、运行和完成四种状态，以及函数地址、参数和返回值。主hart填写函数与参数，执行发布栅栏，更新启动状态并发送IPI；从hart执行获取栅栏后调用函数，保存返回值，发布完成状态，然后回到等待区。

AMP双启动测试是SMP调试的前置步骤。如果CoreMark SMP未通过，应先确认双hart独立栈、IPI、函数调用、返回值、LR/SC与AMO均在AMP测试中正确工作。

## 9. RT-Thread SMP移植

### 9.1 配置生成

RT-Thread使用专用Env配置工具处理Kconfig依赖。平台配置启用`RT_USING_SMP`、设置`RT_CPUS_NR=2`并选择`RT_USING_HW_ATOMIC`。构建描述通过Env生成的配置结果决定是否加入硬件原子端口，不依赖人工修改普通编译命令。

> [!NOTE]
> 修改RT-Thread功能选项后，应先运行Env配置工具并保存配置，再执行构建。这样可以让SMP、CPU数量与硬件原子端口保持一致。

### 9.2 CPU端口

CPU端口读取`mhartid`作为当前CPU编号。自旋锁使用`amoswap.w.aq`循环获取，释放前执行`fence rw, w`再清零锁值。IPI函数遍历目标CPU位集合并写对应CLINT `MSIP`。从CPU启动时先调用AMP服务进入本地初始化，再进入调度器；空闲线程执行WFI（等待中断）。

```asm
1:
    li          t0, 1
    amoswap.w.aq t1, t0, (a0)
    bnez        t1, 1b

    # 临界区结束后释放
    fence       rw, w
    sw          zero, 0(a0)
```

### 9.3 原子接口

RT-Thread硬件原子API（应用程序接口）为RV32与RV64分别实现交换、加、减、异或、与、或、读取、写入、标志测试设置、标志清除和比较交换。交换使用`amoswap`，加减使用`amoadd`，读取可使用零值`amoxor`，比较交换使用带`aq`与`rl`属性的LR/SC循环。

```c
do {
    old = lr_aq(ptr);
    if (old != expected) {
        break;
    }
    failed = sc_rl(ptr, desired);
} while (failed);
```

API实现同时加入编译器内存约束，避免编译器把临界区读写移动到原子操作之外。上层内核统一调用RT-Thread原子API，不直接依赖某个应用中的内联汇编。

### 9.4 CoreMark并行执行

CoreMark的单核与双核程序采用相同并行构建设置，运行上下文数均由`RT_CPUS_NR`确定。主上下文固定在hart0，工作线程固定在hart1；hart0直接执行本地上下文，hart1执行第二上下文。启动、就绪与完成状态使用原子变量，避免高优先级主线程迁移后持续占用hart1。

## 10. 验证环境

### 10.1 注册方式

AXI用例已经注册到Python调度与配置文件驱动的统一验证环境，不使用独立运行脚本。配置项选择测试平台、AXI参数、激励类型、超时和覆盖率统计；调度程序依据配置完成编译、运行与结果归档。

TVIP-AXI VIP（验证IP）配置为AXI4、2位ID、32位地址、32位数据、最大16拍突发、同一ID内顺序返回以及4笔未完成响应。测试序列先发出4笔写突发，再发出4笔读突发；地址从`0x40`开始，每笔相隔32字节，每拍4字节，每个突发4拍。lock由地址位6确定，使0与1两种属性都出现在真实握手中。

计分器配置为检查4次AW、4次B、4次AR、16次R和4次`RLAST`，同时检查4笔未完成事务以及lock为0和1的握手。从设备存储模型可保留8笔未完成事务，为主设备产生并发返回条件。

### 10.2 RTL模块结果

下表结果均由Verilator环境完成，包含模块测试、BSP双hart启动、RT-Thread SMP基础测试和公平性能测试。

| 测试项 | 通过数 | 总数 | 结果 |
| --- | ---: | ---: | --- |
| 双hart取指读仲裁 | 31 | 31 | 通过 |
| 双hart数据一致性与原子处理 | 125 | 125 | 通过 |
| 缓冲与Cache | 158 | 158 | 通过 |
| CLINT多hart功能 | 32 | 32 | 通过 |
| CLINT MMIO | 209 | 209 | 通过 |
| IFU AXI主设备 | 15 | 15 | 通过 |
| 异常恢复接口 | 117 | 117 | 通过 |
| BSP双hart启动 | 1 | 1 | 通过 |
| RT-Thread SMP基础测试 | 1 | 1 | 通过 |
| CoreMark公平性能测试 | 1 | 1 | 通过 |

当前环境尚未得到TVIP UVM（通用验证方法学）运行结果。VCS（硬件仿真器）启动包装程序需要进入受限容器，但当前容器禁止该权限提升。用例注册、配置、激励与计分器已经完成；正式回归环境恢复VCS运行条件后，应把该用例纳入常规回归并保存覆盖率统计。

> [!WARNING]
> 上表中的RTL模块结果不代表尚未执行完成的TVIP UVM结果。文档分别记录两类结果，并明确区分“已注册”与“已通过”。

### 10.3 重点场景

- 两个hart使用相同本地ID发出读写请求，并以不同次序返回。
- 读写各达到4笔未完成事务，AW与W在不同周期握手。
- B与R通道施加暂停，全部控制字段在暂停期间保持。
- 普通、突发、lock和ATOP请求均保持正确旁路行为。
- LR后无冲突写时SC成功，LR后有冲突写时SC失败且不写存储器。
- 各类AMO返回旧值并写入正确新值。
- 其他hart写入后，ICache、DCache与LSU L0 Cache相关项失效。
- 复位清除事务记录、原子互斥状态、保留状态和有效响应。

## 11. 性能结果

### 11.1 公平比较

性能测试固定使用相同源码、相同优化参数、相同并行构建设置和相同ISA。ELF（可执行与可链接格式）属性均为`rv32i2p1_m2p0_a2p1_b1p0_zicsr2p0_zmmul1p0_zaamo1p0_zalrsc1p0_zba1p0_zbb1p0_zbc1p0_zbs1p0`。硬件虽然支持C扩展，但两组ELF都不含C扩展，因而压缩指令不会造成单核和双核差异。

| 模式 | CoreMark分数 | 周期数 | 相对单核 |
| --- | ---: | ---: | ---: |
| 单hart | 392.0661 | 255059 | 100.00% |
| 双hart | 776.2408 | 257652 | 197.99% |

双hart提升为1.979872倍，即197.99%，超过170%目标；双hart利用效率为98.99%，周期增加1.0166%。结果说明两个上下文基本并行执行，共享总线、原子同步和Cache失效没有形成主要瓶颈。

### 11.2 历史分数差异

已验证裸机单hart性能为411分，加入Cache与乒乓缓存后的参考结果为385分。当前单hart为392.0661分，比411低约4.61%，比385高约1.84%。当前比较使用多线程运行框架，即使只运行一个hart，也保留线程创建、原子状态与RT-Thread调度成本；因此不能把411分的纯裸机结果直接当作当前SMP框架下单hart应达到的数值。

编译参数与ISA检查已经确认单hart和双hart完全一致，因此该差异不是由O3优化或C压缩指令造成。测试程序采用经验证的O3编译参数，硬件同时保留M（整数乘除法）、A与B（位操作）子扩展，测试程序没有启用C。C扩展本身通常不会显著降低每周期工作量，但改变代码排列后可能影响取指与分支行为，所以公平比较仍应保持两组ELF属性一致。

### 11.3 瓶颈分析

双hart周期仅增加约1.02%，说明hart1已经得到充分执行时间。剩余损耗主要来自线程启动与完成同步、调度器固定成本、共享总线短暂仲裁以及跨hart写导致的私有Cache失效。后续若应用的共享数据写比例明显增加，可继续检查以下项目：

- 将频繁更新的独立变量放入不同Cache行，减少无关失效。
- 保持工作线程CPU亲和性，避免主线程迁移到hart1。
- 缩短全局自旋锁临界区，优先使用每hart局部计数。
- 使用未完成事务记录隐藏共享存储等待，不把总线退化为逐笔串行。
- 评估共享L2的收益，但继续保留两个CPU各自的L1 Cache。

## 12. 设计要点

- `core_top`包含单hart的私有ICache、可选私有DCache、LSU L0 Cache接口和CLINT控制。
- 两个CPU各自使用私有L1，系统不使用共享L1。
- 取指与数据接口原生保留AXI4-Full字段，包括lock和多笔未完成事务能力。
- AXI4-Lite Cache与乒乓缓存完整保留突发、ID、`LAST`、lock、ATOP和错误响应。
- LR/SC与AMO经过集中式一致性控制，不依赖单个Cache的局部状态。
- CLINT按hart提供独立`MSIP`与`MTIMECMP`，两个hart共享`MTIME`。
- CLINT控制流检查只使用BJP请求，不增加重复的指令控制流解码。
- RT-Thread配置由Env工具处理依赖，并启用硬件原子模式。
- CoreMark单hart与双hart保持编译参数、ISA和测试配置相同。
- CoreMark SMP调试以BSP双hart启动和AMP原子测试通过为前提。
- TVIP-AXI用例通过Python与配置文件注册到统一验证环境。
- 覆盖率统计包含并发、暂停、错误、复位、lock、原子操作和跨hart Cache失效。

## 13. 总结

Alkaid双hart模式已经形成完整的硬件与软件配合：`core_top`包含私有L1和CLINT，系统层提供原生AXI4-Full并发访问、跨hart失效、LR/SC保留与AMO互斥，RT-Thread通过Env配置启用SMP和硬件原子端口，统一验证环境通过Python与配置文件注册AXI用例。Verilator环境下双hart CoreMark达到776.2408分，相对单hart提升197.99%，在ISA与编译参数完全相同的条件下满足性能目标。
