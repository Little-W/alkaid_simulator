[返回 SoC 系统级总索引](00_soc_system_overview.md)

# 第 5 章 加载存储单元（LSU）设计

## 5.1 模块定位与整体架构

LSU（Load-Store Unit，加载存储单元，`exu_lsu`）位于 Alkaid 处理器核的执行单元（EXU，Execution Unit）内，承接来自发射级与 AGU（Address Generation Unit，地址生成单元）的访存请求，经由内部 M1 AXI4-Full 主接口接入 `lsu_dtcm_router`（LSU DTCM 路由器），按地址区间将事务分流至单周期零气泡 DTCM（Data Tightly Coupled Memory，数据紧耦合存储器）直连端口或外部系统 AXI4-Full 总线，并将加载结果连同 `commit id` 返回至 WBU（Write-Back Unit，写回单元）及通用寄存器堆写回通道。在 Alkaid 轻度乱序单发射、有限乱序完成的微架构下，LSU 支持多条访存事务在途并发执行，并通过 `commit id` 与提交有效标识 `stage3_ticket_valid_i` 确保在外部总线延迟波动时依然维持正确的程序提交次序。

为兼顾 150 MHz 高频时序与功能可扩展性，加载存储子系统围绕移位队头输入队列、跨字边界拆分与拼接、RAW/WAR 顺序冲突检测、LSU L0 Cache 与早期 DTCM 读通道、在途事务跟踪队列、原子串行状态机以及 `lsu_dtcm_router` 双路由仲裁七个功能区域组织，整体微架构如下图所示。

![Alkaid 处理器 LSU 与 DTCM 路由器微架构框图](figures/lsu_arch.png)

`exu_lsu` 的硬件配置由模块参数在综合阶段静态裁剪，未启用特性不生成对应的寄存器与组合逻辑开销，其主要配置参数如下表所示。

| 参数名称 | 默认值 | 取值范围或含义 | 功能说明 |
| --- | ---: | --- | --- |
| `C_M_AXI_ID_WIDTH` | `2` | 正整数 | AXI4 主接口事务标识符位宽，当前实现将 `M_AXI_AWID` 与 `M_AXI_ARID` 固定驱动为全 `1`。 |
| `C_M_AXI_ADDR_WIDTH` | `32` | `32` 或 `64` | AXI4 主接口地址位宽，与处理器物理寻址宽度一致。 |
| `C_M_AXI_DATA_WIDTH` | `32` | `32` 或 `64` | AXI4 主接口数据位宽，决定自然字宽度 `BUS_BYTES = C_M_AXI_DATA_WIDTH / 8`。 |
| `ENABLE_RV64` | `1'b0` | `1'b0` / `1'b1` | 启用后支持 `LWU`、`LD`、`SD`、64 位读写格式化与双字原子操作；关闭时裁剪 64 位相关逻辑。 |
| `ENABLE_A` | `1'b0` | `1'b0` / `1'b1` | 启用后生成原子串行控制状态机与 `LR`（Load-Reserved，保留加载）/`SC`（Store-Conditional，条件存储）保留监测逻辑；关闭时相关状态机与独占锁定固定为低。 |
| `ENABLE_MISALIGNED_DATA` | `1'b0` | `1'b0` / `1'b1` | 仅在 RV32（`ENABLE_RV64 = 1'b0`）下生效；启用后由硬件拆分跨自然字边界的半字与字访存，关闭时由 AGU 上报地址边界异常。 |
| `ENABLE_LSU_HOT_CACHE` | `1'b0` | `1'b0` / `1'b1` | 启用后激活单周期 DTCM 加载加速：在 5 级 RV32 且 `DTCM_REGISTER_RDATA = 0` 配置下自动切入早期 DTCM 读模式（`USE_EARLY_DTCM_READ = 1`），其余配置生成 LSU L0 Cache 数据阵列与目录协同逻辑。 |
| `LSU_HOT_CACHE_DEPTH` | `2` | `1` 至 `128`（向上规整为 2 的幂） | LSU L0 Cache 总表项深度（典型性能配置为 `64` 项），决定分布式随机存取存储器容量。 |
| `LSU_HOT_CACHE_WAYS` | `1` | `1` 或 `2` | LSU L0 Cache 路数；取 `1` 为直接相联，取 `2` 且深度大于 `1` 时为二路组相联。 |
| `COMPACT_STAGE3_WADDR` | `1'b0` | `1'b0` / `1'b1` | 三级流水线紧凑配置；启用后由 HDU（Hazard Detection Unit，数据冒险检查单元）维护 `commit id` 与目的寄存器的对应关系，LSU 不重复保存目的寄存器编号。 |
| `PIPELINE_STAGES` | `5` | `3`、`4`、`5` | 指示处理器流水级数，用于决定早期 DTCM 读模式启用条件与三级流水线提交有效标识延后到达机制。 |
| `ENABLE_BPU_ENHANCED` | `1'b0` | `1'b0` / `1'b1` | 保留与顶层分支预测器配置对齐的接口参数。 |
| `ENABLE_DTCM_LOAD_LOOKAHEAD` | `1'b0` | `1'b0` / `1'b1` | 仅当外部数据端口直连固定单周期响应的 DTCM 时启用；在读地址握手拍提前一拍宣告加载完成，接有缓存或乒乓缓冲时必须关闭。 |

配套模块 `lsu_dtcm_router` 的参数配置如下表所示。

| 参数名称 | 默认值 | 取值范围或含义 | 功能说明 |
| --- | ---: | --- | --- |
| `ID_WIDTH` | `` `BUS_ID_WIDTH ``（`2`） | 正整数 | 上下游 AXI4-Full 通道的事务标识符位宽。 |
| `ADDR_WIDTH` | `` `BUS_ADDR_WIDTH `` | `32` 或 `64` | 上下游 AXI4-Full 地址总线位宽，高位用于比对 `` `DTCM_BASE_ADDR ``。 |
| `DATA_WIDTH` | `` `BUS_DATA_WIDTH `` | `32` 或 `64` | 上下游 AXI4-Full 与 DTCM 直连端口的数据位宽。 |


## 5.2 接口定义

加载存储子系统包含三组接口：第一组为 `exu_lsu` 的标准 AMBA（Advanced Microcontroller Bus Architecture，高级微控制器总线架构）AXI4-Full 主接口，所有普通与原子事务均采用单拍自然字传输（`AWLEN = 8'd0`、`ARLEN = 8'd0`、`WLAST = 1'b1`），在提供完整 AXI4 属性（含事务标识符与原子独占指示）的同时直接兼容下游互连结构；第二组为 `exu_lsu` 的内部控制、写回、LSU L0 Cache 目录协同与早期 DTCM 读接口；第三组为 `lsu_dtcm_router` 的上下游 AXI4-Full 与 DTCM 直连接口。

AXI4 接口包含五个独立通道：`AW（Write Address，写地址通道）`、`W（Write Data，写数据通道）`、`B（Write Response，写响应通道）`、`AR（Read Address，读地址通道）` 与 `R（Read Data，读数据通道）`。

### 5.2.1 标准 AXI4 主接口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `M_AXI_AWID` | 模块输出 | `C_M_AXI_ID_WIDTH` | 写事务标识符 | 与 `M_AXI_AWVALID` 同步有效 | 恒为全 `1`，暂停与复位期间保持常量。 |
| `M_AXI_AWADDR` | 模块输出 | `C_M_AXI_ADDR_WIDTH` | 写事务目标地址 | `M_AXI_AWVALID` 为高时有效 | 暂停时保持当前待握手请求地址；原子串行阶段输出原子锁存地址；复位后随有效请求更新。 |
| `M_AXI_AWLEN` | 模块输出 | `8` | 写突发长度编码 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `8'd0`（单拍传输），无暂停变化。 |
| `M_AXI_AWSIZE` | 模块输出 | `3` | 单拍写字节宽度编码 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `BUS_BYTE_IDX_WIDTH`（32 位总线为 `3'd2`，64 位总线为 `3'd3`）。 |
| `M_AXI_AWBURST` | 模块输出 | `2` | 写突发类型编码 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `2'b01`（递增型）。 |
| `M_AXI_AWLOCK` | 模块输出 | `1` | 写独占访问指示 | 与 `M_AXI_AWVALID` 同步有效 | 仅原子总线活动期为 `1'b1`，普通访存与复位后为 `1'b0`。 |
| `M_AXI_AWCACHE` | 模块输出 | `4` | 写存储属性编码 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `4'b0000`。 |
| `M_AXI_AWPROT` | 模块输出 | `3` | 写访问保护属性 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `3'h0`。 |
| `M_AXI_AWQOS` | 模块输出 | `4` | 写服务质量标识 | 与 `M_AXI_AWVALID` 同步有效 | 恒为 `4'b0000`。 |
| `M_AXI_AWVALID` | 模块输出 | `1` | 写地址有效信号 | `M_AXI_AWVALID && M_AXI_AWREADY` 完成写地址握手 | 读后写冲突、写队列满、写响应表满或中断有效时拉低；复位后为 `1'b0`。 |
| `M_AXI_AWREADY` | 模块输入 | `1` | 从设备写地址就绪信号 | 与 `M_AXI_AWVALID` 共同决定写地址握手 | 为低时 LSU 保持当前写请求不释放，输入队列持续接收新请求直至队列满。 |
| `M_AXI_WDATA` | 模块输出 | `C_M_AXI_DATA_WIDTH` | 写通道数据负载 | `M_AXI_WVALID` 为高时有效 | 写数据队列非空时输出队头缓存数据，空队列时直通当前有效写数据；原子阶段输出原子计算结果。 |
| `M_AXI_WSTRB` | 模块输出 | `C_M_AXI_DATA_WIDTH/8` | 写数据字节选通掩码 | `M_AXI_WVALID` 为高时有效 | 跟随 `M_AXI_WDATA` 来源切换；跨字边界写时自动切换为首拍或次拍掩码。 |
| `M_AXI_WLAST` | 模块输出 | `1` | 写突发末拍标识 | 与 `M_AXI_WVALID` 同步有效 | 恒为 `1'b1`（单拍写事务）。 |
| `M_AXI_WVALID` | 模块输出 | `1` | 写数据有效信号 | `M_AXI_WVALID && M_AXI_WREADY` 完成写数据握手 | 不等待 `M_AXI_AWREADY` 即可拉高以防死锁；写数据先于写地址握手后拉低直至对应写地址握手完成；复位后为 `1'b0`。 |
| `M_AXI_WREADY` | 模块输入 | `1` | 从设备写数据就绪信号 | 与 `M_AXI_WVALID` 共同决定写数据握手 | 为低且写地址已先行握手时，数据存入深度为 2 的写数据缓冲队列等待。 |
| `M_AXI_BID` | 模块输入 | `C_M_AXI_ID_WIDTH` | 写响应事务标识符 | `M_AXI_BVALID` 为高时有效 | 全部写事务共用单一标识符，写响应按发出次序依次完成确认。 |
| `M_AXI_BRESP` | 模块输入 | `2` | 写响应状态编码 | `M_AXI_BVALID && M_AXI_BREADY` 握手时采样 | 协议标准接口保留输入；当前 RTL 实现不依据 `SLVERR`/`DECERR` 编码触发总线异常。 |
| `M_AXI_BVALID` | 模块输入 | `1` | 写响应有效信号 | `M_AXI_BVALID && M_AXI_BREADY` 完成写响应确认 | 为高时扣减在途写响应计数并清除最早一项写响应字地址有效位。 |
| `M_AXI_BREADY` | 模块输出 | `1` | 主设备写响应就绪信号 | 普通模式恒为 `1'b1`；AMO（Atomic Memory Operation，原子内存操作）模式仅在 `AMO_B` 状态为 `1'b1` | 复位后普通模式即处于就绪状态，不反压写响应通道。 |
| `M_AXI_ARID` | 模块输出 | `C_M_AXI_ID_WIDTH` | 读事务标识符 | 与 `M_AXI_ARVALID` 同步有效 | 恒为全 `1`，暂停与复位期间保持常量。 |
| `M_AXI_ARADDR` | 模块输出 | `C_M_AXI_ADDR_WIDTH` | 读事务目标地址 | `M_AXI_ARVALID` 为高时有效 | 暂停时保持当前待握手读地址；跨字边界第二拍输出下一自然字地址；原子阶段输出原子地址。 |
| `M_AXI_ARLEN` | 模块输出 | `8` | 读突发长度编码 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `8'd0`（单拍传输）。 |
| `M_AXI_ARSIZE` | 模块输出 | `3` | 单拍读字节宽度编码 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `BUS_BYTE_IDX_WIDTH`。 |
| `M_AXI_ARBURST` | 模块输出 | `2` | 读突发类型编码 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `2'b01`（递增型）。 |
| `M_AXI_ARLOCK` | 模块输出 | `1` | 读独占访问指示 | 与 `M_AXI_ARVALID` 同步有效 | 仅原子总线活动期为 `1'b1`，普通访存与复位后为 `1'b0`。 |
| `M_AXI_ARCACHE` | 模块输出 | `4` | 读存储属性编码 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `4'b0000`。 |
| `M_AXI_ARPROT` | 模块输出 | `3` | 读访问保护属性 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `3'h0`。 |
| `M_AXI_ARQOS` | 模块输出 | `4` | 读服务质量标识 | 与 `M_AXI_ARVALID` 同步有效 | 恒为 `4'b0000`。 |
| `M_AXI_ARVALID` | 模块输出 | `1` | 读地址有效信号 | `M_AXI_ARVALID && M_AXI_ARREADY` 完成读地址握手 | 读队列满、写后读冲突、LSU L0 Cache/早期 DTCM 读命中、跨字边界独占写回或拆分忙碌拦截新读时拉低；复位后为 `1'b0`。 |
| `M_AXI_ARREADY` | 模块输入 | `1` | 从设备读地址就绪信号 | 与 `M_AXI_ARVALID` 共同决定读地址握手 | 为低时当前读请求保持在输入队列或拆分第二拍寄存器中等待。 |
| `M_AXI_RID` | 模块输入 | `C_M_AXI_ID_WIDTH` | 读数据事务标识符 | `M_AXI_RVALID` 为高时有效 | 全部读事务共用单一标识符，读响应按发出次序与读在途队列逐项配对。 |
| `M_AXI_RDATA` | 模块输入 | `C_M_AXI_DATA_WIDTH` | 读通道返回数据 | `M_AXI_RVALID && M_AXI_RREADY` 握手时有效 | 按队头字节偏移与加载类型做符号或零扩展；跨字边界读首拍存入保持寄存器，次拍截取低 24 位锁存。 |
| `M_AXI_RRESP` | 模块输入 | `2` | 读响应状态编码 | `M_AXI_RVALID && M_AXI_RREADY` 握手时采样 | 协议标准接口保留输入；当前 RTL 实现不依据 `SLVERR`/`DECERR` 编码触发总线异常。 |
| `M_AXI_RLAST` | 模块输入 | `1` | 读突发末拍标识 | `M_AXI_RVALID` 为高时有效 | 单拍读事务默认每拍即末拍。 |
| `M_AXI_RVALID` | 模块输入 | `1` | 读数据有效信号 | `M_AXI_RVALID && M_AXI_RREADY` 完成读数据接收 | 接收后释放读在途队列队头，并根据是否跨字边界首拍或次拍触发写回或拼接锁存。 |
| `M_AXI_RREADY` | 模块输出 | `1` | 主设备读数据就绪信号 | 普通模式在 `!split_load_valid_q` 时为 `1'b1`；原子模式仅 `AMO_R` 状态为 `1'b1` | 跨字边界加载处于拼接写回拍时主动拉低一拍，避免新到达的普通读响应与拼接结果争用写回端口。 |

### 5.2.2 内部控制、写回与 LSU L0 Cache 及早期 DTCM 读扩展接口

| 信号 | 方向 | 位宽 | 功能 | 有效条件 | 暂停、错误与复位行为 |
| --- | --- | ---: | --- | --- | --- |
| `clk` | 模块输入 | `1` | 处理器时钟 | 上升沿触发全部时序逻辑 | 无复位要求。 |
| `rst_n` | 模块输入 | `1` | 低有效异步复位 | 低电平时复位控制状态与队列有效位 | 复位清空所有队列计数、有效位、拆分状态与原子状态机；宽数据寄存器免异步复位以优化面积与时序。 |
| `req_mem_i` | 模块输入 | `1` | 上游访存请求总有效标志 | 无中断（`!int_assert_i`）时生效 | 遇中断时立即屏蔽，不写入输入队列也不触发总线握手。 |
| `mem_op_lb_i` | 模块输入 | `1` | 有符号字节加载指令标志 | `req_mem_i && mem_op_load_i` 时有效 | 随请求编码为 `load_type` 存入队列。 |
| `mem_op_lh_i` | 模块输入 | `1` | 有符号半字加载指令标志 | `req_mem_i && mem_op_load_i` 时有效 | RV32 偏移为 `3` 且启用跨字边界拆分时触发两拍读。 |
| `mem_op_lw_i` | 模块输入 | `1` | 有符号字加载指令标志 | `req_mem_i && mem_op_load_i` 时有效 | RV32 偏移非 `0` 且启用跨字边界拆分时触发两拍读。 |
| `mem_op_lbu_i` | 模块输入 | `1` | 无符号字节加载指令标志 | `req_mem_i && mem_op_load_i` 时有效 | 随请求编码为 `load_type` 存入队列。 |
| `mem_op_lhu_i` | 模块输入 | `1` | 无符号半字加载指令标志 | `req_mem_i && mem_op_load_i` 时有效 | RV32 偏移为 `3` 且启用跨字边界拆分时触发两拍读。 |
| `mem_op_lwu_i` | 模块输入 | `1` | 无符号字加载指令标志 | 仅 `ENABLE_RV64 = 1'b1` 时生效 | RV32 配置下内部恒置为 `1'b0`。 |
| `mem_op_ld_i` | 模块输入 | `1` | 双字加载指令标志 | 仅 `ENABLE_RV64 = 1'b1` 时生效 | RV32 配置下内部恒置为 `1'b0`。 |
| `mem_op_load_i` | 模块输入 | `1` | 加载类操作总标志 | `req_mem_i` 为高时有效 | 与 `mem_op_store_i` 互斥，区分读写通道。 |
| `mem_op_store_i` | 模块输入 | `1` | 存储类操作总标志 | `req_mem_i` 为高时有效 | 与 `mem_op_load_i` 互斥，驱动写通道与一致性更新。 |
| `mem_op_sb_i` | 模块输入 | `1` | 字节存储指令标志 | `req_mem_i && mem_op_store_i` 时有效 | 编码为存储尺寸 `MEM_SIZE_BYTE`。 |
| `mem_op_sh_i` | 模块输入 | `1` | 半字存储指令标志 | `req_mem_i && mem_op_store_i` 时有效 | RV32 偏移为 `3` 且启用跨字边界拆分时触发两拍写。 |
| `mem_op_sw_i` | 模块输入 | `1` | 字存储指令标志 | `req_mem_i && mem_op_store_i` 时有效 | RV32 偏移非 `0` 且启用跨字边界拆分时触发两拍写。 |
| `mem_op_sd_i` | 模块输入 | `1` | 双字存储指令标志 | 仅 `ENABLE_RV64 = 1'b1` 时生效 | RV32 配置下内部恒置为 `1'b0`。 |
| `mem_op_amo_i` | 模块输入 | `1` | 原子内存操作标志 | `ENABLE_A = 1'b1` 且 `req_mem_i` 为高时有效 | 置位时屏蔽普通请求入口并转入原子串行状态机。 |
| `mem_amo_op_i` | 模块输入 | `AMO_OP_WIDTH`（4） | 原子操作子类型编码 | `req_mem_i && mem_op_amo_i` 时有效 | 区分 `LR`、`SC` 与九种读改写原子算术逻辑操作。 |
| `mem_op_amo_d_i` | 模块输入 | `1` | 64 位双字原子操作标志 | `ENABLE_A && ENABLE_RV64` 时有效 | RV32 配置下恒视为 `1'b0`（仅 32 位字原子操作）。 |
| `rd_addr_i` | 模块输入 | `5` | 目标通用寄存器编号 | 加载或原子请求有效时采样 | `COMPACT_STAGE3_WADDR = 1'b1` 时内部替换为零寄存器以节省存储宽度。 |
| `mem_addr_i` | 模块输入 | `C_M_AXI_ADDR_WIDTH` | 有效访存字节地址 | `req_mem_i` 为高时有效 | 低位字节偏移用于格式化与跨字边界拆分，完整地址送入 AXI 通道。 |
| `mem_wdata_i` | 模块输入 | `REG_DATA_WIDTH` | 存储源数据或原子 `rs2` 数据 | 存储或原子请求有效时采样 | RV32 跨字边界使能配置下按地址低 2 位左移至目标字节通道。 |
| `mem_wmask_i` | 模块输入 | `C_M_AXI_DATA_WIDTH/8` | AGU 生成的初始字节写掩码 | 存储或原子请求有效时采样 | 跨字边界写时由拆分逻辑替换为首拍与次拍掩码。 |
| `commit_id_i` | 模块输入 | `COMMIT_ID_WIDTH`（2） | 提交顺序编号 | `req_mem_i` 有效或三级流水线原子延后补发时采样 | 随在途队列传递并在加载写回时原样返回。 |
| `stage3_ticket_valid_i` | 模块输入 | `1` | 提交有效标识 | 与 `commit_id_i` 配对传递 | 独立于可复用的编号值，用于区分有效在途完成归属。 |
| `int_assert_i` | 模块输入 | `1` | 中断触发屏蔽信号 | 任意周期有效 | 为高时阻断新请求入队、阻断总线握手与单周期命中，并在 `AMO_IDLE` 下清除 `LR`/`SC` 保留标志。 |
| `mem_stall_o` | 模块输出 | `1` | 流水线访存阻塞指示 | 组合输出，驱动上游暂停 | 普通请求遇输入队列满且无中断，或原子操作尚未到达完成拍时为高；复位后为 `1'b0`。 |
| `mem_busy_o` | 模块输出 | `1` | 访存在途忙碌指示 | 组合输出，用于栅栏或同步等待 | 存在待发写请求、写数据未空、写响应未清空、原子忙碌、跨字边界拆分或拼接写回活跃时为高；复位后为 `1'b0`。 |
| `lsu_hot_cache_hit_i` | 模块输入 | `1` | 发射级 L0 命中或早期 DTCM 读就绪指示 | `ENABLE_LSU_HOT_CACHE = 1'b1` 时生效 | 由发射级目录或早期 DTCM 读控制寄存输出；LSU 叠加本地空闲条件后决定是否零总线延迟完成。 |
| `lsu_hot_cache_way_i` | 模块输入 | `1` | 发射级 LSU L0 Cache 命中路号 | `LSU_HOT_CACHE_WAYS = 2` 且非早期读模式命中时有效 | 单路配置或早期 DTCM 读模式下忽略。 |
| `dtcm_early_rdata_i` | 模块输入 | `C_M_AXI_DATA_WIDTH` | 发射级早期 DTCM 读返回数据 | `USE_EARLY_DTCM_READ = 1'b1` 时有效 | 来自 `dtcm_wrapper`（含同拍同字写旁路），在命中拍直接送入浅层加载格式化器。 |
| `lsu_early_dtcm_ready_o` | 模块输出 | `1` | 早期 DTCM 读允许指示 | `USE_EARLY_DTCM_READ = 1'b1` 时有效 | 由 6 个触发器组成的空闲状态、非原子请求及当前执行级指令非阻塞条件构成，在顶层叠加 `dtcm_gnt_i && !dtcm_axi_rd_busy_i` 后送往发射级。 |
| `lsu_hot_cache_ready_o` | 模块输出 | `1` | LSU L0 Cache 或早期读可服务就绪指示 | `ENABLE_LSU_HOT_CACHE = 1'b1` 时输出 | 当输入队列、读队列、写队列副本均空且无原子或拆分活跃时为高。 |
| `lsu_hot_cache_meta_valid_o` | 模块输出 | `1` | LSU L0 Cache 目录更新有效 | 写地址握手或可缓存读响应回填时拉高 | 通知发射级同步更新标签与有效位目录；早期 DTCM 读或关闭时恒为 `1'b0`。 |
| `lsu_hot_cache_meta_addr_o` | 模块输出 | `C_M_AXI_ADDR_WIDTH` | 目录更新对应的自然字地址 | `lsu_hot_cache_meta_valid_o` 为高时有效 | 写更新或写失效优先于同周期读回填地址。 |
| `lsu_hot_cache_meta_way_o` | 模块输出 | `1` | 目录更新目标路号 | `lsu_hot_cache_meta_valid_o` 为高时有效 | 写失效时固定为 `1'b0`，写更新或读回填时输出目标分配路。 |
| `lsu_hot_cache_meta_clear_o` | 模块输出 | `1` | 目录项失效或整表清除标志 | 原子活跃、部分字节写或跨字边界写时为高 | 指示发射级清除对应组项或整表有效位。 |
| `lsu_hot_cache_meta_live_store_valid_o` | 模块输出 | `1` | 直通存储目录事件有效 | 空队直通可缓存存储完成写地址握手时为高 | 供发射级快速区分互斥存储来源并做冲突检查。 |
| `lsu_hot_cache_meta_live_store_beat_o` | 模块输出 | `DTCM_ADDR_WIDTH - log2(BUS_BYTES)` | 直通存储紧凑字地址 | 与直通存储有效位同步 | 省去发射级从完整 AXI 地址重新截取的组合级数。 |
| `lsu_hot_cache_meta_queued_store_valid_o` | 模块输出 | `1` | 排队存储目录事件有效 | 输入队列队头可缓存存储完成写地址握手时为高 | 与直通存储、拆分存储事件严格互斥。 |
| `lsu_hot_cache_meta_queued_store_beat_o` | 模块输出 | `DTCM_ADDR_WIDTH - log2(BUS_BYTES)` | 排队存储紧凑字地址 | 与排队存储有效位同步 | 直接取自输入队列队头预存字段。 |
| `lsu_hot_cache_meta_split_store_valid_o` | 模块输出 | `1` | 跨字边界第二拍存储目录事件有效 | 跨字边界写第二拍可缓存存储完成写地址握手时为高 | 触发对应组失效。 |
| `lsu_hot_cache_meta_split_store_beat_o` | 模块输出 | `DTCM_ADDR_WIDTH - log2(BUS_BYTES)` | 跨字边界第二拍存储紧凑字地址 | 与跨字边界存储有效位同步 | 直接取自拆分第二拍地址寄存器。 |
| `lsu_hot_cache_meta_fill_valid_o` | 模块输出 | `1` | 读回填目录事件有效 | 无同拍存储、无原子且在途读未过期时随读响应为高 | 通知发射级写入新标签与有效位。 |
| `lsu_hot_cache_meta_fill_beat_o` | 模块输出 | `DTCM_ADDR_WIDTH - log2(BUS_BYTES)` | 读回填紧凑字地址 | 与读回填有效位同步 | 由读在途队列寄存的标签与组索引直接拼接。 |
| `lsu_hot_cache_meta_store_pending_valid_o` | 模块输出 | `1` | 预握手存储冲突取消通知有效 | 可缓存存储准备就绪但尚未完成写地址握手时为高 | 仅取消发射级同组推测查找，不改动标签目录与数据阵列。 |
| `lsu_hot_cache_meta_store_pending_beat_o` | 模块输出 | `DTCM_ADDR_WIDTH - log2(BUS_BYTES)` | 预握手存储冲突紧凑字地址 | 与预握手取消通知同步 | 与 `M_AXI_AWREADY` 完全解耦，压缩关键路径。 |
| `lsu_hot_cache_meta_full_clear_o` | 模块输出 | `1` | 预握手整表清除通知 | 原子请求或原子忙碌时为高 | 与写地址握手解耦，提前通知发射级清空整表有效位。 |
| `lsu_hot_cache_meta_fill_preflight_o` | 模块输出 | `1` | 预握手读回填候选通知 | 可缓存且未过期读响应到达且无原子时为高 | 供发射级提前判断同组冲突，不依赖写地址握手。 |
| `reg_we_o` | 模块输出 | `1` | 寄存器写回总使能 | 普通读完成、跨字边界拼接完成、单周期命中或原子完成且 `rd != x0` 时为高 | 复位后为 `1'b0`。 |
| `reg_hot_we_o` | 模块输出 | `1` | 单周期命中写回使能 | `hot_load_dispatch_hit` 为高时有效 | 独立于 AXI 读返回路径，供下游分离识别零延迟完成。 |
| `reg_wdata_o` | 模块输出 | `REG_DATA_WIDTH` | 写回通用寄存器的数据 | `reg_we_o` 为高时有效 | 优先级依次为原子结果、单周期命中数据、跨字边界拼接数据、普通读格式化数据；前三类数据预先合并后再与普通读数据经过单级 2 选 1 多路选择器输出。 |
| `reg_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 综合写回目的寄存器编号 | `reg_we_o` 为高时有效 | 跟随当前胜出的完成类别切换。 |
| `commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 综合写回 `commit id` | `reg_we_o` 为高时有效 | 跟随当前胜出的完成类别切换。 |
| `reg_pending_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 延迟类完成（普通/拆分/原子）目的寄存器编号 | 延迟响应到达前已稳定 | 与单周期命中路径分离，缩短下游仲裁路径。 |
| `pending_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 延迟类完成 `commit id` | 延迟响应到达前已稳定 | 三级流水线原子延后补发提交标识时优先输出补发编号。 |
| `pending_ticket_valid_o` | 模块输出 | `1` | 延迟类完成提交有效标识 | 延迟响应到达前已稳定 | 用于确认延迟写回的归属合法性。 |
| `reg_hot_waddr_o` | 模块输出 | `REG_ADDR_WIDTH`（5） | 单周期命中目的寄存器编号 | `reg_hot_we_o` 为高时有效 | 直接来自当前有效请求字段。 |
| `hot_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 单周期命中 `commit id` | `reg_hot_we_o` 为高时有效 | 直接来自当前有效请求字段。 |
| `hot_ticket_valid_o` | 模块输出 | `1` | 单周期命中提交有效标识 | `lsu_hot_cache_hit && effective_ticket_valid_i` | 仅当命中且请求携带有效提交标识时为高。 |
| `reg_dtcm_bypass_lookahead_valid_o` | 模块输出 | `1` | 直通 DTCM 读提前完成宣告 | 仅 `ENABLE_DTCM_LOAD_LOOKAHEAD = 1'b1` 且满足单拍直通读条件时为高 | 跨字边界读或多条读在途排队时不触发，复位后为 `1'b0`。 |
| `reg_dtcm_bypass_lookahead_commit_id_o` | 模块输出 | `COMMIT_ID_WIDTH`（2） | 直通 DTCM 提前宣告对应的 `commit id` | 与提前宣告有效位同步 | 直接输出当前读地址握手请求的 `commit id`。 |

### 5.2.3 DTCM 路由器接口

`lsu_dtcm_router` 例化于 `core_top` 内，上游从端 `S_AXI_*` 直接连接 `u_exu` 的 M1 AXI4-Full 主端口，下游分为外部系统总线主端 `M_AXI_*` 与片上 DTCM 直连端口两组，DTCM 直连端口信号定义如下表所示。

| 信号 | 方向 | 位宽 | 功能 | 有效条件与行为说明 |
| --- | --- | ---: | --- | --- |
| `dtcm_re_o` | 模块输出 | `1` | DTCM 读使能 | 仅在 `S_AXI_ARVALID && hit_dtcm_r && dtcm_r_can_issue` 成立时拉高；在 `core_top` 中直接驱动顶层 `dtcm_re_o`，不叠加发射级早期 DTCM 读使能。 |
| `dtcm_raddr_o` | 模块输出 | `` `DTCM_ADDR_WIDTH `` | DTCM 读局部字节地址 | 直接截取 `S_AXI_ARADDR[`DTCM_ADDR_WIDTH-1:0]`。 |
| `dtcm_rdata_i` | 模块输入 | `DATA_WIDTH` | DTCM 读返回数据 | `dtcm_rvalid_i` 为高时有效；当上游 `S_AXI_RREADY` 为低时自动压入深度为 2 的移位队头防反压缓冲队列（skid 队列）。 |
| `dtcm_rvalid_i` | 模块输入 | `1` | DTCM 读返回有效 | 由 `dtcm_wrapper` 对 `dtcm_re_i` 寄存一拍生成。 |
| `dtcm_we_o` | 模块输出 | `1` | DTCM 写使能 | 同拍 `AW+W` 命中 DTCM，或已挂起 `AW` 等到 `W` 到达且 B 队列未满时拉高。 |
| `dtcm_wstrb_o` | 模块输出 | `DATA_WIDTH/8` | DTCM 写字节掩码 | 直接透传 `S_AXI_WSTRB`。 |
| `dtcm_waddr_o` | 模块输出 | `` `DTCM_ADDR_WIDTH `` | DTCM 写局部字节地址 | 存在挂起写地址时输出 `dtcm_aw_addr_q`，否则输出 `S_AXI_AWADDR[`DTCM_ADDR_WIDTH-1:0]`。 |
| `dtcm_wdata_o` | 模块输出 | `DATA_WIDTH` | DTCM 写数据 | 直接透传 `S_AXI_WDATA`。 |
| `dtcm_gnt_i` | 模块输入 | `1` | DTCM 访存授权 | 处理器直连端口享有绝对优先级，`dtcm_wrapper` 将该信号恒定拉高为 `1'b1`。 |


## 5.3 LSU 请求运作模式与微架构机理

LSU 针对不同访存特征、数据通路延迟与总线状态，划分出六类协同运作机制。以下结合当前 RTL 源码逐一阐述其触发条件、数据通路、状态流转与时序优化细节。

### 5.3.1 输入缓冲与顺序冲突控制

#### 1. 移位队头输入队列与优先级源选择

LSU 入口配置深度为 2 的输入请求 FIFO（First-In First-Out，先进先出队列），采用显式双槽位寄存器（`slot0` 与 `slot1`）实现的移位队头结构，而非带读写指针的环形数组。该结构带来两项硬件收益：其一，避免了综合工具将浅队列推导为 LUTRAM（Look-Up Table Random-Access Memory，查找表随机存取存储器）；其二，`slot0` 恒为队头，消除了出队侧的读指针多路选择器。为进一步压缩高频关键路径，`slot0` 的时钟使能 `input_fifo0_ce` 将 `M_AXI_ARREADY` 与 `M_AXI_AWREADY` 因子化至末级单层 LUT5：

`input_fifo0_ce = input_fifo0_ce_base || (input_fifo0_ce_ar_qual && M_AXI_ARREADY) || (input_fifo0_ce_aw_qual && M_AXI_AWREADY)`

其中 `input_fifo0_ce_base` 覆盖空队列入队与 LSU L0 Cache 命中弹出两种情况，使总线就绪信号仅经过单级查找表即到达寄存器使能端。

为了在总线空闲时避免额外一拍入队延迟，输入队列支持空队列同拍直通机制。LSU 内部有效请求信号 `effective_*` 按三级固定优先级选通：

1. **最高优先级（跨字边界第二拍）**：当 `ENABLE_MISALIGNED_DATA = 1'b1` 且 `split_second_valid` 为高时，强制选择预锁存的第二拍请求，防止后续普通请求插入两拍拆分事务之间。
2. **次高优先级（输入队列队头）**：当不存在待发拆分第二拍且输入队列非空时，选择 `slot0` 中的队头请求。
3. **默认直通路径（当前上游输入）**：当输入队列为空时，直接选通当前周期的普通上游请求 `normal_req_mem`。若该请求在同一周期被读地址通道、写地址通道或单周期命中路径接受，则输入队列操作码为同时推入弹出（`2'b11`），队列计数保持为 `0`；由此既实现零拍直通，又避免将 `M_AXI_ARREADY` 与 `M_AXI_AWREADY` 引入输入队列写入使能逻辑，防止上游控制形成过长组合路径。

上游新请求仅在输入队列已满（`input_fifo_full = 1'b1`）且当前存在无中断的普通请求时，才通过 `mem_stall_o` 反压流水线；因此当总线短暂繁忙或发生读写冲突时，LSU 可先缓冲最多两条普通请求以吸收短时总线停顿。

#### 2. 读在途队列、写数据缓冲队列与 4 项写响应跟踪表

由于 AXI4 读通道与写通道相互独立，LSU 维护三套在途事务队列以精确追踪每一笔已发出但尚未完成的传输：

- **读在途队列（深度 2）**：采用双槽位显式寄存器与 1 位读写指针维护。每当读地址握手成功（`normal_arvalid && M_AXI_ARREADY`）且读数据未在同拍返回时入队，保存加载类型、目的寄存器编号、字节偏移、8 位字地址、`commit id` 与提交有效标识（以及可选的跨字边界标记与 LSU L0 Cache 回填信息）；当读数据握手成功（`M_AXI_RVALID && normal_rready`）时按发出次序弹出队头。读在途队列满时阻断新的 `normal_arvalid`。
- **写数据缓冲队列（深度 2）**：用于解耦 `AW` 与 `W` 通道的握手顺序。若写数据缓冲队列为空且 `AW` 与 `W` 在同一周期完成握手，写数据直接经直通路径输出而不占用队列；若 `AW` 先于 `W` 完成握手，则将写数据与字节掩码压入写数据缓冲队列，等待 `M_AXI_WREADY` 逐项弹出；若 `W` 先于 `AW` 完成握手，则置位单比特防重发寄存器 `write_data_sent_before_addr` 并拉低 `normal_wvalid`，直到对应 `AW` 握手完成才清除该标志。该机制使 `normal_wvalid` 无需等待 `M_AXI_AWREADY`，消除了与从设备之间的写通道互锁风险。
- **写响应跟踪表（深度 4）**：所有写事务共用同一 `M_AXI_AWID`，从设备按发出次序返回 `B` 响应。每当 `AW` 通道握手成功（`write_addr_fire`），LSU 将当前请求的 8 位字地址写入 `write_resp_word_addr[write_resp_wr_ptr]`、置位对应槽位有效位 `write_resp_addr_valid` 并递增在途写响应计数 `write_resp_count`；每当 `B` 通道握手成功（`write_resp_fire`），按顺序清除最早一项有效位并递减计数。跟踪表仅对控制指针与有效位执行异步复位，地址数据位免异步复位以减少布线与查找表开销。只有当写数据缓冲队列未满且写响应跟踪表未满（`write_addr_allow = !write_fifo_full && !write_resp_full`）时，才允许发出新的写地址请求。

#### 3. 基于 8 位字地址分块比较的写后读与读后写冲突检测

为了在允许不同地址读写并发的前提下严格维护相同自然字地址的程序次序，LSU 提取有效地址的 8 位低位字索引作为保守冲突标签（`ORDER_CONFLICT_TAG_WIDTH = 8`：RV32 取 `effective_mem_addr_i[9:2]`，对应 1 KB 地址别名窗口；RV64 取 `effective_mem_addr_i[10:3]`，对应 2 KB 地址别名窗口）。采用 8 位窗口而非 30 位全地址比较，消除了宽位宽比较器及其进位链延迟，同时不会漏报真实相同地址冲突。

- **RAW（Read-After-Write，写后读）冲突检测（4 项 3 级平衡比较树）**：当待发请求为加载操作时，LSU 将其 8 位字地址与写响应跟踪表全部 4 个槽位并行比对。每个槽位的 8 位地址均拆分为 `[2:0]`、`[5:3]` 与 `{valid, [7:6]}` 三段并行比较，再经单级与门生成 `raw_entry_hit[3:0]` 并或归约为 `read_after_write_word_conflict`，将 4 项 RAW 冲突判定树压缩至 3 级 LUT。只要任一有效槽位匹配，即拉低 `read_after_write_clear` 阻断 `normal_arvalid`，直至该在途存储收到 `M_AXI_BVALID` 完成确认后下一拍放行加载。
- **WAR（Write-After-Read，读后写）冲突检测（无同拍 `RVALID` 旁路与物理槽位分块比较）**：当待发请求为存储操作时，必须防止其越过在途的同字加载先改写存储器。为切断 `AXI R -> 互连 -> AW/W` 的组合折返路径以达成 150 MHz 时序收敛，当前 RTL 将队头滞留标志直接定义为纯寄存器条件 `read_head_remains = !read_fifo_empty`，**不向 `store_after_read_conflict` 旁路同拍 `M_AXI_RVALID`**；第二项滞留标志为 `read_second_remains = (read_fifo_count == 2)`。随后，逻辑将两项滞留标志映射至物理槽位 `slot0` 与 `slot1`（`read_entry0_remains`、`read_entry1_remains`），避开比较器前的读指针多路选择，并按 `[2:0]`、`[5:3]` 与 `{remains, [7:6]}` 三段并行比较生成 `store_after_read_conflict`。冲突有效期间阻塞 `normal_awvalid` 与直通 `normal_wvalid`，待读数据完成接收并在时钟沿扣减 `read_fifo_count` 后的下一拍解除阻塞。

![LSU 常规读写与读写冲突暂停时序](figures/lsu_modes_timing.png)

如上图所示，第 1 拍 `LW W0` 经空队列直通完成 `AR` 握手进入读在途队列；第 2 拍相同字地址的 `SW W0` 到达时触发 `store_after_read`，写地址被暂停并存入输入队列（`input_fifo_cnt` 于第 3 拍变为 `1`）；第 3 拍 `LW W0` 的 `M_AXI_RVALID` 返回并当拍写回 `LD1`，由于不向同拍 WAR 旁路，本拍 `store_after_read` 保持为高；第 4 拍 `read_fifo_cnt` 清零、WAR 解除，输入队列队头 `SW W0` 发出 `AW` 与 `W` 握手，同时新到达的 `LW W0` 顺势推入输入队列（`input_fifo_cnt` 维持为 `1`）；第 5 拍至第 6 拍 `LW W0` 因 `write_resp_cnt = 1` 触发 `read_after_write` 而暂停，直至第 6 拍 `M_AXI_BVALID` 返回并清空写响应跟踪表，第 7 拍自动恢复 `AR` 握手并在第 8 拍写回结果 `LD2`。


### 5.3.2 标准自然边界加载与存储通路

对于满足自然边界且未命中单周期加速通路的常规访存请求，LSU 按如下标准读写流程运转：

1. **常规加载与并行符号位浅层格式化**：在无中断、读在途队列未满、无写后读冲突、无原子占用且无跨字边界拆分阻塞的条件下，LSU 驱动 `M_AXI_ARVALID = 1'b1` 与目标地址 `M_AXI_ARADDR`，并在 `AR` 握手成功后将请求信息压入读在途队列。当 `M_AXI_RVALID` 返回时，RV32 路径调用浅层格式化器 `format_rv32_shallow_load`：逻辑在按地址低 2 位右移对齐目标字节的同时，直接从原始 32 位读数据的四个字节最高位（`data_i[7]`、`data_i[15]`、`data_i[23]`、`data_i[31]`）并行选出符号位 `raw_sign_bit`，将符号提取与字节移位重叠在相同组合级数内完成；RV64 路径调用 `format_rv64_shallow_load` 执行 8 选 1 常量移位与 7 类加载扩展。在写回输出侧，LSU 将原子结果、单周期命中数据与跨字边界拼接结果前置合并为 `alt_reg_wdata`，使晚到的 `normal_load_data` 仅经过末级单层 2 选 1 多路选择器即可驱动 `reg_wdata_o`。
2. **常规存储路径**：在满足无中断、`write_addr_allow` 有效、无读后写冲突与无原子占用的条件下，LSU 驱动 `M_AXI_AWVALID` 与 `M_AXI_WVALID`。RV32 在启用跨字边界支持时，写数据经 `align_store_rv32` 按地址低 2 位左移至对应字节通道；字节选通掩码采用 AGU 生成的 `mem_wmask_i`。写地址握手后，该事务在收到 `M_AXI_BVALID` 前持续驻留于 4 项写响应跟踪表内，既用于 RAW 冲突防护，也维持 `mem_busy_o = 1'b1` 以满足同步指令等待要求。
3. **直通 DTCM 加载提前宣告模式**：当系统配置参数 `ENABLE_DTCM_LOAD_LOOKAHEAD = 1'b1`（即外部数据端口直连固定单周期响应的 DTCM 且无缓存插入可变延迟）时，对于落入 DTCM 地址区间、非跨字边界拆分且读在途队列即将清空（队空或仅剩 1 项且本拍正在返回）的普通加载，LSU 在 `AR` 握手当拍置位 `reg_dtcm_bypass_lookahead_valid_o` 并输出 `effective_commit_id_i`，使相关指令提前一拍唤醒。为缩短高位地址比较深度，LSU 在 `12 < HOT_CACHE_DTCM_TAG_WIDTH <= 18` 时将 `live_hit_dtcm` 拆分为 3 个并行 6 位以下分块比较器（`live_hit_dtcm_c0`、`c1`、`c2`），首级仅占 3 个并列 LUT6，输入队列队头与拆分第二拍则直接复用入队时预译码并寄存的命中标志。


### 5.3.3 跨字边界访存拆分与拼接机制

当参数 `ENABLE_MISALIGNED_DATA = 1'b1` 且处理器处于 RV32 模式（`ENABLE_RV64 = 1'b0`）时，LSU 启用硬件跨字边界拆分状态机，自动将跨越 32 位自然字边界的半字或字访存拆分为连续两拍自然字总线事务，对软件完全透明。

#### 1. 触发条件与第二拍预锁存策略

跨字边界拆分的触发条件按加载与存储分别判定，仅覆盖跨越相邻两个 32 位字的访问：

- **半字跨字边界**：`LH`、`LHU` 或 `SH` 且字节偏移 `mem_addr_index[1:0] == 2'd3`（跨越当前字的第 3 字节与下一字的第 0 字节）。
- **字跨字边界**：`LW` 或 `SW` 且字节偏移 `mem_addr_index[1:0] != 2'd0`（偏移为 `1`、`2` 或 `3`）。

第二拍目标地址固定计算为下一自然字首地址 `split_next_addr = {effective_mem_addr_i[31:2] + 1'b1, 2'b00}`，并同步预译码第二拍是否命中 DTCM（`split_second_hit_dtcm_q`）。为压缩时序路径，只要 `split_second_valid_q` 为低，LSU 便在每个时钟沿预先锁存第二拍所需的全部宽字段（操作类型、目的寄存器、第二拍地址、DTCM 命中标志、第二拍写数据与掩码、`commit id`、提交有效标识及原始偏移）；当首拍完成总线握手（`split_first_accepted`）时，仅需将单比特有效标志 `split_second_valid_q` 置 `1` 即可冻结上述寄存器，避免 `M_AXI_ARREADY` 或 `M_AXI_AWREADY` 高扇出接入宽寄存器的时钟使能端。

#### 2. 跨字边界加载的两拍读取与 24 位次拍拼接写回

跨字边界加载的首拍发出 `AR` 握手时，在读在途队列中标记 `split_first = 1'b1`，同时置位 `split_second_valid_q`；下一拍由最高优先级的第二拍路径自动向 `split_next_addr` 发出第二次 `AR` 握手并在读在途队列中标记 `split_second = 1'b1`。

在读数据返回侧，LSU 按如下两阶段完成拼接：

1. **首拍数据暂存**：当首拍 `M_AXI_RVALID` 到达（`queued_read_response && curr_split_first`）时，LSU 屏蔽普通写回使能（`normal_nonsplit_load_response = 1'b0`），将返回的 32 位首字锁存入 `split_read_hold_data_q` 并置位 `split_read_hold_valid_q`。
2. **次拍捕获与次拍后一拍独占写回**：当次拍 `M_AXI_RVALID` 到达（`split_load_capture`）时，LSU 锁存首字、次字的低 24 位（`M_AXI_RDATA[23:0]`）、原始偏移与写回信息，并在下一拍置位 `split_load_valid_q`。由于 RV32 偏移 1、2、3 分别仅需次字的低 8、16、24 位，裁剪高 8 位可消除无效寄存器位。在 `split_load_valid_q = 1'b1` 这一拍，硬件按偏移完成字节拼接（半字跨字边界拼接为 `{second[7:0], first[31:24]}`；字跨字边界按偏移 1、2、3 分别拼接为 `{second[7:0], first[31:8]}`、`{second[15:0], first[31:16]}`、`{second[23:0], first[31:24]}`），随后执行 `LH`/`LHU`/`LW` 符号或零扩展并独占写回通道。

#### 3. 跨字边界存储的数据重组与字节选通掩码

跨字边界存储首拍直接复用常规移位输出 `align_store_rv32(data, idx)` 并替换首拍写掩码，第二拍输出预先移位截断的高位字节与次拍写掩码，各偏移组合的精确对应关系如下表所示。

| 原始指令 | 字节偏移 `idx` | 首拍写数据 `M_AXI_WDATA` | 首拍字节掩码 `WSTRB` | 次拍写数据 `split_store_second_data32` | 次拍字节掩码 `WSTRB` |
| --- | :---: | --- | :---: | --- | :---: |
| `SW` | `2'd1` | `{w[23:0], 8'b0}` | `4'b1110` | `{24'b0, w[31:24]}` | `4'b0001` |
| `SW` | `2'd2` | `{w[15:0], 16'b0}` | `4'b1100` | `{16'b0, w[31:16]}` | `4'b0011` |
| `SW` | `2'd3` | `{w[7:0], 24'b0}` | `4'b1000` | `{8'b0, w[31:8]}` | `4'b0111` |
| `SH` | `2'd3` | `{w[7:0], 24'b0}` | `4'b1000` | `{24'b0, w[15:8]}` | `4'b0001` |

#### 4. 拆分期间的阻塞规则

为确保两条子事务构成不可分割的逻辑访存且写回端口无争用，LSU 在拆分期间执行四项阻塞规则：

- **第二拍待发期（`split_second_valid = 1'b1`）**：有效请求选择器强制锁定拆分第二拍，输入队列与上游直通请求均被抢占；上游新到达的普通请求先进入输入队列缓冲，队列满时拉高 `mem_stall_o` 暂停发射。
- **拆分在途忙碌期（`split_pending_busy = split_second_valid || split_read_hold_valid`）**：除拆分第二拍自身外，所有新的普通读请求均被禁止发起 `normal_arvalid`，防止多笔跨字边界读交错破坏单一首拍保持寄存器；同时禁用单周期命中服务。
- **拼接写回独占拍（`split_load_valid_q = 1'b1`）**：LSU 同时拉低 `normal_arvalid` 与 `M_AXI_RREADY`，并禁止单周期命中，保证跨字边界加载拼接结果独占通用寄存器写回端口一拍。
- **全局忙碌维护**：`split_req`、`split_pending_busy` 与 `split_load_valid_q` 任一为高时均驱动 `mem_busy_o = 1'b1`，阻止原子操作或同步栅栏提前放行。

#### 5. 跨字边界存储与加载的地址、字节选通及数据移位实例

**实例一：RV32 跨字边界字存储（`SW` 访问 DTCM 地址 `0x0900_0006`，源数据 `32'h1234_5678`）**

该请求的目标字节偏移为 `mem_addr_index = 2'd2`，满足字跨字边界条件（`split_store_word_cross = 1'b1`），且高位标签匹配标准 64 KB DTCM 区间（`live_hit_dtcm = 1'b1`）。LSU 自动生成连续两拍写事务：

1. **首拍写事务**：`M_AXI_AWADDR = 32'h0900_0006`（对应自然字 `0x0900_0004`），`align_store_rv32(32'h1234_5678, 2'd2)` 将源数据左移 16 位输出 `M_AXI_WDATA = 32'h5678_0000`，首拍字节选通替换为 `M_AXI_WSTRB = 4'b1100`，仅将低两字节 `8'h78` 与 `8'h56` 分别写入地址 `0x0900_0006` 与 `0x0900_0007`。
2. **次拍写事务**：第二拍预锁存地址为 `split_next_addr = {30'h0240_0001 + 1'b1, 2'b00} = 32'h0900_0008`，次拍数据重组为 `split_store_second_data32 = {16'b0, 16'h1234} = 32'h0000_1234`，次拍字节选通为 `M_AXI_WSTRB = 4'b0011`，将高两字节 `8'h34` 与 `8'h12` 分别写入地址 `0x0900_0008` 与 `0x0900_0009`。在 LSU L0 Cache 模式下，两拍写地址握手均触发 `hot_store_clear_req`，分别使两个相邻字所在的缓存组失效。

**实例二：RV32 跨字边界有符号半字加载（`LH` 访问 DTCM 地址 `0x0900_0013`）**

假设存储器自然字 `0x0900_0010` 存放 `32'hFE11_2233`（地址 `0x0900_0013` 处字节为 `8'hFE`），相邻自然字 `0x0900_0014` 存放 `32'h4455_6680`（地址 `0x0900_0014` 处字节为 `8'h80`）。该请求偏移为 `mem_addr_index = 2'd3`，触发半字跨字边界拆分（`split_load_half_cross = 1'b1`）：

1. **两拍读地址发出**：首拍向 `M_AXI_ARADDR = 32'h0900_0013` 发出 `AR` 握手，在读在途队列标记 `split_first = 1'b1`；下一拍由预锁存通道向 `split_next_addr = 32'h0900_0014` 发出次拍 `AR` 握手，标记 `split_second = 1'b1` 与 `split_index = 2'd3`。
2. **首拍暂存与次拍低 24 位捕获**：首拍 `R` 返回 `32'hFE11_2233` 后存入 `split_read_hold_data_q` 且不触发写回；次拍 `R` 返回 `32'h4455_6680` 时，硬件仅截取低 24 位 `24'h55_6680` 锁存入 `split_load_second_data_q`，并在下一拍置位 `split_load_valid_q = 1'b1`。
3. **独占拍拼接与符号扩展**：在 `split_load_valid_q = 1'b1` 当拍，LSU 拉低 `M_AXI_RREADY`，按半字跨字边界规则拼接出 `split_half_result16 = {second[7:0], first[31:24]} = {8'h80, 8'hFE} = 16'h80FE`，再以第 15 位（`1'b1`）执行有符号扩展，最终经 `reg_wdata_o` 向目的寄存器写回 `32'hFFFF_80FE`。


### 5.3.4 LSU L0 Cache 与早期 DTCM 读协同机制

当 `ENABLE_LSU_HOT_CACHE = 1'b1` 时，LSU 根据处理器配置静态选择两种单周期 DTCM 加载加速模式：

- **早期 DTCM 读模式（`USE_EARLY_DTCM_READ = 1'b1`）**：在 5 级流水线 RV32 且非寄存 DTCM 输出（`DTCM_REGISTER_RDATA = 0`）的性能配置下自动生效。发射级在上一拍直接对 DTCM 发起投机读（由 `dtcm_wrapper` 提供同拍同字写旁路），并在执行拍经 `dtcm_early_rdata_i` 将最新自然字送入 LSU，复用单周期命中写回通道 `reg_hot_we_o` 零气泡完成装载，不例化 LSU 内部分布式随机存取存储器，消除 LSU L0 Cache 未命中惩罚与标签目录面积开销。
- **LSU L0 Cache 模式（`USE_EARLY_DTCM_READ = 1'b0`）**：在 RV64、3/4 级流水线或启用 `DTCM_REGISTER_RDATA = 1` 的配置下生效，采用发射级标签目录与 LSU 内部数据阵列分离的分布式协同架构。

#### 1. LSU L0 Cache 分布式协同组织与相联结构

- **容量与相联度**：总表项数 `HOT_CACHE_DEPTH` 向上规整为 2 的幂（最大 128 项，典型配置为 64 项）。当 `LSU_HOT_CACHE_WAYS = 1`（或总深度为 1）时，构造成单路直接相联结构，不生成替换状态寄存器；当 `LSU_HOT_CACHE_WAYS = 2` 且总深度大于 1 时，构造成二路组相联结构，每组维护 1 比特受害路指示 `hot_victim_way`，仅在发生真实数据写入（写更新或读回填）或命中读时翻转指向另一路。
- **发射级标签目录与挂起更新旁路匹配**：发射级保存各组各路的标签与有效位，并通过挂起更新旁路匹配单元在上一拍目录更新写入物理存储器之前，以组合旁路将挂起更新实时覆盖到当前查找结果上，保证相邻周期背靠背访问可见最新状态。
- **LSU 内部数据阵列**：使用整字统一写使能的分布式随机存取存储器 `hot_data_mem[0:HOT_CACHE_DEPTH-1]` 存储 32 位或 64 位自然字数据，避免按字节拆分写使能导致的查找表资源碎片化。

#### 2. 单周期命中快速加载路径

发射级将查找并寄存后的命中指示 `lsu_hot_cache_hit_i`（在 LSU L0 Cache 模式下还附带 `lsu_hot_cache_way_i`）送入 LSU。LSU 结合本地纯触发器空闲标志 `hot_cache_idle_ff` 与 `!atomic_req` 判定可服务条件。在早期 DTCM 读模式下，LSU 额外引入预寄存联合空闲标志 `early_dtcm_r_amo_idle_q`（合并 `read_fifo_empty_next`、`!split_load_capture` 与 `amo_idle_next`），将 `hot_cache_idle_ff` 压缩至 4 个纯触发器（单级 LUT4）；在 LSU L0 Cache 模式下，`hot_cache_idle_ff` 由 `input_fifo_empty`、`read_fifo_empty`、`write_fifo_empty_for_hot_cache`、`amo_idle_ff`、`!split_pending_busy_for_hot_cache` 与 `!split_load_valid_q` 组成，全部使用独立寄存状态副本，避免高扇出计数比较器落入命中关键路径。

当 `hot_load_dispatch_hit = hot_cache_idle_ff && lsu_hot_cache_hit_i && !int_assert_i && !atomic_req` 成立时：

- 立即抑制 `normal_arvalid`，不向内部 M1 AXI 接口发出读事务；
- 直接从 `dtcm_early_rdata_i`（早期 DTCM 读模式）或 `hot_data_mem[hot_req_entry]`（LSU L0 Cache 模式）取得自然字，经独立的浅层加载格式化器完成字节提取与符号或零扩展；
- 在请求到达的同一时钟周期拉高 `reg_hot_we_o` 与 `reg_we_o`，将结果连同 `effective_rd_addr_i` 与 `effective_commit_id_i` 写回，实现零总线延迟加载。

若命中指示到达时 LSU 本地存在未完成队列、原子操作或跨字边界拆分（`hot_cache_can_serve = 1'b0`），则自动回退为常规 AXI 加载路径，保证数据一致性与顺序性。

![LSU L0 Cache 单周期命中加载与跨字边界两拍拆分加载对比时序](figures/lsu_l0_split_timing.png)

上图对比了两种典型路径的周期开销：第 1 拍单周期命中 `LW` 在 `lsu_hot_hit_i` 有效且本地空闲时，无需发起 `M_AXI_ARVALID`，同拍即拉高 `reg_hot_we_o` 与 `reg_we_o` 输出格式化结果；第 3 拍到达的跨字边界 `LW(+2)` 依次在第 3 拍与第 4 拍发出两次 `AR` 握手，第 4 拍首字 `W0` 写入保持寄存器（`split_hold_vld` 于第 5 拍置高），第 5 拍次字 `W1` 触发低 24 位捕获，第 6 拍在 `split_load_vld_q = 1` 且拉低 `M_AXI_RREADY` 独占写回端口的条件下完成拼接与最终写回。

#### 3. 读未命中回填、在途过期拦截与写更新/写失效策略

在 LSU L0 Cache 模式下，模块仅在读未命中返回与存储写地址握手时维护一致性，严格区分四种情形：

- **读未命中回填与在途过期拦截**：非跨字边界且落入 DTCM 可缓存区间的读请求在 `AR` 握手入队时，同步记录 `read_fifo*_hot_cacheable = 1'b1`、组索引、标签与预分配路号，并将过期标志 `read_fifo*_hot_stale` 清零。在读响应返回前，若发生同组存储事件（`hot_meta_store_raw && (read_fifo*_hot_idx == store_meta_idx)`），则将对应在途读项的 `hot_stale` 置 `1`；若触发原子整表清除，则将全部在途读项的 `hot_stale` 置 `1`。当读数据返回时，已标记过期的项仅正常写回通用寄存器，禁止回填至 LSU L0 Cache；未过期且当拍无同组存储冲突的响应则写入 `hot_data_mem`，同时向发射级发出 `lsu_hot_cache_meta_fill_valid_o` 更新目录。
- **整字非跨字边界存储（写更新）**：当落入 DTCM 区间的非跨字边界存储具有完整字节写掩码（`&mem_wmask_i == 1'b1`，即 RV32 的自然字 `SW` 或 RV64 的自然双字 `SD`）且无原子活跃时，在写地址握手拍直接将新写数据写入 `hot_data_mem` 对应条目，并通知发射级更新该路标签与有效位，使紧随其后的相同地址加载可直接命中新值。
- **部分字节/半字存储与跨字边界存储（写失效）**：对于字节写（`SB`）、半字写（`SH`）或跨字边界写（包括首拍与第二拍），因未覆盖整字，LSU 置位 `hot_store_clear_req` 与 `lsu_hot_cache_meta_clear_o`，使对应组在发射级目录中失效，同时抑制同周期可能并行的读回填写使能。
- **原子操作（整表清除）**：只要 `atomic_req || atomic_busy` 为高，LSU 即拉高 `lsu_hot_cache_meta_full_clear_o` 与 `lsu_hot_cache_meta_clear_o`，清空发射级全部标签有效位并标记所有在途读过期。

#### 4. 预握手冲突取消通知与写地址握手末端单级选通

为避免 `M_AXI_AWREADY` 成为 LSU L0 Cache 控制与发射级之间的时序瓶颈，设计将目录冲突判断与物理写使能分为两级解耦：

- **预握手冲突取消通知**：当一条可缓存存储因读后写冲突暂未发出 `AW` 握手时，其目标组索引已经稳定。LSU 通过 `lsu_hot_cache_meta_store_pending_valid_o` 与 `lsu_hot_cache_meta_store_pending_beat_o` 向发射级输出不依赖 `M_AXI_AWREADY` 的早期组索引取消通知，阻止发射级在该存储等待期间保留同组的陈旧命中结果；`lsu_hot_cache_meta_full_clear_o` 与 `lsu_hot_cache_meta_fill_preflight_o` 同样与写地址握手完全解耦。预握手取消通知仅作用于发射级当拍查找过滤，不提前改写标签目录或数据阵列。
- **写地址握手末端选通**：LSU 在预握手阶段独立算好 `hot_store_alloc_preflight`、`hot_store_clear_preflight`、`hot_fill_candidate` 与 `hot_mem_wr_en_on_aw`（所有项均不依赖 `M_AXI_AWREADY`），最终数据阵列写使能仅以单级 2 选 1 选通实现：`hot_mem_wr_en = write_addr_fire ? hot_mem_wr_en_on_aw : hot_fill_candidate`。该结构将 `M_AXI_AWREADY` 推至分布式随机存取存储器写使能前的末级单层查找表，压缩了高频综合路径。

#### 5. MMIO 地址区间自动绕过规则

LSU L0 Cache 与早期 DTCM 读的可缓存性判定均由地址高位标签 `effective_hit_dtcm` 决定：

`live_hit_dtcm = (mem_addr_i[C_M_AXI_ADDR_WIDTH-1 : DTCM_ADDR_WIDTH] == HOT_CACHE_DTCM_TAG)`

其中 `HOT_CACHE_DTCM_TAG` 取自 `` `DTCM_BASE_ADDR `` 的高位段：标准 64 KB 配置下 `` `DTCM_BASE_ADDR = 0x0900_0000 ``、`` `DTCM_ADDR_WIDTH = 16 ``，有效范围为 `0x0900_0000` 至 `0x0900_FFFF`；JYD 平台 256 KB 配置下 `` `DTCM_ADDR_WIDTH = 18 ``（对应 `0x0900_0000` 至 `0x0903_FFFF` 的 256 KB 映射窗口）。所有落在该区间之外的地址——包括全部外设 MMIO（Memory-Mapped I/O，内存映射输入输出）寄存器空间、BootROM 与外部 SRAM——其 `effective_hit_dtcm` 恒为 `1'b0`：发射级目录或早期 DTCM 读路径强制压低命中输出，LSU 既不将 MMIO 读响应回填至数据阵列，也不因 MMIO 存储触发缓存分配，自动绕过 LSU L0 Cache 并直达外部 AXI4 总线。

#### 6. 早期 DTCM 读、同拍写 RAW 旁路与浅层格式化实例

**实例三：RV32 同拍 DTCM 字节写（`SB`）与发射级早期投机读（`LB`）访问地址 `0x0900_0021`**

假设 DTCM 自然字 `0x0900_0020` 原存数据为 `32'h1122_3344`。在某一周期，执行级执行 `SB` 向地址 `0x0900_0021` 写入字节 `8'hA5`（`dtcm_we_o = 1'b1`，`dtcm_waddr_o = 16'h0021`，`dtcm_wstrb_o = 4'b0010`，`dtcm_wdata_o = 32'h0000_A500`），同时发射级为紧随其后的 `LB` 指令向同一地址 `16'h0021` 发起早期投机读：

1. **同拍 RAW 旁路合入**：在 `dtcm_wrapper` 内，因为 `dtcm_we_i = 1'b1` 且读写字地址 `core_rword == core_wword == 14'h0008`，无需等待 `dtcm_re_i` 即置位 `raw_hit_d = 1'b1`，寄存写掩码 `4'b0010` 与写数据 `32'h0000_A500`。下一拍 BRAM 读出旧字 `32'h1122_3344` 后，按字节掩码将第 1 字节替换为 `8'hA5`，经 `dtcm_early_rdata_i` 向 LSU 输出最新字 `32'h1122_A544`。
2. **并行符号位浅层格式化**：下一拍 `LB` 进入执行级，满足 `hot_load_dispatch_hit = 1'b1`，`format_rv32_shallow_load` 根据 `index_i = 2'd1` 将 `32'h1122_A544` 右移 8 位得到 `aligned_word = 32'h0011_22A5`，同时并行选出原始字节 1 的最高位 `raw_sign_bit = data_i[15] = 1'b1`（`sign_en = 1'b1`），在当拍直接经 `reg_hot_we_o` 与 `reg_wdata_o` 写回符号扩展结果 `32'hFFFF_FFA5`，全程消耗 0 拍总线等待周期。


### 5.3.5 DTCM 与 AXI 双路由仲裁及 150 MHz 时序解耦

为使单周期 DTCM 直连访存与外部系统 AXI4-Full 访存共享 LSU 统一的内部 M1 主端口并满足 150 MHz 时序收敛，Alkaid 在 `core_top` 中引入 `lsu_dtcm_router`，并与 `exu_lsu`、`dtcm_wrapper` 协同完成了早期 DTCM 读路径解耦。

#### 1. 双路由地址译码与跨通路在途互斥保序

`lsu_dtcm_router` 将上游 `S_AXI_ARADDR` 与 `S_AXI_AWADDR` 的高位段与 `` `DTCM_BASE_ADDR `` 比对，生成 `hit_dtcm_r` 与 `hit_dtcm_w` 两个路由标志。由于 DTCM 直连口响应延迟固定为 1 拍而外部 AXI4 总线响应延迟可变，路由器通过严格互斥两组在途状态保证跨通路顺序一致：

- **外部 AXI 在途跟踪**：维护 3 位读在途计数 `axi_r_cnt_q`（上限 7）、3 位写在途计数 `axi_w_cnt_q`（上限 7）、已发 `AW` 未发完 `WLAST` 计数 `axi_w_need_data_cnt_q` 及写数据超前标志 `axi_w_ahead_q`，并同步预寄存 1 比特非零与满标志（`axi_r_pending_q`、`axi_r_full_q`、`axi_w_pending_q`、`axi_w_full_q`、`axi_w_need_data_q`），归约为 `axi_busy`。
- **DTCM 在途跟踪与预寄存忙标志**：维护 2 位读在途计数 `dtcm_r_cnt_q`（上限 2）、写地址挂起标志 `dtcm_aw_pend_q`、2 项读响应防反压缓冲队列与 2 项 B 响应队列，并通过组合预计算下一拍状态寄存出单比特 `dtcm_busy_q`（等价于 `dtcm_r_pending_q || dtcm_b_valid_q || dtcm_aw_pend_q`）。
- **四路发射允许判定与同拍读写避让**：
  - `axi_w_can_issue = !dtcm_busy_q && !axi_w_full_q`：双比特纯寄存器判定（单级 LUT2），移除了对 `S_AXI_ARVALID` 的跨通道依赖，避免将 LSU 读路径 RAW 冲突链引入 `M_AXI_AWVALID` 与 `M_AXI_WVALID`。
  - `dtcm_w_can_issue = !axi_busy && !dtcm_aw_pend_q && !dtcm_b_cnt_q[1]`：支持同拍 `AW+W` 直接写入 DTCM，也支持 `AW` 先于 `W` 到达时锁存地址与 ID。
  - `dtcm_r_can_issue = !axi_busy && !dtcm_r_cnt_q[1] && (dtcm_busy_q || !S_AXI_AWVALID || hit_dtcm_w)`：当两端均空闲且同拍同时到达外部 AXI 写与 DTCM 读时，由 DTCM 读主动避让，在维持严格互斥且无死锁的同时将判定压至单级 LUT5。
  - `axi_r_can_issue = !dtcm_busy_q && !axi_r_full_q && (axi_busy || !S_AXI_AWVALID || !hit_dtcm_w)`：当两端均空闲且同拍同时到达 DTCM 写与外部 AXI 读时，由外部 AXI 读避让。

#### 2. 2 项移位队头读防反压缓冲队列与 2 项 B 响应队列

为切断上游 `S_AXI_RREADY` 与 `S_AXI_BREADY` 经组合逻辑反向传递至 `dtcm_re_o` 与 `dtcm_we_o` 的时序路径，`lsu_dtcm_router` 在 DTCM 返回侧各内置一个深度为 2 的移位队头队列：

- **DTCM 读防反压缓冲队列**：当 `dtcm_rvalid_i` 到达而 `S_AXI_RREADY` 为低时，数据与寄存的 `dtcm_rid_q` 存入 `dtcm_skid_data0_q`/`dtcm_skid_data1_q`。输出侧优先将防反压缓冲队列队头与直通 `dtcm_rvalid_i` 归并为 `resp_from_dtcm`，响应编码固定驱动 `S_AXI_RRESP = 2'b00`（`OKAY`）与 `S_AXI_RLAST = 1'b1`，仅在 `!resp_from_dtcm` 时向外部 AXI 透传 `M_AXI_RREADY`。
- **DTCM B 响应队列**：每次 `dtcm_w_fire` 成功后将 `dtcm_w_bid_in` 压入 2 项移位队头队列 `dtcm_bid0_q`/`dtcm_bid1_q`，由预寄存标志 `dtcm_b_valid_q` 直接驱动 `S_AXI_BVALID` 与 `S_AXI_BRESP = 2'b00`，并在 `dtcm_b_valid` 为高时屏蔽 `M_AXI_BREADY`，确保 DTCM 与外部写响应互不干扰。

#### 3. 早期 DTCM 读路径与 BRAM 地址多路选择器解耦

在 5 级 RV32 性能配置下，发射级早期 DTCM 读使能 `dispatch_dtcm_early_re` 若直接并入 `dtcm_re_o` 并驱动 `dtcm_wrapper` 的 BRAM 读地址多路选择器，会将译码/发射控制锥与 DTCM BRAM 地址建立时间串联，形成 150 MHz 违例路径。提交 `92a18c50` 通过跨 `core_top`、`dtcm_wrapper` 与 `exu_lsu` 三层协同解耦消除了该时序违例路径：

1. **移除 `dtcm_re_o` 中的早期 DTCM 读使能**：在 `core_top` 中，`dtcm_re_o` 仅连接路由器精确读使能 `router_dtcm_re`，不再执行 `router_dtcm_re || dispatch_dtcm_early_re`；读地址仍按 `dtcm_raddr_o = router_dtcm_re ? router_dtcm_raddr : dispatch_dtcm_early_raddr` 选通。
2. **BRAM 默认投机读与纯寄存器互斥标志**：在 `dtcm_wrapper` 中，BRAM 读地址改为默认指向处理器地址 `dtcm_raddr_i`，仅在 AXI 后门读获得授权（`axi_rd_grant = axi_rd_want_q && !axi_rd_issued_q && !dtcm_re_i`）时切换至后门地址 `ar_addr_q`（`ram_raddr = axi_rd_grant ? ar_addr_q : dtcm_raddr_i`），使 `dispatch_dtcm_early_re` 脱离 BRAM 地址选择链。同时 `dtcm_wrapper` 将纯寄存器输出 `dtcm_axi_rd_busy_o = axi_rd_want_q` 送回 `core_top`，在 AXI 后门读活跃期间直接抑制发射级早期 DTCM 读使能（`lsu_dtcm_early_ready_i = exu_lsu_early_dtcm_ready && dtcm_gnt_i && !dtcm_axi_rd_busy_i`），保证两者严格互斥。
3. **LSU 侧 6 个触发器空闲合并与外部写跟踪**：在 `exu_lsu` 中，`ext_write_pending_q` 直接复用预译码标志 `effective_hit_dtcm` 追踪在途外部非 DTCM 写事务；`early_dtcm_idle_ff` 将全部 6 个空闲触发器（`early_dtcm_r_amo_idle_q`、`input_fifo_empty`、`write_fifo_empty_for_hot_cache`、`!split_pending_busy_for_hot_cache`、`!ext_write_pending_q`、`!write_data_sent_before_addr`）合并于单级 LUT6，再配合由原始控制位构造的不超过 3 级平衡阻塞树生成 `lsu_early_dtcm_ready_o`，实现了零周期回归的 150 MHz 时序收敛。


### 5.3.6 异常处理、总线错误边界与原子串行模式

#### 1. 地址边界异常、中断屏蔽与总线错误响应（`DECERR`/`SLVERR`）边界

- **自然边界异常检测**：地址边界检查由上游 AGU 完成并经 EXU 上报至控制与异常单元。当 `ENABLE_RV64 = 1'b0` 且 `ENABLE_MISALIGNED_DATA = 1'b1` 时，AGU 将 `misaligned_load_o` 与 `misaligned_store_o` 固定置零，由 LSU 硬件拆分处理；当 `ENABLE_MISALIGNED_DATA = 1'b0`（RV32）或启用 `ENABLE_RV64 = 1'b1` 时，AGU 严格检查半字（`addr[0] != 1'b0`）、字（`addr[1:0] != 2'b00`）及双字（`addr[2:0] != 3'b000`）边界，违规时直接拉高对应加载或存储地址异常标志，不向总线提交非法访存。
- **中断抢占屏蔽**：当外部或处理器内部中断信号 `int_assert_i` 拉高时，LSU 在组合逻辑层立即阻断 `valid_op`、`should_push_input_fifo` 与 `hot_load_dispatch_hit`，防止被取消的指令进入队列或发出新总线事务；若原子状态机正处于空闲态 `AMO_IDLE`，同时清除 `LR`/`SC` 保留有效位 `reservation_valid`。
- **总线错误响应（`SLVERR`/`DECERR`）的协议与实现边界**：按照 AMBA AXI4 规范，`M_AXI_RRESP` 与 `M_AXI_BRESP` 的 `2'b10`（`SLVERR`）与 `2'b11`（`DECERR`）分别指示从设备错误与地址解码错误。`lsu_dtcm_router` 在 DTCM 直连路径固定返回 `2'b00`（`OKAY`），在外部 AXI 路径将下游 `M_AXI_RRESP`/`M_AXI_BRESP` 完整透传至上游 `S_AXI_RRESP`/`S_AXI_BRESP`；`exu_lsu` 在主接口保留了 `M_AXI_RRESP` 与 `M_AXI_BRESP` 输入端口，但在当前 RTL 实现中，对到达的 `M_AXI_RVALID` 与 `M_AXI_BVALID` 直接按正常握手完成数据写回与写响应表释放，尚未将 `SLVERR`/`DECERR` 编码转换为精确加载/存储访问错误异常（Load/Store Access Fault）。

#### 2. MMIO 不可缓存区间访问规则

落入 MMIO 地址区间的访存不仅自动绕过 LSU L0 Cache 与早期 DTCM 读通道，亦同时绕过直通 DTCM 提前完成宣告路径（`effective_hit_dtcm = 1'b0`，`dtcm_read_issue = 1'b0`），经 `lsu_dtcm_router` 路由至外部 AXI4 主端口。每次 MMIO 加载均真实发出 `AR` 事务并等待 `RVALID` 返回后写回，每次 MMIO 存储均真实发出 `AW`/`W` 事务并记录于 4 项写响应跟踪表，直至收到 `M_AXI_BVALID` 完成确认。借助 8 位字地址的写后读与读后写冲突检测以及 `lsu_dtcm_router` 的跨通路互斥机制，针对相同外设寄存器字的连续读写严格按程序次序依次执行，且在所有在途写响应返回前 `mem_busy_o` 持续保持高电平，保证软件通过同步指令或状态轮询观测到准确的外设状态。

#### 3. RV32A 与 RV64A 原子操作串行独占模式

关于原子指令集架构、锁保护机制及内存一致性规则的系统原理，集中阐述于第 2 章；本节说明 LSU 在启用 `ENABLE_A = 1'b1` 时的硬件串行执行接口、数据位宽适配与状态流转：

1. **排空普通通路与阻塞流水线**：当原子请求 `atomic_req` 到达时，立即屏蔽普通请求入口并通过 `atomic_stall` 拉高 `mem_stall_o` 暂停上游发射，同时向发射级发出 LSU L0 Cache 整表清除信号 `lsu_hot_cache_meta_full_clear_o`。原子状态机在 `AMO_IDLE` 下等待 `normal_path_idle` 成立——即输入队列空、读在途队列空、写数据缓冲队列空、4 项写响应跟踪表清空且无任何跨字边界拆分或拼接写回活跃——方可正式接管 AXI 总线。
2. **六状态串行状态机与独占锁定**：接管总线后，状态机按 `AMO_IDLE -> AMO_AR -> AMO_R -> AMO_AW -> AMO_B -> AMO_DONE -> AMO_IDLE` 依次推进，并在 `AMO_AR` 至 `AMO_B` 整个总线活动期（`amo_bus_active_q = 1'b1`）驱动 `M_AXI_AWLOCK = 1'b1` 与 `M_AXI_ARLOCK = 1'b1`，输出原生 AXI4 独占访问指示。三类原子操作的路径分支如下：
   - **`LR` 指令（`LR.W` / `LR.D`）**：在 `AMO_R` 收到旧值后记录 `reservation_addr <= amo_addr`、置位 `reservation_valid <= 1'b1`，并跳过写阶段直接转入 `AMO_DONE` 写回旧值。
   - **`SC` 指令（`SC.W` / `SC.D`）**：在 `AMO_IDLE` 核验 `reservation_valid && (reservation_addr == mem_addr_i)` 后立即清除保留标志；校验成功则预置返回值为 `0` 并直接转入 `AMO_AW` 写入新值，经 `AMO_B` 确认后进入 `AMO_DONE`；校验失败则预置返回值为 `1` 并跳过全部总线事务直达 `AMO_DONE`。
   - **九种读改写原子指令（`AMOSWAP`、`AMOADD`、`AMOXOR`、`AMOAND`、`AMOOR`、`AMOMIN`、`AMOMAX`、`AMOMINU`、`AMOMAXU`）**：在 `AMO_R` 阶段依据 32 位（`amo_calc32`）或 64 位（`amo_calc_xlen`）运算单元计算新值，同时锁存旧值作为寄存器写回结果并清除 `reservation_valid`；在 RV64 配置下，当执行 32 位字原子操作（`amo_d = 1'b0`）时，读侧按 `amo_addr[2]` 从 64 位总线的高低半字选出目标 32 位字并做符号扩展写回，写侧将 32 位新值复制为 `{2{amo_new_w}}` 配合 `amo_wmask` 写回对应半字。经 `AMO_AW`（支持 `AW` 与 `W` 同拍或分拍完成）与 `AMO_B` 确认后，于 `AMO_DONE` 拍统一写回通用寄存器并释放 `mem_stall_o`。

#### 4. L0 写同步、MMIO 绕过与原子串行读改写时序分析

下图以连续访存序列为例，综合展示了 DTCM 区间整字写更新与部分字节写失效对 `LSU L0 Cache` 目录的同步机制、MMIO 区间自动绕过 `LSU L0 Cache` 直发总线，以及原子指令触发整表清除并进入六状态独占串行状态机完成读改写事务的完整周期行为。

![LSU L0 Cache 写同步、MMIO 绕过与原子串行读改写时序图](figures/lsu_atomic_mmio_timing.png)

典型执行节拍如下：

1. **T1 拍（DTCM 整字存储写更新）**：`SW(DTCM)` 落入可缓存区间（`effective_hit_dtcm = 1`）且具备完整字节写掩码；在 `M_AXI_AW/W` 握手拍，LSU 同步将新字写入 `hot_data_mem` 并驱动目录更新（`meta_clear_o = 0`），使后续相同地址加载可直接命中最新写入值。
2. **T2 拍（DTCM 部分字节存储写失效）**：`SB(DTCM)` 仅覆盖局部字节；在写地址握手拍，LSU 拉高 `meta_clear_o = 1` 触发发射级对应组失效，确保后续加载不会读到局部陈旧数据；同拍 T1 的 `M_AXI_BVALID` 返回完成确认。
3. **T3 至 T4 拍（MMIO 自动绕过 `LSU L0 Cache`）**：`LW(MMIO)` 位于 DTCM 地址窗口之外，`effective_hit_dtcm = 0` 自动绕过 `LSU L0 Cache`，经 `lsu_dtcm_router` 直接向外部总线发出 `M_AXI_ARVALID`；T4 拍 `M_AXI_RVALID` 返回外设寄存器值并当拍通过 `reg_we_o` 写回通用寄存器，且不向 `LSU L0 Cache` 回填。
4. **T5 至 T10 拍（原子指令整表清零与独占串行读改写）**：T5 拍 `AMOADD` 到达，LSU 立即拉高 `mem_stall_o` 阻塞上游流水线并触发 `LSU L0 Cache` 整表清除（`meta_clear_o = 1`）；待普通通路排空后，状态机于 T6 至 T9 拍依次经 `AMO_AR`、`AMO_R`、`AMO_AW`、`AMO_B` 全程拉高 `M_AXI_LOCK` 完成独占读、加法运算与独占写回确认；T10 拍进入 `AMO_DONE`，通过 `reg_we_o` 将读出的原子操作旧值写回目的寄存器，并同步拉低 `M_AXI_LOCK` 与 `mem_stall_o` 释放流水线。


## 5.4 典型运作模式特征汇总

下表归纳了加载存储子系统六类主要访存路径的硬件条件、路由与总线事务数量、缓存行为及写回延迟特征，便于系统级性能评估与验证配置对照。

| 运作模式 | 生效条件 | 路由与总线事务 | L0 Cache / 早期 DTCM 读行为 | 典型写回延迟与阻塞特征 |
| --- | --- | --- | --- | --- |
| 早期 DTCM 读单周期加载 | `USE_EARLY_DTCM_READ = 1'b1`，DTCM 区间且本地与后门读空闲 | 发射级默认投机读 DTCM，无 M1 总线读事务 | `dtcm_wrapper` 同拍 RAW 旁路，不例化 LSU L0 Cache 数据阵列 | 请求到达当拍经 `reg_hot_we_o` 完成写回（0 拍总线延迟）。 |
| LSU L0 Cache 单周期命中加载 | `ENABLE_LSU_HOT_CACHE = 1'b1` 且 `USE_EARLY_DTCM_READ = 1'b0`，DTCM 命中且本地空闲 | 无总线读事务 | 命中读 `hot_data_mem`（64 项 1/2 路），二路配置翻转受害路 | 请求到达当拍经 `reg_hot_we_o` 完成写回（0 拍总线延迟）。 |
| 标准自然边界加载 | 普通可访存地址，未命中单周期加速路径 | 1 次 `AR` + 1 次 `R`（经 `lsu_dtcm_router` 分流至 DTCM 或外部 AXI） | DTCM 非跨字边界未过期读响应回填；MMIO 自动绕过 | 写后读冲突时暂停至在途写收到 `B` 响应后下一拍放行；读返回当拍写回。 |
| 标准自然边界存储 | 普通可访存地址 | 1 次 `AW` + 1 次 `W` + 1 次 `B`（经 `lsu_dtcm_router` 分流） | DTCM 整字写更新；部分写失效；MMIO 自动绕过 | 读后写冲突时暂停至在途读出队后下一拍放行（无同拍 `RVALID` 旁路）；`AW`/`W` 解耦防死锁。 |
| 跨字边界拆分加载与存储 | RV32 且 `ENABLE_MISALIGNED_DATA = 1'b1`，半字偏移 3 或字偏移非 0 | 2 次连续 `AR`/`R` 或 2 次连续 `AW`/`W`/`B` | 跨字边界读不回填；跨字边界写双拍均触发对应组失效 | 拆分加载在次拍 `R` 后下一拍独占写回（拉低 `RREADY`）；期间阻断新普通读与单周期命中。 |
| 原子串行独占访存 | `ENABLE_A = 1'b1` 且 `mem_op_amo_i = 1'b1` | 独占 `AR`/`R` 与（或）`AW`/`W`/`B`，全程置位 `LOCK` | 触发整表清除并标记全部在途读过期 | 先排空全部普通在途事务，全程阻塞流水线直至 `AMO_DONE`。 |
