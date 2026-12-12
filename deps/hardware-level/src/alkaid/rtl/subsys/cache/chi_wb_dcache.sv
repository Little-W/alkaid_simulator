`timescale 1 ns / 1 ps
`default_nettype none

// 4-Way Set-Associative Write-Back MESI L1 Data Cache for AMBA CHI RN-F.
//
// Features:
//   * 4-way set-associative (256 sets x 4 ways = 1024 words) with 3-bit Tree-PLRU.
//   * 1-cycle pipelined Read/Write hits with same-index write-hit forwarding.
//   * 0-bubble clean miss / Shared-hit upgrade / dirty-eviction follow-up launch.
//   * 0-cycle fill & upgrade completion bypass to upstream CPU AXI port.
//   * Dedicated snoop steal port supporting SnpShared (M->S with dirty data, E->S)
//     and SnpUnique (M->I with dirty data, E/S->I).
//   * Reset-free tag/state/data/PLRU synchronous RAM arrays for clean BRAM inference
//     and <= 12 LUT6 combinational depth across RV32 and RV64.
module chi_wb_dcache #(
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_ATOP_WIDTH = 4,
    parameter int CACHE_ENTRIES    = 1024,
    parameter int CACHE_ADDR_WIDTH = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = 32'h8010_0000
) (
    input  wire                               clk,
    input  wire                               rst_n,

    // Upstream CPU AXI4 + ATOP slave port
    input  wire  [C_AXI_ID_WIDTH-1:0]         S_AXI_AWID,
    input  wire  [C_AXI_ADDR_WIDTH-1:0]       S_AXI_AWADDR,
    input  wire  [7:0]                        S_AXI_AWLEN,
    input  wire  [2:0]                        S_AXI_AWSIZE,
    input  wire  [1:0]                        S_AXI_AWBURST,
    input  wire                               S_AXI_AWLOCK,
    input  wire  [3:0]                        S_AXI_AWCACHE,
    input  wire  [2:0]                        S_AXI_AWPROT,
    input  wire  [3:0]                        S_AXI_AWQOS,
    input  wire  [C_AXI_ATOP_WIDTH-1:0]       S_AXI_AWATOP,
    input  wire                               S_AXI_AWVALID,
    output wire                               S_AXI_AWREADY,

    input  wire  [C_AXI_DATA_WIDTH-1:0]       S_AXI_WDATA,
    input  wire  [(C_AXI_DATA_WIDTH/8)-1:0]   S_AXI_WSTRB,
    input  wire                               S_AXI_WLAST,
    input  wire                               S_AXI_WVALID,
    output wire                               S_AXI_WREADY,

    output wire  [C_AXI_ID_WIDTH-1:0]         S_AXI_BID,
    output wire  [1:0]                        S_AXI_BRESP,
    output wire                               S_AXI_BVALID,
    input  wire                               S_AXI_BREADY,

    input  wire  [C_AXI_ID_WIDTH-1:0]         S_AXI_ARID,
    input  wire  [C_AXI_ADDR_WIDTH-1:0]       S_AXI_ARADDR,
    input  wire  [7:0]                        S_AXI_ARLEN,
    input  wire  [2:0]                        S_AXI_ARSIZE,
    input  wire  [1:0]                        S_AXI_ARBURST,
    input  wire                               S_AXI_ARLOCK,
    input  wire  [3:0]                        S_AXI_ARCACHE,
    input  wire  [2:0]                        S_AXI_ARPROT,
    input  wire  [3:0]                        S_AXI_ARQOS,
    input  wire  [C_AXI_ATOP_WIDTH-1:0]       S_AXI_ARATOP,
    input  wire                               S_AXI_ARVALID,
    output wire                               S_AXI_ARREADY,

    output wire  [C_AXI_ID_WIDTH-1:0]         S_AXI_RID,
    output wire  [C_AXI_DATA_WIDTH-1:0]       S_AXI_RDATA,
    output wire  [1:0]                        S_AXI_RRESP,
    output wire                               S_AXI_RLAST,
    output wire                               S_AXI_RVALID,
    input  wire                               S_AXI_RREADY,

    // Downstream CHI RN-F AXI4 + ATOP master port
    output wire  [C_AXI_ID_WIDTH-1:0]         M_AXI_AWID,
    output wire  [C_AXI_ADDR_WIDTH-1:0]       M_AXI_AWADDR,
    output wire  [7:0]                        M_AXI_AWLEN,
    output wire  [2:0]                        M_AXI_AWSIZE,
    output wire  [1:0]                        M_AXI_AWBURST,
    output wire                               M_AXI_AWLOCK,
    output wire  [3:0]                        M_AXI_AWCACHE,
    output wire  [2:0]                        M_AXI_AWPROT,
    output wire  [3:0]                        M_AXI_AWQOS,
    output wire  [C_AXI_ATOP_WIDTH-1:0]       M_AXI_AWATOP,
    output wire                               M_AXI_AWVALID,
    input  wire                               M_AXI_AWREADY,

    output wire  [C_AXI_DATA_WIDTH-1:0]       M_AXI_WDATA,
    output wire  [(C_AXI_DATA_WIDTH/8)-1:0]   M_AXI_WSTRB,
    output wire                               M_AXI_WLAST,
    output wire                               M_AXI_WVALID,
    input  wire                               M_AXI_WREADY,

    input  wire  [C_AXI_ID_WIDTH-1:0]         M_AXI_BID,
    input  wire  [1:0]                        M_AXI_BRESP,
    input  wire                               M_AXI_BVALID,
    output wire                               M_AXI_BREADY,

    output wire  [C_AXI_ID_WIDTH-1:0]         M_AXI_ARID,
    output wire  [C_AXI_ADDR_WIDTH-1:0]       M_AXI_ARADDR,
    output wire  [7:0]                        M_AXI_ARLEN,
    output wire  [2:0]                        M_AXI_ARSIZE,
    output wire  [1:0]                        M_AXI_ARBURST,
    output wire                               M_AXI_ARLOCK,
    output wire  [3:0]                        M_AXI_ARCACHE,
    output wire  [2:0]                        M_AXI_ARPROT,
    output wire  [3:0]                        M_AXI_ARQOS,
    output wire  [C_AXI_ATOP_WIDTH-1:0]       M_AXI_ARATOP,
    output wire                               M_AXI_ARVALID,
    input  wire                               M_AXI_ARREADY,

    input  wire  [C_AXI_ID_WIDTH-1:0]         M_AXI_RID,
    input  wire  [C_AXI_DATA_WIDTH-1:0]       M_AXI_RDATA,
    input  wire  [1:0]                        M_AXI_RRESP,
    input  wire                               M_AXI_RLAST,
    input  wire                               M_AXI_RVALID,
    output wire                               M_AXI_RREADY,

    // CHI fill uniqueness sideband (1=UC/Exclusive -> E, 0=SC/Shared -> S)
    input  wire                               i_m_axi_r_unique,

    // Snoop steal interface (from/to chi_rnf_axi_bridge)
    input  wire                               i_snp_req_valid,
    input  wire  [C_AXI_ADDR_WIDTH-1:0]       i_snp_req_addr,
    input  wire                               i_snp_req_is_unique,
    output wire                               o_snp_req_ready,

    output wire                               o_snp_rsp_valid,
    output wire                               o_snp_rsp_has_data,
    output wire  [C_AXI_DATA_WIDTH-1:0]       o_snp_rsp_data,
    output wire  [chi_pkg::p_chi_resp_w-1:0]  o_snp_rsp_resp,
    input  wire                               i_snp_rsp_ready,

    // Performance counters
    output wire                               o_stat_access,
    output wire                               o_stat_hit,
    output wire                               o_stat_snoop_inv
);

    // -------------------------------------------------------------------------
    // Geometry & encodings
    // -------------------------------------------------------------------------
    localparam int p_ways       = 4;
    localparam int p_sets       = CACHE_ENTRIES / p_ways;
    localparam int p_idx_w      = $clog2(p_sets);
    localparam int p_strb_w     = C_AXI_DATA_WIDTH / 8;
    localparam int p_word_off_w = $clog2(p_strb_w);
    localparam int p_tag_w      = CACHE_ADDR_WIDTH - p_idx_w - p_word_off_w;
    localparam logic [2:0] p_word_size = (C_AXI_DATA_WIDTH == 64) ? 3'd3 : 3'd2;

    localparam logic [1:0] p_mesi_i = 2'b00;
    localparam logic [1:0] p_mesi_s = 2'b01;
    localparam logic [1:0] p_mesi_e = 2'b10;
    localparam logic [1:0] p_mesi_m = 2'b11;

    // Downstream QoS sideband encodings for chi_rnf_axi_bridge
    localparam logic [3:0] p_qos_normal      = 4'd0;
    localparam logic [3:0] p_qos_wb_or_ru    = 4'd1; // AR: ReadUnique, AW: WriteBackFull
    localparam logic [3:0] p_qos_make_unique = 4'd2;
    logic [C_AXI_ADDR_WIDTH-1:0] m_axi_awaddr_r;
    logic [C_AXI_ATOP_WIDTH-1:0] m_axi_awatop_r;
    logic [1:0] m_axi_awburst_r;
    logic [3:0] m_axi_awcache_r;
    logic [C_AXI_ID_WIDTH-1:0] m_axi_awid_r;
    logic [7:0] m_axi_awlen_r;
    logic m_axi_awlock_r;
    logic [2:0] m_axi_awprot_r;
    logic [3:0] m_axi_awqos_r;
    logic [2:0] m_axi_awsize_r;
    logic m_axi_awvalid_r;
    logic [C_AXI_DATA_WIDTH-1:0] m_axi_wdata_r;
    logic m_axi_wlast_r;
    logic [(C_AXI_DATA_WIDTH/8)-1:0] m_axi_wstrb_r;
    logic m_axi_wvalid_r;
    assign M_AXI_AWADDR = m_axi_awaddr_r;
    assign M_AXI_AWATOP = m_axi_awatop_r;
    assign M_AXI_AWBURST = m_axi_awburst_r;
    assign M_AXI_AWCACHE = m_axi_awcache_r;
    assign M_AXI_AWID = m_axi_awid_r;
    assign M_AXI_AWLEN = m_axi_awlen_r;
    assign M_AXI_AWLOCK = m_axi_awlock_r;
    assign M_AXI_AWPROT = m_axi_awprot_r;
    assign M_AXI_AWQOS = m_axi_awqos_r;
    assign M_AXI_AWSIZE = m_axi_awsize_r;
    assign M_AXI_AWVALID = m_axi_awvalid_r;
    assign M_AXI_WDATA = m_axi_wdata_r;
    assign M_AXI_WLAST = m_axi_wlast_r;
    assign M_AXI_WSTRB = m_axi_wstrb_r;
    assign M_AXI_WVALID = m_axi_wvalid_r;

    logic [C_AXI_ADDR_WIDTH-1:0] m_axi_araddr_r;
    logic [C_AXI_ATOP_WIDTH-1:0] m_axi_aratop_r;
    logic [1:0] m_axi_arburst_r;
    logic [3:0] m_axi_arcache_r;
    logic [C_AXI_ID_WIDTH-1:0] m_axi_arid_r;
    logic [7:0] m_axi_arlen_r;
    logic m_axi_arlock_r;
    logic [2:0] m_axi_arprot_r;
    logic [3:0] m_axi_arqos_r;
    logic [2:0] m_axi_arsize_r;
    logic m_axi_arvalid_r;
    logic [C_AXI_ID_WIDTH-1:0] s_axi_bid_r;
    logic [1:0] s_axi_bresp_r;
    logic s_axi_bvalid_r;
    logic [C_AXI_DATA_WIDTH-1:0] s_axi_rdata_r;
    logic [C_AXI_ID_WIDTH-1:0] s_axi_rid_r;
    logic s_axi_rlast_r;
    logic [1:0] s_axi_rresp_r;
    logic s_axi_rvalid_r;
    assign M_AXI_ARADDR = m_axi_araddr_r;
    assign M_AXI_ARATOP = m_axi_aratop_r;
    assign M_AXI_ARBURST = m_axi_arburst_r;
    assign M_AXI_ARCACHE = m_axi_arcache_r;
    assign M_AXI_ARID = m_axi_arid_r;
    assign M_AXI_ARLEN = m_axi_arlen_r;
    assign M_AXI_ARLOCK = m_axi_arlock_r;
    assign M_AXI_ARPROT = m_axi_arprot_r;
    assign M_AXI_ARQOS = m_axi_arqos_r;
    assign M_AXI_ARSIZE = m_axi_arsize_r;
    assign M_AXI_ARVALID = m_axi_arvalid_r;
    assign S_AXI_BID = s_axi_bid_r;
    assign S_AXI_BRESP = s_axi_bresp_r;
    assign S_AXI_BVALID = s_axi_bvalid_r;
    assign S_AXI_RDATA = s_axi_rdata_r;
    assign S_AXI_RID = s_axi_rid_r;
    assign S_AXI_RLAST = s_axi_rlast_r;
    assign S_AXI_RRESP = s_axi_rresp_r;
    assign S_AXI_RVALID = s_axi_rvalid_r;
 // AW: MakeUnique

    // Intentionally unused inputs
    logic unused_signals;
    assign unused_signals = (&{1'b0,
        S_AXI_AWQOS, S_AXI_ARQOS, M_AXI_BID, M_AXI_RID
    });

    // -------------------------------------------------------------------------
    // Helper functions
    // -------------------------------------------------------------------------
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic f_in_cache_range(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        return (addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    endfunction

    function automatic logic [p_idx_w-1:0] f_idx(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        return addr[p_word_off_w + p_idx_w - 1 : p_word_off_w];
    endfunction

    function automatic logic [p_tag_w-1:0] f_tag(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        return addr[CACHE_ADDR_WIDTH - 1 : p_word_off_w + p_idx_w];
    endfunction

    /* verilator lint_on UNUSEDSIGNAL */
    function automatic logic [C_AXI_ADDR_WIDTH-1:0] f_rebuild_addr(
        input logic [p_tag_w-1:0] tag_val,
        input logic [p_idx_w-1:0] idx_val
    );
        return {CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH],
                tag_val, idx_val, {p_word_off_w{1'b0}}};
    endfunction

    function automatic logic [C_AXI_DATA_WIDTH-1:0] f_merge_bytes(
        input logic [C_AXI_DATA_WIDTH-1:0] old_data,
        input logic [C_AXI_DATA_WIDTH-1:0] new_data,
        input logic [p_strb_w-1:0]         strb
    );
        logic [C_AXI_DATA_WIDTH-1:0] res;
        for (int b = 0; b < p_strb_w; b++) begin
            res[b*8 +: 8] = strb[b] ? new_data[b*8 +: 8] : old_data[b*8 +: 8];
        end
        return res;
    endfunction

    // 3-bit Tree-PLRU: bit[0]=root (0->left{0,1}, 1->right{2,3}),
    //                  bit[1]=left (0->way0, 1->way1), bit[2]=right (0->way2, 1->way3)
    function automatic logic [1:0] f_plru_victim(input logic [2:0] plru);
        if (!plru[0]) begin
            return plru[1] ? 2'd1 : 2'd0;
        end else begin
            return plru[2] ? 2'd3 : 2'd2;
        end
    endfunction

    function automatic logic [2:0] f_plru_update(
        input logic [2:0] plru,
        input logic [1:0] way
    );
        logic [2:0] nxt;
        nxt = plru;
        case (way)
            2'd0: begin nxt[0] = 1'b1; nxt[1] = 1'b1; end
            2'd1: begin nxt[0] = 1'b1; nxt[1] = 1'b0; end
            2'd2: begin nxt[0] = 1'b0; nxt[2] = 1'b1; end
            default: begin nxt[0] = 1'b0; nxt[2] = 1'b0; end
        endcase
        return nxt;
    endfunction

    // -------------------------------------------------------------------------
    // Synchronous RAM arrays (reset-free for clean BRAM inference)
    // -------------------------------------------------------------------------
    logic [p_tag_w-1:0]          tag_ram_w0 [0:p_sets-1];
    logic [p_tag_w-1:0]          tag_ram_w1 [0:p_sets-1];
    logic [p_tag_w-1:0]          tag_ram_w2 [0:p_sets-1];
    logic [p_tag_w-1:0]          tag_ram_w3 [0:p_sets-1];

    logic [1:0]                  st_ram_w0  [0:p_sets-1];
    logic [1:0]                  st_ram_w1  [0:p_sets-1];
    logic [1:0]                  st_ram_w2  [0:p_sets-1];
    logic [1:0]                  st_ram_w3  [0:p_sets-1];

    logic [C_AXI_DATA_WIDTH-1:0] dat_ram_w0 [0:p_sets-1];
    logic [C_AXI_DATA_WIDTH-1:0] dat_ram_w1 [0:p_sets-1];
    logic [C_AXI_DATA_WIDTH-1:0] dat_ram_w2 [0:p_sets-1];
    logic [C_AXI_DATA_WIDTH-1:0] dat_ram_w3 [0:p_sets-1];

    logic [2:0]                  plru_ram   [0:p_sets-1];

    // Valid bitmaps (reset to 0)
    logic [p_sets-1:0]           val_w0_q;
    logic [p_sets-1:0]           val_w1_q;
    logic [p_sets-1:0]           val_w2_q;
    logic [p_sets-1:0]           val_w3_q;

    // Registered RAM read outputs
    logic [p_tag_w-1:0]          rd_tag_w0_q, rd_tag_w1_q, rd_tag_w2_q, rd_tag_w3_q;
    logic [1:0]                  rd_st_w0_q,  rd_st_w1_q,  rd_st_w2_q,  rd_st_w3_q;
    logic                        rd_val_w0_q, rd_val_w1_q, rd_val_w2_q, rd_val_w3_q;
    logic [C_AXI_DATA_WIDTH-1:0] rd_dat_w0_q, rd_dat_w1_q, rd_dat_w2_q, rd_dat_w3_q;
    logic [2:0]                  rd_plru_q;

    // -------------------------------------------------------------------------
    // FSM state definitions
    // -------------------------------------------------------------------------
    typedef enum logic [3:0] {
        CPU_IDLE         = 4'd0,
        CPU_RD_PROBE     = 4'd1,
        CPU_WR_PROBE     = 4'd2,
        CPU_BYP_PROBE    = 4'd3,
        CPU_WB_REQ       = 4'd4,
        CPU_WB_WAIT_B    = 4'd5,
        CPU_MISS_RD_REQ  = 4'd6,
        CPU_MISS_RD_WAIT = 4'd7,
        CPU_UPG_REQ      = 4'd8,
        CPU_UPG_WAIT_B   = 4'd9,
        CPU_RD_RESP      = 4'd10,
        CPU_WR_RESP      = 4'd11,
        CPU_BYP_RD_REQ   = 4'd12,
        CPU_BYP_RD_WAIT  = 4'd13,
        CPU_BYP_WR_REQ   = 4'd14,
        CPU_BYP_WR_WAIT  = 4'd15
    } cpu_st_e;

    typedef enum logic [1:0] {
        SNP_IDLE  = 2'd0,
        SNP_PROBE = 2'd1,
        SNP_RSP   = 2'd2
    } snp_st_e;

    cpu_st_e                       cpu_st_q;
    cpu_st_e                       wb_next_st_q;
    snp_st_e                       snp_st_q;

    // Latched CPU request metadata
    logic                          req_is_wr_q;
    logic [C_AXI_ID_WIDTH-1:0]     req_id_q;
    logic [C_AXI_ADDR_WIDTH-1:0]   req_addr_q;
    logic [7:0]                    req_len_q;
    logic [2:0]                    req_size_q;
    logic [1:0]                    req_burst_q;
    logic                          req_lock_q;
    logic [3:0]                    req_cache_q;
    logic [2:0]                    req_prot_q;
    logic [C_AXI_ATOP_WIDTH-1:0]   req_atop_q;
    logic [C_AXI_DATA_WIDTH-1:0]   req_wdata_q;
    logic [p_strb_w-1:0]           req_wstrb_q;
    logic                          req_wlast_q;
    logic                          req_has_w_q;

    // Victim / fill metadata
    logic [1:0]                    vic_way_q;
    logic [2:0]                    vic_plru_q;
    logic [C_AXI_ADDR_WIDTH-1:0]   vic_addr_q;
    logic [C_AXI_DATA_WIDTH-1:0]   vic_data_q;
    logic                          wb_aw_done_q;
    logic                          wb_w_done_q;
    logic                          upg_aw_done_q;
    logic                          upg_w_done_q;
    logic                          byp_aw_done_q;
    logic                          byp_w_done_q;

    // Registered CPU response buffer (for stalled hit / miss)
    logic [C_AXI_DATA_WIDTH-1:0]   resp_rdata_q;
    logic [1:0]                    resp_rresp_q;
    logic [1:0]                    resp_bresp_q;

    // 1-cycle Write-Hit -> same-index Read/Write forwarding registers
    logic [3:0]                    fwd_way_oh_q;
    logic [2:0]                    fwd_plru_q;
    logic [C_AXI_DATA_WIDTH-1:0]   fwd_dat_q;

    // Latched snoop metadata & registered response
    logic [C_AXI_ADDR_WIDTH-1:0]   snp_addr_q;
    logic                          snp_is_unique_q;
    logic                          snp_rsp_has_data_q;
    logic [C_AXI_DATA_WIDTH-1:0]   snp_rsp_data_q;
    logic [chi_pkg::p_chi_resp_w-1:0] snp_rsp_resp_q;

    // Stats registers
    logic                          stat_access_q;
    logic                          stat_hit_q;
    logic                          stat_snoop_inv_q;

    assign o_stat_access    = stat_access_q;
    assign o_stat_hit       = stat_hit_q;
    assign o_stat_snoop_inv = stat_snoop_inv_q;

    // -------------------------------------------------------------------------
    // Combinational classification & hit detection
    // -------------------------------------------------------------------------
    logic ar_in_range;
    logic aw_in_range;
    logic ar_cacheable;
    logic aw_cacheable;

    assign ar_in_range  = f_in_cache_range(S_AXI_ARADDR);
    assign aw_in_range  = f_in_cache_range(S_AXI_AWADDR);
    assign ar_cacheable = ar_in_range && !S_AXI_ARLOCK &&
                          (S_AXI_ARLEN == 8'd0) && (S_AXI_ARATOP == '0);
    assign aw_cacheable = aw_in_range && !S_AXI_AWLOCK &&
                          (S_AXI_AWLEN == 8'd0) && (S_AXI_AWATOP == '0);

    // Snoop can steal the RAM port whenever CPU is not probing or writing RAM
    logic cpu_ram_conflict;
    assign cpu_ram_conflict = (cpu_st_q == CPU_RD_PROBE) ||
                              (cpu_st_q == CPU_WR_PROBE) ||
                              (cpu_st_q == CPU_BYP_PROBE) ||
                              ((cpu_st_q == CPU_MISS_RD_WAIT) && M_AXI_RVALID) ||
                              ((cpu_st_q == CPU_UPG_WAIT_B)   && M_AXI_BVALID) ||
                              ((cpu_st_q == CPU_WB_WAIT_B)    && M_AXI_BVALID);

    assign o_snp_req_ready    = (snp_st_q == SNP_IDLE) && !cpu_ram_conflict;
    assign o_snp_rsp_valid    = (snp_st_q == SNP_RSP);
    assign o_snp_rsp_has_data = snp_rsp_has_data_q;
    assign o_snp_rsp_data     = snp_rsp_data_q;
    assign o_snp_rsp_resp     = snp_rsp_resp_q;

    logic snp_fire;
    logic snp_rsp_fire;
    assign snp_fire     = i_snp_req_valid && o_snp_req_ready;
    assign snp_rsp_fire = o_snp_rsp_valid && i_snp_rsp_ready;

    // Effective MESI states and data (incorporating same-index write-hit bypass)
    logic [1:0] eff_st_w0, eff_st_w1, eff_st_w2, eff_st_w3;
    logic [C_AXI_DATA_WIDTH-1:0] eff_dat_w0, eff_dat_w1, eff_dat_w2, eff_dat_w3;
    logic [2:0] eff_plru;

    assign eff_st_w0  = fwd_way_oh_q[0] ? p_mesi_m : (rd_val_w0_q ? rd_st_w0_q : p_mesi_i);
    assign eff_st_w1  = fwd_way_oh_q[1] ? p_mesi_m : (rd_val_w1_q ? rd_st_w1_q : p_mesi_i);
    assign eff_st_w2  = fwd_way_oh_q[2] ? p_mesi_m : (rd_val_w2_q ? rd_st_w2_q : p_mesi_i);
    assign eff_st_w3  = fwd_way_oh_q[3] ? p_mesi_m : (rd_val_w3_q ? rd_st_w3_q : p_mesi_i);
    assign eff_dat_w0 = fwd_way_oh_q[0] ? fwd_dat_q : rd_dat_w0_q;
    assign eff_dat_w1 = fwd_way_oh_q[1] ? fwd_dat_q : rd_dat_w1_q;
    assign eff_dat_w2 = fwd_way_oh_q[2] ? fwd_dat_q : rd_dat_w2_q;
    assign eff_dat_w3 = fwd_way_oh_q[3] ? fwd_dat_q : rd_dat_w3_q;
    assign eff_plru   = (|fwd_way_oh_q) ? fwd_plru_q : rd_plru_q;

    // CPU probe hit detection
    logic [p_tag_w-1:0] req_tag;
    logic [p_idx_w-1:0] req_idx;
    assign req_tag = f_tag(req_addr_q);
    assign req_idx = f_idx(req_addr_q);

    logic [3:0] cpu_hit_oh;
    logic       cpu_hit_any;
    logic [1:0] cpu_hit_way;
    logic [1:0] cpu_hit_st;
    logic [C_AXI_DATA_WIDTH-1:0] cpu_hit_data;

    assign cpu_hit_oh[0] = (eff_st_w0 != p_mesi_i) && (rd_tag_w0_q == req_tag);
    assign cpu_hit_oh[1] = (eff_st_w1 != p_mesi_i) && (rd_tag_w1_q == req_tag);
    assign cpu_hit_oh[2] = (eff_st_w2 != p_mesi_i) && (rd_tag_w2_q == req_tag);
    assign cpu_hit_oh[3] = (eff_st_w3 != p_mesi_i) && (rd_tag_w3_q == req_tag);
    assign cpu_hit_any   = |cpu_hit_oh;

    always_comb begin
        if (cpu_hit_oh[0]) begin
            cpu_hit_way  = 2'd0;
            cpu_hit_st   = eff_st_w0;
            cpu_hit_data = eff_dat_w0;
        end else if (cpu_hit_oh[1]) begin
            cpu_hit_way  = 2'd1;
            cpu_hit_st   = eff_st_w1;
            cpu_hit_data = eff_dat_w1;
        end else if (cpu_hit_oh[2]) begin
            cpu_hit_way  = 2'd2;
            cpu_hit_st   = eff_st_w2;
            cpu_hit_data = eff_dat_w2;
        end else begin
            cpu_hit_way  = 2'd3;
            cpu_hit_st   = eff_st_w3;
            cpu_hit_data = eff_dat_w3;
        end
    end

    // Victim selection on miss (prefer invalid way, else 3-bit Tree-PLRU)
    logic [1:0]                  miss_vic_way;
    logic                        miss_vic_dirty;
    logic [p_tag_w-1:0]          miss_vic_tag;
    logic [C_AXI_ADDR_WIDTH-1:0] miss_vic_addr;
    logic [C_AXI_DATA_WIDTH-1:0] miss_vic_data;

    always_comb begin
        if (eff_st_w0 == p_mesi_i) begin
            miss_vic_way = 2'd0;
        end else if (eff_st_w1 == p_mesi_i) begin
            miss_vic_way = 2'd1;
        end else if (eff_st_w2 == p_mesi_i) begin
            miss_vic_way = 2'd2;
        end else if (eff_st_w3 == p_mesi_i) begin
            miss_vic_way = 2'd3;
        end else begin
            miss_vic_way = f_plru_victim(eff_plru);
        end

        case (miss_vic_way)
            2'd0: begin
                miss_vic_dirty = (eff_st_w0 == p_mesi_m);
                miss_vic_tag   = rd_tag_w0_q;
                miss_vic_data  = eff_dat_w0;
            end
            2'd1: begin
                miss_vic_dirty = (eff_st_w1 == p_mesi_m);
                miss_vic_tag   = rd_tag_w1_q;
                miss_vic_data  = eff_dat_w1;
            end
            2'd2: begin
                miss_vic_dirty = (eff_st_w2 == p_mesi_m);
                miss_vic_tag   = rd_tag_w2_q;
                miss_vic_data  = eff_dat_w2;
            end
            default: begin
                miss_vic_dirty = (eff_st_w3 == p_mesi_m);
                miss_vic_tag   = rd_tag_w3_q;
                miss_vic_data  = eff_dat_w3;
            end
        endcase
        miss_vic_addr = f_rebuild_addr(miss_vic_tag, req_idx);
    end

    // Snoop probe hit detection
    logic [p_tag_w-1:0] snp_tag;
    logic [p_idx_w-1:0] snp_idx;
    assign snp_tag = f_tag(snp_addr_q);
    assign snp_idx = f_idx(snp_addr_q);

    logic [3:0] snp_hit_oh;
    logic       snp_hit_any;
    logic [1:0] snp_hit_st;
    logic [C_AXI_DATA_WIDTH-1:0] snp_hit_data;

    assign snp_hit_oh[0] = (eff_st_w0 != p_mesi_i) && (rd_tag_w0_q == snp_tag);
    assign snp_hit_oh[1] = (eff_st_w1 != p_mesi_i) && (rd_tag_w1_q == snp_tag);
    assign snp_hit_oh[2] = (eff_st_w2 != p_mesi_i) && (rd_tag_w2_q == snp_tag);
    assign snp_hit_oh[3] = (eff_st_w3 != p_mesi_i) && (rd_tag_w3_q == snp_tag);
    assign snp_hit_any   = |snp_hit_oh;

    always_comb begin
        if (snp_hit_oh[0]) begin
            snp_hit_st   = eff_st_w0;
            snp_hit_data = eff_dat_w0;
        end else if (snp_hit_oh[1]) begin
            snp_hit_st   = eff_st_w1;
            snp_hit_data = eff_dat_w1;
        end else if (snp_hit_oh[2]) begin
            snp_hit_st   = eff_st_w2;
            snp_hit_data = eff_dat_w2;
        end else begin
            snp_hit_st   = eff_st_w3;
            snp_hit_data = eff_dat_w3;
        end
    end

    // -------------------------------------------------------------------------
    // Upstream AXI R & B response outputs (1-cycle hit fast-path)
    // -------------------------------------------------------------------------
    logic rd_probe_hit;
    logic wr_probe_hit_em;
    assign rd_probe_hit    = (cpu_st_q == CPU_RD_PROBE) && cpu_hit_any;
    assign wr_probe_hit_em = (cpu_st_q == CPU_WR_PROBE) && cpu_hit_any &&
                             ((cpu_hit_st == p_mesi_e) || (cpu_hit_st == p_mesi_m));

    logic no_snoop_busy;
    logic cpu_can_accept;
    logic can_pipe_rd_hit;
    logic can_pipe_wr_hit;
    assign no_snoop_busy   = (snp_st_q == SNP_IDLE) && !i_snp_req_valid;
    assign cpu_can_accept  = (cpu_st_q == CPU_IDLE) && no_snoop_busy;
    assign can_pipe_rd_hit = rd_probe_hit && S_AXI_RREADY && no_snoop_busy;
    assign can_pipe_wr_hit = wr_probe_hit_em && S_AXI_BREADY && no_snoop_busy;

    logic cpu_ar_accept;
    logic cpu_aw_accept;
    logic cpu_byp_aw_burst;
    assign cpu_byp_aw_burst = !aw_cacheable && (S_AXI_AWLEN != 8'd0);

    assign cpu_ar_accept = (cpu_can_accept || can_pipe_rd_hit || can_pipe_wr_hit) &&
                           S_AXI_ARVALID;
    assign cpu_aw_accept = (cpu_can_accept || can_pipe_rd_hit || can_pipe_wr_hit) &&
                           !S_AXI_ARVALID && S_AXI_AWVALID &&
                           (S_AXI_WVALID || cpu_byp_aw_burst);

    assign S_AXI_ARREADY = cpu_ar_accept;
    assign S_AXI_AWREADY = cpu_aw_accept;
    assign S_AXI_WREADY  = (cpu_aw_accept && !cpu_byp_aw_burst) ||
                           ((cpu_st_q == CPU_BYP_WR_REQ) && !byp_w_done_q && !req_has_w_q && M_AXI_WREADY);

    logic snp_probe_active;
    assign snp_probe_active = (snp_st_q == SNP_PROBE);

    always_comb begin
        s_axi_rvalid_r = 1'b0;
        s_axi_rid_r    = req_id_q;
        s_axi_rdata_r  = resp_rdata_q;
        s_axi_rresp_r  = resp_rresp_q;
        s_axi_rlast_r  = 1'b1;

        if (rd_probe_hit) begin
            s_axi_rvalid_r = 1'b1;
            s_axi_rdata_r  = cpu_hit_data;
            s_axi_rresp_r  = 2'b00;
            s_axi_rlast_r  = 1'b1;
        end else if ((cpu_st_q == CPU_MISS_RD_WAIT) && !req_is_wr_q && !snp_probe_active && M_AXI_RVALID) begin
            s_axi_rvalid_r = 1'b1;
            s_axi_rdata_r  = M_AXI_RDATA;
            s_axi_rresp_r  = M_AXI_RRESP;
            s_axi_rlast_r  = 1'b1;
        end else if (cpu_st_q == CPU_RD_RESP) begin
            s_axi_rvalid_r = 1'b1;
        end else if (cpu_st_q == CPU_BYP_RD_WAIT) begin
            s_axi_rvalid_r = M_AXI_RVALID;
            s_axi_rdata_r  = M_AXI_RDATA;
            s_axi_rresp_r  = M_AXI_RRESP;
            s_axi_rlast_r  = M_AXI_RLAST;
        end
    end

    always_comb begin
        s_axi_bvalid_r = 1'b0;
        s_axi_bid_r    = req_id_q;
        s_axi_bresp_r  = resp_bresp_q;

        if (wr_probe_hit_em) begin
            s_axi_bvalid_r = 1'b1;
            s_axi_bresp_r  = 2'b00;
        end else if ((cpu_st_q == CPU_MISS_RD_WAIT) && req_is_wr_q && !snp_probe_active && M_AXI_RVALID) begin
            s_axi_bvalid_r = 1'b1;
            s_axi_bresp_r  = 2'b00;
        end else if ((cpu_st_q == CPU_UPG_WAIT_B) && !snp_probe_active && M_AXI_BVALID) begin
            s_axi_bvalid_r = 1'b1;
            s_axi_bresp_r  = M_AXI_BRESP;
        end else if (cpu_st_q == CPU_WR_RESP) begin
            s_axi_bvalid_r = 1'b1;
        end else if (cpu_st_q == CPU_BYP_WR_WAIT) begin
            s_axi_bvalid_r = M_AXI_BVALID;
            s_axi_bresp_r  = M_AXI_BRESP;
        end
    end

    // -------------------------------------------------------------------------
    // 0-bubble miss/upgrade launch helpers
    // -------------------------------------------------------------------------
    logic req_full_word_wr;
    logic probe_rd_clean_miss;
    logic probe_wr_need_ru;
    logic probe_wr_need_upg;
    logic wb_b_to_miss_rd;
    logic wb_b_to_upg;

    assign req_full_word_wr    = (req_wstrb_q == {p_strb_w{1'b1}});
    assign probe_rd_clean_miss = (cpu_st_q == CPU_RD_PROBE) && !cpu_hit_any && !miss_vic_dirty;
    assign probe_wr_need_ru    = (cpu_st_q == CPU_WR_PROBE) && !wr_probe_hit_em && !req_full_word_wr &&
                                 (cpu_hit_any || !miss_vic_dirty);
    assign probe_wr_need_upg   = (cpu_st_q == CPU_WR_PROBE) && !wr_probe_hit_em && req_full_word_wr &&
                                 (cpu_hit_any || !miss_vic_dirty);
    assign wb_b_to_miss_rd     = (cpu_st_q == CPU_WB_WAIT_B) && !snp_probe_active && M_AXI_BVALID &&
                                 (wb_next_st_q == CPU_MISS_RD_REQ);
    assign wb_b_to_upg         = (cpu_st_q == CPU_WB_WAIT_B) && !snp_probe_active && M_AXI_BVALID &&
                                 (wb_next_st_q == CPU_UPG_REQ);

    // -------------------------------------------------------------------------
    // Downstream M_AXI master outputs (registered state + 0-bubble launch)
    // -------------------------------------------------------------------------
    always_comb begin
        m_axi_arvalid_r = 1'b0;
        m_axi_arid_r    = '0;
        m_axi_araddr_r  = {req_addr_q[C_AXI_ADDR_WIDTH-1:p_word_off_w], {p_word_off_w{1'b0}}};
        m_axi_arlen_r   = 8'd0;
        m_axi_arsize_r  = p_word_size;
        m_axi_arburst_r = 2'b01;
        m_axi_arlock_r  = 1'b0;
        m_axi_arcache_r = 4'b1111;
        m_axi_arprot_r  = 3'b000;
        m_axi_arqos_r   = p_qos_normal;
        m_axi_aratop_r  = '0;

        if ((cpu_st_q == CPU_MISS_RD_REQ) || probe_rd_clean_miss || probe_wr_need_ru || wb_b_to_miss_rd) begin
            m_axi_arvalid_r = 1'b1;
            m_axi_arid_r    = req_id_q;
            m_axi_arqos_r   = req_is_wr_q ? p_qos_wb_or_ru : p_qos_normal;
        end else if (cpu_st_q == CPU_BYP_RD_REQ) begin
            m_axi_arvalid_r = 1'b1;
            m_axi_arid_r    = req_id_q;
            m_axi_araddr_r  = req_addr_q;
            m_axi_arlen_r   = req_len_q;
            m_axi_arsize_r  = req_size_q;
            m_axi_arburst_r = req_burst_q;
            m_axi_arlock_r  = req_lock_q;
            m_axi_arcache_r = req_cache_q;
            m_axi_arprot_r  = req_prot_q;
            m_axi_arqos_r   = p_qos_normal;
            m_axi_aratop_r  = req_atop_q;
        end
    end

    assign M_AXI_RREADY = ((cpu_st_q == CPU_MISS_RD_WAIT) && !snp_probe_active) ||
                          ((cpu_st_q == CPU_BYP_RD_WAIT)  && S_AXI_RREADY);

    always_comb begin
        m_axi_awvalid_r = 1'b0;
        m_axi_awid_r    = req_id_q;
        m_axi_awaddr_r  = req_addr_q;
        m_axi_awlen_r   = 8'd0;
        m_axi_awsize_r  = p_word_size;
        m_axi_awburst_r = 2'b01;
        m_axi_awlock_r  = 1'b0;
        m_axi_awcache_r = 4'b1111;
        m_axi_awprot_r  = 3'b000;
        m_axi_awqos_r   = p_qos_normal;
        m_axi_awatop_r  = '0;

        m_axi_wvalid_r  = 1'b0;
        m_axi_wdata_r   = req_wdata_q;
        m_axi_wstrb_r   = req_wstrb_q;
        m_axi_wlast_r   = 1'b1;

        if (cpu_st_q == CPU_WB_REQ) begin
            m_axi_awvalid_r = !wb_aw_done_q;
            m_axi_awaddr_r  = vic_addr_q;
            m_axi_awqos_r   = p_qos_wb_or_ru;
            m_axi_wvalid_r  = !wb_w_done_q;
            m_axi_wdata_r   = vic_data_q;
            m_axi_wstrb_r   = {p_strb_w{1'b1}};
            m_axi_wlast_r   = 1'b1;
        end else if (cpu_st_q == CPU_UPG_REQ) begin
            m_axi_awvalid_r = !upg_aw_done_q;
            m_axi_awaddr_r  = {req_addr_q[C_AXI_ADDR_WIDTH-1:p_word_off_w], {p_word_off_w{1'b0}}};
            m_axi_awqos_r   = p_qos_make_unique;
            m_axi_wvalid_r  = !upg_w_done_q;
            m_axi_wdata_r   = req_wdata_q;
            m_axi_wstrb_r   = {p_strb_w{1'b1}};
            m_axi_wlast_r   = 1'b1;
        end else if (probe_wr_need_upg || wb_b_to_upg) begin
            m_axi_awvalid_r = 1'b1;
            m_axi_awaddr_r  = {req_addr_q[C_AXI_ADDR_WIDTH-1:p_word_off_w], {p_word_off_w{1'b0}}};
            m_axi_awqos_r   = p_qos_make_unique;
            m_axi_wvalid_r  = 1'b1;
            m_axi_wdata_r   = req_wdata_q;
            m_axi_wstrb_r   = {p_strb_w{1'b1}};
            m_axi_wlast_r   = 1'b1;
        end else if (cpu_st_q == CPU_BYP_WR_REQ) begin
            m_axi_awvalid_r = !byp_aw_done_q;
            m_axi_awaddr_r  = req_addr_q;
            m_axi_awlen_r   = req_len_q;
            m_axi_awsize_r  = req_size_q;
            m_axi_awburst_r = req_burst_q;
            m_axi_awlock_r  = req_lock_q;
            m_axi_awcache_r = req_cache_q;
            m_axi_awprot_r  = req_prot_q;
            m_axi_awqos_r   = p_qos_normal;
            m_axi_awatop_r  = req_atop_q;

            if (!byp_w_done_q) begin
                if (req_has_w_q) begin
                    m_axi_wvalid_r = 1'b1;
                    m_axi_wdata_r  = req_wdata_q;
                    m_axi_wstrb_r  = req_wstrb_q;
                    m_axi_wlast_r  = req_wlast_q;
                end else begin
                    m_axi_wvalid_r = S_AXI_WVALID;
                    m_axi_wdata_r  = S_AXI_WDATA;
                    m_axi_wstrb_r  = S_AXI_WSTRB;
                    m_axi_wlast_r  = S_AXI_WLAST;
                end
            end
        end
    end

    assign M_AXI_BREADY = ((cpu_st_q == CPU_WB_WAIT_B)   && !snp_probe_active) ||
                          ((cpu_st_q == CPU_UPG_WAIT_B)  && !snp_probe_active) ||
                          ((cpu_st_q == CPU_BYP_WR_WAIT) && S_AXI_BREADY);

    // -------------------------------------------------------------------------
    // RAM read index selection
    // -------------------------------------------------------------------------
    logic               ram_rd_en;
    logic [p_idx_w-1:0] ram_rd_idx;

    always_comb begin
        ram_rd_en  = 1'b0;
        ram_rd_idx = '0;
        if (snp_fire && f_in_cache_range(i_snp_req_addr)) begin
            ram_rd_en  = 1'b1;
            ram_rd_idx = f_idx(i_snp_req_addr);
        end else if (cpu_ar_accept && ar_in_range) begin
            ram_rd_en  = 1'b1;
            ram_rd_idx = f_idx(S_AXI_ARADDR);
        end else if (cpu_aw_accept && aw_in_range) begin
            ram_rd_en  = 1'b1;
            ram_rd_idx = f_idx(S_AXI_AWADDR);
        end
    end

    // -------------------------------------------------------------------------
    // RAM write control (mutually exclusive: SNP_PROBE vs CPU write/fill)
    // -------------------------------------------------------------------------
    logic [3:0]                  ram_wr_way_oh;
    logic                        ram_wr_dat_en;
    logic                        ram_wr_tag_en;
    logic [p_idx_w-1:0]          ram_wr_idx;
    logic [p_tag_w-1:0]          ram_wr_tag;
    logic [1:0]                  ram_wr_st;
    logic                        ram_wr_val;
    logic [C_AXI_DATA_WIDTH-1:0] ram_wr_dat;

    logic                        plru_wr_en;
    logic [p_idx_w-1:0]          plru_wr_idx;
    logic [2:0]                  plru_wr_val;

    logic m_r_fill_fire;
    logic m_b_upg_fire;
    logic m_b_wb_fire;
    assign m_r_fill_fire = (cpu_st_q == CPU_MISS_RD_WAIT) && M_AXI_RVALID && M_AXI_RREADY;
    assign m_b_upg_fire  = (cpu_st_q == CPU_UPG_WAIT_B)   && M_AXI_BVALID && M_AXI_BREADY;
    assign m_b_wb_fire   = (cpu_st_q == CPU_WB_WAIT_B)    && M_AXI_BVALID && M_AXI_BREADY;

    logic [3:0] vic_way_oh;
    always_comb begin
        vic_way_oh = 4'b0000;
        vic_way_oh[vic_way_q] = 1'b1;
    end

    always_comb begin
        ram_wr_way_oh = 4'b0000;
        ram_wr_dat_en = 1'b0;
        ram_wr_tag_en = 1'b0;
        ram_wr_idx    = req_idx;
        ram_wr_tag    = req_tag;
        ram_wr_st     = p_mesi_i;
        ram_wr_val    = 1'b0;
        ram_wr_dat    = '0;

        plru_wr_en    = 1'b0;
        plru_wr_idx   = req_idx;
        plru_wr_val   = f_plru_update(eff_plru, cpu_hit_way);

        if (snp_probe_active && snp_hit_any) begin
            ram_wr_way_oh = snp_hit_oh;
            ram_wr_idx    = snp_idx;
            ram_wr_st     = snp_is_unique_q ? p_mesi_i : p_mesi_s;
            ram_wr_val    = !snp_is_unique_q;
        end else if (rd_probe_hit) begin
            plru_wr_en    = 1'b1;
            plru_wr_idx   = req_idx;
            plru_wr_val   = f_plru_update(eff_plru, cpu_hit_way);
        end else if (wr_probe_hit_em) begin
            ram_wr_way_oh = cpu_hit_oh;
            ram_wr_dat_en = 1'b1;
            ram_wr_idx    = req_idx;
            ram_wr_st     = p_mesi_m;
            ram_wr_val    = 1'b1;
            ram_wr_dat    = f_merge_bytes(cpu_hit_data, req_wdata_q, req_wstrb_q);
            plru_wr_en    = 1'b1;
            plru_wr_idx   = req_idx;
            plru_wr_val   = f_plru_update(eff_plru, cpu_hit_way);
        end else if ((cpu_st_q == CPU_BYP_PROBE) && cpu_hit_any && (cpu_hit_st != p_mesi_m)) begin
            ram_wr_way_oh = cpu_hit_oh;
            ram_wr_idx    = req_idx;
            ram_wr_st     = p_mesi_i;
            ram_wr_val    = 1'b0;
        end else if (m_b_wb_fire) begin
            ram_wr_way_oh = vic_way_oh;
            ram_wr_idx    = req_idx;
            ram_wr_st     = p_mesi_i;
            ram_wr_val    = 1'b0;
        end else if (m_b_upg_fire) begin
            ram_wr_way_oh = vic_way_oh;
            ram_wr_dat_en = 1'b1;
            ram_wr_tag_en = 1'b1;
            ram_wr_idx    = req_idx;
            ram_wr_tag    = req_tag;
            ram_wr_st     = p_mesi_m;
            ram_wr_val    = 1'b1;
            ram_wr_dat    = req_wdata_q;
            plru_wr_en    = 1'b1;
            plru_wr_idx   = req_idx;
            plru_wr_val   = f_plru_update(vic_plru_q, vic_way_q);
        end else if (m_r_fill_fire) begin
            ram_wr_way_oh = vic_way_oh;
            ram_wr_dat_en = 1'b1;
            ram_wr_tag_en = 1'b1;
            ram_wr_idx    = req_idx;
            ram_wr_tag    = req_tag;
            ram_wr_val    = 1'b1;
            plru_wr_en    = 1'b1;
            plru_wr_idx   = req_idx;
            plru_wr_val   = f_plru_update(vic_plru_q, vic_way_q);
            if (req_is_wr_q) begin
                ram_wr_st  = p_mesi_m;
                ram_wr_dat = f_merge_bytes(M_AXI_RDATA, req_wdata_q, req_wstrb_q);
            end else begin
                ram_wr_st  = i_m_axi_r_unique ? p_mesi_e : p_mesi_s;
                ram_wr_dat = M_AXI_RDATA;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Synchronous RAM read/write block (no reset on data/tag/PLRU arrays)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (ram_rd_en) begin
            rd_tag_w0_q <= tag_ram_w0[ram_rd_idx];
            rd_tag_w1_q <= tag_ram_w1[ram_rd_idx];
            rd_tag_w2_q <= tag_ram_w2[ram_rd_idx];
            rd_tag_w3_q <= tag_ram_w3[ram_rd_idx];
            rd_st_w0_q  <= st_ram_w0[ram_rd_idx];
            rd_st_w1_q  <= st_ram_w1[ram_rd_idx];
            rd_st_w2_q  <= st_ram_w2[ram_rd_idx];
            rd_st_w3_q  <= st_ram_w3[ram_rd_idx];
            rd_val_w0_q <= val_w0_q[ram_rd_idx];
            rd_val_w1_q <= val_w1_q[ram_rd_idx];
            rd_val_w2_q <= val_w2_q[ram_rd_idx];
            rd_val_w3_q <= val_w3_q[ram_rd_idx];
            rd_dat_w0_q <= dat_ram_w0[ram_rd_idx];
            rd_dat_w1_q <= dat_ram_w1[ram_rd_idx];
            rd_dat_w2_q <= dat_ram_w2[ram_rd_idx];
            rd_dat_w3_q <= dat_ram_w3[ram_rd_idx];
            rd_plru_q   <= plru_ram[ram_rd_idx];
        end

        if (ram_wr_way_oh[0]) begin
            st_ram_w0[ram_wr_idx] <= ram_wr_st;
            if (ram_wr_tag_en) tag_ram_w0[ram_wr_idx] <= ram_wr_tag;
            if (ram_wr_dat_en) dat_ram_w0[ram_wr_idx] <= ram_wr_dat;
        end
        if (ram_wr_way_oh[1]) begin
            st_ram_w1[ram_wr_idx] <= ram_wr_st;
            if (ram_wr_tag_en) tag_ram_w1[ram_wr_idx] <= ram_wr_tag;
            if (ram_wr_dat_en) dat_ram_w1[ram_wr_idx] <= ram_wr_dat;
        end
        if (ram_wr_way_oh[2]) begin
            st_ram_w2[ram_wr_idx] <= ram_wr_st;
            if (ram_wr_tag_en) tag_ram_w2[ram_wr_idx] <= ram_wr_tag;
            if (ram_wr_dat_en) dat_ram_w2[ram_wr_idx] <= ram_wr_dat;
        end
        if (ram_wr_way_oh[3]) begin
            st_ram_w3[ram_wr_idx] <= ram_wr_st;
            if (ram_wr_tag_en) tag_ram_w3[ram_wr_idx] <= ram_wr_tag;
            if (ram_wr_dat_en) dat_ram_w3[ram_wr_idx] <= ram_wr_dat;
        end

        if (plru_wr_en) begin
            plru_ram[plru_wr_idx] <= plru_wr_val;
        end
    end

    // -------------------------------------------------------------------------
    // Control, valid bits, and Snoop/CPU FSMs
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            val_w0_q           <= '0;
            val_w1_q           <= '0;
            val_w2_q           <= '0;
            val_w3_q           <= '0;
            cpu_st_q           <= CPU_IDLE;
            wb_next_st_q       <= CPU_IDLE;
            snp_st_q           <= SNP_IDLE;
            req_is_wr_q        <= 1'b0;
            req_id_q           <= '0;
            req_addr_q         <= '0;
            req_len_q          <= 8'd0;
            req_size_q         <= 3'd0;
            req_burst_q        <= 2'd0;
            req_lock_q         <= 1'b0;
            req_cache_q        <= 4'd0;
            req_prot_q         <= 3'd0;
            req_atop_q         <= '0;
            req_wdata_q        <= '0;
            req_wstrb_q        <= '0;
            req_wlast_q        <= 1'b0;
            req_has_w_q        <= 1'b0;
            vic_way_q          <= 2'd0;
            vic_plru_q         <= 3'd0;
            vic_addr_q         <= '0;
            vic_data_q         <= '0;
            wb_aw_done_q       <= 1'b0;
            wb_w_done_q        <= 1'b0;
            upg_aw_done_q      <= 1'b0;
            upg_w_done_q       <= 1'b0;
            byp_aw_done_q      <= 1'b0;
            byp_w_done_q       <= 1'b0;
            resp_rdata_q       <= '0;
            resp_rresp_q       <= 2'b00;
            resp_bresp_q       <= 2'b00;
            fwd_way_oh_q       <= 4'b0000;
            fwd_plru_q         <= 3'd0;
            fwd_dat_q          <= '0;
            snp_addr_q         <= '0;
            snp_is_unique_q    <= 1'b0;
            snp_rsp_has_data_q <= 1'b0;
            snp_rsp_data_q     <= '0;
            snp_rsp_resp_q     <= chi_pkg::p_resp_i;
            stat_access_q      <= 1'b0;
            stat_hit_q         <= 1'b0;
            stat_snoop_inv_q   <= 1'b0;
        end else begin
            stat_access_q    <= 1'b0;
            stat_hit_q       <= 1'b0;
            stat_snoop_inv_q <= 1'b0;

            if (can_pipe_wr_hit && ram_rd_en && (ram_rd_idx == req_idx)) begin
                fwd_way_oh_q <= cpu_hit_oh;
                fwd_plru_q   <= plru_wr_val;
                fwd_dat_q    <= ram_wr_dat;
            end else begin
                fwd_way_oh_q <= 4'b0000;
            end

            // Update valid arrays in sync with RAM writes
            if (ram_wr_way_oh[0]) val_w0_q[ram_wr_idx] <= ram_wr_val;
            if (ram_wr_way_oh[1]) val_w1_q[ram_wr_idx] <= ram_wr_val;
            if (ram_wr_way_oh[2]) val_w2_q[ram_wr_idx] <= ram_wr_val;
            if (ram_wr_way_oh[3]) val_w3_q[ram_wr_idx] <= ram_wr_val;

            // -----------------------------------------------------------------
            // Snoop Steal FSM
            // -----------------------------------------------------------------
            case (snp_st_q)
                SNP_IDLE: begin
                    if (snp_fire) begin
                        snp_addr_q      <= i_snp_req_addr;
                        snp_is_unique_q <= i_snp_req_is_unique;
                        if (f_in_cache_range(i_snp_req_addr)) begin
                            snp_st_q <= SNP_PROBE;
                        end else begin
                            snp_rsp_has_data_q <= 1'b0;
                            snp_rsp_data_q     <= '0;
                            snp_rsp_resp_q     <= chi_pkg::p_resp_i;
                            snp_st_q           <= SNP_RSP;
                        end
                    end
                end

                SNP_PROBE: begin
                    if (snp_hit_any) begin
                        snp_rsp_has_data_q <= (snp_hit_st == p_mesi_m);
                        snp_rsp_data_q     <= snp_hit_data;
                        snp_rsp_resp_q     <= snp_is_unique_q ? chi_pkg::p_resp_i
                                                              : chi_pkg::p_resp_sc;
                        if (snp_is_unique_q) begin
                            stat_snoop_inv_q <= 1'b1;
                        end
                    end else begin
                        snp_rsp_has_data_q <= 1'b0;
                        snp_rsp_data_q     <= '0;
                        snp_rsp_resp_q     <= chi_pkg::p_resp_i;
                    end
                    snp_st_q <= SNP_RSP;
                end

                SNP_RSP: begin
                    if (snp_rsp_fire) begin
                        snp_st_q <= SNP_IDLE;
                    end
                end

                default: begin
                    snp_st_q <= SNP_IDLE;
                end
            endcase

            // -----------------------------------------------------------------
            // CPU Request FSM
            // -----------------------------------------------------------------
            case (cpu_st_q)
                CPU_IDLE: begin
                    if (cpu_ar_accept) begin
                        req_is_wr_q <= 1'b0;
                        req_id_q    <= S_AXI_ARID;
                        req_addr_q  <= S_AXI_ARADDR;
                        req_len_q   <= S_AXI_ARLEN;
                        req_size_q  <= S_AXI_ARSIZE;
                        req_burst_q <= S_AXI_ARBURST;
                        req_lock_q  <= S_AXI_ARLOCK;
                        req_cache_q <= S_AXI_ARCACHE;
                        req_prot_q  <= S_AXI_ARPROT;
                        req_atop_q  <= S_AXI_ARATOP;
                        if (ar_cacheable) begin
                            stat_access_q <= 1'b1;
                            cpu_st_q      <= CPU_RD_PROBE;
                        end else if (ar_in_range) begin
                            cpu_st_q <= CPU_BYP_PROBE;
                        end else begin
                            cpu_st_q <= CPU_BYP_RD_REQ;
                        end
                    end else if (cpu_aw_accept) begin
                        req_is_wr_q   <= 1'b1;
                        req_id_q      <= S_AXI_AWID;
                        req_addr_q    <= S_AXI_AWADDR;
                        req_len_q     <= S_AXI_AWLEN;
                        req_size_q    <= S_AXI_AWSIZE;
                        req_burst_q   <= S_AXI_AWBURST;
                        req_lock_q    <= S_AXI_AWLOCK;
                        req_cache_q   <= S_AXI_AWCACHE;
                        req_prot_q    <= S_AXI_AWPROT;
                        req_atop_q    <= S_AXI_AWATOP;
                        req_wdata_q   <= S_AXI_WDATA;
                        req_wstrb_q   <= S_AXI_WSTRB;
                        req_wlast_q   <= S_AXI_WLAST;
                        req_has_w_q   <= !cpu_byp_aw_burst;
                        byp_aw_done_q <= 1'b0;
                        byp_w_done_q  <= 1'b0;
                        if (aw_cacheable) begin
                            stat_access_q <= 1'b1;
                            cpu_st_q      <= CPU_WR_PROBE;
                        end else if (aw_in_range) begin
                            cpu_st_q <= CPU_BYP_PROBE;
                        end else begin
                            cpu_st_q <= CPU_BYP_WR_REQ;
                        end
                    end
                end

                CPU_RD_PROBE: begin
                    if (cpu_hit_any) begin
                        stat_hit_q <= 1'b1;
                        if (S_AXI_RREADY) begin
                            if (cpu_ar_accept) begin
                                req_is_wr_q <= 1'b0;
                                req_id_q    <= S_AXI_ARID;
                                req_addr_q  <= S_AXI_ARADDR;
                                req_len_q   <= S_AXI_ARLEN;
                                req_size_q  <= S_AXI_ARSIZE;
                                req_burst_q <= S_AXI_ARBURST;
                                req_lock_q  <= S_AXI_ARLOCK;
                                req_cache_q <= S_AXI_ARCACHE;
                                req_prot_q  <= S_AXI_ARPROT;
                                req_atop_q  <= S_AXI_ARATOP;
                                if (ar_cacheable) begin
                                    stat_access_q <= 1'b1;
                                    cpu_st_q      <= CPU_RD_PROBE;
                                end else if (ar_in_range) begin
                                    cpu_st_q <= CPU_BYP_PROBE;
                                end else begin
                                    cpu_st_q <= CPU_BYP_RD_REQ;
                                end
                            end else if (cpu_aw_accept) begin
                                req_is_wr_q   <= 1'b1;
                                req_id_q      <= S_AXI_AWID;
                                req_addr_q    <= S_AXI_AWADDR;
                                req_len_q     <= S_AXI_AWLEN;
                                req_size_q    <= S_AXI_AWSIZE;
                                req_burst_q   <= S_AXI_AWBURST;
                                req_lock_q    <= S_AXI_AWLOCK;
                                req_cache_q   <= S_AXI_AWCACHE;
                                req_prot_q    <= S_AXI_AWPROT;
                                req_atop_q    <= S_AXI_AWATOP;
                                req_wdata_q   <= S_AXI_WDATA;
                                req_wstrb_q   <= S_AXI_WSTRB;
                                req_wlast_q   <= S_AXI_WLAST;
                                req_has_w_q   <= !cpu_byp_aw_burst;
                                byp_aw_done_q <= 1'b0;
                                byp_w_done_q  <= 1'b0;
                                if (aw_cacheable) begin
                                    stat_access_q <= 1'b1;
                                    cpu_st_q      <= CPU_WR_PROBE;
                                end else if (aw_in_range) begin
                                    cpu_st_q <= CPU_BYP_PROBE;
                                end else begin
                                    cpu_st_q <= CPU_BYP_WR_REQ;
                                end
                            end else begin
                                cpu_st_q <= CPU_IDLE;
                            end
                        end else begin
                            resp_rdata_q <= cpu_hit_data;
                            resp_rresp_q <= 2'b00;
                            cpu_st_q     <= CPU_RD_RESP;
                        end
                    end else begin
                        vic_way_q  <= miss_vic_way;
                        vic_plru_q <= eff_plru;
                        vic_addr_q <= miss_vic_addr;
                        vic_data_q <= miss_vic_data;
                        if (miss_vic_dirty) begin
                            wb_aw_done_q <= 1'b0;
                            wb_w_done_q  <= 1'b0;
                            wb_next_st_q <= CPU_MISS_RD_REQ;
                            cpu_st_q     <= CPU_WB_REQ;
                        end else begin
                            cpu_st_q <= M_AXI_ARREADY ? CPU_MISS_RD_WAIT : CPU_MISS_RD_REQ;
                        end
                    end
                end

                CPU_WR_PROBE: begin
                    if (wr_probe_hit_em) begin
                        stat_hit_q <= 1'b1;
                        if (S_AXI_BREADY) begin
                            if (cpu_ar_accept) begin
                                req_is_wr_q <= 1'b0;
                                req_id_q    <= S_AXI_ARID;
                                req_addr_q  <= S_AXI_ARADDR;
                                req_len_q   <= S_AXI_ARLEN;
                                req_size_q  <= S_AXI_ARSIZE;
                                req_burst_q <= S_AXI_ARBURST;
                                req_lock_q  <= S_AXI_ARLOCK;
                                req_cache_q <= S_AXI_ARCACHE;
                                req_prot_q  <= S_AXI_ARPROT;
                                req_atop_q  <= S_AXI_ARATOP;
                                if (ar_cacheable) begin
                                    stat_access_q <= 1'b1;
                                    cpu_st_q      <= CPU_RD_PROBE;
                                end else if (ar_in_range) begin
                                    cpu_st_q <= CPU_BYP_PROBE;
                                end else begin
                                    cpu_st_q <= CPU_BYP_RD_REQ;
                                end
                            end else if (cpu_aw_accept) begin
                                req_is_wr_q   <= 1'b1;
                                req_id_q      <= S_AXI_AWID;
                                req_addr_q    <= S_AXI_AWADDR;
                                req_len_q     <= S_AXI_AWLEN;
                                req_size_q    <= S_AXI_AWSIZE;
                                req_burst_q   <= S_AXI_AWBURST;
                                req_lock_q    <= S_AXI_AWLOCK;
                                req_cache_q   <= S_AXI_AWCACHE;
                                req_prot_q    <= S_AXI_AWPROT;
                                req_atop_q    <= S_AXI_AWATOP;
                                req_wdata_q   <= S_AXI_WDATA;
                                req_wstrb_q   <= S_AXI_WSTRB;
                                req_wlast_q   <= S_AXI_WLAST;
                                req_has_w_q   <= !cpu_byp_aw_burst;
                                byp_aw_done_q <= 1'b0;
                                byp_w_done_q  <= 1'b0;
                                if (aw_cacheable) begin
                                    stat_access_q <= 1'b1;
                                    cpu_st_q      <= CPU_WR_PROBE;
                                end else if (aw_in_range) begin
                                    cpu_st_q <= CPU_BYP_PROBE;
                                end else begin
                                    cpu_st_q <= CPU_BYP_WR_REQ;
                                end
                            end else begin
                                cpu_st_q <= CPU_IDLE;
                            end
                        end else begin
                            resp_bresp_q <= 2'b00;
                            cpu_st_q     <= CPU_WR_RESP;
                        end
                    end else if (cpu_hit_any) begin
                        // Shared (S) hit: full-word -> MakeUnique, partial -> ReadUnique
                        vic_way_q  <= cpu_hit_way;
                        vic_plru_q <= eff_plru;
                        if (req_full_word_wr) begin
                            upg_aw_done_q <= M_AXI_AWREADY;
                            upg_w_done_q  <= M_AXI_WREADY;
                            cpu_st_q      <= (M_AXI_AWREADY && M_AXI_WREADY)
                                             ? CPU_UPG_WAIT_B : CPU_UPG_REQ;
                        end else begin
                            cpu_st_q <= M_AXI_ARREADY ? CPU_MISS_RD_WAIT : CPU_MISS_RD_REQ;
                        end
                    end else begin
                        // Write miss
                        vic_way_q  <= miss_vic_way;
                        vic_plru_q <= eff_plru;
                        vic_addr_q <= miss_vic_addr;
                        vic_data_q <= miss_vic_data;
                        if (miss_vic_dirty) begin
                            wb_aw_done_q <= 1'b0;
                            wb_w_done_q  <= 1'b0;
                            wb_next_st_q <= req_full_word_wr
                                            ? CPU_UPG_REQ : CPU_MISS_RD_REQ;
                            cpu_st_q     <= CPU_WB_REQ;
                        end else if (req_full_word_wr) begin
                            upg_aw_done_q <= M_AXI_AWREADY;
                            upg_w_done_q  <= M_AXI_WREADY;
                            cpu_st_q      <= (M_AXI_AWREADY && M_AXI_WREADY)
                                             ? CPU_UPG_WAIT_B : CPU_UPG_REQ;
                        end else begin
                            cpu_st_q <= M_AXI_ARREADY ? CPU_MISS_RD_WAIT : CPU_MISS_RD_REQ;
                        end
                    end
                end

                CPU_BYP_PROBE: begin
                    if (cpu_hit_any && (cpu_hit_st == p_mesi_m)) begin
                        vic_way_q    <= cpu_hit_way;
                        vic_plru_q   <= eff_plru;
                        vic_addr_q   <= f_rebuild_addr(req_tag, req_idx);
                        vic_data_q   <= cpu_hit_data;
                        wb_aw_done_q <= 1'b0;
                        wb_w_done_q  <= 1'b0;
                        wb_next_st_q <= req_is_wr_q ? CPU_BYP_WR_REQ : CPU_BYP_RD_REQ;
                        cpu_st_q     <= CPU_WB_REQ;
                    end else begin
                        cpu_st_q <= req_is_wr_q ? CPU_BYP_WR_REQ : CPU_BYP_RD_REQ;
                    end
                end

                CPU_WB_REQ: begin
                    logic aw_done_nxt;
                    logic w_done_nxt;
                    aw_done_nxt = wb_aw_done_q || (m_axi_awvalid_r && M_AXI_AWREADY);
                    w_done_nxt  = wb_w_done_q  || (m_axi_wvalid_r  && M_AXI_WREADY);
                    wb_aw_done_q <= aw_done_nxt;
                    wb_w_done_q  <= w_done_nxt;
                    if (aw_done_nxt && w_done_nxt) begin
                        cpu_st_q <= CPU_WB_WAIT_B;
                    end
                end

                CPU_WB_WAIT_B: begin
                    if (m_b_wb_fire) begin
                        byp_aw_done_q <= 1'b0;
                        byp_w_done_q  <= 1'b0;
                        if (wb_next_st_q == CPU_MISS_RD_REQ) begin
                            upg_aw_done_q <= 1'b0;
                            upg_w_done_q  <= 1'b0;
                            cpu_st_q      <= M_AXI_ARREADY ? CPU_MISS_RD_WAIT : CPU_MISS_RD_REQ;
                        end else if (wb_next_st_q == CPU_UPG_REQ) begin
                            upg_aw_done_q <= M_AXI_AWREADY;
                            upg_w_done_q  <= M_AXI_WREADY;
                            cpu_st_q      <= (M_AXI_AWREADY && M_AXI_WREADY)
                                             ? CPU_UPG_WAIT_B : CPU_UPG_REQ;
                        end else begin
                            upg_aw_done_q <= 1'b0;
                            upg_w_done_q  <= 1'b0;
                            cpu_st_q      <= wb_next_st_q;
                        end
                    end
                end

                CPU_MISS_RD_REQ: begin
                    if (m_axi_arvalid_r && M_AXI_ARREADY) begin
                        cpu_st_q <= CPU_MISS_RD_WAIT;
                    end
                end

                CPU_MISS_RD_WAIT: begin
                    if (m_r_fill_fire) begin
                        if (req_is_wr_q) begin
                            if (S_AXI_BREADY) begin
                                cpu_st_q <= CPU_IDLE;
                            end else begin
                                resp_bresp_q <= 2'b00;
                                cpu_st_q     <= CPU_WR_RESP;
                            end
                        end else begin
                            if (S_AXI_RREADY) begin
                                cpu_st_q <= CPU_IDLE;
                            end else begin
                                resp_rdata_q <= M_AXI_RDATA;
                                resp_rresp_q <= M_AXI_RRESP;
                                cpu_st_q     <= CPU_RD_RESP;
                            end
                        end
                    end
                end

                CPU_UPG_REQ: begin
                    logic aw_done_nxt;
                    logic w_done_nxt;
                    aw_done_nxt = upg_aw_done_q || (m_axi_awvalid_r && M_AXI_AWREADY);
                    w_done_nxt  = upg_w_done_q  || (m_axi_wvalid_r  && M_AXI_WREADY);
                    upg_aw_done_q <= aw_done_nxt;
                    upg_w_done_q  <= w_done_nxt;
                    if (aw_done_nxt && w_done_nxt) begin
                        cpu_st_q <= CPU_UPG_WAIT_B;
                    end
                end

                CPU_UPG_WAIT_B: begin
                    if (m_b_upg_fire) begin
                        if (S_AXI_BREADY) begin
                            cpu_st_q <= CPU_IDLE;
                        end else begin
                            resp_bresp_q <= M_AXI_BRESP;
                            cpu_st_q     <= CPU_WR_RESP;
                        end
                    end
                end

                CPU_RD_RESP: begin
                    if (S_AXI_RREADY) begin
                        cpu_st_q <= CPU_IDLE;
                    end
                end

                CPU_WR_RESP: begin
                    if (S_AXI_BREADY) begin
                        cpu_st_q <= CPU_IDLE;
                    end
                end

                CPU_BYP_RD_REQ: begin
                    if (m_axi_arvalid_r && M_AXI_ARREADY) begin
                        cpu_st_q <= CPU_BYP_RD_WAIT;
                    end
                end

                CPU_BYP_RD_WAIT: begin
                    if (M_AXI_RVALID && M_AXI_RREADY && M_AXI_RLAST) begin
                        cpu_st_q <= CPU_IDLE;
                    end
                end

                CPU_BYP_WR_REQ: begin
                    logic aw_done_nxt;
                    logic w_done_nxt;
                    aw_done_nxt = byp_aw_done_q || (m_axi_awvalid_r && M_AXI_AWREADY);
                    w_done_nxt  = byp_w_done_q  || (m_axi_wvalid_r && M_AXI_WREADY && m_axi_wlast_r);
                    byp_aw_done_q <= aw_done_nxt;
                    byp_w_done_q  <= w_done_nxt;
                    if (aw_done_nxt && w_done_nxt) begin
                        cpu_st_q <= CPU_BYP_WR_WAIT;
                    end
                end

                CPU_BYP_WR_WAIT: begin
                    if (M_AXI_BVALID && M_AXI_BREADY) begin
                        cpu_st_q <= CPU_IDLE;
                    end
                end

                default: begin
                    cpu_st_q <= CPU_IDLE;
                end
            endcase
        end
    end


endmodule
