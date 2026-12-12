`timescale 1ns/1ps
`include "defines.svh"

// Directed AMBA CHI (Issue E/F subset) dual-core coherency & protocol testbench.
// Instantiates two chi_rnf_axi_bridge nodes (Hart 0 / Hart 1) connected via
// standard 6-channel CHI links to chi_hnf_coherency_hub and a behavioral AXI4
// memory slave.
module chi_dual_coherency_tb;
    localparam int ID_WIDTH   = 2;
    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;
    localparam int STRB_WIDTH = DATA_WIDTH / 8;

    logic clk;
    logic rst_n;

    // Hart 0 & Hart 1 AXI4 + ATOP stimulus
    logic [ID_WIDTH-1:0]   s0_awid, s1_awid;
    logic [ADDR_WIDTH-1:0] s0_awaddr, s1_awaddr;
    logic [7:0]            s0_awlen, s1_awlen;
    logic [2:0]            s0_awsize, s1_awsize;
    logic [1:0]            s0_awburst, s1_awburst;
    logic                  s0_awlock, s1_awlock;
    logic [3:0]            s0_awcache, s1_awcache;
    logic [2:0]            s0_awprot, s1_awprot;
    logic [3:0]            s0_awqos, s1_awqos;
    logic [`AMO_OP_WIDTH-1:0] s0_awatop, s1_awatop;
    logic                  s0_awvalid, s1_awvalid;
    wire                   s0_awready, s1_awready;

    logic [DATA_WIDTH-1:0] s0_wdata, s1_wdata;
    logic [STRB_WIDTH-1:0] s0_wstrb, s1_wstrb;
    logic                  s0_wlast, s1_wlast;
    logic                  s0_wvalid, s1_wvalid;
    wire                   s0_wready, s1_wready;

    wire [ID_WIDTH-1:0]    s0_bid, s1_bid;
    wire [1:0]             s0_bresp, s1_bresp;
    wire                   s0_bvalid, s1_bvalid;
    logic                  s0_bready, s1_bready;

    logic [ID_WIDTH-1:0]   s0_arid, s1_arid;
    logic [ADDR_WIDTH-1:0] s0_araddr, s1_araddr;
    logic [7:0]            s0_arlen, s1_arlen;
    logic [2:0]            s0_arsize, s1_arsize;
    logic [1:0]            s0_arburst, s1_arburst;
    logic                  s0_arlock, s1_arlock;
    logic [3:0]            s0_arcache, s1_arcache;
    logic [2:0]            s0_arprot, s1_arprot;
    logic [3:0]            s0_arqos, s1_arqos;
    logic [`AMO_OP_WIDTH-1:0] s0_aratop, s1_aratop;
    logic                  s0_arvalid, s1_arvalid;
    wire                   s0_arready, s1_arready;

    wire [ID_WIDTH-1:0]    s0_rid, s1_rid;
    wire [DATA_WIDTH-1:0]  s0_rdata, s1_rdata;
    wire [1:0]             s0_rresp, s1_rresp;
    wire                   s0_rlast, s1_rlast;
    wire                   s0_rvalid, s1_rvalid;
    logic                  s0_rready, s1_rready;

    wire                   s0_snoop_valid, s1_snoop_valid;
    wire [ADDR_WIDTH-1:0]  s0_snoop_addr,  s1_snoop_addr;

    // 6-channel CHI wires (RN0 & RN1)
    wire rn0_txreq_flitpend, rn0_txreq_flitv, rn0_txreq_excl, rn0_txreq_snpattr, rn0_txreq_expcompack, rn0_txreq_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_txreq_srcid, rn0_txreq_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_txreq_txnid;
    wire [chi_pkg::p_chi_req_op_w-1:0]  rn0_txreq_opcode;
    wire [ADDR_WIDTH-1:0]               rn0_txreq_addr;
    wire [chi_pkg::p_chi_size_w-1:0]    rn0_txreq_size;
    wire [chi_pkg::p_chi_order_w-1:0]   rn0_txreq_order;
    wire [chi_pkg::p_chi_memattr_w-1:0] rn0_txreq_memattr;

    wire rn0_txrsp_flitpend, rn0_txrsp_flitv, rn0_txrsp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_txrsp_srcid, rn0_txrsp_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_txrsp_txnid;
    wire [chi_pkg::p_chi_rsp_op_w-1:0]  rn0_txrsp_opcode;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn0_txrsp_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn0_txrsp_resperr;

    wire rn0_txdat_flitpend, rn0_txdat_flitv, rn0_txdat_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_txdat_srcid, rn0_txdat_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_txdat_txnid;
    wire [chi_pkg::p_chi_dat_op_w-1:0]  rn0_txdat_opcode;
    wire [DATA_WIDTH-1:0]               rn0_txdat_data;
    wire [STRB_WIDTH-1:0]               rn0_txdat_be;
    wire [chi_pkg::p_chi_dataid_w-1:0]  rn0_txdat_dataid;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn0_txdat_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn0_txdat_resperr;

    wire rn0_rxrsp_flitpend, rn0_rxrsp_flitv, rn0_rxrsp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_rxrsp_srcid, rn0_rxrsp_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_rxrsp_txnid;
    wire [chi_pkg::p_chi_rsp_op_w-1:0]  rn0_rxrsp_opcode;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn0_rxrsp_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn0_rxrsp_resperr;
    wire [chi_pkg::p_chi_dbid_w-1:0]    rn0_rxrsp_dbid;

    wire rn0_rxdat_flitpend, rn0_rxdat_flitv, rn0_rxdat_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_rxdat_srcid, rn0_rxdat_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_rxdat_txnid;
    wire [chi_pkg::p_chi_dat_op_w-1:0]  rn0_rxdat_opcode;
    wire [DATA_WIDTH-1:0]               rn0_rxdat_data;
    wire [STRB_WIDTH-1:0]               rn0_rxdat_be;
    wire [chi_pkg::p_chi_dataid_w-1:0]  rn0_rxdat_dataid;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn0_rxdat_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn0_rxdat_resperr;

    wire rn0_rxsnp_flitpend, rn0_rxsnp_flitv, rn0_rxsnp_rettosrc, rn0_rxsnp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn0_rxsnp_srcid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn0_rxsnp_txnid;
    wire [chi_pkg::p_chi_snp_op_w-1:0]  rn0_rxsnp_opcode;
    wire [ADDR_WIDTH-1:0]               rn0_rxsnp_addr;

    wire rn1_txreq_flitpend, rn1_txreq_flitv, rn1_txreq_excl, rn1_txreq_snpattr, rn1_txreq_expcompack, rn1_txreq_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_txreq_srcid, rn1_txreq_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_txreq_txnid;
    wire [chi_pkg::p_chi_req_op_w-1:0]  rn1_txreq_opcode;
    wire [ADDR_WIDTH-1:0]               rn1_txreq_addr;
    wire [chi_pkg::p_chi_size_w-1:0]    rn1_txreq_size;
    wire [chi_pkg::p_chi_order_w-1:0]   rn1_txreq_order;
    wire [chi_pkg::p_chi_memattr_w-1:0] rn1_txreq_memattr;

    wire rn1_txrsp_flitpend, rn1_txrsp_flitv, rn1_txrsp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_txrsp_srcid, rn1_txrsp_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_txrsp_txnid;
    wire [chi_pkg::p_chi_rsp_op_w-1:0]  rn1_txrsp_opcode;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn1_txrsp_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn1_txrsp_resperr;

    wire rn1_txdat_flitpend, rn1_txdat_flitv, rn1_txdat_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_txdat_srcid, rn1_txdat_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_txdat_txnid;
    wire [chi_pkg::p_chi_dat_op_w-1:0]  rn1_txdat_opcode;
    wire [DATA_WIDTH-1:0]               rn1_txdat_data;
    wire [STRB_WIDTH-1:0]               rn1_txdat_be;
    wire [chi_pkg::p_chi_dataid_w-1:0]  rn1_txdat_dataid;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn1_txdat_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn1_txdat_resperr;

    wire rn1_rxrsp_flitpend, rn1_rxrsp_flitv, rn1_rxrsp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_rxrsp_srcid, rn1_rxrsp_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_rxrsp_txnid;
    wire [chi_pkg::p_chi_rsp_op_w-1:0]  rn1_rxrsp_opcode;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn1_rxrsp_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn1_rxrsp_resperr;
    wire [chi_pkg::p_chi_dbid_w-1:0]    rn1_rxrsp_dbid;

    wire rn1_rxdat_flitpend, rn1_rxdat_flitv, rn1_rxdat_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_rxdat_srcid, rn1_rxdat_tgtid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_rxdat_txnid;
    wire [chi_pkg::p_chi_dat_op_w-1:0]  rn1_rxdat_opcode;
    wire [DATA_WIDTH-1:0]               rn1_rxdat_data;
    wire [STRB_WIDTH-1:0]               rn1_rxdat_be;
    wire [chi_pkg::p_chi_dataid_w-1:0]  rn1_rxdat_dataid;
    wire [chi_pkg::p_chi_resp_w-1:0]    rn1_rxdat_resp;
    wire [chi_pkg::p_chi_resperr_w-1:0] rn1_rxdat_resperr;

    wire rn1_rxsnp_flitpend, rn1_rxsnp_flitv, rn1_rxsnp_rettosrc, rn1_rxsnp_lcrdv;
    wire [chi_pkg::p_chi_node_id_w-1:0] rn1_rxsnp_srcid;
    wire [chi_pkg::p_chi_txn_id_w-1:0]  rn1_rxsnp_txnid;
    wire [chi_pkg::p_chi_snp_op_w-1:0]  rn1_rxsnp_opcode;
    wire [ADDR_WIDTH-1:0]               rn1_rxsnp_addr;

    // Downstream AXI4 signals
    wire [ID_WIDTH-1:0]   m_awid;
    wire [ADDR_WIDTH-1:0] m_awaddr;
    wire [7:0]            m_awlen;
    wire [2:0]            m_awsize;
    wire [1:0]            m_awburst;
    wire                  m_awlock;
    wire [3:0]            m_awcache;
    wire [2:0]            m_awprot;
    wire [3:0]            m_awqos;
    wire                  m_awvalid;
    logic                 m_awready;

    wire [DATA_WIDTH-1:0] m_wdata;
    wire [STRB_WIDTH-1:0] m_wstrb;
    wire                  m_wlast;
    wire                  m_wvalid;
    logic                 m_wready;

    logic [ID_WIDTH-1:0]  m_bid;
    logic [1:0]           m_bresp;
    logic                 m_bvalid;
    wire                  m_bready;

    wire [ID_WIDTH-1:0]   m_arid;
    wire [ADDR_WIDTH-1:0] m_araddr;
    wire [7:0]            m_arlen;
    wire [2:0]            m_arsize;
    wire [1:0]            m_arburst;
    wire                  m_arlock;
    wire [3:0]            m_arcache;
    wire [2:0]            m_arprot;
    wire [3:0]            m_arqos;
    wire                  m_arvalid;
    logic                 m_arready;

    logic [ID_WIDTH-1:0]  m_rid;
    logic [DATA_WIDTH-1:0]m_rdata;
    logic [1:0]           m_rresp;
    logic                 m_rlast;
    logic                 m_rvalid;
    wire                  m_rready;

    chi_rnf_axi_bridge #(
        .p_id_w(ID_WIDTH), .p_addr_w(ADDR_WIDTH), .p_data_w(DATA_WIDTH),
        .p_node_id(chi_pkg::p_node_rn0), .p_hnf_id(chi_pkg::p_node_hnf)
    ) u_rn0 (
        .clk(clk), .rst_n(rst_n),
        .i_s_axi_awid(s0_awid), .i_s_axi_awaddr(s0_awaddr), .i_s_axi_awlen(s0_awlen),
        .i_s_axi_awsize(s0_awsize), .i_s_axi_awburst(s0_awburst), .i_s_axi_awlock(s0_awlock),
        .i_s_axi_awcache(s0_awcache), .i_s_axi_awprot(s0_awprot), .i_s_axi_awqos(s0_awqos),
        .i_s_axi_awatop(s0_awatop), .i_s_axi_awvalid(s0_awvalid), .o_s_axi_awready(s0_awready),
        .i_s_axi_wdata(s0_wdata), .i_s_axi_wstrb(s0_wstrb), .i_s_axi_wlast(s0_wlast),
        .i_s_axi_wvalid(s0_wvalid), .o_s_axi_wready(s0_wready),
        .o_s_axi_bid(s0_bid), .o_s_axi_bresp(s0_bresp), .o_s_axi_bvalid(s0_bvalid), .i_s_axi_bready(s0_bready),
        .i_s_axi_arid(s0_arid), .i_s_axi_araddr(s0_araddr), .i_s_axi_arlen(s0_arlen),
        .i_s_axi_arsize(s0_arsize), .i_s_axi_arburst(s0_arburst), .i_s_axi_arlock(s0_arlock),
        .i_s_axi_arcache(s0_arcache), .i_s_axi_arprot(s0_arprot), .i_s_axi_arqos(s0_arqos),
        .i_s_axi_aratop(s0_aratop), .i_s_axi_arvalid(s0_arvalid), .o_s_axi_arready(s0_arready),
        .o_s_axi_rid(s0_rid), .o_s_axi_rdata(s0_rdata), .o_s_axi_rresp(s0_rresp),
        .o_s_axi_rlast(s0_rlast), .o_s_axi_rvalid(s0_rvalid), .i_s_axi_rready(s0_rready),
        .o_s_axi_r_unique(),
        .o_snoop_invalidate_valid(s0_snoop_valid), .o_snoop_invalidate_addr(s0_snoop_addr),
        .o_dcache_snp_req_valid(), .o_dcache_snp_req_addr(), .o_dcache_snp_req_is_unique(),
        .i_dcache_snp_req_ready(1'b1),
        .i_dcache_snp_rsp_valid(1'b0), .i_dcache_snp_rsp_has_data(1'b0),
        .i_dcache_snp_rsp_data('0), .i_dcache_snp_rsp_resp('0),
        .o_dcache_snp_rsp_ready(),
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
        .o_txrsp_resp(rn0_txrsp_resp), .o_txrsp_resperr(rn0_txrsp_resperr), .i_txrsp_lcrdv(rn0_txrsp_lcrdv),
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
        .p_id_w(ID_WIDTH), .p_addr_w(ADDR_WIDTH), .p_data_w(DATA_WIDTH),
        .p_node_id(chi_pkg::p_node_rn1), .p_hnf_id(chi_pkg::p_node_hnf)
    ) u_rn1 (
        .clk(clk), .rst_n(rst_n),
        .i_s_axi_awid(s1_awid), .i_s_axi_awaddr(s1_awaddr), .i_s_axi_awlen(s1_awlen),
        .i_s_axi_awsize(s1_awsize), .i_s_axi_awburst(s1_awburst), .i_s_axi_awlock(s1_awlock),
        .i_s_axi_awcache(s1_awcache), .i_s_axi_awprot(s1_awprot), .i_s_axi_awqos(s1_awqos),
        .i_s_axi_awatop(s1_awatop), .i_s_axi_awvalid(s1_awvalid), .o_s_axi_awready(s1_awready),
        .i_s_axi_wdata(s1_wdata), .i_s_axi_wstrb(s1_wstrb), .i_s_axi_wlast(s1_wlast),
        .i_s_axi_wvalid(s1_wvalid), .o_s_axi_wready(s1_wready),
        .o_s_axi_bid(s1_bid), .o_s_axi_bresp(s1_bresp), .o_s_axi_bvalid(s1_bvalid), .i_s_axi_bready(s1_bready),
        .i_s_axi_arid(s1_arid), .i_s_axi_araddr(s1_araddr), .i_s_axi_arlen(s1_arlen),
        .i_s_axi_arsize(s1_arsize), .i_s_axi_arburst(s1_arburst), .i_s_axi_arlock(s1_arlock),
        .i_s_axi_arcache(s1_arcache), .i_s_axi_arprot(s1_arprot), .i_s_axi_arqos(s1_arqos),
        .i_s_axi_aratop(s1_aratop), .i_s_axi_arvalid(s1_arvalid), .o_s_axi_arready(s1_arready),
        .o_s_axi_rid(s1_rid), .o_s_axi_rdata(s1_rdata), .o_s_axi_rresp(s1_rresp),
        .o_s_axi_rlast(s1_rlast), .o_s_axi_rvalid(s1_rvalid), .i_s_axi_rready(s1_rready),
        .o_s_axi_r_unique(),
        .o_snoop_invalidate_valid(s1_snoop_valid), .o_snoop_invalidate_addr(s1_snoop_addr),
        .o_dcache_snp_req_valid(), .o_dcache_snp_req_addr(), .o_dcache_snp_req_is_unique(),
        .i_dcache_snp_req_ready(1'b1),
        .i_dcache_snp_rsp_valid(1'b0), .i_dcache_snp_rsp_has_data(1'b0),
        .i_dcache_snp_rsp_data('0), .i_dcache_snp_rsp_resp('0),
        .o_dcache_snp_rsp_ready(),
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
        .o_txrsp_resp(rn1_txrsp_resp), .o_txrsp_resperr(rn1_txrsp_resperr), .i_txrsp_lcrdv(rn1_txrsp_lcrdv),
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
        .p_id_w(ID_WIDTH), .p_addr_w(ADDR_WIDTH), .p_data_w(DATA_WIDTH),
        .p_hnf_id(chi_pkg::p_node_hnf), .p_rn0_id(chi_pkg::p_node_rn0), .p_rn1_id(chi_pkg::p_node_rn1),
        .p_chi_enable_snoop_filter(1'b0)
    ) u_hnf (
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
        .i_rn0_txrsp_resp(rn0_txrsp_resp), .i_rn0_txrsp_resperr(rn0_txrsp_resperr), .o_rn0_txrsp_lcrdv(rn0_txrsp_lcrdv),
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
        .i_rn1_txrsp_resp(rn1_txrsp_resp), .i_rn1_txrsp_resperr(rn1_txrsp_resperr), .o_rn1_txrsp_lcrdv(rn1_txrsp_lcrdv),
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
        .o_m_axi_awid(m_awid), .o_m_axi_awaddr(m_awaddr), .o_m_axi_awlen(m_awlen),
        .o_m_axi_awsize(m_awsize), .o_m_axi_awburst(m_awburst), .o_m_axi_awlock(m_awlock),
        .o_m_axi_awcache(m_awcache), .o_m_axi_awprot(m_awprot), .o_m_axi_awqos(m_awqos),
        .o_m_axi_awvalid(m_awvalid), .i_m_axi_awready(m_awready),
        .o_m_axi_wdata(m_wdata), .o_m_axi_wstrb(m_wstrb), .o_m_axi_wlast(m_wlast),
        .o_m_axi_wvalid(m_wvalid), .i_m_axi_wready(m_wready),
        .i_m_axi_bid(m_bid), .i_m_axi_bresp(m_bresp), .i_m_axi_bvalid(m_bvalid), .o_m_axi_bready(m_bready),
        .o_m_axi_arid(m_arid), .o_m_axi_araddr(m_araddr), .o_m_axi_arlen(m_arlen),
        .o_m_axi_arsize(m_arsize), .o_m_axi_arburst(m_arburst), .o_m_axi_arlock(m_arlock),
        .o_m_axi_arcache(m_arcache), .o_m_axi_arprot(m_arprot), .o_m_axi_arqos(m_arqos),
        .o_m_axi_arvalid(m_arvalid), .i_m_axi_arready(m_arready),
        .i_m_axi_rid(m_rid), .i_m_axi_rdata(m_rdata), .i_m_axi_rresp(m_rresp),
        .i_m_axi_rlast(m_rlast), .i_m_axi_rvalid(m_rvalid), .o_m_axi_rready(m_rready)
    );

    // -------------------------------------------------------------------------
    // Behavioral AXI4 Slave RAM (256 words) + CHI Protocol Monitors
    // -------------------------------------------------------------------------
    logic [31:0] mem [0:255];
    logic        slave_w_active;
    logic [31:0] slave_w_addr;
    logic [ID_WIDTH-1:0] slave_w_id;
    logic        slave_r_active;
    logic [31:0] slave_r_addr;
    logic [7:0]  slave_r_rem;
    logic [ID_WIDTH-1:0] slave_r_id;

    int pass_count, fail_count;
    int downstream_aw_count, downstream_ar_count;
    int snoop0_count, snoop1_count;
    int rn0_txreq_cnt, rn1_txreq_cnt, rn0_rxsnp_cnt, rn1_rxsnp_cnt, rn0_txrsp_cnt, rn1_txrsp_cnt;
    int last_snp1_rsp_cycle, last_wr0_comp_cycle;
    int cycle_cnt;

    always #5 clk = ~clk;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cycle_cnt           <= 0;
            slave_w_active      <= 1'b0;
            slave_w_addr        <= '0;
            slave_w_id          <= '0;
            slave_r_active      <= 1'b0;
            slave_r_addr        <= '0;
            slave_r_rem         <= 8'd0;
            slave_r_id          <= '0;
            m_awready           <= 1'b1;
            m_wready            <= 1'b1;
            m_bvalid            <= 1'b0;
            m_bid               <= '0;
            m_bresp             <= 2'b00;
            m_arready           <= 1'b1;
            m_rvalid            <= 1'b0;
            m_rid               <= '0;
            m_rdata             <= '0;
            m_rresp             <= 2'b00;
            m_rlast             <= 1'b0;
            downstream_aw_count <= 0;
            downstream_ar_count <= 0;
            snoop0_count        <= 0;
            snoop1_count        <= 0;
            rn0_txreq_cnt       <= 0;
            rn1_txreq_cnt       <= 0;
            rn0_rxsnp_cnt       <= 0;
            rn1_rxsnp_cnt       <= 0;
            rn0_txrsp_cnt       <= 0;
            rn1_txrsp_cnt       <= 0;
            last_snp1_rsp_cycle <= -1;
            last_wr0_comp_cycle <= -1;
            for (int i = 0; i < 256; i++) mem[i] = 32'h0000_0000;
        end else begin
            cycle_cnt <= cycle_cnt + 1;

            // Protocol monitors
            if (rn0_txreq_flitv) rn0_txreq_cnt <= rn0_txreq_cnt + 1;
            if (rn1_txreq_flitv) rn1_txreq_cnt <= rn1_txreq_cnt + 1;
            if (rn0_rxsnp_flitv) rn0_rxsnp_cnt <= rn0_rxsnp_cnt + 1;
            if (rn1_rxsnp_flitv) rn1_rxsnp_cnt <= rn1_rxsnp_cnt + 1;
            if (rn0_txrsp_flitv) rn0_txrsp_cnt <= rn0_txrsp_cnt + 1;
            if (rn1_txrsp_flitv) begin
                rn1_txrsp_cnt <= rn1_txrsp_cnt + 1;
                last_snp1_rsp_cycle <= cycle_cnt;
            end
            if (rn0_rxrsp_flitv && (rn0_rxrsp_opcode == chi_pkg::p_rsp_comp)) begin
                last_wr0_comp_cycle <= cycle_cnt;
            end
            if (s0_snoop_valid) snoop0_count <= snoop0_count + 1;
            if (s1_snoop_valid) snoop1_count <= snoop1_count + 1;

            // AXI Write Slave
            if (m_awvalid && m_awready) begin
                downstream_aw_count <= downstream_aw_count + 1;
                slave_w_active      <= 1'b1;
                slave_w_addr        <= m_awaddr;
                slave_w_id          <= m_awid;
                m_awready           <= 1'b0;
            end
            if (m_wvalid && m_wready && (slave_w_active || (m_awvalid && m_awready))) begin
                logic [31:0] waddr_cur;
                waddr_cur = slave_w_active ? slave_w_addr : m_awaddr;
                for (int b = 0; b < 4; b++) begin
                    if (m_wstrb[b]) mem[waddr_cur[9:2]][b*8 +: 8] <= m_wdata[b*8 +: 8];
                end
                slave_w_addr <= waddr_cur + 32'd4;
                if (m_wlast) begin
                    slave_w_active <= 1'b0;
                    m_bvalid       <= 1'b1;
                    m_bid          <= slave_w_active ? slave_w_id : m_awid;
                    m_bresp        <= 2'b00;
                end
            end
            if (m_bvalid && m_bready) begin
                m_bvalid  <= 1'b0;
                m_awready <= 1'b1;
            end

            // AXI Read Slave
            if (m_arvalid && m_arready) begin
                downstream_ar_count <= downstream_ar_count + 1;
                slave_r_active      <= 1'b1;
                slave_r_id          <= m_arid;
                slave_r_addr        <= m_araddr + 32'd4;
                slave_r_rem         <= m_arlen;
                m_arready           <= 1'b0;
                m_rvalid            <= 1'b1;
                m_rid               <= m_arid;
                m_rdata             <= mem[m_araddr[9:2]];
                m_rresp             <= 2'b00;
                m_rlast             <= (m_arlen == 8'd0);
            end else if (m_rvalid && m_rready) begin
                if (m_rlast) begin
                    m_rvalid       <= 1'b0;
                    slave_r_active <= 1'b0;
                    m_arready      <= 1'b1;
                end else begin
                    m_rdata      <= mem[slave_r_addr[9:2]];
                    m_rlast      <= (slave_r_rem == 8'd1);
                    slave_r_addr <= slave_r_addr + 32'd4;
                    slave_r_rem  <= slave_r_rem - 8'd1;
                end
            end
        end
    end

    task automatic check_eq(input string label, input logic [31:0] exp, input logic [31:0] act);
        if (act === exp) pass_count++;
        else begin
            fail_count++;
            $error("FAIL [%s]: exp=0x%08x act=0x%08x", label, exp, act);
        end
    endtask

    task automatic clear_inputs;
        s0_awid = '0; s0_awaddr = '0; s0_awlen = '0; s0_awsize = 3'd2; s0_awburst = 2'b01;
        s0_awlock = 1'b0; s0_awcache = 4'b0011; s0_awprot = '0; s0_awqos = '0; s0_awatop = `AMO_OP_NONE; s0_awvalid = 1'b0;
        s0_wdata = '0; s0_wstrb = 4'hF; s0_wlast = 1'b1; s0_wvalid = 1'b0; s0_bready = 1'b1;
        s0_arid = '0; s0_araddr = '0; s0_arlen = '0; s0_arsize = 3'd2; s0_arburst = 2'b01;
        s0_arlock = 1'b0; s0_arcache = 4'b0011; s0_arprot = '0; s0_arqos = '0; s0_aratop = `AMO_OP_NONE; s0_arvalid = 1'b0;
        s0_rready = 1'b1;

        s1_awid = '0; s1_awaddr = '0; s1_awlen = '0; s1_awsize = 3'd2; s1_awburst = 2'b01;
        s1_awlock = 1'b0; s1_awcache = 4'b0011; s1_awprot = '0; s1_awqos = '0; s1_awatop = `AMO_OP_NONE; s1_awvalid = 1'b0;
        s1_wdata = '0; s1_wstrb = 4'hF; s1_wlast = 1'b1; s1_wvalid = 1'b0; s1_bready = 1'b1;
        s1_arid = '0; s1_araddr = '0; s1_arlen = '0; s1_arsize = 3'd2; s1_arburst = 2'b01;
        s1_arlock = 1'b0; s1_arcache = 4'b0011; s1_arprot = '0; s1_arqos = '0; s1_aratop = `AMO_OP_NONE; s1_arvalid = 1'b0;
        s1_rready = 1'b1;
    endtask

    task automatic h0_write_single(
        input logic [ID_WIDTH-1:0] id, input logic [31:0] addr, input logic [31:0] data,
        input logic [`AMO_OP_WIDTH-1:0] atop, output logic [1:0] bresp_out
    );
        int t;
        @(negedge clk);
        s0_awid = id; s0_awaddr = addr; s0_awlen = 8'd0; s0_awsize = 3'd2; s0_awatop = atop; s0_awvalid = 1'b1;
        s0_wdata = data; s0_wstrb = 4'hF; s0_wlast = 1'b1; s0_wvalid = 1'b1;
        t = 0;
        while (!(s0_awready && s0_wready)) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h0_write_single AW/W timeout");
        end
        @(posedge clk);
        @(negedge clk);
        s0_awvalid = 1'b0; s0_wvalid = 1'b0; s0_awatop = `AMO_OP_NONE;
        t = 0;
        while (!s0_bvalid) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h0_write_single B timeout");
        end
        check_eq("h0 BID", {30'd0, id}, {30'd0, s0_bid});
        bresp_out = s0_bresp;
        @(posedge clk);
    endtask

    task automatic h1_write_single(
        input logic [ID_WIDTH-1:0] id, input logic [31:0] addr, input logic [31:0] data,
        input logic [`AMO_OP_WIDTH-1:0] atop, output logic [1:0] bresp_out
    );
        int t;
        @(negedge clk);
        s1_awid = id; s1_awaddr = addr; s1_awlen = 8'd0; s1_awsize = 3'd2; s1_awatop = atop; s1_awvalid = 1'b1;
        s1_wdata = data; s1_wstrb = 4'hF; s1_wlast = 1'b1; s1_wvalid = 1'b1;
        t = 0;
        while (!(s1_awready && s1_wready)) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h1_write_single AW/W timeout");
        end
        @(posedge clk);
        @(negedge clk);
        s1_awvalid = 1'b0; s1_wvalid = 1'b0; s1_awatop = `AMO_OP_NONE;
        t = 0;
        while (!s1_bvalid) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h1_write_single B timeout");
        end
        check_eq("h1 BID", {30'd0, id}, {30'd0, s1_bid});
        bresp_out = s1_bresp;
        @(posedge clk);
    endtask

    task automatic h0_read_single(
        input logic [ID_WIDTH-1:0] id, input logic [31:0] addr,
        input logic [`AMO_OP_WIDTH-1:0] atop, output logic [31:0] rdata_out
    );
        int t;
        @(negedge clk);
        s0_arid = id; s0_araddr = addr; s0_arlen = 8'd0; s0_arsize = 3'd2; s0_aratop = atop; s0_arvalid = 1'b1;
        t = 0;
        while (!s0_arready) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h0_read_single AR timeout");
        end
        @(posedge clk);
        @(negedge clk);
        s0_arvalid = 1'b0; s0_aratop = `AMO_OP_NONE;
        t = 0;
        while (!s0_rvalid) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "h0_read_single R timeout");
        end
        check_eq("h0 RID", {30'd0, id}, {30'd0, s0_rid});
        check_eq("h0 RLAST", 32'd1, {31'd0, s0_rlast});
        rdata_out = s0_rdata;
        @(posedge clk);
    endtask

    // 4-beat burst write + 4-beat burst read across RN0 -> HN-F -> RN1
    task automatic test_multibeat_burst;
        logic [1:0] bresp;
        int t;
        // Hart 0 writes 4 beats to 0x40..0x4C
        @(negedge clk);
        s0_awid = 2'd2; s0_awaddr = 32'h0000_0040; s0_awlen = 8'd3; s0_awsize = 3'd2; s0_awvalid = 1'b1;
        for (int b = 0; b < 4; b++) begin
            s0_wdata = 32'hA000_0000 + b;
            s0_wstrb = 4'hF;
            s0_wlast = (b == 3);
            s0_wvalid = 1'b1;
            t = 0;
            while (!s0_wready) begin
                @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "burst W timeout");
            end
            @(posedge clk);
            @(negedge clk);
            s0_awvalid = 1'b0;
        end
        s0_wvalid = 1'b0;
        t = 0;
        while (!s0_bvalid) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "burst B timeout");
        end
        bresp = s0_bresp;
        check_eq("burst write BRESP=OKAY", 32'd0, {30'd0, bresp});
        @(posedge clk);

        // Hart 1 reads 4 beats back from 0x40..0x4C
        @(negedge clk);
        s1_arid = 2'd1; s1_araddr = 32'h0000_0040; s1_arlen = 8'd3; s1_arsize = 3'd2; s1_arvalid = 1'b1;
        t = 0;
        while (!s1_arready) begin
            @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "burst AR timeout");
        end
        @(posedge clk);
        @(negedge clk);
        s1_arvalid = 1'b0;
        for (int b = 0; b < 4; b++) begin
            t = 0;
            while (!s1_rvalid) begin
                @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "burst R timeout");
            end
            check_eq("burst RDATA", 32'hA000_0000 + b, s1_rdata);
            check_eq("burst RLAST", (b == 3) ? 32'd1 : 32'd0, {31'd0, s1_rlast});
            @(posedge clk);
        end
    endtask

    initial begin
        logic [1:0] bresp;
        logic [31:0] rdata;
        int aw_before, snp1_before;

        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        clear_inputs();
        repeat (6) @(posedge clk);
        rst_n = 1'b1;
        // Wait for CHI credit initialization pulses (4 cycles)
        repeat (6) @(posedge clk);

        // ---------------------------------------------------------------------
        // Test 1: Write + Snoop Completion Ordering (SnpResp before Comp!)
        // ---------------------------------------------------------------------
        snp1_before = snoop1_count;
        h0_write_single(2'd1, 32'h0000_0020, 32'hDEAD_BEEF, `AMO_OP_NONE, bresp);
        check_eq("T1 write BRESP=OKAY", 32'd0, {30'd0, bresp});
        check_eq("T1 peer snoop fired", snp1_before + 1, snoop1_count);
        check_eq("T1 SnpResp before Comp", 32'd1, (last_snp1_rsp_cycle < last_wr0_comp_cycle) ? 32'd1 : 32'd0);
        h0_read_single(2'd2, 32'h0000_0020, `AMO_OP_NONE, rdata);
        check_eq("T1 readback", 32'hDEAD_BEEF, rdata);

        // ---------------------------------------------------------------------
        // Test 2: LR/SC Exclusive Success (EXOK -> EXOKAY) & Cross-Hart Failure
        // ---------------------------------------------------------------------
        h0_read_single(2'd0, 32'h0000_0080, `AMO_OP_LR, rdata);
        h0_write_single(2'd3, 32'h0000_0080, 32'h1234_5678, `AMO_OP_SC, bresp);
        check_eq("T2 SC success EXOKAY", 32'd1, {30'd0, bresp});
        h0_read_single(2'd0, 32'h0000_0080, `AMO_OP_NONE, rdata);
        check_eq("T2 SC committed data", 32'h1234_5678, rdata);

        // LR on Hart0, then Hart1 writes same granule -> Hart0 SC must fail & drop write!
        h0_read_single(2'd1, 32'h0000_0088, `AMO_OP_LR, rdata);
        h1_write_single(2'd2, 32'h0000_0088, 32'hCAFE_BABE, `AMO_OP_NONE, bresp);
        check_eq("T2 peer write OKAY", 32'd0, {30'd0, bresp});
        aw_before = downstream_aw_count;
        h0_write_single(2'd3, 32'h0000_0088, 32'hBAD0_BAD0, `AMO_OP_SC, bresp);
        check_eq("T2 failed SC OKAY", 32'd0, {30'd0, bresp});
        check_eq("T2 failed SC dropped downstream", aw_before, downstream_aw_count);
        h0_read_single(2'd1, 32'h0000_0088, `AMO_OP_NONE, rdata);
        check_eq("T2 memory preserved", 32'hCAFE_BABE, rdata);

        // ---------------------------------------------------------------------
        // Test 3: AMO Global Exclusion across Harts
        // ---------------------------------------------------------------------
        h0_read_single(2'd0, 32'h0000_00A0, `AMO_OP_ADD, rdata);
        // Issue Hart1 read while Hart0 holds AMO lock; it must NOT reach downstream AR yet!
        @(negedge clk);
        s1_arid = 2'd3; s1_araddr = 32'h0000_0020; s1_arvalid = 1'b1;
        while (!s1_arready) @(posedge clk);
        @(posedge clk);
        @(negedge clk);
        s1_arvalid = 1'b0;
        repeat (6) @(posedge clk);
        check_eq("T3 AMO blocks peer RVALID", 32'd0, {31'd0, s1_rvalid});
        // Complete Hart0 AMO write -> peer read must now proceed and return data!
        h0_write_single(2'd0, 32'h0000_00A0, 32'h5555_AAAA, `AMO_OP_ADD, bresp);
        check_eq("T3 AMO write OKAY", 32'd0, {30'd0, bresp});
        begin
            int t = 0;
            while (!s1_rvalid) begin
                @(posedge clk); t = t + 1; if (t > 100) $fatal(1, "T3 peer read did not resume after AMO");
            end
            check_eq("T3 peer read resumed", 32'hDEAD_BEEF, s1_rdata);
            @(posedge clk);
        end

        // ---------------------------------------------------------------------
        // Test 4: Multi-Beat 4-Beat Burst Write & Read (CHI Size + DataID)
        // ---------------------------------------------------------------------
        test_multibeat_burst();

        // Verify CHI links saw real flits on TXREQ, RXSNP, TXRSP
        check_eq("CHI TXREQ active", 32'd1, (rn0_txreq_cnt >= 6 && rn1_txreq_cnt >= 2) ? 32'd1 : 32'd0);
        check_eq("CHI RXSNP/TXRSP active", 32'd1, (rn1_rxsnp_cnt >= 4 && rn1_txrsp_cnt >= 4) ? 32'd1 : 32'd0);

        if (fail_count == 0) begin
            $display("CHI_TB_PASS pass=%0d fail=0 txreq0=%0d txreq1=%0d rxsnp0=%0d rxsnp1=%0d",
                     pass_count, rn0_txreq_cnt, rn1_txreq_cnt, rn0_rxsnp_cnt, rn1_rxsnp_cnt);
            $finish;
        end else begin
            $fatal(1, "CHI_TB_FAIL pass=%0d fail=%0d", pass_count, fail_count);
        end
    end

    initial begin
        #200us;
        $fatal(1, "CHI_TB_TIMEOUT");
    end
endmodule
