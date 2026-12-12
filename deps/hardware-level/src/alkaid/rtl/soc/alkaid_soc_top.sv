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
// 本模块将 hart complex、片上存储、AXI4-Full 互连与 APB 外设组合为单时钟域系统。
// 每个 hart 的私有 L1 和 CLINT 都封装在 core_top 内；SoC 层只保留跨 hart 仲裁、
// 数据一致性管理、互连乒乓级以及共享存储/外设。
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
    // 互连入口功能独立于 core_top 内的 L1；当 L0STAGES=0 时，M0/M1 保持直接传输。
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
    // Dual-hart instruction requests must not serialize on every hit.  Each
    // hart therefore owns a read-only cache before the shared miss arbiter;
    // only refill traffic consumes the single IMEM AXI port.
    parameter bit ENABLE_DUAL_PRIVATE_ICACHE = 1'b1,
    parameter int DUAL_PRIVATE_ICACHE_ENTRIES = `ICACHE_ENTRIES,
    parameter int DUAL_PRIVATE_ICACHE_WAYS = `ICACHE_WAYS,
    parameter int DUAL_PRIVATE_ICACHE_OUTSTANDING_DEPTH =
        `ICACHE_OUTSTANDING_DEPTH,
    // The LSU hot cache is instantiated inside each core and is the default
    // private L1 D-cache. This optional second private write-through level in
    // core_top remains available for experiments and is disabled by default.
    parameter bit ENABLE_DUAL_PRIVATE_DCACHE = `ENABLE_DCACHE,
    parameter int DUAL_PRIVATE_DCACHE_ENTRIES = `DCACHE_ENTRIES,
    parameter int DUAL_PRIVATE_DCACHE_WAYS = `DCACHE_WAYS,
    // The current LSU consumes load responses in issue order without IDs.
    // The private D-cache response FIFO therefore returns hits and refills in
    // request order even when more than one read is unfinished downstream.
    parameter int DUAL_PRIVATE_DCACHE_OUTSTANDING_DEPTH =
        `DCACHE_OUTSTANDING_DEPTH,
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
    wire C0_D_AXI_R_UNIQUE;
    wire C1_D_AXI_R_UNIQUE;
    wire core0_dcache_snp_req_valid;
    wire [`BUS_ADDR_WIDTH-1:0] core0_dcache_snp_req_addr;
    wire core0_dcache_snp_req_is_unique;
    wire core0_dcache_snp_req_ready;
    wire core0_dcache_snp_rsp_valid;
    wire core0_dcache_snp_rsp_has_data;
    wire [`BUS_DATA_WIDTH-1:0] core0_dcache_snp_rsp_data;
    wire [2:0] core0_dcache_snp_rsp_resp;
    wire core0_dcache_snp_rsp_ready;
    wire core1_dcache_snp_req_valid;
    wire [`BUS_ADDR_WIDTH-1:0] core1_dcache_snp_req_addr;
    wire core1_dcache_snp_req_is_unique;
    wire core1_dcache_snp_req_ready;
    wire core1_dcache_snp_rsp_valid;
    wire core1_dcache_snp_rsp_has_data;
    wire [`BUS_DATA_WIDTH-1:0] core1_dcache_snp_rsp_data;
    wire [2:0] core1_dcache_snp_rsp_resp;
    wire core1_dcache_snp_rsp_ready;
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

    // Hart0 core_top owns the shared CLINT MMIO bank and exposes only the
    // inter-hart timer/software interrupt vectors at the SoC boundary.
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
    // core_top 通过原生 M0/M1 AXI4-Full 端口连接 SoC 仲裁/一致性边界。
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
        .CLINT_HART_COUNT      (HART_COUNT),
        .CLINT_MMIO_OWNER      (1'b1),
        .ENABLE_L1_ICACHE      ((HART_COUNT == 1) ? ENABLE_ICACHE :
                                ENABLE_DUAL_PRIVATE_ICACHE),
        .L1_ICACHE_ENTRIES     ((HART_COUNT == 1) ? ICACHE_ENTRIES :
                                DUAL_PRIVATE_ICACHE_ENTRIES),
        .L1_ICACHE_WAYS        ((HART_COUNT == 1) ? ICACHE_WAYS :
                                DUAL_PRIVATE_ICACHE_WAYS),
        .L1_ICACHE_OUTSTANDING_DEPTH(
            (HART_COUNT == 1) ? ICACHE_OUTSTANDING_DEPTH :
                                DUAL_PRIVATE_ICACHE_OUTSTANDING_DEPTH),
        .L1_ICACHE_PREFETCH    (ICACHE_PREFETCH),
        .ENABLE_L1_DCACHE      ((HART_COUNT == 1) ? ENABLE_DCACHE :
                                ENABLE_DUAL_PRIVATE_DCACHE),
        .ENABLE_DCACHE_WRITE_BACK((HART_COUNT > 1) && ENABLE_DUAL_PRIVATE_DCACHE),
        .L1_DCACHE_ENTRIES     ((HART_COUNT == 1) ? DCACHE_ENTRIES :
                                DUAL_PRIVATE_DCACHE_ENTRIES),
        .L1_DCACHE_WAYS        ((HART_COUNT == 1) ? DCACHE_WAYS :
                                DUAL_PRIVATE_DCACHE_WAYS),
        .L1_DCACHE_OUTSTANDING_DEPTH(
            (HART_COUNT == 1) ? DCACHE_OUTSTANDING_DEPTH :
                                DUAL_PRIVATE_DCACHE_OUTSTANDING_DEPTH),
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
        .clint_ext_int_req_i   (clint_ext_int_req),
        .clint_timer_irq_i     (1'b0),
        .clint_soft_irq_i      (1'b0),
        .clint_timer_irq_vec_o (clint_timer_irq),
        .clint_soft_irq_vec_o  (clint_soft_irq),
        .S_CLINT_AXI_ACLK      (OM1_AXI_ACLK),
        .S_CLINT_AXI_ARESETN   (OM1_AXI_ARESETN),
        .S_CLINT_AXI_AWID      (OM1_AXI_AWID),
        .S_CLINT_AXI_AWADDR    (OM1_AXI_AWADDR[
                                    `CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_CLINT_AXI_AWLEN     (OM1_AXI_AWLEN),
        .S_CLINT_AXI_AWSIZE    (OM1_AXI_AWSIZE),
        .S_CLINT_AXI_AWBURST   (OM1_AXI_AWBURST),
        .S_CLINT_AXI_AWLOCK    (OM1_AXI_AWLOCK),
        .S_CLINT_AXI_AWCACHE   (OM1_AXI_AWCACHE),
        .S_CLINT_AXI_AWPROT    (OM1_AXI_AWPROT),
        .S_CLINT_AXI_AWQOS     (OM1_AXI_AWQOS),
        .S_CLINT_AXI_AWVALID   (OM1_AXI_AWVALID),
        .S_CLINT_AXI_AWREADY   (OM1_AXI_AWREADY),
        .S_CLINT_AXI_WDATA     (OM1_AXI_WDATA),
        .S_CLINT_AXI_WSTRB     (OM1_AXI_WSTRB),
        .S_CLINT_AXI_WLAST     (OM1_AXI_WLAST),
        .S_CLINT_AXI_WVALID    (OM1_AXI_WVALID),
        .S_CLINT_AXI_WREADY    (OM1_AXI_WREADY),
        .S_CLINT_AXI_BID       (OM1_AXI_BID),
        .S_CLINT_AXI_BRESP     (OM1_AXI_BRESP),
        .S_CLINT_AXI_BVALID    (OM1_AXI_BVALID),
        .S_CLINT_AXI_BREADY    (OM1_AXI_BREADY),
        .S_CLINT_AXI_ARID      (OM1_AXI_ARID),
        .S_CLINT_AXI_ARADDR    (OM1_AXI_ARADDR[
                                    `CLINT_AXI_ADDR_WIDTH-1:0]),
        .S_CLINT_AXI_ARLEN     (OM1_AXI_ARLEN),
        .S_CLINT_AXI_ARSIZE    (OM1_AXI_ARSIZE),
        .S_CLINT_AXI_ARBURST   (OM1_AXI_ARBURST),
        .S_CLINT_AXI_ARLOCK    (OM1_AXI_ARLOCK),
        .S_CLINT_AXI_ARCACHE   (OM1_AXI_ARCACHE),
        .S_CLINT_AXI_ARPROT    (OM1_AXI_ARPROT),
        .S_CLINT_AXI_ARQOS     (OM1_AXI_ARQOS),
        .S_CLINT_AXI_ARVALID   (OM1_AXI_ARVALID),
        .S_CLINT_AXI_ARREADY   (OM1_AXI_ARREADY),
        .S_CLINT_AXI_RID       (OM1_AXI_RID),
        .S_CLINT_AXI_RDATA     (OM1_AXI_RDATA),
        .S_CLINT_AXI_RRESP     (OM1_AXI_RRESP),
        .S_CLINT_AXI_RLAST     (OM1_AXI_RLAST),
        .S_CLINT_AXI_RVALID    (OM1_AXI_RVALID),
        .S_CLINT_AXI_RREADY    (OM1_AXI_RREADY),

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
        .M1_AXI_RREADY (C0_D_AXI_RREADY),
        .M1_AXI_R_UNIQUE(C0_D_AXI_R_UNIQUE),
        .dcache_snp_req_valid_i(core0_dcache_snp_req_valid),
        .dcache_snp_req_addr_i(core0_dcache_snp_req_addr),
        .dcache_snp_req_is_unique_i(core0_dcache_snp_req_is_unique),
        .dcache_snp_req_ready_o(core0_dcache_snp_req_ready),
        .dcache_snp_rsp_valid_o(core0_dcache_snp_rsp_valid),
        .dcache_snp_rsp_has_data_o(core0_dcache_snp_rsp_has_data),
        .dcache_snp_rsp_data_o(core0_dcache_snp_rsp_data),
        .dcache_snp_rsp_resp_o(core0_dcache_snp_rsp_resp),
        .dcache_snp_rsp_ready_i(core0_dcache_snp_rsp_ready)
    );

    generate
        if (HART_COUNT == 1) begin : gen_single_hart_fabric
            assign core0_lsu_snoop_valid = 1'b0;
            assign core0_lsu_snoop_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign core1_lsu_snoop_valid = 1'b0;
            assign core1_lsu_snoop_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign C0_D_AXI_R_UNIQUE = 1'b1;
            assign C1_D_AXI_R_UNIQUE = 1'b1;
            assign core0_dcache_snp_req_valid = 1'b0;
            assign core0_dcache_snp_req_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign core0_dcache_snp_req_is_unique = 1'b0;
            assign core0_dcache_snp_rsp_ready = 1'b1;
            assign core1_dcache_snp_req_valid = 1'b0;
            assign core1_dcache_snp_req_addr = {`BUS_ADDR_WIDTH{1'b0}};
            assign core1_dcache_snp_req_is_unique = 1'b0;
            assign core1_dcache_snp_rsp_ready = 1'b1;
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
                .ENABLE_L1_ICACHE(ENABLE_DUAL_PRIVATE_ICACHE),
                .L1_ICACHE_ENTRIES(DUAL_PRIVATE_ICACHE_ENTRIES),
                .L1_ICACHE_WAYS(DUAL_PRIVATE_ICACHE_WAYS),
                .L1_ICACHE_OUTSTANDING_DEPTH(
                    DUAL_PRIVATE_ICACHE_OUTSTANDING_DEPTH),
                .L1_ICACHE_PREFETCH(ICACHE_PREFETCH),
                .ENABLE_L1_DCACHE(ENABLE_DUAL_PRIVATE_DCACHE),
                .ENABLE_DCACHE_WRITE_BACK(ENABLE_DUAL_PRIVATE_DCACHE),
                .L1_DCACHE_ENTRIES(DUAL_PRIVATE_DCACHE_ENTRIES),
                .L1_DCACHE_WAYS(DUAL_PRIVATE_DCACHE_WAYS),
                .L1_DCACHE_OUTSTANDING_DEPTH(
                    DUAL_PRIVATE_DCACHE_OUTSTANDING_DEPTH),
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
                .D_AXI_RREADY(C1_D_AXI_RREADY),
                .D_AXI_R_UNIQUE(C1_D_AXI_R_UNIQUE),
                .dcache_snp_req_valid_i(core1_dcache_snp_req_valid),
                .dcache_snp_req_addr_i(core1_dcache_snp_req_addr),
                .dcache_snp_req_is_unique_i(core1_dcache_snp_req_is_unique),
                .dcache_snp_req_ready_o(core1_dcache_snp_req_ready),
                .dcache_snp_rsp_valid_o(core1_dcache_snp_rsp_valid),
                .dcache_snp_rsp_has_data_o(core1_dcache_snp_rsp_has_data),
                .dcache_snp_rsp_data_o(core1_dcache_snp_rsp_data),
                .dcache_snp_rsp_resp_o(core1_dcache_snp_rsp_resp),
                .dcache_snp_rsp_ready_i(core1_dcache_snp_rsp_ready)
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

            axi_dual_read_arbiter #(
                .ID_WIDTH(`BUS_ID_WIDTH), .ADDR_WIDTH(`BUS_ADDR_WIDTH),
                .DATA_WIDTH(`BUS_DATA_WIDTH)
            ) u_instruction_arbiter (
                .clk(clk), .rst_n(rst_n),
                .S_AXI_ARID(core_i_arid),
                .S_AXI_ARADDR(core_i_araddr),
                .S_AXI_ARLEN(core_i_arlen),
                .S_AXI_ARSIZE(core_i_arsize),
                .S_AXI_ARBURST(core_i_arburst),
                .S_AXI_ARLOCK(core_i_arlock),
                .S_AXI_ARCACHE(core_i_arcache),
                .S_AXI_ARPROT(core_i_arprot),
                .S_AXI_ARQOS(core_i_arqos),
                .S_AXI_ARVALID(core_i_arvalid),
                .S_AXI_ARREADY(core_i_arready),
                .S_AXI_RID(core_i_rid),
                .S_AXI_RDATA(core_i_rdata),
                .S_AXI_RRESP(core_i_rresp),
                .S_AXI_RLAST(core_i_rlast),
                .S_AXI_RVALID(core_i_rvalid),
                .S_AXI_RREADY(core_i_rready),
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

            // Standard 6-channel AMBA CHI (Issue E/F subset) RN-F <-> HN-F fabric
            // connecting Hart 0 and Hart 1 to the shared downstream AXI4 interconnect.
            logic                                    rn0_txreq_flitpend;
            logic                                    rn0_txreq_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txreq_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txreq_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_txreq_txnid;
            logic [chi_pkg::p_chi_req_op_w-1:0]      rn0_txreq_opcode;
            logic [`BUS_ADDR_WIDTH-1:0]              rn0_txreq_addr;
            logic [chi_pkg::p_chi_size_w-1:0]        rn0_txreq_size;
            logic                                    rn0_txreq_excl;
            logic [chi_pkg::p_chi_order_w-1:0]       rn0_txreq_order;
            logic                                    rn0_txreq_snpattr;
            logic [chi_pkg::p_chi_memattr_w-1:0]     rn0_txreq_memattr;
            logic                                    rn0_txreq_expcompack;
            logic                                    rn0_txreq_lcrdv;

            logic                                    rn0_txrsp_flitpend;
            logic                                    rn0_txrsp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txrsp_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txrsp_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_txrsp_txnid;
            logic [chi_pkg::p_chi_rsp_op_w-1:0]      rn0_txrsp_opcode;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn0_txrsp_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn0_txrsp_resperr;
            logic                                    rn0_txrsp_lcrdv;

            logic                                    rn0_txdat_flitpend;
            logic                                    rn0_txdat_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txdat_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_txdat_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_txdat_txnid;
            logic [chi_pkg::p_chi_dat_op_w-1:0]      rn0_txdat_opcode;
            logic [`BUS_DATA_WIDTH-1:0]              rn0_txdat_data;
            logic [(`BUS_DATA_WIDTH/8)-1:0]          rn0_txdat_be;
            logic [chi_pkg::p_chi_dataid_w-1:0]      rn0_txdat_dataid;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn0_txdat_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn0_txdat_resperr;
            logic                                    rn0_txdat_lcrdv;

            logic                                    rn0_rxrsp_flitpend;
            logic                                    rn0_rxrsp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_rxrsp_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_rxrsp_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_rxrsp_txnid;
            logic [chi_pkg::p_chi_rsp_op_w-1:0]      rn0_rxrsp_opcode;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn0_rxrsp_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn0_rxrsp_resperr;
            logic [chi_pkg::p_chi_dbid_w-1:0]        rn0_rxrsp_dbid;
            logic                                    rn0_rxrsp_lcrdv;

            logic                                    rn0_rxdat_flitpend;
            logic                                    rn0_rxdat_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_rxdat_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_rxdat_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_rxdat_txnid;
            logic [chi_pkg::p_chi_dat_op_w-1:0]      rn0_rxdat_opcode;
            logic [`BUS_DATA_WIDTH-1:0]              rn0_rxdat_data;
            logic [(`BUS_DATA_WIDTH/8)-1:0]          rn0_rxdat_be;
            logic [chi_pkg::p_chi_dataid_w-1:0]      rn0_rxdat_dataid;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn0_rxdat_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn0_rxdat_resperr;
            logic                                    rn0_rxdat_lcrdv;

            logic                                    rn0_rxsnp_flitpend;
            logic                                    rn0_rxsnp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn0_rxsnp_srcid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn0_rxsnp_txnid;
            logic [chi_pkg::p_chi_snp_op_w-1:0]      rn0_rxsnp_opcode;
            logic [`BUS_ADDR_WIDTH-1:0]              rn0_rxsnp_addr;
            logic                                    rn0_rxsnp_rettosrc;
            logic                                    rn0_rxsnp_lcrdv;

            logic                                    rn1_txreq_flitpend;
            logic                                    rn1_txreq_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txreq_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txreq_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_txreq_txnid;
            logic [chi_pkg::p_chi_req_op_w-1:0]      rn1_txreq_opcode;
            logic [`BUS_ADDR_WIDTH-1:0]              rn1_txreq_addr;
            logic [chi_pkg::p_chi_size_w-1:0]        rn1_txreq_size;
            logic                                    rn1_txreq_excl;
            logic [chi_pkg::p_chi_order_w-1:0]       rn1_txreq_order;
            logic                                    rn1_txreq_snpattr;
            logic [chi_pkg::p_chi_memattr_w-1:0]     rn1_txreq_memattr;
            logic                                    rn1_txreq_expcompack;
            logic                                    rn1_txreq_lcrdv;

            logic                                    rn1_txrsp_flitpend;
            logic                                    rn1_txrsp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txrsp_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txrsp_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_txrsp_txnid;
            logic [chi_pkg::p_chi_rsp_op_w-1:0]      rn1_txrsp_opcode;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn1_txrsp_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn1_txrsp_resperr;
            logic                                    rn1_txrsp_lcrdv;

            logic                                    rn1_txdat_flitpend;
            logic                                    rn1_txdat_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txdat_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_txdat_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_txdat_txnid;
            logic [chi_pkg::p_chi_dat_op_w-1:0]      rn1_txdat_opcode;
            logic [`BUS_DATA_WIDTH-1:0]              rn1_txdat_data;
            logic [(`BUS_DATA_WIDTH/8)-1:0]          rn1_txdat_be;
            logic [chi_pkg::p_chi_dataid_w-1:0]      rn1_txdat_dataid;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn1_txdat_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn1_txdat_resperr;
            logic                                    rn1_txdat_lcrdv;

            logic                                    rn1_rxrsp_flitpend;
            logic                                    rn1_rxrsp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_rxrsp_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_rxrsp_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_rxrsp_txnid;
            logic [chi_pkg::p_chi_rsp_op_w-1:0]      rn1_rxrsp_opcode;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn1_rxrsp_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn1_rxrsp_resperr;
            logic [chi_pkg::p_chi_dbid_w-1:0]        rn1_rxrsp_dbid;
            logic                                    rn1_rxrsp_lcrdv;

            logic                                    rn1_rxdat_flitpend;
            logic                                    rn1_rxdat_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_rxdat_srcid;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_rxdat_tgtid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_rxdat_txnid;
            logic [chi_pkg::p_chi_dat_op_w-1:0]      rn1_rxdat_opcode;
            logic [`BUS_DATA_WIDTH-1:0]              rn1_rxdat_data;
            logic [(`BUS_DATA_WIDTH/8)-1:0]          rn1_rxdat_be;
            logic [chi_pkg::p_chi_dataid_w-1:0]      rn1_rxdat_dataid;
            logic [chi_pkg::p_chi_resp_w-1:0]        rn1_rxdat_resp;
            logic [chi_pkg::p_chi_resperr_w-1:0]     rn1_rxdat_resperr;
            logic                                    rn1_rxdat_lcrdv;

            logic                                    rn1_rxsnp_flitpend;
            logic                                    rn1_rxsnp_flitv;
            logic [chi_pkg::p_chi_node_id_w-1:0]     rn1_rxsnp_srcid;
            logic [chi_pkg::p_chi_txn_id_w-1:0]      rn1_rxsnp_txnid;
            logic [chi_pkg::p_chi_snp_op_w-1:0]      rn1_rxsnp_opcode;
            logic [`BUS_ADDR_WIDTH-1:0]              rn1_rxsnp_addr;
            logic                                    rn1_rxsnp_rettosrc;
            logic                                    rn1_rxsnp_lcrdv;

            chi_rnf_axi_bridge #(
                .p_id_w   (`BUS_ID_WIDTH),
                .p_addr_w (`BUS_ADDR_WIDTH),
                .p_data_w (`BUS_DATA_WIDTH),
                .p_node_id(chi_pkg::p_node_rn0),
                .p_hnf_id (chi_pkg::p_node_hnf),
                .p_enable_writeback(ENABLE_DUAL_PRIVATE_DCACHE)
            ) u_chi_rnf_hart0 (
                .clk(clk), .rst_n(rst_n),
                .i_s_axi_awid(C0_D_AXI_AWID), .i_s_axi_awaddr(C0_D_AXI_AWADDR),
                .i_s_axi_awlen(C0_D_AXI_AWLEN), .i_s_axi_awsize(C0_D_AXI_AWSIZE),
                .i_s_axi_awburst(C0_D_AXI_AWBURST), .i_s_axi_awlock(C0_D_AXI_AWLOCK),
                .i_s_axi_awcache(C0_D_AXI_AWCACHE), .i_s_axi_awprot(C0_D_AXI_AWPROT),
                .i_s_axi_awqos(C0_D_AXI_AWQOS), .i_s_axi_awatop(C0_D_AXI_AWATOP),
                .i_s_axi_awvalid(C0_D_AXI_AWVALID), .o_s_axi_awready(C0_D_AXI_AWREADY),
                .i_s_axi_wdata(C0_D_AXI_WDATA), .i_s_axi_wstrb(C0_D_AXI_WSTRB),
                .i_s_axi_wlast(C0_D_AXI_WLAST), .i_s_axi_wvalid(C0_D_AXI_WVALID),
                .o_s_axi_wready(C0_D_AXI_WREADY), .o_s_axi_bid(C0_D_AXI_BID),
                .o_s_axi_bresp(C0_D_AXI_BRESP), .o_s_axi_bvalid(C0_D_AXI_BVALID),
                .i_s_axi_bready(C0_D_AXI_BREADY), .i_s_axi_arid(C0_D_AXI_ARID),
                .i_s_axi_araddr(C0_D_AXI_ARADDR), .i_s_axi_arlen(C0_D_AXI_ARLEN),
                .i_s_axi_arsize(C0_D_AXI_ARSIZE), .i_s_axi_arburst(C0_D_AXI_ARBURST),
                .i_s_axi_arlock(C0_D_AXI_ARLOCK), .i_s_axi_arcache(C0_D_AXI_ARCACHE),
                .i_s_axi_arprot(C0_D_AXI_ARPROT), .i_s_axi_arqos(C0_D_AXI_ARQOS),
                .i_s_axi_aratop(C0_D_AXI_ARATOP), .i_s_axi_arvalid(C0_D_AXI_ARVALID),
                .o_s_axi_arready(C0_D_AXI_ARREADY), .o_s_axi_rid(C0_D_AXI_RID),
                .o_s_axi_rdata(C0_D_AXI_RDATA), .o_s_axi_rresp(C0_D_AXI_RRESP),
                .o_s_axi_rlast(C0_D_AXI_RLAST), .o_s_axi_rvalid(C0_D_AXI_RVALID),
                .i_s_axi_rready(C0_D_AXI_RREADY),
                .o_s_axi_r_unique(C0_D_AXI_R_UNIQUE),
                .o_snoop_invalidate_valid(core0_lsu_snoop_valid),
                .o_snoop_invalidate_addr(core0_lsu_snoop_addr),
                .o_dcache_snp_req_valid(core0_dcache_snp_req_valid),
                .o_dcache_snp_req_addr(core0_dcache_snp_req_addr),
                .o_dcache_snp_req_is_unique(core0_dcache_snp_req_is_unique),
                .i_dcache_snp_req_ready(core0_dcache_snp_req_ready),
                .i_dcache_snp_rsp_valid(core0_dcache_snp_rsp_valid),
                .i_dcache_snp_rsp_has_data(core0_dcache_snp_rsp_has_data),
                .i_dcache_snp_rsp_data(core0_dcache_snp_rsp_data),
                .i_dcache_snp_rsp_resp(core0_dcache_snp_rsp_resp),
                .o_dcache_snp_rsp_ready(core0_dcache_snp_rsp_ready),
                .o_txreq_flitpend(rn0_txreq_flitpend), .o_txreq_flitv(rn0_txreq_flitv),
                .o_txreq_srcid(rn0_txreq_srcid), .o_txreq_tgtid(rn0_txreq_tgtid),
                .o_txreq_txnid(rn0_txreq_txnid), .o_txreq_opcode(rn0_txreq_opcode),
                .o_txreq_addr(rn0_txreq_addr), .o_txreq_size(rn0_txreq_size),
                .o_txreq_excl(rn0_txreq_excl), .o_txreq_order(rn0_txreq_order),
                .o_txreq_snpattr(rn0_txreq_snpattr), .o_txreq_memattr(rn0_txreq_memattr),
                .o_txreq_expcompack(rn0_txreq_expcompack), .i_txreq_lcrdv(rn0_txreq_lcrdv),
                .o_txrsp_flitpend(rn0_txrsp_flitpend), .o_txrsp_flitv(rn0_txrsp_flitv),
                .o_txrsp_srcid(rn0_txrsp_srcid), .o_txrsp_tgtid(rn0_txrsp_tgtid),
                .o_txrsp_txnid(rn0_txrsp_txnid), .o_txrsp_opcode(rn0_txrsp_opcode),
                .o_txrsp_resp(rn0_txrsp_resp), .o_txrsp_resperr(rn0_txrsp_resperr),
                .i_txrsp_lcrdv(rn0_txrsp_lcrdv),
                .o_txdat_flitpend(rn0_txdat_flitpend), .o_txdat_flitv(rn0_txdat_flitv),
                .o_txdat_srcid(rn0_txdat_srcid), .o_txdat_tgtid(rn0_txdat_tgtid),
                .o_txdat_txnid(rn0_txdat_txnid), .o_txdat_opcode(rn0_txdat_opcode),
                .o_txdat_data(rn0_txdat_data), .o_txdat_be(rn0_txdat_be),
                .o_txdat_dataid(rn0_txdat_dataid), .o_txdat_resp(rn0_txdat_resp),
                .o_txdat_resperr(rn0_txdat_resperr), .i_txdat_lcrdv(rn0_txdat_lcrdv),
                .i_rxrsp_flitpend(rn0_rxrsp_flitpend), .i_rxrsp_flitv(rn0_rxrsp_flitv),
                .i_rxrsp_srcid(rn0_rxrsp_srcid), .i_rxrsp_tgtid(rn0_rxrsp_tgtid),
                .i_rxrsp_txnid(rn0_rxrsp_txnid), .i_rxrsp_opcode(rn0_rxrsp_opcode),
                .i_rxrsp_resp(rn0_rxrsp_resp), .i_rxrsp_resperr(rn0_rxrsp_resperr),
                .i_rxrsp_dbid(rn0_rxrsp_dbid), .o_rxrsp_lcrdv(rn0_rxrsp_lcrdv),
                .i_rxdat_flitpend(rn0_rxdat_flitpend), .i_rxdat_flitv(rn0_rxdat_flitv),
                .i_rxdat_srcid(rn0_rxdat_srcid), .i_rxdat_tgtid(rn0_rxdat_tgtid),
                .i_rxdat_txnid(rn0_rxdat_txnid), .i_rxdat_opcode(rn0_rxdat_opcode),
                .i_rxdat_data(rn0_rxdat_data), .i_rxdat_be(rn0_rxdat_be),
                .i_rxdat_dataid(rn0_rxdat_dataid), .i_rxdat_resp(rn0_rxdat_resp),
                .i_rxdat_resperr(rn0_rxdat_resperr), .o_rxdat_lcrdv(rn0_rxdat_lcrdv),
                .i_rxsnp_flitpend(rn0_rxsnp_flitpend), .i_rxsnp_flitv(rn0_rxsnp_flitv),
                .i_rxsnp_srcid(rn0_rxsnp_srcid), .i_rxsnp_txnid(rn0_rxsnp_txnid),
                .i_rxsnp_opcode(rn0_rxsnp_opcode), .i_rxsnp_addr(rn0_rxsnp_addr),
                .i_rxsnp_rettosrc(rn0_rxsnp_rettosrc), .o_rxsnp_lcrdv(rn0_rxsnp_lcrdv)
            );

            chi_rnf_axi_bridge #(
                .p_id_w   (`BUS_ID_WIDTH),
                .p_addr_w (`BUS_ADDR_WIDTH),
                .p_data_w (`BUS_DATA_WIDTH),
                .p_node_id(chi_pkg::p_node_rn1),
                .p_hnf_id (chi_pkg::p_node_hnf),
                .p_enable_writeback(ENABLE_DUAL_PRIVATE_DCACHE)
            ) u_chi_rnf_hart1 (
                .clk(clk), .rst_n(rst_n),
                .i_s_axi_awid(C1_D_AXI_AWID), .i_s_axi_awaddr(C1_D_AXI_AWADDR),
                .i_s_axi_awlen(C1_D_AXI_AWLEN), .i_s_axi_awsize(C1_D_AXI_AWSIZE),
                .i_s_axi_awburst(C1_D_AXI_AWBURST), .i_s_axi_awlock(C1_D_AXI_AWLOCK),
                .i_s_axi_awcache(C1_D_AXI_AWCACHE), .i_s_axi_awprot(C1_D_AXI_AWPROT),
                .i_s_axi_awqos(C1_D_AXI_AWQOS), .i_s_axi_awatop(C1_D_AXI_AWATOP),
                .i_s_axi_awvalid(C1_D_AXI_AWVALID), .o_s_axi_awready(C1_D_AXI_AWREADY),
                .i_s_axi_wdata(C1_D_AXI_WDATA), .i_s_axi_wstrb(C1_D_AXI_WSTRB),
                .i_s_axi_wlast(C1_D_AXI_WLAST), .i_s_axi_wvalid(C1_D_AXI_WVALID),
                .o_s_axi_wready(C1_D_AXI_WREADY), .o_s_axi_bid(C1_D_AXI_BID),
                .o_s_axi_bresp(C1_D_AXI_BRESP), .o_s_axi_bvalid(C1_D_AXI_BVALID),
                .i_s_axi_bready(C1_D_AXI_BREADY), .i_s_axi_arid(C1_D_AXI_ARID),
                .i_s_axi_araddr(C1_D_AXI_ARADDR), .i_s_axi_arlen(C1_D_AXI_ARLEN),
                .i_s_axi_arsize(C1_D_AXI_ARSIZE), .i_s_axi_arburst(C1_D_AXI_ARBURST),
                .i_s_axi_arlock(C1_D_AXI_ARLOCK), .i_s_axi_arcache(C1_D_AXI_ARCACHE),
                .i_s_axi_arprot(C1_D_AXI_ARPROT), .i_s_axi_arqos(C1_D_AXI_ARQOS),
                .i_s_axi_aratop(C1_D_AXI_ARATOP), .i_s_axi_arvalid(C1_D_AXI_ARVALID),
                .o_s_axi_arready(C1_D_AXI_ARREADY), .o_s_axi_rid(C1_D_AXI_RID),
                .o_s_axi_rdata(C1_D_AXI_RDATA), .o_s_axi_rresp(C1_D_AXI_RRESP),
                .o_s_axi_rlast(C1_D_AXI_RLAST), .o_s_axi_rvalid(C1_D_AXI_RVALID),
                .i_s_axi_rready(C1_D_AXI_RREADY),
                .o_s_axi_r_unique(C1_D_AXI_R_UNIQUE),
                .o_snoop_invalidate_valid(core1_lsu_snoop_valid),
                .o_snoop_invalidate_addr(core1_lsu_snoop_addr),
                .o_dcache_snp_req_valid(core1_dcache_snp_req_valid),
                .o_dcache_snp_req_addr(core1_dcache_snp_req_addr),
                .o_dcache_snp_req_is_unique(core1_dcache_snp_req_is_unique),
                .i_dcache_snp_req_ready(core1_dcache_snp_req_ready),
                .i_dcache_snp_rsp_valid(core1_dcache_snp_rsp_valid),
                .i_dcache_snp_rsp_has_data(core1_dcache_snp_rsp_has_data),
                .i_dcache_snp_rsp_data(core1_dcache_snp_rsp_data),
                .i_dcache_snp_rsp_resp(core1_dcache_snp_rsp_resp),
                .o_dcache_snp_rsp_ready(core1_dcache_snp_rsp_ready),
                .o_txreq_flitpend(rn1_txreq_flitpend), .o_txreq_flitv(rn1_txreq_flitv),
                .o_txreq_srcid(rn1_txreq_srcid), .o_txreq_tgtid(rn1_txreq_tgtid),
                .o_txreq_txnid(rn1_txreq_txnid), .o_txreq_opcode(rn1_txreq_opcode),
                .o_txreq_addr(rn1_txreq_addr), .o_txreq_size(rn1_txreq_size),
                .o_txreq_excl(rn1_txreq_excl), .o_txreq_order(rn1_txreq_order),
                .o_txreq_snpattr(rn1_txreq_snpattr), .o_txreq_memattr(rn1_txreq_memattr),
                .o_txreq_expcompack(rn1_txreq_expcompack), .i_txreq_lcrdv(rn1_txreq_lcrdv),
                .o_txrsp_flitpend(rn1_txrsp_flitpend), .o_txrsp_flitv(rn1_txrsp_flitv),
                .o_txrsp_srcid(rn1_txrsp_srcid), .o_txrsp_tgtid(rn1_txrsp_tgtid),
                .o_txrsp_txnid(rn1_txrsp_txnid), .o_txrsp_opcode(rn1_txrsp_opcode),
                .o_txrsp_resp(rn1_txrsp_resp), .o_txrsp_resperr(rn1_txrsp_resperr),
                .i_txrsp_lcrdv(rn1_txrsp_lcrdv),
                .o_txdat_flitpend(rn1_txdat_flitpend), .o_txdat_flitv(rn1_txdat_flitv),
                .o_txdat_srcid(rn1_txdat_srcid), .o_txdat_tgtid(rn1_txdat_tgtid),
                .o_txdat_txnid(rn1_txdat_txnid), .o_txdat_opcode(rn1_txdat_opcode),
                .o_txdat_data(rn1_txdat_data), .o_txdat_be(rn1_txdat_be),
                .o_txdat_dataid(rn1_txdat_dataid), .o_txdat_resp(rn1_txdat_resp),
                .o_txdat_resperr(rn1_txdat_resperr), .i_txdat_lcrdv(rn1_txdat_lcrdv),
                .i_rxrsp_flitpend(rn1_rxrsp_flitpend), .i_rxrsp_flitv(rn1_rxrsp_flitv),
                .i_rxrsp_srcid(rn1_rxrsp_srcid), .i_rxrsp_tgtid(rn1_rxrsp_tgtid),
                .i_rxrsp_txnid(rn1_rxrsp_txnid), .i_rxrsp_opcode(rn1_rxrsp_opcode),
                .i_rxrsp_resp(rn1_rxrsp_resp), .i_rxrsp_resperr(rn1_rxrsp_resperr),
                .i_rxrsp_dbid(rn1_rxrsp_dbid), .o_rxrsp_lcrdv(rn1_rxrsp_lcrdv),
                .i_rxdat_flitpend(rn1_rxdat_flitpend), .i_rxdat_flitv(rn1_rxdat_flitv),
                .i_rxdat_srcid(rn1_rxdat_srcid), .i_rxdat_tgtid(rn1_rxdat_tgtid),
                .i_rxdat_txnid(rn1_rxdat_txnid), .i_rxdat_opcode(rn1_rxdat_opcode),
                .i_rxdat_data(rn1_rxdat_data), .i_rxdat_be(rn1_rxdat_be),
                .i_rxdat_dataid(rn1_rxdat_dataid), .i_rxdat_resp(rn1_rxdat_resp),
                .i_rxdat_resperr(rn1_rxdat_resperr), .o_rxdat_lcrdv(rn1_rxdat_lcrdv),
                .i_rxsnp_flitpend(rn1_rxsnp_flitpend), .i_rxsnp_flitv(rn1_rxsnp_flitv),
                .i_rxsnp_srcid(rn1_rxsnp_srcid), .i_rxsnp_txnid(rn1_rxsnp_txnid),
                .i_rxsnp_opcode(rn1_rxsnp_opcode), .i_rxsnp_addr(rn1_rxsnp_addr),
                .i_rxsnp_rettosrc(rn1_rxsnp_rettosrc), .o_rxsnp_lcrdv(rn1_rxsnp_lcrdv)
            );

            chi_hnf_coherency_hub #(
                .p_id_w  (`BUS_ID_WIDTH),
                .p_addr_w(`BUS_ADDR_WIDTH),
                .p_data_w(`BUS_DATA_WIDTH),
                .p_hnf_id(chi_pkg::p_node_hnf),
                .p_rn0_id(chi_pkg::p_node_rn0),
                .p_rn1_id(chi_pkg::p_node_rn1),
                .p_chi_enable_snoop_filter(ENABLE_DUAL_PRIVATE_DCACHE)
            ) u_chi_hnf (
                .clk(clk), .rst_n(rst_n),
                .i_rn0_txreq_flitpend(rn0_txreq_flitpend), .i_rn0_txreq_flitv(rn0_txreq_flitv),
                .i_rn0_txreq_srcid(rn0_txreq_srcid), .i_rn0_txreq_tgtid(rn0_txreq_tgtid),
                .i_rn0_txreq_txnid(rn0_txreq_txnid), .i_rn0_txreq_opcode(rn0_txreq_opcode),
                .i_rn0_txreq_addr(rn0_txreq_addr), .i_rn0_txreq_size(rn0_txreq_size),
                .i_rn0_txreq_excl(rn0_txreq_excl), .i_rn0_txreq_order(rn0_txreq_order),
                .i_rn0_txreq_snpattr(rn0_txreq_snpattr), .i_rn0_txreq_memattr(rn0_txreq_memattr),
                .i_rn0_txreq_expcompack(rn0_txreq_expcompack), .o_rn0_txreq_lcrdv(rn0_txreq_lcrdv),
                .i_rn0_txrsp_flitpend(rn0_txrsp_flitpend), .i_rn0_txrsp_flitv(rn0_txrsp_flitv),
                .i_rn0_txrsp_srcid(rn0_txrsp_srcid), .i_rn0_txrsp_tgtid(rn0_txrsp_tgtid),
                .i_rn0_txrsp_txnid(rn0_txrsp_txnid), .i_rn0_txrsp_opcode(rn0_txrsp_opcode),
                .i_rn0_txrsp_resp(rn0_txrsp_resp), .i_rn0_txrsp_resperr(rn0_txrsp_resperr),
                .o_rn0_txrsp_lcrdv(rn0_txrsp_lcrdv),
                .i_rn0_txdat_flitpend(rn0_txdat_flitpend), .i_rn0_txdat_flitv(rn0_txdat_flitv),
                .i_rn0_txdat_srcid(rn0_txdat_srcid), .i_rn0_txdat_tgtid(rn0_txdat_tgtid),
                .i_rn0_txdat_txnid(rn0_txdat_txnid), .i_rn0_txdat_opcode(rn0_txdat_opcode),
                .i_rn0_txdat_data(rn0_txdat_data), .i_rn0_txdat_be(rn0_txdat_be),
                .i_rn0_txdat_dataid(rn0_txdat_dataid), .i_rn0_txdat_resp(rn0_txdat_resp),
                .i_rn0_txdat_resperr(rn0_txdat_resperr), .o_rn0_txdat_lcrdv(rn0_txdat_lcrdv),
                .o_rn0_rxrsp_flitpend(rn0_rxrsp_flitpend), .o_rn0_rxrsp_flitv(rn0_rxrsp_flitv),
                .o_rn0_rxrsp_srcid(rn0_rxrsp_srcid), .o_rn0_rxrsp_tgtid(rn0_rxrsp_tgtid),
                .o_rn0_rxrsp_txnid(rn0_rxrsp_txnid), .o_rn0_rxrsp_opcode(rn0_rxrsp_opcode),
                .o_rn0_rxrsp_resp(rn0_rxrsp_resp), .o_rn0_rxrsp_resperr(rn0_rxrsp_resperr),
                .o_rn0_rxrsp_dbid(rn0_rxrsp_dbid), .i_rn0_rxrsp_lcrdv(rn0_rxrsp_lcrdv),
                .o_rn0_rxdat_flitpend(rn0_rxdat_flitpend), .o_rn0_rxdat_flitv(rn0_rxdat_flitv),
                .o_rn0_rxdat_srcid(rn0_rxdat_srcid), .o_rn0_rxdat_tgtid(rn0_rxdat_tgtid),
                .o_rn0_rxdat_txnid(rn0_rxdat_txnid), .o_rn0_rxdat_opcode(rn0_rxdat_opcode),
                .o_rn0_rxdat_data(rn0_rxdat_data), .o_rn0_rxdat_be(rn0_rxdat_be),
                .o_rn0_rxdat_dataid(rn0_rxdat_dataid), .o_rn0_rxdat_resp(rn0_rxdat_resp),
                .o_rn0_rxdat_resperr(rn0_rxdat_resperr), .i_rn0_rxdat_lcrdv(rn0_rxdat_lcrdv),
                .o_rn0_rxsnp_flitpend(rn0_rxsnp_flitpend), .o_rn0_rxsnp_flitv(rn0_rxsnp_flitv),
                .o_rn0_rxsnp_srcid(rn0_rxsnp_srcid), .o_rn0_rxsnp_txnid(rn0_rxsnp_txnid),
                .o_rn0_rxsnp_opcode(rn0_rxsnp_opcode), .o_rn0_rxsnp_addr(rn0_rxsnp_addr),
                .o_rn0_rxsnp_rettosrc(rn0_rxsnp_rettosrc), .i_rn0_rxsnp_lcrdv(rn0_rxsnp_lcrdv),
                .i_rn1_txreq_flitpend(rn1_txreq_flitpend), .i_rn1_txreq_flitv(rn1_txreq_flitv),
                .i_rn1_txreq_srcid(rn1_txreq_srcid), .i_rn1_txreq_tgtid(rn1_txreq_tgtid),
                .i_rn1_txreq_txnid(rn1_txreq_txnid), .i_rn1_txreq_opcode(rn1_txreq_opcode),
                .i_rn1_txreq_addr(rn1_txreq_addr), .i_rn1_txreq_size(rn1_txreq_size),
                .i_rn1_txreq_excl(rn1_txreq_excl), .i_rn1_txreq_order(rn1_txreq_order),
                .i_rn1_txreq_snpattr(rn1_txreq_snpattr), .i_rn1_txreq_memattr(rn1_txreq_memattr),
                .i_rn1_txreq_expcompack(rn1_txreq_expcompack), .o_rn1_txreq_lcrdv(rn1_txreq_lcrdv),
                .i_rn1_txrsp_flitpend(rn1_txrsp_flitpend), .i_rn1_txrsp_flitv(rn1_txrsp_flitv),
                .i_rn1_txrsp_srcid(rn1_txrsp_srcid), .i_rn1_txrsp_tgtid(rn1_txrsp_tgtid),
                .i_rn1_txrsp_txnid(rn1_txrsp_txnid), .i_rn1_txrsp_opcode(rn1_txrsp_opcode),
                .i_rn1_txrsp_resp(rn1_txrsp_resp), .i_rn1_txrsp_resperr(rn1_txrsp_resperr),
                .o_rn1_txrsp_lcrdv(rn1_txrsp_lcrdv),
                .i_rn1_txdat_flitpend(rn1_txdat_flitpend), .i_rn1_txdat_flitv(rn1_txdat_flitv),
                .i_rn1_txdat_srcid(rn1_txdat_srcid), .i_rn1_txdat_tgtid(rn1_txdat_tgtid),
                .i_rn1_txdat_txnid(rn1_txdat_txnid), .i_rn1_txdat_opcode(rn1_txdat_opcode),
                .i_rn1_txdat_data(rn1_txdat_data), .i_rn1_txdat_be(rn1_txdat_be),
                .i_rn1_txdat_dataid(rn1_txdat_dataid), .i_rn1_txdat_resp(rn1_txdat_resp),
                .i_rn1_txdat_resperr(rn1_txdat_resperr), .o_rn1_txdat_lcrdv(rn1_txdat_lcrdv),
                .o_rn1_rxrsp_flitpend(rn1_rxrsp_flitpend), .o_rn1_rxrsp_flitv(rn1_rxrsp_flitv),
                .o_rn1_rxrsp_srcid(rn1_rxrsp_srcid), .o_rn1_rxrsp_tgtid(rn1_rxrsp_tgtid),
                .o_rn1_rxrsp_txnid(rn1_rxrsp_txnid), .o_rn1_rxrsp_opcode(rn1_rxrsp_opcode),
                .o_rn1_rxrsp_resp(rn1_rxrsp_resp), .o_rn1_rxrsp_resperr(rn1_rxrsp_resperr),
                .o_rn1_rxrsp_dbid(rn1_rxrsp_dbid), .i_rn1_rxrsp_lcrdv(rn1_rxrsp_lcrdv),
                .o_rn1_rxdat_flitpend(rn1_rxdat_flitpend), .o_rn1_rxdat_flitv(rn1_rxdat_flitv),
                .o_rn1_rxdat_srcid(rn1_rxdat_srcid), .o_rn1_rxdat_tgtid(rn1_rxdat_tgtid),
                .o_rn1_rxdat_txnid(rn1_rxdat_txnid), .o_rn1_rxdat_opcode(rn1_rxdat_opcode),
                .o_rn1_rxdat_data(rn1_rxdat_data), .o_rn1_rxdat_be(rn1_rxdat_be),
                .o_rn1_rxdat_dataid(rn1_rxdat_dataid), .o_rn1_rxdat_resp(rn1_rxdat_resp),
                .o_rn1_rxdat_resperr(rn1_rxdat_resperr), .i_rn1_rxdat_lcrdv(rn1_rxdat_lcrdv),
                .o_rn1_rxsnp_flitpend(rn1_rxsnp_flitpend), .o_rn1_rxsnp_flitv(rn1_rxsnp_flitv),
                .o_rn1_rxsnp_srcid(rn1_rxsnp_srcid), .o_rn1_rxsnp_txnid(rn1_rxsnp_txnid),
                .o_rn1_rxsnp_opcode(rn1_rxsnp_opcode), .o_rn1_rxsnp_addr(rn1_rxsnp_addr),
                .o_rn1_rxsnp_rettosrc(rn1_rxsnp_rettosrc), .i_rn1_rxsnp_lcrdv(rn1_rxsnp_lcrdv),
                .o_m_axi_awid(M1_AXI_AWID), .o_m_axi_awaddr(M1_AXI_AWADDR),
                .o_m_axi_awlen(M1_AXI_AWLEN), .o_m_axi_awsize(M1_AXI_AWSIZE),
                .o_m_axi_awburst(M1_AXI_AWBURST), .o_m_axi_awlock(M1_AXI_AWLOCK),
                .o_m_axi_awcache(M1_AXI_AWCACHE), .o_m_axi_awprot(M1_AXI_AWPROT),
                .o_m_axi_awqos(M1_AXI_AWQOS), .o_m_axi_awvalid(M1_AXI_AWVALID),
                .i_m_axi_awready(M1_AXI_AWREADY), .o_m_axi_wdata(M1_AXI_WDATA),
                .o_m_axi_wstrb(M1_AXI_WSTRB), .o_m_axi_wlast(M1_AXI_WLAST),
                .o_m_axi_wvalid(M1_AXI_WVALID), .i_m_axi_wready(M1_AXI_WREADY),
                .i_m_axi_bid(M1_AXI_BID), .i_m_axi_bresp(M1_AXI_BRESP),
                .i_m_axi_bvalid(M1_AXI_BVALID), .o_m_axi_bready(M1_AXI_BREADY),
                .o_m_axi_arid(M1_AXI_ARID), .o_m_axi_araddr(M1_AXI_ARADDR),
                .o_m_axi_arlen(M1_AXI_ARLEN), .o_m_axi_arsize(M1_AXI_ARSIZE),
                .o_m_axi_arburst(M1_AXI_ARBURST), .o_m_axi_arlock(M1_AXI_ARLOCK),
                .o_m_axi_arcache(M1_AXI_ARCACHE), .o_m_axi_arprot(M1_AXI_ARPROT),
                .o_m_axi_arqos(M1_AXI_ARQOS), .o_m_axi_arvalid(M1_AXI_ARVALID),
                .i_m_axi_arready(M1_AXI_ARREADY), .i_m_axi_rid(M1_AXI_RID),
                .i_m_axi_rdata(M1_AXI_RDATA), .i_m_axi_rresp(M1_AXI_RRESP),
                .i_m_axi_rlast(M1_AXI_RLAST), .i_m_axi_rvalid(M1_AXI_RVALID),
                .o_m_axi_rready(M1_AXI_RREADY)
            );
        end else begin : gen_unsupported_hart_count
            initial $fatal(1, "alkaid_soc_top supports HART_COUNT=1 or 2");
        end
    endgenerate

    // PLIC 汇聚外设中断，优先级寄存器通过独立 AXI4-Full 从端访问。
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

    // u_axi2apb 将互连提供的 AXI4-Full 读写请求转换为 APB 访问。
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

    // 双核模式下 M0 路径经过 axi_dual_read_arbiter 组合仲裁；当外部未配置 M0 乒乓级时，
    // 自动插入 1 级非直通寄存切片以切断 L1 ICache -> 读仲裁器 -> 互连的长组合路径，
    // 单核模式保持原有参数完全不变。
    localparam int EFFECTIVE_M0_AXI_PINGPONG_STAGES =
        ((HART_COUNT > 1) && (M0_AXI_PINGPONG_STAGES == 0)) ? 1 : M0_AXI_PINGPONG_STAGES;
    localparam bit EFFECTIVE_M0_AXI_PINGPONG_FALL_THROUGH =
        ((HART_COUNT > 1) && (M0_AXI_PINGPONG_STAGES == 0)) ? 1'b0 : M0_AXI_PINGPONG_FALL_THROUGH;
    // 双核 CHI 模式下 u_chi_hnf 已对 M1 下游 AXI 全通道打拍输出，无需在互连端再叠加冗余 M1 乒乓级。
    localparam int EFFECTIVE_M1_AXI_PINGPONG_STAGES =
        (HART_COUNT > 1) ? 0 : M1_AXI_PINGPONG_STAGES;
    localparam bit EFFECTIVE_M1_AXI_PINGPONG_FALL_THROUGH =
        (HART_COUNT > 1) ? 1'b0 : M1_AXI_PINGPONG_FALL_THROUGH;

    // u_axi_interconnect 对 M0/M1 请求进行地址选择和仲裁，并可插入互连乒乓级。
    axi_interconnect #(
        .C_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .M0_AXI_PINGPONG_STAGES(EFFECTIVE_M0_AXI_PINGPONG_STAGES),
        .M1_AXI_PINGPONG_STAGES(EFFECTIVE_M1_AXI_PINGPONG_STAGES),
        .M0_AXI_PINGPONG_FALL_THROUGH(EFFECTIVE_M0_AXI_PINGPONG_FALL_THROUGH),
        .M1_AXI_PINGPONG_FALL_THROUGH(EFFECTIVE_M1_AXI_PINGPONG_FALL_THROUGH),
        // All private L1 caches now live inside core_top.  The SoC-level
        // interconnect remains an uncached boundary suitable for a future
        // shared L2 implementation.
        .ENABLE_ICACHE          (1'b0),
        .ICACHE_ENTRIES         (ICACHE_ENTRIES),
        .ICACHE_WAYS            (ICACHE_WAYS),
        .ICACHE_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
        .ICACHE_PREFETCH        (ICACHE_PREFETCH),
        .ENABLE_DCACHE          (1'b0),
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

    // 此片上系统变体没有调试模块 AXI4-Full 从端，所有调试通道输入均绑定为不接收值。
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

