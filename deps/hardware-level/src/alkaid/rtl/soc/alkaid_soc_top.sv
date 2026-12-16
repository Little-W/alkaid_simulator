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

`default_nettype none
`include "defines.svh"

// Alkaid 片上系统顶层
//
// 本模块将处理器核、片上存储、AXI-Lite 互连、APB 外设和中断控制器组合为一个单时钟域系统
// 外部缓存和乒乓缓冲由参数控制，默认配置不生成这些部件，使基础配置保持原有面积和访问时延
// 启用相关参数后，缓存和缓冲只位于处理器核外部
module alkaid_soc_top #(
    parameter bit ENABLE_RV64            = `IS_RV64,
    parameter bit ENABLE_SUPERVISOR      = `HAS_SUPERVISOR,
    parameter bit ENABLE_MMU_SV39        = `HAS_MMU_SV39,
    parameter int ENABLE_TLB_COALESCING  = `ENABLE_TLB_COALESCING,
    parameter int MMU_L1_ITLB_ENTRIES    = `MMU_L1_ITLB_ENTRIES,
    parameter int MMU_L1_DTLB_ENTRIES    = `MMU_L1_DTLB_ENTRIES,
    parameter int MMU_L2_STLB_SETS       = `MMU_L2_STLB_SETS,
    parameter int MMU_L2_STLB_WAYS       = `MMU_L2_STLB_WAYS,
    parameter int MMU_L2_SUPER_ENTRIES   = `MMU_L2_SUPER_ENTRIES,
    parameter bit MMU_REGISTER_DTLB_RESP = `MMU_REGISTER_DTLB_RESP,
    parameter bit ENABLE_CORE_L1_CACHE   = `HAS_CORE_L1_CACHE,
    parameter int CORE_ICACHE_NUM_SETS   = `CORE_ICACHE_NUM_SETS,
    parameter int CORE_ICACHE_LINE_WORDS = `CORE_ICACHE_LINE_WORDS,
    parameter int CORE_DCACHE_NUM_SETS   = `CORE_DCACHE_NUM_SETS,
    parameter int CORE_DCACHE_LINE_WORDS = `CORE_DCACHE_LINE_WORDS,
    parameter int CORE_DCACHE_WBUF_DEPTH = `CORE_DCACHE_WBUF_DEPTH,
    parameter bit ENABLE_MULW_FAST_PATH  = `HAS_MULW_FAST_PATH,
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
    // 在 crossbar 两侧插入完整 AXI4-Full FIFO；0 保持直通。
    parameter int AXI_PINGPONG_MASTER_STAGES = `AXI_PINGPONG_MASTER_STAGES,
    parameter int AXI_PINGPONG_SLAVE_STAGES  = `AXI_PINGPONG_SLAVE_STAGES,
    parameter bit ENABLE_NPU_AXI = `ENABLE_NPU_AXI,
    parameter logic [63:0] NPU_BASE_ADDR = 64'h0000_0000_9000_0000,
    parameter int unsigned NPU_ADDR_WIDTH = 24,
    // Sparse simulated external DDR occupies a high RV64 physical-address
    // window.  Its default 2 GiB aperture can be enlarged to 16 GiB without
    // allocating host memory; only written words are stored by the simulator.
    // The default starts at 64 GiB, leaving the complete 64--80 GiB maximum
    // range outside the existing low-address TCM/MMIO/NPU windows.
    parameter bit ENABLE_DDR_SIM = 1'b0,
    parameter logic [63:0] DDR_SIM_BASE_ADDR = 64'h0000_0010_0000_0000,
    parameter logic [63:0] DDR_SIM_SIZE_BYTES = 64'd2 * 1024 * 1024 * 1024,
    parameter bit DDR_SIM_ENABLE_TIMING = 1'b1,
    parameter int unsigned DDR_SIM_BANK_COUNT = 8,
    parameter int unsigned DDR_SIM_ROW_BYTES = 8192,
    parameter int unsigned DDR_SIM_T_RCD = 6,
    parameter int unsigned DDR_SIM_T_CL = 6,
    parameter int unsigned DDR_SIM_T_RP = 6,
    parameter int unsigned DDR_SIM_T_CCD = 2,
    parameter bit ENABLE_ICACHE          = `ENABLE_ICACHE,
    parameter int ICACHE_ENTRIES         = `ICACHE_ENTRIES,
    parameter int ICACHE_WAYS            = `ICACHE_WAYS,
    parameter int ICACHE_OUTSTANDING_DEPTH = `ICACHE_OUTSTANDING_DEPTH,
    parameter bit ICACHE_PREFETCH         = `ICACHE_PREFETCH,
    parameter bit ENABLE_DCACHE          = `ENABLE_DCACHE,
    parameter int DCACHE_ENTRIES         = `DCACHE_ENTRIES,
    parameter int DCACHE_WAYS            = `DCACHE_WAYS,
    parameter int DCACHE_OUTSTANDING_DEPTH = `DCACHE_OUTSTANDING_DEPTH,
    parameter bit DCACHE_PREFETCH        = `DCACHE_PREFETCH,
    parameter bit INIT_ITCM              = `INIT_ITCM,
    parameter string ITCM_INIT_FILE      = `ITCM_INIT_FILE,
    parameter bit INIT_DTCM              = `INIT_DTCM,
    parameter string DTCM_INIT_FILE      = `DTCM_INIT_FILE,
    parameter bit DTCM_REGISTER_RDATA    = `DTCM_REGISTER_RDATA,
    // 统一总线 SRAM 初始化参数（默认关闭，可通过仿真/综合参数覆写）
    parameter bit INIT_SRAM              = 1'b0,
    parameter string SRAM_INIT_FILE      = "main_sram.mem",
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
    parameter bit ENABLE_PERIP_GPIO1     = `ENABLE_PERIP_GPIO1,
    parameter bit ENABLE_JTAG_DM         = `ENABLE_JTAG_DM
) (
    input wire clk,
    input wire rst_n,
    // 启动源选择信号：1=从片上 BootROM (0x0001_0000) 启动，0=从核心直连 ITCM (0x0800_0000) 启动
    input wire boot_sel_i,

    // External NPU attachment.  Both interfaces carry 64-bit physical
    // addresses/data and 8-bit IDs; ENABLE_NPU_AXI requires an RV64 fabric.
    input  wire [7:0] NPU_DMA_AXI_AWID,
    input  wire [63:0] NPU_DMA_AXI_AWADDR,
    input  wire [7:0] NPU_DMA_AXI_AWLEN,
    input  wire [2:0] NPU_DMA_AXI_AWSIZE,
    input  wire [1:0] NPU_DMA_AXI_AWBURST,
    input  wire NPU_DMA_AXI_AWLOCK,
    input  wire [3:0] NPU_DMA_AXI_AWCACHE,
    input  wire [2:0] NPU_DMA_AXI_AWPROT,
    input  wire [3:0] NPU_DMA_AXI_AWQOS,
    input  wire NPU_DMA_AXI_AWVALID,
    output wire NPU_DMA_AXI_AWREADY,
    input  wire [63:0] NPU_DMA_AXI_WDATA,
    input  wire [7:0] NPU_DMA_AXI_WSTRB,
    input  wire NPU_DMA_AXI_WLAST,
    input  wire NPU_DMA_AXI_WVALID,
    output wire NPU_DMA_AXI_WREADY,
    output wire [7:0] NPU_DMA_AXI_BID,
    output wire [1:0] NPU_DMA_AXI_BRESP,
    output wire NPU_DMA_AXI_BVALID,
    input  wire NPU_DMA_AXI_BREADY,
    input  wire [7:0] NPU_DMA_AXI_ARID,
    input  wire [63:0] NPU_DMA_AXI_ARADDR,
    input  wire [7:0] NPU_DMA_AXI_ARLEN,
    input  wire [2:0] NPU_DMA_AXI_ARSIZE,
    input  wire [1:0] NPU_DMA_AXI_ARBURST,
    input  wire NPU_DMA_AXI_ARLOCK,
    input  wire [3:0] NPU_DMA_AXI_ARCACHE,
    input  wire [2:0] NPU_DMA_AXI_ARPROT,
    input  wire [3:0] NPU_DMA_AXI_ARQOS,
    input  wire NPU_DMA_AXI_ARVALID,
    output wire NPU_DMA_AXI_ARREADY,
    output wire [7:0] NPU_DMA_AXI_RID,
    output wire [63:0] NPU_DMA_AXI_RDATA,
    output wire [1:0] NPU_DMA_AXI_RRESP,
    output wire NPU_DMA_AXI_RLAST,
    output wire NPU_DMA_AXI_RVALID,
    input  wire NPU_DMA_AXI_RREADY,
    output wire [7:0] NPU_CTRL_AXI_AWID,
    output wire [63:0] NPU_CTRL_AXI_AWADDR,
    output wire [7:0] NPU_CTRL_AXI_AWLEN,
    output wire [2:0] NPU_CTRL_AXI_AWSIZE,
    output wire [1:0] NPU_CTRL_AXI_AWBURST,
    output wire NPU_CTRL_AXI_AWLOCK,
    output wire [3:0] NPU_CTRL_AXI_AWCACHE,
    output wire [2:0] NPU_CTRL_AXI_AWPROT,
    output wire [3:0] NPU_CTRL_AXI_AWQOS,
    output wire NPU_CTRL_AXI_AWVALID,
    input  wire NPU_CTRL_AXI_AWREADY,
    output wire [63:0] NPU_CTRL_AXI_WDATA,
    output wire [7:0] NPU_CTRL_AXI_WSTRB,
    output wire NPU_CTRL_AXI_WLAST,
    output wire NPU_CTRL_AXI_WVALID,
    input  wire NPU_CTRL_AXI_WREADY,
    input  wire [7:0] NPU_CTRL_AXI_BID,
    input  wire [1:0] NPU_CTRL_AXI_BRESP,
    input  wire NPU_CTRL_AXI_BVALID,
    output wire NPU_CTRL_AXI_BREADY,
    output wire [7:0] NPU_CTRL_AXI_ARID,
    output wire [63:0] NPU_CTRL_AXI_ARADDR,
    output wire [7:0] NPU_CTRL_AXI_ARLEN,
    output wire [2:0] NPU_CTRL_AXI_ARSIZE,
    output wire [1:0] NPU_CTRL_AXI_ARBURST,
    output wire NPU_CTRL_AXI_ARLOCK,
    output wire [3:0] NPU_CTRL_AXI_ARCACHE,
    output wire [2:0] NPU_CTRL_AXI_ARPROT,
    output wire [3:0] NPU_CTRL_AXI_ARQOS,
    output wire NPU_CTRL_AXI_ARVALID,
    input  wire NPU_CTRL_AXI_ARREADY,
    input  wire [7:0] NPU_CTRL_AXI_RID,
    input  wire [63:0] NPU_CTRL_AXI_RDATA,
    input  wire [1:0] NPU_CTRL_AXI_RRESP,
    input  wire NPU_CTRL_AXI_RLAST,
    input  wire NPU_CTRL_AXI_RVALID,
    output wire NPU_CTRL_AXI_RREADY,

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
    input wire low_speed_clk_i,

    // JTAG 片上调试接口（ENABLE_JTAG_DM=0 时可外部悬空或绑默认电平）
    input  wire jtag_tck_i,
    input  wire jtag_tms_i,
    input  wire jtag_tdi_i,
    output wire jtag_tdo_o,
    input  wire jtag_trst_n_i
`ifdef ALKAID_ENABLE_LINUX_SOC
    ,
    // Linux 仿真串口旁路收发接口（直连 ns16550a_uart_apb，供 Verilator 实时打印与注入命令）
    output wire       sim_uart_tx_valid_o,
    output wire [7:0] sim_uart_tx_data_o,
    input  wire       sim_uart_rx_valid_i,
    input  wire [7:0] sim_uart_rx_data_i,
    output wire       sim_uart_rx_ready_o,

    // MMU / TLB 性能计数脉冲输出（启用 ALKAID_ENABLE_MMU_SV39 时直连 core_top）
    output wire       perf_itlb_hit_o,
    output wire       perf_itlb_miss_o,
    output wire       perf_dtlb_hit_o,
    output wire       perf_dtlb_miss_o,
    output wire       perf_stlb_hit_o,
    output wire       perf_stlb_miss_o,
    output wire       perf_ptw_req_o,
    output wire       perf_coalesced_fills_o
`endif
);

    // ========================================================================
    // 1. NPU 外部 DMA / 控制接口内部互联信号与边界桥接
    // ========================================================================
    // NPU DMA 主端经 u_npu_dma_boundary 接入互连 M2；控制从端由互连 OM3 驱动
    logic [`BUS_ID_WIDTH-1:0] npu_dma_AWID;
    logic [63:0] npu_dma_AWADDR;
    logic [7:0] npu_dma_AWLEN;
    logic [2:0] npu_dma_AWSIZE;
    logic [1:0] npu_dma_AWBURST;
    logic npu_dma_AWLOCK;
    logic [3:0] npu_dma_AWCACHE;
    logic [2:0] npu_dma_AWPROT;
    logic [3:0] npu_dma_AWQOS;
    logic npu_dma_AWVALID;
    logic npu_dma_AWREADY;
    logic [63:0] npu_dma_WDATA;
    logic [7:0] npu_dma_WSTRB;
    logic npu_dma_WLAST;
    logic npu_dma_WVALID;
    logic npu_dma_WREADY;
    logic [`BUS_ID_WIDTH-1:0] npu_dma_BID;
    logic [1:0] npu_dma_BRESP;
    logic npu_dma_BVALID;
    logic npu_dma_BREADY;
    logic [`BUS_ID_WIDTH-1:0] npu_dma_ARID;
    logic [63:0] npu_dma_ARADDR;
    logic [7:0] npu_dma_ARLEN;
    logic [2:0] npu_dma_ARSIZE;
    logic [1:0] npu_dma_ARBURST;
    logic npu_dma_ARLOCK;
    logic [3:0] npu_dma_ARCACHE;
    logic [2:0] npu_dma_ARPROT;
    logic [3:0] npu_dma_ARQOS;
    logic npu_dma_ARVALID;
    logic npu_dma_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] npu_dma_RID;
    logic [63:0] npu_dma_RDATA;
    logic [1:0] npu_dma_RRESP;
    logic npu_dma_RLAST;
    logic npu_dma_RVALID;
    logic npu_dma_RREADY;
    logic [`BUS_ID_WIDTH-1:0] npu_ctrl_AWID, npu_ctrl_ARID;
    assign NPU_CTRL_AXI_AWID = 8'(npu_ctrl_AWID);
    assign NPU_CTRL_AXI_ARID = 8'(npu_ctrl_ARID);

    // Keep NPU DMA traffic outside the CPU DCache.  This attachment is
    // noncoherent: software must not DMA-write CPU-cached DTCM data.  Only
    // the DTCM aperture is routed; other DMA destinations are unsupported.
    // M2 grants only one read and one write at a time.  Retain each native
    // NPU ID until the last R beat / B response; the narrow CPU fabric sees
    // ID zero, and no NPU ID bits are discarded at the external boundary.
    generate
        if (ENABLE_NPU_AXI) begin : gen_npu_axi
            if (`BUS_ADDR_WIDTH != 64 || `BUS_DATA_WIDTH != 64) begin : gen_width_error
                initial $fatal(1, "ENABLE_NPU_AXI requires 64-bit data and physical addresses");
            end
            npu_axi_master_boundary #(
                .FABRIC_ID_WIDTH(`BUS_ID_WIDTH),
                .STAGES(AXI_PINGPONG_MASTER_STAGES)
            ) u_npu_dma_boundary (
                .clk(clk), .rst_n(rst_n),
                .S_AXI_AWID(NPU_DMA_AXI_AWID),
                .M_AXI_AWID(npu_dma_AWID),
                .S_AXI_AWADDR(NPU_DMA_AXI_AWADDR),
                .M_AXI_AWADDR(npu_dma_AWADDR),
                .S_AXI_AWLEN(NPU_DMA_AXI_AWLEN),
                .M_AXI_AWLEN(npu_dma_AWLEN),
                .S_AXI_AWSIZE(NPU_DMA_AXI_AWSIZE),
                .M_AXI_AWSIZE(npu_dma_AWSIZE),
                .S_AXI_AWBURST(NPU_DMA_AXI_AWBURST),
                .M_AXI_AWBURST(npu_dma_AWBURST),
                .S_AXI_AWLOCK(NPU_DMA_AXI_AWLOCK),
                .M_AXI_AWLOCK(npu_dma_AWLOCK),
                .S_AXI_AWCACHE(NPU_DMA_AXI_AWCACHE),
                .M_AXI_AWCACHE(npu_dma_AWCACHE),
                .S_AXI_AWPROT(NPU_DMA_AXI_AWPROT),
                .M_AXI_AWPROT(npu_dma_AWPROT),
                .S_AXI_AWQOS(NPU_DMA_AXI_AWQOS),
                .M_AXI_AWQOS(npu_dma_AWQOS),
                .S_AXI_AWVALID(NPU_DMA_AXI_AWVALID),
                .M_AXI_AWVALID(npu_dma_AWVALID),
                .S_AXI_AWREADY(NPU_DMA_AXI_AWREADY),
                .M_AXI_AWREADY(npu_dma_AWREADY),
                .S_AXI_WDATA(NPU_DMA_AXI_WDATA),
                .M_AXI_WDATA(npu_dma_WDATA),
                .S_AXI_WSTRB(NPU_DMA_AXI_WSTRB),
                .M_AXI_WSTRB(npu_dma_WSTRB),
                .S_AXI_WLAST(NPU_DMA_AXI_WLAST),
                .M_AXI_WLAST(npu_dma_WLAST),
                .S_AXI_WVALID(NPU_DMA_AXI_WVALID),
                .M_AXI_WVALID(npu_dma_WVALID),
                .S_AXI_WREADY(NPU_DMA_AXI_WREADY),
                .M_AXI_WREADY(npu_dma_WREADY),
                .S_AXI_BID(NPU_DMA_AXI_BID),
                .M_AXI_BID(npu_dma_BID),
                .S_AXI_BRESP(NPU_DMA_AXI_BRESP),
                .M_AXI_BRESP(npu_dma_BRESP),
                .S_AXI_BVALID(NPU_DMA_AXI_BVALID),
                .M_AXI_BVALID(npu_dma_BVALID),
                .S_AXI_BREADY(NPU_DMA_AXI_BREADY),
                .M_AXI_BREADY(npu_dma_BREADY),
                .S_AXI_ARID(NPU_DMA_AXI_ARID),
                .M_AXI_ARID(npu_dma_ARID),
                .S_AXI_ARADDR(NPU_DMA_AXI_ARADDR),
                .M_AXI_ARADDR(npu_dma_ARADDR),
                .S_AXI_ARLEN(NPU_DMA_AXI_ARLEN),
                .M_AXI_ARLEN(npu_dma_ARLEN),
                .S_AXI_ARSIZE(NPU_DMA_AXI_ARSIZE),
                .M_AXI_ARSIZE(npu_dma_ARSIZE),
                .S_AXI_ARBURST(NPU_DMA_AXI_ARBURST),
                .M_AXI_ARBURST(npu_dma_ARBURST),
                .S_AXI_ARLOCK(NPU_DMA_AXI_ARLOCK),
                .M_AXI_ARLOCK(npu_dma_ARLOCK),
                .S_AXI_ARCACHE(NPU_DMA_AXI_ARCACHE),
                .M_AXI_ARCACHE(npu_dma_ARCACHE),
                .S_AXI_ARPROT(NPU_DMA_AXI_ARPROT),
                .M_AXI_ARPROT(npu_dma_ARPROT),
                .S_AXI_ARQOS(NPU_DMA_AXI_ARQOS),
                .M_AXI_ARQOS(npu_dma_ARQOS),
                .S_AXI_ARVALID(NPU_DMA_AXI_ARVALID),
                .M_AXI_ARVALID(npu_dma_ARVALID),
                .S_AXI_ARREADY(NPU_DMA_AXI_ARREADY),
                .M_AXI_ARREADY(npu_dma_ARREADY),
                .S_AXI_RID(NPU_DMA_AXI_RID),
                .M_AXI_RID(npu_dma_RID),
                .S_AXI_RDATA(NPU_DMA_AXI_RDATA),
                .M_AXI_RDATA(npu_dma_RDATA),
                .S_AXI_RRESP(NPU_DMA_AXI_RRESP),
                .M_AXI_RRESP(npu_dma_RRESP),
                .S_AXI_RLAST(NPU_DMA_AXI_RLAST),
                .M_AXI_RLAST(npu_dma_RLAST),
                .S_AXI_RVALID(NPU_DMA_AXI_RVALID),
                .M_AXI_RVALID(npu_dma_RVALID),
                .S_AXI_RREADY(NPU_DMA_AXI_RREADY),
                .M_AXI_RREADY(npu_dma_RREADY)
            );
        end else begin : gen_no_npu_axi
            assign npu_dma_AWID = '0;
            assign npu_dma_AWADDR = '0;
            assign npu_dma_AWLEN = '0;
            assign npu_dma_AWSIZE = '0;
            assign npu_dma_AWBURST = '0;
            assign npu_dma_AWLOCK = '0;
            assign npu_dma_AWCACHE = '0;
            assign npu_dma_AWPROT = '0;
            assign npu_dma_AWQOS = '0;
            assign npu_dma_AWVALID = '0;
            assign NPU_DMA_AXI_AWREADY = '0;
            assign npu_dma_WDATA = '0;
            assign npu_dma_WSTRB = '0;
            assign npu_dma_WLAST = '0;
            assign npu_dma_WVALID = '0;
            assign NPU_DMA_AXI_WREADY = '0;
            assign NPU_DMA_AXI_BID = '0;
            assign NPU_DMA_AXI_BRESP = '0;
            assign NPU_DMA_AXI_BVALID = '0;
            assign npu_dma_BREADY = '0;
            assign npu_dma_ARID = '0;
            assign npu_dma_ARADDR = '0;
            assign npu_dma_ARLEN = '0;
            assign npu_dma_ARSIZE = '0;
            assign npu_dma_ARBURST = '0;
            assign npu_dma_ARLOCK = '0;
            assign npu_dma_ARCACHE = '0;
            assign npu_dma_ARPROT = '0;
            assign npu_dma_ARQOS = '0;
            assign npu_dma_ARVALID = '0;
            assign NPU_DMA_AXI_ARREADY = '0;
            assign NPU_DMA_AXI_RID = '0;
            assign NPU_DMA_AXI_RDATA = '0;
            assign NPU_DMA_AXI_RRESP = '0;
            assign NPU_DMA_AXI_RLAST = '0;
            assign NPU_DMA_AXI_RVALID = '0;
            assign npu_dma_RREADY = '0;
        end
    endgenerate

    // ========================================================================
    // 2. APB 外设总线与外设中断汇聚信号
    // ========================================================================
    // AXI2APB 桥与外设槽位信号：APB 时钟与复位由系统时钟直接派生
    logic                           S_AXI_ACLK;
    logic                           S_AXI_ARESETN;
    logic [     `APB_DEV_COUNT-1:0] PSEL;
    logic                           PENABLE;
    logic [    `APB_ADDR_WIDTH-1:0] PADDR;
    logic                           PWRITE;
    logic [                  31:0] PWDATA;
    logic [                  31:0] PRDATA        [`APB_DEV_COUNT];
    logic [     `APB_DEV_COUNT-1:0] PREADY;
    logic [     `APB_DEV_COUNT-1:0] PSLVERR;

    // S_AXI_* 连接 AXI2APB 桥，是互连访问 APB 外设窗口时使用的 AXI4-Full 从端接口
    logic [`BUS_ID_WIDTH-1:0] S_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] S_AXI_AWADDR;
    logic [7:0] S_AXI_AWLEN;
    logic [2:0] S_AXI_AWSIZE;
    logic [1:0] S_AXI_AWBURST;
    logic S_AXI_AWLOCK;
    logic [3:0] S_AXI_AWCACHE;
    logic [                    2:0] S_AXI_AWPROT;
    logic [3:0] S_AXI_AWQOS;
    logic                           S_AXI_AWVALID;
    logic                           S_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] S_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] S_AXI_WSTRB;
    logic S_AXI_WLAST;
    logic                           S_AXI_WVALID;
    logic                           S_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0] S_AXI_BID;
    logic [                    1:0] S_AXI_BRESP;
    logic                           S_AXI_BVALID;
    logic                           S_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0] S_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] S_AXI_ARADDR;
    logic [7:0] S_AXI_ARLEN;
    logic [2:0] S_AXI_ARSIZE;
    logic [1:0] S_AXI_ARBURST;
    logic S_AXI_ARLOCK;
    logic [3:0] S_AXI_ARCACHE;
    logic [                    2:0] S_AXI_ARPROT;
    logic [3:0] S_AXI_ARQOS;
    logic                           S_AXI_ARVALID;
    logic                           S_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] S_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] S_AXI_RDATA;
    logic [                    1:0] S_AXI_RRESP;
    logic S_AXI_RLAST;
    logic                           S_AXI_RVALID;
    logic                           S_AXI_RREADY;

    // PCLK 与 PRESETn 由 AXI2APB 桥从系统时钟和复位直接产生，供所有 APB 外设使用
    logic                           PCLK;
    logic                           PRESETn;

    // 以下信号收集各外设的事件和中断请求，再按固定槽位组成 irq_vec
    logic uart0_event, uart1_event;
    logic spi_events;
    logic i2c0_interrupt, i2c1_interrupt;
    logic gpio0_interrupt, gpio1_interrupt;
    logic [ 3:0] timer_events;

    // 中断向量按固定槽位送入 CLINT/PLIC；外设关闭时对应位由 perip_top 置零
    logic [10:0] irq_vec;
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

    // ========================================================================
    // 3. 处理器核主端 AXI4-Full 通道（IFU 取指 M0 与 EXU 访存 M1）
    // ========================================================================
    // M0_AXI_* services IFU fetches and M1_AXI_* serves EXU data accesses.
    // Both are native AXI4-Full channels.
    logic [`BUS_ID_WIDTH-1:0] M0_AXI_ARID;
    logic [`INST_ADDR_WIDTH-1:0] M0_AXI_ARADDR;
    logic [7:0] M0_AXI_ARLEN;
    logic [2:0] M0_AXI_ARSIZE;
    logic [1:0] M0_AXI_ARBURST;
    logic M0_AXI_ARLOCK;
    logic [3:0] M0_AXI_ARCACHE;
    logic [                 2:0] M0_AXI_ARPROT;
    logic [3:0] M0_AXI_ARQOS;
    logic                        M0_AXI_ARVALID;
    logic                        M0_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] M0_AXI_RID;
    logic [`BUS_DATA_WIDTH-1:0]  M0_AXI_RDATA;
    logic [                 1:0] M0_AXI_RRESP;
    logic                        M0_AXI_RLAST;
    logic                        M0_AXI_RVALID;
    logic                        M0_AXI_RREADY;

    logic [`BUS_ID_WIDTH-1:0] M1_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] M1_AXI_AWADDR;
    logic [7:0] M1_AXI_AWLEN;
    logic [2:0] M1_AXI_AWSIZE;
    logic [1:0] M1_AXI_AWBURST;
    logic M1_AXI_AWLOCK;
    logic [3:0] M1_AXI_AWCACHE;
    logic [                 2:0] M1_AXI_AWPROT;
    logic [3:0] M1_AXI_AWQOS;
    logic                        M1_AXI_AWVALID;
    logic                        M1_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] M1_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB;
    logic                        M1_AXI_WLAST;
    logic                        M1_AXI_WVALID;
    logic                        M1_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0] M1_AXI_BID;
    logic [                 1:0] M1_AXI_BRESP;
    logic                        M1_AXI_BVALID;
    logic                        M1_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0] M1_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] M1_AXI_ARADDR;
    logic [7:0] M1_AXI_ARLEN;
    logic [2:0] M1_AXI_ARSIZE;
    logic [1:0] M1_AXI_ARBURST;
    logic M1_AXI_ARLOCK;
    logic [3:0] M1_AXI_ARCACHE;
    logic [                 2:0] M1_AXI_ARPROT;
    logic [3:0] M1_AXI_ARQOS;
    logic                        M1_AXI_ARVALID;
    logic                        M1_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] M1_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] M1_AXI_RDATA;
    logic [                 1:0] M1_AXI_RRESP;
    logic                        M1_AXI_RLAST;
    logic                        M1_AXI_RVALID;
    logic                        M1_AXI_RREADY;

    // ========================================================================
    // 4. 处理器核直连紧耦合存储器本地端口（ITCM / DTCM）
    // ========================================================================
    // 处理器核直连紧耦合存储器（ITCM/DTCM）本地端口信号
    logic                           core_itcm_req;
    logic [   `ITCM_ADDR_WIDTH-1:0] core_itcm_addr;
    logic                           core_itcm_gnt;
    logic [    `BUS_DATA_WIDTH-1:0] core_itcm_rdata;
    logic                           core_itcm_rvalid;

    logic                           core_dtcm_re;
    logic [   `DTCM_ADDR_WIDTH-1:0] core_dtcm_raddr;
    logic [    `BUS_DATA_WIDTH-1:0] core_dtcm_rdata;
    logic                           core_dtcm_rvalid;
    logic                           core_dtcm_we;
    logic [(`BUS_DATA_WIDTH/8)-1:0] core_dtcm_wstrb;
    logic [   `DTCM_ADDR_WIDTH-1:0] core_dtcm_waddr;
    logic [    `BUS_DATA_WIDTH-1:0] core_dtcm_wdata;
    logic                           core_dtcm_gnt;
    logic                           core_dtcm_axi_rd_busy;

    // ========================================================================
    // 5. 片上存储器从端 AXI4-Full 通道（主 SRAM / BootROM / ITCM / DTCM 后门）
    // ========================================================================
    // SRAM_AXI_* 连接统一总线 SRAM（0x8000_0000，256 KB）
    logic [      `BUS_ID_WIDTH-1:0] SRAM_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] SRAM_AXI_AWADDR;
    logic [                    7:0] SRAM_AXI_AWLEN;
    logic [                    2:0] SRAM_AXI_AWSIZE;
    logic [                    1:0] SRAM_AXI_AWBURST;
    logic                           SRAM_AXI_AWLOCK;
    logic [                    3:0] SRAM_AXI_AWCACHE;
    logic [                    2:0] SRAM_AXI_AWPROT;
    logic [                    3:0] SRAM_AXI_AWQOS;
    logic                           SRAM_AXI_AWVALID;
    logic                           SRAM_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] SRAM_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] SRAM_AXI_WSTRB;
    logic                           SRAM_AXI_WLAST;
    logic                           SRAM_AXI_WVALID;
    logic                           SRAM_AXI_WREADY;
    logic [      `BUS_ID_WIDTH-1:0] SRAM_AXI_BID;
    logic [                    1:0] SRAM_AXI_BRESP;
    logic                           SRAM_AXI_BVALID;
    logic                           SRAM_AXI_BREADY;
    logic [      `BUS_ID_WIDTH-1:0] SRAM_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] SRAM_AXI_ARADDR;
    logic [                    7:0] SRAM_AXI_ARLEN;
    logic [                    2:0] SRAM_AXI_ARSIZE;
    logic [                    1:0] SRAM_AXI_ARBURST;
    logic                           SRAM_AXI_ARLOCK;
    logic [                    3:0] SRAM_AXI_ARCACHE;
    logic [                    2:0] SRAM_AXI_ARPROT;
    logic [                    3:0] SRAM_AXI_ARQOS;
    logic                           SRAM_AXI_ARVALID;
    logic                           SRAM_AXI_ARREADY;
    logic [      `BUS_ID_WIDTH-1:0] SRAM_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] SRAM_AXI_RDATA;
    logic [                    1:0] SRAM_AXI_RRESP;
    logic                           SRAM_AXI_RLAST;
    logic                           SRAM_AXI_RVALID;
    logic                           SRAM_AXI_RREADY;
    // 连接 RAM 控制器的读数据辅助输出，避免具名端口悬空告警
    logic [    `BUS_DATA_WIDTH-1:0] SRAM_AXI_RDATA_RAW;
    logic [    `BUS_DATA_WIDTH-1:0] SRAM_AXI_RDATA_FIFO_HEAD;
    logic                           SRAM_AXI_RDATA_FIFO_NONEMPTY;

    // BOOTROM_AXI_* 连接片上 BootROM（0x0001_0000，4 KB）
    logic [      `BUS_ID_WIDTH-1:0] BOOTROM_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] BOOTROM_AXI_AWADDR;
    logic [                    7:0] BOOTROM_AXI_AWLEN;
    logic [                    2:0] BOOTROM_AXI_AWSIZE;
    logic [                    1:0] BOOTROM_AXI_AWBURST;
    logic                           BOOTROM_AXI_AWVALID;
    logic                           BOOTROM_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] BOOTROM_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] BOOTROM_AXI_WSTRB;
    logic                           BOOTROM_AXI_WLAST;
    logic                           BOOTROM_AXI_WVALID;
    logic                           BOOTROM_AXI_WREADY;
    logic [      `BUS_ID_WIDTH-1:0] BOOTROM_AXI_BID;
    logic [                    1:0] BOOTROM_AXI_BRESP;
    logic                           BOOTROM_AXI_BVALID;
    logic                           BOOTROM_AXI_BREADY;
    logic [      `BUS_ID_WIDTH-1:0] BOOTROM_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] BOOTROM_AXI_ARADDR;
    logic [                    7:0] BOOTROM_AXI_ARLEN;
    logic [                    2:0] BOOTROM_AXI_ARSIZE;
    logic [                    1:0] BOOTROM_AXI_ARBURST;
    logic                           BOOTROM_AXI_ARVALID;
    logic                           BOOTROM_AXI_ARREADY;
    logic [      `BUS_ID_WIDTH-1:0] BOOTROM_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] BOOTROM_AXI_RDATA;
    logic [                    1:0] BOOTROM_AXI_RRESP;
    logic                           BOOTROM_AXI_RLAST;
    logic                           BOOTROM_AXI_RVALID;
    logic                           BOOTROM_AXI_RREADY;

    // ITCM_AXI_* 连接 ITCM AXI4 后门从端（0x0800_0000，32 KB）
    logic [      `BUS_ID_WIDTH-1:0] ITCM_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] ITCM_AXI_AWADDR;
    logic [                    7:0] ITCM_AXI_AWLEN;
    logic [                    2:0] ITCM_AXI_AWSIZE;
    logic [                    1:0] ITCM_AXI_AWBURST;
    logic                           ITCM_AXI_AWVALID;
    logic                           ITCM_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] ITCM_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] ITCM_AXI_WSTRB;
    logic                           ITCM_AXI_WLAST;
    logic                           ITCM_AXI_WVALID;
    logic                           ITCM_AXI_WREADY;
    logic [      `BUS_ID_WIDTH-1:0] ITCM_AXI_BID;
    logic [                    1:0] ITCM_AXI_BRESP;
    logic                           ITCM_AXI_BVALID;
    logic                           ITCM_AXI_BREADY;
    logic [      `BUS_ID_WIDTH-1:0] ITCM_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] ITCM_AXI_ARADDR;
    logic [                    7:0] ITCM_AXI_ARLEN;
    logic [                    2:0] ITCM_AXI_ARSIZE;
    logic [                    1:0] ITCM_AXI_ARBURST;
    logic                           ITCM_AXI_ARVALID;
    logic                           ITCM_AXI_ARREADY;
    logic [      `BUS_ID_WIDTH-1:0] ITCM_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] ITCM_AXI_RDATA;
    logic [                    1:0] ITCM_AXI_RRESP;
    logic                           ITCM_AXI_RLAST;
    logic                           ITCM_AXI_RVALID;
    logic                           ITCM_AXI_RREADY;

    // DTCM_AXI_* 连接 DTCM AXI4 后门从端（0x0900_0000，16 KB）
    logic [      `BUS_ID_WIDTH-1:0] DTCM_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] DTCM_AXI_AWADDR;
    logic [                    7:0] DTCM_AXI_AWLEN;
    logic [                    2:0] DTCM_AXI_AWSIZE;
    logic [                    1:0] DTCM_AXI_AWBURST;
    logic                           DTCM_AXI_AWVALID;
    logic                           DTCM_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] DTCM_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] DTCM_AXI_WSTRB;
    logic                           DTCM_AXI_WLAST;
    logic                           DTCM_AXI_WVALID;
    logic                           DTCM_AXI_WREADY;
    logic [      `BUS_ID_WIDTH-1:0] DTCM_AXI_BID;
    logic [                    1:0] DTCM_AXI_BRESP;
    logic                           DTCM_AXI_BVALID;
    logic                           DTCM_AXI_BREADY;
    logic [      `BUS_ID_WIDTH-1:0] DTCM_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] DTCM_AXI_ARADDR;
    logic [                    7:0] DTCM_AXI_ARLEN;
    logic [                    2:0] DTCM_AXI_ARSIZE;
    logic [                    1:0] DTCM_AXI_ARBURST;
    logic                           DTCM_AXI_ARVALID;
    logic                           DTCM_AXI_ARREADY;
    logic [      `BUS_ID_WIDTH-1:0] DTCM_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] DTCM_AXI_RDATA;
    logic [                    1:0] DTCM_AXI_RRESP;
    logic                           DTCM_AXI_RLAST;
    logic                           DTCM_AXI_RVALID;
    logic                           DTCM_AXI_RREADY;

    // ========================================================================
    // 6. 中断控制器从端 AXI4-Full 通道（CLINT OM1 / PLIC OM2）与内部 GPIO 方向
    // ========================================================================
    // OM1_AXI_* 连接 CLINT 的 AXI4-Full 从端。
    logic                           OM1_AXI_ACLK;
    logic                           OM1_AXI_ARESETN;
    logic [`BUS_ID_WIDTH-1:0] OM1_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_AWADDR;
    logic [7:0] OM1_AXI_AWLEN;
    logic [2:0] OM1_AXI_AWSIZE;
    logic [1:0] OM1_AXI_AWBURST;
    logic OM1_AXI_AWLOCK;
    logic [3:0] OM1_AXI_AWCACHE;
    logic [                    2:0] OM1_AXI_AWPROT;
    logic [3:0] OM1_AXI_AWQOS;
    logic                           OM1_AXI_AWVALID;
    logic                           OM1_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] OM1_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] OM1_AXI_WSTRB;
    logic OM1_AXI_WLAST;
    logic                           OM1_AXI_WVALID;
    logic                           OM1_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0] OM1_AXI_BID;
    logic [                    1:0] OM1_AXI_BRESP;
    logic                           OM1_AXI_BVALID;
    logic                           OM1_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0] OM1_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] OM1_AXI_ARADDR;
    logic [7:0] OM1_AXI_ARLEN;
    logic [2:0] OM1_AXI_ARSIZE;
    logic [1:0] OM1_AXI_ARBURST;
    logic OM1_AXI_ARLOCK;
    logic [3:0] OM1_AXI_ARCACHE;
    logic [                    2:0] OM1_AXI_ARPROT;
    logic [3:0] OM1_AXI_ARQOS;
    logic                           OM1_AXI_ARVALID;
    logic                           OM1_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] OM1_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] OM1_AXI_RDATA;
    logic [                    1:0] OM1_AXI_RRESP;
    logic OM1_AXI_RLAST;
    logic                           OM1_AXI_RVALID;
    logic                           OM1_AXI_RREADY;

    // OM2_AXI_* 连接 PLIC 的 AXI4-Full 从端。
    logic                           OM2_AXI_ACLK;
    logic                           OM2_AXI_ARESETN;
    logic [`BUS_ID_WIDTH-1:0] OM2_AXI_AWID;
    logic [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_AWADDR;
    logic [7:0] OM2_AXI_AWLEN;
    logic [2:0] OM2_AXI_AWSIZE;
    logic [1:0] OM2_AXI_AWBURST;
    logic OM2_AXI_AWLOCK;
    logic [3:0] OM2_AXI_AWCACHE;
    logic [                    2:0] OM2_AXI_AWPROT;
    logic [3:0] OM2_AXI_AWQOS;
    logic                           OM2_AXI_AWVALID;
    logic                           OM2_AXI_AWREADY;
    logic [    `BUS_DATA_WIDTH-1:0] OM2_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] OM2_AXI_WSTRB;
    logic OM2_AXI_WLAST;
    logic                           OM2_AXI_WVALID;
    logic                           OM2_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0] OM2_AXI_BID;
    logic [                    1:0] OM2_AXI_BRESP;
    logic                           OM2_AXI_BVALID;
    logic                           OM2_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0] OM2_AXI_ARID;
    logic [    `BUS_ADDR_WIDTH-1:0] OM2_AXI_ARADDR;
    logic [7:0] OM2_AXI_ARLEN;
    logic [2:0] OM2_AXI_ARSIZE;
    logic [1:0] OM2_AXI_ARBURST;
    logic OM2_AXI_ARLOCK;
    logic [3:0] OM2_AXI_ARCACHE;
    logic [                    2:0] OM2_AXI_ARPROT;
    logic [3:0] OM2_AXI_ARQOS;
    logic                           OM2_AXI_ARVALID;
    logic                           OM2_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] OM2_AXI_RID;
    logic [    `BUS_DATA_WIDTH-1:0] OM2_AXI_RDATA;
    logic [                    1:0] OM2_AXI_RRESP;
    logic OM2_AXI_RLAST;
    logic                           OM2_AXI_RVALID;
    logic                           OM2_AXI_RREADY;

    // gpio*_dir 在内部使用“高电平表示输出”的定义，文件末尾再转换为板级端口电平
    logic [31:0] gpio0_dir;
    logic [31:0] gpio1_dir;

    // ========================================================================
    // 7. 处理器核与 CLINT 异常、中断与 CSR 交互信号
    // ========================================================================
    // clint_* 在处理器核与 CLINT 之间传递异常、返回跳转、CSR、存储访问和中断控制信息
    logic [`INST_ADDR_WIDTH-1:0] clint_int_addr_i;
    logic                        clint_int_jump_i;
    logic                        clint_int_assert_i;
    logic [`INST_ADDR_WIDTH-1:0] clint_inst_addr_o;
    logic [`INST_DATA_WIDTH-1:0] clint_inst_data_o;
    logic                        clint_inst_valid_o;
    logic                        clint_inst_len_2_o;
    logic                        clint_jump_flag_o;
    logic [`INST_ADDR_WIDTH-1:0] clint_jump_addr_o;
    logic [`CU_BUS_WIDTH-1:0]    clint_stall_flag_o;
    logic                        clint_atom_opt_busy_o;
    logic                        clint_sys_op_ecall_o;
    logic                        clint_sys_op_ebreak_o;
    logic                        clint_sys_op_mret_o;
    logic                        clint_illegal_inst_o;
    logic                        clint_misaligned_load_o;
    logic                        clint_misaligned_store_o;
    logic                        clint_misaligned_fetch_o;
    logic                        clint_exu_stall_o;
    logic                        clint_csr_irq_hold_o;
    logic                        clint_we_i;
    logic [`BUS_ADDR_WIDTH-1:0]  clint_waddr_i;
    logic [`BUS_ADDR_WIDTH-1:0]  clint_raddr_i;
    logic [`REG_DATA_WIDTH-1:0]  clint_data_i;
    logic [`REG_DATA_WIDTH-1:0]  clint_data_o;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mtvec_o;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mepc_o;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mstatus_o;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mie_o;
    logic                        clint_ext_int_req;

    // 监管态与 MMU 互连信号（core_top <-> clint <-> plic）
    wire                        clint_priv_we;
    wire [1:0]                  clint_priv_next;
    wire [63:0]                 clint_mtime;
    wire                        clint_timer_irq;
    wire                        clint_soft_irq;
    wire                        plic_seip;
    wire                        clint_sys_op_sret_o;
    wire                        clint_inst_access_fault_o;
    wire                        clint_load_access_fault_o;
    wire                        clint_store_access_fault_o;
    wire                        clint_inst_page_fault_o;
    wire                        clint_load_page_fault_o;
    wire                        clint_store_page_fault_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_fault_addr_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_stvec_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_sepc_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_medeleg_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mideleg_o;
    wire [`REG_DATA_WIDTH-1:0]  clint_csr_mip_o;
    wire [1:0]                  core_cur_priv_o;
    wire [`REG_DATA_WIDTH-1:0]  core_csr_satp_o;
    wire                        core_csr_mstatus_mprv_o;
    wire [1:0]                  core_csr_mstatus_mpp_o;
    wire                        core_csr_mstatus_sum_o;
    wire                        core_csr_mstatus_mxr_o;
    wire                        core_sfence_vma_valid_o;
    wire [`REG_DATA_WIDTH-1:0]  core_sfence_vma_vaddr_o;
    wire                        core_sfence_vma_vaddr_valid_o;
    wire [15:0]                 core_sfence_vma_asid_o;
    wire                        core_sfence_vma_asid_valid_o;

`ifdef ALKAID_ENABLE_LINUX_SOC
    // Linux 串口中断请求（连接至 PLIC 中断源 ID 1）
    wire                        linux_uart0_irq;
`else
    // 非 Linux SoC 模式下用哑线吸收 core_top 的 8 个 MMU 性能计数脉冲输出，消除 PINMISSING 告警
    /* verilator lint_off UNUSED */
    logic unused_perf_itlb_hit;
    logic unused_perf_itlb_miss;
    logic unused_perf_dtlb_hit;
    logic unused_perf_dtlb_miss;
    logic unused_perf_stlb_hit;
    logic unused_perf_stlb_miss;
    logic unused_perf_ptw_req;
    logic unused_perf_coalesced_fills;
    /* verilator lint_on UNUSED */
`endif

    // 默认短流水配置启用 USE_LEGACY_BPU，因为把循环分支全部延后到 EXU 判定会降低指令吞吐
    // 浅流水的跳转地址修正开销不足以抵消该损失，性能配置通过 ENABLE_BPU_ENHANCED 显式选择增强预测器
    localparam bit USE_LEGACY_BPU =
        (ENABLE_LSU_HOT_CACHE || !ENABLE_BPU_ENHANCED);
    // DTCM 现已核心直连（不经过 AXI 与 DCache），同步读端口具有确定性单拍时延，
    // 因此启用 DTCM Load 前瞻以获得单周期数据访问性能。
    localparam bit USE_DTCM_LOAD_LOOKAHEAD = 1'b1;
    // ========================================================================
    // 8. JTAG 片上调试子系统信号、ndmreset 复位与 M1/SBA 合路例化
    // ========================================================================
    // 调试模块与核间连线、ndmreset 派生复位以及 SBA/M1 合路总线信号
    logic        dm_ndmreset;
    logic        soc_rst_n;
    logic        dbg_halt_req;
    logic        dbg_resume_req;
    logic        dbg_resethaltreq;
    logic        dbg_halted;
    logic        dbg_resume_ack;
    logic        dbg_gpr_we;
    logic [4:0]  dbg_gpr_addr;
    logic [31:0] dbg_gpr_wdata;
    logic [31:0] dbg_gpr_rdata;
    logic        dbg_csr_we;
    logic [11:0] dbg_csr_addr;
    logic [31:0] dbg_csr_wdata;
    logic [31:0] dbg_csr_rdata;
    logic        dbg_progbuf_run;
    logic        dbg_progbuf_done;
    logic [31:0] dbg_progbuf0;
    logic [31:0] dbg_progbuf1;
    logic [31:0] dbg_progbuf2;
    logic [31:0] dbg_progbuf3;

    logic [`BUS_ID_WIDTH-1:0]       SBA_AXI_AWID;
    logic [`BUS_ADDR_WIDTH-1:0]     SBA_AXI_AWADDR;
    logic [7:0]                     SBA_AXI_AWLEN;
    logic [2:0]                     SBA_AXI_AWSIZE;
    logic [1:0]                     SBA_AXI_AWBURST;
    logic                           SBA_AXI_AWLOCK;
    logic [3:0]                     SBA_AXI_AWCACHE;
    logic [2:0]                     SBA_AXI_AWPROT;
    logic [3:0]                     SBA_AXI_AWQOS;
    logic                           SBA_AXI_AWVALID;
    logic                           SBA_AXI_AWREADY;
    logic [`BUS_DATA_WIDTH-1:0]     SBA_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] SBA_AXI_WSTRB;
    logic                           SBA_AXI_WLAST;
    logic                           SBA_AXI_WVALID;
    logic                           SBA_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0]       SBA_AXI_BID;
    logic [1:0]                     SBA_AXI_BRESP;
    logic                           SBA_AXI_BVALID;
    logic                           SBA_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0]       SBA_AXI_ARID;
    logic [`BUS_ADDR_WIDTH-1:0]     SBA_AXI_ARADDR;
    logic [7:0]                     SBA_AXI_ARLEN;
    logic [2:0]                     SBA_AXI_ARSIZE;
    logic [1:0]                     SBA_AXI_ARBURST;
    logic                           SBA_AXI_ARLOCK;
    logic [3:0]                     SBA_AXI_ARCACHE;
    logic [2:0]                     SBA_AXI_ARPROT;
    logic [3:0]                     SBA_AXI_ARQOS;
    logic                           SBA_AXI_ARVALID;
    logic                           SBA_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0]       SBA_AXI_RID;
    logic [`BUS_DATA_WIDTH-1:0]     SBA_AXI_RDATA;
    logic [1:0]                     SBA_AXI_RRESP;
    logic                           SBA_AXI_RLAST;
    logic                           SBA_AXI_RVALID;
    logic                           SBA_AXI_RREADY;

    logic [`BUS_ID_WIDTH-1:0]       XBAR_M1_AXI_AWID;
    logic [`BUS_ADDR_WIDTH-1:0]     XBAR_M1_AXI_AWADDR;
    logic [7:0]                     XBAR_M1_AXI_AWLEN;
    logic [2:0]                     XBAR_M1_AXI_AWSIZE;
    logic [1:0]                     XBAR_M1_AXI_AWBURST;
    logic                           XBAR_M1_AXI_AWLOCK;
    logic [3:0]                     XBAR_M1_AXI_AWCACHE;
    logic [2:0]                     XBAR_M1_AXI_AWPROT;
    logic [3:0]                     XBAR_M1_AXI_AWQOS;
    logic                           XBAR_M1_AXI_AWVALID;
    logic                           XBAR_M1_AXI_AWREADY;
    logic [`BUS_DATA_WIDTH-1:0]     XBAR_M1_AXI_WDATA;
    logic [(`BUS_DATA_WIDTH/8)-1:0] XBAR_M1_AXI_WSTRB;
    logic                           XBAR_M1_AXI_WLAST;
    logic                           XBAR_M1_AXI_WVALID;
    logic                           XBAR_M1_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0]       XBAR_M1_AXI_BID;
    logic [1:0]                     XBAR_M1_AXI_BRESP;
    logic                           XBAR_M1_AXI_BVALID;
    logic                           XBAR_M1_AXI_BREADY;
    logic [`BUS_ID_WIDTH-1:0]       XBAR_M1_AXI_ARID;
    logic [`BUS_ADDR_WIDTH-1:0]     XBAR_M1_AXI_ARADDR;
    logic [7:0]                     XBAR_M1_AXI_ARLEN;
    logic [2:0]                     XBAR_M1_AXI_ARSIZE;
    logic [1:0]                     XBAR_M1_AXI_ARBURST;
    logic                           XBAR_M1_AXI_ARLOCK;
    logic [3:0]                     XBAR_M1_AXI_ARCACHE;
    logic [2:0]                     XBAR_M1_AXI_ARPROT;
    logic [3:0]                     XBAR_M1_AXI_ARQOS;
    logic                           XBAR_M1_AXI_ARVALID;
    logic                           XBAR_M1_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0]       XBAR_M1_AXI_RID;
    logic [`BUS_DATA_WIDTH-1:0]     XBAR_M1_AXI_RDATA;
    logic [1:0]                     XBAR_M1_AXI_RRESP;
    logic                           XBAR_M1_AXI_RLAST;
    logic                           XBAR_M1_AXI_RVALID;
    logic                           XBAR_M1_AXI_RREADY;

    assign soc_rst_n = rst_n & ~dm_ndmreset;

    generate
        if (ENABLE_JTAG_DM) begin : gen_jtag_dm
            jtag_dm_top #(
                .IDCODE_VALUE(32'h1E20_0A6D),
                .ID_WIDTH    (`BUS_ID_WIDTH),
                .ADDR_WIDTH  (`BUS_ADDR_WIDTH),
                .DATA_WIDTH  (`BUS_DATA_WIDTH)
            ) u_jtag_dm (
                .clk               (clk),
                .rst_n             (rst_n),
                .jtag_tck_i        (jtag_tck_i),
                .jtag_tms_i        (jtag_tms_i),
                .jtag_tdi_i        (jtag_tdi_i),
                .jtag_tdo_o        (jtag_tdo_o),
                .jtag_trst_n_i     (jtag_trst_n_i),
                .ndmreset_o        (dm_ndmreset),
                .dbg_halt_req_o    (dbg_halt_req),
                .dbg_resume_req_o  (dbg_resume_req),
                .dbg_resethaltreq_o(dbg_resethaltreq),
                .core_halted_i     (dbg_halted),
                .core_resume_ack_i (dbg_resume_ack),
                .dbg_gpr_we_o      (dbg_gpr_we),
                .dbg_gpr_addr_o    (dbg_gpr_addr),
                .dbg_gpr_wdata_o   (dbg_gpr_wdata),
                .dbg_gpr_rdata_i   (dbg_gpr_rdata),
                .dbg_csr_we_o      (dbg_csr_we),
                .dbg_csr_addr_o    (dbg_csr_addr),
                .dbg_csr_wdata_o   (dbg_csr_wdata),
                .dbg_csr_rdata_i   (dbg_csr_rdata),
                .dbg_progbuf_run_o (dbg_progbuf_run),
                .dbg_progbuf_done_i(dbg_progbuf_done),
                .dbg_progbuf0_o    (dbg_progbuf0),
                .dbg_progbuf1_o    (dbg_progbuf1),
                .dbg_progbuf2_o    (dbg_progbuf2),
                .dbg_progbuf3_o    (dbg_progbuf3),
                .SBA_AXI_AWID      (SBA_AXI_AWID),
                .SBA_AXI_AWADDR    (SBA_AXI_AWADDR),
                .SBA_AXI_AWLEN     (SBA_AXI_AWLEN),
                .SBA_AXI_AWSIZE    (SBA_AXI_AWSIZE),
                .SBA_AXI_AWBURST   (SBA_AXI_AWBURST),
                .SBA_AXI_AWLOCK    (SBA_AXI_AWLOCK),
                .SBA_AXI_AWCACHE   (SBA_AXI_AWCACHE),
                .SBA_AXI_AWPROT    (SBA_AXI_AWPROT),
                .SBA_AXI_AWQOS     (SBA_AXI_AWQOS),
                .SBA_AXI_AWVALID   (SBA_AXI_AWVALID),
                .SBA_AXI_AWREADY   (SBA_AXI_AWREADY),
                .SBA_AXI_WDATA     (SBA_AXI_WDATA),
                .SBA_AXI_WSTRB     (SBA_AXI_WSTRB),
                .SBA_AXI_WLAST     (SBA_AXI_WLAST),
                .SBA_AXI_WVALID    (SBA_AXI_WVALID),
                .SBA_AXI_WREADY    (SBA_AXI_WREADY),
                .SBA_AXI_BID       (SBA_AXI_BID),
                .SBA_AXI_BRESP     (SBA_AXI_BRESP),
                .SBA_AXI_BVALID    (SBA_AXI_BVALID),
                .SBA_AXI_BREADY    (SBA_AXI_BREADY),
                .SBA_AXI_ARID      (SBA_AXI_ARID),
                .SBA_AXI_ARADDR    (SBA_AXI_ARADDR),
                .SBA_AXI_ARLEN     (SBA_AXI_ARLEN),
                .SBA_AXI_ARSIZE    (SBA_AXI_ARSIZE),
                .SBA_AXI_ARBURST   (SBA_AXI_ARBURST),
                .SBA_AXI_ARLOCK    (SBA_AXI_ARLOCK),
                .SBA_AXI_ARCACHE   (SBA_AXI_ARCACHE),
                .SBA_AXI_ARPROT    (SBA_AXI_ARPROT),
                .SBA_AXI_ARQOS     (SBA_AXI_ARQOS),
                .SBA_AXI_ARVALID   (SBA_AXI_ARVALID),
                .SBA_AXI_ARREADY   (SBA_AXI_ARREADY),
                .SBA_AXI_RID       (SBA_AXI_RID),
                .SBA_AXI_RDATA     (SBA_AXI_RDATA),
                .SBA_AXI_RRESP     (SBA_AXI_RRESP),
                .SBA_AXI_RLAST     (SBA_AXI_RLAST),
                .SBA_AXI_RVALID    (SBA_AXI_RVALID),
                .SBA_AXI_RREADY    (SBA_AXI_RREADY)
            );

            axi_m1_dbg_mux #(
                .ID_WIDTH  (`BUS_ID_WIDTH),
                .ADDR_WIDTH(`BUS_ADDR_WIDTH),
                .DATA_WIDTH(`BUS_DATA_WIDTH)
            ) u_axi_m1_dbg_mux (
                .clk           (clk),
                .rst_n         (soc_rst_n),
                .S0_AXI_AWID   (M1_AXI_AWID),
                .S0_AXI_AWADDR (M1_AXI_AWADDR),
                .S0_AXI_AWLEN  (M1_AXI_AWLEN),
                .S0_AXI_AWSIZE (M1_AXI_AWSIZE),
                .S0_AXI_AWBURST(M1_AXI_AWBURST),
                .S0_AXI_AWLOCK (M1_AXI_AWLOCK),
                .S0_AXI_AWCACHE(M1_AXI_AWCACHE),
                .S0_AXI_AWPROT (M1_AXI_AWPROT),
                .S0_AXI_AWQOS  (M1_AXI_AWQOS),
                .S0_AXI_AWVALID(M1_AXI_AWVALID),
                .S0_AXI_AWREADY(M1_AXI_AWREADY),
                .S0_AXI_WDATA  (M1_AXI_WDATA),
                .S0_AXI_WSTRB  (M1_AXI_WSTRB),
                .S0_AXI_WLAST  (M1_AXI_WLAST),
                .S0_AXI_WVALID (M1_AXI_WVALID),
                .S0_AXI_WREADY (M1_AXI_WREADY),
                .S0_AXI_BID    (M1_AXI_BID),
                .S0_AXI_BRESP  (M1_AXI_BRESP),
                .S0_AXI_BVALID (M1_AXI_BVALID),
                .S0_AXI_BREADY (M1_AXI_BREADY),
                .S0_AXI_ARID   (M1_AXI_ARID),
                .S0_AXI_ARADDR (M1_AXI_ARADDR),
                .S0_AXI_ARLEN  (M1_AXI_ARLEN),
                .S0_AXI_ARSIZE (M1_AXI_ARSIZE),
                .S0_AXI_ARBURST(M1_AXI_ARBURST),
                .S0_AXI_ARLOCK (M1_AXI_ARLOCK),
                .S0_AXI_ARCACHE(M1_AXI_ARCACHE),
                .S0_AXI_ARPROT (M1_AXI_ARPROT),
                .S0_AXI_ARQOS  (M1_AXI_ARQOS),
                .S0_AXI_ARVALID(M1_AXI_ARVALID),
                .S0_AXI_ARREADY(M1_AXI_ARREADY),
                .S0_AXI_RID    (M1_AXI_RID),
                .S0_AXI_RDATA  (M1_AXI_RDATA),
                .S0_AXI_RRESP  (M1_AXI_RRESP),
                .S0_AXI_RLAST  (M1_AXI_RLAST),
                .S0_AXI_RVALID (M1_AXI_RVALID),
                .S0_AXI_RREADY (M1_AXI_RREADY),
                .S1_AXI_AWID   (SBA_AXI_AWID),
                .S1_AXI_AWADDR (SBA_AXI_AWADDR),
                .S1_AXI_AWLEN  (SBA_AXI_AWLEN),
                .S1_AXI_AWSIZE (SBA_AXI_AWSIZE),
                .S1_AXI_AWBURST(SBA_AXI_AWBURST),
                .S1_AXI_AWLOCK (SBA_AXI_AWLOCK),
                .S1_AXI_AWCACHE(SBA_AXI_AWCACHE),
                .S1_AXI_AWPROT (SBA_AXI_AWPROT),
                .S1_AXI_AWQOS  (SBA_AXI_AWQOS),
                .S1_AXI_AWVALID(SBA_AXI_AWVALID),
                .S1_AXI_AWREADY(SBA_AXI_AWREADY),
                .S1_AXI_WDATA  (SBA_AXI_WDATA),
                .S1_AXI_WSTRB  (SBA_AXI_WSTRB),
                .S1_AXI_WLAST  (SBA_AXI_WLAST),
                .S1_AXI_WVALID (SBA_AXI_WVALID),
                .S1_AXI_WREADY (SBA_AXI_WREADY),
                .S1_AXI_BID    (SBA_AXI_BID),
                .S1_AXI_BRESP  (SBA_AXI_BRESP),
                .S1_AXI_BVALID (SBA_AXI_BVALID),
                .S1_AXI_BREADY (SBA_AXI_BREADY),
                .S1_AXI_ARID   (SBA_AXI_ARID),
                .S1_AXI_ARADDR (SBA_AXI_ARADDR),
                .S1_AXI_ARLEN  (SBA_AXI_ARLEN),
                .S1_AXI_ARSIZE (SBA_AXI_ARSIZE),
                .S1_AXI_ARBURST(SBA_AXI_ARBURST),
                .S1_AXI_ARLOCK (SBA_AXI_ARLOCK),
                .S1_AXI_ARCACHE(SBA_AXI_ARCACHE),
                .S1_AXI_ARPROT (SBA_AXI_ARPROT),
                .S1_AXI_ARQOS  (SBA_AXI_ARQOS),
                .S1_AXI_ARVALID(SBA_AXI_ARVALID),
                .S1_AXI_ARREADY(SBA_AXI_ARREADY),
                .S1_AXI_RID    (SBA_AXI_RID),
                .S1_AXI_RDATA  (SBA_AXI_RDATA),
                .S1_AXI_RRESP  (SBA_AXI_RRESP),
                .S1_AXI_RLAST  (SBA_AXI_RLAST),
                .S1_AXI_RVALID (SBA_AXI_RVALID),
                .S1_AXI_RREADY (SBA_AXI_RREADY),
                .M_AXI_AWID    (XBAR_M1_AXI_AWID),
                .M_AXI_AWADDR  (XBAR_M1_AXI_AWADDR),
                .M_AXI_AWLEN   (XBAR_M1_AXI_AWLEN),
                .M_AXI_AWSIZE  (XBAR_M1_AXI_AWSIZE),
                .M_AXI_AWBURST (XBAR_M1_AXI_AWBURST),
                .M_AXI_AWLOCK  (XBAR_M1_AXI_AWLOCK),
                .M_AXI_AWCACHE (XBAR_M1_AXI_AWCACHE),
                .M_AXI_AWPROT  (XBAR_M1_AXI_AWPROT),
                .M_AXI_AWQOS   (XBAR_M1_AXI_AWQOS),
                .M_AXI_AWVALID (XBAR_M1_AXI_AWVALID),
                .M_AXI_AWREADY (XBAR_M1_AXI_AWREADY),
                .M_AXI_WDATA   (XBAR_M1_AXI_WDATA),
                .M_AXI_WSTRB   (XBAR_M1_AXI_WSTRB),
                .M_AXI_WLAST   (XBAR_M1_AXI_WLAST),
                .M_AXI_WVALID  (XBAR_M1_AXI_WVALID),
                .M_AXI_WREADY  (XBAR_M1_AXI_WREADY),
                .M_AXI_BID     (XBAR_M1_AXI_BID),
                .M_AXI_BRESP   (XBAR_M1_AXI_BRESP),
                .M_AXI_BVALID  (XBAR_M1_AXI_BVALID),
                .M_AXI_BREADY  (XBAR_M1_AXI_BREADY),
                .M_AXI_ARID    (XBAR_M1_AXI_ARID),
                .M_AXI_ARADDR  (XBAR_M1_AXI_ARADDR),
                .M_AXI_ARLEN   (XBAR_M1_AXI_ARLEN),
                .M_AXI_ARSIZE  (XBAR_M1_AXI_ARSIZE),
                .M_AXI_ARBURST (XBAR_M1_AXI_ARBURST),
                .M_AXI_ARLOCK  (XBAR_M1_AXI_ARLOCK),
                .M_AXI_ARCACHE (XBAR_M1_AXI_ARCACHE),
                .M_AXI_ARPROT  (XBAR_M1_AXI_ARPROT),
                .M_AXI_ARQOS   (XBAR_M1_AXI_ARQOS),
                .M_AXI_ARVALID (XBAR_M1_AXI_ARVALID),
                .M_AXI_ARREADY (XBAR_M1_AXI_ARREADY),
                .M_AXI_RID     (XBAR_M1_AXI_RID),
                .M_AXI_RDATA   (XBAR_M1_AXI_RDATA),
                .M_AXI_RRESP   (XBAR_M1_AXI_RRESP),
                .M_AXI_RLAST   (XBAR_M1_AXI_RLAST),
                .M_AXI_RVALID  (XBAR_M1_AXI_RVALID),
                .M_AXI_RREADY  (XBAR_M1_AXI_RREADY)
            );
        end else begin : gen_no_jtag_dm
            assign jtag_tdo_o      = 1'b0;
            assign dm_ndmreset     = 1'b0;
            assign dbg_halt_req    = 1'b0;
            assign dbg_resume_req  = 1'b0;
            assign dbg_resethaltreq = 1'b0;
            assign dbg_gpr_we      = 1'b0;
            assign dbg_gpr_addr    = 5'd0;
            assign dbg_gpr_wdata   = 32'd0;
            assign dbg_csr_we      = 1'b0;
            assign dbg_csr_addr    = 12'd0;
            assign dbg_csr_wdata   = 32'd0;
            assign dbg_progbuf_run = 1'b0;
            assign dbg_progbuf0    = 32'd0;
            assign dbg_progbuf1    = 32'd0;
            assign dbg_progbuf2    = 32'd0;
            assign dbg_progbuf3    = 32'd0;

            assign XBAR_M1_AXI_AWID    = M1_AXI_AWID;
            assign XBAR_M1_AXI_AWADDR  = M1_AXI_AWADDR;
            assign XBAR_M1_AXI_AWLEN   = M1_AXI_AWLEN;
            assign XBAR_M1_AXI_AWSIZE  = M1_AXI_AWSIZE;
            assign XBAR_M1_AXI_AWBURST = M1_AXI_AWBURST;
            assign XBAR_M1_AXI_AWLOCK  = M1_AXI_AWLOCK;
            assign XBAR_M1_AXI_AWCACHE = M1_AXI_AWCACHE;
            assign XBAR_M1_AXI_AWPROT  = M1_AXI_AWPROT;
            assign XBAR_M1_AXI_AWQOS   = M1_AXI_AWQOS;
            assign XBAR_M1_AXI_AWVALID = M1_AXI_AWVALID;
            assign M1_AXI_AWREADY      = XBAR_M1_AXI_AWREADY;
            assign XBAR_M1_AXI_WDATA   = M1_AXI_WDATA;
            assign XBAR_M1_AXI_WSTRB   = M1_AXI_WSTRB;
            assign XBAR_M1_AXI_WLAST   = M1_AXI_WLAST;
            assign XBAR_M1_AXI_WVALID  = M1_AXI_WVALID;
            assign M1_AXI_WREADY       = XBAR_M1_AXI_WREADY;
            assign M1_AXI_BID          = XBAR_M1_AXI_BID;
            assign M1_AXI_BRESP        = XBAR_M1_AXI_BRESP;
            assign M1_AXI_BVALID       = XBAR_M1_AXI_BVALID;
            assign XBAR_M1_AXI_BREADY  = M1_AXI_BREADY;
            assign XBAR_M1_AXI_ARID    = M1_AXI_ARID;
            assign XBAR_M1_AXI_ARADDR  = M1_AXI_ARADDR;
            assign XBAR_M1_AXI_ARLEN   = M1_AXI_ARLEN;
            assign XBAR_M1_AXI_ARSIZE  = M1_AXI_ARSIZE;
            assign XBAR_M1_AXI_ARBURST = M1_AXI_ARBURST;
            assign XBAR_M1_AXI_ARLOCK  = M1_AXI_ARLOCK;
            assign XBAR_M1_AXI_ARCACHE = M1_AXI_ARCACHE;
            assign XBAR_M1_AXI_ARPROT  = M1_AXI_ARPROT;
            assign XBAR_M1_AXI_ARQOS   = M1_AXI_ARQOS;
            assign XBAR_M1_AXI_ARVALID = M1_AXI_ARVALID;
            assign M1_AXI_ARREADY      = XBAR_M1_AXI_ARREADY;
            assign M1_AXI_RID          = XBAR_M1_AXI_RID;
            assign M1_AXI_RDATA        = XBAR_M1_AXI_RDATA;
            assign M1_AXI_RRESP        = XBAR_M1_AXI_RRESP;
            assign M1_AXI_RLAST        = XBAR_M1_AXI_RLAST;
            assign M1_AXI_RVALID       = XBAR_M1_AXI_RVALID;
            assign XBAR_M1_AXI_RREADY  = M1_AXI_RREADY;
        end
    endgenerate

    // ========================================================================
    // 9. 核心子系统例化：处理器核（core_top）、CLINT 与 PLIC
    // ========================================================================
    // 处理器核仅连接标准 M0/M1 AXI 端口，外部性能功能不会侵入核心接口
    generate
        if (PIPELINE_STAGES == 8) begin : gen_p8_core
`ifdef ALKAID_ENABLE_P8
            p8_soc_wrapper #(
                .ENABLE_MMU_SV39       (ENABLE_MMU_SV39),
                .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING),
                .MMU_L1_ITLB_ENTRIES   (MMU_L1_ITLB_ENTRIES),
                .MMU_L1_DTLB_ENTRIES   (MMU_L1_DTLB_ENTRIES),
                .MMU_L2_STLB_SETS      (MMU_L2_STLB_SETS),
                .MMU_L2_STLB_WAYS      (MMU_L2_STLB_WAYS),
                .MMU_L2_SUPER_ENTRIES  (MMU_L2_SUPER_ENTRIES)
        ) u_core (
                .clk        (clk),
                .rst_n      (soc_rst_n),
                .boot_sel_i (boot_sel_i),   // 启动源选择（1=BootROM，0=ITCM）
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
                .clint_csr_irq_hold_o  (clint_csr_irq_hold_o),
                .clint_we_i            (clint_we_i),
                .clint_waddr_i         (clint_waddr_i),
                .clint_raddr_i         (clint_raddr_i),
                .clint_data_i          (clint_data_i),
                .clint_data_o          (clint_data_o),
                .clint_csr_mtvec_o     (clint_csr_mtvec_o),
                .clint_csr_mepc_o      (clint_csr_mepc_o),
                .clint_csr_mstatus_o   (clint_csr_mstatus_o),
                .clint_csr_mie_o       (clint_csr_mie_o),

                // 监管态与 MMU 扩展接口连接
                .clint_priv_we_i           (clint_priv_we),
                .clint_priv_next_i         (clint_priv_next),
                .mtime_i                   (clint_mtime),
                .meip_i                    (clint_ext_int_req),
                .mtip_i                    (clint_timer_irq),
                .msip_i                    (clint_soft_irq),
                .seip_i                    (plic_seip),
                .clint_sys_op_sret_o       (clint_sys_op_sret_o),
                .clint_inst_access_fault_o (clint_inst_access_fault_o),
                .clint_load_access_fault_o (clint_load_access_fault_o),
                .clint_store_access_fault_o(clint_store_access_fault_o),
                .clint_inst_page_fault_o   (clint_inst_page_fault_o),
                .clint_load_page_fault_o   (clint_load_page_fault_o),
                .clint_store_page_fault_o  (clint_store_page_fault_o),
                .clint_fault_addr_o        (clint_fault_addr_o),
                .clint_csr_stvec_o         (clint_csr_stvec_o),
                .clint_csr_sepc_o          (clint_csr_sepc_o),
                .clint_csr_medeleg_o       (clint_csr_medeleg_o),
                .clint_csr_mideleg_o       (clint_csr_mideleg_o),
                .clint_csr_mip_o           (clint_csr_mip_o),
                .cur_priv_o                (core_cur_priv_o),
                .csr_satp_o                (core_csr_satp_o),
                .csr_mstatus_mprv_o        (core_csr_mstatus_mprv_o),
                .csr_mstatus_mpp_o         (core_csr_mstatus_mpp_o),
                .csr_mstatus_sum_o         (core_csr_mstatus_sum_o),
                .csr_mstatus_mxr_o         (core_csr_mstatus_mxr_o),
                .sfence_vma_valid_o        (core_sfence_vma_valid_o),
                .sfence_vma_vaddr_o        (core_sfence_vma_vaddr_o),
                .sfence_vma_vaddr_valid_o  (core_sfence_vma_vaddr_valid_o),
                .sfence_vma_asid_o         (core_sfence_vma_asid_o),
                .sfence_vma_asid_valid_o   (core_sfence_vma_asid_valid_o),
        `ifdef ALKAID_ENABLE_LINUX_SOC
                .perf_itlb_hit_o           (perf_itlb_hit_o),
                .perf_itlb_miss_o          (perf_itlb_miss_o),
                .perf_dtlb_hit_o           (perf_dtlb_hit_o),
                .perf_dtlb_miss_o          (perf_dtlb_miss_o),
                .perf_stlb_hit_o           (perf_stlb_hit_o),
                .perf_stlb_miss_o          (perf_stlb_miss_o),
                .perf_ptw_req_o            (perf_ptw_req_o),
                .perf_coalesced_fills_o    (perf_coalesced_fills_o),
        `else
                .perf_itlb_hit_o           (unused_perf_itlb_hit),
                .perf_itlb_miss_o          (unused_perf_itlb_miss),
                .perf_dtlb_hit_o           (unused_perf_dtlb_hit),
                .perf_dtlb_miss_o          (unused_perf_dtlb_miss),
                .perf_stlb_hit_o           (unused_perf_stlb_hit),
                .perf_stlb_miss_o          (unused_perf_stlb_miss),
                .perf_ptw_req_o            (unused_perf_ptw_req),
                .perf_coalesced_fills_o    (unused_perf_coalesced_fills),
        `endif

                // M0_AXI_* carries native AXI4-Full instruction reads.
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

                // M1_AXI_* carries native AXI4-Full data reads and writes.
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

                // 核内直连 ITCM 本地读接口
                .itcm_req_o    (core_itcm_req),
                .itcm_addr_o   (core_itcm_addr),
                .itcm_gnt_i    (core_itcm_gnt),
                .itcm_rdata_i  (core_itcm_rdata),
                .itcm_rvalid_i (core_itcm_rvalid),

                // 核内直连 DTCM 本地读写接口
                .dtcm_re_o     (core_dtcm_re),
                .dtcm_raddr_o  (core_dtcm_raddr),
                .dtcm_rdata_i  (core_dtcm_rdata),
                .dtcm_rvalid_i (core_dtcm_rvalid),
                .dtcm_we_o     (core_dtcm_we),
                .dtcm_wstrb_o  (core_dtcm_wstrb),
                .dtcm_waddr_o  (core_dtcm_waddr),
                .dtcm_wdata_o  (core_dtcm_wdata),
                .dtcm_gnt_i    (core_dtcm_gnt),
                .dtcm_axi_rd_busy_i(core_dtcm_axi_rd_busy),

                // 片上调试接口
                .dbg_halt_req_i    (dbg_halt_req),
                .dbg_resume_req_i  (dbg_resume_req),
                .dbg_resethaltreq_i(dbg_resethaltreq),
                .dbg_halted_o      (dbg_halted),
                .dbg_resume_ack_o  (dbg_resume_ack),
                .dbg_gpr_we_i      (dbg_gpr_we),
                .dbg_gpr_addr_i    (dbg_gpr_addr),
                .dbg_gpr_wdata_i   (dbg_gpr_wdata),
                .dbg_gpr_rdata_o   (dbg_gpr_rdata),
                .dbg_csr_we_i      (dbg_csr_we),
                .dbg_csr_addr_i    (dbg_csr_addr),
                .dbg_csr_wdata_i   (dbg_csr_wdata),
                .dbg_csr_rdata_o   (dbg_csr_rdata),
                .dbg_progbuf_run_i (dbg_progbuf_run),
                .dbg_progbuf_done_o(dbg_progbuf_done),
                .dbg_progbuf0_i    (dbg_progbuf0),
                .dbg_progbuf1_i    (dbg_progbuf1),
                .dbg_progbuf2_i    (dbg_progbuf2),
                .dbg_progbuf3_i    (dbg_progbuf3)
            );
`endif
        end else begin : gen_legacy_core
            core_top #(
                .PIPELINE_STAGES       (PIPELINE_STAGES),
                .ENABLE_RV64           (ENABLE_RV64),
                .ENABLE_SUPERVISOR     (ENABLE_SUPERVISOR),
                .ENABLE_MMU_SV39       (ENABLE_MMU_SV39),
                .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING),
                .MMU_L1_ITLB_ENTRIES   (MMU_L1_ITLB_ENTRIES),
                .MMU_L1_DTLB_ENTRIES   (MMU_L1_DTLB_ENTRIES),
                .MMU_L2_STLB_SETS      (MMU_L2_STLB_SETS),
                .MMU_L2_STLB_WAYS      (MMU_L2_STLB_WAYS),
                .MMU_L2_SUPER_ENTRIES  (MMU_L2_SUPER_ENTRIES),
                .MMU_REGISTER_DTLB_RESP(MMU_REGISTER_DTLB_RESP),
                .ENABLE_CORE_L1_CACHE  (ENABLE_CORE_L1_CACHE),
                .CORE_ICACHE_NUM_SETS  (CORE_ICACHE_NUM_SETS),
                .CORE_ICACHE_LINE_WORDS(CORE_ICACHE_LINE_WORDS),
                .CORE_DCACHE_NUM_SETS  (CORE_DCACHE_NUM_SETS),
                .CORE_DCACHE_LINE_WORDS(CORE_DCACHE_LINE_WORDS),
                .CORE_DCACHE_WBUF_DEPTH(CORE_DCACHE_WBUF_DEPTH),
                .ENABLE_MULW_FAST_PATH (ENABLE_MULW_FAST_PATH),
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
                .BPU_TAGE_HIST3        (BPU_TAGE_HIST3),
                .ENABLE_JTAG_DM        (ENABLE_JTAG_DM)
            ) u_core (
                .clk        (clk),
                .rst_n      (soc_rst_n),
                .boot_sel_i (boot_sel_i),   // 启动源选择（1=BootROM，0=ITCM）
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
                .clint_csr_irq_hold_o  (clint_csr_irq_hold_o),
                .clint_we_i            (clint_we_i),
                .clint_waddr_i         (clint_waddr_i),
                .clint_raddr_i         (clint_raddr_i),
                .clint_data_i          (clint_data_i),
                .clint_data_o          (clint_data_o),
                .clint_csr_mtvec_o     (clint_csr_mtvec_o),
                .clint_csr_mepc_o      (clint_csr_mepc_o),
                .clint_csr_mstatus_o   (clint_csr_mstatus_o),
                .clint_csr_mie_o       (clint_csr_mie_o),

                // 监管态与 MMU 扩展接口连接
                .clint_priv_we_i           (clint_priv_we),
                .clint_priv_next_i         (clint_priv_next),
                .mtime_i                   (clint_mtime),
                .meip_i                    (clint_ext_int_req),
                .mtip_i                    (clint_timer_irq),
                .msip_i                    (clint_soft_irq),
                .seip_i                    (plic_seip),
                .clint_sys_op_sret_o       (clint_sys_op_sret_o),
                .clint_inst_access_fault_o (clint_inst_access_fault_o),
                .clint_load_access_fault_o (clint_load_access_fault_o),
                .clint_store_access_fault_o(clint_store_access_fault_o),
                .clint_inst_page_fault_o   (clint_inst_page_fault_o),
                .clint_load_page_fault_o   (clint_load_page_fault_o),
                .clint_store_page_fault_o  (clint_store_page_fault_o),
                .clint_fault_addr_o        (clint_fault_addr_o),
                .clint_csr_stvec_o         (clint_csr_stvec_o),
                .clint_csr_sepc_o          (clint_csr_sepc_o),
                .clint_csr_medeleg_o       (clint_csr_medeleg_o),
                .clint_csr_mideleg_o       (clint_csr_mideleg_o),
                .clint_csr_mip_o           (clint_csr_mip_o),
                .cur_priv_o                (core_cur_priv_o),
                .csr_satp_o                (core_csr_satp_o),
                .csr_mstatus_mprv_o        (core_csr_mstatus_mprv_o),
                .csr_mstatus_mpp_o         (core_csr_mstatus_mpp_o),
                .csr_mstatus_sum_o         (core_csr_mstatus_sum_o),
                .csr_mstatus_mxr_o         (core_csr_mstatus_mxr_o),
                .sfence_vma_valid_o        (core_sfence_vma_valid_o),
                .sfence_vma_vaddr_o        (core_sfence_vma_vaddr_o),
                .sfence_vma_vaddr_valid_o  (core_sfence_vma_vaddr_valid_o),
                .sfence_vma_asid_o         (core_sfence_vma_asid_o),
                .sfence_vma_asid_valid_o   (core_sfence_vma_asid_valid_o),
        `ifdef ALKAID_ENABLE_LINUX_SOC
                .perf_itlb_hit_o           (perf_itlb_hit_o),
                .perf_itlb_miss_o          (perf_itlb_miss_o),
                .perf_dtlb_hit_o           (perf_dtlb_hit_o),
                .perf_dtlb_miss_o          (perf_dtlb_miss_o),
                .perf_stlb_hit_o           (perf_stlb_hit_o),
                .perf_stlb_miss_o          (perf_stlb_miss_o),
                .perf_ptw_req_o            (perf_ptw_req_o),
                .perf_coalesced_fills_o    (perf_coalesced_fills_o),
        `else
                .perf_itlb_hit_o           (unused_perf_itlb_hit),
                .perf_itlb_miss_o          (unused_perf_itlb_miss),
                .perf_dtlb_hit_o           (unused_perf_dtlb_hit),
                .perf_dtlb_miss_o          (unused_perf_dtlb_miss),
                .perf_stlb_hit_o           (unused_perf_stlb_hit),
                .perf_stlb_miss_o          (unused_perf_stlb_miss),
                .perf_ptw_req_o            (unused_perf_ptw_req),
                .perf_coalesced_fills_o    (unused_perf_coalesced_fills),
        `endif

                // M0_AXI_* carries native AXI4-Full instruction reads.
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

                // M1_AXI_* carries native AXI4-Full data reads and writes.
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

                // 核内直连 ITCM 本地读接口
                .itcm_req_o    (core_itcm_req),
                .itcm_addr_o   (core_itcm_addr),
                .itcm_gnt_i    (core_itcm_gnt),
                .itcm_rdata_i  (core_itcm_rdata),
                .itcm_rvalid_i (core_itcm_rvalid),

                // 核内直连 DTCM 本地读写接口
                .dtcm_re_o     (core_dtcm_re),
                .dtcm_raddr_o  (core_dtcm_raddr),
                .dtcm_rdata_i  (core_dtcm_rdata),
                .dtcm_rvalid_i (core_dtcm_rvalid),
                .dtcm_we_o     (core_dtcm_we),
                .dtcm_wstrb_o  (core_dtcm_wstrb),
                .dtcm_waddr_o  (core_dtcm_waddr),
                .dtcm_wdata_o  (core_dtcm_wdata),
                .dtcm_gnt_i    (core_dtcm_gnt),
                .dtcm_axi_rd_busy_i(core_dtcm_axi_rd_busy),

                // 片上调试接口
                .dbg_halt_req_i    (dbg_halt_req),
                .dbg_resume_req_i  (dbg_resume_req),
                .dbg_resethaltreq_i(dbg_resethaltreq),
                .dbg_halted_o      (dbg_halted),
                .dbg_resume_ack_o  (dbg_resume_ack),
                .dbg_gpr_we_i      (dbg_gpr_we),
                .dbg_gpr_addr_i    (dbg_gpr_addr),
                .dbg_gpr_wdata_i   (dbg_gpr_wdata),
                .dbg_gpr_rdata_o   (dbg_gpr_rdata),
                .dbg_csr_we_i      (dbg_csr_we),
                .dbg_csr_addr_i    (dbg_csr_addr),
                .dbg_csr_wdata_i   (dbg_csr_wdata),
                .dbg_csr_rdata_o   (dbg_csr_rdata),
                .dbg_progbuf_run_i (dbg_progbuf_run),
                .dbg_progbuf_done_o(dbg_progbuf_done),
                .dbg_progbuf0_i    (dbg_progbuf0),
                .dbg_progbuf1_i    (dbg_progbuf1),
                .dbg_progbuf2_i    (dbg_progbuf2),
                .dbg_progbuf3_i    (dbg_progbuf3)
            );
        end
    endgenerate

    // CLINT 同时处理异常、软件/定时中断和其 AXI-Lite 配置寄存器
    clint #(
        .PIPELINE_STAGES  (PIPELINE_STAGES),
        .ENABLE_SUPERVISOR(ENABLE_SUPERVISOR)
    ) u_clint (
        .clk               (clk),
        .rst_n             (soc_rst_n),
        .inst_addr_i       (clint_inst_addr_o),
        .inst_data_i       ({{(`REG_DATA_WIDTH-`INST_DATA_WIDTH){1'b0}}, clint_inst_data_o}),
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
        .csr_irq_hold_i    (clint_csr_irq_hold_o),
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
        .int_assert_o        (clint_int_assert_i),
        .ext_int_req_i       (clint_ext_int_req),
        // 监管态与特权级切换接口连接
        .cur_priv_i          (core_cur_priv_o),
        .sys_op_sret_i       (clint_sys_op_sret_o),
        .inst_access_fault_i (clint_inst_access_fault_o),
        .load_access_fault_i (clint_load_access_fault_o),
        .store_access_fault_i(clint_store_access_fault_o),
        .inst_page_fault_i   (clint_inst_page_fault_o),
        .load_page_fault_i   (clint_load_page_fault_o),
        .store_page_fault_i  (clint_store_page_fault_o),
        .fault_addr_i        (clint_fault_addr_o),
        .csr_stvec           (clint_csr_stvec_o),
        .csr_sepc            (clint_csr_sepc_o),
        .csr_medeleg         (clint_csr_medeleg_o),
        .csr_mideleg         (clint_csr_mideleg_o),
        .csr_mip             (clint_csr_mip_o),
        .priv_we_o           (clint_priv_we),
        .priv_next_o         (clint_priv_next),
        .mtime_o             (clint_mtime),
        .timer_irq_o         (clint_timer_irq),
        .soft_irq_o          (clint_soft_irq),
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

`ifdef ALKAID_ENABLE_LINUX_SOC
    // Linux 最小 SoC：使用标准 SiFive 兼容 PLIC（4MB 窗口，0x0C00_0000，支持 M/S 双上下文）
    plic_sifive #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`PLIC_ADDR_WIDTH),
        .NUM_SOURCES       (31)
    ) u_plic_sifive (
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
        // 中断源 ID 1 绑定至 ns16550a_uart_apb（与 alkaid_linux.dts 中 interrupts = <1> 一致）
        .irq_sources_i({30'd0, linux_uart0_irq}),
        .meip_o       (clint_ext_int_req),
        .seip_o       (plic_seip)
    );
`else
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
    assign plic_seip = 1'b0;
`endif

    // ========================================================================
    // 10. APB 外设子系统例化（AXI2APB 桥、标准/JYD 外设顶层与 GPIO 方向极性适配）
    // ========================================================================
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

`ifdef ALKAID_ENABLE_LINUX_SOC
    // Linux 最小 SoC：将 ns16550a_uart_apb 直接挂载于 APB 槽位 0（0x1000_0000..0x1000_0FFF）
    // 严格匹配 alkaid_linux.dts 中 serial@10000000（reg-shift=<2>, reg-io-width=<4>）
    ns16550a_uart_apb #(
        .APB_ADDR_WIDTH(12),
        .FIFO_DEPTH    (16),
        .RX_TIMEOUT_CYC(64),
        .SIM_INSTANT_TX(1'b1)
    ) u_linux_uart0 (
        .PCLK          (PCLK),
        .PRESETn       (PRESETn),
        .PADDR         (PADDR[11:0]),
        .PWDATA        (PWDATA),
        .PWRITE        (PWRITE),
        .PSEL          (PSEL[0]),
        .PENABLE       (PENABLE),
        .PRDATA        (PRDATA[0]),
        .PREADY        (PREADY[0]),
        .PSLVERR       (PSLVERR[0]),
        .rx_i          (uart0_rxd_i),
        .tx_o          (uart0_txd_o),
        .irq_o         (linux_uart0_irq),
        .sim_tx_valid_o(sim_uart_tx_valid_o),
        .sim_tx_data_o (sim_uart_tx_data_o),
        .sim_rx_valid_i(sim_uart_rx_valid_i),
        .sim_rx_data_i (sim_uart_rx_data_i),
        .sim_rx_ready_o(sim_uart_rx_ready_o)
    );

    // 其余未使用的 APB 槽位立即返回空闲就绪，避免软件误访时总线挂死
    genvar apb_slot;
    generate
        for (apb_slot = 1; apb_slot < `APB_DEV_COUNT; apb_slot = apb_slot + 1) begin : gen_linux_unused_apb
            assign PRDATA[apb_slot]  = 32'd0;
            assign PREADY[apb_slot]  = 1'b1;
            assign PSLVERR[apb_slot] = 1'b0;
        end
    endgenerate

    assign gpio0_out_o     = 32'd0;
    assign gpio1_out_o     = 32'd0;
    assign gpio0_dir       = 32'd0;
    assign gpio1_dir       = 32'd0;
    assign uart0_event     = linux_uart0_irq;
    assign uart1_event     = 1'b0;
    assign spi_events      = 1'b0;
    assign i2c0_interrupt  = 1'b0;
    assign i2c1_interrupt  = 1'b0;
    assign gpio0_interrupt = 1'b0;
    assign gpio1_interrupt = 1'b0;
    assign timer_events    = 4'b0;
`elsif JYD_PLATFORM
    logic [39:0] jyd_virtual_seg;
    logic [31:0] jyd_seg_raw;
    logic [31:0] jyd_counter_ms;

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

    // ========================================================================
    // 11. 系统总互连矩阵例化（axi_interconnect）
    // ========================================================================
    // u_axi_interconnect 对 M0/M1 请求进行地址选择和仲裁，并在参数启用时插入核外缓存或乒乓缓冲
    axi_interconnect #(
        .C_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .ENABLE_DM_AXI   (1'b0),
        .ENABLE_NPU_AXI(ENABLE_NPU_AXI),
        .NPU_BASE_ADDR(NPU_BASE_ADDR), .NPU_ADDR_WIDTH(NPU_ADDR_WIDTH),
        .ENABLE_DDR_SIM(ENABLE_DDR_SIM),
        .DDR_SIM_BASE_ADDR(DDR_SIM_BASE_ADDR),
        .DDR_SIM_SIZE_BYTES(DDR_SIM_SIZE_BYTES),
        .DDR_SIM_ENABLE_TIMING(DDR_SIM_ENABLE_TIMING),
        .DDR_SIM_BANK_COUNT(DDR_SIM_BANK_COUNT),
        .DDR_SIM_ROW_BYTES(DDR_SIM_ROW_BYTES),
        .DDR_SIM_T_RCD(DDR_SIM_T_RCD), .DDR_SIM_T_CL(DDR_SIM_T_CL),
        .DDR_SIM_T_RP(DDR_SIM_T_RP), .DDR_SIM_T_CCD(DDR_SIM_T_CCD),
        .C_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .AXI_PINGPONG_MASTER_STAGES(AXI_PINGPONG_MASTER_STAGES),
        .AXI_PINGPONG_SLAVE_STAGES (AXI_PINGPONG_SLAVE_STAGES),
        .ENABLE_ICACHE          (ENABLE_ICACHE),
        .ICACHE_ENTRIES         (ICACHE_ENTRIES),
        .ICACHE_WAYS            (ICACHE_WAYS),
        .ICACHE_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
        .ICACHE_PREFETCH        (ICACHE_PREFETCH),
        .ENABLE_DCACHE          (ENABLE_DCACHE),
        .DCACHE_ENTRIES         (DCACHE_ENTRIES),
        .DCACHE_WAYS            (DCACHE_WAYS),
        .DCACHE_OUTSTANDING_DEPTH(DCACHE_OUTSTANDING_DEPTH),
        .DCACHE_PREFETCH        (DCACHE_PREFETCH)
    ) u_axi_interconnect (
        .clk  (clk),
        .rst_n(soc_rst_n),

        // M0 AXI4-Full instruction-read channel
        .M2_AXI_AWID(npu_dma_AWID),
        .M2_AXI_AWADDR(npu_dma_AWADDR),
        .M2_AXI_AWLEN(npu_dma_AWLEN),
        .M2_AXI_AWSIZE(npu_dma_AWSIZE),
        .M2_AXI_AWBURST(npu_dma_AWBURST),
        .M2_AXI_AWLOCK(npu_dma_AWLOCK),
        .M2_AXI_AWCACHE(npu_dma_AWCACHE),
        .M2_AXI_AWPROT(npu_dma_AWPROT),
        .M2_AXI_AWQOS(npu_dma_AWQOS),
        .M2_AXI_AWVALID(npu_dma_AWVALID),
        .M2_AXI_AWREADY(npu_dma_AWREADY),
        .M2_AXI_WDATA(npu_dma_WDATA),
        .M2_AXI_WSTRB(npu_dma_WSTRB),
        .M2_AXI_WLAST(npu_dma_WLAST),
        .M2_AXI_WVALID(npu_dma_WVALID),
        .M2_AXI_WREADY(npu_dma_WREADY),
        .M2_AXI_BID(npu_dma_BID),
        .M2_AXI_BRESP(npu_dma_BRESP),
        .M2_AXI_BVALID(npu_dma_BVALID),
        .M2_AXI_BREADY(npu_dma_BREADY),
        .M2_AXI_ARID(npu_dma_ARID),
        .M2_AXI_ARADDR(npu_dma_ARADDR),
        .M2_AXI_ARLEN(npu_dma_ARLEN),
        .M2_AXI_ARSIZE(npu_dma_ARSIZE),
        .M2_AXI_ARBURST(npu_dma_ARBURST),
        .M2_AXI_ARLOCK(npu_dma_ARLOCK),
        .M2_AXI_ARCACHE(npu_dma_ARCACHE),
        .M2_AXI_ARPROT(npu_dma_ARPROT),
        .M2_AXI_ARQOS(npu_dma_ARQOS),
        .M2_AXI_ARVALID(npu_dma_ARVALID),
        .M2_AXI_ARREADY(npu_dma_ARREADY),
        .M2_AXI_RID(npu_dma_RID),
        .M2_AXI_RDATA(npu_dma_RDATA),
        .M2_AXI_RRESP(npu_dma_RRESP),
        .M2_AXI_RLAST(npu_dma_RLAST),
        .M2_AXI_RVALID(npu_dma_RVALID),
        .M2_AXI_RREADY(npu_dma_RREADY),
        .OM3_AXI_ACLK(),
        .OM3_AXI_ARESETN(),
        .OM3_AXI_AWID(npu_ctrl_AWID),
        .OM3_AXI_AWADDR(NPU_CTRL_AXI_AWADDR),
        .OM3_AXI_AWLEN(NPU_CTRL_AXI_AWLEN),
        .OM3_AXI_AWSIZE(NPU_CTRL_AXI_AWSIZE),
        .OM3_AXI_AWBURST(NPU_CTRL_AXI_AWBURST),
        .OM3_AXI_AWLOCK(NPU_CTRL_AXI_AWLOCK),
        .OM3_AXI_AWCACHE(NPU_CTRL_AXI_AWCACHE),
        .OM3_AXI_AWPROT(NPU_CTRL_AXI_AWPROT),
        .OM3_AXI_AWQOS(NPU_CTRL_AXI_AWQOS),
        .OM3_AXI_AWVALID(NPU_CTRL_AXI_AWVALID),
        .OM3_AXI_AWREADY(NPU_CTRL_AXI_AWREADY),
        .OM3_AXI_WDATA(NPU_CTRL_AXI_WDATA),
        .OM3_AXI_WSTRB(NPU_CTRL_AXI_WSTRB),
        .OM3_AXI_WLAST(NPU_CTRL_AXI_WLAST),
        .OM3_AXI_WVALID(NPU_CTRL_AXI_WVALID),
        .OM3_AXI_WREADY(NPU_CTRL_AXI_WREADY),
        .OM3_AXI_BID(NPU_CTRL_AXI_BID[`BUS_ID_WIDTH-1:0]),
        .OM3_AXI_BRESP(NPU_CTRL_AXI_BRESP),
        .OM3_AXI_BVALID(NPU_CTRL_AXI_BVALID),
        .OM3_AXI_BREADY(NPU_CTRL_AXI_BREADY),
        .OM3_AXI_ARID(npu_ctrl_ARID),
        .OM3_AXI_ARADDR(NPU_CTRL_AXI_ARADDR),
        .OM3_AXI_ARLEN(NPU_CTRL_AXI_ARLEN),
        .OM3_AXI_ARSIZE(NPU_CTRL_AXI_ARSIZE),
        .OM3_AXI_ARBURST(NPU_CTRL_AXI_ARBURST),
        .OM3_AXI_ARLOCK(NPU_CTRL_AXI_ARLOCK),
        .OM3_AXI_ARCACHE(NPU_CTRL_AXI_ARCACHE),
        .OM3_AXI_ARPROT(NPU_CTRL_AXI_ARPROT),
        .OM3_AXI_ARQOS(NPU_CTRL_AXI_ARQOS),
        .OM3_AXI_ARVALID(NPU_CTRL_AXI_ARVALID),
        .OM3_AXI_ARREADY(NPU_CTRL_AXI_ARREADY),
        .OM3_AXI_RID(NPU_CTRL_AXI_RID[`BUS_ID_WIDTH-1:0]),
        .OM3_AXI_RDATA(NPU_CTRL_AXI_RDATA),
        .OM3_AXI_RRESP(NPU_CTRL_AXI_RRESP),
        .OM3_AXI_RLAST(NPU_CTRL_AXI_RLAST),
        .OM3_AXI_RVALID(NPU_CTRL_AXI_RVALID),
        .OM3_AXI_RREADY(NPU_CTRL_AXI_RREADY),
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
        .M1_AXI_AWID   (XBAR_M1_AXI_AWID),
        .M1_AXI_AWADDR (XBAR_M1_AXI_AWADDR),
        .M1_AXI_AWLEN  (XBAR_M1_AXI_AWLEN),
        .M1_AXI_AWSIZE (XBAR_M1_AXI_AWSIZE),
        .M1_AXI_AWBURST(XBAR_M1_AXI_AWBURST),
        .M1_AXI_AWLOCK (XBAR_M1_AXI_AWLOCK),
        .M1_AXI_AWCACHE(XBAR_M1_AXI_AWCACHE),
        .M1_AXI_AWPROT (XBAR_M1_AXI_AWPROT),
        .M1_AXI_AWQOS  (XBAR_M1_AXI_AWQOS),
        .M1_AXI_AWVALID(XBAR_M1_AXI_AWVALID),
        .M1_AXI_AWREADY(XBAR_M1_AXI_AWREADY),
        .M1_AXI_WDATA  (XBAR_M1_AXI_WDATA),
        .M1_AXI_WSTRB  (XBAR_M1_AXI_WSTRB),
        .M1_AXI_WLAST  (XBAR_M1_AXI_WLAST),
        .M1_AXI_WVALID (XBAR_M1_AXI_WVALID),
        .M1_AXI_WREADY (XBAR_M1_AXI_WREADY),
        .M1_AXI_BID    (XBAR_M1_AXI_BID),
        .M1_AXI_BRESP  (XBAR_M1_AXI_BRESP),
        .M1_AXI_BVALID (XBAR_M1_AXI_BVALID),
        .M1_AXI_BREADY (XBAR_M1_AXI_BREADY),
        .M1_AXI_ARID   (XBAR_M1_AXI_ARID),
        .M1_AXI_ARADDR (XBAR_M1_AXI_ARADDR),
        .M1_AXI_ARLEN  (XBAR_M1_AXI_ARLEN),
        .M1_AXI_ARSIZE (XBAR_M1_AXI_ARSIZE),
        .M1_AXI_ARBURST(XBAR_M1_AXI_ARBURST),
        .M1_AXI_ARLOCK (XBAR_M1_AXI_ARLOCK),
        .M1_AXI_ARCACHE(XBAR_M1_AXI_ARCACHE),
        .M1_AXI_ARPROT (XBAR_M1_AXI_ARPROT),
        .M1_AXI_ARQOS  (XBAR_M1_AXI_ARQOS),
        .M1_AXI_ARVALID(XBAR_M1_AXI_ARVALID),
        .M1_AXI_ARREADY(XBAR_M1_AXI_ARREADY),
        .M1_AXI_RID    (XBAR_M1_AXI_RID),
        .M1_AXI_RDATA  (XBAR_M1_AXI_RDATA),
        .M1_AXI_RRESP  (XBAR_M1_AXI_RRESP),
        .M1_AXI_RLAST  (XBAR_M1_AXI_RLAST),
        .M1_AXI_RVALID (XBAR_M1_AXI_RVALID),
        .M1_AXI_RREADY (XBAR_M1_AXI_RREADY),

        // SRAM_AXI_* 原生 AXI4-Full 统一总线 SRAM 端口（0x8000_0000，256 KB）
        .SRAM_AXI_AWID   (SRAM_AXI_AWID),
        .SRAM_AXI_AWADDR (SRAM_AXI_AWADDR),
        .SRAM_AXI_AWLEN  (SRAM_AXI_AWLEN),
        .SRAM_AXI_AWSIZE (SRAM_AXI_AWSIZE),
        .SRAM_AXI_AWBURST(SRAM_AXI_AWBURST),
        .SRAM_AXI_AWLOCK (SRAM_AXI_AWLOCK),
        .SRAM_AXI_AWCACHE(SRAM_AXI_AWCACHE),
        .SRAM_AXI_AWPROT (SRAM_AXI_AWPROT),
        .SRAM_AXI_AWQOS  (SRAM_AXI_AWQOS),
        .SRAM_AXI_AWVALID(SRAM_AXI_AWVALID),
        .SRAM_AXI_AWREADY(SRAM_AXI_AWREADY),
        .SRAM_AXI_WDATA  (SRAM_AXI_WDATA),
        .SRAM_AXI_WSTRB  (SRAM_AXI_WSTRB),
        .SRAM_AXI_WLAST  (SRAM_AXI_WLAST),
        .SRAM_AXI_WVALID (SRAM_AXI_WVALID),
        .SRAM_AXI_WREADY (SRAM_AXI_WREADY),
        .SRAM_AXI_BID    (SRAM_AXI_BID),
        .SRAM_AXI_BRESP  (SRAM_AXI_BRESP),
        .SRAM_AXI_BVALID (SRAM_AXI_BVALID),
        .SRAM_AXI_BREADY (SRAM_AXI_BREADY),
        .SRAM_AXI_ARID   (SRAM_AXI_ARID),
        .SRAM_AXI_ARADDR (SRAM_AXI_ARADDR),
        .SRAM_AXI_ARLEN  (SRAM_AXI_ARLEN),
        .SRAM_AXI_ARSIZE (SRAM_AXI_ARSIZE),
        .SRAM_AXI_ARBURST(SRAM_AXI_ARBURST),
        .SRAM_AXI_ARLOCK (SRAM_AXI_ARLOCK),
        .SRAM_AXI_ARCACHE(SRAM_AXI_ARCACHE),
        .SRAM_AXI_ARPROT (SRAM_AXI_ARPROT),
        .SRAM_AXI_ARQOS  (SRAM_AXI_ARQOS),
        .SRAM_AXI_ARVALID(SRAM_AXI_ARVALID),
        .SRAM_AXI_ARREADY(SRAM_AXI_ARREADY),
        .SRAM_AXI_RID    (SRAM_AXI_RID),
        .SRAM_AXI_RDATA  (SRAM_AXI_RDATA),
        .SRAM_AXI_RRESP  (SRAM_AXI_RRESP),
        .SRAM_AXI_RLAST  (SRAM_AXI_RLAST),
        .SRAM_AXI_RVALID (SRAM_AXI_RVALID),
        .SRAM_AXI_RREADY (SRAM_AXI_RREADY),

        // BOOTROM_AXI_* 片上 BootROM 端口（0x0001_0000，4 KB）
        .BOOTROM_AXI_AWID   (BOOTROM_AXI_AWID),
        .BOOTROM_AXI_AWADDR (BOOTROM_AXI_AWADDR),
        .BOOTROM_AXI_AWLEN  (BOOTROM_AXI_AWLEN),
        .BOOTROM_AXI_AWSIZE (BOOTROM_AXI_AWSIZE),
        .BOOTROM_AXI_AWBURST(BOOTROM_AXI_AWBURST),
        .BOOTROM_AXI_AWLOCK (),
        .BOOTROM_AXI_AWCACHE(),
        .BOOTROM_AXI_AWPROT (),
        .BOOTROM_AXI_AWQOS  (),
        .BOOTROM_AXI_AWVALID(BOOTROM_AXI_AWVALID),
        .BOOTROM_AXI_AWREADY(BOOTROM_AXI_AWREADY),
        .BOOTROM_AXI_WDATA  (BOOTROM_AXI_WDATA),
        .BOOTROM_AXI_WSTRB  (BOOTROM_AXI_WSTRB),
        .BOOTROM_AXI_WLAST  (BOOTROM_AXI_WLAST),
        .BOOTROM_AXI_WVALID (BOOTROM_AXI_WVALID),
        .BOOTROM_AXI_WREADY (BOOTROM_AXI_WREADY),
        .BOOTROM_AXI_BID    (BOOTROM_AXI_BID),
        .BOOTROM_AXI_BRESP  (BOOTROM_AXI_BRESP),
        .BOOTROM_AXI_BVALID (BOOTROM_AXI_BVALID),
        .BOOTROM_AXI_BREADY (BOOTROM_AXI_BREADY),
        .BOOTROM_AXI_ARID   (BOOTROM_AXI_ARID),
        .BOOTROM_AXI_ARADDR (BOOTROM_AXI_ARADDR),
        .BOOTROM_AXI_ARLEN  (BOOTROM_AXI_ARLEN),
        .BOOTROM_AXI_ARSIZE (BOOTROM_AXI_ARSIZE),
        .BOOTROM_AXI_ARBURST(BOOTROM_AXI_ARBURST),
        .BOOTROM_AXI_ARLOCK (),
        .BOOTROM_AXI_ARCACHE(),
        .BOOTROM_AXI_ARPROT (),
        .BOOTROM_AXI_ARQOS  (),
        .BOOTROM_AXI_ARVALID(BOOTROM_AXI_ARVALID),
        .BOOTROM_AXI_ARREADY(BOOTROM_AXI_ARREADY),
        .BOOTROM_AXI_RID    (BOOTROM_AXI_RID),
        .BOOTROM_AXI_RDATA  (BOOTROM_AXI_RDATA),
        .BOOTROM_AXI_RRESP  (BOOTROM_AXI_RRESP),
        .BOOTROM_AXI_RLAST  (BOOTROM_AXI_RLAST),
        .BOOTROM_AXI_RVALID (BOOTROM_AXI_RVALID),
        .BOOTROM_AXI_RREADY (BOOTROM_AXI_RREADY),

        // ITCM_AXI_* ITCM AXI4 后门端口（0x0800_0000，32 KB）
        .ITCM_AXI_AWID   (ITCM_AXI_AWID),
        .ITCM_AXI_AWADDR (ITCM_AXI_AWADDR),
        .ITCM_AXI_AWLEN  (ITCM_AXI_AWLEN),
        .ITCM_AXI_AWSIZE (ITCM_AXI_AWSIZE),
        .ITCM_AXI_AWBURST(ITCM_AXI_AWBURST),
        .ITCM_AXI_AWLOCK (),
        .ITCM_AXI_AWCACHE(),
        .ITCM_AXI_AWPROT (),
        .ITCM_AXI_AWQOS  (),
        .ITCM_AXI_AWVALID(ITCM_AXI_AWVALID),
        .ITCM_AXI_AWREADY(ITCM_AXI_AWREADY),
        .ITCM_AXI_WDATA  (ITCM_AXI_WDATA),
        .ITCM_AXI_WSTRB  (ITCM_AXI_WSTRB),
        .ITCM_AXI_WLAST  (ITCM_AXI_WLAST),
        .ITCM_AXI_WVALID (ITCM_AXI_WVALID),
        .ITCM_AXI_WREADY (ITCM_AXI_WREADY),
        .ITCM_AXI_BID    (ITCM_AXI_BID),
        .ITCM_AXI_BRESP  (ITCM_AXI_BRESP),
        .ITCM_AXI_BVALID (ITCM_AXI_BVALID),
        .ITCM_AXI_BREADY (ITCM_AXI_BREADY),
        .ITCM_AXI_ARID   (ITCM_AXI_ARID),
        .ITCM_AXI_ARADDR (ITCM_AXI_ARADDR),
        .ITCM_AXI_ARLEN  (ITCM_AXI_ARLEN),
        .ITCM_AXI_ARSIZE (ITCM_AXI_ARSIZE),
        .ITCM_AXI_ARBURST(ITCM_AXI_ARBURST),
        .ITCM_AXI_ARLOCK (),
        .ITCM_AXI_ARCACHE(),
        .ITCM_AXI_ARPROT (),
        .ITCM_AXI_ARQOS  (),
        .ITCM_AXI_ARVALID(ITCM_AXI_ARVALID),
        .ITCM_AXI_ARREADY(ITCM_AXI_ARREADY),
        .ITCM_AXI_RID    (ITCM_AXI_RID),
        .ITCM_AXI_RDATA  (ITCM_AXI_RDATA),
        .ITCM_AXI_RRESP  (ITCM_AXI_RRESP),
        .ITCM_AXI_RLAST  (ITCM_AXI_RLAST),
        .ITCM_AXI_RVALID (ITCM_AXI_RVALID),
        .ITCM_AXI_RREADY (ITCM_AXI_RREADY),

        // DTCM_AXI_* DTCM AXI4 后门端口（0x0900_0000，16 KB）
        .DTCM_AXI_AWID   (DTCM_AXI_AWID),
        .DTCM_AXI_AWADDR (DTCM_AXI_AWADDR),
        .DTCM_AXI_AWLEN  (DTCM_AXI_AWLEN),
        .DTCM_AXI_AWSIZE (DTCM_AXI_AWSIZE),
        .DTCM_AXI_AWBURST(DTCM_AXI_AWBURST),
        .DTCM_AXI_AWLOCK (),
        .DTCM_AXI_AWCACHE(),
        .DTCM_AXI_AWPROT (),
        .DTCM_AXI_AWQOS  (),
        .DTCM_AXI_AWVALID(DTCM_AXI_AWVALID),
        .DTCM_AXI_AWREADY(DTCM_AXI_AWREADY),
        .DTCM_AXI_WDATA  (DTCM_AXI_WDATA),
        .DTCM_AXI_WSTRB  (DTCM_AXI_WSTRB),
        .DTCM_AXI_WLAST  (DTCM_AXI_WLAST),
        .DTCM_AXI_WVALID (DTCM_AXI_WVALID),
        .DTCM_AXI_WREADY (DTCM_AXI_WREADY),
        .DTCM_AXI_BID    (DTCM_AXI_BID),
        .DTCM_AXI_BRESP  (DTCM_AXI_BRESP),
        .DTCM_AXI_BVALID (DTCM_AXI_BVALID),
        .DTCM_AXI_BREADY (DTCM_AXI_BREADY),
        .DTCM_AXI_ARID   (DTCM_AXI_ARID),
        .DTCM_AXI_ARADDR (DTCM_AXI_ARADDR),
        .DTCM_AXI_ARLEN  (DTCM_AXI_ARLEN),
        .DTCM_AXI_ARSIZE (DTCM_AXI_ARSIZE),
        .DTCM_AXI_ARBURST(DTCM_AXI_ARBURST),
        .DTCM_AXI_ARLOCK (),
        .DTCM_AXI_ARCACHE(),
        .DTCM_AXI_ARPROT (),
        .DTCM_AXI_ARQOS  (),
        .DTCM_AXI_ARVALID(DTCM_AXI_ARVALID),
        .DTCM_AXI_ARREADY(DTCM_AXI_ARREADY),
        .DTCM_AXI_RID    (DTCM_AXI_RID),
        .DTCM_AXI_RDATA  (DTCM_AXI_RDATA),
        .DTCM_AXI_RRESP  (DTCM_AXI_RRESP),
        .DTCM_AXI_RLAST  (DTCM_AXI_RLAST),
        .DTCM_AXI_RVALID (DTCM_AXI_RVALID),
        .DTCM_AXI_RREADY (DTCM_AXI_RREADY),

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

    // ========================================================================
    // 12. 片上存储子系统例化（ITCM / DTCM / 主 SRAM / BootROM）
    // ========================================================================
    // u_itcm 提供核内直连 ITCM（32 KB）及 AXI4 后门访问接口
    itcm_wrapper #(
        .ADDR_WIDTH        (`ITCM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .INIT_MEM          (INIT_ITCM),
        .INIT_FILE         (ITCM_INIT_FILE)
    ) u_itcm (
        .clk          (clk),
        .rst_n        (soc_rst_n),
        // 核心直连取指接口
        .itcm_req_i   (core_itcm_req),
        .itcm_addr_i  (core_itcm_addr),
        .itcm_gnt_o   (core_itcm_gnt),
        .itcm_rdata_o (core_itcm_rdata),
        .itcm_rvalid_o(core_itcm_rvalid),
        // AXI4 后门读写接口
        .S_AXI_AWID   (ITCM_AXI_AWID),
        .S_AXI_AWADDR (ITCM_AXI_AWADDR),
        .S_AXI_AWLEN  (ITCM_AXI_AWLEN),
        .S_AXI_AWSIZE (ITCM_AXI_AWSIZE),
        .S_AXI_AWBURST(ITCM_AXI_AWBURST),
        .S_AXI_AWVALID(ITCM_AXI_AWVALID),
        .S_AXI_AWREADY(ITCM_AXI_AWREADY),
        .S_AXI_WDATA  (ITCM_AXI_WDATA),
        .S_AXI_WSTRB  (ITCM_AXI_WSTRB),
        .S_AXI_WLAST  (ITCM_AXI_WLAST),
        .S_AXI_WVALID (ITCM_AXI_WVALID),
        .S_AXI_WREADY (ITCM_AXI_WREADY),
        .S_AXI_BID    (ITCM_AXI_BID),
        .S_AXI_BRESP  (ITCM_AXI_BRESP),
        .S_AXI_BVALID (ITCM_AXI_BVALID),
        .S_AXI_BREADY (ITCM_AXI_BREADY),
        .S_AXI_ARID   (ITCM_AXI_ARID),
        .S_AXI_ARADDR (ITCM_AXI_ARADDR),
        .S_AXI_ARLEN  (ITCM_AXI_ARLEN),
        .S_AXI_ARSIZE (ITCM_AXI_ARSIZE),
        .S_AXI_ARBURST(ITCM_AXI_ARBURST),
        .S_AXI_ARVALID(ITCM_AXI_ARVALID),
        .S_AXI_ARREADY(ITCM_AXI_ARREADY),
        .S_AXI_RID    (ITCM_AXI_RID),
        .S_AXI_RDATA  (ITCM_AXI_RDATA),
        .S_AXI_RRESP  (ITCM_AXI_RRESP),
        .S_AXI_RLAST  (ITCM_AXI_RLAST),
        .S_AXI_RVALID (ITCM_AXI_RVALID),
        .S_AXI_RREADY (ITCM_AXI_RREADY)
    );

    // u_dtcm 提供核内直连 DTCM（16 KB）及 AXI4 后门访问接口
    dtcm_wrapper #(
        .ADDR_WIDTH        (`DTCM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .INIT_MEM          (INIT_DTCM),
        .INIT_FILE         (DTCM_INIT_FILE)
    ) u_dtcm (
        .clk          (clk),
        .rst_n        (soc_rst_n),
        // 核心直连数据读写接口
        .dtcm_re_i    (core_dtcm_re),
        .dtcm_raddr_i (core_dtcm_raddr),
        .dtcm_rdata_o (core_dtcm_rdata),
        .dtcm_rvalid_o(core_dtcm_rvalid),
        .dtcm_we_i    (core_dtcm_we),
        .dtcm_wstrb_i (core_dtcm_wstrb),
        .dtcm_waddr_i (core_dtcm_waddr),
        .dtcm_wdata_i (core_dtcm_wdata),
        .dtcm_gnt_o   (core_dtcm_gnt),
        .dtcm_axi_rd_busy_o(core_dtcm_axi_rd_busy),
        // AXI4 后门读写接口
        .S_AXI_AWID   (DTCM_AXI_AWID),
        .S_AXI_AWADDR (DTCM_AXI_AWADDR),
        .S_AXI_AWLEN  (DTCM_AXI_AWLEN),
        .S_AXI_AWSIZE (DTCM_AXI_AWSIZE),
        .S_AXI_AWBURST(DTCM_AXI_AWBURST),
        .S_AXI_AWVALID(DTCM_AXI_AWVALID),
        .S_AXI_AWREADY(DTCM_AXI_AWREADY),
        .S_AXI_WDATA  (DTCM_AXI_WDATA),
        .S_AXI_WSTRB  (DTCM_AXI_WSTRB),
        .S_AXI_WLAST  (DTCM_AXI_WLAST),
        .S_AXI_WVALID (DTCM_AXI_WVALID),
        .S_AXI_WREADY (DTCM_AXI_WREADY),
        .S_AXI_BID    (DTCM_AXI_BID),
        .S_AXI_BRESP  (DTCM_AXI_BRESP),
        .S_AXI_BVALID (DTCM_AXI_BVALID),
        .S_AXI_BREADY (DTCM_AXI_BREADY),
        .S_AXI_ARID   (DTCM_AXI_ARID),
        .S_AXI_ARADDR (DTCM_AXI_ARADDR),
        .S_AXI_ARLEN  (DTCM_AXI_ARLEN),
        .S_AXI_ARSIZE (DTCM_AXI_ARSIZE),
        .S_AXI_ARBURST(DTCM_AXI_ARBURST),
        .S_AXI_ARVALID(DTCM_AXI_ARVALID),
        .S_AXI_ARREADY(DTCM_AXI_ARREADY),
        .S_AXI_RID    (DTCM_AXI_RID),
        .S_AXI_RDATA  (DTCM_AXI_RDATA),
        .S_AXI_RRESP  (DTCM_AXI_RRESP),
        .S_AXI_RLAST  (DTCM_AXI_RLAST),
        .S_AXI_RVALID (DTCM_AXI_RVALID),
        .S_AXI_RREADY (DTCM_AXI_RREADY)
    );

`ifdef ALKAID_ENABLE_LINUX_SOC
    assign SRAM_AXI_RDATA_RAW          = '0;
    assign SRAM_AXI_RDATA_FIFO_HEAD    = '0;
    assign SRAM_AXI_RDATA_FIFO_NONEMPTY = 1'b0;

    // 128MB 外部仿真 DDR（0x8000_0000..0x87FF_FFFF，复用统一总线 SRAM_AXI 端口，关闭时序延迟以加速 Linux 启动）
    ddr_sim_axi_controller #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .BASE_ADDR         (64'(`DDR_LINUX_BASE_ADDR)),
        .MEMORY_BYTES      (64'h0000_0000_0800_0000),
        .ENABLE_DDR_TIMING (1'b0)
    ) u_ddr_sim (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(soc_rst_n),
        .S_AXI_AWID   (SRAM_AXI_AWID),
        .S_AXI_AWADDR (SRAM_AXI_AWADDR),
        .S_AXI_AWLEN  (SRAM_AXI_AWLEN),
        .S_AXI_AWSIZE (SRAM_AXI_AWSIZE),
        .S_AXI_AWBURST(SRAM_AXI_AWBURST),
        .S_AXI_AWLOCK (SRAM_AXI_AWLOCK),
        .S_AXI_AWCACHE(SRAM_AXI_AWCACHE),
        .S_AXI_AWPROT (SRAM_AXI_AWPROT),
        .S_AXI_AWQOS  (SRAM_AXI_AWQOS),
        .S_AXI_AWVALID(SRAM_AXI_AWVALID),
        .S_AXI_AWREADY(SRAM_AXI_AWREADY),
        .S_AXI_WDATA  (SRAM_AXI_WDATA),
        .S_AXI_WSTRB  (SRAM_AXI_WSTRB),
        .S_AXI_WLAST  (SRAM_AXI_WLAST),
        .S_AXI_WVALID (SRAM_AXI_WVALID),
        .S_AXI_WREADY (SRAM_AXI_WREADY),
        .S_AXI_BID    (SRAM_AXI_BID),
        .S_AXI_BRESP  (SRAM_AXI_BRESP),
        .S_AXI_BVALID (SRAM_AXI_BVALID),
        .S_AXI_BREADY (SRAM_AXI_BREADY),
        .S_AXI_ARID   (SRAM_AXI_ARID),
        .S_AXI_ARADDR (SRAM_AXI_ARADDR),
        .S_AXI_ARLEN  (SRAM_AXI_ARLEN),
        .S_AXI_ARSIZE (SRAM_AXI_ARSIZE),
        .S_AXI_ARBURST(SRAM_AXI_ARBURST),
        .S_AXI_ARLOCK (SRAM_AXI_ARLOCK),
        .S_AXI_ARCACHE(SRAM_AXI_ARCACHE),
        .S_AXI_ARPROT (SRAM_AXI_ARPROT),
        .S_AXI_ARQOS  (SRAM_AXI_ARQOS),
        .S_AXI_ARVALID(SRAM_AXI_ARVALID),
        .S_AXI_ARREADY(SRAM_AXI_ARREADY),
        .S_AXI_RID    (SRAM_AXI_RID),
        .S_AXI_RDATA  (SRAM_AXI_RDATA),
        .S_AXI_RRESP  (SRAM_AXI_RRESP),
        .S_AXI_RLAST  (SRAM_AXI_RLAST),
        .S_AXI_RVALID (SRAM_AXI_RVALID),
        .S_AXI_RREADY (SRAM_AXI_RREADY)
    );

    // 4KB 只读 Linux 启动 ROM（0x0001_0000），上电后设置 a0=mhartid, a1=0x87F0_0000 并跳转 0x8000_0000
    linux_bootrom_axi #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`BOOTROM_ADDR_WIDTH)
    ) u_linux_bootrom (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(soc_rst_n),
        .S_AXI_AWID   (BOOTROM_AXI_AWID),
        .S_AXI_AWADDR (BOOTROM_AXI_AWADDR[`BOOTROM_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (BOOTROM_AXI_AWLEN),
        .S_AXI_AWSIZE (BOOTROM_AXI_AWSIZE),
        .S_AXI_AWBURST(BOOTROM_AXI_AWBURST),
        .S_AXI_AWLOCK (1'b0),
        .S_AXI_AWCACHE(4'd0),
        .S_AXI_AWPROT (3'd0),
        .S_AXI_AWQOS  (4'd0),
        .S_AXI_AWVALID(BOOTROM_AXI_AWVALID),
        .S_AXI_AWREADY(BOOTROM_AXI_AWREADY),
        .S_AXI_WDATA  (BOOTROM_AXI_WDATA),
        .S_AXI_WSTRB  (BOOTROM_AXI_WSTRB),
        .S_AXI_WLAST  (BOOTROM_AXI_WLAST),
        .S_AXI_WVALID (BOOTROM_AXI_WVALID),
        .S_AXI_WREADY (BOOTROM_AXI_WREADY),
        .S_AXI_BID    (BOOTROM_AXI_BID),
        .S_AXI_BRESP  (BOOTROM_AXI_BRESP),
        .S_AXI_BVALID (BOOTROM_AXI_BVALID),
        .S_AXI_BREADY (BOOTROM_AXI_BREADY),
        .S_AXI_ARID   (BOOTROM_AXI_ARID),
        .S_AXI_ARADDR (BOOTROM_AXI_ARADDR[`BOOTROM_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (BOOTROM_AXI_ARLEN),
        .S_AXI_ARSIZE (BOOTROM_AXI_ARSIZE),
        .S_AXI_ARBURST(BOOTROM_AXI_ARBURST),
        .S_AXI_ARLOCK (1'b0),
        .S_AXI_ARCACHE(4'd0),
        .S_AXI_ARPROT (3'd0),
        .S_AXI_ARQOS  (4'd0),
        .S_AXI_ARVALID(BOOTROM_AXI_ARVALID),
        .S_AXI_ARREADY(BOOTROM_AXI_ARREADY),
        .S_AXI_RID    (BOOTROM_AXI_RID),
        .S_AXI_RDATA  (BOOTROM_AXI_RDATA),
        .S_AXI_RRESP  (BOOTROM_AXI_RRESP),
        .S_AXI_RLAST  (BOOTROM_AXI_RLAST),
        .S_AXI_RVALID (BOOTROM_AXI_RVALID),
        .S_AXI_RREADY (BOOTROM_AXI_RREADY)
    );

`else
    // u_sram 提供统一总线主 SRAM（0x8000_0000，256 KB）；伪双端口 RAM 支持并发读写
    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH        (`SRAM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .INIT_MEM          (INIT_SRAM),
        .INIT_FILE         (SRAM_INIT_FILE),
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`SRAM_ADDR_WIDTH),
        .REGISTER_RDATA    (1'b0)
    ) u_sram (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(soc_rst_n),
        .S_AXI_AWID   (SRAM_AXI_AWID),
        .S_AXI_AWADDR (SRAM_AXI_AWADDR[`SRAM_ADDR_WIDTH-1:0]),
        .S_AXI_AWLEN  (SRAM_AXI_AWLEN),
        .S_AXI_AWSIZE (SRAM_AXI_AWSIZE),
        .S_AXI_AWBURST(SRAM_AXI_AWBURST),
        .S_AXI_AWLOCK (SRAM_AXI_AWLOCK),
        .S_AXI_AWCACHE(SRAM_AXI_AWCACHE),
        .S_AXI_AWPROT (SRAM_AXI_AWPROT),
        .S_AXI_AWQOS  (SRAM_AXI_AWQOS),
        .S_AXI_AWVALID(SRAM_AXI_AWVALID),
        .S_AXI_AWREADY(SRAM_AXI_AWREADY),
        .S_AXI_WDATA  (SRAM_AXI_WDATA),
        .S_AXI_WSTRB  (SRAM_AXI_WSTRB),
        .S_AXI_WLAST  (SRAM_AXI_WLAST),
        .S_AXI_WVALID (SRAM_AXI_WVALID),
        .S_AXI_WREADY (SRAM_AXI_WREADY),
        .S_AXI_BID    (SRAM_AXI_BID),
        .S_AXI_BRESP  (SRAM_AXI_BRESP),
        .S_AXI_BVALID (SRAM_AXI_BVALID),
        .S_AXI_BREADY (SRAM_AXI_BREADY),
        .S_AXI_ARID   (SRAM_AXI_ARID),
        .S_AXI_ARADDR (SRAM_AXI_ARADDR[`SRAM_ADDR_WIDTH-1:0]),
        .S_AXI_ARLEN  (SRAM_AXI_ARLEN),
        .S_AXI_ARSIZE (SRAM_AXI_ARSIZE),
        .S_AXI_ARBURST(SRAM_AXI_ARBURST),
        .S_AXI_ARLOCK (SRAM_AXI_ARLOCK),
        .S_AXI_ARCACHE(SRAM_AXI_ARCACHE),
        .S_AXI_ARPROT (SRAM_AXI_ARPROT),
        .S_AXI_ARQOS  (SRAM_AXI_ARQOS),
        .S_AXI_ARVALID(SRAM_AXI_ARVALID),
        .S_AXI_ARREADY(SRAM_AXI_ARREADY),
        .S_AXI_RID    (SRAM_AXI_RID),
        .S_AXI_RDATA  (SRAM_AXI_RDATA),
        .S_AXI_RRESP  (SRAM_AXI_RRESP),
        .S_AXI_RLAST  (SRAM_AXI_RLAST),
        .S_AXI_RVALID (SRAM_AXI_RVALID),
        .S_AXI_RREADY (SRAM_AXI_RREADY),
        .S_AXI_RDATA_RAW          (SRAM_AXI_RDATA_RAW),
        .S_AXI_RDATA_FIFO_HEAD    (SRAM_AXI_RDATA_FIFO_HEAD),
        .S_AXI_RDATA_FIFO_NONEMPTY(SRAM_AXI_RDATA_FIFO_NONEMPTY)
    );

    // u_bootrom 提供片上只读 BootROM（0x0001_0000，4 KB）
    bootrom_axi_slave #(
        .ADDR_WIDTH        (`BOOTROM_ADDR_WIDTH),
        .DATA_WIDTH        (`BUS_DATA_WIDTH),
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH)
    ) u_bootrom (
        .clk          (clk),
        .rst_n        (soc_rst_n),
        .S_AXI_AWID   (BOOTROM_AXI_AWID),
        .S_AXI_AWADDR (BOOTROM_AXI_AWADDR),
        .S_AXI_AWLEN  (BOOTROM_AXI_AWLEN),
        .S_AXI_AWSIZE (BOOTROM_AXI_AWSIZE),
        .S_AXI_AWBURST(BOOTROM_AXI_AWBURST),
        .S_AXI_AWVALID(BOOTROM_AXI_AWVALID),
        .S_AXI_AWREADY(BOOTROM_AXI_AWREADY),
        .S_AXI_WDATA  (BOOTROM_AXI_WDATA),
        .S_AXI_WSTRB  (BOOTROM_AXI_WSTRB),
        .S_AXI_WLAST  (BOOTROM_AXI_WLAST),
        .S_AXI_WVALID (BOOTROM_AXI_WVALID),
        .S_AXI_WREADY (BOOTROM_AXI_WREADY),
        .S_AXI_BID    (BOOTROM_AXI_BID),
        .S_AXI_BRESP  (BOOTROM_AXI_BRESP),
        .S_AXI_BVALID (BOOTROM_AXI_BVALID),
        .S_AXI_BREADY (BOOTROM_AXI_BREADY),
        .S_AXI_ARID   (BOOTROM_AXI_ARID),
        .S_AXI_ARADDR (BOOTROM_AXI_ARADDR),
        .S_AXI_ARLEN  (BOOTROM_AXI_ARLEN),
        .S_AXI_ARSIZE (BOOTROM_AXI_ARSIZE),
        .S_AXI_ARBURST(BOOTROM_AXI_ARBURST),
        .S_AXI_ARVALID(BOOTROM_AXI_ARVALID),
        .S_AXI_ARREADY(BOOTROM_AXI_ARREADY),
        .S_AXI_RID    (BOOTROM_AXI_RID),
        .S_AXI_RDATA  (BOOTROM_AXI_RDATA),
        .S_AXI_RRESP  (BOOTROM_AXI_RRESP),
        .S_AXI_RLAST  (BOOTROM_AXI_RLAST),
        .S_AXI_RVALID (BOOTROM_AXI_RVALID),
        .S_AXI_RREADY (BOOTROM_AXI_RREADY)
    );
`endif

endmodule

`default_nettype wire
