`timescale 1 ns / 1 ps
`default_nettype none

// AMBA CHI (Issue E/F subset) Dual-Core HN-F Coherency Hub.
//
// Connects two CHI RN-F ports (Hart 0 and Hart 1) to a single downstream
// native AXI4-Full master interface (u_axi_interconnect M1_AXI).
//
// Features implemented:
//   * Standard 6-channel CHI links (TXREQ, TXRSP, TXDAT, RXRSP, RXDAT, RXSNP)
//     with credit-based flow control and zero combinational CHI paths.
//   * Write-Back MESI support: ReadShared (UC/SC), ReadUnique, MakeUnique,
//     WriteBackFull (posted CompDBIDResp + stale-WB race filter), SnpShared,
//     SnpUnique, SnpMakeInvalid, and SnpRespData dirty-data forwarding + WB.
//   * Precise 4-Way Line-Level Snoop Filter (256 sets x 4 ways per RN,
//     matching chi_wb_dcache geometry) with 16 reset-free synchronous tag RAMs,
//     sticky per-set overflow fallback for silent clean evictions, and a
//     2-stage registered update pipeline keeping LUT6 depth <= 12 (RV32 & RV64).
//   * Per-hart 8-byte granule Exclusive Monitor (LR/SC) & global AMO exclusion.
module chi_hnf_coherency_hub #(
    parameter int p_id_w      = 2,
    parameter int p_addr_w    = 32,
    parameter int p_data_w    = 32,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_hnf_id = chi_pkg::p_node_hnf,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_rn0_id = chi_pkg::p_node_rn0,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_rn1_id = chi_pkg::p_node_rn1,
    parameter bit p_chi_enable_snoop_filter = 1'b1
) (
    input  wire  clk,
    input  wire  rst_n,

    // -------------------------------------------------------------------------
    // RN0 CHI Interface (Hart 0)
    // -------------------------------------------------------------------------
    input  wire                                     i_rn0_txreq_flitpend,
    input  wire                                     i_rn0_txreq_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txreq_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txreq_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txreq_txnid,
    input  wire  [chi_pkg::p_chi_req_op_w-1:0]      i_rn0_txreq_opcode,
    input  wire  [p_addr_w-1:0]                     i_rn0_txreq_addr,
    input  wire  [chi_pkg::p_chi_size_w-1:0]        i_rn0_txreq_size,
    input  wire                                     i_rn0_txreq_excl,
    input  wire  [chi_pkg::p_chi_order_w-1:0]       i_rn0_txreq_order,
    input  wire                                     i_rn0_txreq_snpattr,
    input  wire  [chi_pkg::p_chi_memattr_w-1:0]     i_rn0_txreq_memattr,
    input  wire                                     i_rn0_txreq_expcompack,
    output wire                                     o_rn0_txreq_lcrdv,

    input  wire                                     i_rn0_txrsp_flitpend,
    input  wire                                     i_rn0_txrsp_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txrsp_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txrsp_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txrsp_txnid,
    input  wire  [chi_pkg::p_chi_rsp_op_w-1:0]      i_rn0_txrsp_opcode,
    input  wire  [chi_pkg::p_chi_resp_w-1:0]        i_rn0_txrsp_resp,
    input  wire  [chi_pkg::p_chi_resperr_w-1:0]     i_rn0_txrsp_resperr,
    output wire                                     o_rn0_txrsp_lcrdv,

    input  wire                                     i_rn0_txdat_flitpend,
    input  wire                                     i_rn0_txdat_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txdat_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txdat_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txdat_txnid,
    input  wire  [chi_pkg::p_chi_dat_op_w-1:0]      i_rn0_txdat_opcode,
    input  wire  [p_data_w-1:0]                     i_rn0_txdat_data,
    input  wire  [(p_data_w/8)-1:0]                 i_rn0_txdat_be,
    input  wire  [chi_pkg::p_chi_dataid_w-1:0]      i_rn0_txdat_dataid,
    input  wire  [chi_pkg::p_chi_resp_w-1:0]        i_rn0_txdat_resp,
    input  wire  [chi_pkg::p_chi_resperr_w-1:0]     i_rn0_txdat_resperr,
    output wire                                     o_rn0_txdat_lcrdv,

    output wire                                     o_rn0_rxrsp_flitpend,
    output wire                                     o_rn0_rxrsp_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxrsp_srcid,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxrsp_tgtid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxrsp_txnid,
    output wire  [chi_pkg::p_chi_rsp_op_w-1:0]      o_rn0_rxrsp_opcode,
    output wire  [chi_pkg::p_chi_resp_w-1:0]        o_rn0_rxrsp_resp,
    output wire  [chi_pkg::p_chi_resperr_w-1:0]     o_rn0_rxrsp_resperr,
    output wire  [chi_pkg::p_chi_dbid_w-1:0]        o_rn0_rxrsp_dbid,
    input  wire                                     i_rn0_rxrsp_lcrdv,

    output wire                                     o_rn0_rxdat_flitpend,
    output wire                                     o_rn0_rxdat_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxdat_srcid,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxdat_tgtid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxdat_txnid,
    output wire  [chi_pkg::p_chi_dat_op_w-1:0]      o_rn0_rxdat_opcode,
    output wire  [p_data_w-1:0]                     o_rn0_rxdat_data,
    output wire  [(p_data_w/8)-1:0]                 o_rn0_rxdat_be,
    output wire  [chi_pkg::p_chi_dataid_w-1:0]      o_rn0_rxdat_dataid,
    output wire  [chi_pkg::p_chi_resp_w-1:0]        o_rn0_rxdat_resp,
    output wire  [chi_pkg::p_chi_resperr_w-1:0]     o_rn0_rxdat_resperr,
    input  wire                                     i_rn0_rxdat_lcrdv,

    output wire                                     o_rn0_rxsnp_flitpend,
    output wire                                     o_rn0_rxsnp_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxsnp_srcid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxsnp_txnid,
    output wire  [chi_pkg::p_chi_snp_op_w-1:0]      o_rn0_rxsnp_opcode,
    output wire  [p_addr_w-1:0]                     o_rn0_rxsnp_addr,
    output wire                                     o_rn0_rxsnp_rettosrc,
    input  wire                                     i_rn0_rxsnp_lcrdv,

    // -------------------------------------------------------------------------
    // RN1 CHI Interface (Hart 1)
    // -------------------------------------------------------------------------
    input  wire                                     i_rn1_txreq_flitpend,
    input  wire                                     i_rn1_txreq_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txreq_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txreq_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txreq_txnid,
    input  wire  [chi_pkg::p_chi_req_op_w-1:0]      i_rn1_txreq_opcode,
    input  wire  [p_addr_w-1:0]                     i_rn1_txreq_addr,
    input  wire  [chi_pkg::p_chi_size_w-1:0]        i_rn1_txreq_size,
    input  wire                                     i_rn1_txreq_excl,
    input  wire  [chi_pkg::p_chi_order_w-1:0]       i_rn1_txreq_order,
    input  wire                                     i_rn1_txreq_snpattr,
    input  wire  [chi_pkg::p_chi_memattr_w-1:0]     i_rn1_txreq_memattr,
    input  wire                                     i_rn1_txreq_expcompack,
    output wire                                     o_rn1_txreq_lcrdv,

    input  wire                                     i_rn1_txrsp_flitpend,
    input  wire                                     i_rn1_txrsp_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txrsp_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txrsp_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txrsp_txnid,
    input  wire  [chi_pkg::p_chi_rsp_op_w-1:0]      i_rn1_txrsp_opcode,
    input  wire  [chi_pkg::p_chi_resp_w-1:0]        i_rn1_txrsp_resp,
    input  wire  [chi_pkg::p_chi_resperr_w-1:0]     i_rn1_txrsp_resperr,
    output wire                                     o_rn1_txrsp_lcrdv,

    input  wire                                     i_rn1_txdat_flitpend,
    input  wire                                     i_rn1_txdat_flitv,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txdat_srcid,
    input  wire  [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txdat_tgtid,
    input  wire  [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txdat_txnid,
    input  wire  [chi_pkg::p_chi_dat_op_w-1:0]      i_rn1_txdat_opcode,
    input  wire  [p_data_w-1:0]                     i_rn1_txdat_data,
    input  wire  [(p_data_w/8)-1:0]                 i_rn1_txdat_be,
    input  wire  [chi_pkg::p_chi_dataid_w-1:0]      i_rn1_txdat_dataid,
    input  wire  [chi_pkg::p_chi_resp_w-1:0]        i_rn1_txdat_resp,
    input  wire  [chi_pkg::p_chi_resperr_w-1:0]     i_rn1_txdat_resperr,
    output wire                                     o_rn1_txdat_lcrdv,

    output wire                                     o_rn1_rxrsp_flitpend,
    output wire                                     o_rn1_rxrsp_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxrsp_srcid,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxrsp_tgtid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxrsp_txnid,
    output wire  [chi_pkg::p_chi_rsp_op_w-1:0]      o_rn1_rxrsp_opcode,
    output wire  [chi_pkg::p_chi_resp_w-1:0]        o_rn1_rxrsp_resp,
    output wire  [chi_pkg::p_chi_resperr_w-1:0]     o_rn1_rxrsp_resperr,
    output wire  [chi_pkg::p_chi_dbid_w-1:0]        o_rn1_rxrsp_dbid,
    input  wire                                     i_rn1_rxrsp_lcrdv,

    output wire                                     o_rn1_rxdat_flitpend,
    output wire                                     o_rn1_rxdat_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxdat_srcid,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxdat_tgtid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxdat_txnid,
    output wire  [chi_pkg::p_chi_dat_op_w-1:0]      o_rn1_rxdat_opcode,
    output wire  [p_data_w-1:0]                     o_rn1_rxdat_data,
    output wire  [(p_data_w/8)-1:0]                 o_rn1_rxdat_be,
    output wire  [chi_pkg::p_chi_dataid_w-1:0]      o_rn1_rxdat_dataid,
    output wire  [chi_pkg::p_chi_resp_w-1:0]        o_rn1_rxdat_resp,
    output wire  [chi_pkg::p_chi_resperr_w-1:0]     o_rn1_rxdat_resperr,
    input  wire                                     i_rn1_rxdat_lcrdv,

    output wire                                     o_rn1_rxsnp_flitpend,
    output wire                                     o_rn1_rxsnp_flitv,
    output wire  [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxsnp_srcid,
    output wire  [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxsnp_txnid,
    output wire  [chi_pkg::p_chi_snp_op_w-1:0]      o_rn1_rxsnp_opcode,
    output wire  [p_addr_w-1:0]                     o_rn1_rxsnp_addr,
    output wire                                     o_rn1_rxsnp_rettosrc,
    input  wire                                     i_rn1_rxsnp_lcrdv,

    // -------------------------------------------------------------------------
    // Downstream native AXI4-Full Master Interface (to u_axi_interconnect)
    // -------------------------------------------------------------------------
    output wire  [p_id_w-1:0]           o_m_axi_awid,
    output wire  [p_addr_w-1:0]         o_m_axi_awaddr,
    output wire  [7:0]                  o_m_axi_awlen,
    output wire  [2:0]                  o_m_axi_awsize,
    output wire  [1:0]                  o_m_axi_awburst,
    output wire                         o_m_axi_awlock,
    output wire  [3:0]                  o_m_axi_awcache,
    output wire  [2:0]                  o_m_axi_awprot,
    output wire  [3:0]                  o_m_axi_awqos,
    output wire                         o_m_axi_awvalid,
    input  wire                         i_m_axi_awready,

    output wire  [p_data_w-1:0]         o_m_axi_wdata,
    output wire  [(p_data_w/8)-1:0]     o_m_axi_wstrb,
    output wire                         o_m_axi_wlast,
    output wire                         o_m_axi_wvalid,
    input  wire                         i_m_axi_wready,

    input  wire  [p_id_w-1:0]           i_m_axi_bid,
    input  wire  [1:0]                  i_m_axi_bresp,
    input  wire                         i_m_axi_bvalid,
    output wire                         o_m_axi_bready,

    output wire  [p_id_w-1:0]           o_m_axi_arid,
    output wire  [p_addr_w-1:0]         o_m_axi_araddr,
    output wire  [7:0]                  o_m_axi_arlen,
    output wire  [2:0]                  o_m_axi_arsize,
    output wire  [1:0]                  o_m_axi_arburst,
    output wire                         o_m_axi_arlock,
    output wire  [3:0]                  o_m_axi_arcache,
    output wire  [2:0]                  o_m_axi_arprot,
    output wire  [3:0]                  o_m_axi_arqos,
    output wire                         o_m_axi_arvalid,
    input  wire                         i_m_axi_arready,

    input  wire  [p_id_w-1:0]           i_m_axi_rid,
    input  wire  [p_data_w-1:0]         i_m_axi_rdata,
    input  wire  [1:0]                  i_m_axi_rresp,
    input  wire                         i_m_axi_rlast,
    input  wire                         i_m_axi_rvalid,
    output wire                         o_m_axi_rready
);

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam int p_strb_w       = p_data_w / 8;
    localparam int p_word_off_w   = $clog2(p_strb_w);
    localparam logic [2:0] p_bus_size = (p_data_w == 64) ? 3'd3 : 3'd2;
    localparam int p_slot_cnt     = 4;
    localparam int p_fifo_depth   = 4;

    // Precise 4-Way Line-Level Snoop Filter geometry (256 sets x 4 ways per RN)
    localparam int p_sf_sets      = 256;
    localparam int p_sf_idx_w     = 8;
    localparam int p_sf_tag_w     = p_addr_w - p_word_off_w - p_sf_idx_w;
    logic [p_data_w-1:0] o_m_axi_wdata_r;
    logic o_m_axi_wlast_r;
    logic [(p_data_w/8)-1:0] o_m_axi_wstrb_r;
    logic o_m_axi_wvalid_r;
    assign o_m_axi_wdata = o_m_axi_wdata_r;
    assign o_m_axi_wlast = o_m_axi_wlast_r;
    assign o_m_axi_wstrb = o_m_axi_wstrb_r;
    assign o_m_axi_wvalid = o_m_axi_wvalid_r;


    // -------------------------------------------------------------------------
    // Intentionally unused CHI metadata inputs
    // -------------------------------------------------------------------------
    logic unused_signals;
    assign unused_signals = (&{1'b0,
        i_rn0_txreq_flitpend, i_rn0_txreq_srcid, i_rn0_txreq_tgtid, i_rn0_txreq_expcompack,
        i_rn0_txrsp_flitpend, i_rn0_txrsp_srcid, i_rn0_txrsp_tgtid, i_rn0_txrsp_txnid,
        i_rn0_txrsp_opcode, i_rn0_txrsp_resperr,
        i_rn0_txdat_flitpend, i_rn0_txdat_srcid, i_rn0_txdat_tgtid, i_rn0_txdat_txnid,
        i_rn0_txdat_dataid, i_rn0_txdat_resp, i_rn0_txdat_resperr,
        i_rn1_txreq_flitpend, i_rn1_txreq_srcid, i_rn1_txreq_tgtid, i_rn1_txreq_expcompack,
        i_rn1_txrsp_flitpend, i_rn1_txrsp_srcid, i_rn1_txrsp_tgtid, i_rn1_txrsp_txnid,
        i_rn1_txrsp_opcode, i_rn1_txrsp_resperr,
        i_rn1_txdat_flitpend, i_rn1_txdat_srcid, i_rn1_txdat_tgtid, i_rn1_txdat_txnid,
        i_rn1_txdat_dataid, i_rn1_txdat_resp, i_rn1_txdat_resperr,
        i_m_axi_bid
    });

    // -------------------------------------------------------------------------
    // Credit counters & LCRDV outputs (all registered)
    // -------------------------------------------------------------------------
    logic [2:0] rn_rxrsp_cred_q [0:1];
    logic [2:0] rn_rxdat_cred_q [0:1];
    logic [2:0] rn_rxsnp_cred_q [0:1];

    logic [2:0] rn_txreq_init_q [0:1];
    logic [2:0] rn_txrsp_init_q [0:1];
    logic [2:0] rn_txdat_init_q [0:1];

    logic [1:0] rn_txreq_lcrdv_q;
    logic [1:0] rn_txrsp_lcrdv_q;
    logic [1:0] rn_txdat_lcrdv_q;

    assign o_rn0_txreq_lcrdv = rn_txreq_lcrdv_q[0];
    assign o_rn1_txreq_lcrdv = rn_txreq_lcrdv_q[1];
    assign o_rn0_txrsp_lcrdv = rn_txrsp_lcrdv_q[0];
    assign o_rn1_txrsp_lcrdv = rn_txrsp_lcrdv_q[1];
    assign o_rn0_txdat_lcrdv = rn_txdat_lcrdv_q[0];
    assign o_rn1_txdat_lcrdv = rn_txdat_lcrdv_q[1];

    // -------------------------------------------------------------------------
    // Per-RN TXREQ input FIFO (depth 4, pre-decoded on enqueue)
    // -------------------------------------------------------------------------
    logic [p_fifo_depth-1:0]            req_valid_q    [0:1];
    logic [chi_pkg::p_chi_txn_id_w-1:0] req_txnid_q    [0:1][0:p_fifo_depth-1];
    logic [p_addr_w-1:0]                req_addr_q     [0:1][0:p_fifo_depth-1];
    logic [1:0]                         req_axi_len_q  [0:1][0:p_fifo_depth-1];
    logic [2:0]                         req_axi_size_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_write_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_wb_q    [0:1][0:p_fifo_depth-1];
    logic                               req_is_mkuniq_q[0:1][0:p_fifo_depth-1];
    logic                               req_is_rduniq_q[0:1][0:p_fifo_depth-1];
    logic                               req_is_lr_q    [0:1][0:p_fifo_depth-1];
    logic                               req_is_sc_q    [0:1][0:p_fifo_depth-1];
    logic                               req_is_amord_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_amowr_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_burst_q [0:1][0:p_fifo_depth-1];
    logic                               req_snpattr_q  [0:1][0:p_fifo_depth-1];
    logic                               req_cacheable_q[0:1][0:p_fifo_depth-1];
    logic [1:0]                         req_wr_ptr_q   [0:1];
    logic [1:0]                         req_rd_ptr_q   [0:1];

    // Per-RN TXDAT input FIFO (write data only; SnpRespData is handled directly)
    logic [p_fifo_depth-1:0]            dat_valid_q    [0:1];
    logic [p_data_w-1:0]                dat_data_q     [0:1][0:p_fifo_depth-1];
    logic [p_strb_w-1:0]                dat_be_q       [0:1][0:p_fifo_depth-1];
    logic [1:0]                         dat_wr_ptr_q   [0:1];
    logic [1:0]                         dat_rd_ptr_q   [0:1];

    // -------------------------------------------------------------------------
    // Pre-decode incoming TXREQ / TXDAT / TXRSP
    // -------------------------------------------------------------------------
    logic [1:0]                         in_req_flitv;
    logic [chi_pkg::p_chi_txn_id_w-1:0] in_req_txnid   [0:1];
    logic [chi_pkg::p_chi_req_op_w-1:0] in_req_opcode  [0:1];
    logic [p_addr_w-1:0]                in_req_addr    [0:1];
    logic [2:0]                         in_req_size    [0:1];
    logic [1:0]                         in_req_excl;
    logic [1:0]                         in_req_order   [0:1];
    logic [1:0]                         in_req_snpattr;
    logic [3:0]                         in_req_memattr [0:1];

    logic [1:0]                         in_dat_flitv;
    logic [chi_pkg::p_chi_dat_op_w-1:0] in_dat_opcode  [0:1];
    logic [p_data_w-1:0]                in_dat_data    [0:1];
    logic [p_strb_w-1:0]                in_dat_be      [0:1];

    logic [1:0]                         in_rsp_flitv;
    logic [chi_pkg::p_chi_resp_w-1:0]   in_rsp_resp    [0:1];
    logic [1:0]                         in_rxrsp_lcrdv;
    logic [1:0]                         in_rxdat_lcrdv;
    logic [1:0]                         in_rxsnp_lcrdv;

    assign in_req_flitv      = {i_rn1_txreq_flitv, i_rn0_txreq_flitv};
    assign in_req_txnid[0]   = i_rn0_txreq_txnid;
    assign in_req_txnid[1]   = i_rn1_txreq_txnid;
    assign in_req_opcode[0]  = i_rn0_txreq_opcode;
    assign in_req_opcode[1]  = i_rn1_txreq_opcode;
    assign in_req_addr[0]    = i_rn0_txreq_addr;
    assign in_req_addr[1]    = i_rn1_txreq_addr;
    assign in_req_size[0]    = i_rn0_txreq_size;
    assign in_req_size[1]    = i_rn1_txreq_size;
    assign in_req_excl       = {i_rn1_txreq_excl, i_rn0_txreq_excl};
    assign in_req_order[0]   = i_rn0_txreq_order;
    assign in_req_order[1]   = i_rn1_txreq_order;
    assign in_req_snpattr    = {i_rn1_txreq_snpattr, i_rn0_txreq_snpattr};
    assign in_req_memattr[0] = i_rn0_txreq_memattr;
    assign in_req_memattr[1] = i_rn1_txreq_memattr;

    assign in_dat_flitv      = {i_rn1_txdat_flitv, i_rn0_txdat_flitv};
    assign in_dat_opcode[0]  = i_rn0_txdat_opcode;
    assign in_dat_opcode[1]  = i_rn1_txdat_opcode;
    assign in_dat_data[0]    = i_rn0_txdat_data;
    assign in_dat_data[1]    = i_rn1_txdat_data;
    assign in_dat_be[0]      = i_rn0_txdat_be;
    assign in_dat_be[1]      = i_rn1_txdat_be;

    assign in_rsp_flitv      = {i_rn1_txrsp_flitv, i_rn0_txrsp_flitv};
    assign in_rsp_resp[0]    = i_rn0_txrsp_resp;
    assign in_rsp_resp[1]    = i_rn1_txrsp_resp;
    assign in_rxrsp_lcrdv    = {i_rn1_rxrsp_lcrdv, i_rn0_rxrsp_lcrdv};
    assign in_rxdat_lcrdv    = {i_rn1_rxdat_lcrdv, i_rn0_rxdat_lcrdv};
    assign in_rxsnp_lcrdv    = {i_rn1_rxsnp_lcrdv, i_rn0_rxsnp_lcrdv};

    logic [1:0] in_dat_is_snp;
    logic [1:0] in_dat_is_wr;
    assign in_dat_is_snp[0] = in_dat_flitv[0] && (in_dat_opcode[0] == chi_pkg::p_dat_snp_resp_data);
    assign in_dat_is_snp[1] = in_dat_flitv[1] && (in_dat_opcode[1] == chi_pkg::p_dat_snp_resp_data);
    assign in_dat_is_wr[0]  = in_dat_flitv[0] && !in_dat_is_snp[0];
    assign in_dat_is_wr[1]  = in_dat_flitv[1] && !in_dat_is_snp[1];

    logic [1:0] dec_is_write;
    logic [1:0] dec_is_wb;
    logic [1:0] dec_is_mkuniq;
    logic [1:0] dec_is_rduniq;
    logic [1:0] dec_is_lr;
    logic [1:0] dec_is_sc;
    logic [1:0] dec_is_amord;
    logic [1:0] dec_is_amowr;
    logic [1:0] dec_is_burst;
    logic [1:0] dec_axi_len  [0:1];
    logic [2:0] dec_axi_size [0:1];

    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            dec_is_wb[rn]     = (in_req_opcode[rn] == chi_pkg::p_req_write_back_full);
            dec_is_mkuniq[rn] = (in_req_opcode[rn] == chi_pkg::p_req_make_unique);
            dec_is_rduniq[rn] = (in_req_opcode[rn] == chi_pkg::p_req_read_unique);
            dec_is_write[rn]  = (in_req_opcode[rn] == chi_pkg::p_req_write_unique_ptl)  ||
                                (in_req_opcode[rn] == chi_pkg::p_req_write_unique_full) ||
                                (in_req_opcode[rn] == chi_pkg::p_req_write_no_snp_ptl)  ||
                                (in_req_opcode[rn] == chi_pkg::p_req_write_no_snp_full) ||
                                dec_is_wb[rn] || dec_is_mkuniq[rn];
            dec_is_lr[rn]     = (in_req_opcode[rn] == chi_pkg::p_req_read_shared) && in_req_excl[rn];
            dec_is_sc[rn]     = dec_is_write[rn] && in_req_excl[rn];
            dec_is_amord[rn]  = dec_is_rduniq[rn] &&
                                (in_req_order[rn] == chi_pkg::p_order_endpoint_order);
            dec_is_amowr[rn]  = dec_is_write[rn] &&
                                (in_req_order[rn] == chi_pkg::p_order_endpoint_order);
            dec_is_burst[rn]  = (in_req_size[rn] > p_bus_size);

            if (in_req_size[rn] <= p_bus_size) begin
                dec_axi_len[rn]  = 2'd0;
                dec_axi_size[rn] = in_req_size[rn];
            end else if (in_req_size[rn] == (p_bus_size + 3'd1)) begin
                dec_axi_len[rn]  = 2'd1;
                dec_axi_size[rn] = p_bus_size;
            end else begin
                dec_axi_len[rn]  = 2'd3;
                dec_axi_size[rn] = p_bus_size;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Exclusive Monitor (8-byte granule) & Global AMO Exclusion
    // -------------------------------------------------------------------------
    logic [1:0]          resv_valid_q;
    logic [p_addr_w-1:3] resv_granule_q [0:1];
    logic                resv_clr_peer_q;

    logic                amo_active_q;
    logic                amo_owner_q;
    logic [p_addr_w-1:3] amo_granule_q;

    // Stale WriteBackFull race filter: records the last line whose dirty data
    // was already extracted from RN[k] via SnpRespData.
    logic [1:0]                         last_snp_dirty_valid_q;
    logic [p_addr_w-1:p_word_off_w]     last_snp_dirty_addr_q [0:1];

    // -------------------------------------------------------------------------
    // Precise 4-Way Line-Level Snoop Filter (256 sets x 4 ways per RN)
    // 16 reset-free synchronous tag RAMs -> Yosys infers $mem_v2 cleanly.
    // 2-stage update pipeline (sf_s1_valid_q -> sf_upd_pending_q) for <= 11 LUT6.
    // -------------------------------------------------------------------------
    logic [p_sf_tag_w-1:0] sf0_tag_peer_w0 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_peer_w1 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_peer_w2 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_peer_w3 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_peer_w0 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_peer_w1 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_peer_w2 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_peer_w3 [0:p_sf_sets-1];

    logic [p_sf_tag_w-1:0] sf0_tag_self_w0 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_self_w1 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_self_w2 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf0_tag_self_w3 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_self_w0 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_self_w1 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_self_w2 [0:p_sf_sets-1];
    logic [p_sf_tag_w-1:0] sf1_tag_self_w3 [0:p_sf_sets-1];

    // Per-RN valid bitmaps & sticky per-set overflow fallback
    logic [p_sf_sets-1:0]  sf_val_w0_q [0:1];
    logic [p_sf_sets-1:0]  sf_val_w1_q [0:1];
    logic [p_sf_sets-1:0]  sf_val_w2_q [0:1];
    logic [p_sf_sets-1:0]  sf_val_w3_q [0:1];
    logic [p_sf_sets-1:0]  sf_ovf_q    [0:1];

    // Registered peer-lookup read outputs (RN[0] reads SF[1], RN[1] reads SF[0])
    logic [p_sf_tag_w-1:0] sf_peer_rd_tag_w0_q [0:1];
    logic [p_sf_tag_w-1:0] sf_peer_rd_tag_w1_q [0:1];
    logic [p_sf_tag_w-1:0] sf_peer_rd_tag_w2_q [0:1];
    logic [p_sf_tag_w-1:0] sf_peer_rd_tag_w3_q [0:1];
    logic [1:0]            sf_peer_rd_val_w0_q;
    logic [1:0]            sf_peer_rd_val_w1_q;
    logic [1:0]            sf_peer_rd_val_w2_q;
    logic [1:0]            sf_peer_rd_val_w3_q;
    logic [1:0]            sf_peer_rd_ovf_q;

    // Registered self-update read outputs (2-stage RMW pipeline per RN)
    logic [p_sf_tag_w-1:0] sf_self_rd_tag_w0_q [0:1];
    logic [p_sf_tag_w-1:0] sf_self_rd_tag_w1_q [0:1];
    logic [p_sf_tag_w-1:0] sf_self_rd_tag_w2_q [0:1];
    logic [p_sf_tag_w-1:0] sf_self_rd_tag_w3_q [0:1];
    logic [1:0]            sf_self_rd_val_w0_q;
    logic [1:0]            sf_self_rd_val_w1_q;
    logic [1:0]            sf_self_rd_val_w2_q;
    logic [1:0]            sf_self_rd_val_w3_q;

    logic [1:0]            sf_s1_valid_q;
    logic [1:0]            sf_s1_is_clr_q;
    logic [p_sf_idx_w-1:0] sf_s1_idx_q [0:1];
    logic [p_sf_tag_w-1:0] sf_s1_tag_q [0:1];
    logic [1:0]            sf_upd_pending_q;
    logic [1:0]            sf_upd_is_clr_q;
    logic [p_sf_idx_w-1:0] sf_upd_idx_q [0:1];
    logic [p_sf_tag_w-1:0] sf_upd_tag_q [0:1];
    logic [1:0]            sf_refresh_q;

    // -------------------------------------------------------------------------
    // Read slot table (4 outstanding downstream AXI AR transactions)
    // -------------------------------------------------------------------------
    logic [p_slot_cnt-1:0]              rslot_valid_q;
    logic [p_slot_cnt-1:0]              rslot_owner_q;
    logic [p_slot_cnt-1:0]              rslot_uc_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] rslot_txnid_q [0:p_slot_cnt-1];
    logic [1:0]                         rslot_beat_q  [0:p_slot_cnt-1];
    logic                               r_last_grant_q;

    logic       rslot_free_valid;
    logic [1:0] rslot_free_idx;

    always_comb begin
        rslot_free_valid = 1'b0;
        rslot_free_idx   = 2'd0;
        if (!rslot_valid_q[0]) begin
            rslot_free_valid = 1'b1;
            rslot_free_idx   = 2'd0;
        end else if (!rslot_valid_q[1]) begin
            rslot_free_valid = 1'b1;
            rslot_free_idx   = 2'd1;
        end else if (!rslot_valid_q[2]) begin
            rslot_free_valid = 1'b1;
            rslot_free_idx   = 2'd2;
        end else if (!rslot_valid_q[3]) begin
            rslot_free_valid = 1'b1;
            rslot_free_idx   = 2'd3;
        end
    end

    logic [1:0] rn_has_active_rslot;
    always_comb begin
        rn_has_active_rslot = 2'b00;
        for (int s = 0; s < p_slot_cnt; s++) begin
            if (rslot_valid_q[s]) begin
                rn_has_active_rslot[rslot_owner_q[s]] = 1'b1;
            end
        end
    end

    // Registered downstream M_AXI_AR output stage
    logic                m_ar_valid_q;
    logic [p_id_w-1:0]   m_ar_id_q;
    logic [p_addr_w-1:0] m_ar_addr_q;
    logic [1:0]          m_ar_len_q;
    logic [2:0]          m_ar_size_q;
    logic [3:0]          m_ar_cache_q;

    assign o_m_axi_arid    = m_ar_id_q;
    assign o_m_axi_araddr  = m_ar_addr_q;
    assign o_m_axi_arlen   = {6'd0, m_ar_len_q};
    assign o_m_axi_arsize  = m_ar_size_q;
    assign o_m_axi_arburst = 2'b01;
    assign o_m_axi_arlock  = 1'b0;
    assign o_m_axi_arcache = m_ar_cache_q;
    assign o_m_axi_arprot  = 3'b000;
    assign o_m_axi_arqos   = 4'b0000;
    assign o_m_axi_arvalid = m_ar_valid_q;

    // -------------------------------------------------------------------------
    // Write / Coherent-Read Snoop FSM (1 serialized coherent op at a time)
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        HW_IDLE          = 3'd0,
        HW_ACTIVE        = 3'd1,
        HW_DROP_DAT      = 3'd2,
        HW_WB_CHECK      = 3'd3,
        HW_RD_SNP_WAIT   = 3'd4,
        HW_RD_AR_ISSUE   = 3'd5,
        HW_RD_WB_AND_RET = 3'd6,
        HW_MKUNIQ_WAIT   = 3'd7
    } hw_state_t;

    hw_state_t                          hw_state_q;
    logic                               w_last_grant_q;
    logic                               w_owner_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] w_txnid_q;
    logic [p_addr_w-1:3]                w_granule_q;
    logic                               w_is_burst_q;
    logic [1:0]                         w_beats_rem_q;
    logic                               w_exok_q;
    logic                               w_is_amo_q;
    logic                               w_is_wb_q;
    logic                               w_is_rduniq_q;
    logic                               w_aw_pending_q;
    logic                               w_w_pending_q;
    logic                               w_b_pending_q;
    logic                               w_snp_pending_q;
    logic                               w_bresp_err_q;
    logic                               w_rd_ret_pending_q;
    logic                               w_rd_ret_uc_q;
    logic [p_data_w-1:0]                w_snp_dirty_data_q;
    logic                               w_snp_dirty_valid_q;

    // Registered downstream M_AXI_AW output stage
    logic [p_addr_w-1:0] m_aw_addr_q;
    logic [1:0]          m_aw_len_q;
    logic [2:0]          m_aw_size_q;
    logic [3:0]          m_aw_cache_q;

    assign o_m_axi_awid    = '0;
    assign o_m_axi_awaddr  = m_aw_addr_q;
    assign o_m_axi_awlen   = {6'd0, m_aw_len_q};
    assign o_m_axi_awsize  = m_aw_size_q;
    assign o_m_axi_awburst = 2'b01;
    assign o_m_axi_awlock  = 1'b0;
    assign o_m_axi_awcache = m_aw_cache_q;
    assign o_m_axi_awprot  = 3'b000;
    assign o_m_axi_awqos   = 4'b0000;
    assign o_m_axi_awvalid = ((hw_state_q == HW_ACTIVE) || (hw_state_q == HW_RD_WB_AND_RET)) &&
                             w_aw_pending_q;

    // Downstream M_AXI_W: either from TXDAT FIFO (write/WB) or dirty snoop buffer
    logic                w_dat_head_valid;
    logic [p_data_w-1:0] w_dat_head_data;
    logic [p_strb_w-1:0] w_dat_head_be;

    assign w_dat_head_valid = w_owner_q ? dat_valid_q[1][dat_rd_ptr_q[1]]
                                        : dat_valid_q[0][dat_rd_ptr_q[0]];
    assign w_dat_head_data  = w_owner_q ? dat_data_q[1][dat_rd_ptr_q[1]]
                                        : dat_data_q[0][dat_rd_ptr_q[0]];
    assign w_dat_head_be    = w_owner_q ? dat_be_q[1][dat_rd_ptr_q[1]]
                                        : dat_be_q[0][dat_rd_ptr_q[0]];

    logic [p_data_w-1:0] w_merged_data;
    always_comb begin
        for (int b = 0; b < p_strb_w; b++) begin
            w_merged_data[b*8 +: 8] = w_dat_head_be[b] ? w_dat_head_data[b*8 +: 8]
                                                       : w_snp_dirty_data_q[b*8 +: 8];
        end
    end

    logic m_w_active_use_dirty;
    assign m_w_active_use_dirty = (hw_state_q == HW_ACTIVE) && !w_is_wb_q && w_snp_dirty_valid_q;

    always_comb begin
        if (hw_state_q == HW_RD_WB_AND_RET) begin
            o_m_axi_wdata_r  = w_snp_dirty_data_q;
            o_m_axi_wstrb_r  = {p_strb_w{1'b1}};
            o_m_axi_wlast_r  = 1'b1;
            o_m_axi_wvalid_r = w_w_pending_q;
        end else if (m_w_active_use_dirty) begin
            o_m_axi_wdata_r  = w_merged_data;
            o_m_axi_wstrb_r  = {p_strb_w{1'b1}};
            o_m_axi_wlast_r  = (w_beats_rem_q == 2'd0);
            o_m_axi_wvalid_r = w_w_pending_q && !w_snp_pending_q && w_dat_head_valid;
        end else begin
            o_m_axi_wdata_r  = w_dat_head_data;
            o_m_axi_wstrb_r  = w_dat_head_be;
            o_m_axi_wlast_r  = (w_beats_rem_q == 2'd0);
            o_m_axi_wvalid_r = (hw_state_q == HW_ACTIVE) && w_w_pending_q &&
                             (!w_snp_pending_q || w_is_wb_q) && w_dat_head_valid;
        end
    end

    assign o_m_axi_bready = ((hw_state_q == HW_ACTIVE) || (hw_state_q == HW_RD_WB_AND_RET)) &&
                            w_b_pending_q;

    // -------------------------------------------------------------------------
    // Registered CHI Output Flops (RXRSP, RXDAT, RXSNP for RN0 and RN1)
    // -------------------------------------------------------------------------
    logic [1:0]                         out_rxrsp_flitv_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] out_rxrsp_txnid_q   [0:1];
    logic [chi_pkg::p_chi_rsp_op_w-1:0] out_rxrsp_opcode_q  [0:1];
    logic [chi_pkg::p_chi_resperr_w-1:0]out_rxrsp_resperr_q [0:1];
    logic [chi_pkg::p_chi_dbid_w-1:0]   out_rxrsp_dbid_q    [0:1];

    logic [1:0]                         out_rxdat_flitv_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] out_rxdat_txnid_q   [0:1];
    logic [p_data_w-1:0]                out_rxdat_data_q    [0:1];
    logic [chi_pkg::p_chi_dataid_w-1:0] out_rxdat_dataid_q  [0:1];
    logic [chi_pkg::p_chi_resp_w-1:0]   out_rxdat_resp_q    [0:1];
    logic [chi_pkg::p_chi_resperr_w-1:0]out_rxdat_resperr_q [0:1];

    logic [1:0]                         out_rxsnp_flitv_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] out_rxsnp_txnid_q   [0:1];
    logic [chi_pkg::p_chi_snp_op_w-1:0] out_rxsnp_opcode_q  [0:1];
    logic [p_addr_w-1:0]                out_rxsnp_addr_q    [0:1];

    assign o_rn0_rxrsp_flitpend = out_rxrsp_flitv_q[0];
    assign o_rn0_rxrsp_flitv    = out_rxrsp_flitv_q[0];
    assign o_rn0_rxrsp_srcid    = p_hnf_id;
    assign o_rn0_rxrsp_tgtid    = p_rn0_id;
    assign o_rn0_rxrsp_txnid    = out_rxrsp_txnid_q[0];
    assign o_rn0_rxrsp_opcode   = out_rxrsp_opcode_q[0];
    assign o_rn0_rxrsp_resp     = chi_pkg::p_resp_i;
    assign o_rn0_rxrsp_resperr  = out_rxrsp_resperr_q[0];
    assign o_rn0_rxrsp_dbid     = out_rxrsp_dbid_q[0];

    assign o_rn1_rxrsp_flitpend = out_rxrsp_flitv_q[1];
    assign o_rn1_rxrsp_flitv    = out_rxrsp_flitv_q[1];
    assign o_rn1_rxrsp_srcid    = p_hnf_id;
    assign o_rn1_rxrsp_tgtid    = p_rn1_id;
    assign o_rn1_rxrsp_txnid    = out_rxrsp_txnid_q[1];
    assign o_rn1_rxrsp_opcode   = out_rxrsp_opcode_q[1];
    assign o_rn1_rxrsp_resp     = chi_pkg::p_resp_i;
    assign o_rn1_rxrsp_resperr  = out_rxrsp_resperr_q[1];
    assign o_rn1_rxrsp_dbid     = out_rxrsp_dbid_q[1];

    assign o_rn0_rxdat_flitpend = out_rxdat_flitv_q[0];
    assign o_rn0_rxdat_flitv    = out_rxdat_flitv_q[0];
    assign o_rn0_rxdat_srcid    = p_hnf_id;
    assign o_rn0_rxdat_tgtid    = p_rn0_id;
    assign o_rn0_rxdat_txnid    = out_rxdat_txnid_q[0];
    assign o_rn0_rxdat_opcode   = chi_pkg::p_dat_comp_data;
    assign o_rn0_rxdat_data     = out_rxdat_data_q[0];
    assign o_rn0_rxdat_be       = {p_strb_w{1'b1}};
    assign o_rn0_rxdat_dataid   = out_rxdat_dataid_q[0];
    assign o_rn0_rxdat_resp     = out_rxdat_resp_q[0];
    assign o_rn0_rxdat_resperr  = out_rxdat_resperr_q[0];

    assign o_rn1_rxdat_flitpend = out_rxdat_flitv_q[1];
    assign o_rn1_rxdat_flitv    = out_rxdat_flitv_q[1];
    assign o_rn1_rxdat_srcid    = p_hnf_id;
    assign o_rn1_rxdat_tgtid    = p_rn1_id;
    assign o_rn1_rxdat_txnid    = out_rxdat_txnid_q[1];
    assign o_rn1_rxdat_opcode   = chi_pkg::p_dat_comp_data;
    assign o_rn1_rxdat_data     = out_rxdat_data_q[1];
    assign o_rn1_rxdat_be       = {p_strb_w{1'b1}};
    assign o_rn1_rxdat_dataid   = out_rxdat_dataid_q[1];
    assign o_rn1_rxdat_resp     = out_rxdat_resp_q[1];
    assign o_rn1_rxdat_resperr  = out_rxdat_resperr_q[1];

    assign o_rn0_rxsnp_flitpend = out_rxsnp_flitv_q[0];
    assign o_rn0_rxsnp_flitv    = out_rxsnp_flitv_q[0];
    assign o_rn0_rxsnp_srcid    = p_hnf_id;
    assign o_rn0_rxsnp_txnid    = out_rxsnp_txnid_q[0];
    assign o_rn0_rxsnp_opcode   = out_rxsnp_opcode_q[0];
    assign o_rn0_rxsnp_addr     = out_rxsnp_addr_q[0];
    assign o_rn0_rxsnp_rettosrc = 1'b0;

    assign o_rn1_rxsnp_flitpend = out_rxsnp_flitv_q[1];
    assign o_rn1_rxsnp_flitv    = out_rxsnp_flitv_q[1];
    assign o_rn1_rxsnp_srcid    = p_hnf_id;
    assign o_rn1_rxsnp_txnid    = out_rxsnp_txnid_q[1];
    assign o_rn1_rxsnp_opcode   = out_rxsnp_opcode_q[1];
    assign o_rn1_rxsnp_addr     = out_rxsnp_addr_q[1];
    assign o_rn1_rxsnp_rettosrc = 1'b0;

    // -------------------------------------------------------------------------
    // Head-of-FIFO extraction & flat hazard / arbitration logic
    // -------------------------------------------------------------------------
    logic [1:0]                         h_valid;
    logic [chi_pkg::p_chi_txn_id_w-1:0] h_txnid     [0:1];
    logic [p_addr_w-1:0]                h_addr      [0:1];
    logic [1:0]                         h_axi_len   [0:1];
    logic [2:0]                         h_axi_size  [0:1];
    logic [1:0]                         h_is_write;
    logic [1:0]                         h_is_wb;
    logic [1:0]                         h_is_mkuniq;
    logic [1:0]                         h_is_rduniq;
    logic [1:0]                         h_is_lr;
    logic [1:0]                         h_is_sc;
    logic [1:0]                         h_is_amord;
    logic [1:0]                         h_is_amowr;
    logic [1:0]                         h_is_burst;
    logic [1:0]                         h_snpattr;
    logic [1:0]                         h_cacheable;

    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            h_valid[rn]     = req_valid_q[rn][req_rd_ptr_q[rn]];
            h_txnid[rn]     = req_txnid_q[rn][req_rd_ptr_q[rn]];
            h_addr[rn]      = req_addr_q[rn][req_rd_ptr_q[rn]];
            h_axi_len[rn]   = req_axi_len_q[rn][req_rd_ptr_q[rn]];
            h_axi_size[rn]  = req_axi_size_q[rn][req_rd_ptr_q[rn]];
            h_is_write[rn]  = req_is_write_q[rn][req_rd_ptr_q[rn]];
            h_is_wb[rn]     = req_is_wb_q[rn][req_rd_ptr_q[rn]];
            h_is_mkuniq[rn] = req_is_mkuniq_q[rn][req_rd_ptr_q[rn]];
            h_is_rduniq[rn] = req_is_rduniq_q[rn][req_rd_ptr_q[rn]];
            h_is_lr[rn]     = req_is_lr_q[rn][req_rd_ptr_q[rn]];
            h_is_sc[rn]     = req_is_sc_q[rn][req_rd_ptr_q[rn]];
            h_is_amord[rn]  = req_is_amord_q[rn][req_rd_ptr_q[rn]];
            h_is_amowr[rn]  = req_is_amowr_q[rn][req_rd_ptr_q[rn]];
            h_is_burst[rn]  = req_is_burst_q[rn][req_rd_ptr_q[rn]];
            h_snpattr[rn]   = req_snpattr_q[rn][req_rd_ptr_q[rn]];
            h_cacheable[rn] = req_cacheable_q[rn][req_rd_ptr_q[rn]];
        end
    end

    // Precise 4-way Snoop Filter peer hit check (from registered peer RAM reads)
    logic [1:0] sf_peer_hit;
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic [p_sf_tag_w-1:0] h_tag;
            h_tag = h_addr[rn][p_addr_w-1 : p_word_off_w + p_sf_idx_w];
            if (!p_chi_enable_snoop_filter) begin
                sf_peer_hit[rn] = 1'b1;
            end else begin
                sf_peer_hit[rn] = sf_peer_rd_ovf_q[rn] ||
                                  (sf_peer_rd_val_w0_q[rn] && (sf_peer_rd_tag_w0_q[rn] == h_tag)) ||
                                  (sf_peer_rd_val_w1_q[rn] && (sf_peer_rd_tag_w1_q[rn] == h_tag)) ||
                                  (sf_peer_rd_val_w2_q[rn] && (sf_peer_rd_tag_w2_q[rn] == h_tag)) ||
                                  (sf_peer_rd_val_w3_q[rn] && (sf_peer_rd_tag_w3_q[rn] == h_tag));
            end
        end
    end

    logic [1:0] rd_need_snoop;
    logic [1:0] wr_need_snoop;
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            rd_need_snoop[rn] = h_snpattr[rn] && h_cacheable[rn] && sf_peer_hit[rn];
            wr_need_snoop[rn] = h_snpattr[rn] && !h_is_wb[rn] &&
                                (!p_chi_enable_snoop_filter || (h_cacheable[rn] && sf_peer_hit[rn]));
        end
    end

    logic [1:0] resv_match;
    logic [1:0] amo_granule_match;
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            resv_match[rn]        = resv_valid_q[rn] &&
                                    (resv_granule_q[rn] == h_addr[rn][p_addr_w-1:3]);
            amo_granule_match[rn] = (h_addr[rn][p_addr_w-1:3] == amo_granule_q);
        end
    end

    logic       w_busy;
    logic [1:0] rd_eligible;
    logic [1:0] rd_fast_eligible;
    logic [1:0] rd_snp_eligible;
    logic       rd_grant_valid;
    logic       rd_grant_rn;
    logic       rd_snp_grant_valid;
    logic       rd_snp_grant_rn;

    logic [1:0] wb_eligible;
    logic [1:0] wr_eligible;
    logic       wr_grant_valid;
    logic       wr_grant_rn;

    assign w_busy = (hw_state_q != HW_IDLE);

    // Peer snoop response detection
    logic snp_peer;
    logic snp_peer_rsp_nodata;
    logic snp_peer_rsp_data;
    logic snp_peer_done;
    assign snp_peer            = ~w_owner_q;
    assign snp_peer_rsp_nodata = in_rsp_flitv[snp_peer];
    assign snp_peer_rsp_data   = in_dat_is_snp[snp_peer];
    assign snp_peer_done       = snp_peer_rsp_nodata || snp_peer_rsp_data;

    // Flat equality-only hazard check
    logic [1:0] rd_w_hazard;
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic same_granule_active;
            logic same_line_active;
            logic same_granule_peer_wr;
            logic peer_wr_valid;
            logic peer;

            peer = ~rn[0];
            same_granule_active  = (h_addr[rn][18:3] == w_granule_q[18:3]);
            same_line_active     = (h_addr[rn][18:6] == w_granule_q[18:6]);
            peer_wr_valid        = h_valid[peer] && h_is_write[peer];
            same_granule_peer_wr = (h_addr[rn][18:3] == h_addr[peer][18:3]);

            rd_w_hazard[rn] =
                (w_busy && ((h_is_burst[rn] || w_is_burst_q) ? same_line_active
                                                             : same_granule_active)) ||
                (peer_wr_valid && same_granule_peer_wr);

            rd_eligible[rn] =
                h_valid[rn] && !h_is_write[rn] &&
                !sf_s1_valid_q[rn] && !sf_s1_valid_q[peer] &&
                !sf_upd_pending_q[peer] && !sf_refresh_q[rn] &&
                (!amo_active_q || (amo_owner_q == rn[0])) &&
                !rd_w_hazard[rn] &&
                (!h_is_lr[rn] || (!w_busy && !peer_wr_valid)) &&
                (!h_is_amord[rn] || (!amo_active_q && !w_busy && !peer_wr_valid));

            rd_fast_eligible[rn] = rd_eligible[rn] && !rd_need_snoop[rn];
            rd_snp_eligible[rn]  = rd_eligible[rn] && rd_need_snoop[rn] &&
                                   !rn_has_active_rslot[rn] &&
                                   (rn_rxsnp_cred_q[peer] != 3'd0);
        end
    end

    // Fast-path 0-snoop read arbitration
    always_comb begin
        rd_grant_valid = 1'b0;
        rd_grant_rn    = 1'b0;
        if ((hw_state_q != HW_RD_AR_ISSUE) &&
            !((hw_state_q == HW_RD_SNP_WAIT) && snp_peer_rsp_nodata) &&
            !m_ar_valid_q && rslot_free_valid) begin
            case (rd_fast_eligible)
                2'b01: begin
                    rd_grant_valid = 1'b1;
                    rd_grant_rn    = 1'b0;
                end
                2'b10: begin
                    rd_grant_valid = 1'b1;
                    rd_grant_rn    = 1'b1;
                end
                2'b11: begin
                    rd_grant_valid = 1'b1;
                    rd_grant_rn    = ~r_last_grant_q;
                end
                default: begin
                    rd_grant_valid = 1'b0;
                end
            endcase
        end
    end

    // Write / WriteBackFull / MakeUnique arbitration
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic amo_ok;
            logic cred_ok;
            logic peer;

            peer = ~rn[0];
            wb_eligible[rn] = h_valid[rn] && h_is_wb[rn] &&
                              !sf_s1_valid_q[rn] &&
                              (rn_rxrsp_cred_q[rn] != 3'd0);

            if (h_is_amowr[rn]) begin
                amo_ok = amo_active_q && (amo_owner_q == rn[0]) &&
                         amo_granule_match[rn];
            end else begin
                amo_ok = !amo_active_q || (amo_owner_q == rn[0]);
            end

            cred_ok = (rn_rxrsp_cred_q[rn] != 3'd0) &&
                      (rn_rxsnp_cred_q[peer] != 3'd0);

            wr_eligible[rn] = h_valid[rn] && h_is_write[rn] && !h_is_wb[rn] &&
                              !sf_s1_valid_q[rn] && !sf_s1_valid_q[peer] &&
                              !sf_upd_pending_q[peer] && !sf_refresh_q[rn] &&
                              amo_ok && cred_ok;
        end
    end

    always_comb begin
        wr_grant_valid = 1'b0;
        wr_grant_rn    = 1'b0;
        if (hw_state_q == HW_IDLE) begin
            if (wb_eligible != 2'b00) begin
                case (wb_eligible)
                    2'b01: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = 1'b0;
                    end
                    2'b10: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = 1'b1;
                    end
                    default: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = ~w_last_grant_q;
                    end
                endcase
            end else begin
                case (wr_eligible)
                    2'b01: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = 1'b0;
                    end
                    2'b10: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = 1'b1;
                    end
                    2'b11: begin
                        wr_grant_valid = 1'b1;
                        wr_grant_rn    = ~w_last_grant_q;
                    end
                    default: begin
                        wr_grant_valid = 1'b0;
                    end
                endcase
            end
        end
    end

    // Snoop-requiring read arbitration
    always_comb begin
        rd_snp_grant_valid = 1'b0;
        rd_snp_grant_rn    = 1'b0;
        if ((hw_state_q == HW_IDLE) && !wr_grant_valid) begin
            case (rd_snp_eligible)
                2'b01: begin
                    rd_snp_grant_valid = 1'b1;
                    rd_snp_grant_rn    = 1'b0;
                end
                2'b10: begin
                    rd_snp_grant_valid = 1'b1;
                    rd_snp_grant_rn    = 1'b1;
                end
                2'b11: begin
                    rd_snp_grant_valid = 1'b1;
                    rd_snp_grant_rn    = ~r_last_grant_q;
                end
                default: begin
                    rd_snp_grant_valid = 1'b0;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Downstream AXI R -> CHI RXDAT handshaking
    // -------------------------------------------------------------------------
    logic       m_r_slot_valid;
    logic [1:0] m_r_slot_idx;
    logic       m_r_owner;
    logic       m_r_can_accept;
    logic       m_r_fire;
    logic       rd_ret_fire;

    assign m_r_slot_idx   = i_m_axi_rid[1:0];
    assign m_r_slot_valid = rslot_valid_q[m_r_slot_idx];
    assign m_r_owner      = rslot_owner_q[m_r_slot_idx];

    // Dirty snoop read return has priority on RXDAT for w_owner_q
    assign rd_ret_fire    = (hw_state_q == HW_RD_WB_AND_RET) && w_rd_ret_pending_q &&
                            (rn_rxdat_cred_q[w_owner_q] != 3'd0);
    assign m_r_can_accept = m_r_slot_valid && (rn_rxdat_cred_q[m_r_owner] != 3'd0) &&
                            !(rd_ret_fire && (m_r_owner == w_owner_q));
    assign o_m_axi_rready = m_r_can_accept;
    assign m_r_fire       = i_m_axi_rvalid && o_m_axi_rready;

    logic m_ar_fire;
    logic m_aw_fire;
    logic m_w_fire;
    logic m_b_fire;

    assign m_ar_fire = o_m_axi_arvalid && i_m_axi_arready;
    assign m_aw_fire = o_m_axi_awvalid && i_m_axi_awready;
    assign m_w_fire  = o_m_axi_wvalid_r  && i_m_axi_wready;
    assign m_b_fire  = i_m_axi_bvalid  && o_m_axi_bready;

    // -------------------------------------------------------------------------
    // Precise 4-Way Snoop Filter RMW helpers (decoupled from pop_req for timing)
    // -------------------------------------------------------------------------
    logic [1:0]            pop_req;
    assign pop_req[0] = (rd_grant_valid && !rd_grant_rn) ||
                        (wr_grant_valid && !wr_grant_rn) ||
                        (rd_snp_grant_valid && !rd_snp_grant_rn);
    assign pop_req[1] = (rd_grant_valid &&  rd_grant_rn) ||
                        (wr_grant_valid &&  wr_grant_rn) ||
                        (rd_snp_grant_valid &&  rd_snp_grant_rn);

    // SF update triggers (insert on cacheable ReadShared/ReadUnique/MakeUnique;
    // clear on WriteBackFull, SnpUnique/SnpMakeInvalid, or SnpResp(I))
    logic [1:0]            sf_trig_en;
    logic [1:0]            sf_trig_is_clr;
    logic [p_sf_idx_w-1:0] sf_trig_idx [0:1];
    logic [p_sf_tag_w-1:0] sf_trig_tag [0:1];

    always_comb begin
        for (int k = 0; k < 2; k++) begin
            sf_trig_en[k]     = 1'b0;
            sf_trig_is_clr[k] = 1'b0;
            sf_trig_idx[k]    = h_addr[k][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
            sf_trig_tag[k]    = h_addr[k][p_addr_w - 1 : p_word_off_w + p_sf_idx_w];

            if (p_chi_enable_snoop_filter) begin
                // Self insert on cacheable read or MakeUnique grant
                if ((rd_grant_valid && (rd_grant_rn == k[0]) && h_cacheable[k]) ||
                    (rd_snp_grant_valid && (rd_snp_grant_rn == k[0]) && h_cacheable[k]) ||
                    (wr_grant_valid && (wr_grant_rn == k[0]) && h_is_mkuniq[k])) begin
                    sf_trig_en[k]     = 1'b1;
                    sf_trig_is_clr[k] = 1'b0;
                    sf_trig_idx[k]    = h_addr[k][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
                    sf_trig_tag[k]    = h_addr[k][p_addr_w - 1 : p_word_off_w + p_sf_idx_w];
                end else if (wr_grant_valid && (wr_grant_rn == k[0]) && h_is_wb[k]) begin
                    // Self clear on WriteBackFull
                    sf_trig_en[k]     = 1'b1;
                    sf_trig_is_clr[k] = 1'b1;
                    sf_trig_idx[k]    = h_addr[k][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
                    sf_trig_tag[k]    = h_addr[k][p_addr_w - 1 : p_word_off_w + p_sf_idx_w];
                end else if (wr_grant_valid && (wr_grant_rn == ~k[0]) && wr_need_snoop[~k[0]] &&
                             !(h_is_sc[~k[0]] && !resv_match[~k[0]])) begin
                    // Peer invalidated by SnpMakeInvalid / SnpUnique on write
                    sf_trig_en[k]     = 1'b1;
                    sf_trig_is_clr[k] = 1'b1;
                    sf_trig_idx[k]    = h_addr[~k[0]][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
                    sf_trig_tag[k]    = h_addr[~k[0]][p_addr_w - 1 : p_word_off_w + p_sf_idx_w];
                end else if (rd_snp_grant_valid && (rd_snp_grant_rn == ~k[0]) && h_is_rduniq[~k[0]]) begin
                    // Peer invalidated by SnpUnique on ReadUnique
                    sf_trig_en[k]     = 1'b1;
                    sf_trig_is_clr[k] = 1'b1;
                    sf_trig_idx[k]    = h_addr[~k[0]][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
                    sf_trig_tag[k]    = h_addr[~k[0]][p_addr_w - 1 : p_word_off_w + p_sf_idx_w];
                end else if ((hw_state_q == HW_RD_SNP_WAIT) && (snp_peer == k[0]) &&
                             snp_peer_rsp_nodata && (in_rsp_resp[k] == chi_pkg::p_resp_i)) begin
                    // Peer confirmed line not present (SnpResp(I))
                    sf_trig_en[k]     = 1'b1;
                    sf_trig_is_clr[k] = 1'b1;
                    sf_trig_idx[k]    = m_aw_addr_q[p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
                    sf_trig_tag[k]    = m_aw_addr_q[p_addr_w - 1 : p_word_off_w + p_sf_idx_w];
                end
            end
        end
    end

    // Stage-2 SF RMW way selection (from registered sf_self_rd_*_q & sf_upd_*_q)
    logic [3:0] sf_wr_way_oh  [0:1];
    logic [3:0] sf_clr_way_oh [0:1];
    logic [1:0] sf_set_ovf;

    always_comb begin
        for (int k = 0; k < 2; k++) begin
            logic [3:0] match_oh;
            logic       hit_any;

            sf_wr_way_oh[k]  = 4'b0000;
            sf_clr_way_oh[k] = 4'b0000;
            sf_set_ovf[k]    = 1'b0;

            match_oh[0] = sf_self_rd_val_w0_q[k] && (sf_self_rd_tag_w0_q[k] == sf_upd_tag_q[k]);
            match_oh[1] = sf_self_rd_val_w1_q[k] && (sf_self_rd_tag_w1_q[k] == sf_upd_tag_q[k]);
            match_oh[2] = sf_self_rd_val_w2_q[k] && (sf_self_rd_tag_w2_q[k] == sf_upd_tag_q[k]);
            match_oh[3] = sf_self_rd_val_w3_q[k] && (sf_self_rd_tag_w3_q[k] == sf_upd_tag_q[k]);
            hit_any     = |match_oh;

            if (sf_upd_pending_q[k]) begin
                if (sf_upd_is_clr_q[k]) begin
                    sf_clr_way_oh[k] = match_oh;
                end else if (!hit_any) begin
                    if (!sf_self_rd_val_w0_q[k])      sf_wr_way_oh[k] = 4'b0001;
                    else if (!sf_self_rd_val_w1_q[k]) sf_wr_way_oh[k] = 4'b0010;
                    else if (!sf_self_rd_val_w2_q[k]) sf_wr_way_oh[k] = 4'b0100;
                    else if (!sf_self_rd_val_w3_q[k]) sf_wr_way_oh[k] = 4'b1000;
                    else                              sf_set_ovf[k]   = 1'b1;
                end
            end
        end
    end

    // Peer-lookup next index (decoupled from pop_req to keep LUT6 <= 11:
    // always pre-reads head of FIFO; on pop or SF update, sf_refresh_q re-reads!)
    logic [p_sf_idx_w-1:0] sf_peer_nxt_idx [0:1];
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            if (!req_valid_q[rn][req_rd_ptr_q[rn]] && in_req_flitv[rn]) begin
                sf_peer_nxt_idx[rn] = in_req_addr[rn][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
            end else begin
                sf_peer_nxt_idx[rn] = req_addr_q[rn][req_rd_ptr_q[rn]][p_word_off_w + p_sf_idx_w - 1 : p_word_off_w];
            end
        end
    end

    // -------------------------------------------------------------------------
    // Synchronous Snoop Filter tag RAMs (reset-free -> Yosys $mem_v2)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        // Peer lookup reads: RN0 reads SF1, RN1 reads SF0
        sf_peer_rd_tag_w0_q[0] <= sf1_tag_peer_w0[sf_peer_nxt_idx[0]];
        sf_peer_rd_tag_w1_q[0] <= sf1_tag_peer_w1[sf_peer_nxt_idx[0]];
        sf_peer_rd_tag_w2_q[0] <= sf1_tag_peer_w2[sf_peer_nxt_idx[0]];
        sf_peer_rd_tag_w3_q[0] <= sf1_tag_peer_w3[sf_peer_nxt_idx[0]];

        sf_peer_rd_tag_w0_q[1] <= sf0_tag_peer_w0[sf_peer_nxt_idx[1]];
        sf_peer_rd_tag_w1_q[1] <= sf0_tag_peer_w1[sf_peer_nxt_idx[1]];
        sf_peer_rd_tag_w2_q[1] <= sf0_tag_peer_w2[sf_peer_nxt_idx[1]];
        sf_peer_rd_tag_w3_q[1] <= sf0_tag_peer_w3[sf_peer_nxt_idx[1]];

        // Stage-1 -> Stage-2 self-update reads (from registered sf_s1_idx_q)
        sf_self_rd_tag_w0_q[0] <= sf0_tag_self_w0[sf_s1_idx_q[0]];
        sf_self_rd_tag_w1_q[0] <= sf0_tag_self_w1[sf_s1_idx_q[0]];
        sf_self_rd_tag_w2_q[0] <= sf0_tag_self_w2[sf_s1_idx_q[0]];
        sf_self_rd_tag_w3_q[0] <= sf0_tag_self_w3[sf_s1_idx_q[0]];

        sf_self_rd_tag_w0_q[1] <= sf1_tag_self_w0[sf_s1_idx_q[1]];
        sf_self_rd_tag_w1_q[1] <= sf1_tag_self_w1[sf_s1_idx_q[1]];
        sf_self_rd_tag_w2_q[1] <= sf1_tag_self_w2[sf_s1_idx_q[1]];
        sf_self_rd_tag_w3_q[1] <= sf1_tag_self_w3[sf_s1_idx_q[1]];

        // Stage-2 synchronized writes to both peer-read and self-read tag RAMs
        if (sf_wr_way_oh[0][0]) begin
            sf0_tag_peer_w0[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
            sf0_tag_self_w0[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
        end
        if (sf_wr_way_oh[0][1]) begin
            sf0_tag_peer_w1[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
            sf0_tag_self_w1[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
        end
        if (sf_wr_way_oh[0][2]) begin
            sf0_tag_peer_w2[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
            sf0_tag_self_w2[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
        end
        if (sf_wr_way_oh[0][3]) begin
            sf0_tag_peer_w3[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
            sf0_tag_self_w3[sf_upd_idx_q[0]] <= sf_upd_tag_q[0];
        end

        if (sf_wr_way_oh[1][0]) begin
            sf1_tag_peer_w0[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
            sf1_tag_self_w0[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
        end
        if (sf_wr_way_oh[1][1]) begin
            sf1_tag_peer_w1[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
            sf1_tag_self_w1[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
        end
        if (sf_wr_way_oh[1][2]) begin
            sf1_tag_peer_w2[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
            sf1_tag_self_w2[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
        end
        if (sf_wr_way_oh[1][3]) begin
            sf1_tag_peer_w3[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
            sf1_tag_self_w3[sf_upd_idx_q[1]] <= sf_upd_tag_q[1];
        end
    end

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rn_txreq_lcrdv_q       <= 2'b00;
            rn_txrsp_lcrdv_q       <= 2'b00;
            rn_txdat_lcrdv_q       <= 2'b00;
            resv_valid_q           <= 2'b00;
            resv_clr_peer_q        <= 1'b0;
            amo_active_q           <= 1'b0;
            amo_owner_q            <= 1'b0;
            amo_granule_q          <= '0;
            last_snp_dirty_valid_q <= 2'b00;

            sf_peer_rd_val_w0_q    <= 2'b00;
            sf_peer_rd_val_w1_q    <= 2'b00;
            sf_peer_rd_val_w2_q    <= 2'b00;
            sf_peer_rd_val_w3_q    <= 2'b00;
            sf_peer_rd_ovf_q       <= 2'b00;
            sf_self_rd_val_w0_q    <= 2'b00;
            sf_self_rd_val_w1_q    <= 2'b00;
            sf_self_rd_val_w2_q    <= 2'b00;
            sf_self_rd_val_w3_q    <= 2'b00;
            sf_s1_valid_q          <= 2'b00;
            sf_s1_is_clr_q         <= 2'b00;
            sf_upd_pending_q       <= 2'b00;
            sf_upd_is_clr_q        <= 2'b00;
            sf_refresh_q           <= 2'b00;

            rslot_valid_q          <= '0;
            rslot_owner_q          <= '0;
            rslot_uc_q             <= '0;
            r_last_grant_q         <= 1'b0;

            m_ar_valid_q           <= 1'b0;
            m_ar_id_q              <= '0;
            m_ar_addr_q            <= '0;
            m_ar_len_q             <= 2'd0;
            m_ar_size_q            <= 3'd0;
            m_ar_cache_q           <= 4'd0;

            hw_state_q             <= HW_IDLE;
            w_last_grant_q         <= 1'b0;
            w_owner_q              <= 1'b0;
            w_txnid_q              <= '0;
            w_granule_q            <= '0;
            w_is_burst_q           <= 1'b0;
            w_beats_rem_q          <= 2'd0;
            w_exok_q               <= 1'b0;
            w_is_amo_q             <= 1'b0;
            w_is_wb_q              <= 1'b0;
            w_is_rduniq_q          <= 1'b0;
            w_aw_pending_q         <= 1'b0;
            w_w_pending_q          <= 1'b0;
            w_b_pending_q          <= 1'b0;
            w_snp_pending_q        <= 1'b0;
            w_bresp_err_q          <= 1'b0;
            w_rd_ret_pending_q     <= 1'b0;
            w_rd_ret_uc_q          <= 1'b0;
            w_snp_dirty_data_q     <= '0;
            w_snp_dirty_valid_q    <= 1'b0;

            m_aw_addr_q            <= '0;
            m_aw_len_q             <= 2'd0;
            m_aw_size_q            <= 3'd0;
            m_aw_cache_q           <= 4'd0;

            out_rxrsp_flitv_q      <= 2'b00;
            out_rxdat_flitv_q      <= 2'b00;
            out_rxsnp_flitv_q      <= 2'b00;

            for (int rn = 0; rn < 2; rn++) begin
                rn_rxrsp_cred_q[rn]        <= 3'd0;
                rn_rxdat_cred_q[rn]        <= 3'd0;
                rn_rxsnp_cred_q[rn]        <= 3'd0;
                rn_txreq_init_q[rn]        <= 3'd4;
                rn_txrsp_init_q[rn]        <= 3'd4;
                rn_txdat_init_q[rn]        <= 3'd4;
                req_valid_q[rn]            <= '0;
                req_wr_ptr_q[rn]           <= 2'd0;
                req_rd_ptr_q[rn]           <= 2'd0;
                dat_valid_q[rn]            <= '0;
                dat_wr_ptr_q[rn]           <= 2'd0;
                dat_rd_ptr_q[rn]           <= 2'd0;
                resv_granule_q[rn]         <= '0;
                last_snp_dirty_addr_q[rn]  <= '0;
                sf_val_w0_q[rn]            <= '0;
                sf_val_w1_q[rn]            <= '0;
                sf_val_w2_q[rn]            <= '0;
                sf_val_w3_q[rn]            <= '0;
                sf_ovf_q[rn]               <= '0;
                sf_s1_idx_q[rn]            <= '0;
                sf_s1_tag_q[rn]            <= '0;
                sf_upd_idx_q[rn]           <= '0;
                sf_upd_tag_q[rn]           <= '0;
                out_rxrsp_txnid_q[rn]      <= '0;
                out_rxrsp_opcode_q[rn]     <= '0;
                out_rxrsp_resperr_q[rn]    <= chi_pkg::p_resperr_ok;
                out_rxrsp_dbid_q[rn]       <= '0;
                out_rxdat_txnid_q[rn]      <= '0;
                out_rxdat_data_q[rn]       <= '0;
                out_rxdat_dataid_q[rn]     <= 2'd0;
                out_rxdat_resp_q[rn]       <= chi_pkg::p_resp_uc;
                out_rxdat_resperr_q[rn]    <= chi_pkg::p_resperr_ok;
                out_rxsnp_txnid_q[rn]      <= '0;
                out_rxsnp_opcode_q[rn]     <= chi_pkg::p_snp_make_invalid;
                out_rxsnp_addr_q[rn]       <= '0;
                for (int i = 0; i < p_fifo_depth; i++) begin
                    req_txnid_q[rn][i]     <= '0;
                    req_addr_q[rn][i]      <= '0;
                    req_axi_len_q[rn][i]   <= 2'd0;
                    req_axi_size_q[rn][i]  <= 3'd0;
                    req_is_write_q[rn][i]  <= 1'b0;
                    req_is_wb_q[rn][i]     <= 1'b0;
                    req_is_mkuniq_q[rn][i] <= 1'b0;
                    req_is_rduniq_q[rn][i] <= 1'b0;
                    req_is_lr_q[rn][i]     <= 1'b0;
                    req_is_sc_q[rn][i]     <= 1'b0;
                    req_is_amord_q[rn][i]  <= 1'b0;
                    req_is_amowr_q[rn][i]  <= 1'b0;
                    req_is_burst_q[rn][i]  <= 1'b0;
                    req_snpattr_q[rn][i]   <= 1'b0;
                    req_cacheable_q[rn][i] <= 1'b0;
                    dat_data_q[rn][i]      <= '0;
                    dat_be_q[rn][i]        <= '0;
                end
            end
            for (int s = 0; s < p_slot_cnt; s++) begin
                rslot_txnid_q[s] <= '0;
                rslot_beat_q[s]  <= 2'd0;
            end
        end else begin
            logic [1:0] send_rxrsp;
            logic [1:0] send_rxdat;
            logic [1:0] send_rxsnp;
            logic [1:0] pop_dat;

            send_rxrsp = 2'b00;
            send_rxdat = 2'b00;
            send_rxsnp = 2'b00;
            pop_dat    = 2'b00;

            out_rxrsp_flitv_q <= 2'b00;
            out_rxdat_flitv_q <= 2'b00;
            out_rxsnp_flitv_q <= 2'b00;

            // -----------------------------------------------------------------
            // 1. Snoop Filter 2-stage update pipeline & peer-lookup valid/ovf
            // -----------------------------------------------------------------
            // Peer valid/ovf lookup in sync with tag RAM read
            sf_peer_rd_val_w0_q[0] <= sf_val_w0_q[1][sf_peer_nxt_idx[0]];
            sf_peer_rd_val_w1_q[0] <= sf_val_w1_q[1][sf_peer_nxt_idx[0]];
            sf_peer_rd_val_w2_q[0] <= sf_val_w2_q[1][sf_peer_nxt_idx[0]];
            sf_peer_rd_val_w3_q[0] <= sf_val_w3_q[1][sf_peer_nxt_idx[0]];
            sf_peer_rd_ovf_q[0]    <= sf_ovf_q[1][sf_peer_nxt_idx[0]];

            sf_peer_rd_val_w0_q[1] <= sf_val_w0_q[0][sf_peer_nxt_idx[1]];
            sf_peer_rd_val_w1_q[1] <= sf_val_w1_q[0][sf_peer_nxt_idx[1]];
            sf_peer_rd_val_w2_q[1] <= sf_val_w2_q[0][sf_peer_nxt_idx[1]];
            sf_peer_rd_val_w3_q[1] <= sf_val_w3_q[0][sf_peer_nxt_idx[1]];
            sf_peer_rd_ovf_q[1]    <= sf_ovf_q[0][sf_peer_nxt_idx[1]];

            for (int k = 0; k < 2; k++) begin
                // Stage 1: capture trigger
                sf_s1_valid_q[k]  <= sf_trig_en[k];
                sf_s1_is_clr_q[k] <= sf_trig_is_clr[k];
                sf_s1_idx_q[k]    <= sf_trig_idx[k];
                sf_s1_tag_q[k]    <= sf_trig_tag[k];

                // Stage 2: capture self RAM read & valid bits
                sf_upd_pending_q[k]    <= sf_s1_valid_q[k];
                sf_upd_is_clr_q[k]     <= sf_s1_is_clr_q[k];
                sf_upd_idx_q[k]        <= sf_s1_idx_q[k];
                sf_upd_tag_q[k]        <= sf_s1_tag_q[k];
                sf_self_rd_val_w0_q[k] <= sf_val_w0_q[k][sf_s1_idx_q[k]];
                sf_self_rd_val_w1_q[k] <= sf_val_w1_q[k][sf_s1_idx_q[k]];
                sf_self_rd_val_w2_q[k] <= sf_val_w2_q[k][sf_s1_idx_q[k]];
                sf_self_rd_val_w3_q[k] <= sf_val_w3_q[k][sf_s1_idx_q[k]];

                // Commit valid/ovf updates in Stage 2
                if (sf_wr_way_oh[k][0]) sf_val_w0_q[k][sf_upd_idx_q[k]] <= 1'b1;
                if (sf_wr_way_oh[k][1]) sf_val_w1_q[k][sf_upd_idx_q[k]] <= 1'b1;
                if (sf_wr_way_oh[k][2]) sf_val_w2_q[k][sf_upd_idx_q[k]] <= 1'b1;
                if (sf_wr_way_oh[k][3]) sf_val_w3_q[k][sf_upd_idx_q[k]] <= 1'b1;

                if (sf_clr_way_oh[k][0]) sf_val_w0_q[k][sf_upd_idx_q[k]] <= 1'b0;
                if (sf_clr_way_oh[k][1]) sf_val_w1_q[k][sf_upd_idx_q[k]] <= 1'b0;
                if (sf_clr_way_oh[k][2]) sf_val_w2_q[k][sf_upd_idx_q[k]] <= 1'b0;
                if (sf_clr_way_oh[k][3]) sf_val_w3_q[k][sf_upd_idx_q[k]] <= 1'b0;

                if (sf_set_ovf[k]) sf_ovf_q[k][sf_upd_idx_q[k]] <= 1'b1;
            end

            // Refresh peer lookup after pop OR after peer's SF commits
            sf_refresh_q[0] <= pop_req[0] || sf_upd_pending_q[1];
            sf_refresh_q[1] <= pop_req[1] || sf_upd_pending_q[0];

            // -----------------------------------------------------------------
            // 2. Capture incoming TXREQ and write TXDAT flits
            // -----------------------------------------------------------------
            for (int rn = 0; rn < 2; rn++) begin
                if (in_req_flitv[rn]) begin
                    req_valid_q[rn][req_wr_ptr_q[rn]]     <= 1'b1;
                    req_txnid_q[rn][req_wr_ptr_q[rn]]     <= in_req_txnid[rn];
                    req_addr_q[rn][req_wr_ptr_q[rn]]      <= in_req_addr[rn];
                    req_axi_len_q[rn][req_wr_ptr_q[rn]]   <= dec_axi_len[rn];
                    req_axi_size_q[rn][req_wr_ptr_q[rn]]  <= dec_axi_size[rn];
                    req_is_write_q[rn][req_wr_ptr_q[rn]]  <= dec_is_write[rn];
                    req_is_wb_q[rn][req_wr_ptr_q[rn]]     <= dec_is_wb[rn];
                    req_is_mkuniq_q[rn][req_wr_ptr_q[rn]] <= dec_is_mkuniq[rn];
                    req_is_rduniq_q[rn][req_wr_ptr_q[rn]] <= dec_is_rduniq[rn];
                    req_is_lr_q[rn][req_wr_ptr_q[rn]]     <= dec_is_lr[rn];
                    req_is_sc_q[rn][req_wr_ptr_q[rn]]     <= dec_is_sc[rn];
                    req_is_amord_q[rn][req_wr_ptr_q[rn]]  <= dec_is_amord[rn];
                    req_is_amowr_q[rn][req_wr_ptr_q[rn]]  <= dec_is_amowr[rn];
                    req_is_burst_q[rn][req_wr_ptr_q[rn]]  <= dec_is_burst[rn];
                    req_snpattr_q[rn][req_wr_ptr_q[rn]]   <= in_req_snpattr[rn];
                    req_cacheable_q[rn][req_wr_ptr_q[rn]] <= in_req_memattr[rn][2];
                    req_wr_ptr_q[rn]                      <= req_wr_ptr_q[rn] + 2'd1;
                end

                if (in_dat_is_wr[rn]) begin
                    dat_valid_q[rn][dat_wr_ptr_q[rn]] <= 1'b1;
                    dat_data_q[rn][dat_wr_ptr_q[rn]]  <= in_dat_data[rn];
                    dat_be_q[rn][dat_wr_ptr_q[rn]]    <= in_dat_be[rn];
                    dat_wr_ptr_q[rn]                  <= dat_wr_ptr_q[rn] + 2'd1;
                end
            end

            // -----------------------------------------------------------------
            // 3. Downstream M_AXI_AR completion
            // -----------------------------------------------------------------
            if (m_ar_fire) begin
                m_ar_valid_q <= 1'b0;
            end

            // -----------------------------------------------------------------
            // 4. Fast-path 0-snoop Read Grant -> M_AXI_AR
            // -----------------------------------------------------------------
            if (rd_grant_valid) begin
                logic rn;
                rn = rd_grant_rn;

                rslot_valid_q[rslot_free_idx] <= 1'b1;
                rslot_owner_q[rslot_free_idx] <= rn;
                rslot_uc_q[rslot_free_idx]    <= 1'b1; // Peer does not hold line -> UC (Exclusive)
                rslot_txnid_q[rslot_free_idx] <= h_txnid[rn];
                rslot_beat_q[rslot_free_idx]  <= 2'd0;
                r_last_grant_q                <= rn;

                m_ar_valid_q <= 1'b1;
                m_ar_id_q    <= rslot_free_idx[p_id_w-1:0];
                m_ar_addr_q  <= h_addr[rn];
                m_ar_len_q   <= h_axi_len[rn];
                m_ar_size_q  <= h_axi_size[rn];
                m_ar_cache_q <= h_cacheable[rn] ? 4'b1111 : 4'b0000;

                if (h_is_lr[rn]) begin
                    resv_valid_q[rn]   <= 1'b1;
                    resv_granule_q[rn] <= h_addr[rn][p_addr_w-1:3];
                end
                if (h_is_amord[rn]) begin
                    amo_active_q  <= 1'b1;
                    amo_owner_q   <= rn;
                    amo_granule_q <= h_addr[rn][p_addr_w-1:3];
                end

                last_snp_dirty_valid_q[rn]        <= 1'b0;
                req_valid_q[rn][req_rd_ptr_q[rn]] <= 1'b0;
                req_rd_ptr_q[rn]                  <= req_rd_ptr_q[rn] + 2'd1;
            end

            // -----------------------------------------------------------------
            // 5. Downstream M_AXI_R -> CHI RXDAT (normal reads)
            // -----------------------------------------------------------------
            if (m_r_fire) begin
                send_rxdat[m_r_owner]          = 1'b1;
                out_rxdat_flitv_q[m_r_owner]   <= 1'b1;
                out_rxdat_txnid_q[m_r_owner]   <= rslot_txnid_q[m_r_slot_idx];
                out_rxdat_data_q[m_r_owner]    <= i_m_axi_rdata;
                out_rxdat_dataid_q[m_r_owner]  <= rslot_beat_q[m_r_slot_idx];
                out_rxdat_resp_q[m_r_owner]    <= rslot_uc_q[m_r_slot_idx]
                                                  ? chi_pkg::p_resp_uc
                                                  : chi_pkg::p_resp_sc;
                out_rxdat_resperr_q[m_r_owner] <= (i_m_axi_rresp == 2'b00) ? chi_pkg::p_resperr_ok
                                                                           : chi_pkg::p_resperr_nderr;
                if (i_m_axi_rlast) begin
                    rslot_valid_q[m_r_slot_idx] <= 1'b0;
                    rslot_beat_q[m_r_slot_idx]  <= 2'd0;
                end else begin
                    rslot_beat_q[m_r_slot_idx]  <= rslot_beat_q[m_r_slot_idx] + 2'd1;
                end
            end

            // Registered peer reservation clear (decoupled from HW_IDLE grant)
            resv_clr_peer_q <= 1'b0;
            if (resv_clr_peer_q) begin
                if (resv_valid_q[~w_owner_q] && (resv_granule_q[~w_owner_q] == w_granule_q)) begin
                    resv_valid_q[~w_owner_q] <= 1'b0;
                end
            end

            // -----------------------------------------------------------------
            // 6. Write / Coherent-Read Snoop FSM
            // -----------------------------------------------------------------
            case (hw_state_q)
                HW_IDLE: begin
                    if (wr_grant_valid) begin
                        logic rn;
                        logic peer;
                        logic sc_pass;
                        logic do_snoop;
                        logic wb_stale;

                        rn       = wr_grant_rn;
                        peer     = ~rn;
                        sc_pass  = h_is_sc[rn] ? resv_match[rn] : 1'b0;
                        do_snoop = wr_need_snoop[rn];
                        wb_stale = h_is_wb[rn] && last_snp_dirty_valid_q[rn] &&
                                   (last_snp_dirty_addr_q[rn] == h_addr[rn][p_addr_w-1:p_word_off_w]);

                        w_last_grant_q      <= rn;
                        w_owner_q           <= rn;
                        w_txnid_q           <= h_txnid[rn];
                        w_granule_q         <= h_addr[rn][p_addr_w-1:3];
                        w_is_burst_q        <= h_is_burst[rn];
                        w_beats_rem_q       <= h_axi_len[rn];
                        w_exok_q            <= sc_pass;
                        w_is_amo_q          <= h_is_amowr[rn];
                        w_is_wb_q           <= h_is_wb[rn];
                        w_is_rduniq_q       <= 1'b0;
                        w_bresp_err_q       <= 1'b0;
                        w_snp_dirty_valid_q <= 1'b0;
                        m_aw_addr_q         <= h_addr[rn];
                        m_aw_len_q          <= h_axi_len[rn];
                        m_aw_size_q         <= h_axi_size[rn];
                        m_aw_cache_q        <= h_cacheable[rn] ? 4'b1111 : 4'b0000;
                        last_snp_dirty_valid_q[rn] <= 1'b0;

                        req_valid_q[rn][req_rd_ptr_q[rn]] <= 1'b0;
                        req_rd_ptr_q[rn]                  <= req_rd_ptr_q[rn] + 2'd1;

                        // Clear own reservation on SC; clear peer reservation on real writes
                        if (h_is_sc[rn]) begin
                            resv_valid_q[rn] <= 1'b0;
                        end
                        if (!h_is_wb[rn]) begin
                            last_snp_dirty_valid_q[rn] <= 1'b0;
                        end
                        if (!h_is_wb[rn] && !(h_is_sc[rn] && !sc_pass)) begin
                            resv_clr_peer_q <= 1'b1;
                        end

                        if (h_is_sc[rn] && !sc_pass) begin
                            // Failed SC: return CompDBIDResp(OK) and drop TXDAT
                            send_rxrsp[rn]          = 1'b1;
                            out_rxrsp_flitv_q[rn]   <= 1'b1;
                            out_rxrsp_txnid_q[rn]   <= h_txnid[rn];
                            out_rxrsp_opcode_q[rn]  <= chi_pkg::p_rsp_comp_dbid_resp;
                            out_rxrsp_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                            out_rxrsp_dbid_q[rn]    <= {3'b000, rn};
                            hw_state_q              <= HW_DROP_DAT;
                        end else if (h_is_wb[rn]) begin
                            // Posted WriteBackFull: immediate CompDBIDResp(OK)
                            send_rxrsp[rn]          = 1'b1;
                            out_rxrsp_flitv_q[rn]   <= 1'b1;
                            out_rxrsp_txnid_q[rn]   <= h_txnid[rn];
                            out_rxrsp_opcode_q[rn]  <= chi_pkg::p_rsp_comp_dbid_resp;
                            out_rxrsp_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                            out_rxrsp_dbid_q[rn]    <= {3'b000, rn};
                            w_snp_pending_q         <= 1'b0;
                            if (!last_snp_dirty_valid_q[rn]) begin
                                // 0-bubble fast path: skip HW_WB_CHECK
                                w_aw_pending_q <= 1'b1;
                                w_w_pending_q  <= 1'b1;
                                w_b_pending_q  <= 1'b1;
                                hw_state_q     <= HW_ACTIVE;
                            end else if (wb_stale) begin
                                last_snp_dirty_valid_q[rn] <= 1'b0;
                                hw_state_q                 <= HW_DROP_DAT;
                            end else begin
                                w_aw_pending_q <= 1'b1;
                                w_w_pending_q  <= 1'b1;
                                w_b_pending_q  <= 1'b1;
                                hw_state_q     <= HW_ACTIVE;
                            end
                        end else if (h_is_mkuniq[rn]) begin
                            // MakeUnique: invalidate peer if needed, no downstream memory write
                            if (do_snoop) begin
                                send_rxsnp[peer]          = 1'b1;
                                out_rxsnp_flitv_q[peer]   <= 1'b1;
                                out_rxsnp_txnid_q[peer]   <= h_txnid[rn];
                                out_rxsnp_opcode_q[peer]  <= chi_pkg::p_snp_make_invalid;
                                out_rxsnp_addr_q[peer]    <= h_addr[rn];
                                w_snp_pending_q           <= 1'b1;
                                hw_state_q                <= HW_MKUNIQ_WAIT;
                            end else begin
                                send_rxrsp[rn]          = 1'b1;
                                out_rxrsp_flitv_q[rn]   <= 1'b1;
                                out_rxrsp_txnid_q[rn]   <= h_txnid[rn];
                                out_rxrsp_opcode_q[rn]  <= chi_pkg::p_rsp_comp;
                                out_rxrsp_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                                out_rxrsp_dbid_q[rn]    <= '0;
                                hw_state_q              <= HW_IDLE;
                            end
                        end else begin
                            // Normal WriteUnique / WriteNoSnp / passing SC / AMO write
                            send_rxrsp[rn]          = 1'b1;
                            out_rxrsp_flitv_q[rn]   <= 1'b1;
                            out_rxrsp_txnid_q[rn]   <= h_txnid[rn];
                            out_rxrsp_opcode_q[rn]  <= chi_pkg::p_rsp_dbid_resp;
                            out_rxrsp_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                            out_rxrsp_dbid_q[rn]    <= {3'b000, rn};

                            if (do_snoop) begin
                                send_rxsnp[peer]          = 1'b1;
                                out_rxsnp_flitv_q[peer]   <= 1'b1;
                                out_rxsnp_txnid_q[peer]   <= h_txnid[rn];
                                out_rxsnp_opcode_q[peer]  <= chi_pkg::p_snp_unique;
                                out_rxsnp_addr_q[peer]    <= h_addr[rn];
                            end

                            w_aw_pending_q  <= 1'b1;
                            w_w_pending_q   <= 1'b1;
                            w_b_pending_q   <= 1'b1;
                            w_snp_pending_q <= do_snoop;
                            hw_state_q      <= HW_ACTIVE;
                        end
                    end else if (rd_snp_grant_valid) begin
                        // Snoop-requiring coherent read (ReadShared / ReadUnique / LR / AMO-rd)
                        logic rn;
                        logic peer;

                        rn   = rd_snp_grant_rn;
                        peer = ~rn;

                        r_last_grant_q      <= rn;
                        w_owner_q           <= rn;
                        w_txnid_q           <= h_txnid[rn];
                        w_granule_q         <= h_addr[rn][p_addr_w-1:3];
                        w_is_burst_q        <= h_is_burst[rn];
                        w_beats_rem_q       <= h_axi_len[rn];
                        w_is_wb_q           <= 1'b0;
                        w_is_rduniq_q       <= h_is_rduniq[rn];
                        w_is_amo_q          <= 1'b0;
                        w_exok_q            <= 1'b0;
                        w_snp_dirty_valid_q <= 1'b0;
                        m_aw_addr_q         <= h_addr[rn];
                        m_aw_len_q          <= h_axi_len[rn];
                        m_aw_size_q         <= h_axi_size[rn];
                        m_aw_cache_q        <= h_cacheable[rn] ? 4'b1111 : 4'b0000;

                        if (h_is_lr[rn]) begin
                            resv_valid_q[rn]   <= 1'b1;
                            resv_granule_q[rn] <= h_addr[rn][p_addr_w-1:3];
                        end
                        if (h_is_amord[rn]) begin
                            amo_active_q  <= 1'b1;
                            amo_owner_q   <= rn;
                            amo_granule_q <= h_addr[rn][p_addr_w-1:3];
                        end

                        send_rxsnp[peer]         = 1'b1;
                        out_rxsnp_flitv_q[peer]  <= 1'b1;
                        out_rxsnp_txnid_q[peer]  <= h_txnid[rn];
                        out_rxsnp_opcode_q[peer] <= h_is_rduniq[rn] ? chi_pkg::p_snp_unique
                                                                    : chi_pkg::p_snp_shared;
                        out_rxsnp_addr_q[peer]   <= h_addr[rn];
                        w_snp_pending_q          <= 1'b1;

                        req_valid_q[rn][req_rd_ptr_q[rn]] <= 1'b0;
                        req_rd_ptr_q[rn]                  <= req_rd_ptr_q[rn] + 2'd1;
                        hw_state_q                        <= HW_RD_SNP_WAIT;
                    end
                end

                HW_ACTIVE: begin
                    logic aw_done_nxt;
                    logic w_done_nxt;
                    logic b_done_nxt;
                    logic snp_done_nxt;
                    logic bresp_err_nxt;

                    aw_done_nxt   = !w_aw_pending_q || m_aw_fire;
                    w_done_nxt    = !w_w_pending_q;
                    b_done_nxt    = !w_b_pending_q || m_b_fire;
                    snp_done_nxt  = !w_snp_pending_q || snp_peer_done;
                    bresp_err_nxt = w_bresp_err_q || (m_b_fire && (i_m_axi_bresp != 2'b00));

                    if (m_aw_fire) begin
                        w_aw_pending_q <= 1'b0;
                    end

                    if (m_w_fire) begin
                        pop_dat[w_owner_q] = 1'b1;
                        dat_valid_q[w_owner_q][dat_rd_ptr_q[w_owner_q]] <= 1'b0;
                        dat_rd_ptr_q[w_owner_q]                         <= dat_rd_ptr_q[w_owner_q] + 2'd1;
                        if (w_beats_rem_q == 2'd0) begin
                            w_w_pending_q <= 1'b0;
                            w_done_nxt    = 1'b1;
                        end else begin
                            w_beats_rem_q <= w_beats_rem_q - 2'd1;
                        end
                    end

                    if (m_b_fire) begin
                        w_b_pending_q <= 1'b0;
                        w_bresp_err_q <= bresp_err_nxt;
                    end

                    if (w_snp_pending_q && snp_peer_done) begin
                        w_snp_pending_q <= 1'b0;
                        if (snp_peer_rsp_data) begin
                            w_snp_dirty_data_q             <= in_dat_data[snp_peer];
                            w_snp_dirty_valid_q            <= 1'b1;
                            last_snp_dirty_valid_q[snp_peer] <= 1'b1;
                            last_snp_dirty_addr_q[snp_peer]  <= m_aw_addr_q[p_addr_w-1:p_word_off_w];
                        end
                    end

                    if (aw_done_nxt && w_done_nxt && b_done_nxt && snp_done_nxt) begin
                        if (w_is_wb_q) begin
                            // CompDBIDResp was already sent at grant time
                            hw_state_q <= HW_IDLE;
                        end else if (rn_rxrsp_cred_q[w_owner_q] != 3'd0) begin
                            send_rxrsp[w_owner_q]          = 1'b1;
                            out_rxrsp_flitv_q[w_owner_q]   <= 1'b1;
                            out_rxrsp_txnid_q[w_owner_q]   <= w_txnid_q;
                            out_rxrsp_opcode_q[w_owner_q]  <= chi_pkg::p_rsp_comp;
                            out_rxrsp_resperr_q[w_owner_q] <= bresp_err_nxt ? chi_pkg::p_resperr_nderr
                                                                            : (w_exok_q ? chi_pkg::p_resperr_exok
                                                                                        : chi_pkg::p_resperr_ok);
                            out_rxrsp_dbid_q[w_owner_q]    <= '0;
                            if (w_is_amo_q) begin
                                amo_active_q <= 1'b0;
                            end
                            hw_state_q <= HW_IDLE;
                        end
                    end
                end

                HW_DROP_DAT: begin
                    if (w_dat_head_valid) begin
                        pop_dat[w_owner_q] = 1'b1;
                        dat_valid_q[w_owner_q][dat_rd_ptr_q[w_owner_q]] <= 1'b0;
                        dat_rd_ptr_q[w_owner_q]                         <= dat_rd_ptr_q[w_owner_q] + 2'd1;
                        if (w_beats_rem_q == 2'd0) begin
                            hw_state_q <= HW_IDLE;
                        end else begin
                            w_beats_rem_q <= w_beats_rem_q - 2'd1;
                        end
                    end
                end

                HW_MKUNIQ_WAIT: begin
                    if (w_snp_pending_q && snp_peer_done) begin
                        w_snp_pending_q <= 1'b0;
                        if (snp_peer_rsp_data) begin
                            // Peer had dirty data; record stale-WB filter
                            last_snp_dirty_valid_q[snp_peer] <= 1'b1;
                            last_snp_dirty_addr_q[snp_peer]  <= m_aw_addr_q[p_addr_w-1:p_word_off_w];
                        end
                    end
                    if ((!w_snp_pending_q || snp_peer_done) && (rn_rxrsp_cred_q[w_owner_q] != 3'd0)) begin
                        send_rxrsp[w_owner_q]          = 1'b1;
                        out_rxrsp_flitv_q[w_owner_q]   <= 1'b1;
                        out_rxrsp_txnid_q[w_owner_q]   <= w_txnid_q;
                        out_rxrsp_opcode_q[w_owner_q]  <= chi_pkg::p_rsp_comp;
                        out_rxrsp_resperr_q[w_owner_q] <= chi_pkg::p_resperr_ok;
                        out_rxrsp_dbid_q[w_owner_q]    <= '0;
                        hw_state_q                     <= HW_IDLE;
                    end
                end

                HW_RD_SNP_WAIT: begin
                    if (snp_peer_rsp_data) begin
                        // Peer returned dirty data: forward to requester AND write back to memory
                        w_snp_pending_q                <= 1'b0;
                        w_snp_dirty_data_q             <= in_dat_data[snp_peer];
                        w_snp_dirty_valid_q            <= 1'b1;
                        last_snp_dirty_valid_q[snp_peer] <= 1'b1;
                        last_snp_dirty_addr_q[snp_peer]  <= m_aw_addr_q[p_addr_w-1:p_word_off_w];
                        w_aw_pending_q                 <= 1'b1;
                        w_w_pending_q                  <= 1'b1;
                        w_b_pending_q                  <= 1'b1;
                        w_rd_ret_pending_q             <= 1'b1;
                        w_rd_ret_uc_q                  <= w_is_rduniq_q;
                        hw_state_q                     <= HW_RD_WB_AND_RET;
                    end else if (snp_peer_rsp_nodata) begin
                        logic peer_kept_sc;
                        peer_kept_sc = !w_is_rduniq_q && (in_rsp_resp[snp_peer] == chi_pkg::p_resp_sc);
                        w_snp_pending_q <= 1'b0;
                        w_rd_ret_uc_q   <= !peer_kept_sc;
                        // 0-bubble M_AXI_AR issue if AR channel & rslot are free
                        if (!m_ar_valid_q && rslot_free_valid) begin
                            rslot_valid_q[rslot_free_idx] <= 1'b1;
                            rslot_owner_q[rslot_free_idx] <= w_owner_q;
                            rslot_uc_q[rslot_free_idx]    <= !peer_kept_sc;
                            rslot_txnid_q[rslot_free_idx] <= w_txnid_q;
                            rslot_beat_q[rslot_free_idx]  <= 2'd0;

                            m_ar_valid_q <= 1'b1;
                            m_ar_id_q    <= rslot_free_idx[p_id_w-1:0];
                            m_ar_addr_q  <= m_aw_addr_q;
                            m_ar_len_q   <= m_aw_len_q;
                            m_ar_size_q  <= m_aw_size_q;
                            m_ar_cache_q <= m_aw_cache_q;
                            hw_state_q   <= HW_IDLE;
                        end else begin
                            hw_state_q <= HW_RD_AR_ISSUE;
                        end
                    end
                end

                HW_RD_AR_ISSUE: begin
                    if (!m_ar_valid_q && rslot_free_valid) begin
                        rslot_valid_q[rslot_free_idx] <= 1'b1;
                        rslot_owner_q[rslot_free_idx] <= w_owner_q;
                        rslot_uc_q[rslot_free_idx]    <= w_rd_ret_uc_q;
                        rslot_txnid_q[rslot_free_idx] <= w_txnid_q;
                        rslot_beat_q[rslot_free_idx]  <= 2'd0;

                        m_ar_valid_q <= 1'b1;
                        m_ar_id_q    <= rslot_free_idx[p_id_w-1:0];
                        m_ar_addr_q  <= m_aw_addr_q;
                        m_ar_len_q   <= m_aw_len_q;
                        m_ar_size_q  <= m_aw_size_q;
                        m_ar_cache_q <= m_aw_cache_q;
                        hw_state_q   <= HW_IDLE;
                    end
                end

                HW_RD_WB_AND_RET: begin
                    logic aw_done_nxt;
                    logic w_done_nxt;
                    logic b_done_nxt;
                    logic ret_done_nxt;

                    aw_done_nxt  = !w_aw_pending_q || m_aw_fire;
                    w_done_nxt   = !w_w_pending_q  || m_w_fire;
                    b_done_nxt   = !w_b_pending_q  || m_b_fire;
                    ret_done_nxt = !w_rd_ret_pending_q || rd_ret_fire;

                    if (m_aw_fire) w_aw_pending_q <= 1'b0;
                    if (m_w_fire)  w_w_pending_q  <= 1'b0;
                    if (m_b_fire)  w_b_pending_q  <= 1'b0;

                    if (rd_ret_fire) begin
                        w_rd_ret_pending_q             <= 1'b0;
                        send_rxdat[w_owner_q]          = 1'b1;
                        out_rxdat_flitv_q[w_owner_q]   <= 1'b1;
                        out_rxdat_txnid_q[w_owner_q]   <= w_txnid_q;
                        out_rxdat_data_q[w_owner_q]    <= w_snp_dirty_data_q;
                        out_rxdat_dataid_q[w_owner_q]  <= 2'd0;
                        out_rxdat_resp_q[w_owner_q]    <= w_rd_ret_uc_q ? chi_pkg::p_resp_uc
                                                                        : chi_pkg::p_resp_sc;
                        out_rxdat_resperr_q[w_owner_q] <= chi_pkg::p_resperr_ok;
                    end

                    if (aw_done_nxt && w_done_nxt && b_done_nxt && ret_done_nxt) begin
                        hw_state_q <= HW_IDLE;
                    end
                end

                default: begin
                    hw_state_q <= HW_IDLE;
                end
            endcase

            // -----------------------------------------------------------------
            // 7. CHI Credit Accounting (per RN)
            // -----------------------------------------------------------------
            for (int rn = 0; rn < 2; rn++) begin
                rn_rxrsp_cred_q[rn] <= rn_rxrsp_cred_q[rn] + {2'd0, in_rxrsp_lcrdv[rn]} - {2'd0, send_rxrsp[rn]};
                rn_rxdat_cred_q[rn] <= rn_rxdat_cred_q[rn] + {2'd0, in_rxdat_lcrdv[rn]} - {2'd0, send_rxdat[rn]};
                rn_rxsnp_cred_q[rn] <= rn_rxsnp_cred_q[rn] + {2'd0, in_rxsnp_lcrdv[rn]} - {2'd0, send_rxsnp[rn]};

                if (rn_txreq_init_q[rn] != 3'd0) begin
                    rn_txreq_init_q[rn]  <= rn_txreq_init_q[rn] - 3'd1;
                    rn_txreq_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txreq_lcrdv_q[rn] <= pop_req[rn];
                end

                if (rn_txrsp_init_q[rn] != 3'd0) begin
                    rn_txrsp_init_q[rn]  <= rn_txrsp_init_q[rn] - 3'd1;
                    rn_txrsp_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txrsp_lcrdv_q[rn] <= in_rsp_flitv[rn];
                end

                if (rn_txdat_init_q[rn] != 3'd0) begin
                    rn_txdat_init_q[rn]  <= rn_txdat_init_q[rn] - 3'd1;
                    rn_txdat_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txdat_lcrdv_q[rn] <= pop_dat[rn] || in_dat_is_snp[rn];
                end
            end
        end
    end

endmodule



`default_nettype wire
