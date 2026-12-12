`timescale 1 ns / 1 ps
`default_nettype none

// AMBA CHI (Issue E/F Subset) protocol definitions for Alkaid dual-core
// RN-F <-> HN-F cache coherency fabric.
//
// Unused optional CHI features are explicitly parameterized as disabled so
// synthesis and protocol verification share one authoritative configuration.
package chi_pkg;
    /* verilator lint_off UNUSEDPARAM */

    // -------------------------------------------------------------------------
    // Feature configuration (disabled optional AMBA CHI features)
    // -------------------------------------------------------------------------
    localparam bit p_chi_enable_retry         = 1'b0;
    localparam bit p_chi_enable_dmt           = 1'b0;
    localparam bit p_chi_enable_dct           = 1'b0;
    localparam bit p_chi_enable_stash         = 1'b0;
    localparam bit p_chi_enable_compack       = 1'b0;
    localparam bit p_chi_enable_poison        = 1'b0;
    localparam bit p_chi_enable_writeback_snp = 1'b1;

    // -------------------------------------------------------------------------
    // Link-layer & flit field widths (AMBA CHI Issue E/F)
    // -------------------------------------------------------------------------
    localparam int p_chi_node_id_w = 7;
    localparam int p_chi_txn_id_w  = 4;
    localparam int p_chi_dbid_w    = 4;
    localparam int p_chi_req_op_w  = 7;
    localparam int p_chi_rsp_op_w  = 5;
    localparam int p_chi_dat_op_w  = 4;
    localparam int p_chi_snp_op_w  = 5;
    localparam int p_chi_size_w    = 3;
    localparam int p_chi_order_w   = 2;
    localparam int p_chi_memattr_w = 4;
    localparam int p_chi_resp_w    = 3;
    localparam int p_chi_resperr_w = 2;
    localparam int p_chi_dataid_w  = 2;

    // Default NodeIDs for dual-core RN-F nodes and single HN-F home node
    localparam logic [p_chi_node_id_w-1:0] p_node_rn0 = 7'd0;
    localparam logic [p_chi_node_id_w-1:0] p_node_rn1 = 7'd1;
    localparam logic [p_chi_node_id_w-1:0] p_node_hnf = 7'd16;

    // -------------------------------------------------------------------------
    // REQ channel opcodes (AMBA CHI Issue E/F Table 13-12)
    // -------------------------------------------------------------------------
    localparam logic [p_chi_req_op_w-1:0] p_req_read_shared        = 7'h01;
    localparam logic [p_chi_req_op_w-1:0] p_req_read_once          = 7'h03;
    localparam logic [p_chi_req_op_w-1:0] p_req_read_no_snp        = 7'h04;
    localparam logic [p_chi_req_op_w-1:0] p_req_read_unique        = 7'h07;
    localparam logic [p_chi_req_op_w-1:0] p_req_make_unique        = 7'h0C;
    localparam logic [p_chi_req_op_w-1:0] p_req_write_unique_ptl   = 7'h18;
    localparam logic [p_chi_req_op_w-1:0] p_req_write_unique_full  = 7'h19;
    localparam logic [p_chi_req_op_w-1:0] p_req_write_back_full    = 7'h1B;
    localparam logic [p_chi_req_op_w-1:0] p_req_write_no_snp_ptl   = 7'h1C;
    localparam logic [p_chi_req_op_w-1:0] p_req_write_no_snp_full  = 7'h1D;
    localparam logic [p_chi_req_op_w-1:0] p_req_atomic_load_add    = 7'h28;
    localparam logic [p_chi_req_op_w-1:0] p_req_atomic_swap        = 7'h30;

    // REQ Order field encodings
    localparam logic [p_chi_order_w-1:0] p_order_none              = 2'b00;
    localparam logic [p_chi_order_w-1:0] p_order_request_accepted  = 2'b01;
    localparam logic [p_chi_order_w-1:0] p_order_request_order     = 2'b10;
    localparam logic [p_chi_order_w-1:0] p_order_endpoint_order    = 2'b11;

    // -------------------------------------------------------------------------
    // RSP channel opcodes (AMBA CHI Issue E/F Table 13-14)
    // -------------------------------------------------------------------------
    localparam logic [p_chi_rsp_op_w-1:0] p_rsp_snp_resp           = 5'h01;
    localparam logic [p_chi_rsp_op_w-1:0] p_rsp_comp_ack           = 5'h02;
    localparam logic [p_chi_rsp_op_w-1:0] p_rsp_dbid_resp          = 5'h03;
    localparam logic [p_chi_rsp_op_w-1:0] p_rsp_comp               = 5'h04;
    localparam logic [p_chi_rsp_op_w-1:0] p_rsp_comp_dbid_resp     = 5'h05;

    // -------------------------------------------------------------------------
    // DAT channel opcodes (AMBA CHI Issue E/F Table 13-15)
    // -------------------------------------------------------------------------
    localparam logic [p_chi_dat_op_w-1:0] p_dat_snp_resp_data      = 4'h1;
    localparam logic [p_chi_dat_op_w-1:0] p_dat_copyback_wr_data   = 4'h2;
    localparam logic [p_chi_dat_op_w-1:0] p_dat_non_copyback_wr    = 4'h3;
    localparam logic [p_chi_dat_op_w-1:0] p_dat_comp_data          = 4'h4;

    // -------------------------------------------------------------------------
    // SNP channel opcodes (AMBA CHI Issue E/F Table 13-13)
    // -------------------------------------------------------------------------
    localparam logic [p_chi_snp_op_w-1:0] p_snp_shared             = 5'h01;
    localparam logic [p_chi_snp_op_w-1:0] p_snp_unique             = 5'h07;
    localparam logic [p_chi_snp_op_w-1:0] p_snp_make_invalid       = 5'h0D;

    // -------------------------------------------------------------------------
    // Resp (Cache State) & RespErr encodings
    // -------------------------------------------------------------------------
    localparam logic [p_chi_resp_w-1:0] p_resp_i                   = 3'b000;
    localparam logic [p_chi_resp_w-1:0] p_resp_sc                  = 3'b001;
    localparam logic [p_chi_resp_w-1:0] p_resp_uc                  = 3'b010;
    localparam logic [p_chi_resp_w-1:0] p_resp_ud_pd               = 3'b110;

    localparam logic [p_chi_resperr_w-1:0] p_resperr_ok            = 2'b00;
    localparam logic [p_chi_resperr_w-1:0] p_resperr_exok          = 2'b01;
    localparam logic [p_chi_resperr_w-1:0] p_resperr_derr          = 2'b10;
    localparam logic [p_chi_resperr_w-1:0] p_resperr_nderr         = 2'b11;

    // -------------------------------------------------------------------------
    // MemAttr helpers: {Allocate, Cacheable, Device, EWA}
    // -------------------------------------------------------------------------
    localparam logic [p_chi_memattr_w-1:0] p_memattr_normal_wb     = 4'b1101;
    localparam logic [p_chi_memattr_w-1:0] p_memattr_device_nre    = 4'b0010;

    /* verilator lint_on UNUSEDPARAM */
endpackage

`default_nettype wire
