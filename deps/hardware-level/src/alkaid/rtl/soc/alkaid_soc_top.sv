/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// Alkaid 片上系统顶层
//
// 本模块将处理器核、片上存储、AXI-Lite 互连、APB 外设和中断控制器组合为一个单时钟域系统
// 外部缓存和乒乓缓冲由参数控制，默认配置不生成这些部件，使基础配置保持原有面积和访问时延
// 启用相关参数后，缓存和缓冲只位于处理器核外部
module alkaid_soc_top #(
    parameter bit ENABLE_RV64            = `IS_RV64,
    parameter int PIPELINE_STAGES        = `PIPELINE_STAGES,
    parameter bit ENABLE_ZBA             = `HAS_ZBA,
    parameter bit ENABLE_ZBB             = `HAS_ZBB,
    parameter bit ENABLE_ZBS             = `HAS_ZBS,
    parameter bit ENABLE_ZBC             = `HAS_ZBC,
    parameter bit ENABLE_C               = `HAS_C,
    parameter bit ENABLE_A               = `HAS_A,
    parameter bit ENABLE_MISALIGNED_DATA = `HAS_MISALIGNED_DATA,
    parameter bit ENABLE_LSU_HOT_CACHE   = `ENABLE_LSU_HOT_CACHE,
    parameter int LSU_HOT_CACHE_DEPTH    = `LSU_HOT_CACHE_DEPTH,
    parameter int LSU_HOT_CACHE_WAYS     = `LSU_HOT_CACHE_WAYS,
    // 互连入口功能独立于 LSU 本地缓存；当 L0STAGES=0 且两个外部缓存关闭时，M0 和 M1 仍保持直接传输
    // 因此基础配置不会引入额外的请求阶段
    parameter int M0_AXI_PINGPONG_STAGES = `M0_AXI_PINGPONG_STAGES,
    parameter int M1_AXI_PINGPONG_STAGES = `M1_AXI_PINGPONG_STAGES,
    parameter bit M0_AXI_PINGPONG_FALL_THROUGH = `M0_AXI_PINGPONG_FALL_THROUGH,
    parameter bit M1_AXI_PINGPONG_FALL_THROUGH = `M1_AXI_PINGPONG_FALL_THROUGH,
    parameter bit ENABLE_ICACHE          = `ENABLE_ICACHE,
    parameter int ICACHE_ENTRIES         = `ICACHE_ENTRIES,
    parameter int ICACHE_WAYS            = `ICACHE_WAYS,
    parameter int ICACHE_OUTSTANDING_DEPTH = `ICACHE_OUTSTANDING_DEPTH,
    parameter bit ICACHE_PREFETCH         = `ICACHE_PREFETCH,
    parameter bit ENABLE_DCACHE          = `ENABLE_DCACHE,
    parameter int DCACHE_ENTRIES         = `DCACHE_ENTRIES,
    parameter int DCACHE_WAYS            = `DCACHE_WAYS,
    parameter int DCACHE_OUTSTANDING_DEPTH = `DCACHE_OUTSTANDING_DEPTH,
    parameter bit INIT_ITCM              = `INIT_ITCM,
    parameter string ITCM_INIT_FILE      = `ITCM_INIT_FILE,
    parameter bit INIT_DTCM              = `INIT_DTCM,
    parameter string DTCM_INIT_FILE      = `DTCM_INIT_FILE,
    parameter int BPU_BHT_ENTRIES        = `BPU_BHT_ENTRIES,
    parameter bit ENABLE_BPU_LOOP_PRED   = `ENABLE_BPU_LOOP_PRED,
    parameter int BPU_LOOP_ENTRIES       = `BPU_LOOP_ENTRIES,
    parameter int BPU_LOOP_TAG_WIDTH     = `BPU_LOOP_TAG_WIDTH,
    parameter int BPU_LOOP_COUNT_WIDTH   = `BPU_LOOP_COUNT_WIDTH,
    parameter bit ENABLE_BPU_CORR_PRED   = `ENABLE_BPU_CORR_PRED,
    parameter int BPU_CORR_HISTORY_ENTRIES = `BPU_CORR_HISTORY_ENTRIES,
    parameter int BPU_CORR_HISTORY_BITS  = `BPU_CORR_HISTORY_BITS,
    parameter int BPU_CORR_PHT_ENTRIES   = `BPU_CORR_PHT_ENTRIES,
    parameter int BPU_JALR_ENTRIES       = `BPU_JALR_ENTRIES,
    parameter int BPU_RAS_DEPTH          = `BPU_RAS_DEPTH,
    parameter bit ENABLE_BPU_ENHANCED    = `ENABLE_BPU_ENHANCED,
    parameter bit ENABLE_BPU_TAGE        = `ENABLE_BPU_TAGE,
    parameter int BPU_BTB_SETS           = `BPU_BTB_SETS,
    parameter int BPU_GSHARE_ENTRIES     = `BPU_GSHARE_ENTRIES,
    parameter int BPU_GHR_BITS           = `BPU_GHR_BITS,
    parameter int BPU_ENH_RAS_DEPTH      = `BPU_ENH_RAS_DEPTH,
    parameter int BPU_TAGE_TABLES        = `BPU_TAGE_TABLES,
    parameter int BPU_TAGE_ENTRIES       = `BPU_TAGE_ENTRIES,
    parameter int BPU_TAGE_TAG_WIDTH     = `BPU_TAGE_TAG_WIDTH,
    parameter int BPU_TAGE_HIST0         = `BPU_TAGE_HIST0,
    parameter int BPU_TAGE_HIST1         = `BPU_TAGE_HIST1,
    parameter int BPU_TAGE_HIST2         = `BPU_TAGE_HIST2,
    parameter int BPU_TAGE_HIST3         = `BPU_TAGE_HIST3,
    parameter bit ENABLE_PERIP_TIMER     = `ENABLE_PERIP_TIMER,
    parameter bit ENABLE_PERIP_SPI       = `ENABLE_PERIP_SPI,
    parameter bit ENABLE_PERIP_I2C0      = `ENABLE_PERIP_I2C0,
    parameter bit ENABLE_PERIP_I2C1      = `ENABLE_PERIP_I2C1,
    parameter bit ENABLE_PERIP_UART0     = `ENABLE_PERIP_UART0,
    parameter bit ENABLE_PERIP_UART1     = `ENABLE_PERIP_UART1,
    parameter bit ENABLE_PERIP_GPIO0     = `ENABLE_PERIP_GPIO0,
    parameter bit ENABLE_PERIP_GPIO1     = `ENABLE_PERIP_GPIO1
) (
    input wire clk,
    input wire rst_n,

    // UART0 使用独立接收和发送引脚，不经过 GPIO 复用选择
    input  wire uart0_rxd_i,
    output wire uart0_txd_o,

    // GPIO0 提供软件可编程输出、方向控制及专用外设复用引脚
    input  wire [31:0] gpio0_in_i,
    output wire [31:0] gpio0_out_o,
    output wire [31:0] gpio0_dir_o,
    // GPIO1 提供第二组独立的软件可编程输出和方向控制引脚
    input  wire [31:0] gpio1_in_i,
    output wire [31:0] gpio1_out_o,
    output wire [31:0] gpio1_dir_o,

    // low_speed_clk_i 作为外设定时器的可选低速时钟输入
    input wire low_speed_clk_i
);

    // AXI2APB 桥与外设槽位信号：APB 时钟与复位由系统时钟直接派生
    wire                           S_AXI_ACLK;
    wire                           S_AXI_ARESETN;
    wire [     `APB_DEV_COUNT-1:0] PSEL;
    wire                           PENABLE;
    wire [    `APB_ADDR_WIDTH-1:0] PADDR;
    wire                           PWRITE;
    wire [                  31:0] PWDATA;
    wire [                  31:0] PRDATA        [`APB_DEV_COUNT];
    wire [     `APB_DEV_COUNT-1:0] PREADY;
    wire [     `APB_DEV_COUNT-1:0] PSLVERR;

    // S_AXI_* 连接 AXI2APB 桥，是互连访问 APB 外设窗口时使用的 AXI-Lite 从端接口
    wire [    `BUS_ADDR_WIDTH-1:0] S_AXI_AWADDR;
    wire [                    2:0] S_AXI_AWPROT;
    wire                           S_AXI_AWVALID;
    wire                           S_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] S_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] S_AXI_WSTRB;
    wire                           S_AXI_WVALID;
    wire                           S_AXI_WREADY;
    wire [                    1:0] S_AXI_BRESP;
    wire                           S_AXI_BVALID;
    wire                           S_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] S_AXI_ARADDR;
    wire [                    2:0] S_AXI_ARPROT;
    wire                           S_AXI_ARVALID;
    wire                           S_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] S_AXI_RDATA;
    wire [                    1:0] S_AXI_RRESP;
    wire                           S_AXI_RVALID;
    wire                           S_AXI_RREADY;

    // PCLK 与 PRESETn 由 AXI2APB 桥从系统时钟和复位直接产生，供所有 APB 外设使用
    wire                           PCLK;
    wire                           PRESETn;

    // 以下信号收集各外设的事件和中断请求，再按固定槽位组成 irq_vec
    wire uart0_event, uart1_event;
    wire spi_events;
    wire i2c0_interrupt, i2c1_interrupt;
    wire gpio0_interrupt, gpio1_interrupt;
    wire [ 3:0] timer_events;

    // 中断向量按固定槽位送入 CLINT/PLIC；外设关闭时对应位由 perip_top 置零
    wire [10:0] irq_vec;
    assign irq_vec = {
        gpio1_interrupt,  // [10]
        gpio0_interrupt,  // [9]
        uart1_event,  // [8]
        uart0_event,  // [7]
        i2c1_interrupt,  // [6]
        i2c0_interrupt,  // [5]
        spi_events,  // [4]
        timer_events  // [3:0]
    };

    // M0_AXI_* 服务 IFU 取指读请求；M1_AXI_* 服务 EXU 的数据读写请求
    wire [`INST_ADDR_WIDTH-1:0] M0_AXI_ARADDR;
    wire [                 2:0] M0_AXI_ARPROT;
    wire                        M0_AXI_ARVALID;
    wire                        M0_AXI_ARREADY;
    wire [`BUS_DATA_WIDTH-1:0]  M0_AXI_RDATA;
    wire [                 1:0] M0_AXI_RRESP;
    wire                        M0_AXI_RVALID;
    wire                        M0_AXI_RREADY;

    wire [    `BUS_ADDR_WIDTH-1:0] M1_AXI_AWADDR;
    wire [                 2:0] M1_AXI_AWPROT;
    wire                        M1_AXI_AWVALID;
    wire                        M1_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] M1_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB;
    wire                        M1_AXI_WVALID;
    wire                        M1_AXI_WREADY;
    wire [                 1:0] M1_AXI_BRESP;
    wire                        M1_AXI_BVALID;
    wire                        M1_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] M1_AXI_ARADDR;
    wire [                 2:0] M1_AXI_ARPROT;
    wire                        M1_AXI_ARVALID;
    wire                        M1_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] M1_AXI_RDATA;
    wire [                 1:0] M1_AXI_RRESP;
    wire                        M1_AXI_RVALID;
    wire                        M1_AXI_RREADY;

    // IMEM 和 DMEM 的 AXI-Lite 原始读响应与 FIFO 队首数据同时送入互连，用于减少读数据选择级数
    wire [    `BUS_ADDR_WIDTH-1:0] IMEM_AXI_AWADDR;
    wire [                 2:0] IMEM_AXI_AWPROT;
    wire                        IMEM_AXI_AWVALID;
    wire                        IMEM_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB;
    wire                        IMEM_AXI_WVALID;
    wire                        IMEM_AXI_WREADY;
    wire [                 1:0] IMEM_AXI_BRESP;
    wire                        IMEM_AXI_BVALID;
    wire                        IMEM_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] IMEM_AXI_ARADDR;
    wire [                 2:0] IMEM_AXI_ARPROT;
    wire                        IMEM_AXI_ARVALID;
    wire                        IMEM_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA;
    wire [                 1:0] IMEM_AXI_RRESP;
    wire                        IMEM_AXI_RVALID;
    wire                        IMEM_AXI_RREADY;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA_RAW;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA_FIFO_HEAD;
    wire                        IMEM_AXI_RDATA_FIFO_NONEMPTY;

    wire [    `BUS_ADDR_WIDTH-1:0] DMEM_AXI_AWADDR;
    wire [                 2:0] DMEM_AXI_AWPROT;
    wire                        DMEM_AXI_AWVALID;
    wire                        DMEM_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB;
    wire                        DMEM_AXI_WVALID;
    wire                        DMEM_AXI_WREADY;
    wire [                 1:0] DMEM_AXI_BRESP;
    wire                        DMEM_AXI_BVALID;
    wire                        DMEM_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] DMEM_AXI_ARADDR;
    wire [                 2:0] DMEM_AXI_ARPROT;
    wire                        DMEM_AXI_ARVALID;
    wire                        DMEM_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA;
    wire [                 1:0] DMEM_AXI_RRESP;
    wire                        DMEM_AXI_RVALID;
    wire                        DMEM_AXI_RREADY;
    // 两个存储端口都完整连接 RAM 控制器的读数据辅助输出
    // LSU 当前不使用数据侧副本，但省略具名连接会使 IP 包装器报告 RTL 告警
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA_RAW;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA_FIFO_HEAD;
    wire                        DMEM_AXI_RDATA_FIFO_NONEMPTY;

    // OM1_AXI_* 连接 CLINT 的 AXI-Lite 从端，用于访问软件中断和定时中断寄存器
    wire                           OM1_AXI_ACLK;
    wire                           OM1_AXI_ARESETN;
    wire [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_AWADDR;
    wire [                    2:0] OM1_AXI_AWPROT;
    wire                           OM1_AXI_AWVALID;
    wire                           OM1_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM1_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] OM1_AXI_WSTRB;
    wire                           OM1_AXI_WVALID;
    wire                           OM1_AXI_WREADY;
    wire [                    1:0] OM1_AXI_BRESP;
    wire                           OM1_AXI_BVALID;
    wire                           OM1_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_ARADDR;
    wire [                    2:0] OM1_AXI_ARPROT;
    wire                           OM1_AXI_ARVALID;
    wire                           OM1_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM1_AXI_RDATA;
    wire [                    1:0] OM1_AXI_RRESP;
    wire                           OM1_AXI_RVALID;
    wire                           OM1_AXI_RREADY;

    // OM2_AXI_* 连接 PLIC 的 AXI-Lite 从端，用于访问外部中断优先级和使能寄存器
    wire                           OM2_AXI_ACLK;
    wire                           OM2_AXI_ARESETN;
    wire [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_AWADDR;
    wire [                    2:0] OM2_AXI_AWPROT;
    wire                           OM2_AXI_AWVALID;
    wire                           OM2_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM2_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] OM2_AXI_WSTRB;
    wire                           OM2_AXI_WVALID;
    wire                           OM2_AXI_WREADY;
    wire [                    1:0] OM2_AXI_BRESP;
    wire                           OM2_AXI_BVALID;
    wire                           OM2_AXI_BREADY;
    wire [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_ARADDR;
    wire [                    2:0] OM2_AXI_ARPROT;
    wire                           OM2_AXI_ARVALID;
    wire                           OM2_AXI_ARREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM2_AXI_RDATA;
    wire [                    1:0] OM2_AXI_RRESP;
    wire                           OM2_AXI_RVALID;
    wire                           OM2_AXI_RREADY;

    // gpio*_dir 在内部使用“高电平表示输出”的定义，文件末尾再转换为板级端口电平
    wire [31:0] gpio0_dir;
    wire [31:0] gpio1_dir;

    // clint_* 在处理器核与 CLINT 之间传递异常、返回跳转、CSR、存储访问和中断控制信息
    wire [`INST_ADDR_WIDTH-1:0] clint_int_addr_i;
    wire                        clint_int_jump_i;
    wire                        clint_int_assert_i;
    wire [`INST_ADDR_WIDTH-1:0] clint_inst_addr_o;
    wire [`INST_DATA_WIDTH-1:0] clint_inst_data_o;
    wire                        clint_inst_valid_o;
    wire                        clint_inst_len_2_o;
    wire                        clint_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] clint_jump_addr_o;
    wire [`CU_BUS_WIDTH-1:0]    clint_stall_flag_o;
    wire                        clint_atom_opt_busy_o;
    wire                        clint_sys_op_ecall_o;
    wire                        clint_sys_op_ebreak_o;
    wire                        clint_sys_op_mret_o;
    wire                        clint_illegal_inst_o;
    wire                        clint_misaligned_load_o;
    wire                        clint_misaligned_store_o;
    wire                        clint_misaligned_fetch_o;
    wire                        clint_exu_stall_o;
    wire                        clint_we_i;
    wire [`BUS_ADDR_WIDTH-1:0]  clint_waddr_i;
    wire [`BUS_ADDR_WIDTH-1:0]  clint_raddr_i;
    wire [`REG_DATA_WIDTH-1:0]  clint_data_i;
    wire [`REG_DATA_WIDTH-1:0]  clint_data_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mtvec_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mepc_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mstatus_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mie_o;
    wire                        clint_ext_int_req;

    // 默认短流水配置启用 USE_LEGACY_BPU，因为把循环分支全部延后到 EXU 判定会降低指令吞吐
    // 浅流水的跳转地址修正开销不足以抵消该损失，性能配置通过 ENABLE_BPU_ENHANCED 显式选择增强预测器
    localparam bit USE_LEGACY_BPU =
        (ENABLE_LSU_HOT_CACHE || !ENABLE_BPU_ENHANCED);
    // DCache 命中数据由本地存储阵列在一个周期后返回，未命中仍使用普通 LSU 完成路径
    // M1 乒乓缓冲关闭或 DCache 启用时，core_top 才允许 LSU 申请一拍读取提前完成
    localparam bit USE_DTCM_LOAD_LOOKAHEAD =
        (M1_AXI_PINGPONG_STAGES == 0) || ENABLE_DCACHE;
    // 处理器核仅连接标准 M0/M1 AXI-Lite 端口，外部性能功能不会侵入核心接口
    core_top #(
        .PIPELINE_STAGES       (PIPELINE_STAGES),
        .ENABLE_RV64           (ENABLE_RV64),
        .ENABLE_ZBA            (ENABLE_ZBA),
        .ENABLE_ZBB            (ENABLE_ZBB),
        .ENABLE_ZBS            (ENABLE_ZBS),
        .ENABLE_ZBC            (ENABLE_ZBC),
        .ENABLE_C              (ENABLE_C),
        .ENABLE_A              (ENABLE_A),
        .ENABLE_MISALIGNED_DATA(ENABLE_MISALIGNED_DATA),
        .ENABLE_LSU_HOT_CACHE  (ENABLE_LSU_HOT_CACHE),
        .ENABLE_DTCM_LOAD_LOOKAHEAD(USE_DTCM_LOAD_LOOKAHEAD),
        .ENABLE_BPU_LEGACY     (USE_LEGACY_BPU),
        .LSU_HOT_CACHE_DEPTH   (LSU_HOT_CACHE_DEPTH),
        .LSU_HOT_CACHE_WAYS    (LSU_HOT_CACHE_WAYS),
        .BPU_BHT_ENTRIES       (BPU_BHT_ENTRIES),
        .ENABLE_BPU_LOOP_PRED  (ENABLE_BPU_LOOP_PRED),
        .BPU_LOOP_ENTRIES      (BPU_LOOP_ENTRIES),
        .BPU_LOOP_TAG_WIDTH    (BPU_LOOP_TAG_WIDTH),
        .BPU_LOOP_COUNT_WIDTH  (BPU_LOOP_COUNT_WIDTH),
        .ENABLE_BPU_CORR_PRED  (ENABLE_BPU_CORR_PRED),
        .BPU_CORR_HISTORY_ENTRIES(BPU_CORR_HISTORY_ENTRIES),
        .BPU_CORR_HISTORY_BITS (BPU_CORR_HISTORY_BITS),
        .BPU_CORR_PHT_ENTRIES  (BPU_CORR_PHT_ENTRIES),
        .BPU_JALR_ENTRIES      (BPU_JALR_ENTRIES),
        .BPU_RAS_DEPTH         (BPU_RAS_DEPTH),
        .ENABLE_BPU_ENHANCED   (ENABLE_BPU_ENHANCED),
        .ENABLE_BPU_TAGE       (ENABLE_BPU_TAGE),
        .BPU_BTB_SETS          (BPU_BTB_SETS),
        .BPU_GSHARE_ENTRIES    (BPU_GSHARE_ENTRIES),
        .BPU_GHR_BITS          (BPU_GHR_BITS),
        .BPU_ENH_RAS_DEPTH     (BPU_ENH_RAS_DEPTH),
        .BPU_TAGE_TABLES       (BPU_TAGE_TABLES),
        .BPU_TAGE_ENTRIES      (BPU_TAGE_ENTRIES),
        .BPU_TAGE_TAG_WIDTH    (BPU_TAGE_TAG_WIDTH),
        .BPU_TAGE_HIST0        (BPU_TAGE_HIST0),
        .BPU_TAGE_HIST1        (BPU_TAGE_HIST1),
        .BPU_TAGE_HIST2        (BPU_TAGE_HIST2),
        .BPU_TAGE_HIST3        (BPU_TAGE_HIST3)
    ) u_core (
        .clk        (clk),
        .rst_n      (rst_n),
        .irq_sources(irq_vec[7:0]), // 中断向量输入
        .clint_int_addr_i      (clint_int_addr_i),
        .clint_int_jump_i      (clint_int_jump_i),
        .clint_int_assert_i    (clint_int_assert_i),
        .clint_inst_addr_o     (clint_inst_addr_o),
        .clint_inst_data_o     (clint_inst_data_o),
        .clint_inst_valid_o    (clint_inst_valid_o),
        .clint_inst_len_2_o    (clint_inst_len_2_o),
        .clint_jump_flag_o     (clint_jump_flag_o),
        .clint_jump_addr_o     (clint_jump_addr_o),
        .clint_stall_flag_o    (clint_stall_flag_o),
        .clint_atom_opt_busy_o (clint_atom_opt_busy_o),
        .clint_sys_op_ecall_o  (clint_sys_op_ecall_o),
        .clint_sys_op_ebreak_o (clint_sys_op_ebreak_o),
        .clint_sys_op_mret_o   (clint_sys_op_mret_o),
        .clint_illegal_inst_o  (clint_illegal_inst_o),
        .clint_misaligned_load_o(clint_misaligned_load_o),
        .clint_misaligned_store_o(clint_misaligned_store_o),
        .clint_misaligned_fetch_o(clint_misaligned_fetch_o),
        .clint_exu_stall_o     (clint_exu_stall_o),
        .clint_we_i            (clint_we_i),
        .clint_waddr_i         (clint_waddr_i),
        .clint_raddr_i         (clint_raddr_i),
        .clint_data_i          (clint_data_i),
        .clint_data_o          (clint_data_o),
        .clint_csr_mtvec_o     (clint_csr_mtvec_o),
        .clint_csr_mepc_o      (clint_csr_mepc_o),
        .clint_csr_mstatus_o   (clint_csr_mstatus_o),
        .clint_csr_mie_o       (clint_csr_mie_o),

        // M0_AXI_* 将 IFU 发起的指令读取请求送入外部 AXI-Lite 互连
        .M0_AXI_ARADDR (M0_AXI_ARADDR),
        .M0_AXI_ARPROT (M0_AXI_ARPROT),
        .M0_AXI_ARVALID(M0_AXI_ARVALID),
        .M0_AXI_ARREADY(M0_AXI_ARREADY),
        .M0_AXI_RDATA  (M0_AXI_RDATA),
        .M0_AXI_RRESP  (M0_AXI_RRESP),
        .M0_AXI_RVALID (M0_AXI_RVALID),
        .M0_AXI_RREADY (M0_AXI_RREADY),

        // M1_AXI_* 将 EXU 发起的数据读写请求送入外部 AXI-Lite 互连
        .M1_AXI_AWADDR (M1_AXI_AWADDR),
        .M1_AXI_AWPROT (M1_AXI_AWPROT),
        .M1_AXI_AWVALID(M1_AXI_AWVALID),
        .M1_AXI_AWREADY(M1_AXI_AWREADY),
        .M1_AXI_WDATA  (M1_AXI_WDATA),
        .M1_AXI_WSTRB  (M1_AXI_WSTRB),
        .M1_AXI_WVALID (M1_AXI_WVALID),
        .M1_AXI_WREADY (M1_AXI_WREADY),
        .M1_AXI_BRESP  (M1_AXI_BRESP),
        .M1_AXI_BVALID (M1_AXI_BVALID),
        .M1_AXI_BREADY (M1_AXI_BREADY),
        .M1_AXI_ARADDR (M1_AXI_ARADDR),
        .M1_AXI_ARPROT (M1_AXI_ARPROT),
        .M1_AXI_ARVALID(M1_AXI_ARVALID),
        .M1_AXI_ARREADY(M1_AXI_ARREADY),
        .M1_AXI_RDATA  (M1_AXI_RDATA),
        .M1_AXI_RRESP  (M1_AXI_RRESP),
        .M1_AXI_RVALID (M1_AXI_RVALID),
        .M1_AXI_RREADY (M1_AXI_RREADY)
    );

    // CLINT 同时处理异常、软件/定时中断和其 AXI-Lite 配置寄存器
    clint #(
        .PIPELINE_STAGES(PIPELINE_STAGES)
    ) u_clint (
        .clk               (clk),
        .rst_n             (rst_n),
        .inst_addr_i       (clint_inst_addr_o),
        .inst_data_i       (clint_inst_data_o),
        .inst_valid_i      (clint_inst_valid_o),
        .inst_len_2_i      (clint_inst_len_2_o),
        .jump_flag_i       (clint_jump_flag_o),
        .jump_addr_i       (clint_jump_addr_o),
        .stall_flag_i      (clint_stall_flag_o),
        .atom_opt_busy_i   (clint_atom_opt_busy_o),
        .sys_op_ecall_i    (clint_sys_op_ecall_o),
        .sys_op_ebreak_i   (clint_sys_op_ebreak_o),
        .sys_op_mret_i     (clint_sys_op_mret_o),
        .illegal_inst_i    (clint_illegal_inst_o),
        .misaligned_load_i (clint_misaligned_load_o),
        .misaligned_store_i(clint_misaligned_store_o),
        .misaligned_fetch_i(clint_misaligned_fetch_o),
        .exu_stall_i       (clint_exu_stall_o),
        .data_i            (clint_data_o),
        .csr_mtvec         (clint_csr_mtvec_o),
        .csr_mepc          (clint_csr_mepc_o),
        .csr_mstatus       (clint_csr_mstatus_o),
        .csr_mie           (clint_csr_mie_o),
        .we_o              (clint_we_i),
        .waddr_o           (clint_waddr_i),
        .raddr_o           (clint_raddr_i),
        .data_o            (clint_data_i),
        .int_addr_o        (clint_int_addr_i),
        .int_jump_o        (clint_int_jump_i),
        .int_assert_o      (clint_int_assert_i),
        .ext_int_req_i     (clint_ext_int_req),
        .S_AXI_ACLK        (OM1_AXI_ACLK),
        .S_AXI_ARESETN     (OM1_AXI_ARESETN),
        .S_AXI_AWADDR      (OM1_AXI_AWADDR[`CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_AXI_AWPROT      (OM1_AXI_AWPROT),
        .S_AXI_AWVALID     (OM1_AXI_AWVALID),
        .S_AXI_AWREADY     (OM1_AXI_AWREADY),
        .S_AXI_WDATA       (OM1_AXI_WDATA),
        .S_AXI_WSTRB       (OM1_AXI_WSTRB),
        .S_AXI_WVALID      (OM1_AXI_WVALID),
        .S_AXI_WREADY      (OM1_AXI_WREADY),
        .S_AXI_BRESP       (OM1_AXI_BRESP),
        .S_AXI_BVALID      (OM1_AXI_BVALID),
        .S_AXI_BREADY      (OM1_AXI_BREADY),
        .S_AXI_ARADDR      (OM1_AXI_ARADDR[`CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_AXI_ARPROT      (OM1_AXI_ARPROT),
        .S_AXI_ARVALID     (OM1_AXI_ARVALID),
        .S_AXI_ARREADY     (OM1_AXI_ARREADY),
        .S_AXI_RDATA       (OM1_AXI_RDATA),
        .S_AXI_RRESP       (OM1_AXI_RRESP),
        .S_AXI_RVALID      (OM1_AXI_RVALID),
        .S_AXI_RREADY      (OM1_AXI_RREADY)
    );

    // PLIC 汇聚外设中断，优先级寄存器通过独立 AXI-Lite 从端访问
    plic_top #(
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`PLIC_ADDR_WIDTH)
    ) u_plic (
        .S_AXI_ACLK   (OM2_AXI_ACLK),
        .S_AXI_ARESETN(OM2_AXI_ARESETN),
        .S_AXI_AWADDR (OM2_AXI_AWADDR[`PLIC_ADDR_WIDTH-1:0]),
        .S_AXI_AWPROT (OM2_AXI_AWPROT),
        .S_AXI_AWVALID(OM2_AXI_AWVALID),
        .S_AXI_AWREADY(OM2_AXI_AWREADY),
        .S_AXI_WDATA  (OM2_AXI_WDATA),
        .S_AXI_WSTRB  (OM2_AXI_WSTRB),
        .S_AXI_WVALID (OM2_AXI_WVALID),
        .S_AXI_WREADY (OM2_AXI_WREADY),
        .S_AXI_BRESP  (OM2_AXI_BRESP),
        .S_AXI_BVALID (OM2_AXI_BVALID),
        .S_AXI_BREADY (OM2_AXI_BREADY),
        .S_AXI_ARADDR (OM2_AXI_ARADDR[`PLIC_ADDR_WIDTH-1:0]),
        .S_AXI_ARPROT (OM2_AXI_ARPROT),
        .S_AXI_ARVALID(OM2_AXI_ARVALID),
        .S_AXI_ARREADY(OM2_AXI_ARREADY),
        .S_AXI_RDATA  (OM2_AXI_RDATA),
        .S_AXI_RRESP  (OM2_AXI_RRESP),
        .S_AXI_RVALID (OM2_AXI_RVALID),
        .S_AXI_RREADY (OM2_AXI_RREADY),
        .irq_sources  (irq_vec),
        .irq_valid    (clint_ext_int_req)
    );

    // u_axi2apb 将互连提供的 AXI-Lite 读写请求转换为 APB 两拍访问，并把外设响应返回互连
    axi2apb #(
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`APB_ADDR_WIDTH),
        .C_APB_ADDR_WIDTH  (`APB_SLAVE_ADDR_WIDTH)
    ) u_axi2apb (
        .S_AXI_ACLK   (S_AXI_ACLK),
        .S_AXI_ARESETN(S_AXI_ARESETN),
        .S_AXI_AWADDR (S_AXI_AWADDR[`APB_ADDR_WIDTH-1:0]),
        .S_AXI_AWPROT (S_AXI_AWPROT),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),
        .S_AXI_WDATA  (S_AXI_WDATA),
        .S_AXI_WSTRB  (S_AXI_WSTRB),
        .S_AXI_WVALID (S_AXI_WVALID),
        .S_AXI_WREADY (S_AXI_WREADY),
        .S_AXI_BRESP  (S_AXI_BRESP),
        .S_AXI_BVALID (S_AXI_BVALID),
        .S_AXI_BREADY (S_AXI_BREADY),
        .S_AXI_ARADDR (S_AXI_ARADDR[`APB_ADDR_WIDTH-1:0]),
        .S_AXI_ARPROT (S_AXI_ARPROT),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),
        .S_AXI_RDATA  (S_AXI_RDATA),
        .S_AXI_RRESP  (S_AXI_RRESP),
        .S_AXI_RVALID (S_AXI_RVALID),
        .S_AXI_RREADY (S_AXI_RREADY),
        .PSEL         (PSEL),
        .PENABLE      (PENABLE),
        .PADDR        (PADDR),
        .PWRITE       (PWRITE),
        .PWDATA       (PWDATA),
        .PRDATA       (PRDATA),
        .PREADY       (PREADY),
        .PSLVERR      (PSLVERR),
        .PCLK         (PCLK),
        .PRESETn      (PRESETn)
    );

`ifdef JYD_PLATFORM
    wire [39:0] jyd_virtual_seg;
    wire [31:0] jyd_seg_raw;
    wire [31:0] jyd_counter_ms;

    // JYD 竞赛 MMIO 外设位于 0x8020_0000
    jyd_perip_apb u_jyd_perip (
        .HCLK              (PCLK),
        .HRESETn           (PRESETn),
        .CNTCLK            (PCLK),
        .PADDR             (PADDR),
        .PWDATA            (PWDATA),
        .PWRITE            (PWRITE),
        .PSEL              (PSEL),
        .PENABLE           (PENABLE),
        .PRDATA            (PRDATA),
        .PREADY            (PREADY),
        .PSLVERR           (PSLVERR),
        .virtual_sw_input  ({gpio1_in_i, gpio0_in_i}),
        .virtual_key_input (gpio0_in_i[7:0]),
        .virtual_seg_output(jyd_virtual_seg),
        .virtual_seg_raw_output(jyd_seg_raw),
        .virtual_counter_ms_output(jyd_counter_ms),
        .virtual_led_output(gpio0_out_o)
    );

    assign gpio1_out_o = jyd_virtual_seg[31:0];
    assign gpio0_dir = 32'hffff_ffff;
    assign gpio1_dir = 32'hffff_ffff;
    assign uart0_txd_o = 1'b1;
    assign uart0_event = 1'b0;
    assign uart1_event = 1'b0;
    assign spi_events = 1'b0;
    assign i2c0_interrupt = 1'b0;
    assign i2c1_interrupt = 1'b0;
    assign gpio0_interrupt = 1'b0;
    assign gpio1_interrupt = 1'b0;
    assign timer_events = 4'b0;
`else
    // u_perip_top 依据各 ENABLE_PERIP_* 参数生成 APB 外设；关闭的槽位仍立即返回空闲响应
    perip_top #(
        .APB_DEV_COUNT       (`APB_DEV_COUNT),
        .APB_SLAVE_ADDR_WIDTH(`APB_SLAVE_ADDR_WIDTH),
        .BUS_DATA_WIDTH      (`BUS_DATA_WIDTH),
        .ENABLE_PERIP_TIMER  (ENABLE_PERIP_TIMER),
        .ENABLE_PERIP_SPI    (ENABLE_PERIP_SPI),
        .ENABLE_PERIP_I2C0   (ENABLE_PERIP_I2C0),
        .ENABLE_PERIP_I2C1   (ENABLE_PERIP_I2C1),
        .ENABLE_PERIP_UART0  (ENABLE_PERIP_UART0),
        .ENABLE_PERIP_UART1  (ENABLE_PERIP_UART1),
        .ENABLE_PERIP_GPIO0  (ENABLE_PERIP_GPIO0),
        .ENABLE_PERIP_GPIO1  (ENABLE_PERIP_GPIO1)
    ) u_perip_top (
        .HCLK             (PCLK),
        .HRESETn          (PRESETn),
        .PADDR            (PADDR),
        .PWDATA           (PWDATA),
        .PWRITE           (PWRITE),
        .PSEL             (PSEL),
        .PENABLE          (PENABLE),
        .PRDATA           (PRDATA),
        .PREADY           (PREADY),
        .PSLVERR          (PSLVERR),
        // UART0 使用顶层的专用收发引脚和事件信号
        .uart0_rxd_i      (uart0_rxd_i),
        .uart0_txd_o      (uart0_txd_o),
        .uart0_event_o    (uart0_event),
        // 其余外设事件在此返回，以便上方 irq_vec 形成固定中断位序
        .uart1_event_o    (uart1_event),
        .spi_events_o     (spi_events),
        .i2c0_interrupt_o (i2c0_interrupt),
        .i2c1_interrupt_o (i2c1_interrupt),
        // GPIO0 同时提供普通引脚与专用外设复用引脚
        .gpio0_in_i       (gpio0_in_i),
        .gpio0_out_o      (gpio0_out_o),
        .gpio0_dir_o      (gpio0_dir),
        .gpio0_interrupt_o(gpio0_interrupt),
        // GPIO1 提供独立普通引脚，不参与专用外设复用
        .gpio1_in_i       (gpio1_in_i),
        .gpio1_out_o      (gpio1_out_o),
        .gpio1_dir_o      (gpio1_dir),
        .gpio1_interrupt_o(gpio1_interrupt),
        // 定时器使用低速时钟输入，并将四路事件返回 irq_vec
        .dft_cg_enable_i  (1'b0),
        .low_speed_clk_i  (low_speed_clk_i),
        .timer_events_o   (timer_events)
    );
`endif

    // GPIO 顶层方向端口连接 Xilinx TRI_T：取值一表示输入或高阻，而 APB GPIO
    // PADDIR 寄存器以取值一表示输出
    assign gpio0_dir_o = ~gpio0_dir;
    assign gpio1_dir_o = ~gpio1_dir;

    // u_axi_interconnect 对 M0/M1 请求进行地址选择和仲裁，并在参数启用时插入核外缓存或乒乓缓冲
    axi_interconnect #(
        .C_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .M0_AXI_PINGPONG_STAGES(M0_AXI_PINGPONG_STAGES),
        .M1_AXI_PINGPONG_STAGES(M1_AXI_PINGPONG_STAGES),
        .M0_AXI_PINGPONG_FALL_THROUGH(M0_AXI_PINGPONG_FALL_THROUGH),
        .M1_AXI_PINGPONG_FALL_THROUGH(M1_AXI_PINGPONG_FALL_THROUGH),
        .ENABLE_ICACHE          (ENABLE_ICACHE),
        .ICACHE_ENTRIES         (ICACHE_ENTRIES),
        .ICACHE_WAYS            (ICACHE_WAYS),
        .ICACHE_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
        .ICACHE_PREFETCH        (ICACHE_PREFETCH),
        .ENABLE_DCACHE          (ENABLE_DCACHE),
        .DCACHE_ENTRIES         (DCACHE_ENTRIES),
        .DCACHE_WAYS            (DCACHE_WAYS),
        .DCACHE_OUTSTANDING_DEPTH(DCACHE_OUTSTANDING_DEPTH)
    ) u_axi_interconnect (
        .clk  (clk),
        .rst_n(rst_n),

        // M0_AXI_* 连接 IFU 取指端，只有 AR/R 两个读通道参与该接口
        .M0_AXI_ARADDR (M0_AXI_ARADDR),
        .M0_AXI_ARPROT (M0_AXI_ARPROT),
        .M0_AXI_ARVALID(M0_AXI_ARVALID),
        .M0_AXI_ARREADY(M0_AXI_ARREADY),
        .M0_AXI_RDATA  (M0_AXI_RDATA),
        .M0_AXI_RRESP  (M0_AXI_RRESP),
        .M0_AXI_RVALID (M0_AXI_RVALID),
        .M0_AXI_RREADY (M0_AXI_RREADY),

        // M1_AXI_* 连接 EXU 数据端，包含独立的 AW、W、B、AR 和 R 通道
        .M1_AXI_AWADDR (M1_AXI_AWADDR),
        .M1_AXI_AWPROT (M1_AXI_AWPROT),
        .M1_AXI_AWVALID(M1_AXI_AWVALID),
        .M1_AXI_AWREADY(M1_AXI_AWREADY),
        .M1_AXI_WDATA  (M1_AXI_WDATA),
        .M1_AXI_WSTRB  (M1_AXI_WSTRB),
        .M1_AXI_WVALID (M1_AXI_WVALID),
        .M1_AXI_WREADY (M1_AXI_WREADY),
        .M1_AXI_BRESP  (M1_AXI_BRESP),
        .M1_AXI_BVALID (M1_AXI_BVALID),
        .M1_AXI_BREADY (M1_AXI_BREADY),
        .M1_AXI_ARADDR (M1_AXI_ARADDR),
        .M1_AXI_ARPROT (M1_AXI_ARPROT),
        .M1_AXI_ARVALID(M1_AXI_ARVALID),
        .M1_AXI_ARREADY(M1_AXI_ARREADY),
        .M1_AXI_RDATA  (M1_AXI_RDATA),
        .M1_AXI_RRESP  (M1_AXI_RRESP),
        .M1_AXI_RVALID (M1_AXI_RVALID),
        .M1_AXI_RREADY (M1_AXI_RREADY),

        // IMEM_AXI_* 连接指令存储器控制器，并附带原始读数据和 FIFO 队首数据供互连减少选择级数
        .IMEM_AXI_AWADDR (IMEM_AXI_AWADDR),
        .IMEM_AXI_AWPROT (IMEM_AXI_AWPROT),
        .IMEM_AXI_AWVALID(IMEM_AXI_AWVALID),
        .IMEM_AXI_AWREADY(IMEM_AXI_AWREADY),
        .IMEM_AXI_WDATA  (IMEM_AXI_WDATA),
        .IMEM_AXI_WSTRB  (IMEM_AXI_WSTRB),
        .IMEM_AXI_WVALID (IMEM_AXI_WVALID),
        .IMEM_AXI_WREADY (IMEM_AXI_WREADY),
        .IMEM_AXI_BRESP  (IMEM_AXI_BRESP),
        .IMEM_AXI_BVALID (IMEM_AXI_BVALID),
        .IMEM_AXI_BREADY (IMEM_AXI_BREADY),
        .IMEM_AXI_ARADDR (IMEM_AXI_ARADDR),
        .IMEM_AXI_ARPROT (IMEM_AXI_ARPROT),
        .IMEM_AXI_ARVALID(IMEM_AXI_ARVALID),
        .IMEM_AXI_ARREADY(IMEM_AXI_ARREADY),
        .IMEM_AXI_RDATA  (IMEM_AXI_RDATA),
        .IMEM_AXI_RRESP  (IMEM_AXI_RRESP),
        .IMEM_AXI_RVALID (IMEM_AXI_RVALID),
        .IMEM_AXI_RREADY (IMEM_AXI_RREADY),
        .IMEM_AXI_RDATA_RAW          (IMEM_AXI_RDATA_RAW),
        .IMEM_AXI_RDATA_FIFO_HEAD    (IMEM_AXI_RDATA_FIFO_HEAD),
        .IMEM_AXI_RDATA_FIFO_NONEMPTY(IMEM_AXI_RDATA_FIFO_NONEMPTY),

        // DMEM_AXI_* 连接数据存储器控制器，并保留原始读数据和 FIFO 队首数据以维持端口完整连接
        .DMEM_AXI_AWADDR (DMEM_AXI_AWADDR),
        .DMEM_AXI_AWPROT (DMEM_AXI_AWPROT),
        .DMEM_AXI_AWVALID(DMEM_AXI_AWVALID),
        .DMEM_AXI_AWREADY(DMEM_AXI_AWREADY),
        .DMEM_AXI_WDATA  (DMEM_AXI_WDATA),
        .DMEM_AXI_WSTRB  (DMEM_AXI_WSTRB),
        .DMEM_AXI_WVALID (DMEM_AXI_WVALID),
        .DMEM_AXI_WREADY (DMEM_AXI_WREADY),
        .DMEM_AXI_BRESP  (DMEM_AXI_BRESP),
        .DMEM_AXI_BVALID (DMEM_AXI_BVALID),
        .DMEM_AXI_BREADY (DMEM_AXI_BREADY),
        .DMEM_AXI_ARADDR (DMEM_AXI_ARADDR),
        .DMEM_AXI_ARPROT (DMEM_AXI_ARPROT),
        .DMEM_AXI_ARVALID(DMEM_AXI_ARVALID),
        .DMEM_AXI_ARREADY(DMEM_AXI_ARREADY),
        .DMEM_AXI_RDATA  (DMEM_AXI_RDATA),
        .DMEM_AXI_RRESP  (DMEM_AXI_RRESP),
        .DMEM_AXI_RVALID (DMEM_AXI_RVALID),
        .DMEM_AXI_RREADY (DMEM_AXI_RREADY),

        // OM0_AXI_* 连接 AXI2APB 桥，承载软件对 APB 外设窗口的读写访问
        .OM0_AXI_ACLK   (S_AXI_ACLK),
        .OM0_AXI_ARESETN(S_AXI_ARESETN),
        .OM0_AXI_AWADDR (S_AXI_AWADDR),
        .OM0_AXI_AWPROT (S_AXI_AWPROT),
        .OM0_AXI_AWVALID(S_AXI_AWVALID),
        .OM0_AXI_AWREADY(S_AXI_AWREADY),
        .OM0_AXI_WDATA  (S_AXI_WDATA),
        .OM0_AXI_WSTRB  (S_AXI_WSTRB),
        .OM0_AXI_WVALID (S_AXI_WVALID),
        .OM0_AXI_WREADY (S_AXI_WREADY),
        .OM0_AXI_BRESP  (S_AXI_BRESP),
        .OM0_AXI_BVALID (S_AXI_BVALID),
        .OM0_AXI_BREADY (S_AXI_BREADY),
        .OM0_AXI_ARADDR (S_AXI_ARADDR),
        .OM0_AXI_ARPROT (S_AXI_ARPROT),
        .OM0_AXI_ARVALID(S_AXI_ARVALID),
        .OM0_AXI_ARREADY(S_AXI_ARREADY),
        .OM0_AXI_RDATA  (S_AXI_RDATA),
        .OM0_AXI_RRESP  (S_AXI_RRESP),
        .OM0_AXI_RVALID (S_AXI_RVALID),
        .OM0_AXI_RREADY (S_AXI_RREADY),

        // OM1_AXI_* 连接 CLINT，从而允许软件读写本地中断和定时器寄存器
        .OM1_AXI_ACLK   (OM1_AXI_ACLK),
        .OM1_AXI_ARESETN(OM1_AXI_ARESETN),
        .OM1_AXI_AWADDR (OM1_AXI_AWADDR),
        .OM1_AXI_AWPROT (OM1_AXI_AWPROT),
        .OM1_AXI_AWVALID(OM1_AXI_AWVALID),
        .OM1_AXI_AWREADY(OM1_AXI_AWREADY),
        .OM1_AXI_WDATA  (OM1_AXI_WDATA),
        .OM1_AXI_WSTRB  (OM1_AXI_WSTRB),
        .OM1_AXI_WVALID (OM1_AXI_WVALID),
        .OM1_AXI_WREADY (OM1_AXI_WREADY),
        .OM1_AXI_BRESP  (OM1_AXI_BRESP),
        .OM1_AXI_BVALID (OM1_AXI_BVALID),
        .OM1_AXI_BREADY (OM1_AXI_BREADY),
        .OM1_AXI_ARADDR (OM1_AXI_ARADDR),
        .OM1_AXI_ARPROT (OM1_AXI_ARPROT),
        .OM1_AXI_ARVALID(OM1_AXI_ARVALID),
        .OM1_AXI_ARREADY(OM1_AXI_ARREADY),
        .OM1_AXI_RDATA  (OM1_AXI_RDATA),
        .OM1_AXI_RRESP  (OM1_AXI_RRESP),
        .OM1_AXI_RVALID (OM1_AXI_RVALID),
        .OM1_AXI_RREADY (OM1_AXI_RREADY),

        // OM2_AXI_* 连接 PLIC，从而允许软件读写外部中断控制寄存器
        .OM2_AXI_ACLK   (OM2_AXI_ACLK),
        .OM2_AXI_ARESETN(OM2_AXI_ARESETN),
        .OM2_AXI_AWADDR (OM2_AXI_AWADDR),
        .OM2_AXI_AWPROT (OM2_AXI_AWPROT),
        .OM2_AXI_AWVALID(OM2_AXI_AWVALID),
        .OM2_AXI_AWREADY(OM2_AXI_AWREADY),
        .OM2_AXI_WDATA  (OM2_AXI_WDATA),
        .OM2_AXI_WSTRB  (OM2_AXI_WSTRB),
        .OM2_AXI_WVALID (OM2_AXI_WVALID),
        .OM2_AXI_WREADY (OM2_AXI_WREADY),
        .OM2_AXI_BRESP  (OM2_AXI_BRESP),
        .OM2_AXI_BVALID (OM2_AXI_BVALID),
        .OM2_AXI_BREADY (OM2_AXI_BREADY),
        .OM2_AXI_ARADDR (OM2_AXI_ARADDR),
        .OM2_AXI_ARPROT (OM2_AXI_ARPROT),
        .OM2_AXI_ARVALID(OM2_AXI_ARVALID),
        .OM2_AXI_ARREADY(OM2_AXI_ARREADY),
        .OM2_AXI_RDATA  (OM2_AXI_RDATA),
        .OM2_AXI_RRESP  (OM2_AXI_RRESP),
        .OM2_AXI_RVALID (OM2_AXI_RVALID),
        .OM2_AXI_RREADY (OM2_AXI_RREADY),

    // 此片上系统变体没有调试模块 AXI-Lite 从端，所有调试从端到主端的输入都绑定为确定且不接收的值
    // 互连地址译码不能留下 Z 或 X，也不能接收指向无法返回响应的调试窗口 AR 请求
        .DM_AXI_AWADDR (),
        .DM_AXI_AWPROT (),
        .DM_AXI_AWVALID(),
        .DM_AXI_AWREADY(1'b0),
        .DM_AXI_WDATA  (),
        .DM_AXI_WSTRB  (),
        .DM_AXI_WVALID (),
        .DM_AXI_WREADY (1'b0),
        .DM_AXI_BRESP  (2'b00),
        .DM_AXI_BVALID (1'b0),
        .DM_AXI_BREADY (),
        .DM_AXI_ARADDR (),
        .DM_AXI_ARPROT (),
        .DM_AXI_ARVALID(),
        .DM_AXI_ARREADY(1'b0),
        .DM_AXI_RDATA  ('0),
        .DM_AXI_RRESP  (2'b00),
        .DM_AXI_RVALID (1'b0),
        .DM_AXI_RREADY ()
    );

    // u_imem 提供指令存储器；REGISTER_RDATA 固定关闭以维持既有取指读延迟
    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH        (`ITCM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .INIT_MEM          (INIT_ITCM),
        .INIT_FILE         (ITCM_INIT_FILE),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`ITCM_ADDR_WIDTH),
        .REGISTER_RDATA    (1'b0)
    ) u_imem (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR (IMEM_AXI_AWADDR[`ITCM_ADDR_WIDTH-1:0]),
        .S_AXI_AWPROT (IMEM_AXI_AWPROT),
        .S_AXI_AWVALID(IMEM_AXI_AWVALID),
        .S_AXI_AWREADY(IMEM_AXI_AWREADY),
        .S_AXI_WDATA  (IMEM_AXI_WDATA),
        .S_AXI_WSTRB  (IMEM_AXI_WSTRB),
        .S_AXI_WVALID (IMEM_AXI_WVALID),
        .S_AXI_WREADY (IMEM_AXI_WREADY),
        .S_AXI_BRESP  (IMEM_AXI_BRESP),
        .S_AXI_BVALID (IMEM_AXI_BVALID),
        .S_AXI_BREADY (IMEM_AXI_BREADY),
        .S_AXI_ARADDR (IMEM_AXI_ARADDR[`ITCM_ADDR_WIDTH-1:0]),
        .S_AXI_ARPROT (IMEM_AXI_ARPROT),
        .S_AXI_ARVALID(IMEM_AXI_ARVALID),
        .S_AXI_ARREADY(IMEM_AXI_ARREADY),
        .S_AXI_RDATA  (IMEM_AXI_RDATA),
        .S_AXI_RRESP  (IMEM_AXI_RRESP),
        .S_AXI_RVALID (IMEM_AXI_RVALID),
        .S_AXI_RREADY (IMEM_AXI_RREADY),
        .S_AXI_RDATA_RAW          (IMEM_AXI_RDATA_RAW),
        .S_AXI_RDATA_FIFO_HEAD    (IMEM_AXI_RDATA_FIFO_HEAD),
        .S_AXI_RDATA_FIFO_NONEMPTY(IMEM_AXI_RDATA_FIFO_NONEMPTY)
    );

    // u_dmem 提供数据存储器；其伪双端口 RAM 允许独立读写地址同时工作
    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH        (`DTCM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .INIT_MEM          (INIT_DTCM),
        .INIT_FILE         (DTCM_INIT_FILE),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`DTCM_ADDR_WIDTH)
    ) u_dmem (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR (DMEM_AXI_AWADDR[`DTCM_ADDR_WIDTH-1:0]),
        .S_AXI_AWPROT (DMEM_AXI_AWPROT),
        .S_AXI_AWVALID(DMEM_AXI_AWVALID),
        .S_AXI_AWREADY(DMEM_AXI_AWREADY),
        .S_AXI_WDATA  (DMEM_AXI_WDATA),
        .S_AXI_WSTRB  (DMEM_AXI_WSTRB),
        .S_AXI_WVALID (DMEM_AXI_WVALID),
        .S_AXI_WREADY (DMEM_AXI_WREADY),
        .S_AXI_BRESP  (DMEM_AXI_BRESP),
        .S_AXI_BVALID (DMEM_AXI_BVALID),
        .S_AXI_BREADY (DMEM_AXI_BREADY),
        .S_AXI_ARADDR (DMEM_AXI_ARADDR[`DTCM_ADDR_WIDTH-1:0]),
        .S_AXI_ARPROT (DMEM_AXI_ARPROT),
        .S_AXI_ARVALID(DMEM_AXI_ARVALID),
        .S_AXI_ARREADY(DMEM_AXI_ARREADY),
        .S_AXI_RDATA  (DMEM_AXI_RDATA),
        .S_AXI_RRESP  (DMEM_AXI_RRESP),
        .S_AXI_RVALID (DMEM_AXI_RVALID),
        .S_AXI_RREADY (DMEM_AXI_RREADY),
        .S_AXI_RDATA_RAW          (DMEM_AXI_RDATA_RAW),
        .S_AXI_RDATA_FIFO_HEAD    (DMEM_AXI_RDATA_FIFO_HEAD),
        .S_AXI_RDATA_FIFO_NONEMPTY(DMEM_AXI_RDATA_FIFO_NONEMPTY)
    );

endmodule
