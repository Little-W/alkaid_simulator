/*
 * Core-Integrated 2-Way Set-Associative L1 Data Cache (16 KB, 32B Line)
 * Write-Back + Write-Allocate with 1-Cycle Load/Store Hit & Deterministic Hit Lookahead
 *
 * - Sits directly between exu_lsu and core_m1_axi_arb / M1_AXI inside core_top
 * - Async-read Distributed RAM for Tags (256x14 x 2 ways) enables:
 *     - Deterministic 1-cycle hit lookahead (dcache_hit_lookahead_o -> exu_lsu) matching DTCM load-use latency
 *     - 1-cycle Load Hit (tag compare registered into S1, direct BRAM-register RDATA mux)
 *     - 1-cycle Store Hit (direct data BRAM byte-write + dirty set + BVALID, zero extra tag stage)
 * - Synchronous Simple-Dual-Port Block RAMs for Data (1024x64 x 2 ways -> 4 RAMB36E1, zero vendor attributes)
 * - Valid, Dirty, and LRU bits kept in small FFs
 * - Registered store launch (aw_pend_q && w_pend_q) preserves mstatus -> D-Cache timing isolation
 * - Full Linux / Sv39 coherence:
 *     - PTW snoop-clean: if ptw_snoop_valid_i targets a DDR set with dirty line(s),
 *       wbuf_busy_o stalls PTW AR while dirty way(s) in that set are cleaned to DDR
 *     - fence.i clean-all: clean_all_req_i drains all dirty lines to DDR before I-Cache invalidation
 *     - MMIO (< CACHE_BASE_ADDR) bypass & AMO/LR/SC (ARLOCK/AWLOCK) dirty-clean + set invalidation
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
    parameter int WBUF_DEPTH       = 4     // Retained for parameter compatibility
) (
    input  wire                      clk,
    input  wire                      rst_n,

    // Coherence hooks (fence.i clean-all & Sv39 PTW set snoop-clean)
    input  wire                      clean_all_req_i,
    input  wire                      ptw_snoop_valid_i,
    input  wire [ADDR_WIDTH-1:0]     ptw_snoop_addr_i,

    // Busy indicator for PTW / fence / fence.i / sfence.vma drain synchronization
    output wire                      wbuf_busy_o,
    // Deterministic 1-cycle load hit lookahead for exu_lsu load-use bypass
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

    localparam int STRB_WIDTH = DATA_WIDTH / 8;             // 8
    localparam int BYTE_BITS  = $clog2(STRB_WIDTH);         // 3
    localparam int WORD_BITS  = $clog2(LINE_WORDS);         // 2
    localparam int INDEX_BITS = $clog2(NUM_SETS);           // 8
    localparam int LINE_BITS  = BYTE_BITS + WORD_BITS;      // 5 (32 bytes)
    localparam int TAG_LSB    = LINE_BITS + INDEX_BITS;     // 13
    localparam int TAG_WIDTH  = CACHE_ADDR_WIDTH - TAG_LSB; // 14
    localparam int DATA_DEPTH = NUM_SETS * LINE_WORDS;      // 1024

    wire unused_s_axi = (^S_AXI_AWLEN) ^ (^S_AXI_AWBURST) ^ (^S_AXI_AWCACHE) ^
                        (^S_AXI_AWQOS) ^ S_AXI_WLAST ^ (^S_AXI_ARLEN) ^
                        (^S_AXI_ARBURST) ^ (^S_AXI_ARCACHE) ^ (^S_AXI_ARQOS) ^
                        (^M_AXI_BID) ^ (^M_AXI_RID) ^
                        (^ptw_snoop_addr_i[LINE_BITS-1:0]) ^
                        (^ptw_snoop_addr_i[CACHE_ADDR_WIDTH-1:TAG_LSB]) ^
                        (^WBUF_DEPTH[0]);

    typedef enum logic [3:0] {
        ST_IDLE       = 4'd0,
        ST_WB_RD      = 4'd1,
        ST_WB_AWW     = 4'd2,
        ST_WB_B       = 4'd3,
        ST_MISS_AR    = 4'd4,
        ST_MISS_R     = 4'd5,
        ST_BYPASS_AR  = 4'd6,
        ST_BYPASS_R   = 4'd7,
        ST_RESP       = 4'd8,
        ST_BYPASS_W   = 4'd9,
        ST_CLEAN_SCAN = 4'd10
    } state_e;

    typedef enum logic [2:0] {
        WB_NEXT_IDLE      = 3'd0,
        WB_NEXT_REFILL    = 3'd1,
        WB_NEXT_BYPASS_R  = 3'd2,
        WB_NEXT_BYPASS_W  = 3'd3,
        WB_NEXT_CLEAN_ALL = 3'd4
    } wb_next_e;

    state_e   state_q;
    wb_next_e wb_next_q;

    // Valid, Dirty, and LRU bits in FFs
    logic [NUM_SETS-1:0] valid_w0_q;
    logic [NUM_SETS-1:0] valid_w1_q;
    logic [NUM_SETS-1:0] dirty_w0_q;
    logic [NUM_SETS-1:0] dirty_w1_q;
    logic [NUM_SETS-1:0] lru_q;

    // Async-read Distributed RAM for tags (256x14 x 2 ways -> enables S0 hit lookahead & 1-cycle store hit)
    logic [TAG_WIDTH-1:0]  tag_ram_w0  [0:NUM_SETS-1];
    logic [TAG_WIDTH-1:0]  tag_ram_w1  [0:NUM_SETS-1];

    // Synchronous Simple-Dual-Port Block RAMs for data (1024x64 x 2 ways -> 4 RAMB36E1)
    logic [DATA_WIDTH-1:0] data_ram_w0 [0:DATA_DEPTH-1];
    logic [DATA_WIDTH-1:0] data_ram_w1 [0:DATA_DEPTH-1];

    // Registered Data BRAM read outputs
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

    // Store-miss Write-Allocate payload latches (used during ST_MISS_R merge)
    logic [WORD_BITS-1:0]    st_word_q;
    logic [DATA_WIDTH-1:0]   st_data_q;
    logic [STRB_WIDTH-1:0]   st_strb_q;

    // Slave B response register (used for miss/bypass/backpressure)
    logic                    b_valid_q;
    logic [ID_WIDTH-1:0]     b_id_q;
    logic [1:0]              b_resp_q;

    // Slave R response registers (used for miss/bypass)
    logic                    r_valid_q;
    logic [ID_WIDTH-1:0]     r_id_q;
    logic [DATA_WIDTH-1:0]   r_data_q;
    logic [1:0]              r_resp_q;

    // Load Stage 1 pipeline registers (also reused for Store-Miss refill metadata)
    logic                    s1_valid_q;
    logic [ADDR_WIDTH-1:0]   s1_addr_q;
    logic [ID_WIDTH-1:0]     s1_id_q;
    logic [2:0]              s1_size_q;
    logic                    s1_lock_q;
    logic [2:0]              s1_prot_q;
    logic                    s1_is_ddr_q;
    logic                    s1_v0_q;
    logic                    s1_v1_q;
    logic                    s1_hit_w0_q;
    logic                    s1_hit_w1_q;
    logic [TAG_WIDTH-1:0]    s1_old_tag0_q;
    logic [TAG_WIDTH-1:0]    s1_old_tag1_q;

    // Miss / refill tracking
    logic                    refill_way_q;
    logic                    miss_is_store_q;
    logic [WORD_BITS-1:0]    beat_cnt_q;
    logic [DATA_WIDTH-1:0]   miss_rdata_q;
    logic [1:0]              miss_rresp_q;

    // Dirty line writeback engine registers
    logic [INDEX_BITS-1:0]   wb_set_q;
    logic                    wb_way_q;
    logic [TAG_WIDTH-1:0]    wb_tag_q;
    logic [2:0]              wb_rd_cnt_q;
    logic [DATA_WIDTH-1:0]   wb_buf_q [0:LINE_WORDS-1];
    logic                    wb_aw_sent_q;
    logic [WORD_BITS-1:0]    wb_w_beat_q;
    logic                    wb_w_done_q;
    logic [INDEX_BITS-1:0]   clean_set_q;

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
    // Coherence Status & Busy Export
    // =========================================================================
    wire                  any_dirty         = (|dirty_w0_q) || (|dirty_w1_q);
    wire                  ptw_snoop_is_ddr  = (ptw_snoop_addr_i[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                               CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    wire [INDEX_BITS-1:0] ptw_snoop_set     = ptw_snoop_addr_i[TAG_LSB-1:LINE_BITS];
    wire                  ptw_snoop_dirty   = ptw_snoop_valid_i && ptw_snoop_is_ddr &&
                                              (dirty_w0_q[ptw_snoop_set] || dirty_w1_q[ptw_snoop_set]);
    wire                  clean_all_pending = clean_all_req_i && any_dirty;

    // Exported busy signal for PTW / fence / fence.i / sfence.vma
    assign wbuf_busy_o = aw_pend_q || w_pend_q ||
                         ptw_snoop_dirty || clean_all_pending ||
                         (state_q != ST_IDLE);

    // =========================================================================
    // Registered Pending Store Decode & Async Tag Lookup (1-Cycle Store Hit)
    // =========================================================================
    wire                    eff_aw_valid  = aw_pend_q;
    wire [ID_WIDTH-1:0]     eff_aw_id     = aw_id_q;
    wire [ADDR_WIDTH-1:0]   eff_aw_addr   = aw_addr_q;
    wire [2:0]              eff_aw_size   = aw_size_q;
    wire                    eff_aw_lock   = aw_lock_q;
    wire [2:0]              eff_aw_prot   = aw_prot_q;
    wire                    eff_aw_is_ddr = (aw_addr_q[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                             CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    wire [TAG_WIDTH-1:0]    eff_aw_tag    = aw_addr_q[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0]   eff_aw_set    = aw_addr_q[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]    eff_aw_word   = aw_addr_q[LINE_BITS-1:BYTE_BITS];

    wire                    eff_w_valid   = w_pend_q;
    wire [DATA_WIDTH-1:0]   eff_w_data    = w_data_q;
    wire [STRB_WIDTH-1:0]   eff_w_strb    = w_strb_q;

    wire store_pair_ready   = aw_pend_q && w_pend_q;
    wire store_is_cacheable = eff_aw_is_ddr && !eff_aw_lock;

    wire                    s0_aw_is_ddr = (S_AXI_AWADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                            CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    wire [TAG_WIDTH-1:0]    s0_aw_tag    = S_AXI_AWADDR[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0]   s0_aw_set    = S_AXI_AWADDR[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]    s0_aw_word   = S_AXI_AWADDR[LINE_BITS-1:BYTE_BITS];

    wire [INDEX_BITS-1:0]   st_tag_set   = aw_pend_q ? eff_aw_set : s0_aw_set;
    wire [TAG_WIDTH-1:0]    st_tag0_rd   = tag_ram_w0[st_tag_set];
    wire [TAG_WIDTH-1:0]    st_tag1_rd   = tag_ram_w1[st_tag_set];
    wire                    st_v0_live   = valid_w0_q[st_tag_set];
    wire                    st_v1_live   = valid_w1_q[st_tag_set];
    wire                    st_hit_w0    = st_v0_live && (st_tag0_rd == eff_aw_tag);
    wire                    st_hit_w1    = st_v1_live && (st_tag1_rd == eff_aw_tag);
    wire                    st_hit       = st_hit_w0 || st_hit_w1;

    wire                    s0_aw_hit_w0 = s0_aw_is_ddr && !S_AXI_AWLOCK && st_v0_live && (st_tag0_rd == s0_aw_tag);
    wire                    s0_aw_hit_w1 = s0_aw_is_ddr && !S_AXI_AWLOCK && st_v1_live && (st_tag1_rd == s0_aw_tag);
    wire                    s0_st_hit    = s0_aw_hit_w0 || s0_aw_hit_w1;

    // Stage 1 Load Hit (registered from S0 async tag compare -> pure FF!)
    wire [TAG_WIDTH-1:0]    s1_tag    = s1_addr_q[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0]   s1_set    = s1_addr_q[TAG_LSB-1:LINE_BITS];
    wire [INDEX_BITS-1:0]   bpw_set   = bpw_addr_q[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]    s1_word   = s1_addr_q[LINE_BITS-1:BYTE_BITS];
    wire                    s1_hit    = s1_hit_w0_q || s1_hit_w1_q;

    wire b_slot_free = !b_valid_q || S_AXI_BREADY;
    wire r_slot_free = !r_valid_q || S_AXI_RREADY;

    // Direct 1-cycle S1 Load Hit RVALID
    wire s1_load_hit_rvalid = (state_q == ST_IDLE) && s1_valid_q && s1_hit && !r_valid_q;
    wire s1_load_hit_done   = s1_load_hit_rvalid && S_AXI_RREADY;

    // Cacheable store launches in ST_IDLE when no Load S1 / maintenance is active
    wire launch_cache_store = (state_q == ST_IDLE) && (!s1_valid_q || s1_load_hit_done) &&
                              !ptw_snoop_dirty && !clean_all_pending &&
                              store_pair_ready && store_is_cacheable && b_slot_free;

    // Bypass/AMO store waits until Load S1 and maintenance are idle
    wire launch_bypass_store = (state_q == ST_IDLE) && !s1_valid_q &&
                               !ptw_snoop_dirty && !clean_all_pending &&
                               store_pair_ready && !store_is_cacheable && b_slot_free;

    wire store_launched = launch_cache_store || launch_bypass_store;

    wire st_hit_fire = launch_cache_store && st_hit;

    // Slave AW / W ready
    assign S_AXI_AWREADY = !aw_pend_q && (state_q != ST_BYPASS_W);
    assign S_AXI_WREADY  = !w_pend_q  && (state_q != ST_BYPASS_W);

    // Slave B channel (direct 1-cycle BVALID on cacheable store hit, registered for miss/bypass)
    wire st_hit_bvalid  = st_hit_fire && !b_valid_q;
    assign S_AXI_BVALID = b_valid_q || st_hit_bvalid;
    assign S_AXI_BID    = b_valid_q ? b_id_q   : eff_aw_id;
    assign S_AXI_BRESP  = b_valid_q ? b_resp_q : 2'b00;

    // =========================================================================
    // Stage 0 Load Decode & Deterministic 1-Cycle Hit Lookahead
    // =========================================================================
    wire [TAG_WIDTH-1:0]  s0_tag    = S_AXI_ARADDR[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0] s0_set    = S_AXI_ARADDR[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]  s0_word   = S_AXI_ARADDR[LINE_BITS-1:BYTE_BITS];
    wire                  s0_is_ddr = (S_AXI_ARADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                       CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);

    wire [TAG_WIDTH-1:0]  s0_tag0_rd = tag_ram_w0[s0_set];
    wire [TAG_WIDTH-1:0]  s0_tag1_rd = tag_ram_w1[s0_set];
    wire                  s0_hit_w0  = s0_is_ddr && !S_AXI_ARLOCK && valid_w0_q[s0_set] && (s0_tag0_rd == s0_tag);
    wire                  s0_hit_w1  = s0_is_ddr && !S_AXI_ARLOCK && valid_w1_q[s0_set] && (s0_tag1_rd == s0_tag);

    // Deterministic 1-cycle load hit lookahead (valid whenever S_AXI_ARREADY && S_AXI_ARVALID)
    assign dcache_hit_lookahead_o = s0_hit_w0 || s0_hit_w1;

    // Accept Load S0 when ST_IDLE, S1 empty (or retiring hit this cycle), no pending store or clean
    assign S_AXI_ARREADY = (state_q == ST_IDLE) && (!s1_valid_q || s1_load_hit_done) &&
                           !r_valid_q && !eff_aw_valid && !eff_w_valid &&
                           !ptw_snoop_dirty && !clean_all_pending;
    wire s0_load_accept  = S_AXI_ARVALID && S_AXI_ARREADY;
    wire s0_st_hit_fire  = (state_q == ST_IDLE) && (!s1_valid_q || s1_load_hit_done) &&
                           !s0_load_accept &&
                           !ptw_snoop_dirty && !clean_all_pending &&
                           !aw_pend_q && !w_pend_q &&
                           S_AXI_AWVALID && S_AXI_AWREADY &&
                           S_AXI_WVALID  && S_AXI_WREADY &&
                           b_slot_free && s0_st_hit;

    // Slave R channel (direct BRAM-register output on 1-cycle load hit)
    assign S_AXI_RVALID = r_valid_q || s1_load_hit_rvalid;
    assign S_AXI_RID    = r_valid_q ? r_id_q   : s1_id_q;
    assign S_AXI_RDATA  = r_valid_q ? r_data_q : (s1_hit_w1_q ? data_r1_q : data_r0_q);
    assign S_AXI_RRESP  = r_valid_q ? r_resp_q : 2'b00;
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

    // Master Write channel (muxed between Bypass/AMO Write and 4-beat Dirty Line Writeback)
    wire wb_aw_valid = (state_q == ST_WB_AWW) && !wb_aw_sent_q;
    wire wb_w_valid  = (state_q == ST_WB_AWW) && !wb_w_done_q;
    wire [ADDR_WIDTH-1:0] wb_line_addr = {CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH],
                                          wb_tag_q, wb_set_q, {LINE_BITS{1'b0}}};

    assign M_AXI_AWVALID = (state_q == ST_BYPASS_W) ? !bpw_aw_sent_q : wb_aw_valid;
    assign M_AXI_AWID    = (state_q == ST_BYPASS_W) ? bpw_id_q       : {ID_WIDTH{1'b1}};
    assign M_AXI_AWADDR  = (state_q == ST_BYPASS_W) ? bpw_addr_q     : wb_line_addr;
    assign M_AXI_AWLEN   = (state_q == ST_BYPASS_W) ? 8'd0           : 8'(LINE_WORDS - 1);
    assign M_AXI_AWSIZE  = (state_q == ST_BYPASS_W) ? bpw_size_q     : BYTE_BITS[2:0];
    assign M_AXI_AWBURST = 2'b01;
    assign M_AXI_AWLOCK  = (state_q == ST_BYPASS_W) ? bpw_lock_q     : 1'b0;
    assign M_AXI_AWCACHE = 4'b0000;
    assign M_AXI_AWPROT  = (state_q == ST_BYPASS_W) ? bpw_prot_q     : 3'b000;
    assign M_AXI_AWQOS   = 4'b0000;

    assign M_AXI_WVALID  = (state_q == ST_BYPASS_W) ? !bpw_w_sent_q  : wb_w_valid;
    assign M_AXI_WDATA   = (state_q == ST_BYPASS_W) ? bpw_data_q     : wb_buf_q[wb_w_beat_q];
    assign M_AXI_WSTRB   = (state_q == ST_BYPASS_W) ? bpw_strb_q     : {STRB_WIDTH{1'b1}};
    assign M_AXI_WLAST   = (state_q == ST_BYPASS_W) ? 1'b1           : (wb_w_beat_q == WORD_BITS'(LINE_WORDS - 1));

    assign M_AXI_BREADY  = (state_q == ST_BYPASS_W) ? (bpw_aw_sent_q && bpw_w_sent_q) :
                           (state_q == ST_WB_B);

    // =========================================================================
    // Store-Miss Write-Allocate Byte Merge during Refill
    // =========================================================================
    logic [DATA_WIDTH-1:0] refill_merged_data;
    always_comb begin
        refill_merged_data = M_AXI_RDATA;
        if (miss_is_store_q && (beat_cnt_q == st_word_q)) begin
            for (int b = 0; b < STRB_WIDTH; b++) begin
                if (st_strb_q[b]) begin
                    refill_merged_data[b*8 +: 8] = st_data_q[b*8 +: 8];
                end
            end
        end
    end

    // =========================================================================
    // Tag Distributed RAMs & Synchronous SDP Data Block RAMs
    // =========================================================================
    wire                            refill_tag_we = (state_q == ST_MISS_R) && M_AXI_RVALID && M_AXI_RLAST;
    wire                            tag_we_w0     = refill_tag_we && !refill_way_q;
    wire                            tag_we_w1     = refill_tag_we &&  refill_way_q;

    wire                            wb_data_rd_en = (state_q == ST_WB_RD) && (wb_rd_cnt_q < 3'(LINE_WORDS));
    wire                            data_rd_en    = s0_load_accept || wb_data_rd_en;
    wire [INDEX_BITS+WORD_BITS-1:0] data_rd_addr  = wb_data_rd_en ? {wb_set_q, wb_rd_cnt_q[WORD_BITS-1:0]} :
                                                                    {s0_set, s0_word};

    wire [INDEX_BITS+WORD_BITS-1:0] refill_waddr  = {s1_set, beat_cnt_q};
    wire [INDEX_BITS+WORD_BITS-1:0] st_waddr      = {eff_aw_set, eff_aw_word};
    wire                            refill_data_we = (state_q == ST_MISS_R) && M_AXI_RVALID;

    wire [INDEX_BITS+WORD_BITS-1:0] s0_st_waddr = {s0_aw_set, s0_aw_word};
    wire [INDEX_BITS+WORD_BITS-1:0] data_waddr  = refill_data_we ? refill_waddr :
                                                  s0_st_hit_fire ? s0_st_waddr  : st_waddr;
    wire [DATA_WIDTH-1:0]           data_wdata  = refill_data_we ? refill_merged_data :
                                                  s0_st_hit_fire ? S_AXI_WDATA  : eff_w_data;
    wire [STRB_WIDTH-1:0]           data_we_w0  = (refill_data_we && !refill_way_q) ? {STRB_WIDTH{1'b1}} :
                                                  (s0_st_hit_fire && s0_aw_hit_w0)  ? S_AXI_WSTRB :
                                                  ((launch_cache_store && st_hit_w0) ? eff_w_strb : '0);
    wire [STRB_WIDTH-1:0]           data_we_w1  = (refill_data_we &&  refill_way_q) ? {STRB_WIDTH{1'b1}} :
                                                  (s0_st_hit_fire && s0_aw_hit_w1)  ? S_AXI_WSTRB :
                                                  ((launch_cache_store && st_hit_w1) ? eff_w_strb : '0);

    // Tag RAM Way 0 & Way 1 (sync write, async read)
    always_ff @(posedge clk) begin
        if (tag_we_w0) begin
            tag_ram_w0[s1_set] <= s1_tag;
        end
        if (tag_we_w1) begin
            tag_ram_w1[s1_set] <= s1_tag;
        end
    end

    // Data RAM Way 0 (2x RAMB36E1, Xilinx byte-write-enable template)
    always_ff @(posedge clk) begin
        if (data_rd_en) begin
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
        if (data_rd_en) begin
            data_r1_q <= data_ram_w1[data_rd_addr];
        end
        for (int b = 0; b < STRB_WIDTH; b++) begin
            if (data_we_w1[b]) begin
                data_ram_w1[data_waddr][b*8 +: 8] <= data_wdata[b*8 +: 8];
            end
        end
    end

    // =========================================================================
    // Main Write-Back Cache Control FSM
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q         <= ST_IDLE;
            wb_next_q       <= WB_NEXT_IDLE;
            valid_w0_q      <= '0;
            valid_w1_q      <= '0;
            dirty_w0_q      <= '0;
            dirty_w1_q      <= '0;
            lru_q           <= '0;
            aw_pend_q       <= 1'b0;
            aw_id_q         <= '0;
            aw_addr_q       <= '0;
            aw_size_q       <= 3'd3;
            aw_lock_q       <= 1'b0;
            aw_prot_q       <= 3'd0;
            w_pend_q        <= 1'b0;
            w_data_q        <= '0;
            w_strb_q        <= '0;
            st_word_q       <= '0;
            st_data_q       <= '0;
            st_strb_q       <= '0;
            b_valid_q       <= 1'b0;
            b_id_q          <= '0;
            b_resp_q        <= 2'b00;
            r_valid_q       <= 1'b0;
            r_id_q          <= '0;
            r_data_q        <= '0;
            r_resp_q        <= 2'b00;
            s1_valid_q      <= 1'b0;
            s1_addr_q       <= '0;
            s1_id_q         <= '0;
            s1_size_q       <= 3'd3;
            s1_lock_q       <= 1'b0;
            s1_prot_q       <= 3'd0;
            s1_is_ddr_q     <= 1'b0;
            s1_v0_q         <= 1'b0;
            s1_v1_q         <= 1'b0;
            s1_hit_w0_q     <= 1'b0;
            s1_hit_w1_q     <= 1'b0;
            s1_old_tag0_q   <= '0;
            s1_old_tag1_q   <= '0;
            refill_way_q    <= 1'b0;
            miss_is_store_q <= 1'b0;
            beat_cnt_q      <= '0;
            miss_rdata_q    <= '0;
            miss_rresp_q    <= 2'b00;
            wb_set_q        <= '0;
            wb_way_q        <= 1'b0;
            wb_tag_q        <= '0;
            wb_rd_cnt_q     <= 3'd0;
            for (int i = 0; i < LINE_WORDS; i++) begin
                wb_buf_q[i] <= '0;
            end
            wb_aw_sent_q    <= 1'b0;
            wb_w_beat_q     <= '0;
            wb_w_done_q     <= 1'b0;
            clean_set_q     <= '0;
            bpw_aw_sent_q   <= 1'b0;
            bpw_w_sent_q    <= 1'b0;
            bpw_id_q        <= '0;
            bpw_addr_q      <= '0;
            bpw_size_q      <= 3'd3;
            bpw_lock_q      <= 1'b0;
            bpw_is_ddr_q    <= 1'b0;
            bpw_prot_q      <= 3'd0;
            bpw_data_q      <= '0;
            bpw_strb_q      <= '0;
        end else begin
            // -----------------------------------------------------------------
            // Independent AW / W capture latches
            // -----------------------------------------------------------------
            if (store_launched) begin
                aw_pend_q <= 1'b0;
                w_pend_q  <= 1'b0;
            end else if (!s0_st_hit_fire) begin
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
            // Main Cache FSM
            // -----------------------------------------------------------------
            case (state_q)
                ST_IDLE: begin
                    // First handle retiring S1 load hit LRU/valid update
                    if (s1_load_hit_done) begin
                        lru_q[s1_set] <= s1_hit_w0_q ? 1'b1 : 1'b0;
                        s1_valid_q    <= 1'b0;
                    end

                    if (s1_valid_q && !s1_hit) begin
                        if (s1_is_ddr_q && !s1_lock_q) begin
                            // Cacheable Load Miss
                            logic victim_way;
                            logic victim_dirty;
                            victim_way   = (!s1_v0_q) ? 1'b0 :
                                           (!s1_v1_q) ? 1'b1 : lru_q[s1_set];
                            victim_dirty = victim_way ? (s1_v1_q && dirty_w1_q[s1_set]) :
                                                        (s1_v0_q && dirty_w0_q[s1_set]);
                            refill_way_q    <= victim_way;
                            miss_is_store_q <= 1'b0;
                            miss_rresp_q    <= 2'b00;
                            if (victim_dirty) begin
                                wb_set_q    <= s1_set;
                                wb_way_q    <= victim_way;
                                wb_tag_q    <= victim_way ? s1_old_tag1_q : s1_old_tag0_q;
                                wb_rd_cnt_q <= 3'd0;
                                wb_next_q   <= WB_NEXT_REFILL;
                                state_q     <= ST_WB_RD;
                            end else begin
                                state_q     <= ST_MISS_AR;
                            end
                        end else begin
                            // Bypass / AMO Load: clean dirty way(s) in set first if locked DDR
                            if (s1_is_ddr_q && s1_lock_q &&
                                (dirty_w0_q[s1_set] || dirty_w1_q[s1_set])) begin
                                logic d_way;
                                d_way     = dirty_w0_q[s1_set] ? 1'b0 : 1'b1;
                                wb_set_q  <= s1_set;
                                wb_way_q  <= d_way;
                                wb_tag_q  <= d_way ? tag_ram_w1[s1_set] : tag_ram_w0[s1_set];
                                wb_rd_cnt_q <= 3'd0;
                                wb_next_q <= WB_NEXT_BYPASS_R;
                                state_q   <= ST_WB_RD;
                            end else begin
                                if (s1_is_ddr_q && s1_lock_q) begin
                                    valid_w0_q[s1_set] <= 1'b0;
                                    valid_w1_q[s1_set] <= 1'b0;
                                end
                                state_q <= ST_BYPASS_AR;
                            end
                        end
                    end else if ((!s1_valid_q || s1_load_hit_done) && ptw_snoop_dirty) begin
                        // Sv39 PTW Snoop-Clean: flush dirty way(s) in target set to DDR
                        logic d_way;
                        d_way       = dirty_w0_q[ptw_snoop_set] ? 1'b0 : 1'b1;
                        wb_set_q    <= ptw_snoop_set;
                        wb_way_q    <= d_way;
                        wb_tag_q    <= d_way ? tag_ram_w1[ptw_snoop_set] : tag_ram_w0[ptw_snoop_set];
                        wb_rd_cnt_q <= 3'd0;
                        wb_next_q   <= WB_NEXT_IDLE;
                        state_q     <= ST_WB_RD;
                    end else if ((!s1_valid_q || s1_load_hit_done) && clean_all_pending) begin
                        // fence.i Clean-All: scan and write back all dirty lines
                        clean_set_q <= '0;
                        state_q     <= ST_CLEAN_SCAN;
                    end else if (launch_bypass_store) begin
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
                        if (eff_aw_is_ddr && eff_aw_lock &&
                            (dirty_w0_q[eff_aw_set] || dirty_w1_q[eff_aw_set])) begin
                            logic d_way;
                            d_way       = dirty_w0_q[eff_aw_set] ? 1'b0 : 1'b1;
                            wb_set_q    <= eff_aw_set;
                            wb_way_q    <= d_way;
                            wb_tag_q    <= d_way ? tag_ram_w1[eff_aw_set] : tag_ram_w0[eff_aw_set];
                            wb_rd_cnt_q <= 3'd0;
                            wb_next_q   <= WB_NEXT_BYPASS_W;
                            state_q     <= ST_WB_RD;
                        end else begin
                            state_q     <= ST_BYPASS_W;
                        end
                    end else if (launch_cache_store) begin
                        if (st_hit) begin
                            // 1-cycle Cacheable Store Hit: data BRAM updated this cycle
                            if (st_hit_w0) begin
                                dirty_w0_q[eff_aw_set] <= 1'b1;
                                lru_q[eff_aw_set]      <= 1'b1;
                            end else begin
                                dirty_w1_q[eff_aw_set] <= 1'b1;
                                lru_q[eff_aw_set]      <= 1'b0;
                            end
                            if (!st_hit_bvalid || !S_AXI_BREADY) begin
                                b_valid_q <= 1'b1;
                                b_id_q    <= eff_aw_id;
                                b_resp_q  <= 2'b00;
                            end
                        end else begin
                            // Cacheable Store Miss (Write-Allocate)
                            logic victim_way;
                            logic victim_dirty;
                            victim_way   = (!st_v0_live) ? 1'b0 :
                                           (!st_v1_live) ? 1'b1 : lru_q[eff_aw_set];
                            victim_dirty = victim_way ? (st_v1_live && dirty_w1_q[eff_aw_set]) :
                                                        (st_v0_live && dirty_w0_q[eff_aw_set]);
                            s1_addr_q       <= eff_aw_addr;
                            s1_id_q         <= eff_aw_id;
                            s1_prot_q       <= eff_aw_prot;
                            st_word_q       <= eff_aw_word;
                            st_data_q       <= eff_w_data;
                            st_strb_q       <= eff_w_strb;
                            refill_way_q    <= victim_way;
                            miss_is_store_q <= 1'b1;
                            miss_rresp_q    <= 2'b00;
                            if (victim_dirty) begin
                                wb_set_q    <= eff_aw_set;
                                wb_way_q    <= victim_way;
                                wb_tag_q    <= victim_way ? st_tag1_rd : st_tag0_rd;
                                wb_rd_cnt_q <= 3'd0;
                                wb_next_q   <= WB_NEXT_REFILL;
                                state_q     <= ST_WB_RD;
                            end else begin
                                state_q     <= ST_MISS_AR;
                            end
                        end
                    end else if (s0_load_accept) begin
                        s1_valid_q    <= 1'b1;
                        s1_addr_q     <= S_AXI_ARADDR;
                        s1_id_q       <= S_AXI_ARID;
                        s1_size_q     <= S_AXI_ARSIZE;
                        s1_lock_q     <= S_AXI_ARLOCK;
                        s1_prot_q     <= S_AXI_ARPROT;
                        s1_is_ddr_q   <= s0_is_ddr;
                        s1_v0_q       <= valid_w0_q[s0_set];
                        s1_v1_q       <= valid_w1_q[s0_set];
                        s1_hit_w0_q   <= s0_hit_w0;
                        s1_hit_w1_q   <= s0_hit_w1;
                        s1_old_tag0_q <= s0_tag0_rd;
                        s1_old_tag1_q <= s0_tag1_rd;
                    end else if (s0_st_hit_fire) begin
                        if (s0_aw_hit_w0) begin
                            dirty_w0_q[s0_aw_set] <= 1'b1;
                            lru_q[s0_aw_set]      <= 1'b1;
                        end else begin
                            dirty_w1_q[s0_aw_set] <= 1'b1;
                            lru_q[s0_aw_set]      <= 1'b0;
                        end
                        b_valid_q <= 1'b1;
                        b_id_q    <= S_AXI_AWID;
                        b_resp_q  <= 2'b00;
                    end
                end

                ST_CLEAN_SCAN: begin
                    if (dirty_w0_q[clean_set_q]) begin
                        wb_set_q    <= clean_set_q;
                        wb_way_q    <= 1'b0;
                        wb_tag_q    <= tag_ram_w0[clean_set_q];
                        wb_rd_cnt_q <= 3'd0;
                        wb_next_q   <= WB_NEXT_CLEAN_ALL;
                        state_q     <= ST_WB_RD;
                    end else if (dirty_w1_q[clean_set_q]) begin
                        wb_set_q    <= clean_set_q;
                        wb_way_q    <= 1'b1;
                        wb_tag_q    <= tag_ram_w1[clean_set_q];
                        wb_rd_cnt_q <= 3'd0;
                        wb_next_q   <= WB_NEXT_CLEAN_ALL;
                        state_q     <= ST_WB_RD;
                    end else if (clean_set_q == INDEX_BITS'(NUM_SETS - 1)) begin
                        state_q <= ST_IDLE;
                    end else begin
                        clean_set_q <= clean_set_q + 1'b1;
                    end
                end

                ST_WB_RD: begin
                    // Pipelined 4-beat BRAM read: cnt 0..3 issue reads, cnt 1..4 capture data_r{0,1}_q
                    if (wb_rd_cnt_q != 3'd0) begin
                        wb_buf_q[WORD_BITS'(wb_rd_cnt_q - 3'd1)] <= wb_way_q ? data_r1_q : data_r0_q;
                    end
                    if (wb_rd_cnt_q == 3'(LINE_WORDS)) begin
                        wb_aw_sent_q <= 1'b0;
                        wb_w_beat_q  <= '0;
                        wb_w_done_q  <= 1'b0;
                        state_q      <= ST_WB_AWW;
                    end else begin
                        wb_rd_cnt_q <= wb_rd_cnt_q + 3'd1;
                    end
                end

                ST_WB_AWW: begin
                    logic aw_done_next;
                    logic w_done_next;
                    aw_done_next = wb_aw_sent_q || (!wb_aw_sent_q && M_AXI_AWREADY);
                    w_done_next  = wb_w_done_q  || (!wb_w_done_q && M_AXI_WREADY &&
                                                    (wb_w_beat_q == WORD_BITS'(LINE_WORDS - 1)));
                    if (!wb_aw_sent_q && M_AXI_AWREADY) begin
                        wb_aw_sent_q <= 1'b1;
                    end
                    if (!wb_w_done_q && M_AXI_WREADY) begin
                        if (wb_w_beat_q == WORD_BITS'(LINE_WORDS - 1)) begin
                            wb_w_done_q <= 1'b1;
                        end else begin
                            wb_w_beat_q <= wb_w_beat_q + 1'b1;
                        end
                    end
                    if (aw_done_next && w_done_next) begin
                        state_q <= ST_WB_B;
                    end
                end

                ST_WB_B: begin
                    if (M_AXI_BVALID) begin
                        logic other_dirty;
                        if (!wb_way_q) begin
                            dirty_w0_q[wb_set_q] <= 1'b0;
                            other_dirty = dirty_w1_q[wb_set_q];
                        end else begin
                            dirty_w1_q[wb_set_q] <= 1'b0;
                            other_dirty = dirty_w0_q[wb_set_q];
                        end

                        case (wb_next_q)
                            WB_NEXT_REFILL: begin
                                state_q <= ST_MISS_AR;
                            end
                            WB_NEXT_BYPASS_R: begin
                                if (other_dirty) begin
                                    wb_way_q    <= ~wb_way_q;
                                    wb_tag_q    <= (~wb_way_q) ? tag_ram_w1[wb_set_q] : tag_ram_w0[wb_set_q];
                                    wb_rd_cnt_q <= 3'd0;
                                    state_q     <= ST_WB_RD;
                                end else begin
                                    valid_w0_q[wb_set_q] <= 1'b0;
                                    valid_w1_q[wb_set_q] <= 1'b0;
                                    state_q <= ST_BYPASS_AR;
                                end
                            end
                            WB_NEXT_BYPASS_W: begin
                                if (other_dirty) begin
                                    wb_way_q    <= ~wb_way_q;
                                    wb_tag_q    <= (~wb_way_q) ? tag_ram_w1[wb_set_q] : tag_ram_w0[wb_set_q];
                                    wb_rd_cnt_q <= 3'd0;
                                    state_q     <= ST_WB_RD;
                                end else begin
                                    state_q <= ST_BYPASS_W;
                                end
                            end
                            WB_NEXT_CLEAN_ALL: begin
                                state_q <= ST_CLEAN_SCAN;
                            end
                            default: begin
                                state_q <= ST_IDLE;
                            end
                        endcase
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
                                    dirty_w0_q[s1_set] <= miss_is_store_q;
                                end else begin
                                    valid_w1_q[s1_set] <= 1'b1;
                                    dirty_w1_q[s1_set] <= miss_is_store_q;
                                end
                                lru_q[s1_set] <= ~refill_way_q;
                            end

                            if (miss_is_store_q) begin
                                if (b_slot_free) begin
                                    b_valid_q <= 1'b1;
                                    b_id_q    <= s1_id_q;
                                    b_resp_q  <= final_rresp;
                                    state_q   <= ST_IDLE;
                                end else begin
                                    miss_rresp_q <= final_rresp;
                                    state_q      <= ST_RESP;
                                end
                            end else begin
                                if (r_slot_free) begin
                                    r_valid_q  <= 1'b1;
                                    r_id_q     <= s1_id_q;
                                    r_data_q   <= final_rdata;
                                    r_resp_q   <= final_rresp;
                                    s1_valid_q <= 1'b0;
                                    state_q    <= ST_IDLE;
                                end else begin
                                    miss_rdata_q <= final_rdata;
                                    miss_rresp_q <= final_rresp;
                                    state_q      <= ST_RESP;
                                end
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
                    if (miss_is_store_q) begin
                        if (b_slot_free) begin
                            b_valid_q <= 1'b1;
                            b_id_q    <= s1_id_q;
                            b_resp_q  <= miss_rresp_q;
                            state_q   <= ST_IDLE;
                        end
                    end else begin
                        if (r_slot_free) begin
                            r_valid_q  <= 1'b1;
                            r_id_q     <= s1_id_q;
                            r_data_q   <= miss_rdata_q;
                            r_resp_q   <= miss_rresp_q;
                            s1_valid_q <= 1'b0;
                            state_q    <= ST_IDLE;
                        end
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
