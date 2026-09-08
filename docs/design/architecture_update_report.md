# 架构改进与设计文档同步说明

## 1. 文档目的与适用范围

本文以 commit id `4e0102f3b1d176e0bbd09e9b0a4937d54debf413` 为比较基准，说明此后发生硬件设计变化的处理器模块、接口和配置参数，并给出各设计文档需要同步补充的内容。本文用于维护设计资料，不代替正式出版报告。

本次同步范围包括：

- 三级、四级和五级流水线配置；
- AXI4-Lite 乒乓缓存；
- ICache（指令 Cache）和 DCache（数据 Cache）；
- LSU L0 Cache（加载存储单元第零级 Cache）；
- 增强型分支预测单元的条件分支恢复；
- RISC-V Zbc 无进位乘法扩展；
- 与上述功能相对应的模块级和整核级验证内容。

Vivado 工程脚本、目标器件工程配置和 JYD 平台适配不在本文范围内。

## 2. 设计文档同步范围

| 设计文档 | 涉及的硬件模块 | 需要同步的内容 | 当前处理方式 |
| --- | --- | --- | --- |
| `docs/design/report.md` | 处理器顶层、流水线各级、执行与写回、CSR、CLINT、PLIC、AXI 互连、AXI2APB、普通外设、Cache、性能与验证、软件 | 在原有章节中说明当前参数、端口、流水线配置、状态机、验证方法和软件组成；不写比较过程 | 设计章节、性能与验证章节及软件章节已按当前实现整合；Cache 结构保留在第 2.5 和第 5.12 节，专项性能统计单独列出范围 |
| `docs/design/axi_ingress_cache.md` | `axi_interconnect`、各乒乓缓冲器、ICache、DCache、LSU L0 Cache | 核对模块名称、读写通道行为、失效条件、参数限制和端口方向 | 以 `report.md` 第 2.5、5.9、5.12 节和 Cache 专项资料为准 |
| `docs/design/p3_p4_pipeline_design_report.md` | `core_top`、`ifu`、`idu`、`dispatch`、`hdu`、`exu`、`wbu`、`clint`、`ctrl` | 补充三级、四级、五级的寄存器位置、IRS 深度、等待项、HDU、旁路、写回和陷入保护差异 | `report.md` 第 3、5、8 节已给出当前实现，专题文档仍应保持同一寄存器边界和控制描述 |
| `docs/design/pipeline_profiles.md` | 流水线参数传递、IDU、Dispatch、HDU、EXU 和 WBU | 列出三种合法配置与每一级的实际寄存器边界，说明各配置的固定功能条件 | 以 `report.md` 第 3.1 节和性能分析中的配置表为统一定义，不能只写抽象的级数名称 |
| `docs/history/enhanced_cond_recovery_design.md` | 历史方案资料 | 不作为当前设计的编写依据；条件分支恢复应以 `enhanced_bpu`、`ifu`、`dispatch_pipe`、`exu_bru` 和 `core_top` 的当前硬件行为为准 | 仅作历史参考，不同步至正式设计资料 |
| `docs/design/single_table_bpu_refactor.md` | `enhanced_bpu`、`ifu`、`ifu_axi_master` | 按当前单份预测状态结构说明查询时序、两项预测状态数组、AXI FIFO 事件和训练次序 | 以 `report.md` 第 6.2、6.3 节的查询、训练和恢复描述为准；不能把预测状态写成由 `ifu_axi_master` 的地址或指令 FIFO 保存 |
| CPU 模块设计资料 | IFU、IDU、Dispatch、HDU、EXU、WBU、GPR、CSR | 修正端口、参数、等待项、旁路范围、写后写处理、JALR 地址计算和计数器定义 | 需要按第 3.6 节模块核对表同步 |
| SoC 与外设设计资料 | CLINT、PLIC、AXI 互连、AXI2APB、`perip_top`、Timer、SPI、I2C、UART、GPIO | 修正状态机、复位方式、中断编号、总线限制、APB 槽位和 GPIO 方向极性 | 需要按第 3.7 节模块核对表同步 |
| `docs/design/verification_report.md` | 上述全部模块 | 补充参数组合、接口暂停、命中与未命中、错误响应、参考模型比对和覆盖率统计 | 作为 `report.md` 第 1 至第 8 节验证内容的详细依据；两份文档的 Feature list、Case list 和回归数量保持一致 |
| `docs/design/README.md` | 设计资料目录 | 增加本文入口，并保持各主题文档说明一致 | 与本文同步修改 |

正式出版报告只陈述当前设计及已完成的验证结果。比较基准、受影响文件和待同步项目集中写在本文中。

## 3. 参数化流水线

`PIPELINE_STAGES` 选择的是普通单周期整数指令固定经过的主流水级数。一级流水是两个相邻寄存器边界之间的处理区间；指令保留队列、执行单元内部多周期状态和写回暂存队列不计为新增主流水级。方括号内为各配置实际使用的寄存器边界：

```text
五级：IF ─[ifu_pipe]─► ID ─[idu_id_pipe]─► Dispatch ─[dispatch_pipe]─► EX ─[WBU 结果寄存器]─► WB
四级：IF ─[ifu_pipe]─► ID + Dispatch ─[dispatch_pipe]─► EX ─[WBU 结果寄存器]─► WB
三级：IF ─[ifu_pipe]─► ID + Dispatch + EX ─[WBU 结果寄存器]─► WB
```

IF 是取指区间，ID 是译码区间，Dispatch 是寄存器读取、数据冒险检查和发射选择区间，EX 是执行区间，WB 是写回区间。`ifu_pipe` 和 WBU 结果寄存位置在三种配置中均有效；`idu_id_pipe` 只在五级配置的有效数据路径中使用；`dispatch_pipe` 在四级和五级配置中保存执行请求，在三级配置中直接传递执行请求。由此可直接确定每种配置中被合并的功能和被保留的时钟边界。

### 3.1 受影响模块

| 模块 | 设计变化 | 需要同步的设计说明 |
| --- | --- | --- |
| `alkaid_soc_top`、`core_top` | 向处理器核传递流水线级数 | 参数合法值、默认值和各配置的功能边界 |
| `ifu`、`ifu_pipe` | 三种配置均保留 `ifu_pipe`；仅五级、基础 BPU、非 C 组合选择并行 PC 寄存结构 | 请求保持、返回接收、旧批次清除和 PC 更新次序 |
| `idu`、`inst_reserve_stack`、`idu_id_pipe` | 三级使用一项 IRS 并直接输出译码，四级使用三项 IRS 并直接输出译码，五级使用三项 IRS 与 `idu_id_pipe` | 指令有效位、预测字段和异常信息的保存边界 |
| `dispatch`、`dispatch_pipe` | 三级与五级具有一项等待结构，四级没有等待结构；`dispatch_pipe` 仅四级和五级保存寄存状态 | 操作数准备、有序类限制、地址计算和异常抑制 |
| `hdu` | 三级使用四项紧凑比较结构；四级和五级使用最近分配表、依赖 commit id 与局部旁路选择状态 | RAW、WAW、清空时撤销以及完成后释放 |
| `exu`、`exu_bru`、`exu_lsu`、`exu_mul`、`exu_div` | 三级关闭 EXU 局部旁路并按 commit id 查询 rd；四级和五级保留局部旁路 | 算术、分支、访存和乘除结果的有效、暂停与写回条件 |
| `wbu` | 三级使用独立优先级与一项 ALU 暂存；四级和五级使用每个 GPR 的最新 commit id 表和 ALU/MUL FIFO | GPR 与 CSR 独立写入、完成释放和 WAW 处理 |
| `clint`、`ctrl`、`core_top` | 四级延后 CLINT 跳转；三级与五级增强 BPU 配置具有附加陷入保持；Ctrl 为纯组合控制 | 中断进入、同步异常和流水线清除的时钟关系 |

### 3.2 配置参数

| 参数 | 所在模块 | 合法值与默认值 | 功能说明 |
| --- | --- | --- | --- |
| `PIPELINE_STAGES` | `alkaid_soc_top`、`core_top` 及流水线子模块 | 合法值为 3、4、5，默认值为 5 | 选择三级、四级或五级流水线结构 |
| `COMPACT_STAGE3_WADDR` | `exu_alu`、`exu_lsu`、`exu_mul`、`exu_div`、`mul` | 由三级配置确定 | 三级配置不随执行结果重复保存 rd，WBU 按 commit id 查询目的寄存器 |
| `ENABLE_DTCM_LOAD_LOOKAHEAD` | `core_top`、`exu_lsu` | 由片上系统配置生成 | 在允许条件下提前发出紧耦合数据存储器读请求 |
| `ENABLE_CSR_READ_PREDECODE` | 全局配置与 `csr` | 0 或 1，默认值为 0 | 选择完整地址译码或紧凑读选择码；该项为编译期配置，不经 SoC 或 CPU 参数端口传递 |

`ENABLE_DTCM_LOAD_LOOKAHEAD` 只在数据主接口未插入乒乓缓冲器且 DCache 关闭时启用。任何会增加数据返回周期数的配置都必须关闭该功能，避免访存返回与执行级状态错拍。

### 3.3 第三级专用端口

| 模块 | 端口 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- | --- |
| `dispatch_pipe` | `stage3_issue_ticket_valid_i` | 输入 | 1 位 | 接收第三级发射项有效状态 |
| `dispatch_pipe` | `stage3_issue_ticket_valid_o` | 输出 | 1 位 | 向 EXU 传递第三级发射项有效状态 |
| `dispatch` | `stage3_sync_trap_i` | 输入 | 1 位 | 指示第三级同步异常，抑制错误执行和写回 |
| `dispatch` | `stage3_tag_query_valid_i` | 输入 | 1 位 | 第三级目的寄存器状态查询有效 |
| `dispatch` | `stage3_tag_query_id_i` | 输入 | `COMMIT_ID_WIDTH` 位 | 第三级目的寄存器状态查询 commit id |
| `dispatch` | `stage3_arch_live_o` | 输出 | `2^COMMIT_ID_WIDTH` 位 | 返回各 commit id 的架构写入有效状态 |
| `dispatch` | `stage3_tag_valid_o` | 输出 | 1 位 | 返回被查询项目有效状态 |
| `dispatch` | `stage3_tag_waddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 返回被查询项目的目的寄存器地址 |
| `dispatch` | `pipe_stage3_ticket_valid_o` | 输出 | 1 位 | 向执行级传递第三级发射有效状态 |
| `hdu` | `stage3_tag_query_valid_i` | 输入 | 1 位 | 查询第三级数据冒险状态项目 |
| `hdu` | `stage3_tag_query_id_i` | 输入 | `COMMIT_ID_WIDTH` 位 | 指定查询的 commit id |
| `hdu` | `stage3_arch_live_o` | 输出 | `2^COMMIT_ID_WIDTH` 位 | 返回各 commit id 的架构写入有效状态 |
| `hdu` | `stage3_tag_valid_o` | 输出 | 1 位 | 返回被查询项目有效状态 |
| `hdu` | `stage3_tag_waddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 返回被查询项目的目的寄存器地址 |
| `exu` | `stage3_issue_ticket_valid_i` | 输入 | 1 位 | 指示当前执行请求属于有效的第三级项目 |
| `exu` | `alu_ticket_valid_o` | 输出 | 1 位 | 指示算术结果属于有效的第三级项目 |
| `exu` | `mul_ticket_valid_o` | 输出 | 1 位 | 指示乘法结果属于有效的第三级项目 |
| `exu` | `div_ticket_valid_o` | 输出 | 1 位 | 指示除法结果属于有效的第三级项目 |
| `exu` | `lsu_pending_ticket_valid_o` | 输出 | 1 位 | 指示普通访存结果属于有效的第三级项目 |
| `exu` | `lsu_hot_ticket_valid_o` | 输出 | 1 位 | 指示 LSU L0 Cache 结果属于有效的第三级项目 |
| `exu` | `csr_ticket_valid_o` | 输出 | 1 位 | 指示 CSR 结果属于有效的第三级项目 |
| `wbu` | `alu_ticket_valid_i` | 输入 | 1 位 | 将第三级 ALU 项有效状态纳入写回选择 |
| `wbu` | `mul_ticket_valid_i` | 输入 | 1 位 | 将第三级 MUL 项有效状态纳入写回选择 |
| `wbu` | `div_ticket_valid_i` | 输入 | 1 位 | 将第三级 DIV 项有效状态纳入写回选择 |
| `wbu` | `csr_ticket_valid_i` | 输入 | 1 位 | 将第三级 CSR 项有效状态纳入写回选择 |
| `wbu` | `lsu_pending_ticket_valid_i` | 输入 | 1 位 | 将第三级普通 LSU 项有效状态纳入写回选择 |
| `wbu` | `lsu_hot_ticket_valid_i` | 输入 | 1 位 | 将第三级 LSU L0 Cache 项有效状态纳入写回选择 |
| `wbu` | `stage3_arch_live_i` | 输入 | `2^COMMIT_ID_WIDTH` 位 | 接收第三级各 commit id 的有效状态 |
| `wbu` | `stage3_tag_query_valid_o` | 输出 | 1 位 | 向 HDU 发起被选写回项目查询 |
| `wbu` | `stage3_tag_query_id_o` | 输出 | `COMMIT_ID_WIDTH` 位 | 指定被选写回项目的 commit id |

三级流水线的设计文档应明确：有效状态、目的寄存器和 commit id 在暂停期间保持不变；发生异常或清空时，相关状态在同一控制次序下撤销；长延迟单元只在完成事件有效且指令仍有效时进入写回。

### 3.4 顶层端口兼容性

本次架构改进通过配置参数和处理器核内部端口实现，未增加片上系统外部端口，也未改变 `core_top` 的 AXI4-Lite 与中断控制接口。

| 模块边界 | 保持不变的端口 | 位宽 | 说明 |
| --- | --- | --- | --- |
| `alkaid_soc_top` | `clk` | 1 位 | 系统主时钟保持不变 |
| `alkaid_soc_top` | `rst_n` | 1 位 | 低电平有效复位保持不变 |
| `alkaid_soc_top` | `uart0_rxd_i` | 1 位 | UART0 接收端口保持不变 |
| `alkaid_soc_top` | `uart0_txd_o` | 1 位 | UART0 发送端口保持不变 |
| `alkaid_soc_top` | `low_speed_clk_i` | 1 位 | Timer 低速计数事件输入保持不变 |
| `alkaid_soc_top` | `gpio0_in_i` | 32 位 | GPIO0 输入保持不变 |
| `alkaid_soc_top` | `gpio0_out_o` | 32 位 | GPIO0 输出保持不变 |
| `alkaid_soc_top` | `gpio0_dir_o` | 32 位 | GPIO0 顶层方向控制保持不变 |
| `alkaid_soc_top` | `gpio1_in_i` | 32 位 | GPIO1 输入保持不变 |
| `alkaid_soc_top` | `gpio1_out_o` | 32 位 | GPIO1 输出保持不变 |
| `alkaid_soc_top` | `gpio1_dir_o` | 32 位 | GPIO1 顶层方向控制保持不变 |
| `core_top` 指令主接口 | `M0_AXI_ARADDR` | `INST_ADDR_WIDTH` 位 | 读地址保持不变 |
| `core_top` 指令主接口 | `M0_AXI_ARPROT` | 3 位 | 读访问属性保持不变 |
| `core_top` 指令主接口 | `M0_AXI_ARVALID` | 1 位 | 读地址有效保持不变 |
| `core_top` 指令主接口 | `M0_AXI_ARREADY` | 1 位 | 读地址就绪保持不变 |
| `core_top` 指令主接口 | `M0_AXI_RDATA` | `BUS_DATA_WIDTH` 位 | 读数据保持不变 |
| `core_top` 指令主接口 | `M0_AXI_RRESP` | 2 位 | 读响应保持不变 |
| `core_top` 指令主接口 | `M0_AXI_RVALID` | 1 位 | 读数据有效保持不变 |
| `core_top` 指令主接口 | `M0_AXI_RREADY` | 1 位 | 读数据就绪保持不变 |
| `core_top` 数据主接口 | `M1_AXI_AWADDR` | `BUS_ADDR_WIDTH` 位 | 写地址保持不变 |
| `core_top` 数据主接口 | `M1_AXI_AWPROT` | 3 位 | 写访问属性保持不变 |
| `core_top` 数据主接口 | `M1_AXI_AWVALID` | 1 位 | 写地址有效保持不变 |
| `core_top` 数据主接口 | `M1_AXI_AWREADY` | 1 位 | 写地址就绪保持不变 |
| `core_top` 数据主接口 | `M1_AXI_WDATA` | `BUS_DATA_WIDTH` 位 | 写数据保持不变 |
| `core_top` 数据主接口 | `M1_AXI_WSTRB` | `BUS_DATA_WIDTH/8` 位 | 写字节使能保持不变 |
| `core_top` 数据主接口 | `M1_AXI_WVALID` | 1 位 | 写数据有效保持不变 |
| `core_top` 数据主接口 | `M1_AXI_WREADY` | 1 位 | 写数据就绪保持不变 |
| `core_top` 数据主接口 | `M1_AXI_BRESP` | 2 位 | 写响应保持不变 |
| `core_top` 数据主接口 | `M1_AXI_BVALID` | 1 位 | 写响应有效保持不变 |
| `core_top` 数据主接口 | `M1_AXI_BREADY` | 1 位 | 写响应就绪保持不变 |
| `core_top` 数据主接口 | `M1_AXI_ARADDR` | `BUS_ADDR_WIDTH` 位 | 读地址保持不变 |
| `core_top` 数据主接口 | `M1_AXI_ARPROT` | 3 位 | 读访问属性保持不变 |
| `core_top` 数据主接口 | `M1_AXI_ARVALID` | 1 位 | 读地址有效保持不变 |
| `core_top` 数据主接口 | `M1_AXI_ARREADY` | 1 位 | 读地址就绪保持不变 |
| `core_top` 数据主接口 | `M1_AXI_RDATA` | `BUS_DATA_WIDTH` 位 | 读数据保持不变 |
| `core_top` 数据主接口 | `M1_AXI_RRESP` | 2 位 | 读响应保持不变 |
| `core_top` 数据主接口 | `M1_AXI_RVALID` | 1 位 | 读数据有效保持不变 |
| `core_top` 数据主接口 | `M1_AXI_RREADY` | 1 位 | 读数据就绪保持不变 |
| `core_top` 中断控制接口 | `clint_int_addr_i` | `INST_ADDR_WIDTH` 位 | 陷入或返回地址保持不变 |
| `core_top` 中断控制接口 | `clint_int_jump_i` | 1 位 | 陷入跳转有效保持不变 |
| `core_top` 中断控制接口 | `clint_int_assert_i` | 1 位 | 陷入处理有效保持不变 |
| `core_top` 中断控制接口 | `clint_inst_addr_o` | `INST_ADDR_WIDTH` 位 | 当前指令地址保持不变 |
| `core_top` 中断控制接口 | `clint_inst_data_o` | `INST_DATA_WIDTH` 位 | 当前指令内容保持不变 |
| `core_top` 中断控制接口 | `clint_inst_valid_o` | 1 位 | 当前指令有效保持不变 |
| `core_top` 中断控制接口 | `clint_jump_flag_o` | 1 位 | BRU 控制转移事件保持不变 |
| `core_top` 中断控制接口 | `clint_jump_addr_o` | `INST_ADDR_WIDTH` 位 | BRU 实际地址保持不变 |
| `core_top` 中断控制接口 | `clint_stall_flag_o` | `CU_BUS_WIDTH` 位 | 流水线控制状态保持不变 |
| `core_top` 中断控制接口 | `clint_we_i` | 1 位 | CLINT CSR 写使能保持不变 |
| `core_top` 中断控制接口 | `clint_waddr_i` | `BUS_ADDR_WIDTH` 位 | CLINT CSR 写地址保持不变 |
| `core_top` 中断控制接口 | `clint_raddr_i` | `BUS_ADDR_WIDTH` 位 | CLINT CSR 读地址保持不变 |
| `core_top` 中断控制接口 | `clint_data_i` | `REG_DATA_WIDTH` 位 | CLINT CSR 写数据保持不变 |
| `core_top` 中断控制接口 | `clint_data_o` | `REG_DATA_WIDTH` 位 | CLINT CSR 读数据保持不变 |
| `core_top` 中断控制接口 | `irq_sources` | 8 位 | 兼容端口保持不变；CPU 核内部不读取 |

### 3.5 控制状态寄存器读选择预译码

相关模块为 `dispatch_pipe`、`dispatch`、`core_top` 和 `csr`。`dispatch_pipe` 根据十二位控制状态寄存器地址生成紧凑读选择码，并通过以下端口传递。

| 模块 | 端口 | 方向 | 位宽 | 作用 |
| --- | --- | --- | --- | --- |
| `dispatch_pipe`、`dispatch` | `csr_read_sel_o` | 输出 | `CSR_READ_SEL_WIDTH` 位 | 给出紧凑读选择码 |
| `csr` | `rsel_i` | 输入 | `CSR_READ_SEL_WIDTH` 位 | 在预译码配置下选择控制状态寄存器读数据 |
| `csr` | `raddr_i` | 输入 | `BUS_ADDR_WIDTH` 位 | 提供完整执行单元读地址，并参与同周期写读前递比较 |
| `csr` | `waddr_i` | 输入 | `BUS_ADDR_WIDTH` 位 | 提供执行单元写地址 |
| `csr` | `we_i` | 输入 | 1 位 | 指示执行单元 CSR 写入有效 |
| `csr` | `data_i` | 输入 | `REG_DATA_WIDTH` 位 | 提供执行单元 CSR 写数据 |
| `csr` | `data_o` | 输出 | `REG_DATA_WIDTH` 位 | 返回执行单元 CSR 读数据 |

`ENABLE_CSR_READ_PREDECODE=0` 时，执行单元读口使用 `raddr_i[11:0]` 完成地址译码；配置为 1 时，执行单元读口使用 `rsel_i`。CLINT 读口继续使用完整地址。设计资料应说明两种配置的读值和同周期写读前递行为完全一致，并分别检查时序与面积结果。

### 3.6 CPU 模块设计资料核对表

CPU 各模块设计资料需要按下表说明实际结构。表中的“设计说明”是文档必须补充或修正的内容；端口和参数只列出此次核对中发现容易误写或与旧资料不一致的项目，每行只定义一个端口或一个参数。

| 模块 | 设计说明 |
| --- | --- |
| `ifu`、`ifu_axi_master`、`ifu_pipe`、`rvc_decompressor` | 区分 AXI 请求地址与预测器内部状态的保存位置，说明读错误保持、C 指令半字整理、三级配置仍保留 `ifu_pipe`，以及五级基础 BPU 固定宽度配置的并行 PC 寄存结构 |
| `idu`、`inst_reserve_stack`、`idu_decode`、`idu_id_pipe` | 三级采用一项直通暂存结构，四级和五级采用三项环形 FIFO；只有五级使用 `idu_id_pipe` 的寄存输出；组合译码不由 `inst_valid_i` 门控 |
| `dispatch`、`dispatch_logic`、`agu`、`dispatch_pipe` | 三级和五级具有单项等待结构，四级保持当前输入；AGU 只处理有效地址、访存类型、字节使能和非对齐标志，AMO 控制由 `dispatch_logic` 生成 |
| `hdu`、`hdu_stage3_compact` | 四级和五级使用四个 commit id 槽、两份最近分配表和局部旁路可用状态；三级使用四项紧凑比较结构并关闭 EXU 局部旁路 |
| `exu`、`exu_alu`、`exu_bru` | 三级不生成局部旁路暂存区；四级和五级使用两项 ALU、一项 LSU 和一项 MUL 暂存区；条件分支只可选 ALU 或 LSU 旁路结果 |
| `exu_lsu` | 说明两项请求 FIFO、两项读事务跟踪 FIFO、两项写数据 FIFO、四项未返回写响应计数以及 RV32 非对齐拆分范围；普通写请求不分配 GPR 写回 commit id |
| `exu_mul`、`mul` | 区分三级 RV32 单周期、RV32 面积优先、RV32 非面积优先和 RV64 十六项部分积迭代结构，并说明 Zbc 多周期执行 |
| `exu_div`、`div` | 说明 RV32 的 33 位试减、RV64 每商位两周期以及 `DIVW`、`DIVUW`、`REMW`、`REMUW` 的结果扩展规则 |
| `wbu`、`reg_wb_fifo` | 三级使用内部一项 ALU 暂存；四级和五级使用每个 GPR 的最新 commit id 表，ALU FIFO 深度为 2，MUL FIFO 深度为 1 |
| `gpr` | 说明两份分布式寄存器阵列、x0 保护、同拍写读前递和原始 rs1 读端口的限制 |
| `csr` | 说明 EXU 与 CLINT 独立读写端口、同地址写入优先级、预译码读选择、`misa` 扩展位和性能计数器的实际计数来源 |

| 模块 | 项目类型 | 名称 | 方向或取值 | 位宽 | 需要同步的定义 |
| --- | --- | --- | --- | --- | --- |
| `ifu` | 端口 | `jump_addr_i` | 输入 | `INST_ADDR_WIDTH` 位 | 兼容保留地址输入，当前功能逻辑不读取 |
| `ifu` | 端口 | `read_resp_error_o` | 输出 | 1 位 | 当前请求批次发生 AXI 读错误后置位并保持至复位，错误响应不形成有效指令 |
| `ifu` | 端口 | `bp_update_backward_i` | 输入 | 1 位 | 基础 BPU 兼容保留输入，当前 `sbpu` 不读取 |
| `ifu` | 端口 | `is_pred_branch_o` | 输出 | 1 位 | 只标识预测结果为跳转的条件分支 |
| `ifu` | 参数 | `PIPELINE_STAGES` | 3、4、5 | — | 只选择五级基础 BPU 固定宽度配置的并行 PC 寄存结构，三种配置均保留 `ifu_pipe` |
| `idu` | 端口 | `inst_len_2_i` | 输入 | 1 位 | 接收 C 扩展的 16 位指令标志 |
| `idu` | 端口 | `next_reg_waddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 向 Dispatch 提供当前译码目的寄存器编号，用于与等待项提前比较 |
| `idu` | 端口 | `next_reg1_raddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 向 HDU 提供第一源寄存器编号，用于四级直接查询或五级提前保存依赖 |
| `idu` | 端口 | `next_reg2_raddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 向 HDU 提供第二源寄存器编号，用于四级直接查询或五级提前保存依赖 |
| `idu` | 参数 | `PIPELINE_STAGES` | 3、4、5 | — | 选择一项或三项指令保留结构以及 `idu_id_pipe` 是否进入有效数据路径 |
| `hdu` | 端口 | `id_payload_advance_i` | 输入 | 1 位 | 五级配置下登记与 ID 输出对齐的依赖状态 |
| `hdu` | 端口 | `next_rs1_addr_i` | 输入 | `REG_ADDR_WIDTH` 位 | 查询第一源寄存器最近分配的 commit id |
| `hdu` | 端口 | `next_rs2_addr_i` | 输入 | `REG_ADDR_WIDTH` 位 | 查询第二源寄存器最近分配的 commit id |
| `hdu` | 参数 | `LSU_BYPASS_COMMITS_NEXT_CYCLE` | 1 | — | 指定 LSU 旁路可用状态与提交的拍间关系，集成 CPU 固定为 1 |
| `dispatch` | 端口 | `next_reg_waddr_i` | 输入 | `REG_ADDR_WIDTH` 位 | 提前比较当前译码目的寄存器与等待项依赖 |
| `dispatch` | 端口 | `stage3_sync_trap_i` | 输入 | 1 位 | 三级配置下抑制同步异常指令继续执行或写回 |
| `exu` | 端口 | `stage3_issue_ticket_valid_i` | 输入 | 1 位 | 指示三级执行请求仍具有有效的架构写入资格 |
| `exu_mul` | 参数 | `SINGLE_CYCLE_RV32` | 三级 RV32 为 1 | — | 选择三级 RV32 单周期乘法结构 |
| `exu_mul` | 参数 | `COMPACT_STAGE3_WADDR` | 三级配置为 1 | — | 三级执行结果不重复保存目的寄存器号 |
| `wbu` | 端口 | `stage3_arch_live_i` | 输入 | `2^COMMIT_ID_WIDTH` 位 | 接收三级各 commit id 的架构写入有效状态 |
| `wbu` | 端口 | `stage3_tag_query_valid_o` | 输出 | 1 位 | 向 HDU 发起被选写回项目的目的寄存器查询 |
| `wbu` | 端口 | `stage3_tag_query_id_o` | 输出 | `COMMIT_ID_WIDTH` 位 | 指定被选写回项目的 commit id |
| `gpr` | 端口 | `rdata1_raw_o` | 输出 | `REG_DATA_WIDTH` 位 | 返回第一份寄存器阵列原始读值，不执行 x0 清零或同拍写入前递 |
| `csr` | 端口 | `rsel_i` | 输入 | `CSR_READ_SEL_WIDTH` 位 | 预译码配置下选择执行单元 CSR 读数据 |
| `csr` | 配置 | `ENABLE_CSR_READ_PREDECODE` | 0 或 1 | — | 编译期配置，不属于 `core_top` 参数 |

### 3.7 SoC、互连和外设设计资料核对表

SoC 级设计资料需要把中断控制、互连、片上存储器、协议转换和普通外设分别说明，不能把这些模块概括为单一总线接口。需要同步的主要内容如下。

| 模块 | 设计资料需要同步的内容 |
| --- | --- |
| `ctrl`、`core_top` | Ctrl 为纯组合控制；BRU 地址修正只受 EXU 暂停抑制；三级和五级增强 BPU 配置具有不同的陷入保持状态 |
| `clint`、`clint_swi` | 陷入控制为六态状态机；同步异常、异步中断和 `mret` 均受原子或存储忙状态约束；四级配置的跳转输出比三级和普通五级延后一拍 |
| `plic_top`、`plic`、`plic_priority_arbiter` | 11 个外设中断源补齐到 16 项，经过四级比较树仲裁；说明包装层与内部状态的复位差异和向量表第 0 项的特殊读行为 |
| `axi_interconnect`、`bus_trans_cnt` | M0 只访问 IMEM，M1 访问六个地址目标；DM 区域未连接从设备；当前互连内部实现 4 位回绕计数，不使用独立 `bus_trans_cnt` 实例 |
| `gnrl_ram_pseudo_dual_axi`、`pdram_axi_controller`、`gnrl_ram_pseudo_dual` | IMEM 为 128 KB、DMEM 为 64 KB；读响应 FIFO 深度为 4；写地址必须早于写数据或与写数据同拍；数据阵列不复位 |
| `axi2apb` | 读写共用三态 APB 控制，写优先；不支持 APB 字节写使能；设备槽地址在 1 MB 窗口内重复 |
| `perip_top`、Timer、SPI、I2C、UART、GPIO | 说明八个 APB 槽位、关闭外设时的固定返回、各外设中断编号、GPIO0 IOF 位置和 SoC 顶层方向控制极性 |

| 模块 | 项目类型 | 名称 | 方向或取值 | 位宽 | 需要同步的定义 |
| --- | --- | --- | --- | --- | --- |
| `ctrl` | 端口 | `jump_flag_i` | 输入 | 1 位 | 接收 BRU 已确认的地址修正请求 |
| `ctrl` | 端口 | `stall_flag_ex_i` | 输入 | 1 位 | 抑制 BRU 地址修正并暂停 ID、Dispatch |
| `ctrl` | 端口 | `stall_flag_hdu_i` | 输入 | 1 位 | 只参与 ID 暂停，不抑制已确认的 BRU 地址修正 |
| `clint` | 端口 | `inst_addr_i` | 输入 | `INST_ADDR_WIDTH` 位 | 接收 Dispatch 对齐的当前指令地址 |
| `clint` | 端口 | `inst_data_i` | 输入 | `REG_DATA_WIDTH` 位 | 接收 Dispatch 对齐的指令数据，用于非法指令附加值 |
| `clint` | 端口 | `atom_opt_busy_i` | 输入 | 1 位 | 指示 Dispatch 原子锁或 EXU 存储未完成，延后陷入进入和 `mret` |
| `clint` | 端口 | `int_jump_o` | 输出 | 1 位 | 指示陷入入口或 `mret` 返回地址有效，四级配置延后一拍输出 |
| `clint` | 参数 | `PIPELINE_STAGES` | 3、4、5 | — | 选择陷入跳转输出时序 |
| `plic_top` | 参数 | `PLIC_NUM_SOURCES` | 11 | — | 确定有效外设中断源数量 |
| `axi_interconnect` | 参数 | `C_AXI_DATA_WIDTH` | 默认 32 | — | 确定 AXI4-Lite 数据宽度 |
| `axi_interconnect` | 参数 | `C_AXI_ADDR_WIDTH` | 默认 32 | — | 确定 AXI4-Lite 地址宽度 |
| `gnrl_ram_pseudo_dual_axi` | 端口 | `S_AXI_RDATA_RAW` | 输出 | `DATA_WIDTH` 位 | 提供 RAM 读响应流水输出 |
| `gnrl_ram_pseudo_dual_axi` | 端口 | `S_AXI_RDATA_FIFO_HEAD` | 输出 | `DATA_WIDTH` 位 | 提供读响应 FIFO 队首数据 |
| `gnrl_ram_pseudo_dual_axi` | 端口 | `S_AXI_RDATA_FIFO_NONEMPTY` | 输出 | 1 位 | 指示读响应 FIFO 非空 |
| `gnrl_ram_pseudo_dual_axi` | 参数 | `REGISTER_RDATA` | 当前为 0 | — | 控制 RAM 读数据后是否增加一级寄存器 |
| `axi2apb` | 参数 | `C_S_AXI_DATA_WIDTH` | 默认 32 | — | 确定 AXI 侧数据宽度 |
| `axi2apb` | 参数 | `C_S_AXI_ADDR_WIDTH` | 默认 20 | — | 确定 AXI 侧地址宽度 |
| `axi2apb` | 参数 | `C_APB_ADDR_WIDTH` | 默认 20 | — | 确定 APB 侧地址宽度 |
| `perip_top` | 参数 | `APB_DEV_COUNT` | 8 | — | 确定 APB 设备槽数量 |
| `perip_top` | 参数 | `BUS_DATA_WIDTH` | 32 | — | 确定外设数据宽度 |
| `alkaid_soc_top` | 端口 | `gpio0_dir_o` | 输出 | 32 位 | 1 表示输入或高阻，0 表示驱动；与 `perip_top` 内部方向位极性相反 |
| `alkaid_soc_top` | 端口 | `gpio1_dir_o` | 输出 | 32 位 | 1 表示输入或高阻，0 表示驱动；与 `perip_top` 内部方向位极性相反 |

## 4. AXI4-Full 通道 FIFO

### 4.1 通用缓冲模块

| 模块 | 设计变化 |
| --- | --- |
| `alkaid_axi_fifo_stage` | 一个一拍延时的 head/tail 双缓冲阶段，隔离两端握手组合路径 |
| `axi_channel_fifo` | 按 `STAGES` 生成零级直通、一级或两级双缓冲流水 |
| `axi_full_read_pingpong` | 传输完整 AXI4-Full AR/R 元数据的只读通道 FIFO |
| `axi_full_pingpong` | 对 AW、W、B、AR、R 五个完整 AXI4-Full 通道应用相同 FIFO 深度 |

| 项目类型 | 名称 | 方向或取值 | 位宽 | 说明 |
| --- | --- | --- | --- | --- |
| 参数 | `DATA_WIDTH` | 正整数 | — | 控制输入和输出数据宽度 |
| 参数 | `STAGES` | 0、1、2 | — | 只属于 `axi_channel_fifo`，表示每条通道增加的寄存器延时拍数 |
| 端口 | `clk` | 输入 | 1 位 | 时钟 |
| 端口 | `rst_n` | 输入 | 1 位 | 低电平有效复位 |
| 端口 | `in_valid` | 输入 | 1 位 | 输入数据有效 |
| 端口 | `in_ready` | 输出 | 1 位 | 缓冲器可以接收输入 |
| 端口 | `in_data` | 输入 | `DATA_WIDTH` 位 | 输入数据 |
| 端口 | `out_valid` | 输出 | 1 位 | 输出数据有效 |
| 端口 | `out_ready` | 输入 | 1 位 | 下游可以接收输出 |
| 端口 | `out_data` | 输出 | `DATA_WIDTH` 位 | 输出数据 |

`STAGES=0` 时不增加寄存器周期；`STAGES=1` 时插入一个一拍延时的 head/tail 双槽 FIFO；`STAGES=2` 时串接两个同样的双缓冲阶段，形成两拍延时。每个双槽阶段在 occupancy 为一时可同周期读出和写入，写入数据在时钟沿后成为新的 head；`in_ready` 只由寄存器化 occupancy 决定，不存在下游 `ready` 到上游 `ready` 的组合路径。

### 4.2 只读接口缓冲器

模块 `axi_full_read_pingpong` 用于指令主接口，参数如下：

| 参数 | 说明 |
| --- | --- |
| `C_AXI_DATA_WIDTH` | AXI4-Full 读数据宽度 |
| `C_AXI_ADDR_WIDTH` | AXI4-Full 读地址宽度 |
| `STAGES` | AR 与 R 两个方向各自增加的寄存器延时拍数 |

| 接口侧 | 端口 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- | --- |
| 处理器侧 | `S_AXI_ARADDR` | 输入 | `C_AXI_ADDR_WIDTH` 位 | 读地址 |
| 处理器侧 | `S_AXI_ARPROT` | 输入 | 3 位 | 读访问属性 |
| 处理器侧 | `S_AXI_ARVALID` | 输入 | 1 位 | 读地址有效 |
| 处理器侧 | `S_AXI_ARREADY` | 输出 | 1 位 | 读地址接收就绪 |
| 处理器侧 | `S_AXI_RDATA` | 输出 | `C_AXI_DATA_WIDTH` 位 | 读返回数据 |
| 处理器侧 | `S_AXI_RRESP` | 输出 | 2 位 | 读响应状态 |
| 处理器侧 | `S_AXI_RVALID` | 输出 | 1 位 | 读返回有效 |
| 处理器侧 | `S_AXI_RREADY` | 输入 | 1 位 | 处理器可以接收读返回 |
| 存储器侧 | `M_AXI_ARADDR` | 输出 | `C_AXI_ADDR_WIDTH` 位 | 读地址 |
| 存储器侧 | `M_AXI_ARPROT` | 输出 | 3 位 | 读访问属性 |
| 存储器侧 | `M_AXI_ARVALID` | 输出 | 1 位 | 读地址有效 |
| 存储器侧 | `M_AXI_ARREADY` | 输入 | 1 位 | 存储器可以接收读地址 |
| 存储器侧 | `M_AXI_RDATA` | 输入 | `C_AXI_DATA_WIDTH` 位 | 读返回数据 |
| 存储器侧 | `M_AXI_RRESP` | 输入 | 2 位 | 读响应状态 |
| 存储器侧 | `M_AXI_RVALID` | 输入 | 1 位 | 读返回有效 |
| 存储器侧 | `M_AXI_RREADY` | 输出 | 1 位 | 缓冲器可以接收读返回 |

### 4.3 完整读写接口缓冲器

模块 `axi_full_pingpong` 用于数据主接口。除数据和地址位宽外，只有 `STAGES` 控制五个 AXI4-Full 通道增加的寄存器延时拍数。`AW`、`W`、`AR`、`B` 和 `R` 都使用相同级数；`STAGES=1` 时每个通道各有一拍 head/tail 双缓冲，`STAGES=2` 时每个通道串接两拍双缓冲。

处理器侧和存储器侧均包含完整 AXI4-Full 五通道接口，各端口定义如下。

| 接口侧 | 端口 | 方向 | 位宽 | 说明 |
| --- | --- | --- | --- | --- |
| 处理器侧 | `S_AXI_AWADDR` | 输入 | `C_AXI_ADDR_WIDTH` 位 | 写地址 |
| 处理器侧 | `S_AXI_AWPROT` | 输入 | 3 位 | 写访问属性 |
| 处理器侧 | `S_AXI_AWVALID` | 输入 | 1 位 | 写地址有效 |
| 处理器侧 | `S_AXI_AWREADY` | 输出 | 1 位 | 写地址接收就绪 |
| 处理器侧 | `S_AXI_WDATA` | 输入 | `C_AXI_DATA_WIDTH` 位 | 写数据 |
| 处理器侧 | `S_AXI_WSTRB` | 输入 | `C_AXI_DATA_WIDTH/8` 位 | 写字节使能 |
| 处理器侧 | `S_AXI_WVALID` | 输入 | 1 位 | 写数据有效 |
| 处理器侧 | `S_AXI_WREADY` | 输出 | 1 位 | 写数据接收就绪 |
| 处理器侧 | `S_AXI_BRESP` | 输出 | 2 位 | 写响应状态 |
| 处理器侧 | `S_AXI_BVALID` | 输出 | 1 位 | 写响应有效 |
| 处理器侧 | `S_AXI_BREADY` | 输入 | 1 位 | 处理器可以接收写响应 |
| 处理器侧 | `S_AXI_ARADDR` | 输入 | `C_AXI_ADDR_WIDTH` 位 | 读地址 |
| 处理器侧 | `S_AXI_ARPROT` | 输入 | 3 位 | 读访问属性 |
| 处理器侧 | `S_AXI_ARVALID` | 输入 | 1 位 | 读地址有效 |
| 处理器侧 | `S_AXI_ARREADY` | 输出 | 1 位 | 读地址接收就绪 |
| 处理器侧 | `S_AXI_RDATA` | 输出 | `C_AXI_DATA_WIDTH` 位 | 读返回数据 |
| 处理器侧 | `S_AXI_RRESP` | 输出 | 2 位 | 读响应状态 |
| 处理器侧 | `S_AXI_RVALID` | 输出 | 1 位 | 读返回有效 |
| 处理器侧 | `S_AXI_RREADY` | 输入 | 1 位 | 处理器可以接收读返回 |
| 存储器侧 | `M_AXI_AWADDR` | 输出 | `C_AXI_ADDR_WIDTH` 位 | 写地址 |
| 存储器侧 | `M_AXI_AWPROT` | 输出 | 3 位 | 写访问属性 |
| 存储器侧 | `M_AXI_AWVALID` | 输出 | 1 位 | 写地址有效 |
| 存储器侧 | `M_AXI_AWREADY` | 输入 | 1 位 | 存储器可以接收写地址 |
| 存储器侧 | `M_AXI_WDATA` | 输出 | `C_AXI_DATA_WIDTH` 位 | 写数据 |
| 存储器侧 | `M_AXI_WSTRB` | 输出 | `C_AXI_DATA_WIDTH/8` 位 | 写字节使能 |
| 存储器侧 | `M_AXI_WVALID` | 输出 | 1 位 | 写数据有效 |
| 存储器侧 | `M_AXI_WREADY` | 输入 | 1 位 | 存储器可以接收写数据 |
| 存储器侧 | `M_AXI_BRESP` | 输入 | 2 位 | 写响应状态 |
| 存储器侧 | `M_AXI_BVALID` | 输入 | 1 位 | 写响应有效 |
| 存储器侧 | `M_AXI_BREADY` | 输出 | 1 位 | 缓冲器可以接收写响应 |
| 存储器侧 | `M_AXI_ARADDR` | 输出 | `C_AXI_ADDR_WIDTH` 位 | 读地址 |
| 存储器侧 | `M_AXI_ARPROT` | 输出 | 3 位 | 读访问属性 |
| 存储器侧 | `M_AXI_ARVALID` | 输出 | 1 位 | 读地址有效 |
| 存储器侧 | `M_AXI_ARREADY` | 输入 | 1 位 | 存储器可以接收读地址 |
| 存储器侧 | `M_AXI_RDATA` | 输入 | `C_AXI_DATA_WIDTH` 位 | 读返回数据 |
| 存储器侧 | `M_AXI_RRESP` | 输入 | 2 位 | 读响应状态 |
| 存储器侧 | `M_AXI_RVALID` | 输入 | 1 位 | 读返回有效 |
| 存储器侧 | `M_AXI_RREADY` | 输出 | 1 位 | 缓冲器可以接收读返回 |

写地址和写数据通道可以在不同时钟周期完成握手。缓冲器分别保存两类信息，只在两者均到达后向下游形成完整写请求。设计文档需要明确写响应暂停、读响应暂停和复位清空时的状态变化。

### 4.4 顶层参数与连接关系

| 参数 | 所在模块 | 说明 |
| --- | --- | --- |
| `M0_AXI_PINGPONG_STAGES` | `alkaid_soc_top`、`axi_interconnect` | 指令主接口的乒乓缓冲级数 |
| `M1_AXI_PINGPONG_STAGES` | `alkaid_soc_top`、`axi_interconnect` | 数据主接口的乒乓缓冲级数 |

在 `axi_interconnect` 中，指令主接口依次经过 ICache 和只读乒乓缓冲器；数据主接口依次经过 DCache 和完整读写乒乓缓冲器。读写请求的顺序及未完成事务数量由 DCache 或 AXI 主设备控制，乒乓缓冲器不保存跨通道事务计数。

## 5. Cache

### 5.1 AXI4-Lite Cache 封装

模块 `axi_lite_cache` 的参数和端口需要在 `axi_ingress_cache.md` 中完整列出。

| 参数 | 说明 |
| --- | --- |
| `ENABLE_CACHE` | 控制 Cache 是否启用 |
| `READ_ONLY` | 选择只读 ICache 或可读写 DCache |
| `ENABLE_READ_MISS_OVERLAP` | 控制读未命中处理是否允许请求重叠 |
| `CACHE_ENTRIES` | Cache 表项数 |
| `C_AXI_DATA_WIDTH`、`C_AXI_ADDR_WIDTH` | AXI4-Lite 数据宽度和地址宽度 |
| `CACHE_ADDR_WIDTH`、`CACHE_BASE_ADDR` | 可缓存地址窗口宽度和起始地址 |

封装模块包含 `clk`、`rst_n` 和 `invalidate_i`，并包含完整的处理器侧 `S_AXI_*` 与存储器侧 `M_AXI_*` 端口。只读配置只使用读地址和读响应通道；可读写配置同时使用五类 AXI4-Lite 通道。

### 5.2 ICache

| 项目 | 内容 |
| --- | --- |
| 相关模块 | `axi_lite_read_cache`、`axi_lite_read_cache_single`、`axi_interconnect` |
| 顶层参数 | `ENABLE_ICACHE`、`ICACHE_ENTRIES` |
| 模块参数 | `ENABLE_MISS_OVERLAP`、`CACHE_ENTRIES`、总线宽度和缓存地址窗口参数 |
| 主要端口 | `invalidate_i`，处理器侧和存储器侧的 `AR*`、`R*` 端口 |
| 基本行为 | 读命中直接返回；读未命中向下游请求；成功响应建立表项；错误响应不建立表项 |
| 失效条件 | 数据主接口实际完成写地址握手，且地址位于指令存储器窗口内 |

文档需要分别说明单笔未命中事务实现和允许请求重叠的实现。默认的单笔未命中事务实现包含两项请求队列和寄存器化响应，以缩短地址比较到处理器响应之间的组合路径。

### 5.3 DCache

| 项目 | 内容 |
| --- | --- |
| 相关模块 | `axi_lite_cache_rw`、`axi_interconnect` |
| 顶层参数 | `ENABLE_DCACHE`、`DCACHE_ENTRIES` |
| 主要端口 | `invalidate_i`，处理器侧和存储器侧的 `AW*`、`W*`、`B*`、`AR*`、`R*` 端口 |
| 读行为 | 命中直接返回，未命中访问下游，成功读响应建立表项 |
| 写行为 | 采用直写方式；完整字写可更新已有表项；部分字写使相应表项失效 |
| 当前限制 | `axi_interconnect` 中 DCache 的 `invalidate_i` 固定为低电平 |

如果系统中存在处理器以外的存储器写入设备，设计文档应说明数据一致性边界：关闭 DCache，或者在系统级增加明确的失效控制接口。

### 5.4 LSU L0 Cache

| 参数 | 所在模块 | 说明 |
| --- | --- | --- |
| `ENABLE_LSU_HOT_CACHE` | `alkaid_soc_top`、`core_top`、`dispatch`、`dispatch_pipe`、`exu_lsu` | 控制 LSU L0 Cache 功能 |
| `LSU_HOT_CACHE_DEPTH` | 同上 | 控制可保存地址项的深度 |
| `LSU_HOT_CACHE_WAYS` | 同上 | 控制每个地址项的候选路数 |
| `LSU_HOT_CACHE_EPOCH_WIDTH` | `dispatch_pipe` | 控制内部版本状态位宽 |

相关模块包括 `dispatch`、`dispatch_pipe`、`exu_lsu`、`hot_cache_pending_match`、`exu` 和 `core_top`。设计文档需要说明以下接口。

| 模块 | 端口 | 方向 | 位宽 | 作用 |
| --- | --- | --- | --- | --- |
| `dispatch` | `lsu_hot_cache_ready_i` | 输入 | 1 位 | 指示 LSU L0 Cache 可以接受查询 |
| `dispatch` | `lsu_hot_cache_meta_valid_i` | 输入 | 1 位 | 指示当前地址项有效 |
| `dispatch` | `lsu_hot_cache_meta_addr_i` | 输入 | `BUS_ADDR_WIDTH` 位 | 提供当前地址项的完整地址 |
| `dispatch` | `lsu_hot_cache_meta_way_i` | 输入 | 1 位 | 提供当前地址项的路号 |
| `dispatch` | `lsu_hot_cache_meta_clear_i` | 输入 | 1 位 | 清除失效状态 |
| `dispatch` | `lsu_hot_cache_meta_live_store_valid_i` | 输入 | 1 位 | 指示正在执行的存储地址有效 |
| `dispatch` | `lsu_hot_cache_meta_live_store_beat_i` | 输入 | `DTCM_ADDR_WIDTH-$clog2(BUS_DATA_WIDTH/8)` 位 | 提供正在执行的存储数据字地址 |
| `dispatch` | `lsu_hot_cache_meta_queued_store_valid_i` | 输入 | 1 位 | 指示已排队存储地址有效 |
| `dispatch` | `lsu_hot_cache_meta_queued_store_beat_i` | 输入 | `DTCM_ADDR_WIDTH-$clog2(BUS_DATA_WIDTH/8)` 位 | 提供已排队存储数据字地址 |
| `dispatch` | `lsu_hot_cache_meta_split_store_valid_i` | 输入 | 1 位 | 指示跨边界存储地址有效 |
| `dispatch` | `lsu_hot_cache_meta_split_store_beat_i` | 输入 | `DTCM_ADDR_WIDTH-$clog2(BUS_DATA_WIDTH/8)` 位 | 提供跨边界存储数据字地址 |
| `dispatch` | `lsu_hot_cache_meta_fill_valid_i` | 输入 | 1 位 | 指示读返回填充状态有效 |
| `dispatch` | `lsu_hot_cache_meta_fill_beat_i` | 输入 | `DTCM_ADDR_WIDTH-$clog2(BUS_DATA_WIDTH/8)` 位 | 提供读返回填充的数据字地址 |
| `dispatch` | `lsu_hot_cache_hit_o` | 输出 | 1 位 | 给出查询命中状态 |
| `dispatch` | `lsu_hot_cache_way_o` | 输出 | 1 位 | 给出查询命中路号 |
| `dispatch_pipe` | `lsu_hot_cache_hit_i` | 输入 | 1 位 | 接收已确认的命中状态 |
| `dispatch_pipe` | `lsu_hot_cache_way_i` | 输入 | 1 位 | 接收已确认的命中路号 |
| `dispatch_pipe` | `lsu_hot_cache_raw_hit_i` | 输入 | 1 位 | 接收地址比较的原始命中结果 |
| `dispatch_pipe` | `lsu_hot_cache_raw_way_i` | 输入 | 1 位 | 接收地址比较的原始路号 |
| `dispatch_pipe` | `lsu_hot_cache_epoch_i` | 输入 | `LSU_HOT_CACHE_EPOCH_WIDTH` 位 | 接收版本状态 |
| `dispatch_pipe` | `lsu_hot_cache_meta_update_i` | 输入 | 1 位 | 指示地址项状态发生变化 |
| `dispatch_pipe` | `lsu_hot_cache_hit_o` | 输出 | 1 位 | 向执行级传递命中状态 |
| `dispatch_pipe` | `lsu_hot_cache_way_o` | 输出 | 1 位 | 向执行级传递命中路号 |
| `dispatch_pipe` | `lsu_hot_cache_epoch_o` | 输出 | `LSU_HOT_CACHE_EPOCH_WIDTH` 位 | 向执行级传递版本状态 |
| `exu_lsu` | `reg_hot_we_o` | 输出 | 1 位 | 给出 LSU L0 Cache 读结果写回有效 |
| `exu_lsu` | `reg_hot_waddr_o` | 输出 | `REG_ADDR_WIDTH` 位 | 给出 LSU L0 Cache 读结果目的寄存器地址 |
| `exu_lsu` | `hot_commit_id_o` | 输出 | `COMMIT_ID_WIDTH` 位 | 给出 LSU L0 Cache 读结果的 commit id |
| `exu_lsu` | `hot_ticket_valid_o` | 输出 | 1 位 | 指示 LSU L0 Cache 读结果仍可完成写回 |

LSU L0 Cache 只服务满足地址、对齐、原子访问和未决存储检查条件的读操作。地址比较命中后，仍需检查正在执行、已排队和跨边界存储状态；存在冲突时退回普通访存过程。清空、异常或地址项被修改时，原先保存的命中状态不得继续用于写回。

## 6. 分支预测恢复

### 6.1 受影响模块与启用条件

受影响模块为 `enhanced_bpu`、`ifu`、`dispatch`、`dispatch_pipe`、`exu_bru` 和 `core_top`。条件分支恢复功能只在 `ENABLE_BPU_ENHANCED` 为 1 且 `ENABLE_C` 为 0 时启用。

分支执行单元区分两类条件分支方向错误事件：预测跳转而实际不跳转，以及预测不跳转而实际跳转。两类事件采用独立端口传递，便于取指单元选择恢复地址并恢复全局历史。

### 6.2 主要端口

| 模块 | 端口 | 方向 | 位宽 | 作用 |
| --- | --- | --- | --- | --- |
| `dispatch_pipe` | `bpu_cond_recovery_pc_o` | 输出 | `INST_ADDR_WIDTH` 位 | 保存条件分支方向错误时应采用的下一取指地址 |
| `dispatch_pipe` | `bpu_cond_recovery_ghr_o` | 输出 | `BPU_GHR_BITS` 位 | 保存按实际条件分支方向形成的全局历史 |
| `exu_bru` | `cond_taken_redirect_o` | 输出 | 1 位 | 指示预测不跳转而实际跳转 |
| `exu_bru` | `cond_rollback_redirect_o` | 输出 | 1 位 | 指示预测跳转而实际不跳转 |
| `ifu` | `cond_taken_redirect_i` | 输入 | 1 位 | 接收实际跳转方向恢复事件 |
| `ifu` | `cond_rollback_redirect_i` | 输入 | 1 位 | 接收实际不跳转方向恢复事件 |
| `ifu` | `cond_recovery_valid_i` | 输入 | 1 位 | 指示条件分支恢复信息有效；当前用于接口一致性检查 |
| `ifu` | `cond_recovery_pc_i` | 输入 | `INST_ADDR_WIDTH` 位 | 接收恢复后的下一取指地址 |
| `ifu` | `cond_recovery_ghr_i` | 输入 | `BPU_GHR_BITS` 位 | 接收恢复后的全局历史 |
| `ifu` | `bru_pc_redirect_i` | 输入 | 1 位 | 允许 BRU 实际地址修正 PC |
| `ifu` | `resolved_jump_flag_i` | 输入 | 1 位 | 指示 BRU 已确认控制转移事件 |
| `ifu` | `resolved_jump_addr_i` | 输入 | `INST_ADDR_WIDTH` 位 | 提供 BRU 已确认的实际下一取指地址 |
| `enhanced_bpu` | `lookup_advance_i` | 输入 | 1 位 | 允许预测查询状态前进 |
| `enhanced_bpu` | `suspend_after_jump_token_i` | 输入 | 1 位 | 在地址修正后暂停预测查询 |
| `enhanced_bpu` | `cond_recovery_pc_i` | 输入 | `INST_ADDR_WIDTH` 位 | 提供条件分支恢复地址 |
| `enhanced_bpu` | `cond_recovery_ghr_i` | 输入 | `BPU_GHR_BITS` 位 | 提供条件分支恢复历史 |
| `enhanced_bpu` | `cond_recovery_select_i` | 输入 | 1 位 | 选择条件分支恢复状态 |
| `enhanced_bpu` | `fetch_meta_addr_push_i` | 输入 | 1 位 | 指示取指地址状态写入 |
| `enhanced_bpu` | `fetch_meta_addr_push_ptr_i` | 输入 | 1 位 | 指定取指地址状态写入位置 |
| `enhanced_bpu` | `fetch_meta_addr_rd_ptr_i` | 输入 | 1 位 | 指定取指地址状态读取位置 |
| `enhanced_bpu` | `fetch_meta_inst_push_i` | 输入 | 1 位 | 指示指令状态写入 |
| `enhanced_bpu` | `fetch_meta_inst_wr_ptr_i` | 输入 | 1 位 | 指定指令状态写入位置 |
| `enhanced_bpu` | `fetch_meta_inst_rd_ptr_i` | 输入 | 1 位 | 指定指令状态读取位置 |
| `enhanced_bpu` | `fetch_meta_inst_empty_i` | 输入 | 1 位 | 指示指令状态数组为空 |
| `enhanced_bpu` | `fetch_pred_taken_o` | 输出 | 1 位 | 给出与返回指令对齐的预测方向 |
| `enhanced_bpu` | `fetch_is_pred_branch_o` | 输出 | 1 位 | 给出预测为跳转的条件分支标志 |
| `enhanced_bpu` | `fetch_is_pred_jalr_o` | 输出 | 1 位 | 给出形成预测跳转的 JALR 标志 |
| `enhanced_bpu` | `fetch_pred_target_o` | 输出 | `INST_ADDR_WIDTH` 位 | 给出与返回指令对齐的预测目标 |
| `enhanced_bpu` | `fetch_pred_ghr_o` | 输出 | `BPU_GHR_BITS` 位 | 给出预测时的全局历史快照 |

### 6.3 配置参数

| 参数组 | 参数 | 作用 |
| --- | --- | --- |
| 功能选择 | `ENABLE_BPU_ENHANCED` | 控制增强 BPU 是否生成 |
| 功能选择 | `ENABLE_BPU_TAGE` | 控制增强 BPU 内的 TAGE 是否生成 |
| 分支目标缓冲表 | `BPU_BTB_SETS` | 控制 BTB 组数 |
| 全局历史预测表 | `BPU_GSHARE_ENTRIES` | 控制 GShare 方向表项数 |
| 全局历史预测表 | `BPU_GHR_BITS` | 控制全局历史长度和流水字段位宽 |
| 返回地址栈 | `BPU_ENH_RAS_DEPTH` | 控制增强 RAS 深度 |
| TAGE 预测器 | `BPU_TAGE_TABLES` | 控制 TAGE 表数量 |
| TAGE 预测器 | `BPU_TAGE_ENTRIES` | 控制每张 TAGE 表的表项数 |
| TAGE 预测器 | `BPU_TAGE_TAG_WIDTH` | 控制 TAGE 标签位宽 |
| TAGE 预测器 | `BPU_TAGE_HIST0` | 控制第 0 张 TAGE 表的历史长度 |
| TAGE 预测器 | `BPU_TAGE_HIST1` | 控制第 1 张 TAGE 表的历史长度 |
| TAGE 预测器 | `BPU_TAGE_HIST2` | 控制第 2 张 TAGE 表的历史长度 |
| TAGE 预测器 | `BPU_TAGE_HIST3` | 控制第 3 张 TAGE 表的历史长度 |

`single_table_bpu_refactor.md` 应以当前单份预测表查询实现为主体，说明索引生成、表项读取、预测输出寄存和训练写入的时钟次序。条件分支恢复的正式说明应以当前硬件行为为准，重点说明事件优先级、恢复地址来源、全局历史恢复和取指槽清空过程；`docs/history/enhanced_cond_recovery_design.md` 只用于理解早期方案。

## 7. Zbc 无进位乘法扩展

### 7.1 受影响模块

| 模块 | 设计变化 |
| --- | --- |
| 全局配置与译码定义 | 增加扩展开关和译码信息位 |
| `idu`、`idu_decode` | 识别 `CLMUL`、`CLMULH` 和 `CLMULR` 指令 |
| `dispatch`、`dispatch_pipe` | 传递无进位乘法操作选择 |
| `exu`、`exu_mul` | 执行无进位乘法并完成结果选择和写回 |
| `core_top`、`alkaid_soc_top` | 传递扩展配置参数 |

### 7.2 参数与端口

| 类型 | 名称 | 位宽或取值 | 说明 |
| --- | --- | --- | --- |
| 顶层参数 | `ENABLE_ZBC` | 1 位，0 或 1 | 控制 Zbc 扩展是否启用 |
| 派生常量 | `HAS_ZBC` | 1 位 | 供译码和执行模块在参数展开时移除未启用的逻辑 |
| 乘法单元参数 | `ZBC_CHUNK_BITS` | 可取 4、8 或 16，默认值为 16 | 控制无进位部分积的分块宽度 |
| 乘法单元参数 | `AREA_OPT` | 1 位 | 选择面积优先的普通乘法实现 |
| 乘法单元参数 | `SINGLE_CYCLE_RV32` | 1 位 | 选择三级 RV32 单周期普通乘法结构 |
| 乘法单元参数 | `COMPACT_STAGE3_WADDR` | 1 位 | 选择三级配置的目的寄存器紧凑保存方式 |
| 流水线端口 | `mul_op_clmul_i` | 1 位 | 输入无进位乘积低位选择 |
| 流水线端口 | `mul_op_clmul_o` | 1 位 | 向下一流水位置传递无进位乘积低位选择 |
| 流水线端口 | `mul_op_clmulh_i` | 1 位 | 输入无进位乘积高位选择 |
| 流水线端口 | `mul_op_clmulh_o` | 1 位 | 向下一流水位置传递无进位乘积高位选择 |
| 流水线端口 | `mul_op_clmulr_i` | 1 位 | 输入无进位乘积右对齐选择 |
| 流水线端口 | `mul_op_clmulr_o` | 1 位 | 向下一流水位置传递无进位乘积右对齐选择 |
| `exu_mul` 输入 | `req_mul_i` | 1 位 | 发起乘法类执行请求 |
| `exu_mul` 输入 | `mul_op_clmul_i` | 1 位 | 选择 `CLMUL` 运算 |
| `exu_mul` 输入 | `mul_op_clmulh_i` | 1 位 | 选择 `CLMULH` 运算 |
| `exu_mul` 输入 | `mul_op_clmulr_i` | 1 位 | 选择 `CLMULR` 运算 |
| `exu_mul` 输出 | `zbc_bypass_valid_o` | 1 位 | 给出无进位乘法旁路结果有效状态 |
| `exu_mul` 输出 | `zbc_bypass_commit_id_o` | `COMMIT_ID_WIDTH` 位 | 给出无进位乘法旁路结果的 commit id |

译码模块通过 `DECINFO_MULDIV_CLMUL`、`DECINFO_MULDIV_CLMULH` 和 `DECINFO_MULDIV_CLMULR` 区分三条指令。设计文档应分别说明无进位乘积的低 `XLEN` 位、高 `XLEN` 位和第 `XLEN-1` 位起的 `XLEN` 位结果选择，并说明写回暂停期间结果、目的寄存器和 commit id 的保持行为。

## 8. 验证文档同步内容

`docs/design/verification_report.md` 需要增加下表所列验证内容，并在“回归验证、参考模型比对与覆盖率统计”章节中汇总结果。

| 设计项目 | 参数组合 | 主要测试内容 | 主要观察项 |
| --- | --- | --- | --- |
| 流水线 | `PIPELINE_STAGES=3/4/5` | 连续数据冒险、长延迟运算、条件分支、异常和中断 | 指令有效位、目的寄存器、commit id、暂停和清空 |
| 乒乓缓冲器 | `STAGES=0/1/2` | 空、满、同周期输入输出、持续反压 | 数据顺序、有效信号保持和就绪信号恢复 |
| AXI4-Lite 写通道 | 不同地址和数据到达次序 | 写地址先到、写数据先到、相隔多个周期、写响应暂停 | 地址与数据配对、写响应次数和错误响应 |
| ICache | 开启与关闭、不同表项数 | 命中、未命中、索引冲突、窗口外访问和写后失效 | 下游读请求、返回数据、表项有效状态 |
| DCache | 开启与关闭、不同表项数 | 读命中、读未命中、完整字写、部分字写和错误响应 | 直写行为、填充条件和部分字写失效 |
| LSU L0 Cache | 开启与关闭、不同深度和路数 | 读填充、重复读、未决存储、原子访问和非对齐访问 | 命中抑制、普通访存退回、清空和写回 |
| 分支预测恢复 | 增强预测开启且压缩指令关闭 | 两类条件分支方向错误事件 | 恢复地址、全局历史、取指槽清空和事件互斥 |
| Zbc | `ENABLE_ZBC=0/1` | 三条指令、零值、全一值、随机操作数和写回暂停 | 运算结果、目的寄存器和 commit id |

`verif/tb/axi_buffer_cache_cov_tb` 可作为乒乓缓冲器、AXI4-Lite 写通道独立握手和 Cache 局部行为的定向测试基础。覆盖率统计应分别列出源码行、条件、翻转、状态机、分支和功能覆盖率，并保留原始数据及排除不可执行代码后的数据。

## 9. 正式报告中的编排位置

| 设计主题 | `report.md` 中的编排位置 | 应包含的内容 |
| --- | --- | --- |
| 顶层配置 | 2.4 处理器参数化配置 | 参数默认值、合法范围、依赖条件和外部接口不变的说明 |
| AXI4-Lite Cache 与乒乓缓存 | 2.5 AXI4-Lite Cache 与乒乓缓存 | 模块组成、通道次序、命中与未命中、写策略和一致性边界 |
| 流水线 | 3.1 流水线级划分与共同控制 | 三种级数、级间寄存器选择、暂停、清空和异常控制 |
| LSU L0 Cache | 5.3 加载存储单元相关小节 | 标签比较、未决存储检查、命中抑制和普通访存退回 |
| Zbc | 5.4 乘法执行单元相关小节 | 译码、运算、分块实现和写回 |
| IMEM 与 DMEM | 5.9.6 IMEM 与 DMEM AXI4-Lite 存储器从设备 | 容量参数、读响应 FIFO、写通道限制、辅助读数据端口和复位范围 |
| 普通外设 | 5.10 外设模块 | APB 槽位、Timer、SPI、I2C、UART、GPIO、引脚复用与中断编号 |
| 通用单元 | 5.11 通用寄存器与存储单元 | 寄存器复位与保持、异步读预测表存储单元以及当前 SoC 使用范围 |
| 分支预测恢复 | 6.3 增强型分支预测单元相关小节 | 单表查询、条件分支恢复和配置限制 |
| 时序设计 | 7.2 级间寄存器与组合逻辑路径拆分 | 各新增寄存边界及其对时序收敛的作用 |
| 验证结果 | 性能与验证报告 2.7 | 回归结果、参考模型比对和覆盖率统计 |

正式报告目录应完整列出正文已有的二级、三级和四级标题，使 Cache、流水线配置、无进位乘法和分支预测恢复内容能够从目录直接定位。
