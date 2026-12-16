`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: tb_linux_soc
// 功能描述: Alkaid Linux 最小 SoC Verilator 仿真顶层封装
//           - 例化 alkaid_soc_top（64 位、S-mode、BootROM 0x0001_0000、
//             128MB DDR 0x8000_0000、SiFive PLIC 0x0C00_0000、NS16550A UART 0x1000_0000）
//           - 通过 DPI-C 导出 tb_load_binary / tb_read_word64，供 C++ 驱动高速加载
//             OpenSBI / Linux Image / DTB 并轮询可选 tohost 地址
//           - 将串口仿真旁路端口与 MMU/TLB 性能计数脉冲引出至 C++ 仿真主循环
// ============================================================================
module tb_linux_soc (
    input  wire       clk,
    input  wire       rst_n,

    // 串口仿真旁路接口（直连 ns16550a_uart_apb）
    output wire       sim_uart_tx_valid_o,
    output wire [7:0] sim_uart_tx_data_o,
    input  wire       sim_uart_rx_valid_i,
    input  wire [7:0] sim_uart_rx_data_i,
    output wire       sim_uart_rx_ready_o,

    // MMU / TLB 性能计数脉冲输出
    output wire       perf_itlb_hit_o,
    output wire       perf_itlb_miss_o,
    output wire       perf_dtlb_hit_o,
    output wire       perf_dtlb_miss_o,
    output wire       perf_stlb_hit_o,
    output wire       perf_stlb_miss_o,
    output wire       perf_ptw_req_o,
    output wire       perf_coalesced_fills_o,

    // 轻量级调试观测端口（仅用于 --trace-pc / --trace-traps 诊断）
    output wire [63:0] dbg_pc_o,
    output wire [31:0] dbg_inst_o,
    output wire        dbg_inst_valid_o,
    output wire [1:0]  dbg_priv_o,
    output wire        dbg_trap_o,
    output wire [63:0] dbg_mcause_o,
    output wire [63:0] dbg_mepc_o,
    output wire [63:0] dbg_mtval_o,
    output wire [63:0] dbg_scause_o,
    output wire [63:0] dbg_sepc_o,
    output wire [63:0] dbg_stval_o,
    output wire [63:0] dbg_satp_o,
    output wire [31:0] dbg_uart_stat_o,
    output wire [7:0]  dbg_plic_stat_o,
    output wire [63:0] dbg_ifu_pc_o,
    output wire [63:0] dbg_fe_stat_o
);

    // 未使用的片上外设与 NPU 端口占位线网
    wire        unused_uart0_txd;
    wire [31:0] unused_gpio0_out;
    wire [31:0] unused_gpio0_dir;
    wire [31:0] unused_gpio1_out;
    wire [31:0] unused_gpio1_dir;
    wire        unused_npu_dma_awready;
    wire        unused_npu_dma_wready;
    wire [7:0]  unused_npu_dma_bid;
    wire [1:0]  unused_npu_dma_bresp;
    wire        unused_npu_dma_bvalid;
    wire        unused_npu_dma_arready;
    wire [7:0]  unused_npu_dma_rid;
    wire [63:0] unused_npu_dma_rdata;
    wire [1:0]  unused_npu_dma_rresp;
    wire        unused_npu_dma_rlast;
    wire        unused_npu_dma_rvalid;
    wire [7:0]  unused_npu_ctrl_awid;
    wire [63:0] unused_npu_ctrl_awaddr;
    wire [7:0]  unused_npu_ctrl_awlen;
    wire [2:0]  unused_npu_ctrl_awsize;
    wire [1:0]  unused_npu_ctrl_awburst;
    wire        unused_npu_ctrl_awlock;
    wire [3:0]  unused_npu_ctrl_awcache;
    wire [2:0]  unused_npu_ctrl_awprot;
    wire [3:0]  unused_npu_ctrl_awqos;
    wire        unused_npu_ctrl_awvalid;
    wire [63:0] unused_npu_ctrl_wdata;
    wire [7:0]  unused_npu_ctrl_wstrb;
    wire        unused_npu_ctrl_wlast;
    wire        unused_npu_ctrl_wvalid;
    wire        unused_npu_ctrl_bready;
    wire [7:0]  unused_npu_ctrl_arid;
    wire [63:0] unused_npu_ctrl_araddr;
    wire [7:0]  unused_npu_ctrl_arlen;
    wire [2:0]  unused_npu_ctrl_arsize;
    wire [1:0]  unused_npu_ctrl_arburst;
    wire        unused_npu_ctrl_arlock;
    wire [3:0]  unused_npu_ctrl_arcache;
    wire [2:0]  unused_npu_ctrl_arprot;
    wire [3:0]  unused_npu_ctrl_arqos;
    wire        unused_npu_ctrl_arvalid;
    wire        unused_npu_ctrl_rready;

    // ------------------------------------------------------------------------
    // Linux 最小 SoC 顶层例化
    // ------------------------------------------------------------------------
    alkaid_soc_top #(
        .ENABLE_RV64           (1'b1),
        .ENABLE_SUPERVISOR     (1'b1),
        .ENABLE_MMU_SV39       (`HAS_MMU_SV39),
        .ENABLE_TLB_COALESCING (`ENABLE_TLB_COALESCING),
        .ENABLE_NPU_AXI        (1'b0),
        .ENABLE_JTAG_DM        (1'b0),
        .ENABLE_DDR_SIM        (1'b0),
        .ENABLE_ICACHE         (1'b0),
        .ENABLE_DCACHE         (1'b0),
        .INIT_ITCM             (1'b0),
        .INIT_DTCM             (1'b0),
        .ENABLE_PERIP_TIMER    (1'b0),
        .ENABLE_PERIP_SPI      (1'b0),
        .ENABLE_PERIP_I2C0     (1'b0),
        .ENABLE_PERIP_I2C1     (1'b0),
        .ENABLE_PERIP_UART0    (1'b0),
        .ENABLE_PERIP_UART1    (1'b0),
        .ENABLE_PERIP_GPIO0    (1'b0),
        .ENABLE_PERIP_GPIO1    (1'b0)
    ) u_soc (
        .clk                    (clk),
        .rst_n                  (rst_n),

        // NPU 外部接口空闲绑定
        .NPU_DMA_AXI_AWID       (8'd0),
        .NPU_DMA_AXI_AWADDR     (64'd0),
        .NPU_DMA_AXI_AWLEN      (8'd0),
        .NPU_DMA_AXI_AWSIZE     (3'd0),
        .NPU_DMA_AXI_AWBURST    (2'd0),
        .NPU_DMA_AXI_AWLOCK     (1'b0),
        .NPU_DMA_AXI_AWCACHE    (4'd0),
        .NPU_DMA_AXI_AWPROT     (3'd0),
        .NPU_DMA_AXI_AWQOS      (4'd0),
        .NPU_DMA_AXI_AWVALID    (1'b0),
        .NPU_DMA_AXI_AWREADY    (unused_npu_dma_awready),
        .NPU_DMA_AXI_WDATA      (64'd0),
        .NPU_DMA_AXI_WSTRB      (8'd0),
        .NPU_DMA_AXI_WLAST      (1'b0),
        .NPU_DMA_AXI_WVALID     (1'b0),
        .NPU_DMA_AXI_WREADY     (unused_npu_dma_wready),
        .NPU_DMA_AXI_BID        (unused_npu_dma_bid),
        .NPU_DMA_AXI_BRESP      (unused_npu_dma_bresp),
        .NPU_DMA_AXI_BVALID     (unused_npu_dma_bvalid),
        .NPU_DMA_AXI_BREADY     (1'b0),
        .NPU_DMA_AXI_ARID       (8'd0),
        .NPU_DMA_AXI_ARADDR     (64'd0),
        .NPU_DMA_AXI_ARLEN      (8'd0),
        .NPU_DMA_AXI_ARSIZE     (3'd0),
        .NPU_DMA_AXI_ARBURST    (2'd0),
        .NPU_DMA_AXI_ARLOCK     (1'b0),
        .NPU_DMA_AXI_ARCACHE    (4'd0),
        .NPU_DMA_AXI_ARPROT     (3'd0),
        .NPU_DMA_AXI_ARQOS      (4'd0),
        .NPU_DMA_AXI_ARVALID    (1'b0),
        .NPU_DMA_AXI_ARREADY    (unused_npu_dma_arready),
        .NPU_DMA_AXI_RID        (unused_npu_dma_rid),
        .NPU_DMA_AXI_RDATA      (unused_npu_dma_rdata),
        .NPU_DMA_AXI_RRESP      (unused_npu_dma_rresp),
        .NPU_DMA_AXI_RLAST      (unused_npu_dma_rlast),
        .NPU_DMA_AXI_RVALID     (unused_npu_dma_rvalid),
        .NPU_DMA_AXI_RREADY     (1'b0),

        .NPU_CTRL_AXI_AWID      (unused_npu_ctrl_awid),
        .NPU_CTRL_AXI_AWADDR    (unused_npu_ctrl_awaddr),
        .NPU_CTRL_AXI_AWLEN     (unused_npu_ctrl_awlen),
        .NPU_CTRL_AXI_AWSIZE    (unused_npu_ctrl_awsize),
        .NPU_CTRL_AXI_AWBURST   (unused_npu_ctrl_awburst),
        .NPU_CTRL_AXI_AWLOCK    (unused_npu_ctrl_awlock),
        .NPU_CTRL_AXI_AWCACHE   (unused_npu_ctrl_awcache),
        .NPU_CTRL_AXI_AWPROT    (unused_npu_ctrl_awprot),
        .NPU_CTRL_AXI_AWQOS     (unused_npu_ctrl_awqos),
        .NPU_CTRL_AXI_AWVALID   (unused_npu_ctrl_awvalid),
        .NPU_CTRL_AXI_AWREADY   (1'b0),
        .NPU_CTRL_AXI_WDATA     (unused_npu_ctrl_wdata),
        .NPU_CTRL_AXI_WSTRB     (unused_npu_ctrl_wstrb),
        .NPU_CTRL_AXI_WLAST     (unused_npu_ctrl_wlast),
        .NPU_CTRL_AXI_WVALID    (unused_npu_ctrl_wvalid),
        .NPU_CTRL_AXI_WREADY    (1'b0),
        .NPU_CTRL_AXI_BID       (8'd0),
        .NPU_CTRL_AXI_BRESP     (2'd0),
        .NPU_CTRL_AXI_BVALID    (1'b0),
        .NPU_CTRL_AXI_BREADY    (unused_npu_ctrl_bready),
        .NPU_CTRL_AXI_ARID      (unused_npu_ctrl_arid),
        .NPU_CTRL_AXI_ARADDR    (unused_npu_ctrl_araddr),
        .NPU_CTRL_AXI_ARLEN     (unused_npu_ctrl_arlen),
        .NPU_CTRL_AXI_ARSIZE    (unused_npu_ctrl_arsize),
        .NPU_CTRL_AXI_ARBURST   (unused_npu_ctrl_arburst),
        .NPU_CTRL_AXI_ARLOCK    (unused_npu_ctrl_arlock),
        .NPU_CTRL_AXI_ARCACHE   (unused_npu_ctrl_arcache),
        .NPU_CTRL_AXI_ARPROT    (unused_npu_ctrl_arprot),
        .NPU_CTRL_AXI_ARQOS     (unused_npu_ctrl_arqos),
        .NPU_CTRL_AXI_ARVALID   (unused_npu_ctrl_arvalid),
        .NPU_CTRL_AXI_ARREADY   (1'b0),
        .NPU_CTRL_AXI_RID       (8'd0),
        .NPU_CTRL_AXI_RDATA     (64'd0),
        .NPU_CTRL_AXI_RRESP     (2'd0),
        .NPU_CTRL_AXI_RLAST     (1'b1),
        .NPU_CTRL_AXI_RVALID    (1'b0),
        .NPU_CTRL_AXI_RREADY    (unused_npu_ctrl_rready),

        // 传统串口与 GPIO 引脚空闲绑定
        .uart0_rxd_i            (1'b1),
        .uart0_txd_o            (unused_uart0_txd),
        .gpio0_in_i             (32'd0),
        .gpio0_out_o            (unused_gpio0_out),
        .gpio0_dir_o            (unused_gpio0_dir),
        .gpio1_in_i             (32'd0),
        .gpio1_out_o            (unused_gpio1_out),
        .gpio1_dir_o            (unused_gpio1_dir),
        .boot_sel_i             (1'b1),
        .low_speed_clk_i        (1'b0),
        .jtag_tck_i             (1'b0),
        .jtag_tms_i             (1'b0),
        .jtag_tdi_i             (1'b0),
        .jtag_tdo_o             (),
        .jtag_trst_n_i          (1'b0),

        // Linux 仿真串口旁路接口
        .sim_uart_tx_valid_o    (sim_uart_tx_valid_o),
        .sim_uart_tx_data_o     (sim_uart_tx_data_o),
        .sim_uart_rx_valid_i    (sim_uart_rx_valid_i),
        .sim_uart_rx_data_i     (sim_uart_rx_data_i),
        .sim_uart_rx_ready_o    (sim_uart_rx_ready_o),

        // MMU / TLB 性能计数脉冲
        .perf_itlb_hit_o        (perf_itlb_hit_o),
        .perf_itlb_miss_o       (perf_itlb_miss_o),
        .perf_dtlb_hit_o        (perf_dtlb_hit_o),
        .perf_dtlb_miss_o       (perf_dtlb_miss_o),
        .perf_stlb_hit_o        (perf_stlb_hit_o),
        .perf_stlb_miss_o       (perf_stlb_miss_o),
        .perf_ptw_req_o         (perf_ptw_req_o),
        .perf_coalesced_fills_o (perf_coalesced_fills_o)
    );

    // ------------------------------------------------------------------------
    // DPI-C 仿真辅助接口：高速二进制镜像加载与 DDR 64 位字读取（tohost 监测）
    // ------------------------------------------------------------------------
    export "DPI-C" task tb_load_binary;
    task automatic tb_load_binary(
        input string           filename,
        input longint unsigned base_addr
    );
        u_soc.u_ddr_sim.load_binary_file(filename, base_addr);
    endtask

    export "DPI-C" function tb_read_word64;
    function automatic longint unsigned tb_read_word64(
        input longint unsigned addr
    );
`ifdef ALKAID_ENABLE_MMU_SV39
        if (addr[63:27] == 37'h10) begin
            logic [7:0]  dc_set;
            logic [1:0]  dc_word;
            logic [13:0] dc_tag;
            dc_set  = addr[12:5];
            dc_word = addr[4:3];
            dc_tag  = addr[26:13];
            if (u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.valid_w0_q[dc_set] &&
                u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.dirty_w0_q[dc_set] &&
                (u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.tag_ram_w0[dc_set] == dc_tag)) begin
                return u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.data_ram_w0[{dc_set, dc_word}];
            end
            if (u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.valid_w1_q[dc_set] &&
                u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.dirty_w1_q[dc_set] &&
                (u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.tag_ram_w1[dc_set] == dc_tag)) begin
                return u_soc.u_core.gen_mmu_m1_direct.gen_core_dcache.u_core_dcache.data_ram_w1[{dc_set, dc_word}];
            end
        end
`endif
        return u_soc.u_ddr_sim.sim_read_word64(addr);
    endfunction

    assign dbg_uart_stat_o  = {10'd0, u_soc.u_linux_uart0.irq_o, u_soc.u_linux_uart0.thre_ip_q,
                               u_soc.u_linux_uart0.ier_q, u_soc.u_linux_uart0.iir_val,
                               u_soc.u_linux_uart0.lsr_val};
    assign dbg_plic_stat_o  = {4'd0, u_soc.u_plic_sifive.seip_o, u_soc.u_plic_sifive.claimed_q[1],
                               u_soc.u_plic_sifive.pending_q[1], u_soc.u_plic_sifive.enable_c1_q[1]};

`ifdef ALKAID_ENABLE_P8
    assign dbg_pc_o         = u_soc.gen_p8_core.u_core.dbg_commit_pc0;
    assign dbg_inst_o       = 32'd0;
    assign dbg_inst_valid_o = u_soc.gen_p8_core.u_core.dbg_commit_valid0;
    assign dbg_priv_o       = u_soc.gen_p8_core.u_core.cur_priv_o;
    assign dbg_trap_o       = u_soc.gen_p8_core.u_core.dbg_trap_valid;
    assign dbg_mcause_o     = u_soc.gen_p8_core.u_core.dbg_mcause;
    assign dbg_mepc_o       = u_soc.gen_p8_core.u_core.dbg_mepc;
    assign dbg_mtval_o      = u_soc.gen_p8_core.u_core.dbg_mtval;
    assign dbg_scause_o     = u_soc.gen_p8_core.u_core.dbg_scause;
    assign dbg_sepc_o       = u_soc.gen_p8_core.u_core.dbg_sepc;
    assign dbg_stval_o      = u_soc.gen_p8_core.u_core.dbg_stval;
    assign dbg_satp_o       = u_soc.gen_p8_core.u_core.csr_satp_o;
    assign dbg_ifu_pc_o     = u_soc.gen_p8_core.u_core.dbg_commit_pc0;
    assign dbg_fe_stat_o    = {
        56'd0,
        u_soc.gen_p8_core.u_core.M0_AXI_ARVALID,
        u_soc.gen_p8_core.u_core.M0_AXI_ARREADY,
        u_soc.gen_p8_core.u_core.M0_AXI_RVALID,
        u_soc.gen_p8_core.u_core.M1_AXI_ARVALID,
        u_soc.gen_p8_core.u_core.M1_AXI_ARREADY,
        u_soc.gen_p8_core.u_core.M1_AXI_RVALID,
        u_soc.gen_p8_core.u_core.M1_AXI_AWVALID,
        u_soc.gen_p8_core.u_core.M1_AXI_AWREADY
    };
`else
    assign dbg_pc_o         = u_soc.gen_legacy_core.u_core.dispatch_inst_addr_o;
    assign dbg_inst_o       = u_soc.gen_legacy_core.u_core.dispatch_inst_o;
    assign dbg_inst_valid_o = u_soc.gen_legacy_core.u_core.dispatch_inst_valid_o;
    assign dbg_priv_o       = u_soc.gen_legacy_core.u_core.cur_priv_o;
    assign dbg_trap_o       = u_soc.gen_legacy_core.u_core.clint_int_assert_i;
    assign dbg_mcause_o     = u_soc.gen_legacy_core.u_core.u_csr.mcause;
    assign dbg_mepc_o       = u_soc.gen_legacy_core.u_core.u_csr.mepc;
    assign dbg_mtval_o      = u_soc.gen_legacy_core.u_core.u_csr.mtval;
    assign dbg_scause_o     = u_soc.gen_legacy_core.u_core.u_csr.scause;
    assign dbg_sepc_o       = u_soc.gen_legacy_core.u_core.u_csr.sepc;
    assign dbg_stval_o      = u_soc.gen_legacy_core.u_core.u_csr.stval;
    assign dbg_satp_o       = u_soc.gen_legacy_core.u_core.csr_satp_o;
    assign dbg_ifu_pc_o     = u_soc.gen_legacy_core.u_core.u_ifu.pc;
    assign dbg_fe_stat_o    = {
        24'd0,
        u_soc.gen_legacy_core.u_core.u_ifu.u_ifu_axi_master.fault_pending_q,
        u_soc.gen_legacy_core.u_core.u_ifu.u_ifu_axi_master.fault_injected_q,
        u_soc.gen_legacy_core.u_core.u_ifu.axi_buf_full,
        u_soc.gen_legacy_core.u_core.u_ifu.axi_pc_stall,
        u_soc.gen_legacy_core.u_core.ifu_mmu_req_valid,
        u_soc.gen_legacy_core.u_core.ifu_mmu_stall,
        u_soc.gen_legacy_core.u_core.ifu_mmu_resp_valid,
        u_soc.gen_legacy_core.u_core.ifu_mmu_resp_fault,
        u_soc.gen_legacy_core.u_core.lsu_mmu_req_valid,
        u_soc.gen_legacy_core.u_core.lsu_mmu_stall,
        u_soc.gen_legacy_core.u_core.mmu_sfence_busy,
        u_soc.gen_legacy_core.u_core.gen_mmu_sv39.u_mmu_top.u_ptw.state_q,
        u_soc.gen_legacy_core.u_core.gen_mmu_sv39.u_m1_axi_arb.state_q,
        u_soc.gen_legacy_core.u_core.ctrl_stall_flag_o,
        u_soc.u_clint.int_state,
        u_soc.gen_legacy_core.u_core.M0_AXI_ARVALID,
        u_soc.gen_legacy_core.u_core.M0_AXI_ARREADY,
        u_soc.gen_legacy_core.u_core.M0_AXI_RVALID,
        u_soc.gen_legacy_core.u_core.M1_AXI_ARVALID,
        u_soc.gen_legacy_core.u_core.M1_AXI_ARREADY,
        u_soc.gen_legacy_core.u_core.M1_AXI_RVALID,
        u_soc.gen_legacy_core.u_core.M1_AXI_AWVALID,
        u_soc.gen_legacy_core.u_core.M1_AXI_AWREADY
    };
`endif

endmodule
