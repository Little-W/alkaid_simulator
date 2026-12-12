`timescale 1 ns / 1 ps
`default_nettype none

// AMBA CHI (Issue E/F subset) Dual-Core HN-F Coherency Hub.
//
// Connects two CHI RN-F ports (Hart 0 and Hart 1) to a single downstream
// native AXI4-Full master interface (u_axi_interconnect M1_AXI).
//
// Features implemented:
//   * Standard 6-channel CHI links (TXREQ, TXRSP, TXDAT, RXRSP, RXDAT, RXSNP)
//     with credit-based flow control (FLITPEND, FLITV, FLIT, LCRDV) and
//     zero combinational paths across CHI boundaries.
//   * Per-hart 8-byte granule Exclusive Monitor (RV32 LR.W/SC.W & RV64 LR.D/SC.D):
//     returns CHI Comp (RespErr=EXOK) on valid SC, and CompDBIDResp (RespErr=OK)
//     while suppressing downstream write & peer snoop on failed SC.
//   * Standard CHI Snoop Controller: dispatches RXSNP (SnpMakeInvalid) to the
//     peer RN-F on coherent writes and waits for both peer TXRSP (SnpResp(I))
//     and downstream M_AXI_BVALID before issuing RXRSP (Comp) to the writer.
//   * Global AMO exclusion from ReadUnique (Order=Endpoint) until the matching
//     WriteUnique (Order=Endpoint) completes.
//   * Registered granule equality hazard detection (no combinational burst-end
//     adders or magnitude comparators) to stay well within the single-core
//     LUT6 logic-depth budget.
module chi_hnf_coherency_hub #(
    parameter int p_id_w      = 2,
    parameter int p_addr_w    = 32,
    parameter int p_data_w    = 32,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_hnf_id = chi_pkg::p_node_hnf,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_rn0_id = chi_pkg::p_node_rn0,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_rn1_id = chi_pkg::p_node_rn1,
    parameter bit p_chi_enable_snoop_filter = 1'b0
) (
    input  logic clk,
    input  logic rst_n,

    // -------------------------------------------------------------------------
    // RN0 CHI Interface (Hart 0)
    // -------------------------------------------------------------------------
    input  logic                                    i_rn0_txreq_flitpend,
    input  logic                                    i_rn0_txreq_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txreq_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txreq_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txreq_txnid,
    input  logic [chi_pkg::p_chi_req_op_w-1:0]      i_rn0_txreq_opcode,
    input  logic [p_addr_w-1:0]                     i_rn0_txreq_addr,
    input  logic [chi_pkg::p_chi_size_w-1:0]        i_rn0_txreq_size,
    input  logic                                    i_rn0_txreq_excl,
    input  logic [chi_pkg::p_chi_order_w-1:0]       i_rn0_txreq_order,
    input  logic                                    i_rn0_txreq_snpattr,
    input  logic [chi_pkg::p_chi_memattr_w-1:0]     i_rn0_txreq_memattr,
    input  logic                                    i_rn0_txreq_expcompack,
    output logic                                    o_rn0_txreq_lcrdv,

    input  logic                                    i_rn0_txrsp_flitpend,
    input  logic                                    i_rn0_txrsp_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txrsp_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txrsp_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txrsp_txnid,
    input  logic [chi_pkg::p_chi_rsp_op_w-1:0]      i_rn0_txrsp_opcode,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rn0_txrsp_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rn0_txrsp_resperr,
    output logic                                    o_rn0_txrsp_lcrdv,

    input  logic                                    i_rn0_txdat_flitpend,
    input  logic                                    i_rn0_txdat_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txdat_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn0_txdat_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn0_txdat_txnid,
    input  logic [chi_pkg::p_chi_dat_op_w-1:0]      i_rn0_txdat_opcode,
    input  logic [p_data_w-1:0]                     i_rn0_txdat_data,
    input  logic [(p_data_w/8)-1:0]                 i_rn0_txdat_be,
    input  logic [chi_pkg::p_chi_dataid_w-1:0]      i_rn0_txdat_dataid,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rn0_txdat_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rn0_txdat_resperr,
    output logic                                    o_rn0_txdat_lcrdv,

    output logic                                    o_rn0_rxrsp_flitpend,
    output logic                                    o_rn0_rxrsp_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxrsp_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxrsp_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxrsp_txnid,
    output logic [chi_pkg::p_chi_rsp_op_w-1:0]      o_rn0_rxrsp_opcode,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_rn0_rxrsp_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_rn0_rxrsp_resperr,
    output logic [chi_pkg::p_chi_dbid_w-1:0]        o_rn0_rxrsp_dbid,
    input  logic                                    i_rn0_rxrsp_lcrdv,

    output logic                                    o_rn0_rxdat_flitpend,
    output logic                                    o_rn0_rxdat_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxdat_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxdat_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxdat_txnid,
    output logic [chi_pkg::p_chi_dat_op_w-1:0]      o_rn0_rxdat_opcode,
    output logic [p_data_w-1:0]                     o_rn0_rxdat_data,
    output logic [(p_data_w/8)-1:0]                 o_rn0_rxdat_be,
    output logic [chi_pkg::p_chi_dataid_w-1:0]      o_rn0_rxdat_dataid,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_rn0_rxdat_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_rn0_rxdat_resperr,
    input  logic                                    i_rn0_rxdat_lcrdv,

    output logic                                    o_rn0_rxsnp_flitpend,
    output logic                                    o_rn0_rxsnp_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn0_rxsnp_srcid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn0_rxsnp_txnid,
    output logic [chi_pkg::p_chi_snp_op_w-1:0]      o_rn0_rxsnp_opcode,
    output logic [p_addr_w-1:0]                     o_rn0_rxsnp_addr,
    output logic                                    o_rn0_rxsnp_rettosrc,
    input  logic                                    i_rn0_rxsnp_lcrdv,

    // -------------------------------------------------------------------------
    // RN1 CHI Interface (Hart 1)
    // -------------------------------------------------------------------------
    input  logic                                    i_rn1_txreq_flitpend,
    input  logic                                    i_rn1_txreq_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txreq_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txreq_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txreq_txnid,
    input  logic [chi_pkg::p_chi_req_op_w-1:0]      i_rn1_txreq_opcode,
    input  logic [p_addr_w-1:0]                     i_rn1_txreq_addr,
    input  logic [chi_pkg::p_chi_size_w-1:0]        i_rn1_txreq_size,
    input  logic                                    i_rn1_txreq_excl,
    input  logic [chi_pkg::p_chi_order_w-1:0]       i_rn1_txreq_order,
    input  logic                                    i_rn1_txreq_snpattr,
    input  logic [chi_pkg::p_chi_memattr_w-1:0]     i_rn1_txreq_memattr,
    input  logic                                    i_rn1_txreq_expcompack,
    output logic                                    o_rn1_txreq_lcrdv,

    input  logic                                    i_rn1_txrsp_flitpend,
    input  logic                                    i_rn1_txrsp_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txrsp_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txrsp_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txrsp_txnid,
    input  logic [chi_pkg::p_chi_rsp_op_w-1:0]      i_rn1_txrsp_opcode,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rn1_txrsp_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rn1_txrsp_resperr,
    output logic                                    o_rn1_txrsp_lcrdv,

    input  logic                                    i_rn1_txdat_flitpend,
    input  logic                                    i_rn1_txdat_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txdat_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rn1_txdat_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rn1_txdat_txnid,
    input  logic [chi_pkg::p_chi_dat_op_w-1:0]      i_rn1_txdat_opcode,
    input  logic [p_data_w-1:0]                     i_rn1_txdat_data,
    input  logic [(p_data_w/8)-1:0]                 i_rn1_txdat_be,
    input  logic [chi_pkg::p_chi_dataid_w-1:0]      i_rn1_txdat_dataid,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rn1_txdat_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rn1_txdat_resperr,
    output logic                                    o_rn1_txdat_lcrdv,

    output logic                                    o_rn1_rxrsp_flitpend,
    output logic                                    o_rn1_rxrsp_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxrsp_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxrsp_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxrsp_txnid,
    output logic [chi_pkg::p_chi_rsp_op_w-1:0]      o_rn1_rxrsp_opcode,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_rn1_rxrsp_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_rn1_rxrsp_resperr,
    output logic [chi_pkg::p_chi_dbid_w-1:0]        o_rn1_rxrsp_dbid,
    input  logic                                    i_rn1_rxrsp_lcrdv,

    output logic                                    o_rn1_rxdat_flitpend,
    output logic                                    o_rn1_rxdat_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxdat_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxdat_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxdat_txnid,
    output logic [chi_pkg::p_chi_dat_op_w-1:0]      o_rn1_rxdat_opcode,
    output logic [p_data_w-1:0]                     o_rn1_rxdat_data,
    output logic [(p_data_w/8)-1:0]                 o_rn1_rxdat_be,
    output logic [chi_pkg::p_chi_dataid_w-1:0]      o_rn1_rxdat_dataid,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_rn1_rxdat_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_rn1_rxdat_resperr,
    input  logic                                    i_rn1_rxdat_lcrdv,

    output logic                                    o_rn1_rxsnp_flitpend,
    output logic                                    o_rn1_rxsnp_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_rn1_rxsnp_srcid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_rn1_rxsnp_txnid,
    output logic [chi_pkg::p_chi_snp_op_w-1:0]      o_rn1_rxsnp_opcode,
    output logic [p_addr_w-1:0]                     o_rn1_rxsnp_addr,
    output logic                                    o_rn1_rxsnp_rettosrc,
    input  logic                                    i_rn1_rxsnp_lcrdv,

    // -------------------------------------------------------------------------
    // Downstream native AXI4-Full Master Interface (to u_axi_interconnect)
    // -------------------------------------------------------------------------
    output logic [p_id_w-1:0]           o_m_axi_awid,
    output logic [p_addr_w-1:0]         o_m_axi_awaddr,
    output logic [7:0]                  o_m_axi_awlen,
    output logic [2:0]                  o_m_axi_awsize,
    output logic [1:0]                  o_m_axi_awburst,
    output logic                        o_m_axi_awlock,
    output logic [3:0]                  o_m_axi_awcache,
    output logic [2:0]                  o_m_axi_awprot,
    output logic [3:0]                  o_m_axi_awqos,
    output logic                        o_m_axi_awvalid,
    input  logic                        i_m_axi_awready,

    output logic [p_data_w-1:0]         o_m_axi_wdata,
    output logic [(p_data_w/8)-1:0]     o_m_axi_wstrb,
    output logic                        o_m_axi_wlast,
    output logic                        o_m_axi_wvalid,
    input  logic                        i_m_axi_wready,

    input  logic [p_id_w-1:0]           i_m_axi_bid,
    input  logic [1:0]                  i_m_axi_bresp,
    input  logic                        i_m_axi_bvalid,
    output logic                        o_m_axi_bready,

    output logic [p_id_w-1:0]           o_m_axi_arid,
    output logic [p_addr_w-1:0]         o_m_axi_araddr,
    output logic [7:0]                  o_m_axi_arlen,
    output logic [2:0]                  o_m_axi_arsize,
    output logic [1:0]                  o_m_axi_arburst,
    output logic                        o_m_axi_arlock,
    output logic [3:0]                  o_m_axi_arcache,
    output logic [2:0]                  o_m_axi_arprot,
    output logic [3:0]                  o_m_axi_arqos,
    output logic                        o_m_axi_arvalid,
    input  logic                        i_m_axi_arready,

    input  logic [p_id_w-1:0]           i_m_axi_rid,
    input  logic [p_data_w-1:0]         i_m_axi_rdata,
    input  logic [1:0]                  i_m_axi_rresp,
    input  logic                        i_m_axi_rlast,
    input  logic                        i_m_axi_rvalid,
    output logic                        o_m_axi_rready
);

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam int p_strb_w       = p_data_w / 8;
    localparam logic [2:0] p_bus_size = (p_data_w == 64) ? 3'd3 : 3'd2;
    localparam int p_slot_cnt     = 4;
    localparam int p_fifo_depth   = 4;

    // -------------------------------------------------------------------------
    // Intentionally unused CHI metadata inputs
    // -------------------------------------------------------------------------
    logic unused_signals;
    assign unused_signals = (&{1'b0,
        i_rn0_txreq_flitpend, i_rn0_txreq_srcid, i_rn0_txreq_tgtid, i_rn0_txreq_expcompack,
        i_rn0_txrsp_flitpend, i_rn0_txrsp_srcid, i_rn0_txrsp_tgtid, i_rn0_txrsp_txnid,
        i_rn0_txrsp_opcode, i_rn0_txrsp_resp, i_rn0_txrsp_resperr,
        i_rn0_txdat_flitpend, i_rn0_txdat_srcid, i_rn0_txdat_tgtid, i_rn0_txdat_txnid,
        i_rn0_txdat_opcode, i_rn0_txdat_dataid, i_rn0_txdat_resp, i_rn0_txdat_resperr,
        i_rn1_txreq_flitpend, i_rn1_txreq_srcid, i_rn1_txreq_tgtid, i_rn1_txreq_expcompack,
        i_rn1_txrsp_flitpend, i_rn1_txrsp_srcid, i_rn1_txrsp_tgtid, i_rn1_txrsp_txnid,
        i_rn1_txrsp_opcode, i_rn1_txrsp_resp, i_rn1_txrsp_resperr,
        i_rn1_txdat_flitpend, i_rn1_txdat_srcid, i_rn1_txdat_tgtid, i_rn1_txdat_txnid,
        i_rn1_txdat_opcode, i_rn1_txdat_dataid, i_rn1_txdat_resp, i_rn1_txdat_resperr,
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
    // Per-RN TXREQ input FIFO (depth 4, pre-decoded on enqueue for low LUT depth)
    // -------------------------------------------------------------------------
    logic [p_fifo_depth-1:0]            req_valid_q    [0:1];
    logic [chi_pkg::p_chi_txn_id_w-1:0] req_txnid_q    [0:1][0:p_fifo_depth-1];
    logic [p_addr_w-1:0]                req_addr_q     [0:1][0:p_fifo_depth-1];
    logic [1:0]                         req_axi_len_q  [0:1][0:p_fifo_depth-1];
    logic [2:0]                         req_axi_size_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_write_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_lr_q    [0:1][0:p_fifo_depth-1];
    logic                               req_is_sc_q    [0:1][0:p_fifo_depth-1];
    logic                               req_is_amord_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_amowr_q [0:1][0:p_fifo_depth-1];
    logic                               req_is_burst_q [0:1][0:p_fifo_depth-1];
    logic                               req_snpattr_q  [0:1][0:p_fifo_depth-1];
    logic                               req_cacheable_q[0:1][0:p_fifo_depth-1];
    logic [1:0]                         req_wr_ptr_q   [0:1];
    logic [1:0]                         req_rd_ptr_q   [0:1];

    // Per-RN TXDAT input FIFO (depth 4)
    logic [p_fifo_depth-1:0]            dat_valid_q    [0:1];
    logic [p_data_w-1:0]                dat_data_q     [0:1][0:p_fifo_depth-1];
    logic [p_strb_w-1:0]                dat_be_q       [0:1][0:p_fifo_depth-1];
    logic [1:0]                         dat_wr_ptr_q   [0:1];
    logic [1:0]                         dat_rd_ptr_q   [0:1];

    // -------------------------------------------------------------------------
    // Pre-decode incoming TXREQ on enqueue (keeps arbitration cone tiny)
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
    logic [p_data_w-1:0]                in_dat_data    [0:1];
    logic [p_strb_w-1:0]                in_dat_be      [0:1];

    logic [1:0]                         in_rsp_flitv;
    logic [1:0]                         in_rxrsp_lcrdv;
    logic [1:0]                         in_rxdat_lcrdv;
    logic [1:0]                         in_rxsnp_lcrdv;

    assign in_req_flitv   = {i_rn1_txreq_flitv, i_rn0_txreq_flitv};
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

    assign in_dat_flitv   = {i_rn1_txdat_flitv, i_rn0_txdat_flitv};
    assign in_dat_data[0] = i_rn0_txdat_data;
    assign in_dat_data[1] = i_rn1_txdat_data;
    assign in_dat_be[0]   = i_rn0_txdat_be;
    assign in_dat_be[1]   = i_rn1_txdat_be;

    assign in_rsp_flitv   = {i_rn1_txrsp_flitv, i_rn0_txrsp_flitv};
    assign in_rxrsp_lcrdv = {i_rn1_rxrsp_lcrdv, i_rn0_rxrsp_lcrdv};
    assign in_rxdat_lcrdv = {i_rn1_rxdat_lcrdv, i_rn0_rxdat_lcrdv};
    assign in_rxsnp_lcrdv = {i_rn1_rxsnp_lcrdv, i_rn0_rxsnp_lcrdv};

    logic [1:0] dec_is_write;
    logic [1:0] dec_is_lr;
    logic [1:0] dec_is_sc;
    logic [1:0] dec_is_amord;
    logic [1:0] dec_is_amowr;
    logic [1:0] dec_is_burst;
    logic [1:0] dec_axi_len  [0:1];
    logic [2:0] dec_axi_size [0:1];

    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            dec_is_write[rn] = (in_req_opcode[rn] == chi_pkg::p_req_write_unique_ptl)  ||
                               (in_req_opcode[rn] == chi_pkg::p_req_write_unique_full) ||
                               (in_req_opcode[rn] == chi_pkg::p_req_write_no_snp_ptl)  ||
                               (in_req_opcode[rn] == chi_pkg::p_req_write_no_snp_full);
            dec_is_lr[rn]    = (in_req_opcode[rn] == chi_pkg::p_req_read_shared) && in_req_excl[rn];
            dec_is_sc[rn]    = dec_is_write[rn] && in_req_excl[rn];
            dec_is_amord[rn] = (in_req_opcode[rn] == chi_pkg::p_req_read_unique) &&
                               (in_req_order[rn] == chi_pkg::p_order_endpoint_order);
            dec_is_amowr[rn] = dec_is_write[rn] &&
                               (in_req_order[rn] == chi_pkg::p_order_endpoint_order);
            dec_is_burst[rn] = (in_req_size[rn] > p_bus_size);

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

    logic                amo_active_q;
    logic                amo_owner_q;
    logic [p_addr_w-1:3] amo_granule_q;

    // Standard AMBA CHI HN-F Snoop Filter (per-RN 64-bit presence bitmap).
    // Monotonic sticky per RN-F: bit [idx] is set on both read grants and write grants
    // from RN-F[rn] (covering write-allocate / write-update caches), guaranteeing zero
    // false negatives while filtering private-region snoops in <=2 LUT6.
    localparam int p_sf_entries = 64;
    localparam int p_sf_lsb     = 10;
    localparam int p_sf_msb     = p_sf_lsb + 5;
    logic [p_sf_entries-1:0] sf_present_q [0:1];

    // -------------------------------------------------------------------------
    // Read slot table (4 outstanding downstream AXI AR transactions)
    // -------------------------------------------------------------------------
    logic [p_slot_cnt-1:0]              rslot_valid_q;
    logic [p_slot_cnt-1:0]              rslot_owner_q;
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
    // Write + Snoop FSM (1 active write at a time)
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        HW_IDLE     = 2'd0,
        HW_ACTIVE   = 2'd1,
        HW_DROP_DAT = 2'd2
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
    logic                               w_aw_pending_q;
    logic                               w_w_pending_q;
    logic                               w_b_pending_q;
    logic                               w_snp_pending_q;
    logic                               w_bresp_err_q;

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
    assign o_m_axi_awvalid = (hw_state_q == HW_ACTIVE) && w_aw_pending_q;

    // Downstream M_AXI_W directly from registered TXDAT FIFO head of w_owner_q
    logic                w_dat_head_valid;
    logic [p_data_w-1:0] w_dat_head_data;
    logic [p_strb_w-1:0] w_dat_head_be;

    assign w_dat_head_valid = w_owner_q ? dat_valid_q[1][dat_rd_ptr_q[1]]
                                        : dat_valid_q[0][dat_rd_ptr_q[0]];
    assign w_dat_head_data  = w_owner_q ? dat_data_q[1][dat_rd_ptr_q[1]]
                                        : dat_data_q[0][dat_rd_ptr_q[0]];
    assign w_dat_head_be    = w_owner_q ? dat_be_q[1][dat_rd_ptr_q[1]]
                                        : dat_be_q[0][dat_rd_ptr_q[0]];

    assign o_m_axi_wdata  = w_dat_head_data;
    assign o_m_axi_wstrb  = w_dat_head_be;
    assign o_m_axi_wlast  = (w_beats_rem_q == 2'd0);
    assign o_m_axi_wvalid = (hw_state_q == HW_ACTIVE) && w_w_pending_q && w_dat_head_valid;

    assign o_m_axi_bready = (hw_state_q == HW_ACTIVE) && w_b_pending_q;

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
    logic [chi_pkg::p_chi_resperr_w-1:0]out_rxdat_resperr_q [0:1];

    logic [1:0]                         out_rxsnp_flitv_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] out_rxsnp_txnid_q   [0:1];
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
    assign o_rn0_rxdat_resp     = chi_pkg::p_resp_uc;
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
    assign o_rn1_rxdat_resp     = chi_pkg::p_resp_uc;
    assign o_rn1_rxdat_resperr  = out_rxdat_resperr_q[1];

    assign o_rn0_rxsnp_flitpend = out_rxsnp_flitv_q[0];
    assign o_rn0_rxsnp_flitv    = out_rxsnp_flitv_q[0];
    assign o_rn0_rxsnp_srcid    = p_hnf_id;
    assign o_rn0_rxsnp_txnid    = out_rxsnp_txnid_q[0];
    assign o_rn0_rxsnp_opcode   = chi_pkg::p_snp_make_invalid;
    assign o_rn0_rxsnp_addr     = out_rxsnp_addr_q[0];
    assign o_rn0_rxsnp_rettosrc = 1'b0;

    assign o_rn1_rxsnp_flitpend = out_rxsnp_flitv_q[1];
    assign o_rn1_rxsnp_flitv    = out_rxsnp_flitv_q[1];
    assign o_rn1_rxsnp_srcid    = p_hnf_id;
    assign o_rn1_rxsnp_txnid    = out_rxsnp_txnid_q[1];
    assign o_rn1_rxsnp_opcode   = chi_pkg::p_snp_make_invalid;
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
            h_is_lr[rn]     = req_is_lr_q[rn][req_rd_ptr_q[rn]];
            h_is_sc[rn]     = req_is_sc_q[rn][req_rd_ptr_q[rn]];
            h_is_amord[rn]  = req_is_amord_q[rn][req_rd_ptr_q[rn]];
            h_is_amowr[rn]  = req_is_amowr_q[rn][req_rd_ptr_q[rn]];
            h_is_burst[rn]  = req_is_burst_q[rn][req_rd_ptr_q[rn]];
            h_snpattr[rn]   = req_snpattr_q[rn][req_rd_ptr_q[rn]];
            h_cacheable[rn] = req_cacheable_q[rn][req_rd_ptr_q[rn]];
        end
    end

    logic       w_busy;
    logic [1:0] rd_eligible;
    logic       rd_grant_valid;
    logic       rd_grant_rn;

    logic [1:0] wr_eligible;
    logic       wr_grant_valid;
    logic       wr_grant_rn;

    assign w_busy = (hw_state_q != HW_IDLE);

    // Flat equality-only hazard check (zero adders, zero magnitude comparators)
    logic [1:0] rd_w_hazard;
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic same_granule_active;
            logic same_line_active;
            logic same_granule_peer_wr;
            logic peer_wr_valid;
            logic peer;

            peer = ~rn[0];
            same_granule_active  = (h_addr[rn][p_addr_w-1:3] == w_granule_q);
            same_line_active     = (h_addr[rn][p_addr_w-1:6] == w_granule_q[p_addr_w-1:6]);
            peer_wr_valid        = h_valid[peer] && h_is_write[peer];
            same_granule_peer_wr = (h_addr[rn][p_addr_w-1:3] == h_addr[peer][p_addr_w-1:3]);

            rd_w_hazard[rn] =
                (w_busy && ((h_is_burst[rn] || w_is_burst_q) ? same_line_active
                                                             : same_granule_active)) ||
                (peer_wr_valid && same_granule_peer_wr);

            rd_eligible[rn] =
                h_valid[rn] && !h_is_write[rn] &&
                (!amo_active_q || (amo_owner_q == rn[0])) &&
                !rd_w_hazard[rn] &&
                (!h_is_lr[rn] || (!w_busy && !peer_wr_valid)) &&
                (!h_is_amord[rn] || (!amo_active_q && !w_busy && !peer_wr_valid));
        end
    end

    always_comb begin
        rd_grant_valid = 1'b0;
        rd_grant_rn    = 1'b0;
        if (!m_ar_valid_q && rslot_free_valid) begin
            case (rd_eligible)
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

    // Parallel pre-decoded granule matches (removes serial wr_grant_rn -> 29b cmp cone)
    logic [1:0] amo_granule_match;
    logic [1:0] resv_match [0:1];
    logic [1:0] wr_need_snoop;

    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic peer;
            peer = ~rn[0];
            amo_granule_match[rn] = (amo_granule_q == h_addr[rn][p_addr_w-1:3]);
            resv_match[rn][0]     = resv_valid_q[0] &&
                                    (resv_granule_q[0] == h_addr[rn][p_addr_w-1:3]);
            resv_match[rn][1]     = resv_valid_q[1] &&
                                    (resv_granule_q[1] == h_addr[rn][p_addr_w-1:3]);
            wr_need_snoop[rn]     = h_snpattr[rn] &&
                                    (!p_chi_enable_snoop_filter ||
                                     sf_present_q[peer][h_addr[rn][p_sf_msb:p_sf_lsb]]);
        end
    end

    // Write arbitration (checks AMO exclusion + CHI RXRSP/RXSNP credits)
    always_comb begin
        for (int rn = 0; rn < 2; rn++) begin
            logic amo_ok;
            logic cred_ok;
            logic peer;

            peer = ~rn[0];
            if (h_is_amowr[rn]) begin
                amo_ok = amo_active_q && (amo_owner_q == rn[0]) &&
                         amo_granule_match[rn];
            end else begin
                amo_ok = !amo_active_q || (amo_owner_q == rn[0]);
            end

            cred_ok = (rn_rxrsp_cred_q[rn] != 3'd0) &&
                      (!wr_need_snoop[rn] || (rn_rxsnp_cred_q[peer] != 3'd0));

            wr_eligible[rn] = h_valid[rn] && h_is_write[rn] && amo_ok && cred_ok;
        end
    end

    always_comb begin
        wr_grant_valid = 1'b0;
        wr_grant_rn    = 1'b0;
        if (hw_state_q == HW_IDLE) begin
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

    // Downstream M_AXI_R acceptance & RXDAT credit check
    logic r_resp_known;
    logic r_resp_owner;
    logic r_resp_cred_ok;
    logic m_r_fire;

    assign r_resp_known   = rslot_valid_q[i_m_axi_rid];
    assign r_resp_owner   = rslot_owner_q[i_m_axi_rid];
    assign r_resp_cred_ok = r_resp_owner ? (rn_rxdat_cred_q[1] != 3'd0)
                                         : (rn_rxdat_cred_q[0] != 3'd0);
    assign o_m_axi_rready = r_resp_known && r_resp_cred_ok;
    assign m_r_fire       = i_m_axi_rvalid && o_m_axi_rready;

    // Downstream M_AXI_W / M_AXI_B / drop-beat events
    logic m_aw_fire;
    logic m_w_fire;
    logic m_b_fire;
    logic drop_dat_fire;

    assign m_aw_fire     = o_m_axi_awvalid && i_m_axi_awready;
    assign m_w_fire      = o_m_axi_wvalid  && i_m_axi_wready;
    assign m_b_fire      = i_m_axi_bvalid  && o_m_axi_bready;
    assign drop_dat_fire = (hw_state_q == HW_DROP_DAT) && w_dat_head_valid;

    // Write completion (both M_AXI_B and peer SnpResp must be done)
    logic w_active_done;
    logic w_comp_send;

    assign w_active_done = (hw_state_q == HW_ACTIVE) &&
                           !w_aw_pending_q && !w_w_pending_q &&
                           !w_b_pending_q  && !w_snp_pending_q;
    assign w_comp_send   = w_active_done &&
                           (w_owner_q ? (rn_rxrsp_cred_q[1] != 3'd0)
                                      : (rn_rxrsp_cred_q[0] != 3'd0));

    // Exclusive SC check for granted write
    logic wr_grant_sc_ok;
    logic wr_grant_sc_fail;

    assign wr_grant_sc_ok   = wr_grant_rn ? resv_match[1][1] : resv_match[0][0];
    assign wr_grant_sc_fail = h_is_sc[wr_grant_rn] && !wr_grant_sc_ok;

    // Track per-RN CHI TX sends this cycle for credit updates
    logic [1:0] send_rxrsp;
    logic [1:0] send_rxdat;
    logic [1:0] send_rxsnp;
    logic [1:0] pop_req;
    logic [1:0] pop_dat;

    always_comb begin
        send_rxrsp = 2'b00;
        send_rxdat = 2'b00;
        send_rxsnp = 2'b00;
        pop_req    = 2'b00;
        pop_dat    = 2'b00;

        if (rd_grant_valid) begin
            pop_req[rd_grant_rn] = 1'b1;
        end
        if (wr_grant_valid) begin
            pop_req[wr_grant_rn]    = 1'b1;
            send_rxrsp[wr_grant_rn] = 1'b1;
            if (!wr_grant_sc_fail && wr_need_snoop[wr_grant_rn]) begin
                send_rxsnp[~wr_grant_rn] = 1'b1;
            end
        end
        if (w_comp_send) begin
            send_rxrsp[w_owner_q] = 1'b1;
        end
        if (m_r_fire) begin
            send_rxdat[r_resp_owner] = 1'b1;
        end
        if (m_w_fire || drop_dat_fire) begin
            pop_dat[w_owner_q] = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rn_txreq_lcrdv_q   <= 2'b00;
            rn_txrsp_lcrdv_q   <= 2'b00;
            rn_txdat_lcrdv_q   <= 2'b00;
            resv_valid_q       <= 2'b00;
            amo_active_q       <= 1'b0;
            sf_present_q[0] <= '0;
            sf_present_q[1] <= '0;
            amo_owner_q        <= 1'b0;
            amo_granule_q      <= '0;
            rslot_valid_q      <= '0;
            rslot_owner_q      <= '0;
            r_last_grant_q     <= 1'b1;

            m_ar_valid_q       <= 1'b0;
            m_ar_id_q          <= '0;
            m_ar_addr_q        <= '0;
            m_ar_len_q         <= 2'd0;
            m_ar_size_q        <= 3'd0;
            m_ar_cache_q       <= 4'd0;

            hw_state_q         <= HW_IDLE;
            w_last_grant_q     <= 1'b1;
            w_owner_q          <= 1'b0;
            w_txnid_q          <= '0;
            w_granule_q        <= '0;
            w_is_burst_q       <= 1'b0;
            w_beats_rem_q      <= 2'd0;
            w_exok_q           <= 1'b0;
            w_is_amo_q         <= 1'b0;
            w_aw_pending_q     <= 1'b0;
            w_w_pending_q      <= 1'b0;
            w_b_pending_q      <= 1'b0;
            w_snp_pending_q    <= 1'b0;
            w_bresp_err_q      <= 1'b0;

            m_aw_addr_q        <= '0;
            m_aw_len_q         <= 2'd0;
            m_aw_size_q        <= 3'd0;
            m_aw_cache_q       <= 4'd0;

            out_rxrsp_flitv_q  <= 2'b00;
            out_rxdat_flitv_q  <= 2'b00;
            out_rxsnp_flitv_q  <= 2'b00;

            for (int rn = 0; rn < 2; rn++) begin
                rn_rxrsp_cred_q[rn]   <= 3'd0;
                rn_rxdat_cred_q[rn]   <= 3'd0;
                rn_rxsnp_cred_q[rn]   <= 3'd0;
                rn_txreq_init_q[rn]   <= 3'd4;
                rn_txrsp_init_q[rn]   <= 3'd4;
                rn_txdat_init_q[rn]   <= 3'd4;
                req_valid_q[rn]       <= '0;
                req_wr_ptr_q[rn]      <= 2'd0;
                req_rd_ptr_q[rn]      <= 2'd0;
                dat_valid_q[rn]       <= '0;
                dat_wr_ptr_q[rn]      <= 2'd0;
                dat_rd_ptr_q[rn]      <= 2'd0;
                resv_granule_q[rn]    <= '0;
                out_rxrsp_txnid_q[rn]   <= '0;
                out_rxrsp_opcode_q[rn]  <= '0;
                out_rxrsp_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                out_rxrsp_dbid_q[rn]    <= '0;
                out_rxdat_txnid_q[rn]   <= '0;
                out_rxdat_data_q[rn]    <= '0;
                out_rxdat_dataid_q[rn]  <= 2'd0;
                out_rxdat_resperr_q[rn] <= chi_pkg::p_resperr_ok;
                out_rxsnp_txnid_q[rn]   <= '0;
                out_rxsnp_addr_q[rn]    <= '0;

                for (int e = 0; e < p_fifo_depth; e++) begin
                    req_txnid_q[rn][e]     <= '0;
                    req_addr_q[rn][e]      <= '0;
                    req_axi_len_q[rn][e]   <= 2'd0;
                    req_axi_size_q[rn][e]  <= 3'd0;
                    req_is_write_q[rn][e]  <= 1'b0;
                    req_is_lr_q[rn][e]     <= 1'b0;
                    req_is_sc_q[rn][e]     <= 1'b0;
                    req_is_amord_q[rn][e]  <= 1'b0;
                    req_is_amowr_q[rn][e]  <= 1'b0;
                    req_is_burst_q[rn][e]  <= 1'b0;
                    req_snpattr_q[rn][e]   <= 1'b0;
                    req_cacheable_q[rn][e] <= 1'b0;
                    dat_data_q[rn][e]      <= '0;
                    dat_be_q[rn][e]        <= '0;
                end
            end

            for (int s = 0; s < p_slot_cnt; s++) begin
                rslot_txnid_q[s] <= '0;
                rslot_beat_q[s]  <= 2'd0;
            end
        end else begin
            // Default: clear 1-cycle CHI FLITV pulses
            out_rxrsp_flitv_q <= 2'b00;
            out_rxdat_flitv_q <= 2'b00;
            out_rxsnp_flitv_q <= 2'b00;

            // -----------------------------------------------------------------
            // 1. Per-RN credit counters, LCRDV returns & input FIFOs
            // -----------------------------------------------------------------
            for (int rn = 0; rn < 2; rn++) begin
                rn_rxrsp_cred_q[rn] <= rn_rxrsp_cred_q[rn]
                                     + {2'd0, in_rxrsp_lcrdv[rn]}
                                     - {2'd0, send_rxrsp[rn]};
                rn_rxdat_cred_q[rn] <= rn_rxdat_cred_q[rn]
                                     + {2'd0, in_rxdat_lcrdv[rn]}
                                     - {2'd0, send_rxdat[rn]};
                rn_rxsnp_cred_q[rn] <= rn_rxsnp_cred_q[rn]
                                     + {2'd0, in_rxsnp_lcrdv[rn]}
                                     - {2'd0, send_rxsnp[rn]};

                if (rn_txreq_init_q[rn] != 3'd0) begin
                    rn_txreq_init_q[rn] <= rn_txreq_init_q[rn] - 3'd1;
                    rn_txreq_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txreq_lcrdv_q[rn] <= pop_req[rn];
                end

                if (rn_txrsp_init_q[rn] != 3'd0) begin
                    rn_txrsp_init_q[rn] <= rn_txrsp_init_q[rn] - 3'd1;
                    rn_txrsp_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txrsp_lcrdv_q[rn] <= in_rsp_flitv[rn];
                end

                if (rn_txdat_init_q[rn] != 3'd0) begin
                    rn_txdat_init_q[rn] <= rn_txdat_init_q[rn] - 3'd1;
                    rn_txdat_lcrdv_q[rn] <= 1'b1;
                end else begin
                    rn_txdat_lcrdv_q[rn] <= pop_dat[rn];
                end

                // Enqueue incoming TXREQ
                if (in_req_flitv[rn]) begin
                    req_valid_q[rn][req_wr_ptr_q[rn]]     <= 1'b1;
                    req_txnid_q[rn][req_wr_ptr_q[rn]]     <= in_req_txnid[rn];
                    req_addr_q[rn][req_wr_ptr_q[rn]]      <= in_req_addr[rn];
                    req_axi_len_q[rn][req_wr_ptr_q[rn]]   <= dec_axi_len[rn];
                    req_axi_size_q[rn][req_wr_ptr_q[rn]]  <= dec_axi_size[rn];
                    req_is_write_q[rn][req_wr_ptr_q[rn]]  <= dec_is_write[rn];
                    req_is_lr_q[rn][req_wr_ptr_q[rn]]     <= dec_is_lr[rn];
                    req_is_sc_q[rn][req_wr_ptr_q[rn]]     <= dec_is_sc[rn];
                    req_is_amord_q[rn][req_wr_ptr_q[rn]]  <= dec_is_amord[rn];
                    req_is_amowr_q[rn][req_wr_ptr_q[rn]]  <= dec_is_amowr[rn];
                    req_is_burst_q[rn][req_wr_ptr_q[rn]]  <= dec_is_burst[rn];
                    req_snpattr_q[rn][req_wr_ptr_q[rn]]   <= in_req_snpattr[rn];
                    req_cacheable_q[rn][req_wr_ptr_q[rn]] <= in_req_memattr[rn][2];
                    req_wr_ptr_q[rn]                      <= req_wr_ptr_q[rn] + 2'd1;
                end

                if (pop_req[rn]) begin
                    req_valid_q[rn][req_rd_ptr_q[rn]] <= 1'b0;
                    req_rd_ptr_q[rn]                  <= req_rd_ptr_q[rn] + 2'd1;
                end

                // Enqueue incoming TXDAT
                if (in_dat_flitv[rn]) begin
                    dat_valid_q[rn][dat_wr_ptr_q[rn]] <= 1'b1;
                    dat_data_q[rn][dat_wr_ptr_q[rn]]  <= in_dat_data[rn];
                    dat_be_q[rn][dat_wr_ptr_q[rn]]    <= in_dat_be[rn];
                    dat_wr_ptr_q[rn]                  <= dat_wr_ptr_q[rn] + 2'd1;
                end

                if (pop_dat[rn]) begin
                    dat_valid_q[rn][dat_rd_ptr_q[rn]] <= 1'b0;
                    dat_rd_ptr_q[rn]                  <= dat_rd_ptr_q[rn] + 2'd1;
                end
            end

            // -----------------------------------------------------------------
            // 2. Downstream M_AXI_AR & Read Slot Management
            // -----------------------------------------------------------------
            if (m_ar_valid_q && i_m_axi_arready) begin
                m_ar_valid_q <= 1'b0;
            end

            if (rd_grant_valid) begin
                rslot_valid_q[rslot_free_idx] <= 1'b1;
                rslot_owner_q[rslot_free_idx] <= rd_grant_rn;
                rslot_txnid_q[rslot_free_idx] <= h_txnid[rd_grant_rn];
                rslot_beat_q[rslot_free_idx]  <= 2'd0;
                r_last_grant_q                <= rd_grant_rn;

                m_ar_valid_q <= 1'b1;
                m_ar_id_q    <= rslot_free_idx;
                m_ar_addr_q  <= h_addr[rd_grant_rn];
                m_ar_len_q   <= h_axi_len[rd_grant_rn];
                m_ar_size_q  <= h_axi_size[rd_grant_rn];
                m_ar_cache_q <= h_cacheable[rd_grant_rn] ? 4'b0011 : 4'b0000;

                if (p_chi_enable_snoop_filter) begin
                    sf_present_q[rd_grant_rn][h_addr[rd_grant_rn][p_sf_msb:p_sf_lsb]] <= 1'b1;
                end
                if (h_is_lr[rd_grant_rn]) begin
                    resv_valid_q[rd_grant_rn]   <= 1'b1;
                    resv_granule_q[rd_grant_rn] <= h_addr[rd_grant_rn][p_addr_w-1:3];
                end
                if (h_is_amord[rd_grant_rn]) begin
                    amo_active_q  <= 1'b1;
                    amo_owner_q   <= rd_grant_rn;
                    amo_granule_q <= h_addr[rd_grant_rn][p_addr_w-1:3];
                end
            end

            // -----------------------------------------------------------------
            // 3. Downstream M_AXI_R -> CHI RXDAT (CompData)
            // -----------------------------------------------------------------
            if (m_r_fire) begin
                out_rxdat_flitv_q[r_resp_owner]   <= 1'b1;
                out_rxdat_txnid_q[r_resp_owner]   <= rslot_txnid_q[i_m_axi_rid];
                out_rxdat_data_q[r_resp_owner]    <= i_m_axi_rdata;
                out_rxdat_dataid_q[r_resp_owner]  <= rslot_beat_q[i_m_axi_rid];
                out_rxdat_resperr_q[r_resp_owner] <= (i_m_axi_rresp == 2'b00)
                                                     ? chi_pkg::p_resperr_ok
                                                     : chi_pkg::p_resperr_derr;
                if (i_m_axi_rlast) begin
                    rslot_valid_q[i_m_axi_rid] <= 1'b0;
                end else begin
                    rslot_beat_q[i_m_axi_rid] <= rslot_beat_q[i_m_axi_rid] + 2'd1;
                end
            end

            // -----------------------------------------------------------------
            // 4. Write + Snoop + Exclusive Monitor FSM
            // -----------------------------------------------------------------
            case (hw_state_q)
                HW_IDLE: begin
                    if (wr_grant_valid) begin
                        w_last_grant_q <= wr_grant_rn;
                        w_owner_q      <= wr_grant_rn;
                        w_txnid_q      <= h_txnid[wr_grant_rn];
                        w_granule_q    <= h_addr[wr_grant_rn][p_addr_w-1:3];
                        w_is_burst_q   <= h_is_burst[wr_grant_rn];
                        w_beats_rem_q  <= h_axi_len[wr_grant_rn];
                        w_is_amo_q     <= h_is_amowr[wr_grant_rn];
                        w_bresp_err_q  <= 1'b0;

                        if (wr_grant_sc_fail) begin
                            // Failed exclusive SC: return CompDBIDResp(OK), drop TXDAT
                            resv_valid_q[wr_grant_rn]        <= 1'b0;
                            out_rxrsp_flitv_q[wr_grant_rn]   <= 1'b1;
                            out_rxrsp_txnid_q[wr_grant_rn]   <= h_txnid[wr_grant_rn];
                            out_rxrsp_opcode_q[wr_grant_rn]  <= chi_pkg::p_rsp_comp_dbid_resp;
                            out_rxrsp_resperr_q[wr_grant_rn] <= chi_pkg::p_resperr_ok;
                            out_rxrsp_dbid_q[wr_grant_rn]    <= 4'd0;
                            hw_state_q                       <= HW_DROP_DAT;
                        end else begin
                            // Normal write, successful SC, or AMO write
                            w_exok_q       <= h_is_sc[wr_grant_rn] && wr_grant_sc_ok;
                            w_aw_pending_q <= 1'b1;
                            w_w_pending_q  <= 1'b1;
                            w_b_pending_q  <= 1'b1;
                            m_aw_addr_q    <= h_addr[wr_grant_rn];
                            m_aw_len_q     <= h_axi_len[wr_grant_rn];
                            m_aw_size_q    <= h_axi_size[wr_grant_rn];
                            m_aw_cache_q   <= h_cacheable[wr_grant_rn] ? 4'b0011 : 4'b0000;

                            // Clear writer reservation on SC & invalidate any matching granule
                            // using pre-computed parallel resv_match bits
                            if (h_is_sc[wr_grant_rn]) begin
                                resv_valid_q[wr_grant_rn] <= 1'b0;
                            end
                            if (wr_grant_rn ? resv_match[1][0] : resv_match[0][0]) begin
                                resv_valid_q[0] <= 1'b0;
                            end
                            if (wr_grant_rn ? resv_match[1][1] : resv_match[0][1]) begin
                                resv_valid_q[1] <= 1'b0;
                            end

                            // Send DBIDResp to writer
                            out_rxrsp_flitv_q[wr_grant_rn]   <= 1'b1;
                            out_rxrsp_txnid_q[wr_grant_rn]   <= h_txnid[wr_grant_rn];
                            out_rxrsp_opcode_q[wr_grant_rn]  <= chi_pkg::p_rsp_dbid_resp;
                            out_rxrsp_resperr_q[wr_grant_rn] <= chi_pkg::p_resperr_ok;
                            out_rxrsp_dbid_q[wr_grant_rn]    <= 4'd0;

                            // Dispatch SnpMakeInvalid to peer RN-F if coherent and not filtered
                            if (wr_need_snoop[wr_grant_rn]) begin
                                w_snp_pending_q                  <= 1'b1;
                                out_rxsnp_flitv_q[~wr_grant_rn]  <= 1'b1;
                                out_rxsnp_txnid_q[~wr_grant_rn]  <= 4'd1;
                                out_rxsnp_addr_q[~wr_grant_rn]   <= h_addr[wr_grant_rn];
                            end else begin
                                w_snp_pending_q <= 1'b0;
                            end

                            hw_state_q <= HW_ACTIVE;
                        end
                    end
                end

                HW_ACTIVE: begin
                    if (m_aw_fire) begin
                        w_aw_pending_q <= 1'b0;
                        if (p_chi_enable_snoop_filter) begin
                            sf_present_q[w_owner_q][m_aw_addr_q[p_sf_msb:p_sf_lsb]] <= 1'b1;
                        end
                    end
                    if (m_w_fire) begin
                        if (w_beats_rem_q == 2'd0) begin
                            w_w_pending_q <= 1'b0;
                        end else begin
                            w_beats_rem_q <= w_beats_rem_q - 2'd1;
                        end
                    end
                    if (m_b_fire) begin
                        w_b_pending_q <= 1'b0;
                        w_bresp_err_q <= (i_m_axi_bresp != 2'b00);
                    end
                    if (w_snp_pending_q && in_rsp_flitv[~w_owner_q]) begin
                        w_snp_pending_q <= 1'b0;
                    end
                    if (w_comp_send) begin
                        out_rxrsp_flitv_q[w_owner_q]   <= 1'b1;
                        out_rxrsp_txnid_q[w_owner_q]   <= w_txnid_q;
                        out_rxrsp_opcode_q[w_owner_q]  <= chi_pkg::p_rsp_comp;
                        out_rxrsp_resperr_q[w_owner_q] <= w_exok_q ? chi_pkg::p_resperr_exok
                                                        : (w_bresp_err_q ? chi_pkg::p_resperr_derr
                                                                         : chi_pkg::p_resperr_ok);
                        out_rxrsp_dbid_q[w_owner_q]    <= 4'd0;
                        if (w_is_amo_q) begin
                            amo_active_q <= 1'b0;
                        end
                        hw_state_q <= HW_IDLE;
                    end
                end

                HW_DROP_DAT: begin
                    if (drop_dat_fire) begin
                        if (w_beats_rem_q == 2'd0) begin
                            hw_state_q <= HW_IDLE;
                        end else begin
                            w_beats_rem_q <= w_beats_rem_q - 2'd1;
                        end
                    end
                end

                default: begin
                    hw_state_q <= HW_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
