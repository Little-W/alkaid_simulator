/*
 * Core-Integrated 2-Way Set-Associative L1 Data Cache (16 KB, 32B Line)
 * Write-Through with 4-Entry Non-Blocking Write Buffer + Synchronous BRAM Tag/Data
 *
 * - Sits directly between exu_lsu and core_m1_axi_arb / M1_AXI inside core_top
 * - Synchronous Block RAMs for both Tag (256x14 x 2 ways -> 2 RAMB18E1) and
 *   Data (1024x64 x 2 ways -> 4 RAMB36E1) with single muxed write port & byte-write-enable
 * - Valid and LRU bits kept in small FFs
 * - Fully registered Slave AXI R/B outputs (zero combinational BRAM-to-output path at 150 MHz)
 * - 1-cycle non-blocking DDR store accept (AW/W independent accept -> WBUF + pipelined tag/data update)
 * - 4-beat INCR burst refill (ARLEN=3, 32-byte line) on DDR load misses
 * - Full coherence for Sv39 PTW (via wbuf_busy_o -> core_m1_axi_arb), fence/fence.i/sfence.vma,
 *   MMIO (< 0x8000_0000), and AMO/LR/SC (ARLOCK/AWLOCK bypass + set invalidation)
 */

`include "defines.svh"

module core_dcache #(
    parameter int ID_WIDTH         = 2,
    parameter int ADDR_WIDTH       = 64,
    parameter int DATA_WIDTH       = 64,
    parameter logic [ADDR_WIDTH-1:0] CACHE_BASE_ADDR  = 64'h0000_0000_8000_0000,
    parameter int CACHE_ADDR_WIDTH = 27,   // 128 MB DDR window
    parameter int NUM_SETS         = 256,  // 256 sets x 2 ways x 32B = 16 KB
    parameter int LINE_WORDS       = 4,    // 4 x 64-bit beats = 32B line
    parameter int WBUF_DEPTH       = 4     // 4-entry non-blocking write buffer
) (
    input  wire                      clk,
    input  wire                      rst_n,

    // Busy indicator for PTW / fence / fence.i / sfence.vma drain synchronization
    output wire                      wbuf_busy_o,
    // Deterministic 1-cycle hit lookahead (tied 0 with synchronous BRAM tags)
    output wire                      dcache_hit_lookahead_o,

    // Slave AXI4 Interface (from exu_lsu)
    input  wire [ID_WIDTH-1:0]       S_AXI_AWID,
    input  wire [ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [7:0]                S_AXI_AWLEN,
    input  wire [2:0]                S_AXI_AWSIZE,
    input  wire [1:0]                S_AXI_AWBURST,
    input  wire                      S_AXI_AWLOCK,
    input  wire [3:0]                S_AXI_AWCACHE,
    input  wire [2:0]                S_AXI_AWPROT,
    input  wire [3:0]                S_AXI_AWQOS,
    input  wire                      S_AXI_AWVALID,
    output wire                      S_AXI_AWREADY,

    input  wire [DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [DATA_WIDTH/8-1:0]   S_AXI_WSTRB,
    input  wire                      S_AXI_WLAST,
    input  wire                      S_AXI_WVALID,
    output wire                      S_AXI_WREADY,

    output wire [ID_WIDTH-1:0]       S_AXI_BID,
    output wire [1:0]                S_AXI_BRESP,
    output wire                      S_AXI_BVALID,
    input  wire                      S_AXI_BREADY,

    input  wire [ID_WIDTH-1:0]       S_AXI_ARID,
    input  wire [ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [7:0]                S_AXI_ARLEN,
    input  wire [2:0]                S_AXI_ARSIZE,
    input  wire [1:0]                S_AXI_ARBURST,
    input  wire                      S_AXI_ARLOCK,
    input  wire [3:0]                S_AXI_ARCACHE,
    input  wire [2:0]                S_AXI_ARPROT,
    input  wire [3:0]                S_AXI_ARQOS,
    input  wire                      S_AXI_ARVALID,
    output wire                      S_AXI_ARREADY,

    output wire [ID_WIDTH-1:0]       S_AXI_RID,
    output wire [DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [1:0]                S_AXI_RRESP,
    output wire                      S_AXI_RLAST,
    output wire                      S_AXI_RVALID,
    input  wire                      S_AXI_RREADY,

    // Master AXI4 Write Interface (to M1_AXI write channels)
    output wire [ID_WIDTH-1:0]       M_AXI_AWID,
    output wire [ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [7:0]                M_AXI_AWLEN,
    output wire [2:0]                M_AXI_AWSIZE,
    output wire [1:0]                M_AXI_AWBURST,
    output wire                      M_AXI_AWLOCK,
    output wire [3:0]                M_AXI_AWCACHE,
    output wire [2:0]                M_AXI_AWPROT,
    output wire [3:0]                M_AXI_AWQOS,
    output wire                      M_AXI_AWVALID,
    input  wire                      M_AXI_AWREADY,

    output wire [DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [DATA_WIDTH/8-1:0]   M_AXI_WSTRB,
    output wire                      M_AXI_WLAST,
    output wire                      M_AXI_WVALID,
    input  wire                      M_AXI_WREADY,

    input  wire [ID_WIDTH-1:0]       M_AXI_BID,
    input  wire [1:0]                M_AXI_BRESP,
    input  wire                      M_AXI_BVALID,
    output wire                      M_AXI_BREADY,

    // Master AXI4 Read Interface (to core_m1_axi_arb s0)
    output wire [ID_WIDTH-1:0]       M_AXI_ARID,
    output wire [ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [7:0]                M_AXI_ARLEN,
    output wire [2:0]                M_AXI_ARSIZE,
    output wire [1:0]                M_AXI_ARBURST,
    output wire                      M_AXI_ARLOCK,
    output wire [3:0]                M_AXI_ARCACHE,
    output wire [2:0]                M_AXI_ARPROT,
    output wire [3:0]                M_AXI_ARQOS,
    output wire                      M_AXI_ARVALID,
    input  wire                      M_AXI_ARREADY,

    input  wire [ID_WIDTH-1:0]       M_AXI_RID,
    input  wire [DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [1:0]                M_AXI_RRESP,
    input  wire                      M_AXI_RLAST,
    input  wire                      M_AXI_RVALID,
    output wire                      M_AXI_RREADY
);

    localparam int STRB_WIDTH = DATA_WIDTH / 8;          // 8
    localparam int BYTE_BITS  = $clog2(STRB_WIDTH);      // 3
    localparam int WORD_BITS  = $clog2(LINE_WORDS);      // 2
    localparam int INDEX_BITS = $clog2(NUM_SETS);        // 8
    localparam int LINE_BITS  = BYTE_BITS + WORD_BITS;   // 5 (32 bytes)
    localparam int TAG_LSB    = LINE_BITS + INDEX_BITS;  // 13
    localparam int TAG_WIDTH  = CACHE_ADDR_WIDTH - TAG_LSB; // 14
    localparam int DATA_DEPTH = NUM_SETS * LINE_WORDS;   // 1024
    localparam int WBUF_PTR_W = $clog2(WBUF_DEPTH);      // 2
    localparam int WBUF_CNT_W = WBUF_PTR_W + 1;          // 3

    wire unused_s_axi = (^S_AXI_AWLEN) ^ (^S_AXI_AWBURST) ^ (^S_AXI_AWCACHE) ^
                        (^S_AXI_AWQOS) ^ S_AXI_WLAST ^ (^S_AXI_ARLEN) ^
                        (^S_AXI_ARBURST) ^ (^S_AXI_ARCACHE) ^ (^S_AXI_ARQOS) ^
                        (^M_AXI_BID) ^ (^M_AXI_RID);

    typedef enum logic [2:0] {
        ST_IDLE       = 3'd0,
        ST_MISS_WAIT  = 3'd1,
        ST_MISS_AR    = 3'd2,
        ST_MISS_R     = 3'd3,
        ST_BYPASS_AR  = 3'd4,
        ST_BYPASS_R   = 3'd5,
        ST_RESP       = 3'd6,
        ST_BYPASS_W   = 3'd7
    } state_e;

    state_e state_q;

    // Valid bits & LRU in FFs
    logic [NUM_SETS-1:0] valid_w0_q;
    logic [NUM_SETS-1:0] valid_w1_q;
    logic [NUM_SETS-1:0] lru_q;

    // Synchronous Simple-Dual-Port Block RAMs for tags (256x14 x 2 ways -> 2 RAMB18E1)
    logic [TAG_WIDTH-1:0]  tag_ram_w0  [0:NUM_SETS-1];
    logic [TAG_WIDTH-1:0]  tag_ram_w1  [0:NUM_SETS-1];

    // Synchronous Simple-Dual-Port Block RAMs for data (1024x64 x 2 ways -> 4 RAMB36E1)
    logic [DATA_WIDTH-1:0] data_ram_w0 [0:DATA_DEPTH-1];
    logic [DATA_WIDTH-1:0] data_ram_w1 [0:DATA_DEPTH-1];

    // Registered BRAM read outputs
    logic [TAG_WIDTH-1:0]  tag_r0_q;
    logic [TAG_WIDTH-1:0]  tag_r1_q;
    logic [DATA_WIDTH-1:0] data_r0_q;
    logic [DATA_WIDTH-1:0] data_r1_q;

    // Independent AW / W capture latches on Slave port
    logic                    aw_pend_q;
    logic [ID_WIDTH-1:0]     aw_id_q;
    logic [ADDR_WIDTH-1:0]   aw_addr_q;
    logic [2:0]              aw_size_q;
    logic                    aw_lock_q;
    logic [2:0]              aw_prot_q;

    logic                    w_pend_q;
    logic [DATA_WIDTH-1:0]   w_data_q;
    logic [STRB_WIDTH-1:0]   w_strb_q;

    // Pipelined Store Stage 1 registers (tag compare -> data BRAM byte write)
    logic                    st_tag_pend_q;
    logic [TAG_WIDTH-1:0]    st_tag_q;
    logic [INDEX_BITS-1:0]   st_set_q;
    logic [WORD_BITS-1:0]    st_word_q;
    logic [DATA_WIDTH-1:0]   st_data_q;
    logic [STRB_WIDTH-1:0]   st_strb_q;
    logic                    st_v0_q;
    logic                    st_v1_q;

    // Slave B response register
    logic                    b_valid_q;
    logic [ID_WIDTH-1:0]     b_id_q;
    logic [1:0]              b_resp_q;

    // Slave R response registers (clean FF outputs, zero BRAM-to-output path)
    logic                    r_valid_q;
    logic [ID_WIDTH-1:0]     r_id_q;
    logic [DATA_WIDTH-1:0]   r_data_q;
    logic [1:0]              r_resp_q;

    // Load Stage 1 pipeline registers
    logic                    s1_valid_q;
    logic [ADDR_WIDTH-1:0]   s1_addr_q;
    logic [ID_WIDTH-1:0]     s1_id_q;
    logic [2:0]              s1_size_q;
    logic                    s1_lock_q;
    logic [2:0]              s1_prot_q;
    logic                    s1_is_ddr_q;
    logic                    s1_v0_q;
    logic                    s1_v1_q;

    // Miss / refill / bypass tracking
    logic                    refill_way_q;
    logic [WORD_BITS-1:0]    beat_cnt_q;
    logic [DATA_WIDTH-1:0]   miss_rdata_q;
    logic [1:0]              miss_rresp_q;

    // Bypass write tracking
    logic                    bpw_aw_sent_q;
    logic                    bpw_w_sent_q;
    logic [ID_WIDTH-1:0]     bpw_id_q;
    logic [ADDR_WIDTH-1:0]   bpw_addr_q;
    logic [2:0]              bpw_size_q;
    logic                    bpw_lock_q;
    logic                    bpw_is_ddr_q;
    logic [2:0]              bpw_prot_q;
    logic [DATA_WIDTH-1:0]   bpw_data_q;
    logic [STRB_WIDTH-1:0]   bpw_strb_q;

    // =========================================================================
    // Non-Blocking Write Buffer (DDR Write-Through Drain Engine, narrowed addr)
    // =========================================================================
    logic [CACHE_ADDR_WIDTH-1:0] wbuf_addr [0:WBUF_DEPTH-1];
    logic [DATA_WIDTH-1:0]       wbuf_data [0:WBUF_DEPTH-1];
    logic [STRB_WIDTH-1:0]       wbuf_strb [0:WBUF_DEPTH-1];
    logic [2:0]                  wbuf_prot [0:WBUF_DEPTH-1];
    logic [WBUF_PTR_W-1:0]       wbuf_wr_ptr_q;
    logic [WBUF_PTR_W-1:0]       wbuf_rd_ptr_q;
    logic [WBUF_CNT_W-1:0]       wbuf_count_q;
    logic                        wbuf_aw_done_q;
    logic                        wbuf_w_done_q;
    logic [4:0]                  m_b_out_q;

    wire wbuf_full  = (wbuf_count_q == WBUF_CNT_W'(WBUF_DEPTH));
    wire wbuf_empty = (wbuf_count_q == '0) && (m_b_out_q == 5'd0) && !wbuf_aw_done_q && !wbuf_w_done_q;

    // Exported busy signal for PTW / fence / fence.i / sfence.vma
    assign wbuf_busy_o = !wbuf_empty || aw_pend_q || w_pend_q || st_tag_pend_q || (state_q == ST_BYPASS_W);

    // Synchronous BRAM tags -> lookahead disabled cleanly
    assign dcache_hit_lookahead_o = 1'b0;

    // Effective pending store (combining latched + incoming)
    wire                    eff_aw_valid  = aw_pend_q || S_AXI_AWVALID;
    wire [ID_WIDTH-1:0]     eff_aw_id     = aw_pend_q ? aw_id_q   : S_AXI_AWID;
    wire [ADDR_WIDTH-1:0]   eff_aw_addr   = aw_pend_q ? aw_addr_q : S_AXI_AWADDR;
    wire [2:0]              eff_aw_size   = aw_pend_q ? aw_size_q : S_AXI_AWSIZE;
    wire                    eff_aw_lock   = aw_pend_q ? aw_lock_q : S_AXI_AWLOCK;
    wire [2:0]              eff_aw_prot   = aw_pend_q ? aw_prot_q : S_AXI_AWPROT;
    wire                    eff_aw_is_ddr = (eff_aw_addr[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                             CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    wire [TAG_WIDTH-1:0]    eff_aw_tag    = eff_aw_addr[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0]   eff_aw_set    = eff_aw_addr[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]    eff_aw_word   = eff_aw_addr[LINE_BITS-1:BYTE_BITS];

    wire                    eff_w_valid   = w_pend_q || S_AXI_WVALID;
    wire [DATA_WIDTH-1:0]   eff_w_data    = w_pend_q ? w_data_q : S_AXI_WDATA;
    wire [STRB_WIDTH-1:0]   eff_w_strb    = w_pend_q ? w_strb_q : S_AXI_WSTRB;

    wire store_pair_ready   = eff_aw_valid && eff_w_valid;
    wire store_is_cacheable = eff_aw_is_ddr && !eff_aw_lock;

    // Stage 1 Load Hit (from synchronous BRAM tag_r0_q / tag_r1_q; feeds internal FFs only)
    wire [TAG_WIDTH-1:0]    s1_tag    = s1_addr_q[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0]   s1_set    = s1_addr_q[TAG_LSB-1:LINE_BITS];
    wire [INDEX_BITS-1:0]   bpw_set   = bpw_addr_q[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]    s1_word   = s1_addr_q[LINE_BITS-1:BYTE_BITS];
    wire                    s1_hit_w0 = s1_is_ddr_q && !s1_lock_q && s1_v0_q && (tag_r0_q == s1_tag);
    wire                    s1_hit_w1 = s1_is_ddr_q && !s1_lock_q && s1_v1_q && (tag_r1_q == s1_tag);
    wire                    s1_hit    = s1_hit_w0 || s1_hit_w1;

    wire b_slot_free = !b_valid_q || S_AXI_BREADY;
    wire r_slot_free = !r_valid_q || S_AXI_RREADY;

    // Cacheable store launches in ST_IDLE when no Load S1 is active (supports 1 store/cycle pipelining)
    wire launch_cache_store = (state_q == ST_IDLE) && !s1_valid_q &&
                              store_pair_ready && store_is_cacheable &&
                              !wbuf_full && b_slot_free;

    // Bypass/AMO store waits until WBUF, Store S1, and Load S1 are completely empty
    wire launch_bypass_store = (state_q == ST_IDLE) && store_pair_ready && !store_is_cacheable &&
                               wbuf_empty && !st_tag_pend_q && !s1_valid_q && b_slot_free;

    wire store_launched = launch_cache_store || launch_bypass_store;

    // Stage 1 Store tag compare (from synchronous BRAM tag_r0_q / tag_r1_q)
    wire st_hit_w0 = st_tag_pend_q && st_v0_q && (tag_r0_q == st_tag_q);
    wire st_hit_w1 = st_tag_pend_q && st_v1_q && (tag_r1_q == st_tag_q);

    // Slave AW / W ready
    assign S_AXI_AWREADY = !aw_pend_q && (state_q != ST_BYPASS_W);
    assign S_AXI_WREADY  = !w_pend_q  && (state_q != ST_BYPASS_W);

    // Slave B channel (100% FF outputs)
    assign S_AXI_BVALID = b_valid_q;
    assign S_AXI_BID    = b_id_q;
    assign S_AXI_BRESP  = b_resp_q;

    // Stage 0 Load Decode
    wire [INDEX_BITS-1:0] s0_set    = S_AXI_ARADDR[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]  s0_word   = S_AXI_ARADDR[LINE_BITS-1:BYTE_BITS];
    wire                  s0_is_ddr = (S_AXI_ARADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                       CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);

    // Accept Load S0 when ST_IDLE, S1 empty, no pending store or store data write (zero BRAM-to-ARREADY path)
    assign S_AXI_ARREADY = (state_q == ST_IDLE) && !s1_valid_q && !st_tag_pend_q &&
                           !eff_aw_valid && !eff_w_valid;
    wire s0_load_accept  = S_AXI_ARVALID && S_AXI_ARREADY;

    // Slave R channel (100% FF outputs)
    assign S_AXI_RVALID = r_valid_q;
    assign S_AXI_RID    = r_id_q;
    assign S_AXI_RDATA  = r_data_q;
    assign S_AXI_RRESP  = r_resp_q;
    assign S_AXI_RLAST  = 1'b1;

    // Master Read channel
    assign M_AXI_ARVALID = (state_q == ST_MISS_AR) || (state_q == ST_BYPASS_AR);
    assign M_AXI_ARID    = s1_id_q;
    assign M_AXI_ARADDR  = (state_q == ST_MISS_AR) ?
                           {s1_addr_q[ADDR_WIDTH-1:LINE_BITS], {LINE_BITS{1'b0}}} :
                           s1_addr_q;
    assign M_AXI_ARLEN   = (state_q == ST_MISS_AR) ? 8'(LINE_WORDS - 1) : 8'd0;
    assign M_AXI_ARSIZE  = (state_q == ST_MISS_AR) ? BYTE_BITS[2:0] : s1_size_q;
    assign M_AXI_ARBURST = 2'b01;
    assign M_AXI_ARLOCK  = (state_q == ST_BYPASS_AR) ? s1_lock_q : 1'b0;
    assign M_AXI_ARCACHE = 4'b0000;
    assign M_AXI_ARPROT  = s1_prot_q;
    assign M_AXI_ARQOS   = 4'b0000;
    assign M_AXI_RREADY  = (state_q == ST_MISS_R) || (state_q == ST_BYPASS_R);

    // Master Write channel (muxed between Bypass/AMO Write and WBUF Drain)
    wire wbuf_drain_en = (state_q != ST_BYPASS_W) && (wbuf_count_q != '0) && (m_b_out_q < 5'd16);
    wire wbuf_aw_fire  = wbuf_drain_en && !wbuf_aw_done_q && M_AXI_AWREADY;
    wire wbuf_w_fire   = wbuf_drain_en && !wbuf_w_done_q  && M_AXI_WREADY;
    wire wbuf_pop      = (wbuf_aw_done_q || wbuf_aw_fire) && (wbuf_w_done_q || wbuf_w_fire);

    assign M_AXI_AWVALID = (state_q == ST_BYPASS_W) ? !bpw_aw_sent_q : (wbuf_drain_en && !wbuf_aw_done_q);
    assign M_AXI_AWID    = (state_q == ST_BYPASS_W) ? bpw_id_q       : {ID_WIDTH{1'b1}};
    assign M_AXI_AWADDR  = (state_q == ST_BYPASS_W) ? bpw_addr_q     :
                           {CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH], wbuf_addr[wbuf_rd_ptr_q]};
    assign M_AXI_AWLEN   = 8'd0;
    assign M_AXI_AWSIZE  = (state_q == ST_BYPASS_W) ? bpw_size_q     : BYTE_BITS[2:0];
    assign M_AXI_AWBURST = 2'b01;
    assign M_AXI_AWLOCK  = (state_q == ST_BYPASS_W) ? bpw_lock_q     : 1'b0;
    assign M_AXI_AWCACHE = 4'b0000;
    assign M_AXI_AWPROT  = (state_q == ST_BYPASS_W) ? bpw_prot_q     : wbuf_prot[wbuf_rd_ptr_q];
    assign M_AXI_AWQOS   = 4'b0000;

    assign M_AXI_WVALID  = (state_q == ST_BYPASS_W) ? !bpw_w_sent_q  : (wbuf_drain_en && !wbuf_w_done_q);
    assign M_AXI_WDATA   = (state_q == ST_BYPASS_W) ? bpw_data_q     : wbuf_data[wbuf_rd_ptr_q];
    assign M_AXI_WSTRB   = (state_q == ST_BYPASS_W) ? bpw_strb_q     : wbuf_strb[wbuf_rd_ptr_q];
    assign M_AXI_WLAST   = 1'b1;

    assign M_AXI_BREADY  = (state_q == ST_BYPASS_W) ? (bpw_aw_sent_q && bpw_w_sent_q) : 1'b1;

    // =========================================================================
    // Synchronous SDP Block RAMs (Tag & Data, single muxed write port per array)
    // =========================================================================
    wire                            tag_rd_en   = s0_load_accept || launch_cache_store;
    wire [INDEX_BITS-1:0]           tag_rd_addr = launch_cache_store ? eff_aw_set : s0_set;
    wire                            refill_tag_we = (state_q == ST_MISS_R) && M_AXI_RVALID && M_AXI_RLAST;
    wire                            tag_we_w0   = refill_tag_we && !refill_way_q;
    wire                            tag_we_w1   = refill_tag_we &&  refill_way_q;

    wire [INDEX_BITS+WORD_BITS-1:0] data_rd_addr = {s0_set, s0_word};
    wire [INDEX_BITS+WORD_BITS-1:0] refill_waddr = {s1_set, beat_cnt_q};
    wire [INDEX_BITS+WORD_BITS-1:0] st_waddr     = {st_set_q, st_word_q};
    wire                            refill_data_we = (state_q == ST_MISS_R) && M_AXI_RVALID;

    wire [INDEX_BITS+WORD_BITS-1:0] data_waddr  = refill_data_we ? refill_waddr : st_waddr;
    wire [DATA_WIDTH-1:0]           data_wdata  = refill_data_we ? M_AXI_RDATA  : st_data_q;
    wire [STRB_WIDTH-1:0]           data_we_w0  = (refill_data_we && !refill_way_q) ? {STRB_WIDTH{1'b1}} :
                                                  (st_hit_w0 ? st_strb_q : '0);
    wire [STRB_WIDTH-1:0]           data_we_w1  = (refill_data_we &&  refill_way_q) ? {STRB_WIDTH{1'b1}} :
                                                  (st_hit_w1 ? st_strb_q : '0);

    // Tag RAM Way 0 (RAMB18E1)
    always_ff @(posedge clk) begin
        if (tag_rd_en) begin
            tag_r0_q <= tag_ram_w0[tag_rd_addr];
        end
        if (tag_we_w0) begin
            tag_ram_w0[s1_set] <= s1_tag;
        end
    end

    // Tag RAM Way 1 (RAMB18E1)
    always_ff @(posedge clk) begin
        if (tag_rd_en) begin
            tag_r1_q <= tag_ram_w1[tag_rd_addr];
        end
        if (tag_we_w1) begin
            tag_ram_w1[s1_set] <= s1_tag;
        end
    end

    // Data RAM Way 0 (2x RAMB36E1, Xilinx byte-write-enable template)
    always_ff @(posedge clk) begin
        if (s0_load_accept) begin
            data_r0_q <= data_ram_w0[data_rd_addr];
        end
        for (int b = 0; b < STRB_WIDTH; b++) begin
            if (data_we_w0[b]) begin
                data_ram_w0[data_waddr][b*8 +: 8] <= data_wdata[b*8 +: 8];
            end
        end
    end

    // Data RAM Way 1 (2x RAMB36E1, Xilinx byte-write-enable template)
    always_ff @(posedge clk) begin
        if (s0_load_accept) begin
            data_r1_q <= data_ram_w1[data_rd_addr];
        end
        for (int b = 0; b < STRB_WIDTH; b++) begin
            if (data_we_w1[b]) begin
                data_ram_w1[data_waddr][b*8 +: 8] <= data_wdata[b*8 +: 8];
            end
        end
    end

    // =========================================================================
    // WBUF & Main Control FSM
    // =========================================================================
    wire wbuf_push     = launch_cache_store;
    wire m_b_fire_wbuf = (state_q != ST_BYPASS_W) && M_AXI_BVALID && M_AXI_BREADY;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q        <= ST_IDLE;
            valid_w0_q     <= '0;
            valid_w1_q     <= '0;
            lru_q          <= '0;
            aw_pend_q      <= 1'b0;
            aw_id_q        <= '0;
            aw_addr_q      <= '0;
            aw_size_q      <= 3'd3;
            aw_lock_q      <= 1'b0;
            aw_prot_q      <= 3'd0;
            w_pend_q       <= 1'b0;
            w_data_q       <= '0;
            w_strb_q       <= '0;
            st_tag_pend_q  <= 1'b0;
            st_tag_q       <= '0;
            st_set_q       <= '0;
            st_word_q      <= '0;
            st_data_q      <= '0;
            st_strb_q      <= '0;
            st_v0_q        <= 1'b0;
            st_v1_q        <= 1'b0;
            b_valid_q      <= 1'b0;
            b_id_q         <= '0;
            b_resp_q       <= 2'b00;
            r_valid_q      <= 1'b0;
            r_id_q         <= '0;
            r_data_q       <= '0;
            r_resp_q       <= 2'b00;
            s1_valid_q     <= 1'b0;
            s1_addr_q      <= '0;
            s1_id_q        <= '0;
            s1_size_q      <= 3'd3;
            s1_lock_q      <= 1'b0;
            s1_prot_q      <= 3'd0;
            s1_is_ddr_q    <= 1'b0;
            s1_v0_q        <= 1'b0;
            s1_v1_q        <= 1'b0;
            refill_way_q   <= 1'b0;
            beat_cnt_q     <= '0;
            miss_rdata_q   <= '0;
            miss_rresp_q   <= 2'b00;
            bpw_aw_sent_q  <= 1'b0;
            bpw_w_sent_q   <= 1'b0;
            bpw_id_q       <= '0;
            bpw_addr_q     <= '0;
            bpw_size_q     <= 3'd3;
            bpw_lock_q     <= 1'b0;
            bpw_is_ddr_q   <= 1'b0;
            bpw_prot_q     <= 3'd0;
            bpw_data_q     <= '0;
            bpw_strb_q     <= '0;
            wbuf_wr_ptr_q  <= '0;
            wbuf_rd_ptr_q  <= '0;
            wbuf_count_q   <= '0;
            wbuf_aw_done_q <= 1'b0;
            wbuf_w_done_q  <= 1'b0;
            m_b_out_q      <= 5'd0;
        end else begin
            // -----------------------------------------------------------------
            // Independent AW / W capture latches
            // -----------------------------------------------------------------
            if (store_launched) begin
                aw_pend_q <= 1'b0;
                w_pend_q  <= 1'b0;
            end else begin
                if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                    aw_pend_q <= 1'b1;
                    aw_id_q   <= S_AXI_AWID;
                    aw_addr_q <= S_AXI_AWADDR;
                    aw_size_q <= S_AXI_AWSIZE;
                    aw_lock_q <= S_AXI_AWLOCK;
                    aw_prot_q <= S_AXI_AWPROT;
                end
                if (S_AXI_WVALID && S_AXI_WREADY) begin
                    w_pend_q <= 1'b1;
                    w_data_q <= S_AXI_WDATA;
                    w_strb_q <= S_AXI_WSTRB;
                end
            end

            // -----------------------------------------------------------------
            // Slave B and R response handshakes
            // -----------------------------------------------------------------
            if (b_valid_q && S_AXI_BREADY) begin
                b_valid_q <= 1'b0;
            end
            if (r_valid_q && S_AXI_RREADY) begin
                r_valid_q <= 1'b0;
            end

            // -----------------------------------------------------------------
            // Pipelined Cacheable Store Stage 1 tracking
            // -----------------------------------------------------------------
            if (launch_cache_store) begin
                st_tag_pend_q <= 1'b1;
                st_tag_q      <= eff_aw_tag;
                st_set_q      <= eff_aw_set;
                st_word_q     <= eff_aw_word;
                st_data_q     <= eff_w_data;
                st_strb_q     <= eff_w_strb;
                st_v0_q       <= valid_w0_q[eff_aw_set];
                st_v1_q       <= valid_w1_q[eff_aw_set];
            end else begin
                st_tag_pend_q <= 1'b0;
            end

            // -----------------------------------------------------------------
            // WBUF Push / Pop / Drain tracking
            // -----------------------------------------------------------------
            if (wbuf_push) begin
                wbuf_addr[wbuf_wr_ptr_q] <= eff_aw_addr[CACHE_ADDR_WIDTH-1:0];
                wbuf_data[wbuf_wr_ptr_q] <= eff_w_data;
                wbuf_strb[wbuf_wr_ptr_q] <= eff_w_strb;
                wbuf_prot[wbuf_wr_ptr_q] <= eff_aw_prot;
                wbuf_wr_ptr_q            <= wbuf_wr_ptr_q + 1'b1;
            end

            if (wbuf_pop) begin
                wbuf_rd_ptr_q  <= wbuf_rd_ptr_q + 1'b1;
                wbuf_aw_done_q <= 1'b0;
                wbuf_w_done_q  <= 1'b0;
            end else begin
                if (wbuf_aw_fire) wbuf_aw_done_q <= 1'b1;
                if (wbuf_w_fire)  wbuf_w_done_q  <= 1'b1;
            end

            case ({wbuf_push, wbuf_pop})
                2'b10:   wbuf_count_q <= wbuf_count_q + 1'b1;
                2'b01:   wbuf_count_q <= wbuf_count_q - 1'b1;
                default: ;
            endcase

            case ({wbuf_pop, m_b_fire_wbuf})
                2'b10:   m_b_out_q <= m_b_out_q + 5'd1;
                2'b01:   m_b_out_q <= m_b_out_q - 5'd1;
                default: ;
            endcase

            // -----------------------------------------------------------------
            // Main Cache FSM
            // -----------------------------------------------------------------
            case (state_q)
                ST_IDLE: begin
                    if (s1_valid_q) begin
                        if (s1_hit) begin
                            if (r_slot_free) begin
                                r_valid_q     <= 1'b1;
                                r_id_q        <= s1_id_q;
                                r_data_q      <= s1_hit_w1 ? data_r1_q : data_r0_q;
                                r_resp_q      <= 2'b00;
                                lru_q[s1_set] <= s1_hit_w0 ? 1'b1 : 1'b0;
                                s1_valid_q    <= 1'b0;
                            end
                        end else begin
                            // Load miss or bypass/AMO read: wait for WBUF drain first
                            if (s1_is_ddr_q && !s1_lock_q) begin
                                refill_way_q <= (!s1_v0_q) ? 1'b0 :
                                                (!s1_v1_q) ? 1'b1 : lru_q[s1_set];
                                miss_rresp_q <= 2'b00;
                                if (wbuf_empty) begin
                                    state_q <= ST_MISS_AR;
                                end else begin
                                    state_q <= ST_MISS_WAIT;
                                end
                            end else begin
                                if (wbuf_empty) begin
                                    state_q <= ST_BYPASS_AR;
                                end else begin
                                    state_q <= ST_MISS_WAIT;
                                end
                            end
                        end
                    end else if (launch_bypass_store) begin
                        // MMIO 或 AMO/SC 写旁路：仅锁存请求，组失效延迟到 ST_BYPASS_W（由纯 FF 驱动 CE）
                        bpw_aw_sent_q <= 1'b0;
                        bpw_w_sent_q  <= 1'b0;
                        bpw_id_q      <= eff_aw_id;
                        bpw_addr_q    <= eff_aw_addr;
                        bpw_size_q    <= eff_aw_size;
                        bpw_lock_q    <= eff_aw_lock;
                        bpw_is_ddr_q  <= eff_aw_is_ddr;
                        bpw_prot_q    <= eff_aw_prot;
                        bpw_data_q    <= eff_w_data;
                        bpw_strb_q    <= eff_w_strb;
                        state_q       <= ST_BYPASS_W;
                    end else begin
                        if (launch_cache_store) begin
                            b_valid_q <= 1'b1;
                            b_id_q    <= eff_aw_id;
                            b_resp_q  <= 2'b00;
                        end

                        if (s0_load_accept) begin
                            s1_valid_q  <= 1'b1;
                            s1_addr_q   <= S_AXI_ARADDR;
                            s1_id_q     <= S_AXI_ARID;
                            s1_size_q   <= S_AXI_ARSIZE;
                            s1_lock_q   <= S_AXI_ARLOCK;
                            s1_prot_q   <= S_AXI_ARPROT;
                            s1_is_ddr_q <= s0_is_ddr;
                            s1_v0_q     <= valid_w0_q[s0_set];
                            s1_v1_q     <= valid_w1_q[s0_set];
                        end
                    end
                end

                ST_MISS_WAIT: begin
                    if (wbuf_empty) begin
                        if (s1_is_ddr_q && !s1_lock_q) begin
                            state_q <= ST_MISS_AR;
                        end else begin
                            state_q <= ST_BYPASS_AR;
                        end
                    end
                end

                ST_MISS_AR: begin
                    if (M_AXI_ARREADY) begin
                        beat_cnt_q <= '0;
                        state_q    <= ST_MISS_R;
                    end
                end

                ST_MISS_R: begin
                    if (M_AXI_RVALID) begin
                        logic [DATA_WIDTH-1:0] final_rdata;
                        logic [1:0]            final_rresp;
                        final_rdata = (beat_cnt_q == s1_word) ? M_AXI_RDATA : miss_rdata_q;
                        final_rresp = (M_AXI_RRESP != 2'b00)  ? M_AXI_RRESP : miss_rresp_q;

                        if (beat_cnt_q == s1_word) begin
                            miss_rdata_q <= M_AXI_RDATA;
                        end
                        if (M_AXI_RRESP != 2'b00) begin
                            miss_rresp_q <= M_AXI_RRESP;
                        end

                        if (M_AXI_RLAST) begin
                            if (final_rresp == 2'b00) begin
                                if (!refill_way_q) begin
                                    valid_w0_q[s1_set] <= 1'b1;
                                end else begin
                                    valid_w1_q[s1_set] <= 1'b1;
                                end
                                lru_q[s1_set] <= ~refill_way_q;
                            end
                            if (r_slot_free) begin
                                r_valid_q  <= 1'b1;
                                r_id_q     <= s1_id_q;
                                r_data_q   <= final_rdata;
                                r_resp_q   <= final_rresp;
                                s1_valid_q <= 1'b0;
                                state_q    <= ST_IDLE;
                            end else begin
                                state_q <= ST_RESP;
                            end
                        end else begin
                            beat_cnt_q <= beat_cnt_q + 1'b1;
                        end
                    end
                end

                ST_BYPASS_AR: begin
                    if (M_AXI_ARREADY) begin
                        state_q <= ST_BYPASS_R;
                    end
                end

                ST_BYPASS_R: begin
                    if (M_AXI_RVALID) begin
                        if (r_slot_free) begin
                            r_valid_q  <= 1'b1;
                            r_id_q     <= s1_id_q;
                            r_data_q   <= M_AXI_RDATA;
                            r_resp_q   <= M_AXI_RRESP;
                            s1_valid_q <= 1'b0;
                            state_q    <= ST_IDLE;
                        end else begin
                            miss_rdata_q <= M_AXI_RDATA;
                            miss_rresp_q <= M_AXI_RRESP;
                            state_q      <= ST_RESP;
                        end
                    end
                end

                ST_RESP: begin
                    if (r_slot_free) begin
                        r_valid_q  <= 1'b1;
                        r_id_q     <= s1_id_q;
                        r_data_q   <= miss_rdata_q;
                        r_resp_q   <= miss_rresp_q;
                        s1_valid_q <= 1'b0;
                        state_q    <= ST_IDLE;
                    end
                end

                ST_BYPASS_W: begin
                    // 在 ST_BYPASS_W 期间（仅由本地 FF 驱动）执行 DDR AMO/SC 组失效，切断 S_AXI_WVALID -> valid_w0_q/w1_q CE 长链
                    if (bpw_is_ddr_q && bpw_lock_q) begin
                        valid_w0_q[bpw_set] <= 1'b0;
                        valid_w1_q[bpw_set] <= 1'b0;
                    end
                    if (!bpw_aw_sent_q && M_AXI_AWREADY) begin
                        bpw_aw_sent_q <= 1'b1;
                    end
                    if (!bpw_w_sent_q && M_AXI_WREADY) begin
                        bpw_w_sent_q <= 1'b1;
                    end
                    if (bpw_aw_sent_q && bpw_w_sent_q && M_AXI_BVALID) begin
                        b_valid_q <= 1'b1;
                        b_id_q    <= bpw_id_q;
                        b_resp_q  <= M_AXI_BRESP;
                        state_q   <= ST_IDLE;
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
