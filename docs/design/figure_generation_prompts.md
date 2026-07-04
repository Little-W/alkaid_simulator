# 插图更新与生成提示词

本文件用于指导报告插图重绘。插图应服务于工程说明，整体风格尽量延续报告现有图 1/图 2：白色背景、扁平矩形模块、浅色功能区域、黑色或深灰边框、正交折线箭头、右上或右侧图例。不要使用渐变、阴影、立体透视、装饰图标或过度拟物化元素。

统一绘图风格要求：

- 页面与版式：图 1 建议 A4 纵向，其余复杂结构图建议 A4 横向或 16:9 横向；四周保留足够白边，模块之间留有清晰间距。
- 模块风格：使用浅绿色表示前端/译码/Dispatch，浅红色表示控制与冒险处理，浅紫色或浅蓝色表示执行单元，浅黄色表示 LSU/访存，浅灰色表示 SoC 存储与总线，浅蓝色表示寄存器/WB/CSR。
- 信号颜色：黑色实线表示指令、数据和普通流水载荷；蓝色实线表示跳转、重定向和预测目标；红色实线或虚线表示暂停、冲刷、异常和禁止路径；紫色实线表示旁路、提交 ID 和就绪信息；绿色粗线表示 AXI4-Lite/MMIO 访问；浅蓝色表示 APB 外设访问。
- 字体与标注：图题和大区域标题使用功能名称，例如“Alkaid SoC 顶层”“CPU Core”“前端取指”“执行单元”，不要直接把 RTL 模块名当作图题。确需说明实现模块时，在小字或括号中标注 RTL 名，例如 `RTL: alkaid_soc_top`、`RTL: core_top`、`ifu`、`dispatch`、`hdu`、`exu_lsu`。中文说明应简短，避免长句堆叠在模块内部。图例、信号名、参数名可以保留英文或代码风格。
- 结构边界：CPU 核、SoC 存储/外设、控制信号、旁路信号要有明确边界。不要把 CLINT/PLIC 画成 CPU 外部裸露端口；不要把热点缓存画成通用数据缓存。

## A.1 图 1：Alkaid SoC 总体架构图

用途：替换或更新正文项目概述中的系统架构图，展示 SoC 顶层、CPU 核心、AXI 互连、IMEM/DMEM 存储器从设备、CLINT/PLIC、APB 外设和 Vivado/IP 参数化配置范围。

生成提示词：

```text
绘制一张 正方形的 Alkaid RISC-V FPGA SoC 总体架构图，白色背景，扁平矩形模块，浅色填充，黑色或深灰细边框，整体风格接近现有报告图 1：工程框图、正交连线、右侧图例、无渐变、无阴影、无立体效果。

最外层画一个大框，标题使用“Alkaid SoC 顶层”。大框内部左侧放置“CPU Core”区域；右侧放置 SoC 存储、总线和外设子系统。CPU Core 内部按从左到右的流水结构绘制：`IFU`、`IDU/Decode`、`Dispatch`、`EXU`、`WBU`，下方或左下方放置 `GPR`、`CSR`，上方放置 `Ctrl/HDU` 控制块。使用浅绿色表示 IFU/IDU/Dispatch，浅红色表示 Ctrl/HDU，浅紫色表示 EXU，浅蓝色表示 GPR/CSR/WBU，浅黄色表示 LSU。

在 `Dispatch` 内显式标出 `HDU 4-entry commit-id scoreboard`、`wait-slot`、`dispatch_logic`、`AGU forward hold`、`hot-cache tag shadow(optional)`。在 `EXU` 内显式标出 `ALU`、`BRU`、`LSU data body / hot cache data(optional)`、`MUL`、`DIV`、`CSR unit`、`EXU-local bypass banks`。`hot-cache tag shadow` 只在 Dispatch 内保存标签/有效位，`LSU data body` 只在 EXU/LSU 内保存数据体，两者之间用一条较细的紫色控制线连接，标注 `hit + index/way metadata`。

SoC 右侧画 `axi_interconnect`，连接 `IMEM/u_imem AXI4-Lite memory slave`、`DMEM/u_dmem AXI4-Lite memory slave`、`CLINT`、`PLIC`、`AXI2APB`。`AXI2APB` 再连接 `perip_top`，在 `perip_top` 中画出 `Timer/PWM`、`SPI0`、`I2C0`、`I2C1`、`UART0`、`UART1`、`GPIO0`、`GPIO1`。在 GPIO0 旁边画 `GPIO0.IOFCFG pinmux`，用细线标出 PWM 使用 GPIO0[0:15]，UART1 使用 GPIO0[16:17]，I2C0 使用 GPIO0[18:19]，I2C1 使用 GPIO0[20:21]，SPI0 使用 GPIO0[22:30]。

连线规则：IFU 的 M0_AXI 用绿色粗线连接 IMEM/u_imem；LSU 的 M1_AXI 用绿色粗线连接 DMEM/u_dmem、CLINT、PLIC 和 AXI2APB；APB 访问用浅蓝色线连接外设。BRU/CLINT 到 IFU PC 选择器画蓝色跳转/重定向线；Ctrl/HDU 到各流水级画红色暂停/冲刷线；EXU 结果暂存区到 Dispatch/HDU 只画紫色就绪/提交 ID 控制线，WBU 到 GPR/CSR 画黑色写回线。

图顶部加参数条，内容为 `XLEN`、`ENABLE_C/A/Zba/Zbb/Zbs`、`ENABLE_MISALIGNED_DATA`、`ENABLE_LSU_HOT_CACHE`、`ENABLE_BPU_ENHANCED`、`ENABLE_BPU_TAGE`、`ENABLE_PERIP_*`、`IMEM/DMEM_INIT_FILE`。参数条使用浅灰底，不要喧宾夺主。
```

检查要点：CLINT/PLIC 必须画在 SoC 内部目标端口；IMEM/DMEM 是 AXI4-Lite 存储器从设备，不要标成旧版紧耦合存储结构；热点缓存必须画成 Dispatch 影子标签和 EXU LSU 数据体分离；外设开关和 GPIO0 引脚复用依赖关系必须可见。

## A.2 图 2：流水线数据流与控制流图

用途：更新正文数据流图，说明 IFU/IDU/Dispatch/EXU/WBU 的有效、暂停、冲刷、预测元数据、提交 ID 和旁路信号如何随流水传递。

生成提示词：

```text
绘制一张横向 CPU 流水线数据流与控制流图，图题使用“CPU 流水线数据流与控制流”，白色背景，风格接近现有报告图 2 和 A53 微架构框图：大块流水级、黑色主数据箭头、蓝色跳转控制线、红色暂停/冲刷线，右上角放图例。不要使用装饰图标，不要使用复杂纹理。

从左到右画五个主流水级，大区域标题使用功能名称：`取指 IFU`、`译码 IDU`、`分发 Dispatch`、`执行 EXU`、`写回 WBU`。RTL 名称可以作为小字放在标题下方，不要把 `ifu.sv`、`dispatch.sv` 等文件名当作区域标题。流水级之间画窄竖条表示级间寄存器，依次标注 `ifu_pipe`、`idu_id_pipe`、`dispatch_pipe`、`WBU output register`。每个流水级保持矩形边界清晰，IFU/IDU/Dispatch 用浅绿色，EXU 用浅紫色，WBU/GPR/CSR 用浅蓝色，HDU/Ctrl 用浅红色。

IFU 内部画 `PC select`、`ifu_ifetch`、`ifu_axi_master`，并在 `ifu_axi_master` 内画 `address FIFO`、`request-batch FIFO`、`instruction FIFO`。同时画 `sbpu/enhanced_bpu generate` 和 `C stream align(optional)`。IDU 内部画 `inst_reserve_stack`、`idu_decode`，在保留栈旁标注可选字段 `pred_taken`、`pred_target`、`pred_ghr`、`inst_len_2`。Dispatch 内部画 `HDU`、`wait-slot`、`dispatch_logic`、`AGU forward hold`、`hot-cache tag shadow(optional)`。EXU 内部画 `ALU`、`BRU`、`LSU`、`MUL`、`DIV`、`CSR unit`、`EXU-local bypass banks`。WBU 内部画 `fixed-priority arbiter`、`ALU/MUL small FIFO`、`latest filtering`、`commit release`。

黑色实线表示主流水载荷：instruction、PC、immediate、rs1/rs2 data、execution type、commit_id、rd/we。橙色线表示预测元数据：pred_taken、pred_target、pred_ghr、inst_len_2，要求从 IFU 一直随同一条指令传到 BRU。蓝色线表示 BRU/CLINT 到 IFU 的重定向：jump_flag、jump_addr、trap_addr。红色线表示 stall/flush：`stall_flag[0]=flush`、`stall_flag[1]=IF stall`、`stall_flag[2]=ID stall`、`stall_flag[3]=Dispatch stall`。紫色线表示提交 ID 释放、旁路暂存区有效和 HDU 就绪判断。

在图中加入 4 个小注释框：1）预测元数据必须与同一条指令一起移动；2）请求批次号用于丢弃重定向前的旧 AXI 响应；3）冲刷只需要清除错误路径有效位和相关队列计数；4）宽数据旁路留在 EXU 内部，Dispatch 只接收就绪/提交 ID 控制信息。
```

检查要点：普通 ALU/LSU/MUL 宽数据不要画成直接回到 Dispatch；Dispatch 只接收旁路就绪、提交 ID 和 AGU 前递保持。暂停/冲刷位定义必须和正文一致。

## A.3 图 3：分发级冒险处理与等待槽状态机图

用途：补充流水线冒险章节，展示提交 ID 分配、RAW/WAW 检测、等待槽捕获和发射状态变化。

生成提示词：

```text
绘制一张分发级冒险处理与等待槽图，图题使用“分发级冒险处理与等待槽”，横向布局，白色背景，扁平矩形模块，浅红色突出冒险检测和等待槽，浅绿色表示分发数据通路，保持与现有报告图 2 和 A53 微架构框图相近的工程图风格。

左侧画“译码输出载荷”，小字标注 `from IDU`，字段包括 decoded control bus、rs1/rs2 addr、rd、reg_we、immediate、PC、raw instruction、prediction metadata、inst_len_2。中间上方画“4 项提交 ID 记分牌”，小字标注 `RTL: hdu`，必须画成 4 个水平槽位，槽位名为 ID0、ID1、ID2、ID3；每个槽位包含 `valid`、`latest`、`rd`、`exu_type`、`commit_id`、`alu_bank_ready`、`lsu_bank_ready`、`mul_bank_ready`。从 rs1/rs2 地址到 4 个 rd 字段画比较线，从新分配 rd 到旧槽位 latest 字段画 WAW 最新写者清除线。

中间下方画单项等待槽 `wait-slot`，旁边画状态机，状态使用中文加代码名：`空闲 EMPTY`、`等待操作数 WAIT_OPERAND`、`可发射 READY_TO_ISSUE`、`冲刷恢复 FLUSH_RECOVERY`。箭头标注条件：捕获当前指令、生产者提交释放、EXU 旁路暂存区有效、AGU 前递有效、dispatch_pipe 接收、EXU 重定向/CLINT 陷入冲刷。等待槽载荷字段画在状态机旁：instruction、PC、immediate、rs data、dependency commit IDs、exu type、prediction metadata、C length。

右侧画“发射流水寄存器”，小字标注 `dispatch_pipe`，输入有两路：当前 IDU 指令和 wait-slot 指令。画一个选择器，标注优先级：wait-slot ready 优先；当前指令只有在无 RAW/WAW/结构/顺序冲突时才能越过；CSR/SYS/存储/异常类指令按保守顺序处理。用紫色线表示提交 ID 释放和旁路可用，用红色虚线表示冲刷恢复，用黑色线表示发射载荷进入 dispatch_pipe。

图底部增加一个简短说明框：该结构是 4 项提交 ID 记分牌 + 单项等待槽，不是 ROB；允许无关年轻指令有限越过发射，但架构状态仍由 WBU 最新写者过滤和提交 ID 释放保证。
```

检查要点：HDU 槽数必须是 4，不要画成 8 项 FIFO 或完整 ROB；等待槽只有 1 项；WAW 使用 latest 过滤；不要暗示任意深度乱序执行。

## A.4 图 4：执行级局部旁路与 LSU 热点缓存数据路径图

用途：说明为什么宽数据旁路保留在 EXU 内部，同时解释 LSU 热点缓存的 Dispatch 标签/EXU 数据体分离和直接映射结构。

生成提示词：

```text
绘制一张执行级局部旁路与 LSU 热点缓存数据路径图，图题使用“执行级局部旁路与 LSU 热点缓存”，横向布局，白色背景，工程框图风格。左侧放“分发/发射寄存器”，小字标注 `Dispatch / dispatch_pipe`；右侧放大区域标题“执行单元”，小字标注 `EXU`，内部再放 `ALU`、`BRU`、`LSU`、`MUL`、`EXU-local bypass banks`。使用浅绿色表示 Dispatch，浅紫色表示 EXU，浅黄色表示 LSU，浅蓝色表示 WBU/GPR。

在 Dispatch 内画“热点缓存影子标签”，小字标注 `hot-cache tag shadow`，内部用小表格表示直接映射标签影子表：index、valid、tag。旁边画“发射就绪判断”，小字标注 `HDU ready decision`，强调 Dispatch 只判断命中和就绪，不保存缓存数据。在 EXU 的 LSU 内画“热点缓存数据体”，小字标注 `hot-cache data body`，内部用直接映射数据 RAM 小表格表示：index、byte data、valid metadata。用紫色细线从 Dispatch 到 LSU，标注 `lsu_hot_cache_hit + index/way metadata`；不要画宽数据从 LSU 或缓存返回 Dispatch。

EXU 内画 3 类结果暂存区：ALU bank、LSU bank、MUL bank。画操作数选择器，连接到 ALU、BRU、MUL 和 store-data 输入。紫色粗线表示 EXU 局部旁路数据：ALU/LSU/MUL result -> bypass banks -> operand mux。黑色线表示 dispatch_pipe 传入的普通操作数。蓝色或黑色线表示结果进入 WBU/GPR。

LSU 内部画普通 AXI4-Lite DMEM 读路径：AR request、read FIFO、R channel return、load extend、writeback；画写路径：store data、write mask、AW/W/B channel。热点缓存命中时，画一个选择器在 LSU 内部选择 `hot-cache data body` 或 `AXI RDATA`，选择后的数据走普通 load extend -> LSU bank -> WBU。

用红色虚线画禁止热点缓存服务的条件，并放在 LSU 周围：输入 FIFO 非空、读返回 FIFO 非空、读写地址冲突、AXI R 通道返回有效、原子操作未完成、拆分/非对齐访问未完成、APB/CLINT/PLIC 访问、store/AMO。底部注释：热点缓存只服务可缓存 DMEM 加载；外设、CLINT、PLIC、store、AMO、拆分非对齐访问绕过或清除热点缓存。
```

检查要点：必须体现直接映射；不能画成通用数据缓存；缓存数据不能进入 Dispatch 分支比较；命中数据与普通 LSU 返回一样进入 LSU bank/WBU；热点缓存默认可关闭。

## A.5 图 5：分支预测参数化结构图

用途：支撑分支预测章节，展示 `ENABLE_BPU_ENHANCED` 和 `ENABLE_BPU_TAGE` 条件生成，以及预测元数据的前端携带与后端训练反馈路径。

生成提示词：

```text
绘制一张前端分支预测参数化架构图，图题使用“分支预测参数化结构”，横向布局，白色背景，模块框图风格与现有报告图 2 和 A53 微架构图一致。整体分成上下或左右两个条件生成分支，顶部用灰色参数条标注 `ENABLE_BPU_ENHANCED`，在增强预测分支内再标注 `ENABLE_BPU_TAGE`。图中可以用小字说明该结构位于取指前端 `IFU`，但不要把 `ifu` 作为图题。

左侧或上方画“基础预测器”，小字标注 `basic sbpu`，标注面积优先，内部包含 BTFN/static bias、small loop predictor(optional)、correlation direction predictor(optional)、JALR target cache、RAS。右侧或下方画“增强预测器”，小字标注 `enhanced_bpu`，内部包含 BTB、GShare PHT、GHR、loop predictor、enhanced RAS、prediction metadata pack。两个分支之间画条件选择，强调基础 BPU 和增强 BPU 是生成期二选一，不是同时工作。

在 `enhanced_bpu` 内画 TAGE 子框，使用灰色虚线边框表示默认关闭。TAGE 子框中画 2 到 4 个表项组：T0、T1、T2、T3，每组包含 valid、tag、counter、useful，不同组标注不同 history length。画 provider select、alternate select 和 final direction decision，但不要把 TAGE 画成大容量缓存。

预测路径从左到右画：PC/pc_valid -> predictor -> pred_taken/pred_target/pred_ghr -> IFU PC select -> ifu_axi_master address FIFO/request-batch FIFO -> IDU reserve stack -> Dispatch -> EXU BRU。训练路径从 EXU BRU 回到 BPU：update_valid、update_pc、update_target、update_next_pc、branch_kind、real_taken、update_ghr。预测元数据用橙色线，训练反馈用蓝色线，冲刷/重定向用红色线。

右侧放小说明框：增强 BPU 可减少方向/目标预测错误导致的流水线冲刷；TAGE 对分支密集程序可能有收益，但表项、标签比较、provider select 和元数据选择会增加 LUT 与 PC 路径压力，因此默认关闭。
```

检查要点：基础 BPU 和增强 BPU 是条件生成二选一；TAGE 是增强 BPU 内的子开关；基础 RAS 与增强 RAS 的参数不要同时显示为同一配置下有效。

## A.6 图 6：关键时序路径拆分图

用途：用于时序收敛章节，展示哪些长组合路径被禁止，哪些路径通过级间寄存器、局部旁路和标签/数据分离进行处理。

生成提示词：

```text
绘制一张 FPGA 时序路径拆分说明图，图题使用“关键时序路径拆分”，横向布局，白色背景，使用两条水平通路对比。整体风格保持工程框图，矩形模块、正交箭头、红色禁止路径和绿色/蓝色推荐路径，避免装饰化。

上半部分标题为“禁止的长组合路径”，用红色虚线和叉号表示：LSU RAM data / ALU result / MUL result -> Dispatch 宽数据旁路选择 -> BRU compare -> jump_flag -> IFU PC enable / IDU reserve-stack write enable。在线路上标注问题：宽数据跨级回拉、BRU 比较接全局 PC 控制、布线后 WNS 风险高。该路径要画得明显不可取，不要画成可接受优化。

下半部分标题为“已采用的时序处理方法”，画出：分发级提前计算 MEM/JALR/branch address -> dispatch_pipe 寄存流水载荷；执行级局部旁路暂存区在 EXU 内保存 ALU/LSU/MUL 结果；BRU 在 EXU 内使用局部旁路操作数比较；WBU 输出寄存提交释放；IFU PC select 只接收已确认的重定向和受控预测。用绿色或蓝色勾号标出 `ifu_pipe`、`idu_id_pipe`、`dispatch_pipe`、`WBU output register` 等寄存点。

单独画一个小框说明 LSU 热点缓存的时序处理：Dispatch only tag shadow(valid/tag/index compare) -> dispatch_pipe hit metadata -> EXU LSU direct-mapped data body -> load extend -> LSU bank/WBU。强调缓存数据不返回 Dispatch，命中数据与普通 LSU 返回数据使用同一写回/旁路路径。

右侧放 PPA/性能观测框，列出 CoreMark、cycles、IPC、CRC、加载结果分支依赖等待次数、分支预测冲刷次数、`u_core` LUT、WNS/WHS。底部说明：OOC 综合只用于早期筛查，最终结论以布线后完整实现为准。
```

检查要点：不要使用不规范术语；红色路径必须明确表示禁止；绿色路径强调寄存器切分、EXU 数据局部化、Dispatch 标签/EXU 数据体分离和布线后实现结果。

## A.7 图 7：软件启动与 BSP 结构图

用途：更新软件设计章节插图，展示启动代码、链接脚本、CLINT/PLIC 驱动、引脚复用、RT-Thread Nano 和测试程序的关系。

生成提示词：

```text
绘制一张软件启动、BSP 与 RT-Thread Nano 结构图，图题使用“软件启动与 BSP 结构”，横向或纵向分层布局，白色背景，扁平矩形模块，风格与硬件图保持一致。使用三层结构：应用层、BSP/驱动层、硬件 MMIO 层。可在图角落小字标注平台为 Alkaid RISC-V SoC，不要把工程名当作唯一大标题。

顶层为应用层，画 `bare-metal tests`、`CoreMark`、`RT-Thread Nano apps`、`finsh/MSH shell`。中间层为 BSP/驱动层，画 `startup.S`、`link.lds`、`trap_entry.S`、`CLINT driver`、`PLIC driver`、`UART console`、`GPIO`、`pinmux GPIO0.IOFCFG`、`SPI`、`I2C`、`Timer/PWM`。底层为硬件 MMIO 层，画 `IMEM/u_imem 0x80000000`、`DMEM/u_dmem 0x80100000`、`CLINT 0x02000000`、`PLIC 0x0C000000`、`APB peripherals 0x84000000`。注意 IMEM/DMEM 是 SoC 总线上的存储器从设备，不要标成旧版紧耦合存储结构。

用蓝色箭头画启动流程：reset -> `_start` -> set gp/sp -> clear bss -> SystemInit -> main 或 rtthread_startup。用红色虚线画中断流程：CLINT timer -> rt_tick_increase，CLINT software interrupt -> scheduler event，PLIC external interrupt -> plic_dispatch_wrapper -> device handler。用绿色线画 MMIO 访问：drivers -> AXI/APB address map。用紫色线画引脚复用：pinmux_select_uart1/i2c0/i2c1/spi0/pwm -> GPIO0.IOFCFG bits -> external pins。

右侧增加一个小编译器/工具链框，标注 `GCC -mtune=alkaid`，列出建模内容：单发射、记分牌、等待槽、加载使用延迟、分支重定向代价、MUL/DIV 延迟。该框只作为软件调度说明，不要画成硬件模块。
```

检查要点：地址映射必须清晰；引脚复用必须画成 GPIO0.IOFCFG 寄存器控制，不要画成独立硬件 pinmux 模块；RT-Thread Nano 节拍来自 CLINT 定时器；PLIC 只负责外部中断分发。
