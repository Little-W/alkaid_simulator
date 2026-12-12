`timescale 1 ns / 1 ps
`include "defines.svh"
`default_nettype none

// AMBA CHI (Issue E/F subset) RN-F to AXI4 + ATOP + Write-Back Snoop bridge.
//
// Connects one Alkaid hart's data AXI4 master (with RISC-V A-extension
// AWATOP/ARATOP sideband, optional private Write-Back DCache snoop steal port,
// and local LSU L0 hot-cache snoop-invalidate port) to a standard 6-channel
// AMBA CHI RN-F interface (TXREQ, TXRSP, TXDAT, RXRSP, RXDAT, RXSNP) with
// link-layer credit flow control (FLITPEND, FLITV, FLIT, LCRDV).
//
// Timing design:
//   * Zero combinational paths across CHI channel boundaries: all outgoing
//     FLITPEND, FLITV, FLIT, and LCRDV signals are driven directly from flops.
//   * 0-bubble AXI bypass paths for posted WriteBackFull BVALID, RXSNP->DCache,
//     and empty-FIFO RXDAT->RVALID keep latency minimal at <= 7 LUT6.
module chi_rnf_axi_bridge #(
    parameter int p_id_w      = 2,
    parameter int p_addr_w    = 32,
    parameter int p_data_w    = 32,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_node_id = chi_pkg::p_node_rn0,
    parameter logic [chi_pkg::p_chi_node_id_w-1:0] p_hnf_id  = chi_pkg::p_node_hnf,
    parameter bit p_enable_writeback = 1'b0
) (
    input  logic clk,
    input  logic rst_n,

    // -------------------------------------------------------------------------
    // Upstream AXI4 + ATOP slave port (from core_top M1_AXI)
    // -------------------------------------------------------------------------
    input  logic [p_id_w-1:0]           i_s_axi_awid,
    input  logic [p_addr_w-1:0]         i_s_axi_awaddr,
    input  logic [7:0]                  i_s_axi_awlen,
    input  logic [2:0]                  i_s_axi_awsize,
    input  logic [1:0]                  i_s_axi_awburst,
    input  logic                        i_s_axi_awlock,
    input  logic [3:0]                  i_s_axi_awcache,
    input  logic [2:0]                  i_s_axi_awprot,
    input  logic [3:0]                  i_s_axi_awqos,
    input  logic [`AMO_OP_WIDTH-1:0]    i_s_axi_awatop,
    input  logic                        i_s_axi_awvalid,
    output logic                        o_s_axi_awready,

    input  logic [p_data_w-1:0]         i_s_axi_wdata,
    input  logic [(p_data_w/8)-1:0]     i_s_axi_wstrb,
    input  logic                        i_s_axi_wlast,
    input  logic                        i_s_axi_wvalid,
    output logic                        o_s_axi_wready,

    output logic [p_id_w-1:0]           o_s_axi_bid,
    output logic [1:0]                  o_s_axi_bresp,
    output logic                        o_s_axi_bvalid,
    input  logic                        i_s_axi_bready,

    input  logic [p_id_w-1:0]           i_s_axi_arid,
    input  logic [p_addr_w-1:0]         i_s_axi_araddr,
    input  logic [7:0]                  i_s_axi_arlen,
    input  logic [2:0]                  i_s_axi_arsize,
    input  logic [1:0]                  i_s_axi_arburst,
    input  logic                        i_s_axi_arlock,
    input  logic [3:0]                  i_s_axi_arcache,
    input  logic [2:0]                  i_s_axi_arprot,
    input  logic [3:0]                  i_s_axi_arqos,
    input  logic [`AMO_OP_WIDTH-1:0]    i_s_axi_aratop,
    input  logic                        i_s_axi_arvalid,
    output logic                        o_s_axi_arready,

    output logic [p_id_w-1:0]           o_s_axi_rid,
    output logic [p_data_w-1:0]         o_s_axi_rdata,
    output logic [1:0]                  o_s_axi_rresp,
    output logic                        o_s_axi_rlast,
    output logic                        o_s_axi_rvalid,
    input  logic                        i_s_axi_rready,

    // CHI fill uniqueness sideband to private WB DCache (1=UC/Exclusive, 0=SC)
    output logic                        o_s_axi_r_unique,

    // Local LSU L0 hot-cache snoop invalidation port
    output logic                        o_snoop_invalidate_valid,
    output logic [p_addr_w-1:0]         o_snoop_invalidate_addr,

    // Private Write-Back DCache snoop steal port (used when p_enable_writeback=1)
    output logic                        o_dcache_snp_req_valid,
    output logic [p_addr_w-1:0]         o_dcache_snp_req_addr,
    output logic                        o_dcache_snp_req_is_unique,
    input  logic                        i_dcache_snp_req_ready,

    input  logic                        i_dcache_snp_rsp_valid,
    input  logic                        i_dcache_snp_rsp_has_data,
    input  logic [p_data_w-1:0]         i_dcache_snp_rsp_data,
    input  logic [chi_pkg::p_chi_resp_w-1:0] i_dcache_snp_rsp_resp,
    output logic                        o_dcache_snp_rsp_ready,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F TXREQ (RN-F -> HN-F)
    // -------------------------------------------------------------------------
    output logic                                    o_txreq_flitpend,
    output logic                                    o_txreq_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txreq_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txreq_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_txreq_txnid,
    output logic [chi_pkg::p_chi_req_op_w-1:0]      o_txreq_opcode,
    output logic [p_addr_w-1:0]                     o_txreq_addr,
    output logic [chi_pkg::p_chi_size_w-1:0]        o_txreq_size,
    output logic                                    o_txreq_excl,
    output logic [chi_pkg::p_chi_order_w-1:0]       o_txreq_order,
    output logic                                    o_txreq_snpattr,
    output logic [chi_pkg::p_chi_memattr_w-1:0]     o_txreq_memattr,
    output logic                                    o_txreq_expcompack,
    input  logic                                    i_txreq_lcrdv,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F TXRSP (RN-F -> HN-F)
    // -------------------------------------------------------------------------
    output logic                                    o_txrsp_flitpend,
    output logic                                    o_txrsp_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txrsp_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txrsp_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_txrsp_txnid,
    output logic [chi_pkg::p_chi_rsp_op_w-1:0]      o_txrsp_opcode,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_txrsp_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_txrsp_resperr,
    input  logic                                    i_txrsp_lcrdv,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F TXDAT (RN-F -> HN-F)
    // -------------------------------------------------------------------------
    output logic                                    o_txdat_flitpend,
    output logic                                    o_txdat_flitv,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txdat_srcid,
    output logic [chi_pkg::p_chi_node_id_w-1:0]     o_txdat_tgtid,
    output logic [chi_pkg::p_chi_txn_id_w-1:0]      o_txdat_txnid,
    output logic [chi_pkg::p_chi_dat_op_w-1:0]      o_txdat_opcode,
    output logic [p_data_w-1:0]                     o_txdat_data,
    output logic [(p_data_w/8)-1:0]                 o_txdat_be,
    output logic [chi_pkg::p_chi_dataid_w-1:0]      o_txdat_dataid,
    output logic [chi_pkg::p_chi_resp_w-1:0]        o_txdat_resp,
    output logic [chi_pkg::p_chi_resperr_w-1:0]     o_txdat_resperr,
    input  logic                                    i_txdat_lcrdv,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F RXRSP (HN-F -> RN-F)
    // -------------------------------------------------------------------------
    input  logic                                    i_rxrsp_flitpend,
    input  logic                                    i_rxrsp_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rxrsp_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rxrsp_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rxrsp_txnid,
    input  logic [chi_pkg::p_chi_rsp_op_w-1:0]      i_rxrsp_opcode,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rxrsp_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rxrsp_resperr,
    input  logic [chi_pkg::p_chi_dbid_w-1:0]        i_rxrsp_dbid,
    output logic                                    o_rxrsp_lcrdv,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F RXDAT (HN-F -> RN-F)
    // -------------------------------------------------------------------------
    input  logic                                    i_rxdat_flitpend,
    input  logic                                    i_rxdat_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rxdat_srcid,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rxdat_tgtid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rxdat_txnid,
    input  logic [chi_pkg::p_chi_dat_op_w-1:0]      i_rxdat_opcode,
    input  logic [p_data_w-1:0]                     i_rxdat_data,
    input  logic [(p_data_w/8)-1:0]                 i_rxdat_be,
    input  logic [chi_pkg::p_chi_dataid_w-1:0]      i_rxdat_dataid,
    input  logic [chi_pkg::p_chi_resp_w-1:0]        i_rxdat_resp,
    input  logic [chi_pkg::p_chi_resperr_w-1:0]     i_rxdat_resperr,
    output logic                                    o_rxdat_lcrdv,

    // -------------------------------------------------------------------------
    // AMBA CHI RN-F RXSNP (HN-F -> RN-F)
    // -------------------------------------------------------------------------
    input  logic                                    i_rxsnp_flitpend,
    input  logic                                    i_rxsnp_flitv,
    input  logic [chi_pkg::p_chi_node_id_w-1:0]     i_rxsnp_srcid,
    input  logic [chi_pkg::p_chi_txn_id_w-1:0]      i_rxsnp_txnid,
    input  logic [chi_pkg::p_chi_snp_op_w-1:0]      i_rxsnp_opcode,
    input  logic [p_addr_w-1:0]                     i_rxsnp_addr,
    input  logic                                    i_rxsnp_rettosrc,
    output logic                                    o_rxsnp_lcrdv
);

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam int p_strb_w       = p_data_w / 8;
    localparam logic [2:0] p_bus_size = (p_data_w == 64) ? 3'd3 : 3'd2;
    localparam int p_rslot_cnt    = 4;
    localparam int p_rdat_depth   = 4;
    localparam int p_wbuf_depth   = 4;

    localparam logic [3:0] p_qos_wb_or_ru    = 4'd1;
    localparam logic [3:0] p_qos_make_unique = 4'd2;

    // -------------------------------------------------------------------------
    // Intentionally unused AXI / CHI metadata inputs
    // -------------------------------------------------------------------------
    logic unused_signals;
    assign unused_signals = (&{1'b0,
        i_s_axi_awburst, i_s_axi_awlock, i_s_axi_awprot,
        i_s_axi_arburst, i_s_axi_arlock, i_s_axi_arprot,
        i_rxrsp_flitpend, i_rxrsp_srcid, i_rxrsp_tgtid, i_rxrsp_resp,
        i_rxdat_flitpend, i_rxdat_srcid, i_rxdat_tgtid, i_rxdat_opcode,
        i_rxdat_be, i_rxdat_dataid,
        i_rxsnp_flitpend, i_rxsnp_rettosrc,
        i_s_axi_awcache[3:2], i_s_axi_awcache[0],
        i_s_axi_arcache[3:2], i_s_axi_arcache[0],
        i_rxdat_txnid[3:2]
    });

    // -------------------------------------------------------------------------
    // CHI link-layer credit trackers
    // -------------------------------------------------------------------------
    logic [2:0] txreq_cred_q;
    logic [2:0] txrsp_cred_q;
    logic [2:0] txdat_cred_q;

    logic [2:0] rxrsp_init_q;
    logic [2:0] rxdat_init_q;
    logic [2:0] rxsnp_init_q;

    logic       rxrsp_lcrdv_q;
    logic       rxdat_lcrdv_q;
    logic       rxsnp_lcrdv_q;

    assign o_rxrsp_lcrdv = rxrsp_lcrdv_q;
    assign o_rxdat_lcrdv = rxdat_lcrdv_q;
    assign o_rxsnp_lcrdv = rxsnp_lcrdv_q;

    // -------------------------------------------------------------------------
    // Read transaction tracker (4 outstanding CHI reads per RN-F)
    // -------------------------------------------------------------------------
    logic [p_rslot_cnt-1:0] rslot_valid_q;
    logic [p_id_w-1:0]      rslot_orig_id_q [0:p_rslot_cnt-1];
    logic [1:0]             rslot_beats_q   [0:p_rslot_cnt-1];
    logic [1:0]             rslot_rcvd_q    [0:p_rslot_cnt-1];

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

    // Registered AXI AR staging buffer (decouples AR from CHI TXREQ)
    logic                     ar_buf_valid_q;
    logic [1:0]               ar_buf_slot_q;
    logic [p_addr_w-1:0]      ar_buf_addr_q;
    logic [2:0]               ar_buf_size_q;
    logic [chi_pkg::p_chi_req_op_w-1:0] ar_buf_opcode_q;
    logic                     ar_buf_excl_q;
    logic [1:0]               ar_buf_order_q;
    logic                     ar_buf_snpattr_q;
    logic [3:0]               ar_buf_memattr_q;

    // -------------------------------------------------------------------------
    // Write transaction tracker (1 active write, up to 4 W beats buffered)
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        W_IDLE       = 3'd0,
        W_SEND_REQ   = 3'd1,
        W_WAIT_RSP   = 3'd2,
        W_SEND_DAT   = 3'd3,
        W_WAIT_COMP  = 3'd4,
        W_SEND_B     = 3'd5
    } w_state_t;

    w_state_t                 w_state_q;
    logic [p_id_w-1:0]        w_orig_id_q;
    logic [p_addr_w-1:0]      w_addr_q;
    logic [2:0]               w_chi_size_q;
    logic [1:0]               w_beats_q;
    logic [chi_pkg::p_chi_req_op_w-1:0] w_opcode_q;
    logic                     w_excl_q;
    logic [1:0]               w_order_q;
    logic                     w_snpattr_q;
    logic [3:0]               w_memattr_q;
    logic                     w_is_wb_q;
    logic                     w_is_mkuniq_q;
    logic [chi_pkg::p_chi_dbid_w-1:0] w_dbid_q;
    logic                     w_comp_rcvd_q;
    logic [1:0]               w_bresp_q;

    // Write data beat buffer (4 entries)
    logic [p_data_w-1:0]      w_data_q [0:p_wbuf_depth-1];
    logic [p_strb_w-1:0]      w_strb_q [0:p_wbuf_depth-1];
    logic [2:0]               w_rcvd_cnt_q;
    logic [2:0]               w_sent_cnt_q;
    logic                     w_last_rcvd_q;

    // -------------------------------------------------------------------------
    // Registered CHI TXREQ output stage
    // -------------------------------------------------------------------------
    logic                               txreq_flitv_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] txreq_txnid_q;
    logic [chi_pkg::p_chi_req_op_w-1:0] txreq_opcode_q;
    logic [p_addr_w-1:0]                txreq_addr_q;
    logic [chi_pkg::p_chi_size_w-1:0]   txreq_size_q;
    logic                               txreq_excl_q;
    logic [chi_pkg::p_chi_order_w-1:0]  txreq_order_q;
    logic                               txreq_snpattr_q;
    logic [chi_pkg::p_chi_memattr_w-1:0] txreq_memattr_q;
    logic                               txreq_last_was_wr_q;

    assign o_txreq_flitpend   = txreq_flitv_q || ar_buf_valid_q || (w_state_q == W_SEND_REQ);
    assign o_txreq_flitv      = txreq_flitv_q;
    assign o_txreq_srcid      = p_node_id;
    assign o_txreq_tgtid      = p_hnf_id;
    assign o_txreq_txnid      = txreq_txnid_q;
    assign o_txreq_opcode     = txreq_opcode_q;
    assign o_txreq_addr       = txreq_addr_q;
    assign o_txreq_size       = txreq_size_q;
    assign o_txreq_excl       = txreq_excl_q;
    assign o_txreq_order      = txreq_order_q;
    assign o_txreq_snpattr    = txreq_snpattr_q;
    assign o_txreq_memattr    = txreq_memattr_q;
    assign o_txreq_expcompack = chi_pkg::p_chi_enable_compack;

    // -------------------------------------------------------------------------
    // Registered CHI TXDAT output stage (shared: write data + SnpRespData)
    // -------------------------------------------------------------------------
    logic                               txdat_flitv_q;
    logic [chi_pkg::p_chi_node_id_w-1:0] txdat_tgtid_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0] txdat_txnid_q;
    logic [chi_pkg::p_chi_dat_op_w-1:0] txdat_opcode_q;
    logic [p_data_w-1:0]                txdat_data_q;
    logic [p_strb_w-1:0]                txdat_be_q;
    logic [chi_pkg::p_chi_dataid_w-1:0] txdat_dataid_q;
    logic [chi_pkg::p_chi_resp_w-1:0]   txdat_resp_q;

    assign o_txdat_flitpend = txdat_flitv_q || (w_state_q == W_SEND_DAT) ||
                              (p_enable_writeback && i_dcache_snp_rsp_valid && i_dcache_snp_rsp_has_data);
    assign o_txdat_flitv    = txdat_flitv_q;
    assign o_txdat_srcid    = p_node_id;
    assign o_txdat_tgtid    = txdat_tgtid_q;
    assign o_txdat_txnid    = txdat_txnid_q;
    assign o_txdat_opcode   = txdat_opcode_q;
    assign o_txdat_data     = txdat_data_q;
    assign o_txdat_be       = txdat_be_q;
    assign o_txdat_dataid   = txdat_dataid_q;
    assign o_txdat_resp     = txdat_resp_q;
    assign o_txdat_resperr  = chi_pkg::p_resperr_ok;

    // -------------------------------------------------------------------------
    // Registered CHI RXSNP -> WB DCache / LSU L0 snoop -> TXRSP / TXDAT
    // -------------------------------------------------------------------------
    logic [3:0]                          snp_fifo_valid_q;
    logic [chi_pkg::p_chi_node_id_w-1:0] snp_fifo_srcid_q  [0:3];
    logic [chi_pkg::p_chi_txn_id_w-1:0]  snp_fifo_txnid_q  [0:3];
    logic [p_addr_w-1:0]                 snp_fifo_addr_q   [0:3];
    logic [3:0]                          snp_fifo_unique_q;
    logic [1:0]                          snp_wr_ptr_q;
    logic [1:0]                          snp_rd_ptr_q;

    // Active snoop waiting for WB DCache probe response
    logic                                snp_wait_rsp_q;
    logic [chi_pkg::p_chi_node_id_w-1:0] snp_act_srcid_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0]  snp_act_txnid_q;
    logic [p_addr_w-1:0]                 snp_act_addr_q;
    logic                                snp_act_unique_q;

    logic                                snoop_inv_valid_q;
    logic [p_addr_w-1:0]                 snoop_inv_addr_q;

    logic                                txrsp_flitv_q;
    logic [chi_pkg::p_chi_node_id_w-1:0] txrsp_tgtid_q;
    logic [chi_pkg::p_chi_txn_id_w-1:0]  txrsp_txnid_q;
    logic [chi_pkg::p_chi_resp_w-1:0]    txrsp_resp_q;

    assign o_snoop_invalidate_valid = snoop_inv_valid_q;
    assign o_snoop_invalidate_addr  = snoop_inv_addr_q;

    // 0-bubble RXSNP -> WB DCache direct bypass when FIFO is empty
    logic rxsnp_is_unique;
    logic snp_direct_bypass;
    logic snp_dcache_req_fire;
    assign rxsnp_is_unique     = (i_rxsnp_opcode != chi_pkg::p_snp_shared);
    assign snp_direct_bypass   = p_enable_writeback && i_rxsnp_flitv &&
                                 !snp_fifo_valid_q[snp_rd_ptr_q] && !snp_wait_rsp_q;
    assign o_dcache_snp_req_valid     = p_enable_writeback && !snp_wait_rsp_q &&
                                        (snp_fifo_valid_q[snp_rd_ptr_q] || i_rxsnp_flitv);
    assign o_dcache_snp_req_addr      = snp_fifo_valid_q[snp_rd_ptr_q]
                                        ? snp_fifo_addr_q[snp_rd_ptr_q] : i_rxsnp_addr;
    assign o_dcache_snp_req_is_unique = snp_fifo_valid_q[snp_rd_ptr_q]
                                        ? snp_fifo_unique_q[snp_rd_ptr_q] : rxsnp_is_unique;
    assign snp_dcache_req_fire        = o_dcache_snp_req_valid && i_dcache_snp_req_ready;

    assign o_txrsp_flitpend = txrsp_flitv_q || snp_fifo_valid_q[snp_rd_ptr_q] || snp_wait_rsp_q;
    assign o_txrsp_flitv    = txrsp_flitv_q;
    assign o_txrsp_srcid    = p_node_id;
    assign o_txrsp_tgtid    = txrsp_tgtid_q;
    assign o_txrsp_txnid    = txrsp_txnid_q;
    assign o_txrsp_opcode   = chi_pkg::p_rsp_snp_resp;
    assign o_txrsp_resp     = txrsp_resp_q;
    assign o_txrsp_resperr  = chi_pkg::p_resperr_ok;

    // -------------------------------------------------------------------------
    // Registered CHI RXDAT FIFO (4 entries) -> AXI R channel (with 0-bubble bypass)
    // -------------------------------------------------------------------------
    logic [p_rdat_depth-1:0]            rdat_valid_q;
    logic [1:0]                         rdat_slot_q   [0:p_rdat_depth-1];
    logic [p_data_w-1:0]                rdat_data_q   [0:p_rdat_depth-1];
    logic [1:0]                         rdat_rresp_q  [0:p_rdat_depth-1];
    logic [p_rdat_depth-1:0]            rdat_uniq_q;
    logic [1:0]                         rdat_wr_ptr_q;
    logic [1:0]                         rdat_rd_ptr_q;

    // -------------------------------------------------------------------------
    // Helper encodings for AXI -> CHI mapping
    // -------------------------------------------------------------------------
    logic [2:0]                         ar_chi_size;
    logic [chi_pkg::p_chi_req_op_w-1:0] ar_chi_opcode;
    logic                               ar_chi_excl;
    logic [1:0]                         ar_chi_order;

    always_comb begin
        if (i_s_axi_arlen == 8'd0) begin
            ar_chi_size = i_s_axi_arsize;
        end else if (i_s_axi_arlen == 8'd1) begin
            ar_chi_size = p_bus_size + 3'd1;
        end else begin
            ar_chi_size = p_bus_size + 3'd2;
        end

        if (i_s_axi_aratop == `AMO_OP_LR) begin
            ar_chi_opcode = chi_pkg::p_req_read_shared;
            ar_chi_excl   = 1'b1;
            ar_chi_order  = chi_pkg::p_order_none;
        end else if (i_s_axi_aratop >= `AMO_OP_SWAP) begin
            ar_chi_opcode = chi_pkg::p_req_read_unique;
            ar_chi_excl   = 1'b0;
            ar_chi_order  = chi_pkg::p_order_endpoint_order;
        end else if (p_enable_writeback && i_s_axi_arcache[1]) begin
            ar_chi_opcode = (i_s_axi_arqos == p_qos_wb_or_ru)
                            ? chi_pkg::p_req_read_unique
                            : chi_pkg::p_req_read_shared;
            ar_chi_excl   = 1'b0;
            ar_chi_order  = chi_pkg::p_order_none;
        end else if (i_s_axi_arcache[1]) begin
            ar_chi_opcode = chi_pkg::p_req_read_once;
            ar_chi_excl   = 1'b0;
            ar_chi_order  = chi_pkg::p_order_none;
        end else begin
            ar_chi_opcode = chi_pkg::p_req_read_no_snp;
            ar_chi_excl   = 1'b0;
            ar_chi_order  = chi_pkg::p_order_none;
        end
    end

    logic [2:0]                         aw_chi_size;
    logic [chi_pkg::p_chi_req_op_w-1:0] aw_chi_opcode;
    logic                               aw_chi_excl;
    logic [1:0]                         aw_chi_order;
    logic                               aw_is_wb;
    logic                               aw_is_mkuniq;

    always_comb begin
        aw_is_wb     = 1'b0;
        aw_is_mkuniq = 1'b0;

        if (i_s_axi_awlen == 8'd0) begin
            aw_chi_size = i_s_axi_awsize;
        end else if (i_s_axi_awlen == 8'd1) begin
            aw_chi_size = p_bus_size + 3'd1;
        end else begin
            aw_chi_size = p_bus_size + 3'd2;
        end

        if (i_s_axi_awatop == `AMO_OP_SC) begin
            aw_chi_opcode = chi_pkg::p_req_write_unique_ptl;
            aw_chi_excl   = 1'b1;
            aw_chi_order  = chi_pkg::p_order_none;
        end else if (i_s_axi_awatop >= `AMO_OP_SWAP) begin
            aw_chi_opcode = chi_pkg::p_req_write_unique_ptl;
            aw_chi_excl   = 1'b0;
            aw_chi_order  = chi_pkg::p_order_endpoint_order;
        end else if (p_enable_writeback && (i_s_axi_awqos == p_qos_wb_or_ru)) begin
            aw_chi_opcode = chi_pkg::p_req_write_back_full;
            aw_chi_excl   = 1'b0;
            aw_chi_order  = chi_pkg::p_order_none;
            aw_is_wb      = 1'b1;
        end else if (p_enable_writeback && (i_s_axi_awqos == p_qos_make_unique)) begin
            aw_chi_opcode = chi_pkg::p_req_make_unique;
            aw_chi_excl   = 1'b0;
            aw_chi_order  = chi_pkg::p_order_none;
            aw_is_mkuniq  = 1'b1;
        end else if (i_s_axi_awlen != 8'd0) begin
            aw_chi_opcode = chi_pkg::p_req_write_unique_full;
            aw_chi_excl   = 1'b0;
            aw_chi_order  = chi_pkg::p_order_none;
        end else begin
            aw_chi_opcode = chi_pkg::p_req_write_unique_ptl;
            aw_chi_excl   = 1'b0;
            aw_chi_order  = chi_pkg::p_order_none;
        end
    end

    // -------------------------------------------------------------------------
    // CHI TXDAT & TXRSP send conditions
    // -------------------------------------------------------------------------
    logic txdat_can_send;
    logic txrsp_can_send;
    logic txdat_send_snp;
    logic txrsp_send_snp;
    logic txdat_send_beat;
    logic txdat_last_beat;
    logic snp_done_pulse;

    assign txdat_can_send = (txdat_cred_q != 3'd0);
    assign txrsp_can_send = (txrsp_cred_q != 3'd0);

    // Snoop response priority on TXDAT over write beats (prevents deadlock!)
    assign txdat_send_snp = p_enable_writeback && snp_wait_rsp_q &&
                            i_dcache_snp_rsp_valid && i_dcache_snp_rsp_has_data &&
                            txdat_can_send;
    assign txrsp_send_snp = p_enable_writeback
                            ? (snp_wait_rsp_q && i_dcache_snp_rsp_valid &&
                               !i_dcache_snp_rsp_has_data && txrsp_can_send)
                            : (txrsp_can_send && snp_fifo_valid_q[snp_rd_ptr_q]);
    assign o_dcache_snp_rsp_ready = p_enable_writeback && snp_wait_rsp_q &&
                                    (i_dcache_snp_rsp_has_data ? txdat_can_send : txrsp_can_send);
    assign snp_done_pulse = txdat_send_snp || txrsp_send_snp;

    assign txdat_send_beat = (w_state_q == W_SEND_DAT) &&
                             !txdat_send_snp &&
                             txdat_can_send &&
                             (w_sent_cnt_q < w_rcvd_cnt_q);
    assign txdat_last_beat = (w_sent_cnt_q == {1'b0, w_beats_q});

    // -------------------------------------------------------------------------
    // Translate CHI RespErr to AXI RRESP / BRESP
    // -------------------------------------------------------------------------
    logic [1:0] rxrsp_bresp_dec;
    logic [1:0] rxdat_rresp_dec;

    always_comb begin
        rxrsp_bresp_dec = 2'b00;
        case (i_rxrsp_resperr)
            chi_pkg::p_resperr_ok:   rxrsp_bresp_dec = 2'b00;
            chi_pkg::p_resperr_exok: rxrsp_bresp_dec = 2'b01;
            default:                 rxrsp_bresp_dec = 2'b10;
        endcase
    end

    always_comb begin
        rxdat_rresp_dec = 2'b00;
        case (i_rxdat_resperr)
            chi_pkg::p_resperr_ok:   rxdat_rresp_dec = 2'b00;
            chi_pkg::p_resperr_exok: rxdat_rresp_dec = 2'b01;
            default:                 rxdat_rresp_dec = 2'b10;
        endcase
    end

    // -------------------------------------------------------------------------
    // AXI handshakes (with 0-bubble WB BVALID & empty-FIFO RXDAT RVALID bypass)
    // -------------------------------------------------------------------------
    logic ar_fire;
    logic aw_fire;
    logic w_fire;
    logic b_bypass_wb;
    logic b_fire;
    logic r_fire;

    assign o_s_axi_arready = !ar_buf_valid_q && rslot_free_valid;
    assign o_s_axi_awready = (w_state_q == W_IDLE);
    assign o_s_axi_wready  = !w_last_rcvd_q && (w_rcvd_cnt_q < 3'd4);

    assign ar_fire = i_s_axi_arvalid && o_s_axi_arready;
    assign aw_fire = i_s_axi_awvalid && o_s_axi_awready;
    assign w_fire  = i_s_axi_wvalid  && o_s_axi_wready;

    // 0-bubble posted WriteBackFull BVALID bypass on last TXDAT beat
    assign b_bypass_wb    = (w_state_q == W_SEND_DAT) && txdat_send_beat &&
                            txdat_last_beat && w_comp_rcvd_q;
    assign o_s_axi_bvalid = (w_state_q == W_SEND_B) || b_bypass_wb;
    assign o_s_axi_bid    = w_orig_id_q;
    assign o_s_axi_bresp  = w_bresp_q;
    assign b_fire         = o_s_axi_bvalid && i_s_axi_bready;

    // 0-bubble RXDAT -> S_AXI_RVALID direct bypass when FIFO is empty
    logic       rdat_head_valid;
    logic       rdat_direct_bypass;
    logic [1:0] rdat_eff_slot;
    logic       rdat_eff_last;

    assign rdat_head_valid    = rdat_valid_q[rdat_rd_ptr_q];
    assign rdat_direct_bypass = !rdat_head_valid && i_rxdat_flitv;
    assign rdat_eff_slot      = rdat_head_valid ? rdat_slot_q[rdat_rd_ptr_q] : i_rxdat_txnid[1:0];
    assign rdat_eff_last      = (rslot_rcvd_q[rdat_eff_slot] == rslot_beats_q[rdat_eff_slot]);

    assign o_s_axi_rvalid   = rdat_head_valid || i_rxdat_flitv;
    assign o_s_axi_rid      = rslot_orig_id_q[rdat_eff_slot];
    assign o_s_axi_rdata    = rdat_head_valid ? rdat_data_q[rdat_rd_ptr_q] : i_rxdat_data;
    assign o_s_axi_rresp    = rdat_head_valid ? rdat_rresp_q[rdat_rd_ptr_q] : rxdat_rresp_dec;
    assign o_s_axi_rlast    = rdat_eff_last;
    assign o_s_axi_r_unique = rdat_head_valid ? rdat_uniq_q[rdat_rd_ptr_q]
                                              : (i_rxdat_resp == chi_pkg::p_resp_uc);
    assign r_fire           = o_s_axi_rvalid && i_s_axi_rready;

    // -------------------------------------------------------------------------
    // CHI TXREQ arbitration between buffered AR and buffered AW
    // -------------------------------------------------------------------------
    logic txreq_can_send;
    logic txreq_send_rd;
    logic txreq_send_wr;

    assign txreq_can_send = (txreq_cred_q != 3'd0);

    always_comb begin
        txreq_send_rd = 1'b0;
        txreq_send_wr = 1'b0;
        if (txreq_can_send) begin
            if (ar_buf_valid_q && (w_state_q == W_SEND_REQ)) begin
                if (txreq_last_was_wr_q) begin
                    txreq_send_rd = 1'b1;
                end else begin
                    txreq_send_wr = 1'b1;
                end
            end else if (ar_buf_valid_q) begin
                txreq_send_rd = 1'b1;
            end else if (w_state_q == W_SEND_REQ) begin
                txreq_send_wr = 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            txreq_cred_q        <= 3'd0;
            txrsp_cred_q        <= 3'd0;
            txdat_cred_q        <= 3'd0;
            rxrsp_init_q        <= 3'd4;
            rxdat_init_q        <= 3'd4;
            rxsnp_init_q        <= 3'd4;
            rxrsp_lcrdv_q       <= 1'b0;
            rxdat_lcrdv_q       <= 1'b0;
            rxsnp_lcrdv_q       <= 1'b0;

            rslot_valid_q       <= '0;
            ar_buf_valid_q      <= 1'b0;
            ar_buf_slot_q       <= 2'd0;
            ar_buf_addr_q       <= '0;
            ar_buf_size_q       <= 3'd0;
            ar_buf_opcode_q     <= '0;
            ar_buf_excl_q       <= 1'b0;
            ar_buf_order_q      <= 2'b00;
            ar_buf_snpattr_q    <= 1'b0;
            ar_buf_memattr_q    <= 4'd0;

            w_state_q           <= W_IDLE;
            w_orig_id_q         <= '0;
            w_addr_q            <= '0;
            w_chi_size_q        <= 3'd0;
            w_beats_q           <= 2'd0;
            w_opcode_q          <= '0;
            w_excl_q            <= 1'b0;
            w_order_q           <= 2'b00;
            w_snpattr_q         <= 1'b0;
            w_memattr_q         <= 4'd0;
            w_is_wb_q           <= 1'b0;
            w_is_mkuniq_q       <= 1'b0;
            w_dbid_q            <= '0;
            w_comp_rcvd_q       <= 1'b0;
            w_bresp_q           <= 2'b00;
            w_rcvd_cnt_q        <= 3'd0;
            w_sent_cnt_q        <= 3'd0;
            w_last_rcvd_q       <= 1'b0;

            txreq_flitv_q       <= 1'b0;
            txreq_txnid_q       <= '0;
            txreq_opcode_q      <= '0;
            txreq_addr_q        <= '0;
            txreq_size_q        <= 3'd0;
            txreq_excl_q        <= 1'b0;
            txreq_order_q       <= 2'b00;
            txreq_snpattr_q     <= 1'b0;
            txreq_memattr_q     <= 4'd0;
            txreq_last_was_wr_q <= 1'b0;

            txdat_flitv_q       <= 1'b0;
            txdat_tgtid_q       <= p_hnf_id;
            txdat_txnid_q       <= '0;
            txdat_opcode_q      <= chi_pkg::p_dat_non_copyback_wr;
            txdat_data_q        <= '0;
            txdat_be_q          <= '0;
            txdat_dataid_q      <= 2'd0;
            txdat_resp_q        <= chi_pkg::p_resp_i;

            snp_fifo_valid_q    <= '0;
            snp_fifo_unique_q   <= '0;
            snp_wr_ptr_q        <= 2'd0;
            snp_rd_ptr_q        <= 2'd0;
            snp_wait_rsp_q      <= 1'b0;
            snp_act_srcid_q     <= p_hnf_id;
            snp_act_txnid_q     <= '0;
            snp_act_addr_q      <= '0;
            snp_act_unique_q    <= 1'b0;
            snoop_inv_valid_q   <= 1'b0;
            snoop_inv_addr_q    <= '0;

            txrsp_flitv_q       <= 1'b0;
            txrsp_tgtid_q       <= p_hnf_id;
            txrsp_txnid_q       <= '0;
            txrsp_resp_q        <= chi_pkg::p_resp_i;

            rdat_valid_q        <= '0;
            rdat_uniq_q         <= '0;
            rdat_wr_ptr_q       <= 2'd0;
            rdat_rd_ptr_q       <= 2'd0;

            for (int i = 0; i < p_rslot_cnt; i++) begin
                rslot_orig_id_q[i] <= '0;
                rslot_beats_q[i]   <= 2'd0;
                rslot_rcvd_q[i]    <= 2'd0;
            end
            for (int i = 0; i < p_wbuf_depth; i++) begin
                w_data_q[i] <= '0;
                w_strb_q[i] <= '0;
            end
            for (int i = 0; i < 4; i++) begin
                snp_fifo_srcid_q[i] <= '0;
                snp_fifo_txnid_q[i] <= '0;
                snp_fifo_addr_q[i]  <= '0;
                rdat_slot_q[i]      <= 2'd0;
                rdat_data_q[i]      <= '0;
                rdat_rresp_q[i]     <= 2'b00;
            end
        end else begin
            // -----------------------------------------------------------------
            // 1. CHI credit counters (TX)
            // -----------------------------------------------------------------
            txreq_cred_q <= txreq_cred_q + {2'd0, i_txreq_lcrdv} - {2'd0, (txreq_send_rd || txreq_send_wr)};
            txrsp_cred_q <= txrsp_cred_q + {2'd0, i_txrsp_lcrdv} - {2'd0, txrsp_send_snp};
            txdat_cred_q <= txdat_cred_q + {2'd0, i_txdat_lcrdv} - {2'd0, (txdat_send_beat || txdat_send_snp)};

            // -----------------------------------------------------------------
            // 2. CHI credit return (RX): init credits first, then on consume
            // -----------------------------------------------------------------
            if (rxrsp_init_q != 3'd0) begin
                rxrsp_init_q  <= rxrsp_init_q - 3'd1;
                rxrsp_lcrdv_q <= 1'b1;
            end else begin
                rxrsp_lcrdv_q <= i_rxrsp_flitv;
            end

            if (rxdat_init_q != 3'd0) begin
                rxdat_init_q  <= rxdat_init_q - 3'd1;
                rxdat_lcrdv_q <= 1'b1;
            end else begin
                rxdat_lcrdv_q <= r_fire;
            end

            if (rxsnp_init_q != 3'd0) begin
                rxsnp_init_q  <= rxsnp_init_q - 3'd1;
                rxsnp_lcrdv_q <= 1'b1;
            end else begin
                rxsnp_lcrdv_q <= snp_done_pulse;
            end

            // -----------------------------------------------------------------
            // 3. AXI AR capture & read slot allocation
            // -----------------------------------------------------------------
            if (ar_fire) begin
                rslot_valid_q[rslot_free_idx]   <= 1'b1;
                rslot_orig_id_q[rslot_free_idx] <= i_s_axi_arid;
                rslot_beats_q[rslot_free_idx]   <= i_s_axi_arlen[1:0];
                rslot_rcvd_q[rslot_free_idx]    <= 2'd0;

                ar_buf_valid_q   <= 1'b1;
                ar_buf_slot_q    <= rslot_free_idx;
                ar_buf_addr_q    <= i_s_axi_araddr;
                ar_buf_size_q    <= ar_chi_size;
                ar_buf_opcode_q  <= ar_chi_opcode;
                ar_buf_excl_q    <= ar_chi_excl;
                ar_buf_order_q   <= ar_chi_order;
                ar_buf_snpattr_q <= i_s_axi_arcache[1];
                ar_buf_memattr_q <= i_s_axi_arcache[1] ? chi_pkg::p_memattr_normal_wb
                                                       : chi_pkg::p_memattr_device_nre;
            end

            // -----------------------------------------------------------------
            // 4. AXI W data capture (can arrive before, with, or after AW)
            // -----------------------------------------------------------------
            if (w_fire) begin
                w_data_q[w_rcvd_cnt_q[1:0]] <= i_s_axi_wdata;
                w_strb_q[w_rcvd_cnt_q[1:0]] <= i_s_axi_wstrb;
                w_rcvd_cnt_q                <= w_rcvd_cnt_q + 3'd1;
                if (i_s_axi_wlast) begin
                    w_last_rcvd_q <= 1'b1;
                end
            end

            // -----------------------------------------------------------------
            // 5. CHI TXREQ emission (registered)
            // -----------------------------------------------------------------
            txreq_flitv_q <= 1'b0;
            if (txreq_send_rd) begin
                txreq_flitv_q       <= 1'b1;
                txreq_txnid_q       <= {2'b00, ar_buf_slot_q};
                txreq_opcode_q      <= ar_buf_opcode_q;
                txreq_addr_q        <= ar_buf_addr_q;
                txreq_size_q        <= ar_buf_size_q;
                txreq_excl_q        <= ar_buf_excl_q;
                txreq_order_q       <= ar_buf_order_q;
                txreq_snpattr_q     <= ar_buf_snpattr_q;
                txreq_memattr_q     <= ar_buf_memattr_q;
                txreq_last_was_wr_q <= 1'b0;
                ar_buf_valid_q      <= 1'b0;
            end else if (txreq_send_wr) begin
                txreq_flitv_q       <= 1'b1;
                txreq_txnid_q       <= 4'b1000;
                txreq_opcode_q      <= w_opcode_q;
                txreq_addr_q        <= w_addr_q;
                txreq_size_q        <= w_chi_size_q;
                txreq_excl_q        <= w_excl_q;
                txreq_order_q       <= w_order_q;
                txreq_snpattr_q     <= w_snpattr_q;
                txreq_memattr_q     <= w_memattr_q;
                txreq_last_was_wr_q <= 1'b1;
            end

            // -----------------------------------------------------------------
            // 6. CHI TXDAT emission (registered: SnpRespData or Write data)
            // -----------------------------------------------------------------
            txdat_flitv_q <= 1'b0;
            if (txdat_send_snp) begin
                txdat_flitv_q  <= 1'b1;
                txdat_tgtid_q  <= snp_act_srcid_q;
                txdat_txnid_q  <= snp_act_txnid_q;
                txdat_opcode_q <= chi_pkg::p_dat_snp_resp_data;
                txdat_data_q   <= i_dcache_snp_rsp_data;
                txdat_be_q     <= {p_strb_w{1'b1}};
                txdat_dataid_q <= 2'd0;
                txdat_resp_q   <= snp_act_unique_q ? chi_pkg::p_resp_ud_pd
                                                   : chi_pkg::p_resp_sc;
            end else if (txdat_send_beat) begin
                txdat_flitv_q  <= 1'b1;
                txdat_tgtid_q  <= p_hnf_id;
                txdat_txnid_q  <= w_dbid_q;
                txdat_opcode_q <= w_is_wb_q ? chi_pkg::p_dat_copyback_wr_data
                                            : chi_pkg::p_dat_non_copyback_wr;
                txdat_data_q   <= w_data_q[w_sent_cnt_q[1:0]];
                txdat_be_q     <= w_strb_q[w_sent_cnt_q[1:0]];
                txdat_dataid_q <= w_sent_cnt_q[1:0];
                txdat_resp_q   <= w_is_wb_q ? chi_pkg::p_resp_ud_pd
                                            : chi_pkg::p_resp_i;
                w_sent_cnt_q   <= w_sent_cnt_q + 3'd1;
            end

            // -----------------------------------------------------------------
            // 7. Write FSM (AXI AW -> CHI TXREQ -> RXRSP/TXDAT -> AXI B)
            // -----------------------------------------------------------------
            case (w_state_q)
                W_IDLE: begin
                    if (aw_fire) begin
                        w_orig_id_q   <= i_s_axi_awid;
                        w_addr_q      <= i_s_axi_awaddr;
                        w_chi_size_q  <= aw_chi_size;
                        w_beats_q     <= i_s_axi_awlen[1:0];
                        w_opcode_q    <= aw_chi_opcode;
                        w_excl_q      <= aw_chi_excl;
                        w_order_q     <= aw_chi_order;
                        w_snpattr_q   <= !aw_is_wb;
                        w_memattr_q   <= i_s_axi_awcache[1] ? chi_pkg::p_memattr_normal_wb
                                                            : chi_pkg::p_memattr_device_nre;
                        w_is_wb_q     <= aw_is_wb;
                        w_is_mkuniq_q <= aw_is_mkuniq;
                        w_comp_rcvd_q <= 1'b0;
                        w_bresp_q     <= 2'b00;
                        w_sent_cnt_q  <= 3'd0;
                        w_state_q     <= W_SEND_REQ;
                    end
                end

                W_SEND_REQ: begin
                    if (txreq_send_wr) begin
                        w_state_q <= W_WAIT_RSP;
                    end
                end

                W_WAIT_RSP: begin
                    if (i_rxrsp_flitv && (i_rxrsp_txnid == 4'b1000)) begin
                        if (i_rxrsp_opcode == chi_pkg::p_rsp_dbid_resp) begin
                            w_dbid_q  <= i_rxrsp_dbid;
                            w_state_q <= W_SEND_DAT;
                        end else if (i_rxrsp_opcode == chi_pkg::p_rsp_comp_dbid_resp) begin
                            w_dbid_q      <= i_rxrsp_dbid;
                            w_comp_rcvd_q <= 1'b1;
                            w_bresp_q     <= rxrsp_bresp_dec;
                            w_state_q     <= w_is_mkuniq_q ? W_SEND_B : W_SEND_DAT;
                        end else if (i_rxrsp_opcode == chi_pkg::p_rsp_comp) begin
                            w_comp_rcvd_q <= 1'b1;
                            w_bresp_q     <= rxrsp_bresp_dec;
                            w_state_q     <= W_SEND_B;
                        end
                    end
                end

                W_SEND_DAT: begin
                    if (i_rxrsp_flitv && (i_rxrsp_txnid == 4'b1000) &&
                        (i_rxrsp_opcode == chi_pkg::p_rsp_comp)) begin
                        w_comp_rcvd_q <= 1'b1;
                        w_bresp_q     <= rxrsp_bresp_dec;
                    end
                    if (txdat_send_beat && txdat_last_beat) begin
                        if (b_bypass_wb && i_s_axi_bready) begin
                            w_state_q     <= W_IDLE;
                            w_rcvd_cnt_q  <= 3'd0;
                            w_sent_cnt_q  <= 3'd0;
                            w_last_rcvd_q <= 1'b0;
                            w_comp_rcvd_q <= 1'b0;
                        end else if (w_comp_rcvd_q ||
                            (i_rxrsp_flitv && (i_rxrsp_txnid == 4'b1000) &&
                             (i_rxrsp_opcode == chi_pkg::p_rsp_comp))) begin
                            w_state_q <= W_SEND_B;
                        end else begin
                            w_state_q <= W_WAIT_COMP;
                        end
                    end
                end

                W_WAIT_COMP: begin
                    if (i_rxrsp_flitv && (i_rxrsp_txnid == 4'b1000) &&
                        (i_rxrsp_opcode == chi_pkg::p_rsp_comp)) begin
                        w_comp_rcvd_q <= 1'b1;
                        w_bresp_q     <= rxrsp_bresp_dec;
                        w_state_q     <= W_SEND_B;
                    end
                end

                W_SEND_B: begin
                    if (b_fire) begin
                        w_state_q     <= W_IDLE;
                        w_rcvd_cnt_q  <= 3'd0;
                        w_sent_cnt_q  <= 3'd0;
                        w_last_rcvd_q <= 1'b0;
                        w_comp_rcvd_q <= 1'b0;
                    end
                end

                default: begin
                    w_state_q <= W_IDLE;
                end
            endcase

            // -----------------------------------------------------------------
            // 8. CHI RXDAT reception -> AXI R FIFO (with 0-bubble empty bypass)
            // -----------------------------------------------------------------
            if (i_rxdat_flitv && !(rdat_direct_bypass && i_s_axi_rready)) begin
                rdat_valid_q[rdat_wr_ptr_q] <= 1'b1;
                rdat_slot_q[rdat_wr_ptr_q]  <= i_rxdat_txnid[1:0];
                rdat_data_q[rdat_wr_ptr_q]  <= i_rxdat_data;
                rdat_rresp_q[rdat_wr_ptr_q] <= rxdat_rresp_dec;
                rdat_uniq_q[rdat_wr_ptr_q]  <= (i_rxdat_resp == chi_pkg::p_resp_uc);
                rdat_wr_ptr_q               <= rdat_wr_ptr_q + 2'd1;
            end

            if (r_fire) begin
                if (rdat_head_valid) begin
                    rdat_valid_q[rdat_rd_ptr_q] <= 1'b0;
                    rdat_rd_ptr_q               <= rdat_rd_ptr_q + 2'd1;
                end
                if (rdat_eff_last) begin
                    rslot_valid_q[rdat_eff_slot] <= 1'b0;
                    rslot_rcvd_q[rdat_eff_slot]  <= 2'd0;
                end else begin
                    rslot_rcvd_q[rdat_eff_slot] <= rslot_rcvd_q[rdat_eff_slot] + 2'd1;
                end
            end

            // -----------------------------------------------------------------
            // 9. CHI RXSNP reception -> WB DCache / LSU L0 snoop -> TXRSP/TXDAT
            // -----------------------------------------------------------------
            // Back-invalidate LSU L0 hot-cache on WriteBackFull eviction to keep
            // chi_wb_dcache strictly inclusive of LSU L0 hot-cache.
            snoop_inv_valid_q <= p_enable_writeback && aw_fire && aw_is_wb;
            if (p_enable_writeback && aw_fire && aw_is_wb) begin
                snoop_inv_addr_q <= i_s_axi_awaddr;
            end

            if (i_rxsnp_flitv && !(snp_direct_bypass && i_dcache_snp_req_ready)) begin
                snp_fifo_valid_q[snp_wr_ptr_q]  <= 1'b1;
                snp_fifo_srcid_q[snp_wr_ptr_q]  <= i_rxsnp_srcid;
                snp_fifo_txnid_q[snp_wr_ptr_q]  <= i_rxsnp_txnid;
                snp_fifo_addr_q[snp_wr_ptr_q]   <= i_rxsnp_addr;
                snp_fifo_unique_q[snp_wr_ptr_q] <= rxsnp_is_unique;
                snp_wr_ptr_q                    <= snp_wr_ptr_q + 2'd1;
            end

            txrsp_flitv_q <= 1'b0;
            if (p_enable_writeback) begin
                if (snp_dcache_req_fire) begin
                    snp_wait_rsp_q <= 1'b1;
                    if (snp_fifo_valid_q[snp_rd_ptr_q]) begin
                        snp_act_srcid_q                <= snp_fifo_srcid_q[snp_rd_ptr_q];
                        snp_act_txnid_q                <= snp_fifo_txnid_q[snp_rd_ptr_q];
                        snp_act_addr_q                 <= snp_fifo_addr_q[snp_rd_ptr_q];
                        snp_act_unique_q               <= snp_fifo_unique_q[snp_rd_ptr_q];
                        snp_fifo_valid_q[snp_rd_ptr_q] <= 1'b0;
                        snp_rd_ptr_q                   <= snp_rd_ptr_q + 2'd1;
                    end else begin
                        snp_act_srcid_q  <= i_rxsnp_srcid;
                        snp_act_txnid_q  <= i_rxsnp_txnid;
                        snp_act_addr_q   <= i_rxsnp_addr;
                        snp_act_unique_q <= rxsnp_is_unique;
                    end
                end

                if (snp_done_pulse) begin
                    snp_wait_rsp_q <= 1'b0;
                    if (snp_act_unique_q) begin
                        snoop_inv_valid_q <= 1'b1;
                        snoop_inv_addr_q  <= snp_act_addr_q;
                    end
                    if (txrsp_send_snp) begin
                        txrsp_flitv_q <= 1'b1;
                        txrsp_tgtid_q <= snp_act_srcid_q;
                        txrsp_txnid_q <= snp_act_txnid_q;
                        txrsp_resp_q  <= i_dcache_snp_rsp_resp;
                    end
                end
            end else begin
                if (txrsp_send_snp) begin
                    snoop_inv_valid_q              <= 1'b1;
                    snoop_inv_addr_q               <= snp_fifo_addr_q[snp_rd_ptr_q];
                    txrsp_flitv_q                  <= 1'b1;
                    txrsp_tgtid_q                  <= snp_fifo_srcid_q[snp_rd_ptr_q];
                    txrsp_txnid_q                  <= snp_fifo_txnid_q[snp_rd_ptr_q];
                    txrsp_resp_q                   <= chi_pkg::p_resp_i;
                    snp_fifo_valid_q[snp_rd_ptr_q] <= 1'b0;
                    snp_rd_ptr_q                   <= snp_rd_ptr_q + 2'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire
