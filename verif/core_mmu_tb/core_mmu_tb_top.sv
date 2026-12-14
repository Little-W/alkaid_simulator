`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: core_mmu_tb_top
// 功能描述: Wave 2A Core + Sv39 MMU + CLINT 独立仿真验证顶层
//           1. 例化 core_top 与 clint，完整互连特权级/CSR/Sv39 异常信号；
//           2. 将 M1_AXI 按地址译码分流至 CLINT (0x0200_0000..0x0200_FFFF)
//              与外部 64 位 AXI4 RAM 模型；
//           3. 引出 8 路 MMU 性能计数脉冲及调试观测信号。
// ============================================================================
module core_mmu_tb_top #(
    parameter bit ENABLE_SUPERVISOR     = 1'b1,
    parameter bit ENABLE_MMU_SV39       = 1'b1,
    parameter int ENABLE_TLB_COALESCING = `ENABLE_TLB_COALESCING
) (
    input  wire                             clk,
    input  wire                             rst_n,

    // M0 AXI4 只读接口（IFU 取指 -> 外部 64 位 RAM）
    output wire [`BUS_ID_WIDTH-1:0]         M0_AXI_ARID,
    output wire [`INST_ADDR_WIDTH-1:0]      M0_AXI_ARADDR,
    output wire [7:0]                       M0_AXI_ARLEN,
    output wire [2:0]                       M0_AXI_ARSIZE,
    output wire [1:0]                       M0_AXI_ARBURST,
    output wire                             M0_AXI_ARVALID,
    input  wire                             M0_AXI_ARREADY,
    input  wire [`BUS_ID_WIDTH-1:0]         M0_AXI_RID,
    input  wire [`BUS_DATA_WIDTH-1:0]       M0_AXI_RDATA,
    input  wire [1:0]                       M0_AXI_RRESP,
    input  wire                             M0_AXI_RLAST,
    input  wire                             M0_AXI_RVALID,
    output wire                             M0_AXI_RREADY,

    // MEM1 AXI4 读写接口（LSU/PTW 非 CLINT 访问 -> 外部 64 位 RAM）
    output wire [`BUS_ID_WIDTH-1:0]         MEM1_AXI_AWID,
    output wire [`BUS_ADDR_WIDTH-1:0]       MEM1_AXI_AWADDR,
    output wire [7:0]                       MEM1_AXI_AWLEN,
    output wire [2:0]                       MEM1_AXI_AWSIZE,
    output wire [1:0]                       MEM1_AXI_AWBURST,
    output wire                             MEM1_AXI_AWVALID,
    input  wire                             MEM1_AXI_AWREADY,
    output wire [`BUS_DATA_WIDTH-1:0]       MEM1_AXI_WDATA,
    output wire [(`BUS_DATA_WIDTH/8)-1:0]   MEM1_AXI_WSTRB,
    output wire                             MEM1_AXI_WLAST,
    output wire                             MEM1_AXI_WVALID,
    input  wire                             MEM1_AXI_WREADY,
    input  wire [`BUS_ID_WIDTH-1:0]         MEM1_AXI_BID,
    input  wire [1:0]                       MEM1_AXI_BRESP,
    input  wire                             MEM1_AXI_BVALID,
    output wire                             MEM1_AXI_BREADY,
    output wire [`BUS_ID_WIDTH-1:0]         MEM1_AXI_ARID,
    output wire [`BUS_ADDR_WIDTH-1:0]       MEM1_AXI_ARADDR,
    output wire [7:0]                       MEM1_AXI_ARLEN,
    output wire [2:0]                       MEM1_AXI_ARSIZE,
    output wire [1:0]                       MEM1_AXI_ARBURST,
    output wire                             MEM1_AXI_ARVALID,
    input  wire                             MEM1_AXI_ARREADY,
    input  wire [`BUS_ID_WIDTH-1:0]         MEM1_AXI_RID,
    input  wire [`BUS_DATA_WIDTH-1:0]       MEM1_AXI_RDATA,
    input  wire [1:0]                       MEM1_AXI_RRESP,
    input  wire                             MEM1_AXI_RLAST,
    input  wire                             MEM1_AXI_RVALID,
    output wire                             MEM1_AXI_RREADY,

    // MMU 性能计数脉冲输出
    output wire                             perf_itlb_hit_o,
    output wire                             perf_itlb_miss_o,
    output wire                             perf_dtlb_hit_o,
    output wire                             perf_dtlb_miss_o,
    output wire                             perf_stlb_hit_o,
    output wire                             perf_stlb_miss_o,
    output wire                             perf_ptw_req_o,
    output wire                             perf_coalesced_fills_o,

    // 调试观测信号
    output wire [`INST_ADDR_WIDTH-1:0]      dbg_pc_o,
    output wire                             dbg_inst_valid_o,
    output wire [1:0]                       dbg_priv_o,
    output wire [`REG_DATA_WIDTH-1:0]       dbg_satp_o
);

    // Core <-> CLINT 互连信号
    logic [`INST_ADDR_WIDTH-1:0] clint_int_addr;
    logic                        clint_int_jump;
    logic                        clint_int_assert;

    logic [`INST_ADDR_WIDTH-1:0] clint_inst_addr;
    logic [`INST_DATA_WIDTH-1:0] clint_inst_data;
    logic                        clint_inst_valid;
    logic                        clint_inst_len_2;
    logic                        clint_jump_flag;
    logic [`INST_ADDR_WIDTH-1:0] clint_jump_addr;
    logic [`CU_BUS_WIDTH-1:0]    clint_stall_flag;
    logic                        clint_atom_opt_busy;
    logic                        clint_sys_op_ecall;
    logic                        clint_sys_op_ebreak;
    logic                        clint_sys_op_mret;
    logic                        clint_sys_op_sret;
    logic                        clint_illegal_inst;
    logic                        clint_misaligned_load;
    logic                        clint_misaligned_store;
    logic                        clint_misaligned_fetch;
    logic                        clint_exu_stall;
    logic                        clint_csr_irq_hold;

    logic                        clint_we;
    logic [`BUS_ADDR_WIDTH-1:0]  clint_waddr;
    logic [`BUS_ADDR_WIDTH-1:0]  clint_raddr;
    logic [`REG_DATA_WIDTH-1:0]  clint_wdata;
    logic [`REG_DATA_WIDTH-1:0]  clint_rdata;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mtvec;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mepc;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mstatus;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mie;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_stvec;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_sepc;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_medeleg;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mideleg;
    logic [`REG_DATA_WIDTH-1:0]  clint_csr_mip;

    logic                        clint_priv_we;
    logic [1:0]                  clint_priv_next;
    logic [63:0]                 clint_mtime;
    logic                        clint_timer_irq;
    logic                        clint_soft_irq;

    logic [1:0]                  cur_priv;
    logic [`REG_DATA_WIDTH-1:0]  csr_satp;

    logic                        clint_inst_access_fault;
    logic                        clint_load_access_fault;
    logic                        clint_store_access_fault;
    logic                        clint_inst_page_fault;
    logic                        clint_load_page_fault;
    logic                        clint_store_page_fault;
    logic [`REG_DATA_WIDTH-1:0]  clint_fault_addr;

    // Core M1_AXI 内部信号
    logic [`BUS_ID_WIDTH-1:0]       m1_awid;
    logic [`BUS_ADDR_WIDTH-1:0]     m1_awaddr;
    logic [7:0]                     m1_awlen;
    logic [2:0]                     m1_awsize;
    logic [1:0]                     m1_awburst;
    logic                           m1_awlock;
    logic [3:0]                     m1_awcache;
    logic [2:0]                     m1_awprot;
    logic [3:0]                     m1_awqos;
    logic                           m1_awvalid;
    logic                           m1_awready;
    logic [`BUS_DATA_WIDTH-1:0]     m1_wdata;
    logic [(`BUS_DATA_WIDTH/8)-1:0] m1_wstrb;
    logic                           m1_wlast;
    logic                           m1_wvalid;
    logic                           m1_wready;
    logic [`BUS_ID_WIDTH-1:0]       m1_bid;
    logic [1:0]                     m1_bresp;
    logic                           m1_bvalid;
    logic                           m1_bready;

    logic [`BUS_ID_WIDTH-1:0]       m1_arid;
    logic [`BUS_ADDR_WIDTH-1:0]     m1_araddr;
    logic [7:0]                     m1_arlen;
    logic [2:0]                     m1_arsize;
    logic [1:0]                     m1_arburst;
    logic                           m1_arlock;
    logic [3:0]                     m1_arcache;
    logic [2:0]                     m1_arprot;
    logic [3:0]                     m1_arqos;
    logic                           m1_arvalid;
    logic                           m1_arready;
    logic [`BUS_ID_WIDTH-1:0]       m1_rid;
    logic [`BUS_DATA_WIDTH-1:0]     m1_rdata;
    logic [1:0]                     m1_rresp;
    logic                           m1_rlast;
    logic                           m1_rvalid;
    logic                           m1_rready;

    // CLINT AXI 从口信号
    logic                           clint_awvalid, clint_awready;
    logic                           clint_wvalid,  clint_wready;
    logic [`BUS_ID_WIDTH-1:0]       clint_bid;
    logic [1:0]                     clint_bresp;
    logic                           clint_bvalid,  clint_bready;
    logic                           clint_arvalid, clint_arready;
    logic [`BUS_ID_WIDTH-1:0]       clint_rid;
    logic [`BUS_DATA_WIDTH-1:0]     clint_rdata_axi;
    logic [1:0]                     clint_rresp;
    logic                           clint_rlast;
    logic                           clint_rvalid,  clint_rready;

    // ------------------------------------------------------------------------
    // M1_AXI 写通道 1-to-2 简易译码分流（CLINT: 0x0200_0000..0x0200_FFFF）
    // ------------------------------------------------------------------------
    logic wr_active_q;
    logic wr_to_clint_q;
    logic aw_is_clint;
    assign aw_is_clint = (m1_awaddr[`BUS_ADDR_WIDTH-1:16] == {{(`BUS_ADDR_WIDTH-32){1'b0}}, 16'h0200});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_active_q   <= 1'b0;
            wr_to_clint_q <= 1'b0;
        end else begin
            if (!wr_active_q && m1_awvalid && m1_awready) begin
                wr_active_q   <= 1'b1;
                wr_to_clint_q <= aw_is_clint;
            end else if (wr_active_q && m1_bvalid && m1_bready) begin
                wr_active_q   <= 1'b0;
            end
        end
    end

    assign clint_awvalid    = (!wr_active_q) && m1_awvalid && aw_is_clint;
    assign MEM1_AXI_AWVALID = (!wr_active_q) && m1_awvalid && (!aw_is_clint);
    assign m1_awready       = (!wr_active_q) && (aw_is_clint ? clint_awready : MEM1_AXI_AWREADY);

    wire w_sel_clint        = wr_active_q ? wr_to_clint_q : aw_is_clint;
    assign clint_wvalid     = m1_wvalid && w_sel_clint;
    assign MEM1_AXI_WVALID  = m1_wvalid && (!w_sel_clint);
    assign m1_wready        = w_sel_clint ? clint_wready : MEM1_AXI_WREADY;

    assign m1_bid           = wr_to_clint_q ? clint_bid   : MEM1_AXI_BID;
    assign m1_bresp         = wr_to_clint_q ? clint_bresp : MEM1_AXI_BRESP;
    assign m1_bvalid        = wr_active_q && (wr_to_clint_q ? clint_bvalid : MEM1_AXI_BVALID);
    assign clint_bready     = wr_active_q && wr_to_clint_q && m1_bready;
    assign MEM1_AXI_BREADY  = wr_active_q && (!wr_to_clint_q) && m1_bready;

    assign MEM1_AXI_AWID    = m1_awid;
    assign MEM1_AXI_AWADDR  = m1_awaddr;
    assign MEM1_AXI_AWLEN   = m1_awlen;
    assign MEM1_AXI_AWSIZE  = m1_awsize;
    assign MEM1_AXI_AWBURST = m1_awburst;
    assign MEM1_AXI_WDATA   = m1_wdata;
    assign MEM1_AXI_WSTRB   = m1_wstrb;
    assign MEM1_AXI_WLAST   = m1_wlast;

    // ------------------------------------------------------------------------
    // M1_AXI 读通道 1-to-2 简易译码分流（CLINT: 0x0200_0000..0x0200_FFFF）
    // ------------------------------------------------------------------------
    logic rd_active_q;
    logic rd_to_clint_q;
    logic ar_is_clint;
    assign ar_is_clint = (m1_araddr[`BUS_ADDR_WIDTH-1:16] == {{(`BUS_ADDR_WIDTH-32){1'b0}}, 16'h0200});

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_active_q   <= 1'b0;
            rd_to_clint_q <= 1'b0;
        end else begin
            if (!rd_active_q && m1_arvalid && m1_arready) begin
                rd_active_q   <= 1'b1;
                rd_to_clint_q <= ar_is_clint;
            end else if (rd_active_q && m1_rvalid && m1_rready && m1_rlast) begin
                rd_active_q   <= 1'b0;
            end
        end
    end

    assign clint_arvalid    = (!rd_active_q) && m1_arvalid && ar_is_clint;
    assign MEM1_AXI_ARVALID = (!rd_active_q) && m1_arvalid && (!ar_is_clint);
    assign m1_arready       = (!rd_active_q) && (ar_is_clint ? clint_arready : MEM1_AXI_ARREADY);

    assign m1_rid           = rd_to_clint_q ? clint_rid       : MEM1_AXI_RID;
    assign m1_rdata         = rd_to_clint_q ? clint_rdata_axi : MEM1_AXI_RDATA;
    assign m1_rresp         = rd_to_clint_q ? clint_rresp     : MEM1_AXI_RRESP;
    assign m1_rlast         = rd_to_clint_q ? clint_rlast     : MEM1_AXI_RLAST;
    assign m1_rvalid        = rd_active_q && (rd_to_clint_q ? clint_rvalid : MEM1_AXI_RVALID);
    assign clint_rready     = rd_active_q && rd_to_clint_q && m1_rready;
    assign MEM1_AXI_RREADY  = rd_active_q && (!rd_to_clint_q) && m1_rready;

    assign MEM1_AXI_ARID    = m1_arid;
    assign MEM1_AXI_ARADDR  = m1_araddr;
    assign MEM1_AXI_ARLEN   = m1_arlen;
    assign MEM1_AXI_ARSIZE  = m1_arsize;
    assign MEM1_AXI_ARBURST = m1_arburst;

    // ------------------------------------------------------------------------
    // 例化 core_top
    // ------------------------------------------------------------------------
    core_top #(
        .ENABLE_RV64           (1'b1),
        .ENABLE_C              (1'b1),
        .ENABLE_A              (1'b1),
        .ENABLE_SUPERVISOR     (ENABLE_SUPERVISOR),
        .ENABLE_MMU_SV39       (ENABLE_MMU_SV39),
        .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING)
    ) u_core_top (
        .clk                        (clk),
        .rst_n                      (rst_n),
        .boot_sel_i                 (1'b0),

        .clint_int_addr_i           (clint_int_addr),
        .clint_int_jump_i           (clint_int_jump),
        .clint_int_assert_i         (clint_int_assert),

        .clint_inst_addr_o          (clint_inst_addr),
        .clint_inst_data_o          (clint_inst_data),
        .clint_inst_valid_o         (clint_inst_valid),
        .clint_inst_len_2_o         (clint_inst_len_2),
        .clint_jump_flag_o          (clint_jump_flag),
        .clint_jump_addr_o          (clint_jump_addr),
        .clint_stall_flag_o         (clint_stall_flag),
        .clint_atom_opt_busy_o      (clint_atom_opt_busy),
        .clint_sys_op_ecall_o       (clint_sys_op_ecall),
        .clint_sys_op_ebreak_o      (clint_sys_op_ebreak),
        .clint_sys_op_mret_o        (clint_sys_op_mret),
        .clint_illegal_inst_o       (clint_illegal_inst),
        .clint_misaligned_load_o    (clint_misaligned_load),
        .clint_misaligned_store_o   (clint_misaligned_store),
        .clint_misaligned_fetch_o   (clint_misaligned_fetch),
        .clint_exu_stall_o          (clint_exu_stall),
        .clint_csr_irq_hold_o       (clint_csr_irq_hold),

        .clint_we_i                 (clint_we),
        .clint_waddr_i              (clint_waddr),
        .clint_raddr_i              (clint_raddr),
        .clint_data_i               (clint_wdata),
        .clint_data_o               (clint_rdata),
        .clint_csr_mtvec_o          (clint_csr_mtvec),
        .clint_csr_mepc_o           (clint_csr_mepc),
        .clint_csr_mstatus_o        (clint_csr_mstatus),
        .clint_csr_mie_o            (clint_csr_mie),
        .irq_sources                (8'b0),

        .clint_priv_we_i            (clint_priv_we),
        .clint_priv_next_i          (clint_priv_next),
        .mtime_i                    (clint_mtime),
        .meip_i                     (1'b0),
        .mtip_i                     (clint_timer_irq),
        .msip_i                     (clint_soft_irq),
        .seip_i                     (1'b0),
        .clint_sys_op_sret_o        (clint_sys_op_sret),
        .clint_csr_stvec_o          (clint_csr_stvec),
        .clint_csr_sepc_o           (clint_csr_sepc),
        .clint_csr_medeleg_o        (clint_csr_medeleg),
        .clint_csr_mideleg_o        (clint_csr_mideleg),
        .clint_csr_mip_o            (clint_csr_mip),
        .cur_priv_o                 (cur_priv),
        .csr_satp_o                 (csr_satp),
        .csr_mstatus_mprv_o         (),
        .csr_mstatus_mpp_o          (),
        .csr_mstatus_sum_o          (),
        .csr_mstatus_mxr_o          (),
        .sfence_vma_valid_o         (),
        .sfence_vma_vaddr_o         (),
        .sfence_vma_vaddr_valid_o   (),
        .sfence_vma_asid_o          (),
        .sfence_vma_asid_valid_o    (),

        .clint_inst_access_fault_o  (clint_inst_access_fault),
        .clint_load_access_fault_o  (clint_load_access_fault),
        .clint_store_access_fault_o (clint_store_access_fault),
        .clint_inst_page_fault_o    (clint_inst_page_fault),
        .clint_load_page_fault_o    (clint_load_page_fault),
        .clint_store_page_fault_o   (clint_store_page_fault),
        .clint_fault_addr_o         (clint_fault_addr),

        .perf_itlb_hit_o            (perf_itlb_hit_o),
        .perf_itlb_miss_o           (perf_itlb_miss_o),
        .perf_dtlb_hit_o            (perf_dtlb_hit_o),
        .perf_dtlb_miss_o           (perf_dtlb_miss_o),
        .perf_stlb_hit_o            (perf_stlb_hit_o),
        .perf_stlb_miss_o           (perf_stlb_miss_o),
        .perf_ptw_req_o             (perf_ptw_req_o),
        .perf_coalesced_fills_o     (perf_coalesced_fills_o),

        .M0_AXI_ARID                (M0_AXI_ARID),
        .M0_AXI_ARADDR              (M0_AXI_ARADDR),
        .M0_AXI_ARLEN               (M0_AXI_ARLEN),
        .M0_AXI_ARSIZE              (M0_AXI_ARSIZE),
        .M0_AXI_ARBURST             (M0_AXI_ARBURST),
        .M0_AXI_ARLOCK              (),
        .M0_AXI_ARCACHE             (),
        .M0_AXI_ARPROT              (),
        .M0_AXI_ARQOS               (),
        .M0_AXI_ARVALID             (M0_AXI_ARVALID),
        .M0_AXI_ARREADY             (M0_AXI_ARREADY),
        .M0_AXI_RID                 (M0_AXI_RID),
        .M0_AXI_RDATA               (M0_AXI_RDATA),
        .M0_AXI_RRESP               (M0_AXI_RRESP),
        .M0_AXI_RLAST               (M0_AXI_RLAST),
        .M0_AXI_RVALID              (M0_AXI_RVALID),
        .M0_AXI_RREADY              (M0_AXI_RREADY),

        .M1_AXI_AWID                (m1_awid),
        .M1_AXI_AWADDR              (m1_awaddr),
        .M1_AXI_AWLEN               (m1_awlen),
        .M1_AXI_AWSIZE              (m1_awsize),
        .M1_AXI_AWBURST             (m1_awburst),
        .M1_AXI_AWLOCK              (m1_awlock),
        .M1_AXI_AWCACHE             (m1_awcache),
        .M1_AXI_AWPROT              (m1_awprot),
        .M1_AXI_AWQOS               (m1_awqos),
        .M1_AXI_AWVALID             (m1_awvalid),
        .M1_AXI_AWREADY             (m1_awready),
        .M1_AXI_WDATA               (m1_wdata),
        .M1_AXI_WSTRB               (m1_wstrb),
        .M1_AXI_WLAST               (m1_wlast),
        .M1_AXI_WVALID              (m1_wvalid),
        .M1_AXI_WREADY              (m1_wready),
        .M1_AXI_BID                 (m1_bid),
        .M1_AXI_BRESP               (m1_bresp),
        .M1_AXI_BVALID              (m1_bvalid),
        .M1_AXI_BREADY              (m1_bready),
        .M1_AXI_ARID                (m1_arid),
        .M1_AXI_ARADDR              (m1_araddr),
        .M1_AXI_ARLEN               (m1_arlen),
        .M1_AXI_ARSIZE              (m1_arsize),
        .M1_AXI_ARBURST             (m1_arburst),
        .M1_AXI_ARLOCK              (m1_arlock),
        .M1_AXI_ARCACHE             (m1_arcache),
        .M1_AXI_ARPROT              (m1_arprot),
        .M1_AXI_ARQOS               (m1_arqos),
        .M1_AXI_ARVALID             (m1_arvalid),
        .M1_AXI_ARREADY             (m1_arready),
        .M1_AXI_RID                 (m1_rid),
        .M1_AXI_RDATA               (m1_rdata),
        .M1_AXI_RRESP               (m1_rresp),
        .M1_AXI_RLAST               (m1_rlast),
        .M1_AXI_RVALID              (m1_rvalid),
        .M1_AXI_RREADY              (m1_rready),
        .itcm_req_o                 (),
        .itcm_addr_o                (),
        .itcm_gnt_i                 (1'b0),
        .itcm_rdata_i               ('0),
        .itcm_rvalid_i              (1'b0),
        .dtcm_re_o                  (),
        .dtcm_raddr_o               (),
        .dtcm_rdata_i               ('0),
        .dtcm_rvalid_i              (1'b0),
        .dtcm_we_o                  (),
        .dtcm_wstrb_o               (),
        .dtcm_waddr_o               (),
        .dtcm_wdata_o               (),
        .dtcm_gnt_i                 (1'b0),
        .dbg_halt_req_i             (1'b0),
        .dbg_resume_req_i           (1'b0),
        .dbg_resethaltreq_i         (1'b0),
        .dbg_halted_o               (),
        .dbg_resume_ack_o           (),
        .dbg_gpr_we_i               (1'b0),
        .dbg_gpr_addr_i             (5'd0),
        .dbg_gpr_wdata_i            ('0),
        .dbg_gpr_rdata_o            (),
        .dbg_csr_we_i               (1'b0),
        .dbg_csr_addr_i             (12'd0),
        .dbg_csr_wdata_i            ('0),
        .dbg_csr_rdata_o            (),
        .dbg_progbuf_run_i          (1'b0),
        .dbg_progbuf_done_o         (),
        .dbg_progbuf0_i             (32'd0),
        .dbg_progbuf1_i             (32'd0),
        .dbg_progbuf2_i             (32'd0),
        .dbg_progbuf3_i             (32'd0)
    );

    // ------------------------------------------------------------------------
    // 例化 clint
    // ------------------------------------------------------------------------
    clint #(
        .PIPELINE_STAGES   (`PIPELINE_STAGES),
        .ENABLE_SUPERVISOR (ENABLE_SUPERVISOR)
    ) u_clint (
        .clk                  (clk),
        .rst_n                (rst_n),

        .inst_addr_i          (clint_inst_addr),
        .inst_data_i          ({{(`REG_DATA_WIDTH-`INST_DATA_WIDTH){1'b0}}, clint_inst_data}),
        .inst_valid_i         (clint_inst_valid),
        .inst_len_2_i         (clint_inst_len_2),

        .jump_flag_i          (clint_jump_flag),
        .jump_addr_i          (clint_jump_addr),
        .atom_opt_busy_i      (clint_atom_opt_busy),

        .sys_op_ecall_i       (clint_sys_op_ecall),
        .sys_op_ebreak_i      (clint_sys_op_ebreak),
        .sys_op_mret_i        (clint_sys_op_mret),
        .illegal_inst_i       (clint_illegal_inst),
        .misaligned_load_i    (clint_misaligned_load),
        .misaligned_store_i   (clint_misaligned_store),
        .misaligned_fetch_i   (clint_misaligned_fetch),

        .ext_int_req_i        (1'b0),
        .stall_flag_i         (clint_stall_flag),

        .data_i               (clint_rdata),
        .csr_mtvec            (clint_csr_mtvec),
        .csr_mepc             (clint_csr_mepc),
        .csr_mstatus          (clint_csr_mstatus),
        .csr_mie              (clint_csr_mie),
        .exu_stall_i          (clint_exu_stall),
        .csr_irq_hold_i       (clint_csr_irq_hold),

        .cur_priv_i           (cur_priv),
        .sys_op_sret_i        (clint_sys_op_sret),
        .inst_access_fault_i  (clint_inst_access_fault),
        .load_access_fault_i  (clint_load_access_fault),
        .store_access_fault_i (clint_store_access_fault),
        .inst_page_fault_i    (clint_inst_page_fault),
        .load_page_fault_i    (clint_load_page_fault),
        .store_page_fault_i   (clint_store_page_fault),
        .fault_addr_i         (clint_fault_addr),
        .csr_stvec            (clint_csr_stvec),
        .csr_sepc             (clint_csr_sepc),
        .csr_medeleg          (clint_csr_medeleg),
        .csr_mideleg          (clint_csr_mideleg),
        .csr_mip              (clint_csr_mip),

        .we_o                 (clint_we),
        .waddr_o              (clint_waddr),
        .raddr_o              (clint_raddr),
        .data_o               (clint_wdata),
        .priv_we_o            (clint_priv_we),
        .priv_next_o          (clint_priv_next),
        .mtime_o              (clint_mtime),
        .timer_irq_o          (clint_timer_irq),
        .soft_irq_o           (clint_soft_irq),

        .int_addr_o           (clint_int_addr),
        .int_jump_o           (clint_int_jump),
        .int_assert_o         (clint_int_assert),

        .S_AXI_ACLK           (clk),
        .S_AXI_ARESETN        (rst_n),
        .S_AXI_AWID           (m1_awid),
        .S_AXI_AWADDR         (m1_awaddr[15:0]),
        .S_AXI_AWLEN          (m1_awlen),
        .S_AXI_AWSIZE         (m1_awsize),
        .S_AXI_AWBURST        (m1_awburst),
        .S_AXI_AWLOCK         (m1_awlock),
        .S_AXI_AWCACHE        (m1_awcache),
        .S_AXI_AWPROT         (m1_awprot),
        .S_AXI_AWQOS          (m1_awqos),
        .S_AXI_AWVALID        (clint_awvalid),
        .S_AXI_AWREADY        (clint_awready),
        .S_AXI_WDATA          (m1_wdata),
        .S_AXI_WSTRB          (m1_wstrb),
        .S_AXI_WLAST          (m1_wlast),
        .S_AXI_WVALID         (clint_wvalid),
        .S_AXI_WREADY         (clint_wready),
        .S_AXI_BID            (clint_bid),
        .S_AXI_BRESP          (clint_bresp),
        .S_AXI_BVALID         (clint_bvalid),
        .S_AXI_BREADY         (clint_bready),
        .S_AXI_ARID           (m1_arid),
        .S_AXI_ARADDR         (m1_araddr[15:0]),
        .S_AXI_ARLEN          (m1_arlen),
        .S_AXI_ARSIZE         (m1_arsize),
        .S_AXI_ARBURST        (m1_arburst),
        .S_AXI_ARLOCK         (m1_arlock),
        .S_AXI_ARCACHE        (m1_arcache),
        .S_AXI_ARPROT         (m1_arprot),
        .S_AXI_ARQOS          (m1_arqos),
        .S_AXI_ARVALID        (clint_arvalid),
        .S_AXI_ARREADY        (clint_arready),
        .S_AXI_RID            (clint_rid),
        .S_AXI_RDATA          (clint_rdata_axi),
        .S_AXI_RRESP          (clint_rresp),
        .S_AXI_RLAST          (clint_rlast),
        .S_AXI_RVALID         (clint_rvalid),
        .S_AXI_RREADY         (clint_rready)
    );

    assign dbg_pc_o         = clint_inst_addr;
    assign dbg_inst_valid_o = clint_inst_valid;
    assign dbg_priv_o       = cur_priv;
    assign dbg_satp_o       = csr_satp;

endmodule
