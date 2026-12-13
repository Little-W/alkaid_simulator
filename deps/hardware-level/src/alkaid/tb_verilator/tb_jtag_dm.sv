`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: tb_jtag_dm
// 功能描述: JTAG 调试模块与 BootROM 尾部 Flash 下载模式端到端 Verilator 测试顶层。
//           直连 alkaid_soc_top 与空白 Micron MT25QL128ABA QSPI Flash 模型。
// ============================================================================
module tb_jtag_dm (
    input  wire clk,
    input  wire rst_n,
    input  wire jtag_tck_i,
    input  wire jtag_tms_i,
    input  wire jtag_tdi_i,
    output wire jtag_tdo_o,
    input  wire jtag_trst_n_i
);
    wire [31:0] gpio0_out;
    wire [31:0] gpio0_dir;
    wire [31:0] gpio0_in;
    wire [31:0] gpio1_out;
    wire [31:0] gpio1_dir;
    wire        uart0_txd;

    // GPIO0[22:30] 复用 QSPI 接口连接 Micron Flash 行为模型
    wire       flash_sck  = gpio0_out[22];
    wire       flash_cs_n = gpio0_out[23];
    wire [3:0] flash_sdo  = gpio0_out[30:27];
    wire [3:0] flash_oe   = gpio0_dir[30:27];
    wire [3:0] flash_sdi;

    assign gpio0_in = {1'b0, flash_sdi, 27'd0};

    tb_qspi_flash_model #(
        .MEM_BYTES(16 * 1024 * 1024)
    ) u_qspi_flash (
        .spi_clk(flash_sck),
        .spi_csn(flash_cs_n),
        .spi_sdo(flash_sdo),
        .spi_oe (flash_oe),
        .spi_sdi(flash_sdi)
    );

    alkaid_soc_top #(
        .ENABLE_PERIP_SPI(1'b1),
        .ENABLE_JTAG_DM  (1'b1)
    ) u_soc (
        .clk           (clk),
        .rst_n         (rst_n),
        .boot_sel_i    (1'b1), // 从片上 BootROM (0x0001_0000) 启动
        .NPU_DMA_AXI_AWID    (8'd0),
        .NPU_DMA_AXI_AWADDR  (64'd0),
        .NPU_DMA_AXI_AWLEN   (8'd0),
        .NPU_DMA_AXI_AWSIZE  (3'd0),
        .NPU_DMA_AXI_AWBURST (2'd0),
        .NPU_DMA_AXI_AWLOCK  (1'b0),
        .NPU_DMA_AXI_AWCACHE (4'd0),
        .NPU_DMA_AXI_AWPROT  (3'd0),
        .NPU_DMA_AXI_AWQOS   (4'd0),
        .NPU_DMA_AXI_AWVALID (1'b0),
        .NPU_DMA_AXI_AWREADY (),
        .NPU_DMA_AXI_WDATA   (64'd0),
        .NPU_DMA_AXI_WSTRB   (8'd0),
        .NPU_DMA_AXI_WLAST   (1'b0),
        .NPU_DMA_AXI_WVALID  (1'b0),
        .NPU_DMA_AXI_WREADY  (),
        .NPU_DMA_AXI_BID     (),
        .NPU_DMA_AXI_BRESP   (),
        .NPU_DMA_AXI_BVALID  (),
        .NPU_DMA_AXI_BREADY  (1'b0),
        .NPU_DMA_AXI_ARID    (8'd0),
        .NPU_DMA_AXI_ARADDR  (64'd0),
        .NPU_DMA_AXI_ARLEN   (8'd0),
        .NPU_DMA_AXI_ARSIZE  (3'd0),
        .NPU_DMA_AXI_ARBURST (2'd0),
        .NPU_DMA_AXI_ARLOCK  (1'b0),
        .NPU_DMA_AXI_ARCACHE (4'd0),
        .NPU_DMA_AXI_ARPROT  (3'd0),
        .NPU_DMA_AXI_ARQOS   (4'd0),
        .NPU_DMA_AXI_ARVALID (1'b0),
        .NPU_DMA_AXI_ARREADY (),
        .NPU_DMA_AXI_RID     (),
        .NPU_DMA_AXI_RDATA   (),
        .NPU_DMA_AXI_RRESP   (),
        .NPU_DMA_AXI_RLAST   (),
        .NPU_DMA_AXI_RVALID  (),
        .NPU_DMA_AXI_RREADY  (1'b0),
        .NPU_CTRL_AXI_AWID   (),
        .NPU_CTRL_AXI_AWADDR (),
        .NPU_CTRL_AXI_AWLEN  (),
        .NPU_CTRL_AXI_AWSIZE (),
        .NPU_CTRL_AXI_AWBURST(),
        .NPU_CTRL_AXI_AWLOCK (),
        .NPU_CTRL_AXI_AWCACHE(),
        .NPU_CTRL_AXI_AWPROT (),
        .NPU_CTRL_AXI_AWQOS  (),
        .NPU_CTRL_AXI_AWVALID(),
        .NPU_CTRL_AXI_AWREADY(1'b0),
        .NPU_CTRL_AXI_WDATA  (),
        .NPU_CTRL_AXI_WSTRB  (),
        .NPU_CTRL_AXI_WLAST  (),
        .NPU_CTRL_AXI_WVALID (),
        .NPU_CTRL_AXI_WREADY (1'b0),
        .NPU_CTRL_AXI_BID    (8'd0),
        .NPU_CTRL_AXI_BRESP  (2'd0),
        .NPU_CTRL_AXI_BVALID (1'b0),
        .NPU_CTRL_AXI_BREADY (),
        .NPU_CTRL_AXI_ARID   (),
        .NPU_CTRL_AXI_ARADDR (),
        .NPU_CTRL_AXI_ARLEN  (),
        .NPU_CTRL_AXI_ARSIZE (),
        .NPU_CTRL_AXI_ARBURST(),
        .NPU_CTRL_AXI_ARLOCK (),
        .NPU_CTRL_AXI_ARCACHE(),
        .NPU_CTRL_AXI_ARPROT (),
        .NPU_CTRL_AXI_ARQOS  (),
        .NPU_CTRL_AXI_ARVALID(),
        .NPU_CTRL_AXI_ARREADY(1'b0),
        .NPU_CTRL_AXI_RID    (8'd0),
        .NPU_CTRL_AXI_RDATA  (64'd0),
        .NPU_CTRL_AXI_RRESP  (2'd0),
        .NPU_CTRL_AXI_RLAST  (1'b0),
        .NPU_CTRL_AXI_RVALID (1'b0),
        .NPU_CTRL_AXI_RREADY (),
        .uart0_rxd_i   (1'b1),
        .uart0_txd_o   (uart0_txd),
        .gpio0_in_i    (gpio0_in),
        .gpio0_out_o   (gpio0_out),
        .gpio0_dir_o   (gpio0_dir),
        .gpio1_in_i    (32'd0),
        .gpio1_out_o   (gpio1_out),
        .gpio1_dir_o   (gpio1_dir),
        .low_speed_clk_i(1'b0),
        .jtag_tck_i    (jtag_tck_i),
        .jtag_tms_i    (jtag_tms_i),
        .jtag_tdi_i    (jtag_tdi_i),
        .jtag_tdo_o    (jtag_tdo_o),
        .jtag_trst_n_i (jtag_trst_n_i)
    );
endmodule
