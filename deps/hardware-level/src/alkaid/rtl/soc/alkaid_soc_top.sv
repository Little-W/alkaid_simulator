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
    parameter int HART_COUNT             = `HART_COUNT,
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
    parameter bit ENABLE_ICACHE          = `ENABLE_ICACHE,
    parameter int ICACHE_ENTRIES         = `ICACHE_ENTRIES,
    parameter int ICACHE_WAYS            = `ICACHE_WAYS,
    parameter int ICACHE_OUTSTANDING_DEPTH = `ICACHE_OUTSTANDING_DEPTH,
    parameter bit ICACHE_PREFETCH         = `ICACHE_PREFETCH,
    // Dual-hart instruction requests must not serialize on every hit.  Each
    // hart therefore owns a read-only cache before the shared miss arbiter;
    // only refill traffic consumes the single IMEM AXI port.
    parameter bit ENABLE_DUAL_PRIVATE_ICACHE = 1'b1,
    parameter int DUAL_PRIVATE_ICACHE_ENTRIES = 2048,
    parameter int DUAL_PRIVATE_ICACHE_WAYS = 2,
    parameter int DUAL_PRIVATE_ICACHE_OUTSTANDING_DEPTH = 4,
    // The LSU hot cache is instantiated inside each core and is the default
    // private L1 D-cache.  This optional outer write-through cache remains
    // available for experiments, but is not shared and is disabled by default.
    parameter bit ENABLE_DUAL_PRIVATE_DCACHE = 1'b0,
    parameter int DUAL_PRIVATE_DCACHE_ENTRIES = 1024,
    parameter int DUAL_PRIVATE_DCACHE_WAYS = 2,
    // The current LSU consumes load responses in issue order without IDs.
    // Keep each private L1 D-cache single-outstanding at its core-facing
    // boundary; the coherency manager/downstream AXI fabric still support
    // multiple independent transactions from the two harts.
    parameter int DUAL_PRIVATE_DCACHE_OUTSTANDING_DEPTH = 1,
    parameter bit ENABLE_DCACHE          = `ENABLE_DCACHE,
    parameter int DCACHE_ENTRIES         = `DCACHE_ENTRIES,
    parameter int DCACHE_WAYS            = `DCACHE_WAYS,
    parameter int DCACHE_OUTSTANDING_DEPTH = `DCACHE_OUTSTANDING_DEPTH,
    parameter bit INIT_ITCM              = `INIT_ITCM,
    parameter string ITCM_INIT_FILE      = `ITCM_INIT_FILE,
    parameter bit INIT_DTCM              = `INIT_DTCM,
    parameter string DTCM_INIT_FILE      = `DTCM_INIT_FILE,
    parameter bit DTCM_REGISTER_RDATA    = `DTCM_REGISTER_RDATA,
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

    // S_AXI_* 连接 AXI2APB 桥，是互连访问 APB 外设窗口时使用的 AXI4-Full 从端接口
    wire [`BUS_ID_WIDTH-1:0] S_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] S_AXI_AWADDR;
    wire [7:0] S_AXI_AWLEN;
    wire [2:0] S_AXI_AWSIZE;
    wire [1:0] S_AXI_AWBURST;
    wire S_AXI_AWLOCK;
    wire [3:0] S_AXI_AWCACHE;
    wire [                    2:0] S_AXI_AWPROT;
    wire [3:0] S_AXI_AWQOS;
    wire                           S_AXI_AWVALID;
    wire                           S_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] S_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] S_AXI_WSTRB;
    wire S_AXI_WLAST;
    wire                           S_AXI_WVALID;
    wire                           S_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] S_AXI_BID;
    wire [                    1:0] S_AXI_BRESP;
    wire                           S_AXI_BVALID;
    wire                           S_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] S_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] S_AXI_ARADDR;
    wire [7:0] S_AXI_ARLEN;
    wire [2:0] S_AXI_ARSIZE;
    wire [1:0] S_AXI_ARBURST;
    wire S_AXI_ARLOCK;
    wire [3:0] S_AXI_ARCACHE;
    wire [                    2:0] S_AXI_ARPROT;
    wire [3:0] S_AXI_ARQOS;
    wire                           S_AXI_ARVALID;
    wire                           S_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] S_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] S_AXI_RDATA;
    wire [                    1:0] S_AXI_RRESP;
    wire S_AXI_RLAST;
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

    // M0_AXI_* services IFU fetches and M1_AXI_* serves EXU data accesses.
    // Both are native AXI4-Full channels.
    wire [`BUS_ID_WIDTH-1:0] M0_AXI_ARID;
    wire [`INST_ADDR_WIDTH-1:0] M0_AXI_ARADDR;
    wire [7:0] M0_AXI_ARLEN;
    wire [2:0] M0_AXI_ARSIZE;
    wire [1:0] M0_AXI_ARBURST;
    wire M0_AXI_ARLOCK;
    wire [3:0] M0_AXI_ARCACHE;
    wire [                 2:0] M0_AXI_ARPROT;
    wire [3:0] M0_AXI_ARQOS;
    wire                        M0_AXI_ARVALID;
    wire                        M0_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] M0_AXI_RID;
    wire [`BUS_DATA_WIDTH-1:0]  M0_AXI_RDATA;
    wire [                 1:0] M0_AXI_RRESP;
    wire                        M0_AXI_RLAST;
    wire                        M0_AXI_RVALID;
    wire                        M0_AXI_RREADY;

    wire [`BUS_ID_WIDTH-1:0] M1_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] M1_AXI_AWADDR;
    wire [7:0] M1_AXI_AWLEN;
    wire [2:0] M1_AXI_AWSIZE;
    wire [1:0] M1_AXI_AWBURST;
    wire M1_AXI_AWLOCK;
    wire [3:0] M1_AXI_AWCACHE;
    wire [                 2:0] M1_AXI_AWPROT;
    wire [3:0] M1_AXI_AWQOS;
    wire                        M1_AXI_AWVALID;
    wire                        M1_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] M1_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB;
    wire                        M1_AXI_WLAST;
    wire                        M1_AXI_WVALID;
    wire                        M1_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] M1_AXI_BID;
    wire [                 1:0] M1_AXI_BRESP;
    wire                        M1_AXI_BVALID;
    wire                        M1_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] M1_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] M1_AXI_ARADDR;
    wire [7:0] M1_AXI_ARLEN;
    wire [2:0] M1_AXI_ARSIZE;
    wire [1:0] M1_AXI_ARBURST;
    wire M1_AXI_ARLOCK;
    wire [3:0] M1_AXI_ARCACHE;
    wire [                 2:0] M1_AXI_ARPROT;
    wire [3:0] M1_AXI_ARQOS;
    wire                        M1_AXI_ARVALID;
    wire                        M1_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] M1_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] M1_AXI_RDATA;
    wire [                 1:0] M1_AXI_RRESP;
    wire                        M1_AXI_RLAST;
    wire                        M1_AXI_RVALID;
    wire                        M1_AXI_RREADY;

    // Core0 keeps the historical u_core hierarchy while its bus is separated
    // from the fabric-facing M0/M1 signals.  HART_COUNT=1 reduces the bridge
    // below to continuous assignments; HART_COUNT=2 inserts the arbiters.
    wire [`BUS_ID_WIDTH-1:0] C0_I_AXI_ARID;
    wire [`INST_ADDR_WIDTH-1:0] C0_I_AXI_ARADDR;
    wire [7:0] C0_I_AXI_ARLEN;
    wire [2:0] C0_I_AXI_ARSIZE;
    wire [1:0] C0_I_AXI_ARBURST;
    wire C0_I_AXI_ARLOCK;
    wire [3:0] C0_I_AXI_ARCACHE;
    wire [2:0] C0_I_AXI_ARPROT;
    wire [3:0] C0_I_AXI_ARQOS;
    wire C0_I_AXI_ARVALID;
    wire C0_I_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] C0_I_AXI_RID;
    wire [`BUS_DATA_WIDTH-1:0] C0_I_AXI_RDATA;
    wire [1:0] C0_I_AXI_RRESP;
    wire C0_I_AXI_RLAST;
    wire C0_I_AXI_RVALID;
    wire C0_I_AXI_RREADY;

    wire [`BUS_ID_WIDTH-1:0] C0_D_AXI_AWID;
    wire [`BUS_ADDR_WIDTH-1:0] C0_D_AXI_AWADDR;
    wire [7:0] C0_D_AXI_AWLEN;
    wire [2:0] C0_D_AXI_AWSIZE;
    wire [1:0] C0_D_AXI_AWBURST;
    wire C0_D_AXI_AWLOCK;
    wire [`AMO_OP_WIDTH-1:0] C0_D_AXI_AWATOP;
    wire [3:0] C0_D_AXI_AWCACHE;
    wire [2:0] C0_D_AXI_AWPROT;
    wire [3:0] C0_D_AXI_AWQOS;
    wire C0_D_AXI_AWVALID;
    wire C0_D_AXI_AWREADY;
    wire [`BUS_DATA_WIDTH-1:0] C0_D_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] C0_D_AXI_WSTRB;
    wire C0_D_AXI_WLAST;
    wire C0_D_AXI_WVALID;
    wire C0_D_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] C0_D_AXI_BID;
    wire [1:0] C0_D_AXI_BRESP;
    wire C0_D_AXI_BVALID;
    wire C0_D_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] C0_D_AXI_ARID;
    wire [`BUS_ADDR_WIDTH-1:0] C0_D_AXI_ARADDR;
    wire [7:0] C0_D_AXI_ARLEN;
    wire [2:0] C0_D_AXI_ARSIZE;
    wire [1:0] C0_D_AXI_ARBURST;
    wire C0_D_AXI_ARLOCK;
    wire [`AMO_OP_WIDTH-1:0] C0_D_AXI_ARATOP;
    wire [3:0] C0_D_AXI_ARCACHE;
    wire [2:0] C0_D_AXI_ARPROT;
    wire [3:0] C0_D_AXI_ARQOS;
    wire C0_D_AXI_ARVALID;
    wire C0_D_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] C0_D_AXI_RID;
    wire [`BUS_DATA_WIDTH-1:0] C0_D_AXI_RDATA;
    wire [1:0] C0_D_AXI_RRESP;
    wire C0_D_AXI_RLAST;
    wire C0_D_AXI_RVALID;
    wire C0_D_AXI_RREADY;
    wire core0_lsu_snoop_valid;
    wire [`BUS_ADDR_WIDTH-1:0] core0_lsu_snoop_addr;
    wire core1_lsu_snoop_valid;
    wire [`BUS_ADDR_WIDTH-1:0] core1_lsu_snoop_addr;

    // IMEM 和 DMEM 均为原生 AXI4-Full RAM 从端。
    wire [`BUS_ID_WIDTH-1:0] IMEM_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] IMEM_AXI_AWADDR;
    wire [7:0] IMEM_AXI_AWLEN;
    wire [2:0] IMEM_AXI_AWSIZE;
    wire [1:0] IMEM_AXI_AWBURST;
    wire IMEM_AXI_AWLOCK;
    wire [3:0] IMEM_AXI_AWCACHE;
    wire [                 2:0] IMEM_AXI_AWPROT;
    wire [3:0] IMEM_AXI_AWQOS;
    wire                        IMEM_AXI_AWVALID;
    wire                        IMEM_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB;
    wire IMEM_AXI_WLAST;
    wire                        IMEM_AXI_WVALID;
    wire                        IMEM_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] IMEM_AXI_BID;
    wire [                 1:0] IMEM_AXI_BRESP;
    wire                        IMEM_AXI_BVALID;
    wire                        IMEM_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] IMEM_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] IMEM_AXI_ARADDR;
    wire [7:0] IMEM_AXI_ARLEN;
    wire [2:0] IMEM_AXI_ARSIZE;
    wire [1:0] IMEM_AXI_ARBURST;
    wire IMEM_AXI_ARLOCK;
    wire [3:0] IMEM_AXI_ARCACHE;
    wire [                 2:0] IMEM_AXI_ARPROT;
    wire [3:0] IMEM_AXI_ARQOS;
    wire                        IMEM_AXI_ARVALID;
    wire                        IMEM_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] IMEM_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA;
    wire [                 1:0] IMEM_AXI_RRESP;
    wire IMEM_AXI_RLAST;
    wire                        IMEM_AXI_RVALID;
    wire                        IMEM_AXI_RREADY;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA_RAW;
    wire [    `BUS_DATA_WIDTH-1:0] IMEM_AXI_RDATA_FIFO_HEAD;
    wire                        IMEM_AXI_RDATA_FIFO_NONEMPTY;

    wire [`BUS_ID_WIDTH-1:0] DMEM_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] DMEM_AXI_AWADDR;
    wire [7:0] DMEM_AXI_AWLEN;
    wire [2:0] DMEM_AXI_AWSIZE;
    wire [1:0] DMEM_AXI_AWBURST;
    wire DMEM_AXI_AWLOCK;
    wire [3:0] DMEM_AXI_AWCACHE;
    wire [                 2:0] DMEM_AXI_AWPROT;
    wire [3:0] DMEM_AXI_AWQOS;
    wire                        DMEM_AXI_AWVALID;
    wire                        DMEM_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB;
    wire DMEM_AXI_WLAST;
    wire                        DMEM_AXI_WVALID;
    wire                        DMEM_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] DMEM_AXI_BID;
    wire [                 1:0] DMEM_AXI_BRESP;
    wire                        DMEM_AXI_BVALID;
    wire                        DMEM_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] DMEM_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] DMEM_AXI_ARADDR;
    wire [7:0] DMEM_AXI_ARLEN;
    wire [2:0] DMEM_AXI_ARSIZE;
    wire [1:0] DMEM_AXI_ARBURST;
    wire DMEM_AXI_ARLOCK;
    wire [3:0] DMEM_AXI_ARCACHE;
    wire [                 2:0] DMEM_AXI_ARPROT;
    wire [3:0] DMEM_AXI_ARQOS;
    wire                        DMEM_AXI_ARVALID;
    wire                        DMEM_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] DMEM_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA;
    wire [                 1:0] DMEM_AXI_RRESP;
    wire DMEM_AXI_RLAST;
    wire                        DMEM_AXI_RVALID;
    wire                        DMEM_AXI_RREADY;
    // 两个存储端口都完整连接 RAM 控制器的读数据辅助输出
    // LSU 当前不使用数据侧副本，但省略具名连接会使 IP 包装器报告 RTL 告警
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA_RAW;
    wire [    `BUS_DATA_WIDTH-1:0] DMEM_AXI_RDATA_FIFO_HEAD;
    wire                        DMEM_AXI_RDATA_FIFO_NONEMPTY;

    // OM1_AXI_* 连接 CLINT 的 AXI4-Full 从端。
    wire                           OM1_AXI_ACLK;
    wire                           OM1_AXI_ARESETN;
    wire [`BUS_ID_WIDTH-1:0] OM1_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_AWADDR;
    wire [7:0] OM1_AXI_AWLEN;
    wire [2:0] OM1_AXI_AWSIZE;
    wire [1:0] OM1_AXI_AWBURST;
    wire OM1_AXI_AWLOCK;
    wire [3:0] OM1_AXI_AWCACHE;
    wire [                    2:0] OM1_AXI_AWPROT;
    wire [3:0] OM1_AXI_AWQOS;
    wire                           OM1_AXI_AWVALID;
    wire                           OM1_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM1_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] OM1_AXI_WSTRB;
    wire OM1_AXI_WLAST;
    wire                           OM1_AXI_WVALID;
    wire                           OM1_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] OM1_AXI_BID;
    wire [                    1:0] OM1_AXI_BRESP;
    wire                           OM1_AXI_BVALID;
    wire                           OM1_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] OM1_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_ARADDR;
    wire [7:0] OM1_AXI_ARLEN;
    wire [2:0] OM1_AXI_ARSIZE;
    wire [1:0] OM1_AXI_ARBURST;
    wire OM1_AXI_ARLOCK;
    wire [3:0] OM1_AXI_ARCACHE;
    wire [                    2:0] OM1_AXI_ARPROT;
    wire [3:0] OM1_AXI_ARQOS;
    wire                           OM1_AXI_ARVALID;
    wire                           OM1_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] OM1_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] OM1_AXI_RDATA;
    wire [                    1:0] OM1_AXI_RRESP;
    wire OM1_AXI_RLAST;
    wire                           OM1_AXI_RVALID;
    wire                           OM1_AXI_RREADY;

    // OM2_AXI_* 连接 PLIC 的 AXI4-Full 从端。
    wire                           OM2_AXI_ACLK;
    wire                           OM2_AXI_ARESETN;
    wire [`BUS_ID_WIDTH-1:0] OM2_AXI_AWID;
    wire [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_AWADDR;
    wire [7:0] OM2_AXI_AWLEN;
    wire [2:0] OM2_AXI_AWSIZE;
    wire [1:0] OM2_AXI_AWBURST;
    wire OM2_AXI_AWLOCK;
    wire [3:0] OM2_AXI_AWCACHE;
    wire [                    2:0] OM2_AXI_AWPROT;
    wire [3:0] OM2_AXI_AWQOS;
    wire                           OM2_AXI_AWVALID;
    wire                           OM2_AXI_AWREADY;
    wire [    `BUS_DATA_WIDTH-1:0] OM2_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] OM2_AXI_WSTRB;
    wire OM2_AXI_WLAST;
    wire                           OM2_AXI_WVALID;
    wire                           OM2_AXI_WREADY;
    wire [`BUS_ID_WIDTH-1:0] OM2_AXI_BID;
    wire [                    1:0] OM2_AXI_BRESP;
    wire                           OM2_AXI_BVALID;
    wire                           OM2_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] OM2_AXI_ARID;
    wire [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_ARADDR;
    wire [7:0] OM2_AXI_ARLEN;
    wire [2:0] OM2_AXI_ARSIZE;
    wire [1:0] OM2_AXI_ARBURST;
    wire OM2_AXI_ARLOCK;
    wire [3:0] OM2_AXI_ARCACHE;
    wire [                    2:0] OM2_AXI_ARPROT;
    wire [3:0] OM2_AXI_ARQOS;
    wire                           OM2_AXI_ARVALID;
    wire                           OM2_AXI_ARREADY;
    wire [`BUS_ID_WIDTH-1:0] OM2_AXI_RID;
    wire [    `BUS_DATA_WIDTH-1:0] OM2_AXI_RDATA;
    wire [                    1:0] OM2_AXI_RRESP;
    wire OM2_AXI_RLAST;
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
    wire                        clint_bjp_req_o;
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
    wire [HART_COUNT-1:0]       clint_timer_irq;
    wire [HART_COUNT-1:0]       clint_soft_irq;

    // 默认短流水配置启用 USE_LEGACY_BPU，因为把循环分支全部延后到 EXU 判定会降低指令吞吐
    // 浅流水的跳转地址修正开销不足以抵消该损失，性能配置通过 ENABLE_BPU_ENHANCED 显式选择增强预测器
    localparam bit USE_LEGACY_BPU =
        (ENABLE_LSU_HOT_CACHE || !ENABLE_BPU_ENHANCED);
    // 只有 DTCM 直接返回且 M1 未插入乒乓级时，AR 握手到 R 响应的时间固定为一拍
    // 读数据寄存器、DCache 或任意 M1 乒乓级都会改变响应时间，因此必须关闭提前完成
    localparam bit USE_DTCM_LOAD_LOOKAHEAD =
        (HART_COUNT == 1) && !ENABLE_DCACHE && !DTCM_REGISTER_RDATA &&
        (M1_AXI_PINGPONG_STAGES == 0);
    // 处理器核仅连接标准 M0/M1 AXI-Lite 端口，外部性能功能不会侵入核心接口
    core_top #(
        .HART_ID               (0),
        .PIPELINE_STAGES       (PIPELINE_STAGES),
        .ENABLE_RV64           (ENABLE_RV64),
        .ENABLE_ZBA            (ENABLE_ZBA),
        .ENABLE_ZBB            (ENABLE_ZBB),
        .ENABLE_ZBS            (ENABLE_ZBS),
        .ENABLE_ZBC            (ENABLE_ZBC),
        .ENABLE_C              (ENABLE_C),
        .ENABLE_A              (ENABLE_A),
        .EXTERNAL_EXCLUSIVE_MONITOR(HART_COUNT > 1),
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
        .lsu_snoop_invalidate_valid_i(core0_lsu_snoop_valid),
        .lsu_snoop_invalidate_addr_i(core0_lsu_snoop_addr),
        .clint_int_addr_i      (clint_int_addr_i),
        .clint_int_jump_i      (clint_int_jump_i),
        .clint_int_assert_i    (clint_int_assert_i),
        .clint_inst_addr_o     (clint_inst_addr_o),
        .clint_inst_data_o     (clint_inst_data_o),
        .clint_inst_valid_o    (clint_inst_valid_o),
        .clint_inst_len_2_o    (clint_inst_len_2_o),
        .clint_jump_flag_o     (clint_jump_flag_o),
        .clint_jump_addr_o     (clint_jump_addr_o),
        .clint_bjp_req_o       (clint_bjp_req_o),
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

        // M0_AXI_* carries native AXI4-Full instruction reads.
        .M0_AXI_ARID   (C0_I_AXI_ARID),
        .M0_AXI_ARADDR (C0_I_AXI_ARADDR),
        .M0_AXI_ARLEN  (C0_I_AXI_ARLEN),
        .M0_AXI_ARSIZE (C0_I_AXI_ARSIZE),
        .M0_AXI_ARBURST(C0_I_AXI_ARBURST),
        .M0_AXI_ARLOCK (C0_I_AXI_ARLOCK),
        .M0_AXI_ARCACHE(C0_I_AXI_ARCACHE),
        .M0_AXI_ARPROT (C0_I_AXI_ARPROT),
        .M0_AXI_ARQOS  (C0_I_AXI_ARQOS),
        .M0_AXI_ARVALID(C0_I_AXI_ARVALID),
        .M0_AXI_ARREADY(C0_I_AXI_ARREADY),
        .M0_AXI_RID    (C0_I_AXI_RID),
        .M0_AXI_RDATA  (C0_I_AXI_RDATA),
        .M0_AXI_RRESP  (C0_I_AXI_RRESP),
        .M0_AXI_RLAST  (C0_I_AXI_RLAST),
        .M0_AXI_RVALID (C0_I_AXI_RVALID),
        .M0_AXI_RREADY (C0_I_AXI_RREADY),

        // M1_AXI_* carries native AXI4-Full data reads and writes.
        .M1_AXI_AWID   (C0_D_AXI_AWID),
        .M1_AXI_AWADDR (C0_D_AXI_AWADDR),
        .M1_AXI_AWLEN  (C0_D_AXI_AWLEN),
        .M1_AXI_AWSIZE (C0_D_AXI_AWSIZE),
        .M1_AXI_AWBURST(C0_D_AXI_AWBURST),
        .M1_AXI_AWLOCK (C0_D_AXI_AWLOCK),
        .M1_AXI_AWATOP (C0_D_AXI_AWATOP),
        .M1_AXI_AWCACHE(C0_D_AXI_AWCACHE),
        .M1_AXI_AWPROT (C0_D_AXI_AWPROT),
        .M1_AXI_AWQOS  (C0_D_AXI_AWQOS),
        .M1_AXI_AWVALID(C0_D_AXI_AWVALID),
        .M1_AXI_AWREADY(C0_D_AXI_AWREADY),
        .M1_AXI_WDATA  (C0_D_AXI_WDATA),
        .M1_AXI_WSTRB  (C0_D_AXI_WSTRB),
        .M1_AXI_WLAST  (C0_D_AXI_WLAST),
        .M1_AXI_WVALID (C0_D_AXI_WVALID),
        .M1_AXI_WREADY (C0_D_AXI_WREADY),
        .M1_AXI_BID    (C0_D_AXI_BID),
        .M1_AXI_BRESP  (C0_D_AXI_BRESP),
        .M1_AXI_BVALID (C0_D_AXI_BVALID),
        .M1_AXI_BREADY (C0_D_AXI_BREADY),
        .M1_AXI_ARID   (C0_D_AXI_ARID),
        .M1_AXI_ARADDR (C0_D_AXI_ARADDR),
        .M1_AXI_ARLEN  (C0_D_AXI_ARLEN),
        .M1_AXI_ARSIZE (C0_D_AXI_ARSIZE),
        .M1_AXI_ARBURST(C0_D_AXI_ARBURST),
        .M1_AXI_ARLOCK (C0_D_AXI_ARLOCK),
        .M1_AXI_ARATOP (C0_D_AXI_ARATOP),
        .M1_AXI_ARCACHE(C0_D_AXI_ARCACHE),
        .M1_AXI_ARPROT (C0_D_AXI_ARPROT),
        .M1_AXI_ARQOS  (C0_D_AXI_ARQOS),
        .M1_AXI_ARVALID(C0_D_AXI_ARVALID),
        .M1_AXI_ARREADY(C0_D_AXI_ARREADY),
        .M1_AXI_RID    (C0_D_AXI_RID),
        .M1_AXI_RDATA  (C0_D_AXI_RDATA),
        .M1_AXI_RRESP  (C0_D_AXI_RRESP),
        .M1_AXI_RLAST  (C0_D_AXI_RLAST),
        .M1_AXI_RVALID (C0_D_AXI_RVALID),
        .M1_AXI_RREADY (C0_D_AXI_RREADY)
    );

    generate
        if (HART_COUNT == 1) begin : gen_single_hart_fabric
            assign core0_lsu_snoop_valid = 1'b0;
            assign core0_lsu_snoop_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign core1_lsu_snoop_valid = 1'b0;
            assign core1_lsu_snoop_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign M0_AXI_ARID = C0_I_AXI_ARID;
            assign M0_AXI_ARADDR = C0_I_AXI_ARADDR;
            assign M0_AXI_ARLEN = C0_I_AXI_ARLEN;
            assign M0_AXI_ARSIZE = C0_I_AXI_ARSIZE;
            assign M0_AXI_ARBURST = C0_I_AXI_ARBURST;
            assign M0_AXI_ARLOCK = C0_I_AXI_ARLOCK;
            assign M0_AXI_ARCACHE = C0_I_AXI_ARCACHE;
            assign M0_AXI_ARPROT = C0_I_AXI_ARPROT;
            assign M0_AXI_ARQOS = C0_I_AXI_ARQOS;
            assign M0_AXI_ARVALID = C0_I_AXI_ARVALID;
            assign C0_I_AXI_ARREADY = M0_AXI_ARREADY;
            assign C0_I_AXI_RID = M0_AXI_RID;
            assign C0_I_AXI_RDATA = M0_AXI_RDATA;
            assign C0_I_AXI_RRESP = M0_AXI_RRESP;
            assign C0_I_AXI_RLAST = M0_AXI_RLAST;
            assign C0_I_AXI_RVALID = M0_AXI_RVALID;
            assign M0_AXI_RREADY = C0_I_AXI_RREADY;

            assign M1_AXI_AWID = C0_D_AXI_AWID;
            assign M1_AXI_AWADDR = C0_D_AXI_AWADDR;
            assign M1_AXI_AWLEN = C0_D_AXI_AWLEN;
            assign M1_AXI_AWSIZE = C0_D_AXI_AWSIZE;
            assign M1_AXI_AWBURST = C0_D_AXI_AWBURST;
            assign M1_AXI_AWLOCK = C0_D_AXI_AWLOCK;
            assign M1_AXI_AWCACHE = C0_D_AXI_AWCACHE;
            assign M1_AXI_AWPROT = C0_D_AXI_AWPROT;
            assign M1_AXI_AWQOS = C0_D_AXI_AWQOS;
            assign M1_AXI_AWVALID = C0_D_AXI_AWVALID;
            assign C0_D_AXI_AWREADY = M1_AXI_AWREADY;
            assign M1_AXI_WDATA = C0_D_AXI_WDATA;
            assign M1_AXI_WSTRB = C0_D_AXI_WSTRB;
            assign M1_AXI_WLAST = C0_D_AXI_WLAST;
            assign M1_AXI_WVALID = C0_D_AXI_WVALID;
            assign C0_D_AXI_WREADY = M1_AXI_WREADY;
            assign C0_D_AXI_BID = M1_AXI_BID;
            assign C0_D_AXI_BRESP = M1_AXI_BRESP;
            assign C0_D_AXI_BVALID = M1_AXI_BVALID;
            assign M1_AXI_BREADY = C0_D_AXI_BREADY;
            assign M1_AXI_ARID = C0_D_AXI_ARID;
            assign M1_AXI_ARADDR = C0_D_AXI_ARADDR;
            assign M1_AXI_ARLEN = C0_D_AXI_ARLEN;
            assign M1_AXI_ARSIZE = C0_D_AXI_ARSIZE;
            assign M1_AXI_ARBURST = C0_D_AXI_ARBURST;
            assign M1_AXI_ARLOCK = C0_D_AXI_ARLOCK;
            assign M1_AXI_ARCACHE = C0_D_AXI_ARCACHE;
            assign M1_AXI_ARPROT = C0_D_AXI_ARPROT;
            assign M1_AXI_ARQOS = C0_D_AXI_ARQOS;
            assign M1_AXI_ARVALID = C0_D_AXI_ARVALID;
            assign C0_D_AXI_ARREADY = M1_AXI_ARREADY;
            assign C0_D_AXI_RID = M1_AXI_RID;
            assign C0_D_AXI_RDATA = M1_AXI_RDATA;
            assign C0_D_AXI_RRESP = M1_AXI_RRESP;
            assign C0_D_AXI_RLAST = M1_AXI_RLAST;
            assign C0_D_AXI_RVALID = M1_AXI_RVALID;
            assign M1_AXI_RREADY = C0_D_AXI_RREADY;
        end else if (HART_COUNT == 2) begin : gen_dual_hart_fabric
            localparam logic [`BUS_ADDR_WIDTH-1:0] ITCM_BASE_ADDR_L =
                `ITCM_BASE_ADDR;

            wire [`BUS_ID_WIDTH-1:0] C1_I_AXI_ARID;
            wire [`BUS_ADDR_WIDTH-1:0] C1_I_AXI_ARADDR;
            wire [7:0] C1_I_AXI_ARLEN;
            wire [2:0] C1_I_AXI_ARSIZE;
            wire [1:0] C1_I_AXI_ARBURST;
            wire C1_I_AXI_ARLOCK;
            wire [3:0] C1_I_AXI_ARCACHE;
            wire [2:0] C1_I_AXI_ARPROT;
            wire [3:0] C1_I_AXI_ARQOS;
            wire C1_I_AXI_ARVALID;
            wire C1_I_AXI_ARREADY;
            wire [`BUS_ID_WIDTH-1:0] C1_I_AXI_RID;
            wire [`BUS_DATA_WIDTH-1:0] C1_I_AXI_RDATA;
            wire [1:0] C1_I_AXI_RRESP;
            wire C1_I_AXI_RLAST;
            wire C1_I_AXI_RVALID;
            wire C1_I_AXI_RREADY;
            wire [`BUS_ID_WIDTH-1:0] C1_D_AXI_AWID;
            wire [`BUS_ADDR_WIDTH-1:0] C1_D_AXI_AWADDR;
            wire [7:0] C1_D_AXI_AWLEN;
            wire [2:0] C1_D_AXI_AWSIZE;
            wire [1:0] C1_D_AXI_AWBURST;
            wire C1_D_AXI_AWLOCK;
            wire [`AMO_OP_WIDTH-1:0] C1_D_AXI_AWATOP;
            wire [3:0] C1_D_AXI_AWCACHE;
            wire [2:0] C1_D_AXI_AWPROT;
            wire [3:0] C1_D_AXI_AWQOS;
            wire C1_D_AXI_AWVALID;
            wire C1_D_AXI_AWREADY;
            wire [`BUS_DATA_WIDTH-1:0] C1_D_AXI_WDATA;
            wire [(`BUS_DATA_WIDTH/8)-1:0] C1_D_AXI_WSTRB;
            wire C1_D_AXI_WLAST;
            wire C1_D_AXI_WVALID;
            wire C1_D_AXI_WREADY;
            wire [`BUS_ID_WIDTH-1:0] C1_D_AXI_BID;
            wire [1:0] C1_D_AXI_BRESP;
            wire C1_D_AXI_BVALID;
            wire C1_D_AXI_BREADY;
            wire [`BUS_ID_WIDTH-1:0] C1_D_AXI_ARID;
            wire [`BUS_ADDR_WIDTH-1:0] C1_D_AXI_ARADDR;
            wire [7:0] C1_D_AXI_ARLEN;
            wire [2:0] C1_D_AXI_ARSIZE;
            wire [1:0] C1_D_AXI_ARBURST;
            wire C1_D_AXI_ARLOCK;
            wire [`AMO_OP_WIDTH-1:0] C1_D_AXI_ARATOP;
            wire [3:0] C1_D_AXI_ARCACHE;
            wire [2:0] C1_D_AXI_ARPROT;
            wire [3:0] C1_D_AXI_ARQOS;
            wire C1_D_AXI_ARVALID;
            wire C1_D_AXI_ARREADY;
            wire [`BUS_ID_WIDTH-1:0] C1_D_AXI_RID;
            wire [`BUS_DATA_WIDTH-1:0] C1_D_AXI_RDATA;
            wire [1:0] C1_D_AXI_RRESP;
            wire C1_D_AXI_RLAST;
            wire C1_D_AXI_RVALID;
            wire C1_D_AXI_RREADY;

            alkaid_secondary_hart #(
                .ENABLE_RV64(ENABLE_RV64), .PIPELINE_STAGES(PIPELINE_STAGES),
                .ENABLE_ZBA(ENABLE_ZBA), .ENABLE_ZBB(ENABLE_ZBB),
                .ENABLE_ZBS(ENABLE_ZBS), .ENABLE_ZBC(ENABLE_ZBC),
                .ENABLE_C(ENABLE_C), .ENABLE_A(ENABLE_A),
                .ENABLE_MISALIGNED_DATA(ENABLE_MISALIGNED_DATA),
                .ENABLE_LSU_HOT_CACHE(ENABLE_LSU_HOT_CACHE),
                .LSU_HOT_CACHE_DEPTH(LSU_HOT_CACHE_DEPTH),
                .LSU_HOT_CACHE_WAYS(LSU_HOT_CACHE_WAYS),
                .ENABLE_BPU_LEGACY(USE_LEGACY_BPU),
                .BPU_BHT_ENTRIES(BPU_BHT_ENTRIES),
                .ENABLE_BPU_LOOP_PRED(ENABLE_BPU_LOOP_PRED),
                .BPU_LOOP_ENTRIES(BPU_LOOP_ENTRIES),
                .BPU_LOOP_TAG_WIDTH(BPU_LOOP_TAG_WIDTH),
                .BPU_LOOP_COUNT_WIDTH(BPU_LOOP_COUNT_WIDTH),
                .ENABLE_BPU_CORR_PRED(ENABLE_BPU_CORR_PRED),
                .BPU_CORR_HISTORY_ENTRIES(BPU_CORR_HISTORY_ENTRIES),
                .BPU_CORR_HISTORY_BITS(BPU_CORR_HISTORY_BITS),
                .BPU_CORR_PHT_ENTRIES(BPU_CORR_PHT_ENTRIES),
                .BPU_JALR_ENTRIES(BPU_JALR_ENTRIES),
                .BPU_RAS_DEPTH(BPU_RAS_DEPTH),
                .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
                .ENABLE_BPU_TAGE(ENABLE_BPU_TAGE),
                .BPU_BTB_SETS(BPU_BTB_SETS),
                .BPU_GSHARE_ENTRIES(BPU_GSHARE_ENTRIES),
                .BPU_GHR_BITS(BPU_GHR_BITS),
                .BPU_ENH_RAS_DEPTH(BPU_ENH_RAS_DEPTH),
                .BPU_TAGE_TABLES(BPU_TAGE_TABLES),
                .BPU_TAGE_ENTRIES(BPU_TAGE_ENTRIES),
                .BPU_TAGE_TAG_WIDTH(BPU_TAGE_TAG_WIDTH),
                .BPU_TAGE_HIST0(BPU_TAGE_HIST0),
                .BPU_TAGE_HIST1(BPU_TAGE_HIST1),
                .BPU_TAGE_HIST2(BPU_TAGE_HIST2),
                .BPU_TAGE_HIST3(BPU_TAGE_HIST3)
            ) u_secondary (
                .clk(clk), .rst_n(rst_n), .irq_sources(irq_vec[7:0]),
                .ext_int_req_i(clint_ext_int_req),
                .timer_irq_i(clint_timer_irq[1]),
                .soft_irq_i(clint_soft_irq[1]),
                .lsu_snoop_invalidate_valid_i(core1_lsu_snoop_valid),
                .lsu_snoop_invalidate_addr_i(core1_lsu_snoop_addr),
                .I_AXI_ARID(C1_I_AXI_ARID), .I_AXI_ARADDR(C1_I_AXI_ARADDR),
                .I_AXI_ARLEN(C1_I_AXI_ARLEN), .I_AXI_ARSIZE(C1_I_AXI_ARSIZE),
                .I_AXI_ARBURST(C1_I_AXI_ARBURST), .I_AXI_ARLOCK(C1_I_AXI_ARLOCK),
                .I_AXI_ARCACHE(C1_I_AXI_ARCACHE), .I_AXI_ARPROT(C1_I_AXI_ARPROT),
                .I_AXI_ARQOS(C1_I_AXI_ARQOS), .I_AXI_ARVALID(C1_I_AXI_ARVALID),
                .I_AXI_ARREADY(C1_I_AXI_ARREADY), .I_AXI_RID(C1_I_AXI_RID),
                .I_AXI_RDATA(C1_I_AXI_RDATA), .I_AXI_RRESP(C1_I_AXI_RRESP),
                .I_AXI_RLAST(C1_I_AXI_RLAST), .I_AXI_RVALID(C1_I_AXI_RVALID),
                .I_AXI_RREADY(C1_I_AXI_RREADY),
                .D_AXI_AWID(C1_D_AXI_AWID), .D_AXI_AWADDR(C1_D_AXI_AWADDR),
                .D_AXI_AWLEN(C1_D_AXI_AWLEN), .D_AXI_AWSIZE(C1_D_AXI_AWSIZE),
                .D_AXI_AWBURST(C1_D_AXI_AWBURST), .D_AXI_AWLOCK(C1_D_AXI_AWLOCK),
                .D_AXI_AWATOP(C1_D_AXI_AWATOP), .D_AXI_AWCACHE(C1_D_AXI_AWCACHE),
                .D_AXI_AWPROT(C1_D_AXI_AWPROT), .D_AXI_AWQOS(C1_D_AXI_AWQOS),
                .D_AXI_AWVALID(C1_D_AXI_AWVALID), .D_AXI_AWREADY(C1_D_AXI_AWREADY),
                .D_AXI_WDATA(C1_D_AXI_WDATA), .D_AXI_WSTRB(C1_D_AXI_WSTRB),
                .D_AXI_WLAST(C1_D_AXI_WLAST), .D_AXI_WVALID(C1_D_AXI_WVALID),
                .D_AXI_WREADY(C1_D_AXI_WREADY), .D_AXI_BID(C1_D_AXI_BID),
                .D_AXI_BRESP(C1_D_AXI_BRESP), .D_AXI_BVALID(C1_D_AXI_BVALID),
                .D_AXI_BREADY(C1_D_AXI_BREADY), .D_AXI_ARID(C1_D_AXI_ARID),
                .D_AXI_ARADDR(C1_D_AXI_ARADDR), .D_AXI_ARLEN(C1_D_AXI_ARLEN),
                .D_AXI_ARSIZE(C1_D_AXI_ARSIZE), .D_AXI_ARBURST(C1_D_AXI_ARBURST),
                .D_AXI_ARLOCK(C1_D_AXI_ARLOCK), .D_AXI_ARATOP(C1_D_AXI_ARATOP),
                .D_AXI_ARCACHE(C1_D_AXI_ARCACHE), .D_AXI_ARPROT(C1_D_AXI_ARPROT),
                .D_AXI_ARQOS(C1_D_AXI_ARQOS), .D_AXI_ARVALID(C1_D_AXI_ARVALID),
                .D_AXI_ARREADY(C1_D_AXI_ARREADY), .D_AXI_RID(C1_D_AXI_RID),
                .D_AXI_RDATA(C1_D_AXI_RDATA), .D_AXI_RRESP(C1_D_AXI_RRESP),
                .D_AXI_RLAST(C1_D_AXI_RLAST), .D_AXI_RVALID(C1_D_AXI_RVALID),
                .D_AXI_RREADY(C1_D_AXI_RREADY)
            );

            wire [1:0][`BUS_ID_WIDTH-1:0] core_i_arid =
                {C1_I_AXI_ARID, C0_I_AXI_ARID};
            wire [1:0][`BUS_ADDR_WIDTH-1:0] core_i_araddr =
                {C1_I_AXI_ARADDR, C0_I_AXI_ARADDR};
            wire [1:0][7:0] core_i_arlen =
                {C1_I_AXI_ARLEN, C0_I_AXI_ARLEN};
            wire [1:0][2:0] core_i_arsize =
                {C1_I_AXI_ARSIZE, C0_I_AXI_ARSIZE};
            wire [1:0][1:0] core_i_arburst =
                {C1_I_AXI_ARBURST, C0_I_AXI_ARBURST};
            wire [1:0] core_i_arlock =
                {C1_I_AXI_ARLOCK, C0_I_AXI_ARLOCK};
            wire [1:0][3:0] core_i_arcache =
                {C1_I_AXI_ARCACHE, C0_I_AXI_ARCACHE};
            wire [1:0][2:0] core_i_arprot =
                {C1_I_AXI_ARPROT, C0_I_AXI_ARPROT};
            wire [1:0][3:0] core_i_arqos =
                {C1_I_AXI_ARQOS, C0_I_AXI_ARQOS};
            wire [1:0] core_i_arvalid =
                {C1_I_AXI_ARVALID, C0_I_AXI_ARVALID};
            wire [1:0] core_i_arready;
            wire [1:0][`BUS_ID_WIDTH-1:0] core_i_rid;
            wire [1:0][`BUS_DATA_WIDTH-1:0] core_i_rdata;
            wire [1:0][1:0] core_i_rresp;
            wire [1:0] core_i_rlast;
            wire [1:0] core_i_rvalid;
            wire [1:0] core_i_rready =
                {C1_I_AXI_RREADY, C0_I_AXI_RREADY};

            wire [1:0][`BUS_ID_WIDTH-1:0] cached_i_arid;
            wire [1:0][`BUS_ADDR_WIDTH-1:0] cached_i_araddr;
            wire [1:0][7:0] cached_i_arlen;
            wire [1:0][2:0] cached_i_arsize;
            wire [1:0][1:0] cached_i_arburst;
            wire [1:0] cached_i_arlock;
            wire [1:0][3:0] cached_i_arcache;
            wire [1:0][2:0] cached_i_arprot;
            wire [1:0][3:0] cached_i_arqos;
            wire [1:0] cached_i_arvalid;
            wire [1:0] cached_i_arready;
            wire [1:0][`BUS_ID_WIDTH-1:0] cached_i_rid;
            wire [1:0][`BUS_DATA_WIDTH-1:0] cached_i_rdata;
            wire [1:0][1:0] cached_i_rresp;
            wire [1:0] cached_i_rlast;
            wire [1:0] cached_i_rvalid;
            wire [1:0] cached_i_rready;

            wire private_icache_invalidate =
                M1_AXI_AWVALID && M1_AXI_AWREADY &&
                (M1_AXI_AWADDR[`BUS_ADDR_WIDTH-1:`ITCM_ADDR_WIDTH] ==
                 ITCM_BASE_ADDR_L[`BUS_ADDR_WIDTH-1:`ITCM_ADDR_WIDTH]);

            for (genvar ihart = 0; ihart < 2; ihart++) begin : gen_private_icache
                axi_lite_cache #(
                    .ENABLE_CACHE(ENABLE_DUAL_PRIVATE_ICACHE),
                    .READ_ONLY(1'b1),
                    .CACHE_WAYS(DUAL_PRIVATE_ICACHE_WAYS),
                    .CACHE_ENTRIES(DUAL_PRIVATE_ICACHE_ENTRIES),
                    .READ_OUTSTANDING_DEPTH(
                        DUAL_PRIVATE_ICACHE_OUTSTANDING_DEPTH),
                    .ENABLE_READ_PREFETCH(ICACHE_PREFETCH),
                    .C_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
                    .C_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
                    .C_AXI_ID_WIDTH(`BUS_ID_WIDTH),
                    .CACHE_ADDR_WIDTH(`ITCM_ADDR_WIDTH),
                    .CACHE_BASE_ADDR(`ITCM_BASE_ADDR)
                ) u_private_icache (
                    .clk(clk), .rst_n(rst_n),
                    .invalidate_i(private_icache_invalidate),
                    .snoop_invalidate_valid_i(1'b0),
                    .snoop_invalidate_addr_i('0),
                    .S_AXI_AWID('0), .S_AXI_AWADDR('0),
                    .S_AXI_AWLEN('0), .S_AXI_AWSIZE('0),
                    .S_AXI_AWBURST('0), .S_AXI_AWLOCK(1'b0),
                    .S_AXI_AWCACHE('0), .S_AXI_AWPROT('0),
                    .S_AXI_AWQOS('0), .S_AXI_AWATOP('0),
                    .S_AXI_AWVALID(1'b0),
                    .S_AXI_AWREADY(), .S_AXI_WDATA('0),
                    .S_AXI_WSTRB('0), .S_AXI_WLAST(1'b1),
                    .S_AXI_WVALID(1'b0), .S_AXI_WREADY(),
                    .S_AXI_BID(), .S_AXI_BRESP(), .S_AXI_BVALID(),
                    .S_AXI_BREADY(1'b0),
                    .S_AXI_ARID(core_i_arid[ihart]),
                    .S_AXI_ARADDR(core_i_araddr[ihart]),
                    .S_AXI_ARLEN(core_i_arlen[ihart]),
                    .S_AXI_ARSIZE(core_i_arsize[ihart]),
                    .S_AXI_ARBURST(core_i_arburst[ihart]),
                    .S_AXI_ARLOCK(core_i_arlock[ihart]),
                    .S_AXI_ARCACHE(core_i_arcache[ihart]),
                    .S_AXI_ARPROT(core_i_arprot[ihart]),
                    .S_AXI_ARQOS(core_i_arqos[ihart]),
                    .S_AXI_ARATOP('0),
                    .S_AXI_ARVALID(core_i_arvalid[ihart]),
                    .S_AXI_ARREADY(core_i_arready[ihart]),
                    .S_AXI_RID(core_i_rid[ihart]),
                    .S_AXI_RDATA(core_i_rdata[ihart]),
                    .S_AXI_RRESP(core_i_rresp[ihart]),
                    .S_AXI_RLAST(core_i_rlast[ihart]),
                    .S_AXI_RVALID(core_i_rvalid[ihart]),
                    .S_AXI_RREADY(core_i_rready[ihart]),
                    .M_AXI_AWID(), .M_AXI_AWADDR(), .M_AXI_AWLEN(),
                    .M_AXI_AWSIZE(), .M_AXI_AWBURST(), .M_AXI_AWLOCK(),
                    .M_AXI_AWCACHE(), .M_AXI_AWPROT(), .M_AXI_AWQOS(),
                    .M_AXI_AWATOP(),
                    .M_AXI_AWVALID(), .M_AXI_AWREADY(1'b0),
                    .M_AXI_WDATA(), .M_AXI_WSTRB(), .M_AXI_WLAST(),
                    .M_AXI_WVALID(), .M_AXI_WREADY(1'b0),
                    .M_AXI_BID('0), .M_AXI_BRESP('0),
                    .M_AXI_BVALID(1'b0), .M_AXI_BREADY(),
                    .M_AXI_ARID(cached_i_arid[ihart]),
                    .M_AXI_ARADDR(cached_i_araddr[ihart]),
                    .M_AXI_ARLEN(cached_i_arlen[ihart]),
                    .M_AXI_ARSIZE(cached_i_arsize[ihart]),
                    .M_AXI_ARBURST(cached_i_arburst[ihart]),
                    .M_AXI_ARLOCK(cached_i_arlock[ihart]),
                    .M_AXI_ARCACHE(cached_i_arcache[ihart]),
                    .M_AXI_ARPROT(cached_i_arprot[ihart]),
                    .M_AXI_ARQOS(cached_i_arqos[ihart]),
                    .M_AXI_ARATOP(),
                    .M_AXI_ARVALID(cached_i_arvalid[ihart]),
                    .M_AXI_ARREADY(cached_i_arready[ihart]),
                    .M_AXI_RID(cached_i_rid[ihart]),
                    .M_AXI_RDATA(cached_i_rdata[ihart]),
                    .M_AXI_RRESP(cached_i_rresp[ihart]),
                    .M_AXI_RLAST(cached_i_rlast[ihart]),
                    .M_AXI_RVALID(cached_i_rvalid[ihart]),
                    .M_AXI_RREADY(cached_i_rready[ihart])
                );
            end

            axi_dual_read_arbiter #(
                .ID_WIDTH(`BUS_ID_WIDTH), .ADDR_WIDTH(`BUS_ADDR_WIDTH),
                .DATA_WIDTH(`BUS_DATA_WIDTH)
            ) u_instruction_arbiter (
                .clk(clk), .rst_n(rst_n),
                .S_AXI_ARID(cached_i_arid),
                .S_AXI_ARADDR(cached_i_araddr),
                .S_AXI_ARLEN(cached_i_arlen),
                .S_AXI_ARSIZE(cached_i_arsize),
                .S_AXI_ARBURST(cached_i_arburst),
                .S_AXI_ARLOCK(cached_i_arlock),
                .S_AXI_ARCACHE(cached_i_arcache),
                .S_AXI_ARPROT(cached_i_arprot),
                .S_AXI_ARQOS(cached_i_arqos),
                .S_AXI_ARVALID(cached_i_arvalid),
                .S_AXI_ARREADY(cached_i_arready),
                .S_AXI_RID(cached_i_rid),
                .S_AXI_RDATA(cached_i_rdata),
                .S_AXI_RRESP(cached_i_rresp),
                .S_AXI_RLAST(cached_i_rlast),
                .S_AXI_RVALID(cached_i_rvalid),
                .S_AXI_RREADY(cached_i_rready),
                .M_AXI_ARID(M0_AXI_ARID), .M_AXI_ARADDR(M0_AXI_ARADDR),
                .M_AXI_ARLEN(M0_AXI_ARLEN), .M_AXI_ARSIZE(M0_AXI_ARSIZE),
                .M_AXI_ARBURST(M0_AXI_ARBURST), .M_AXI_ARLOCK(M0_AXI_ARLOCK),
                .M_AXI_ARCACHE(M0_AXI_ARCACHE), .M_AXI_ARPROT(M0_AXI_ARPROT),
                .M_AXI_ARQOS(M0_AXI_ARQOS), .M_AXI_ARVALID(M0_AXI_ARVALID),
                .M_AXI_ARREADY(M0_AXI_ARREADY), .M_AXI_RID(M0_AXI_RID),
                .M_AXI_RDATA(M0_AXI_RDATA), .M_AXI_RRESP(M0_AXI_RRESP),
                .M_AXI_RLAST(M0_AXI_RLAST), .M_AXI_RVALID(M0_AXI_RVALID),
                .M_AXI_RREADY(M0_AXI_RREADY)
            );
            assign C0_I_AXI_ARREADY = core_i_arready[0];
            assign C1_I_AXI_ARREADY = core_i_arready[1];
            assign C0_I_AXI_RID = core_i_rid[0];
            assign C1_I_AXI_RID = core_i_rid[1];
            assign C0_I_AXI_RDATA = core_i_rdata[0];
            assign C1_I_AXI_RDATA = core_i_rdata[1];
            assign C0_I_AXI_RRESP = core_i_rresp[0];
            assign C1_I_AXI_RRESP = core_i_rresp[1];
            assign C0_I_AXI_RLAST = core_i_rlast[0];
            assign C1_I_AXI_RLAST = core_i_rlast[1];
            assign C0_I_AXI_RVALID = core_i_rvalid[0];
            assign C1_I_AXI_RVALID = core_i_rvalid[1];

            wire [1:0][`BUS_ID_WIDTH-1:0] core_d_awid =
                {C1_D_AXI_AWID, C0_D_AXI_AWID};
            wire [1:0][`BUS_ADDR_WIDTH-1:0] core_d_awaddr =
                {C1_D_AXI_AWADDR, C0_D_AXI_AWADDR};
            wire [1:0][7:0] core_d_awlen =
                {C1_D_AXI_AWLEN, C0_D_AXI_AWLEN};
            wire [1:0][2:0] core_d_awsize =
                {C1_D_AXI_AWSIZE, C0_D_AXI_AWSIZE};
            wire [1:0][1:0] core_d_awburst =
                {C1_D_AXI_AWBURST, C0_D_AXI_AWBURST};
            wire [1:0] core_d_awlock =
                {C1_D_AXI_AWLOCK, C0_D_AXI_AWLOCK};
            wire [1:0][3:0] core_d_awcache =
                {C1_D_AXI_AWCACHE, C0_D_AXI_AWCACHE};
            wire [1:0][2:0] core_d_awprot =
                {C1_D_AXI_AWPROT, C0_D_AXI_AWPROT};
            wire [1:0][3:0] core_d_awqos =
                {C1_D_AXI_AWQOS, C0_D_AXI_AWQOS};
            wire [1:0][`AMO_OP_WIDTH-1:0] core_d_awatop =
                {C1_D_AXI_AWATOP, C0_D_AXI_AWATOP};
            wire [1:0] core_d_awvalid =
                {C1_D_AXI_AWVALID, C0_D_AXI_AWVALID};
            wire [1:0] core_d_awready;
            wire [1:0][`BUS_DATA_WIDTH-1:0] core_d_wdata =
                {C1_D_AXI_WDATA, C0_D_AXI_WDATA};
            wire [1:0][(`BUS_DATA_WIDTH/8)-1:0] core_d_wstrb =
                {C1_D_AXI_WSTRB, C0_D_AXI_WSTRB};
            wire [1:0] core_d_wlast =
                {C1_D_AXI_WLAST, C0_D_AXI_WLAST};
            wire [1:0] core_d_wvalid =
                {C1_D_AXI_WVALID, C0_D_AXI_WVALID};
            wire [1:0] core_d_wready;
            wire [1:0][`BUS_ID_WIDTH-1:0] core_d_bid;
            wire [1:0][1:0] core_d_bresp;
            wire [1:0] core_d_bvalid;
            wire [1:0] core_d_bready =
                {C1_D_AXI_BREADY, C0_D_AXI_BREADY};
            wire [1:0][`BUS_ID_WIDTH-1:0] core_d_arid =
                {C1_D_AXI_ARID, C0_D_AXI_ARID};
            wire [1:0][`BUS_ADDR_WIDTH-1:0] core_d_araddr =
                {C1_D_AXI_ARADDR, C0_D_AXI_ARADDR};
            wire [1:0][7:0] core_d_arlen =
                {C1_D_AXI_ARLEN, C0_D_AXI_ARLEN};
            wire [1:0][2:0] core_d_arsize =
                {C1_D_AXI_ARSIZE, C0_D_AXI_ARSIZE};
            wire [1:0][1:0] core_d_arburst =
                {C1_D_AXI_ARBURST, C0_D_AXI_ARBURST};
            wire [1:0] core_d_arlock =
                {C1_D_AXI_ARLOCK, C0_D_AXI_ARLOCK};
            wire [1:0][3:0] core_d_arcache =
                {C1_D_AXI_ARCACHE, C0_D_AXI_ARCACHE};
            wire [1:0][2:0] core_d_arprot =
                {C1_D_AXI_ARPROT, C0_D_AXI_ARPROT};
            wire [1:0][3:0] core_d_arqos =
                {C1_D_AXI_ARQOS, C0_D_AXI_ARQOS};
            wire [1:0][`AMO_OP_WIDTH-1:0] core_d_aratop =
                {C1_D_AXI_ARATOP, C0_D_AXI_ARATOP};
            wire [1:0] core_d_arvalid =
                {C1_D_AXI_ARVALID, C0_D_AXI_ARVALID};
            wire [1:0] core_d_arready;
            wire [1:0][`BUS_ID_WIDTH-1:0] core_d_rid;
            wire [1:0][`BUS_DATA_WIDTH-1:0] core_d_rdata;
            wire [1:0][1:0] core_d_rresp;
            wire [1:0] core_d_rlast, core_d_rvalid;
            wire [1:0] core_d_rready =
                {C1_D_AXI_RREADY, C0_D_AXI_RREADY};

            wire [1:0][`BUS_ID_WIDTH-1:0] l1d_awid;
            wire [1:0][`BUS_ADDR_WIDTH-1:0] l1d_awaddr;
            wire [1:0][7:0] l1d_awlen;
            wire [1:0][2:0] l1d_awsize;
            wire [1:0][1:0] l1d_awburst;
            wire [1:0] l1d_awlock;
            wire [1:0][3:0] l1d_awcache;
            wire [1:0][2:0] l1d_awprot;
            wire [1:0][3:0] l1d_awqos;
            wire [1:0][`AMO_OP_WIDTH-1:0] l1d_awatop;
            wire [1:0] l1d_awvalid, l1d_awready;
            wire [1:0][`BUS_DATA_WIDTH-1:0] l1d_wdata;
            wire [1:0][(`BUS_DATA_WIDTH/8)-1:0] l1d_wstrb;
            wire [1:0] l1d_wlast, l1d_wvalid, l1d_wready;
            wire [1:0][`BUS_ID_WIDTH-1:0] l1d_bid;
            wire [1:0][1:0] l1d_bresp;
            wire [1:0] l1d_bvalid, l1d_bready;
            wire [1:0][`BUS_ID_WIDTH-1:0] l1d_arid;
            wire [1:0][`BUS_ADDR_WIDTH-1:0] l1d_araddr;
            wire [1:0][7:0] l1d_arlen;
            wire [1:0][2:0] l1d_arsize;
            wire [1:0][1:0] l1d_arburst;
            wire [1:0] l1d_arlock;
            wire [1:0][3:0] l1d_arcache;
            wire [1:0][2:0] l1d_arprot;
            wire [1:0][3:0] l1d_arqos;
            wire [1:0][`AMO_OP_WIDTH-1:0] l1d_aratop;
            wire [1:0] l1d_arvalid, l1d_arready;
            wire [1:0][`BUS_ID_WIDTH-1:0] l1d_rid;
            wire [1:0][`BUS_DATA_WIDTH-1:0] l1d_rdata;
            wire [1:0][1:0] l1d_rresp;
            wire [1:0] l1d_rlast, l1d_rvalid, l1d_rready;

            wire l1d_snoop_valid, l1d_snoop_owner;
            wire [`BUS_ADDR_WIDTH-1:0] l1d_snoop_addr;
            // Every core owns an independent LSU L1 directory.  A write is
            // sent only to the peer hart; the writer's local store path has
            // already updated/invalidated its own directory.
            assign core0_lsu_snoop_valid =
                l1d_snoop_valid && (l1d_snoop_owner != 1'b0);
            assign core0_lsu_snoop_addr = l1d_snoop_addr;
            assign core1_lsu_snoop_valid =
                l1d_snoop_valid && (l1d_snoop_owner != 1'b1);
            assign core1_lsu_snoop_addr = l1d_snoop_addr;

            for (genvar dhart = 0; dhart < 2; dhart++) begin : gen_private_dcache
                axi_lite_cache #(
                    .ENABLE_CACHE(ENABLE_DUAL_PRIVATE_DCACHE),
                    .READ_ONLY(1'b0),
                    .CACHE_WAYS(DUAL_PRIVATE_DCACHE_WAYS),
                    .CACHE_ENTRIES(DUAL_PRIVATE_DCACHE_ENTRIES),
                    .READ_OUTSTANDING_DEPTH(
                        DUAL_PRIVATE_DCACHE_OUTSTANDING_DEPTH),
                    .C_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
                    .C_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
                    .C_AXI_ID_WIDTH(`BUS_ID_WIDTH),
                    .C_AXI_ATOP_WIDTH(`AMO_OP_WIDTH),
                    .CACHE_ADDR_WIDTH(`DTCM_ADDR_WIDTH),
                    .CACHE_BASE_ADDR(`DTCM_BASE_ADDR)
                ) u_private_dcache (
                    .clk(clk), .rst_n(rst_n), .invalidate_i(1'b0),
                    // The local write-through L1 updates its own line when the
                    // downstream write completes.  Only the peer L1 must
                    // discard a copy of the line written by this hart.
                    .snoop_invalidate_valid_i(l1d_snoop_valid &&
                                              (l1d_snoop_owner != dhart[0])),
                    .snoop_invalidate_addr_i(l1d_snoop_addr),
                    .S_AXI_AWID(core_d_awid[dhart]),
                    .S_AXI_AWADDR(core_d_awaddr[dhart]),
                    .S_AXI_AWLEN(core_d_awlen[dhart]),
                    .S_AXI_AWSIZE(core_d_awsize[dhart]),
                    .S_AXI_AWBURST(core_d_awburst[dhart]),
                    .S_AXI_AWLOCK(core_d_awlock[dhart]),
                    .S_AXI_AWCACHE(core_d_awcache[dhart]),
                    .S_AXI_AWPROT(core_d_awprot[dhart]),
                    .S_AXI_AWQOS(core_d_awqos[dhart]),
                    .S_AXI_AWATOP(core_d_awatop[dhart]),
                    .S_AXI_AWVALID(core_d_awvalid[dhart]),
                    .S_AXI_AWREADY(core_d_awready[dhart]),
                    .S_AXI_WDATA(core_d_wdata[dhart]),
                    .S_AXI_WSTRB(core_d_wstrb[dhart]),
                    .S_AXI_WLAST(core_d_wlast[dhart]),
                    .S_AXI_WVALID(core_d_wvalid[dhart]),
                    .S_AXI_WREADY(core_d_wready[dhart]),
                    .S_AXI_BID(core_d_bid[dhart]),
                    .S_AXI_BRESP(core_d_bresp[dhart]),
                    .S_AXI_BVALID(core_d_bvalid[dhart]),
                    .S_AXI_BREADY(core_d_bready[dhart]),
                    .S_AXI_ARID(core_d_arid[dhart]),
                    .S_AXI_ARADDR(core_d_araddr[dhart]),
                    .S_AXI_ARLEN(core_d_arlen[dhart]),
                    .S_AXI_ARSIZE(core_d_arsize[dhart]),
                    .S_AXI_ARBURST(core_d_arburst[dhart]),
                    .S_AXI_ARLOCK(core_d_arlock[dhart]),
                    .S_AXI_ARCACHE(core_d_arcache[dhart]),
                    .S_AXI_ARPROT(core_d_arprot[dhart]),
                    .S_AXI_ARQOS(core_d_arqos[dhart]),
                    .S_AXI_ARATOP(core_d_aratop[dhart]),
                    .S_AXI_ARVALID(core_d_arvalid[dhart]),
                    .S_AXI_ARREADY(core_d_arready[dhart]),
                    .S_AXI_RID(core_d_rid[dhart]),
                    .S_AXI_RDATA(core_d_rdata[dhart]),
                    .S_AXI_RRESP(core_d_rresp[dhart]),
                    .S_AXI_RLAST(core_d_rlast[dhart]),
                    .S_AXI_RVALID(core_d_rvalid[dhart]),
                    .S_AXI_RREADY(core_d_rready[dhart]),
                    .M_AXI_AWID(l1d_awid[dhart]),
                    .M_AXI_AWADDR(l1d_awaddr[dhart]),
                    .M_AXI_AWLEN(l1d_awlen[dhart]),
                    .M_AXI_AWSIZE(l1d_awsize[dhart]),
                    .M_AXI_AWBURST(l1d_awburst[dhart]),
                    .M_AXI_AWLOCK(l1d_awlock[dhart]),
                    .M_AXI_AWCACHE(l1d_awcache[dhart]),
                    .M_AXI_AWPROT(l1d_awprot[dhart]),
                    .M_AXI_AWQOS(l1d_awqos[dhart]),
                    .M_AXI_AWATOP(l1d_awatop[dhart]),
                    .M_AXI_AWVALID(l1d_awvalid[dhart]),
                    .M_AXI_AWREADY(l1d_awready[dhart]),
                    .M_AXI_WDATA(l1d_wdata[dhart]),
                    .M_AXI_WSTRB(l1d_wstrb[dhart]),
                    .M_AXI_WLAST(l1d_wlast[dhart]),
                    .M_AXI_WVALID(l1d_wvalid[dhart]),
                    .M_AXI_WREADY(l1d_wready[dhart]),
                    .M_AXI_BID(l1d_bid[dhart]),
                    .M_AXI_BRESP(l1d_bresp[dhart]),
                    .M_AXI_BVALID(l1d_bvalid[dhart]),
                    .M_AXI_BREADY(l1d_bready[dhart]),
                    .M_AXI_ARID(l1d_arid[dhart]),
                    .M_AXI_ARADDR(l1d_araddr[dhart]),
                    .M_AXI_ARLEN(l1d_arlen[dhart]),
                    .M_AXI_ARSIZE(l1d_arsize[dhart]),
                    .M_AXI_ARBURST(l1d_arburst[dhart]),
                    .M_AXI_ARLOCK(l1d_arlock[dhart]),
                    .M_AXI_ARCACHE(l1d_arcache[dhart]),
                    .M_AXI_ARPROT(l1d_arprot[dhart]),
                    .M_AXI_ARQOS(l1d_arqos[dhart]),
                    .M_AXI_ARATOP(l1d_aratop[dhart]),
                    .M_AXI_ARVALID(l1d_arvalid[dhart]),
                    .M_AXI_ARREADY(l1d_arready[dhart]),
                    .M_AXI_RID(l1d_rid[dhart]),
                    .M_AXI_RDATA(l1d_rdata[dhart]),
                    .M_AXI_RRESP(l1d_rresp[dhart]),
                    .M_AXI_RLAST(l1d_rlast[dhart]),
                    .M_AXI_RVALID(l1d_rvalid[dhart]),
                    .M_AXI_RREADY(l1d_rready[dhart])
                );
            end

            wire [1:0] d_awready, d_wready, d_bvalid, d_arready;
            wire [1:0] d_rlast, d_rvalid;
            wire [1:0][`BUS_ID_WIDTH-1:0] d_bid, d_rid;
            wire [1:0][1:0] d_bresp, d_rresp;
            wire [1:0][`BUS_DATA_WIDTH-1:0] d_rdata;
            axi_dual_coherency_manager #(
                .ID_WIDTH(`BUS_ID_WIDTH), .ADDR_WIDTH(`BUS_ADDR_WIDTH),
                .DATA_WIDTH(`BUS_DATA_WIDTH)
            ) u_coherency_manager (
                .clk(clk), .rst_n(rst_n),
                .S_AXI_AWID(l1d_awid), .S_AXI_AWADDR(l1d_awaddr),
                .S_AXI_AWLEN(l1d_awlen), .S_AXI_AWSIZE(l1d_awsize),
                .S_AXI_AWBURST(l1d_awburst), .S_AXI_AWLOCK(l1d_awlock),
                .S_AXI_AWCACHE(l1d_awcache), .S_AXI_AWPROT(l1d_awprot),
                .S_AXI_AWQOS(l1d_awqos), .S_AXI_AWATOP(l1d_awatop),
                .S_AXI_AWVALID(l1d_awvalid),
                .S_AXI_AWREADY(d_awready),
                .S_AXI_WDATA(l1d_wdata), .S_AXI_WSTRB(l1d_wstrb),
                .S_AXI_WLAST(l1d_wlast), .S_AXI_WVALID(l1d_wvalid),
                .S_AXI_WREADY(d_wready), .S_AXI_BID(d_bid),
                .S_AXI_BRESP(d_bresp), .S_AXI_BVALID(d_bvalid),
                .S_AXI_BREADY(l1d_bready),
                .S_AXI_ARID(l1d_arid), .S_AXI_ARADDR(l1d_araddr),
                .S_AXI_ARLEN(l1d_arlen), .S_AXI_ARSIZE(l1d_arsize),
                .S_AXI_ARBURST(l1d_arburst), .S_AXI_ARLOCK(l1d_arlock),
                .S_AXI_ARCACHE(l1d_arcache), .S_AXI_ARPROT(l1d_arprot),
                .S_AXI_ARQOS(l1d_arqos), .S_AXI_ARATOP(l1d_aratop),
                .S_AXI_ARVALID(l1d_arvalid),
                .S_AXI_ARREADY(d_arready), .S_AXI_RID(d_rid),
                .S_AXI_RDATA(d_rdata), .S_AXI_RRESP(d_rresp),
                .S_AXI_RLAST(d_rlast), .S_AXI_RVALID(d_rvalid),
                .S_AXI_RREADY(l1d_rready),
                .SNOOP_INVALIDATE_VALID(l1d_snoop_valid),
                .SNOOP_INVALIDATE_OWNER(l1d_snoop_owner),
                .SNOOP_INVALIDATE_ADDR(l1d_snoop_addr),
                .M_AXI_AWID(M1_AXI_AWID), .M_AXI_AWADDR(M1_AXI_AWADDR),
                .M_AXI_AWLEN(M1_AXI_AWLEN), .M_AXI_AWSIZE(M1_AXI_AWSIZE),
                .M_AXI_AWBURST(M1_AXI_AWBURST), .M_AXI_AWLOCK(M1_AXI_AWLOCK),
                .M_AXI_AWCACHE(M1_AXI_AWCACHE), .M_AXI_AWPROT(M1_AXI_AWPROT),
                .M_AXI_AWQOS(M1_AXI_AWQOS), .M_AXI_AWVALID(M1_AXI_AWVALID),
                .M_AXI_AWREADY(M1_AXI_AWREADY), .M_AXI_WDATA(M1_AXI_WDATA),
                .M_AXI_WSTRB(M1_AXI_WSTRB), .M_AXI_WLAST(M1_AXI_WLAST),
                .M_AXI_WVALID(M1_AXI_WVALID), .M_AXI_WREADY(M1_AXI_WREADY),
                .M_AXI_BID(M1_AXI_BID), .M_AXI_BRESP(M1_AXI_BRESP),
                .M_AXI_BVALID(M1_AXI_BVALID), .M_AXI_BREADY(M1_AXI_BREADY),
                .M_AXI_ARID(M1_AXI_ARID), .M_AXI_ARADDR(M1_AXI_ARADDR),
                .M_AXI_ARLEN(M1_AXI_ARLEN), .M_AXI_ARSIZE(M1_AXI_ARSIZE),
                .M_AXI_ARBURST(M1_AXI_ARBURST), .M_AXI_ARLOCK(M1_AXI_ARLOCK),
                .M_AXI_ARCACHE(M1_AXI_ARCACHE), .M_AXI_ARPROT(M1_AXI_ARPROT),
                .M_AXI_ARQOS(M1_AXI_ARQOS), .M_AXI_ARVALID(M1_AXI_ARVALID),
                .M_AXI_ARREADY(M1_AXI_ARREADY), .M_AXI_RID(M1_AXI_RID),
                .M_AXI_RDATA(M1_AXI_RDATA), .M_AXI_RRESP(M1_AXI_RRESP),
                .M_AXI_RLAST(M1_AXI_RLAST), .M_AXI_RVALID(M1_AXI_RVALID),
                .M_AXI_RREADY(M1_AXI_RREADY)
            );
            assign l1d_awready = d_awready;
            assign l1d_wready = d_wready;
            assign l1d_bid = d_bid;
            assign l1d_bresp = d_bresp;
            assign l1d_bvalid = d_bvalid;
            assign l1d_arready = d_arready;
            assign l1d_rid = d_rid;
            assign l1d_rdata = d_rdata;
            assign l1d_rresp = d_rresp;
            assign l1d_rlast = d_rlast;
            assign l1d_rvalid = d_rvalid;

            assign C0_D_AXI_AWREADY = core_d_awready[0];
            assign C1_D_AXI_AWREADY = core_d_awready[1];
            assign C0_D_AXI_WREADY = core_d_wready[0];
            assign C1_D_AXI_WREADY = core_d_wready[1];
            assign C0_D_AXI_BID = core_d_bid[0];
            assign C1_D_AXI_BID = core_d_bid[1];
            assign C0_D_AXI_BRESP = core_d_bresp[0];
            assign C1_D_AXI_BRESP = core_d_bresp[1];
            assign C0_D_AXI_BVALID = core_d_bvalid[0];
            assign C1_D_AXI_BVALID = core_d_bvalid[1];
            assign C0_D_AXI_ARREADY = core_d_arready[0];
            assign C1_D_AXI_ARREADY = core_d_arready[1];
            assign C0_D_AXI_RID = core_d_rid[0];
            assign C1_D_AXI_RID = core_d_rid[1];
            assign C0_D_AXI_RDATA = core_d_rdata[0];
            assign C1_D_AXI_RDATA = core_d_rdata[1];
            assign C0_D_AXI_RRESP = core_d_rresp[0];
            assign C1_D_AXI_RRESP = core_d_rresp[1];
            assign C0_D_AXI_RLAST = core_d_rlast[0];
            assign C1_D_AXI_RLAST = core_d_rlast[1];
            assign C0_D_AXI_RVALID = core_d_rvalid[0];
            assign C1_D_AXI_RVALID = core_d_rvalid[1];
        end else begin : gen_unsupported_hart_count
            initial $fatal(1, "alkaid_soc_top supports HART_COUNT=1 or 2");
        end
    endgenerate

    // CLINT 同时处理异常、软件/定时中断和其 AXI-Lite 配置寄存器
    clint #(
        .PIPELINE_STAGES(PIPELINE_STAGES),
        .HART_COUNT     (HART_COUNT),
        .HART_INDEX     (0),
        .MMIO_OWNER     (1'b1)
    ) u_clint (
        .clk               (clk),
        .rst_n             (rst_n),
        .inst_addr_i       (clint_inst_addr_o),
        .inst_data_i       (clint_inst_data_o),
        .inst_valid_i      (clint_inst_valid_o),
        .inst_len_2_i      (clint_inst_len_2_o),
        .jump_flag_i       (clint_jump_flag_o),
        .jump_addr_i       (clint_jump_addr_o),
        .bjp_req_i         (clint_bjp_req_o),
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
        .timer_irq_i       (1'b0),
        .soft_irq_i        (1'b0),
        .timer_irq_vec_o   (clint_timer_irq),
        .soft_irq_vec_o    (clint_soft_irq),
        .S_AXI_ACLK        (OM1_AXI_ACLK),
        .S_AXI_ARESETN     (OM1_AXI_ARESETN),
        .S_AXI_AWID        (OM1_AXI_AWID),
        .S_AXI_AWADDR      (OM1_AXI_AWADDR[`CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN       (OM1_AXI_AWLEN),
        .S_AXI_AWSIZE      (OM1_AXI_AWSIZE),
        .S_AXI_AWBURST     (OM1_AXI_AWBURST),
        .S_AXI_AWLOCK      (OM1_AXI_AWLOCK),
        .S_AXI_AWCACHE     (OM1_AXI_AWCACHE),
        .S_AXI_AWPROT      (OM1_AXI_AWPROT),
        .S_AXI_AWQOS       (OM1_AXI_AWQOS),
        .S_AXI_AWVALID     (OM1_AXI_AWVALID),
        .S_AXI_AWREADY     (OM1_AXI_AWREADY),
        .S_AXI_WDATA       (OM1_AXI_WDATA),
        .S_AXI_WSTRB       (OM1_AXI_WSTRB),
        .S_AXI_WLAST       (OM1_AXI_WLAST),
        .S_AXI_WVALID      (OM1_AXI_WVALID),
        .S_AXI_WREADY      (OM1_AXI_WREADY),
        .S_AXI_BID         (OM1_AXI_BID),
        .S_AXI_BRESP       (OM1_AXI_BRESP),
        .S_AXI_BVALID      (OM1_AXI_BVALID),
        .S_AXI_BREADY      (OM1_AXI_BREADY),
        .S_AXI_ARID        (OM1_AXI_ARID),
        .S_AXI_ARADDR      (OM1_AXI_ARADDR[`CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN       (OM1_AXI_ARLEN),
        .S_AXI_ARSIZE      (OM1_AXI_ARSIZE),
        .S_AXI_ARBURST     (OM1_AXI_ARBURST),
        .S_AXI_ARLOCK      (OM1_AXI_ARLOCK),
        .S_AXI_ARCACHE     (OM1_AXI_ARCACHE),
        .S_AXI_ARPROT      (OM1_AXI_ARPROT),
        .S_AXI_ARQOS       (OM1_AXI_ARQOS),
        .S_AXI_ARVALID     (OM1_AXI_ARVALID),
        .S_AXI_ARREADY     (OM1_AXI_ARREADY),
        .S_AXI_RID         (OM1_AXI_RID),
        .S_AXI_RDATA       (OM1_AXI_RDATA),
        .S_AXI_RRESP       (OM1_AXI_RRESP),
        .S_AXI_RLAST       (OM1_AXI_RLAST),
        .S_AXI_RVALID      (OM1_AXI_RVALID),
        .S_AXI_RREADY      (OM1_AXI_RREADY)
    );

    // PLIC 汇聚外设中断，优先级寄存器通过独立 AXI-Lite 从端访问
    plic_top #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`PLIC_ADDR_WIDTH)
    ) u_plic (
        .S_AXI_ACLK   (OM2_AXI_ACLK),
        .S_AXI_ARESETN(OM2_AXI_ARESETN),
        .S_AXI_AWID   (OM2_AXI_AWID),
        .S_AXI_AWADDR (OM2_AXI_AWADDR[`PLIC_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (OM2_AXI_AWLEN),
        .S_AXI_AWSIZE (OM2_AXI_AWSIZE),
        .S_AXI_AWBURST(OM2_AXI_AWBURST),
        .S_AXI_AWLOCK (OM2_AXI_AWLOCK),
        .S_AXI_AWCACHE(OM2_AXI_AWCACHE),
        .S_AXI_AWPROT (OM2_AXI_AWPROT),
        .S_AXI_AWQOS  (OM2_AXI_AWQOS),
        .S_AXI_AWVALID(OM2_AXI_AWVALID),
        .S_AXI_AWREADY(OM2_AXI_AWREADY),
        .S_AXI_WDATA  (OM2_AXI_WDATA),
        .S_AXI_WSTRB  (OM2_AXI_WSTRB),
        .S_AXI_WLAST  (OM2_AXI_WLAST),
        .S_AXI_WVALID (OM2_AXI_WVALID),
        .S_AXI_WREADY (OM2_AXI_WREADY),
        .S_AXI_BID    (OM2_AXI_BID),
        .S_AXI_BRESP  (OM2_AXI_BRESP),
        .S_AXI_BVALID (OM2_AXI_BVALID),
        .S_AXI_BREADY (OM2_AXI_BREADY),
        .S_AXI_ARID   (OM2_AXI_ARID),
        .S_AXI_ARADDR (OM2_AXI_ARADDR[`PLIC_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (OM2_AXI_ARLEN),
        .S_AXI_ARSIZE (OM2_AXI_ARSIZE),
        .S_AXI_ARBURST(OM2_AXI_ARBURST),
        .S_AXI_ARLOCK (OM2_AXI_ARLOCK),
        .S_AXI_ARCACHE(OM2_AXI_ARCACHE),
        .S_AXI_ARPROT (OM2_AXI_ARPROT),
        .S_AXI_ARQOS  (OM2_AXI_ARQOS),
        .S_AXI_ARVALID(OM2_AXI_ARVALID),
        .S_AXI_ARREADY(OM2_AXI_ARREADY),
        .S_AXI_RID    (OM2_AXI_RID),
        .S_AXI_RDATA  (OM2_AXI_RDATA),
        .S_AXI_RRESP  (OM2_AXI_RRESP),
        .S_AXI_RLAST  (OM2_AXI_RLAST),
        .S_AXI_RVALID (OM2_AXI_RVALID),
        .S_AXI_RREADY (OM2_AXI_RREADY),
        .irq_sources  (irq_vec),
        .irq_valid    (clint_ext_int_req)
    );

    // u_axi2apb 将互连提供的 AXI-Lite 读写请求转换为 APB 两拍访问，并把外设响应返回互连
    axi2apb #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`APB_ADDR_WIDTH),
        .C_APB_ADDR_WIDTH  (`APB_SLAVE_ADDR_WIDTH)
    ) u_axi2apb (
        .S_AXI_ACLK   (S_AXI_ACLK),
        .S_AXI_ARESETN(S_AXI_ARESETN),
        .S_AXI_AWID   (S_AXI_AWID),
        .S_AXI_AWADDR (S_AXI_AWADDR[`APB_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (S_AXI_AWLEN),
        .S_AXI_AWSIZE (S_AXI_AWSIZE),
        .S_AXI_AWBURST(S_AXI_AWBURST),
        .S_AXI_AWLOCK (S_AXI_AWLOCK),
        .S_AXI_AWCACHE(S_AXI_AWCACHE),
        .S_AXI_AWPROT (S_AXI_AWPROT),
        .S_AXI_AWQOS  (S_AXI_AWQOS),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),
        .S_AXI_WDATA  (S_AXI_WDATA),
        .S_AXI_WSTRB  (S_AXI_WSTRB),
        .S_AXI_WLAST  (S_AXI_WLAST),
        .S_AXI_WVALID (S_AXI_WVALID),
        .S_AXI_WREADY (S_AXI_WREADY),
        .S_AXI_BID    (S_AXI_BID),
        .S_AXI_BRESP  (S_AXI_BRESP),
        .S_AXI_BVALID (S_AXI_BVALID),
        .S_AXI_BREADY (S_AXI_BREADY),
        .S_AXI_ARID   (S_AXI_ARID),
        .S_AXI_ARADDR (S_AXI_ARADDR[`APB_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (S_AXI_ARLEN),
        .S_AXI_ARSIZE (S_AXI_ARSIZE),
        .S_AXI_ARBURST(S_AXI_ARBURST),
        .S_AXI_ARLOCK (S_AXI_ARLOCK),
        .S_AXI_ARCACHE(S_AXI_ARCACHE),
        .S_AXI_ARPROT (S_AXI_ARPROT),
        .S_AXI_ARQOS  (S_AXI_ARQOS),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),
        .S_AXI_RID    (S_AXI_RID),
        .S_AXI_RDATA  (S_AXI_RDATA),
        .S_AXI_RRESP  (S_AXI_RRESP),
        .S_AXI_RLAST  (S_AXI_RLAST),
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
        // Dual-hart mode caches each instruction stream before the shared
        // miss arbiter.  Do not add a redundant serialized cache afterwards.
        .ENABLE_ICACHE          (ENABLE_ICACHE && (HART_COUNT == 1)),
        .ICACHE_ENTRIES         (ICACHE_ENTRIES),
        .ICACHE_WAYS            (ICACHE_WAYS),
        .ICACHE_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
        .ICACHE_PREFETCH        (ICACHE_PREFETCH),
        // Dual-hart mode owns two coherent L1 D-caches before the manager;
        // the post-manager position is reserved for a future shared L2.
        .ENABLE_DCACHE          (ENABLE_DCACHE && (HART_COUNT == 1)),
        .DCACHE_ENTRIES         (DCACHE_ENTRIES),
        .DCACHE_WAYS            (DCACHE_WAYS),
        .DCACHE_OUTSTANDING_DEPTH(DCACHE_OUTSTANDING_DEPTH)
    ) u_axi_interconnect (
        .clk  (clk),
        .rst_n(rst_n),

        // M0 AXI4-Full instruction-read channel
        .M0_AXI_ARID   (M0_AXI_ARID),
        .M0_AXI_ARADDR (M0_AXI_ARADDR),
        .M0_AXI_ARLEN  (M0_AXI_ARLEN),
        .M0_AXI_ARSIZE (M0_AXI_ARSIZE),
        .M0_AXI_ARBURST(M0_AXI_ARBURST),
        .M0_AXI_ARLOCK (M0_AXI_ARLOCK),
        .M0_AXI_ARCACHE(M0_AXI_ARCACHE),
        .M0_AXI_ARPROT (M0_AXI_ARPROT),
        .M0_AXI_ARQOS  (M0_AXI_ARQOS),
        .M0_AXI_ARVALID(M0_AXI_ARVALID),
        .M0_AXI_ARREADY(M0_AXI_ARREADY),
        .M0_AXI_RID    (M0_AXI_RID),
        .M0_AXI_RDATA  (M0_AXI_RDATA),
        .M0_AXI_RRESP  (M0_AXI_RRESP),
        .M0_AXI_RLAST  (M0_AXI_RLAST),
        .M0_AXI_RVALID (M0_AXI_RVALID),
        .M0_AXI_RREADY (M0_AXI_RREADY),

        // M1 AXI4-Full data channel
        .M1_AXI_AWID   (M1_AXI_AWID),
        .M1_AXI_AWADDR (M1_AXI_AWADDR),
        .M1_AXI_AWLEN  (M1_AXI_AWLEN),
        .M1_AXI_AWSIZE (M1_AXI_AWSIZE),
        .M1_AXI_AWBURST(M1_AXI_AWBURST),
        .M1_AXI_AWLOCK (M1_AXI_AWLOCK),
        .M1_AXI_AWCACHE(M1_AXI_AWCACHE),
        .M1_AXI_AWPROT (M1_AXI_AWPROT),
        .M1_AXI_AWQOS  (M1_AXI_AWQOS),
        .M1_AXI_AWVALID(M1_AXI_AWVALID),
        .M1_AXI_AWREADY(M1_AXI_AWREADY),
        .M1_AXI_WDATA  (M1_AXI_WDATA),
        .M1_AXI_WSTRB  (M1_AXI_WSTRB),
        .M1_AXI_WLAST  (M1_AXI_WLAST),
        .M1_AXI_WVALID (M1_AXI_WVALID),
        .M1_AXI_WREADY (M1_AXI_WREADY),
        .M1_AXI_BID    (M1_AXI_BID),
        .M1_AXI_BRESP  (M1_AXI_BRESP),
        .M1_AXI_BVALID (M1_AXI_BVALID),
        .M1_AXI_BREADY (M1_AXI_BREADY),
        .M1_AXI_ARID   (M1_AXI_ARID),
        .M1_AXI_ARADDR (M1_AXI_ARADDR),
        .M1_AXI_ARLEN  (M1_AXI_ARLEN),
        .M1_AXI_ARSIZE (M1_AXI_ARSIZE),
        .M1_AXI_ARBURST(M1_AXI_ARBURST),
        .M1_AXI_ARLOCK (M1_AXI_ARLOCK),
        .M1_AXI_ARCACHE(M1_AXI_ARCACHE),
        .M1_AXI_ARPROT (M1_AXI_ARPROT),
        .M1_AXI_ARQOS  (M1_AXI_ARQOS),
        .M1_AXI_ARVALID(M1_AXI_ARVALID),
        .M1_AXI_ARREADY(M1_AXI_ARREADY),
        .M1_AXI_RID    (M1_AXI_RID),
        .M1_AXI_RDATA  (M1_AXI_RDATA),
        .M1_AXI_RRESP  (M1_AXI_RRESP),
        .M1_AXI_RLAST  (M1_AXI_RLAST),
        .M1_AXI_RVALID (M1_AXI_RVALID),
        .M1_AXI_RREADY (M1_AXI_RREADY),

        // IMEM_AXI_* 原生 AXI4-Full 指令存储器端口
        .IMEM_AXI_AWID   (IMEM_AXI_AWID),
        .IMEM_AXI_AWADDR (IMEM_AXI_AWADDR),
        .IMEM_AXI_AWLEN  (IMEM_AXI_AWLEN),
        .IMEM_AXI_AWSIZE (IMEM_AXI_AWSIZE),
        .IMEM_AXI_AWBURST(IMEM_AXI_AWBURST),
        .IMEM_AXI_AWLOCK (IMEM_AXI_AWLOCK),
        .IMEM_AXI_AWCACHE(IMEM_AXI_AWCACHE),
        .IMEM_AXI_AWPROT (IMEM_AXI_AWPROT),
        .IMEM_AXI_AWQOS  (IMEM_AXI_AWQOS),
        .IMEM_AXI_AWVALID(IMEM_AXI_AWVALID),
        .IMEM_AXI_AWREADY(IMEM_AXI_AWREADY),
        .IMEM_AXI_WDATA  (IMEM_AXI_WDATA),
        .IMEM_AXI_WSTRB  (IMEM_AXI_WSTRB),
        .IMEM_AXI_WLAST  (IMEM_AXI_WLAST),
        .IMEM_AXI_WVALID (IMEM_AXI_WVALID),
        .IMEM_AXI_WREADY (IMEM_AXI_WREADY),
        .IMEM_AXI_BID    (IMEM_AXI_BID),
        .IMEM_AXI_BRESP  (IMEM_AXI_BRESP),
        .IMEM_AXI_BVALID (IMEM_AXI_BVALID),
        .IMEM_AXI_BREADY (IMEM_AXI_BREADY),
        .IMEM_AXI_ARID   (IMEM_AXI_ARID),
        .IMEM_AXI_ARADDR (IMEM_AXI_ARADDR),
        .IMEM_AXI_ARLEN  (IMEM_AXI_ARLEN),
        .IMEM_AXI_ARSIZE (IMEM_AXI_ARSIZE),
        .IMEM_AXI_ARBURST(IMEM_AXI_ARBURST),
        .IMEM_AXI_ARLOCK (IMEM_AXI_ARLOCK),
        .IMEM_AXI_ARCACHE(IMEM_AXI_ARCACHE),
        .IMEM_AXI_ARPROT (IMEM_AXI_ARPROT),
        .IMEM_AXI_ARQOS  (IMEM_AXI_ARQOS),
        .IMEM_AXI_ARVALID(IMEM_AXI_ARVALID),
        .IMEM_AXI_ARREADY(IMEM_AXI_ARREADY),
        .IMEM_AXI_RID    (IMEM_AXI_RID),
        .IMEM_AXI_RDATA  (IMEM_AXI_RDATA),
        .IMEM_AXI_RRESP  (IMEM_AXI_RRESP),
        .IMEM_AXI_RLAST  (IMEM_AXI_RLAST),
        .IMEM_AXI_RVALID (IMEM_AXI_RVALID),
        .IMEM_AXI_RREADY (IMEM_AXI_RREADY),
        .IMEM_AXI_RDATA_RAW          (IMEM_AXI_RDATA_RAW),
        .IMEM_AXI_RDATA_FIFO_HEAD    (IMEM_AXI_RDATA_FIFO_HEAD),
        .IMEM_AXI_RDATA_FIFO_NONEMPTY(IMEM_AXI_RDATA_FIFO_NONEMPTY),

        // DMEM_AXI_* 原生 AXI4-Full 数据存储器端口
        .DMEM_AXI_AWID   (DMEM_AXI_AWID),
        .DMEM_AXI_AWADDR (DMEM_AXI_AWADDR),
        .DMEM_AXI_AWLEN  (DMEM_AXI_AWLEN),
        .DMEM_AXI_AWSIZE (DMEM_AXI_AWSIZE),
        .DMEM_AXI_AWBURST(DMEM_AXI_AWBURST),
        .DMEM_AXI_AWLOCK (DMEM_AXI_AWLOCK),
        .DMEM_AXI_AWCACHE(DMEM_AXI_AWCACHE),
        .DMEM_AXI_AWPROT (DMEM_AXI_AWPROT),
        .DMEM_AXI_AWQOS  (DMEM_AXI_AWQOS),
        .DMEM_AXI_AWVALID(DMEM_AXI_AWVALID),
        .DMEM_AXI_AWREADY(DMEM_AXI_AWREADY),
        .DMEM_AXI_WDATA  (DMEM_AXI_WDATA),
        .DMEM_AXI_WSTRB  (DMEM_AXI_WSTRB),
        .DMEM_AXI_WLAST  (DMEM_AXI_WLAST),
        .DMEM_AXI_WVALID (DMEM_AXI_WVALID),
        .DMEM_AXI_WREADY (DMEM_AXI_WREADY),
        .DMEM_AXI_BID    (DMEM_AXI_BID),
        .DMEM_AXI_BRESP  (DMEM_AXI_BRESP),
        .DMEM_AXI_BVALID (DMEM_AXI_BVALID),
        .DMEM_AXI_BREADY (DMEM_AXI_BREADY),
        .DMEM_AXI_ARID   (DMEM_AXI_ARID),
        .DMEM_AXI_ARADDR (DMEM_AXI_ARADDR),
        .DMEM_AXI_ARLEN  (DMEM_AXI_ARLEN),
        .DMEM_AXI_ARSIZE (DMEM_AXI_ARSIZE),
        .DMEM_AXI_ARBURST(DMEM_AXI_ARBURST),
        .DMEM_AXI_ARLOCK (DMEM_AXI_ARLOCK),
        .DMEM_AXI_ARCACHE(DMEM_AXI_ARCACHE),
        .DMEM_AXI_ARPROT (DMEM_AXI_ARPROT),
        .DMEM_AXI_ARQOS  (DMEM_AXI_ARQOS),
        .DMEM_AXI_ARVALID(DMEM_AXI_ARVALID),
        .DMEM_AXI_ARREADY(DMEM_AXI_ARREADY),
        .DMEM_AXI_RID    (DMEM_AXI_RID),
        .DMEM_AXI_RDATA  (DMEM_AXI_RDATA),
        .DMEM_AXI_RRESP  (DMEM_AXI_RRESP),
        .DMEM_AXI_RLAST  (DMEM_AXI_RLAST),
        .DMEM_AXI_RVALID (DMEM_AXI_RVALID),
        .DMEM_AXI_RREADY (DMEM_AXI_RREADY),

        // OM0_AXI_* 连接 AXI2APB 桥，承载软件对 APB 外设窗口的读写访问
        .OM0_AXI_ACLK   (S_AXI_ACLK),
        .OM0_AXI_ARESETN(S_AXI_ARESETN),
        .OM0_AXI_AWID   (S_AXI_AWID),
        .OM0_AXI_AWADDR (S_AXI_AWADDR),
        .OM0_AXI_AWLEN  (S_AXI_AWLEN),
        .OM0_AXI_AWSIZE (S_AXI_AWSIZE),
        .OM0_AXI_AWBURST(S_AXI_AWBURST),
        .OM0_AXI_AWLOCK (S_AXI_AWLOCK),
        .OM0_AXI_AWCACHE(S_AXI_AWCACHE),
        .OM0_AXI_AWPROT (S_AXI_AWPROT),
        .OM0_AXI_AWQOS  (S_AXI_AWQOS),
        .OM0_AXI_AWVALID(S_AXI_AWVALID),
        .OM0_AXI_AWREADY(S_AXI_AWREADY),
        .OM0_AXI_WDATA  (S_AXI_WDATA),
        .OM0_AXI_WSTRB  (S_AXI_WSTRB),
        .OM0_AXI_WLAST  (S_AXI_WLAST),
        .OM0_AXI_WVALID (S_AXI_WVALID),
        .OM0_AXI_WREADY (S_AXI_WREADY),
        .OM0_AXI_BID    (S_AXI_BID),
        .OM0_AXI_BRESP  (S_AXI_BRESP),
        .OM0_AXI_BVALID (S_AXI_BVALID),
        .OM0_AXI_BREADY (S_AXI_BREADY),
        .OM0_AXI_ARID   (S_AXI_ARID),
        .OM0_AXI_ARADDR (S_AXI_ARADDR),
        .OM0_AXI_ARLEN  (S_AXI_ARLEN),
        .OM0_AXI_ARSIZE (S_AXI_ARSIZE),
        .OM0_AXI_ARBURST(S_AXI_ARBURST),
        .OM0_AXI_ARLOCK (S_AXI_ARLOCK),
        .OM0_AXI_ARCACHE(S_AXI_ARCACHE),
        .OM0_AXI_ARPROT (S_AXI_ARPROT),
        .OM0_AXI_ARQOS  (S_AXI_ARQOS),
        .OM0_AXI_ARVALID(S_AXI_ARVALID),
        .OM0_AXI_ARREADY(S_AXI_ARREADY),
        .OM0_AXI_RID    (S_AXI_RID),
        .OM0_AXI_RDATA  (S_AXI_RDATA),
        .OM0_AXI_RRESP  (S_AXI_RRESP),
        .OM0_AXI_RLAST  (S_AXI_RLAST),
        .OM0_AXI_RVALID (S_AXI_RVALID),
        .OM0_AXI_RREADY (S_AXI_RREADY),

        // OM1_AXI_* 连接 CLINT，从而允许软件读写本地中断和定时器寄存器
        .OM1_AXI_ACLK   (OM1_AXI_ACLK),
        .OM1_AXI_ARESETN(OM1_AXI_ARESETN),
        .OM1_AXI_AWID   (OM1_AXI_AWID),
        .OM1_AXI_AWADDR (OM1_AXI_AWADDR),
        .OM1_AXI_AWLEN  (OM1_AXI_AWLEN),
        .OM1_AXI_AWSIZE (OM1_AXI_AWSIZE),
        .OM1_AXI_AWBURST(OM1_AXI_AWBURST),
        .OM1_AXI_AWLOCK (OM1_AXI_AWLOCK),
        .OM1_AXI_AWCACHE(OM1_AXI_AWCACHE),
        .OM1_AXI_AWPROT (OM1_AXI_AWPROT),
        .OM1_AXI_AWQOS  (OM1_AXI_AWQOS),
        .OM1_AXI_AWVALID(OM1_AXI_AWVALID),
        .OM1_AXI_AWREADY(OM1_AXI_AWREADY),
        .OM1_AXI_WDATA  (OM1_AXI_WDATA),
        .OM1_AXI_WSTRB  (OM1_AXI_WSTRB),
        .OM1_AXI_WLAST  (OM1_AXI_WLAST),
        .OM1_AXI_WVALID (OM1_AXI_WVALID),
        .OM1_AXI_WREADY (OM1_AXI_WREADY),
        .OM1_AXI_BID    (OM1_AXI_BID),
        .OM1_AXI_BRESP  (OM1_AXI_BRESP),
        .OM1_AXI_BVALID (OM1_AXI_BVALID),
        .OM1_AXI_BREADY (OM1_AXI_BREADY),
        .OM1_AXI_ARID   (OM1_AXI_ARID),
        .OM1_AXI_ARADDR (OM1_AXI_ARADDR),
        .OM1_AXI_ARLEN  (OM1_AXI_ARLEN),
        .OM1_AXI_ARSIZE (OM1_AXI_ARSIZE),
        .OM1_AXI_ARBURST(OM1_AXI_ARBURST),
        .OM1_AXI_ARLOCK (OM1_AXI_ARLOCK),
        .OM1_AXI_ARCACHE(OM1_AXI_ARCACHE),
        .OM1_AXI_ARPROT (OM1_AXI_ARPROT),
        .OM1_AXI_ARQOS  (OM1_AXI_ARQOS),
        .OM1_AXI_ARVALID(OM1_AXI_ARVALID),
        .OM1_AXI_ARREADY(OM1_AXI_ARREADY),
        .OM1_AXI_RID    (OM1_AXI_RID),
        .OM1_AXI_RDATA  (OM1_AXI_RDATA),
        .OM1_AXI_RRESP  (OM1_AXI_RRESP),
        .OM1_AXI_RLAST  (OM1_AXI_RLAST),
        .OM1_AXI_RVALID (OM1_AXI_RVALID),
        .OM1_AXI_RREADY (OM1_AXI_RREADY),

        // OM2_AXI_* 连接 PLIC，从而允许软件读写外部中断控制寄存器
        .OM2_AXI_ACLK   (OM2_AXI_ACLK),
        .OM2_AXI_ARESETN(OM2_AXI_ARESETN),
        .OM2_AXI_AWID   (OM2_AXI_AWID),
        .OM2_AXI_AWADDR (OM2_AXI_AWADDR),
        .OM2_AXI_AWLEN  (OM2_AXI_AWLEN),
        .OM2_AXI_AWSIZE (OM2_AXI_AWSIZE),
        .OM2_AXI_AWBURST(OM2_AXI_AWBURST),
        .OM2_AXI_AWLOCK (OM2_AXI_AWLOCK),
        .OM2_AXI_AWCACHE(OM2_AXI_AWCACHE),
        .OM2_AXI_AWPROT (OM2_AXI_AWPROT),
        .OM2_AXI_AWQOS  (OM2_AXI_AWQOS),
        .OM2_AXI_AWVALID(OM2_AXI_AWVALID),
        .OM2_AXI_AWREADY(OM2_AXI_AWREADY),
        .OM2_AXI_WDATA  (OM2_AXI_WDATA),
        .OM2_AXI_WSTRB  (OM2_AXI_WSTRB),
        .OM2_AXI_WLAST  (OM2_AXI_WLAST),
        .OM2_AXI_WVALID (OM2_AXI_WVALID),
        .OM2_AXI_WREADY (OM2_AXI_WREADY),
        .OM2_AXI_BID    (OM2_AXI_BID),
        .OM2_AXI_BRESP  (OM2_AXI_BRESP),
        .OM2_AXI_BVALID (OM2_AXI_BVALID),
        .OM2_AXI_BREADY (OM2_AXI_BREADY),
        .OM2_AXI_ARID   (OM2_AXI_ARID),
        .OM2_AXI_ARADDR (OM2_AXI_ARADDR),
        .OM2_AXI_ARLEN  (OM2_AXI_ARLEN),
        .OM2_AXI_ARSIZE (OM2_AXI_ARSIZE),
        .OM2_AXI_ARBURST(OM2_AXI_ARBURST),
        .OM2_AXI_ARLOCK (OM2_AXI_ARLOCK),
        .OM2_AXI_ARCACHE(OM2_AXI_ARCACHE),
        .OM2_AXI_ARPROT (OM2_AXI_ARPROT),
        .OM2_AXI_ARQOS  (OM2_AXI_ARQOS),
        .OM2_AXI_ARVALID(OM2_AXI_ARVALID),
        .OM2_AXI_ARREADY(OM2_AXI_ARREADY),
        .OM2_AXI_RID    (OM2_AXI_RID),
        .OM2_AXI_RDATA  (OM2_AXI_RDATA),
        .OM2_AXI_RRESP  (OM2_AXI_RRESP),
        .OM2_AXI_RLAST  (OM2_AXI_RLAST),
        .OM2_AXI_RVALID (OM2_AXI_RVALID),
        .OM2_AXI_RREADY (OM2_AXI_RREADY),

    // 此片上系统变体没有调试模块 AXI-Lite 从端，所有调试从端到主端的输入都绑定为确定且不接收的值
    // 互连地址译码不能留下 Z 或 X，也不能接收指向无法返回响应的调试窗口 AR 请求
        .DM_AXI_AWID   (),
        .DM_AXI_AWADDR (),
        .DM_AXI_AWLEN  (),
        .DM_AXI_AWSIZE (),
        .DM_AXI_AWBURST(),
        .DM_AXI_AWLOCK (),
        .DM_AXI_AWCACHE(),
        .DM_AXI_AWPROT (),
        .DM_AXI_AWQOS  (),
        .DM_AXI_AWVALID(),
        .DM_AXI_AWREADY(1'b0),
        .DM_AXI_WDATA  (),
        .DM_AXI_WSTRB  (),
        .DM_AXI_WLAST  (),
        .DM_AXI_WVALID (),
        .DM_AXI_WREADY (1'b0),
        .DM_AXI_BID    ('0),
        .DM_AXI_BRESP  (2'b00),
        .DM_AXI_BVALID (1'b0),
        .DM_AXI_BREADY (),
        .DM_AXI_ARID   (),
        .DM_AXI_ARADDR (),
        .DM_AXI_ARLEN  (),
        .DM_AXI_ARSIZE (),
        .DM_AXI_ARBURST(),
        .DM_AXI_ARLOCK (),
        .DM_AXI_ARCACHE(),
        .DM_AXI_ARPROT (),
        .DM_AXI_ARQOS  (),
        .DM_AXI_ARVALID(),
        .DM_AXI_ARREADY(1'b0),
        .DM_AXI_RID    ('0),
        .DM_AXI_RDATA  ('0),
        .DM_AXI_RRESP  (2'b00),
        .DM_AXI_RLAST  (1'b1),
        .DM_AXI_RVALID (1'b0),
        .DM_AXI_RREADY ()
    );

    // u_imem 提供指令存储器；REGISTER_RDATA 固定关闭以维持既有取指读延迟
    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH        (`ITCM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .INIT_MEM          (INIT_ITCM),
        .INIT_FILE         (ITCM_INIT_FILE),
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`ITCM_ADDR_WIDTH),
        .REGISTER_RDATA    (1'b0)
    ) u_imem (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID   (IMEM_AXI_AWID),
        .S_AXI_AWADDR (IMEM_AXI_AWADDR[`ITCM_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (IMEM_AXI_AWLEN),
        .S_AXI_AWSIZE (IMEM_AXI_AWSIZE),
        .S_AXI_AWBURST(IMEM_AXI_AWBURST),
        .S_AXI_AWLOCK (IMEM_AXI_AWLOCK),
        .S_AXI_AWCACHE(IMEM_AXI_AWCACHE),
        .S_AXI_AWPROT (IMEM_AXI_AWPROT),
        .S_AXI_AWQOS  (IMEM_AXI_AWQOS),
        .S_AXI_AWVALID(IMEM_AXI_AWVALID),
        .S_AXI_AWREADY(IMEM_AXI_AWREADY),
        .S_AXI_WDATA  (IMEM_AXI_WDATA),
        .S_AXI_WSTRB  (IMEM_AXI_WSTRB),
        .S_AXI_WLAST  (IMEM_AXI_WLAST),
        .S_AXI_WVALID (IMEM_AXI_WVALID),
        .S_AXI_WREADY (IMEM_AXI_WREADY),
        .S_AXI_BID    (IMEM_AXI_BID),
        .S_AXI_BRESP  (IMEM_AXI_BRESP),
        .S_AXI_BVALID (IMEM_AXI_BVALID),
        .S_AXI_BREADY (IMEM_AXI_BREADY),
        .S_AXI_ARID   (IMEM_AXI_ARID),
        .S_AXI_ARADDR (IMEM_AXI_ARADDR[`ITCM_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (IMEM_AXI_ARLEN),
        .S_AXI_ARSIZE (IMEM_AXI_ARSIZE),
        .S_AXI_ARBURST(IMEM_AXI_ARBURST),
        .S_AXI_ARLOCK (IMEM_AXI_ARLOCK),
        .S_AXI_ARCACHE(IMEM_AXI_ARCACHE),
        .S_AXI_ARPROT (IMEM_AXI_ARPROT),
        .S_AXI_ARQOS  (IMEM_AXI_ARQOS),
        .S_AXI_ARVALID(IMEM_AXI_ARVALID),
        .S_AXI_ARREADY(IMEM_AXI_ARREADY),
        .S_AXI_RID    (IMEM_AXI_RID),
        .S_AXI_RDATA  (IMEM_AXI_RDATA),
        .S_AXI_RRESP  (IMEM_AXI_RRESP),
        .S_AXI_RLAST  (IMEM_AXI_RLAST),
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
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`DTCM_ADDR_WIDTH),
        .REGISTER_RDATA    (DTCM_REGISTER_RDATA)
    ) u_dmem (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID   (DMEM_AXI_AWID),
        .S_AXI_AWADDR (DMEM_AXI_AWADDR[`DTCM_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (DMEM_AXI_AWLEN),
        .S_AXI_AWSIZE (DMEM_AXI_AWSIZE),
        .S_AXI_AWBURST(DMEM_AXI_AWBURST),
        .S_AXI_AWLOCK (DMEM_AXI_AWLOCK),
        .S_AXI_AWCACHE(DMEM_AXI_AWCACHE),
        .S_AXI_AWPROT (DMEM_AXI_AWPROT),
        .S_AXI_AWQOS  (DMEM_AXI_AWQOS),
        .S_AXI_AWVALID(DMEM_AXI_AWVALID),
        .S_AXI_AWREADY(DMEM_AXI_AWREADY),
        .S_AXI_WDATA  (DMEM_AXI_WDATA),
        .S_AXI_WSTRB  (DMEM_AXI_WSTRB),
        .S_AXI_WLAST  (DMEM_AXI_WLAST),
        .S_AXI_WVALID (DMEM_AXI_WVALID),
        .S_AXI_WREADY (DMEM_AXI_WREADY),
        .S_AXI_BID    (DMEM_AXI_BID),
        .S_AXI_BRESP  (DMEM_AXI_BRESP),
        .S_AXI_BVALID (DMEM_AXI_BVALID),
        .S_AXI_BREADY (DMEM_AXI_BREADY),
        .S_AXI_ARID   (DMEM_AXI_ARID),
        .S_AXI_ARADDR (DMEM_AXI_ARADDR[`DTCM_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (DMEM_AXI_ARLEN),
        .S_AXI_ARSIZE (DMEM_AXI_ARSIZE),
        .S_AXI_ARBURST(DMEM_AXI_ARBURST),
        .S_AXI_ARLOCK (DMEM_AXI_ARLOCK),
        .S_AXI_ARCACHE(DMEM_AXI_ARCACHE),
        .S_AXI_ARPROT (DMEM_AXI_ARPROT),
        .S_AXI_ARQOS  (DMEM_AXI_ARQOS),
        .S_AXI_ARVALID(DMEM_AXI_ARVALID),
        .S_AXI_ARREADY(DMEM_AXI_ARREADY),
        .S_AXI_RID    (DMEM_AXI_RID),
        .S_AXI_RDATA  (DMEM_AXI_RDATA),
        .S_AXI_RRESP  (DMEM_AXI_RRESP),
        .S_AXI_RLAST  (DMEM_AXI_RLAST),
        .S_AXI_RVALID (DMEM_AXI_RVALID),
        .S_AXI_RREADY (DMEM_AXI_RREADY),
        .S_AXI_RDATA_RAW          (DMEM_AXI_RDATA_RAW),
        .S_AXI_RDATA_FIFO_HEAD    (DMEM_AXI_RDATA_FIFO_HEAD),
        .S_AXI_RDATA_FIFO_NONEMPTY(DMEM_AXI_RDATA_FIFO_NONEMPTY)
    );

endmodule
