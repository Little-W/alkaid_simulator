/*
 * Core-Integrated 2-Way Set-Associative L1 Instruction Cache (16 KB, 32B Line)
 *
 * - Sits directly on IFU M0 AXI4 read port inside core_top (zero ping-pong/interconnect latency on hit)
 * - Pipelined 1-cycle hit latency (ARREADY=1 -> RVALID=1 next cycle, 1 beat/cycle throughput)
 * - 4-beat INCR burst refill (ARLEN=3, 32-byte line) on DDR misses
 * - 1-cycle full invalidation on fence.i (FF valid array, 0 stall cycles)
 * - Automatic single-beat bypass for non-DDR regions (BootROM, etc.)
 * - Synchronous-read BRAMs for tags and data (<= 6 6-LUT levels on XC7)
 */

`include "defines.svh"

module core_icache #(
    parameter int ID_WIDTH         = 2,
    parameter int ADDR_WIDTH       = 64,
    parameter int DATA_WIDTH       = 64,
    parameter logic [ADDR_WIDTH-1:0] CACHE_BASE_ADDR  = 64'h0000_0000_8000_0000,
    parameter int CACHE_ADDR_WIDTH = 27,   // 128 MB DDR window
    parameter int NUM_SETS         = 256,  // 256 sets x 2 ways x 32B = 16 KB
    parameter int LINE_WORDS       = 4     // 4 x 64-bit beats = 32B line
) (
    input  wire                   clk,
    input  wire                   rst_n,
    input  wire                   invalidate_i,

    // Slave AXI4 Read Interface (from IFU)
    input  wire [ID_WIDTH-1:0]    S_AXI_ARID,
    input  wire [ADDR_WIDTH-1:0]  S_AXI_ARADDR,
    input  wire [7:0]             S_AXI_ARLEN,
    input  wire [2:0]             S_AXI_ARSIZE,
    input  wire [1:0]             S_AXI_ARBURST,
    input  wire                   S_AXI_ARLOCK,
    input  wire [3:0]             S_AXI_ARCACHE,
    input  wire [2:0]             S_AXI_ARPROT,
    input  wire [3:0]             S_AXI_ARQOS,
    input  wire                   S_AXI_ARVALID,
    output wire                   S_AXI_ARREADY,

    output wire [ID_WIDTH-1:0]    S_AXI_RID,
    output wire [DATA_WIDTH-1:0]  S_AXI_RDATA,
    output wire [1:0]             S_AXI_RRESP,
    output wire                   S_AXI_RLAST,
    output wire                   S_AXI_RVALID,
    input  wire                   S_AXI_RREADY,

    // Master AXI4 Read Interface (to M0_AXI)
    output wire [ID_WIDTH-1:0]    M_AXI_ARID,
    output wire [ADDR_WIDTH-1:0]  M_AXI_ARADDR,
    output wire [7:0]             M_AXI_ARLEN,
    output wire [2:0]             M_AXI_ARSIZE,
    output wire [1:0]             M_AXI_ARBURST,
    output wire                   M_AXI_ARLOCK,
    output wire [3:0]             M_AXI_ARCACHE,
    output wire [2:0]             M_AXI_ARPROT,
    output wire [3:0]             M_AXI_ARQOS,
    output wire                   M_AXI_ARVALID,
    input  wire                   M_AXI_ARREADY,

    input  wire [ID_WIDTH-1:0]    M_AXI_RID,
    input  wire [DATA_WIDTH-1:0]  M_AXI_RDATA,
    input  wire [1:0]             M_AXI_RRESP,
    input  wire                   M_AXI_RLAST,
    input  wire                   M_AXI_RVALID,
    output wire                   M_AXI_RREADY
);

    localparam int BYTE_BITS  = $clog2(DATA_WIDTH / 8); // 3
    localparam int WORD_BITS  = $clog2(LINE_WORDS);     // 2
    localparam int INDEX_BITS = $clog2(NUM_SETS);       // 8
    localparam int LINE_BITS  = BYTE_BITS + WORD_BITS;  // 5 (32 bytes)
    localparam int TAG_LSB    = LINE_BITS + INDEX_BITS; // 13
    localparam int TAG_WIDTH  = CACHE_ADDR_WIDTH - TAG_LSB; // 14
    localparam int DATA_DEPTH = NUM_SETS * LINE_WORDS;  // 1024

    // Unused slave inputs tie-off for clean lint
    wire unused_s_ar = (^S_AXI_ARLEN) ^ (^S_AXI_ARSIZE) ^ (^S_AXI_ARBURST) ^
                       S_AXI_ARLOCK ^ (^S_AXI_ARCACHE) ^ (^S_AXI_ARQOS) ^
                       (^M_AXI_RID);

    // State machine
    typedef enum logic [2:0] {
        ST_IDLE      = 3'd0,
        ST_MISS_AR   = 3'd1,
        ST_MISS_R    = 3'd2,
        ST_BYPASS_AR = 3'd3,
        ST_BYPASS_R  = 3'd4,
        ST_RESP      = 3'd5
    } state_e;

    state_e state_q;

    // Valid bits & LRU in FFs (1-cycle fence.i invalidation)
    logic [NUM_SETS-1:0] valid_w0_q;
    logic [NUM_SETS-1:0] valid_w1_q;
    logic [NUM_SETS-1:0] lru_q;

    // Synchronous BRAMs for tags and data
    logic [TAG_WIDTH-1:0]  tag_ram_w0  [0:NUM_SETS-1];
    logic [TAG_WIDTH-1:0]  tag_ram_w1  [0:NUM_SETS-1];
    logic [DATA_WIDTH-1:0] data_ram_w0 [0:DATA_DEPTH-1];
    logic [DATA_WIDTH-1:0] data_ram_w1 [0:DATA_DEPTH-1];

    // Stage 1 pipeline registers
    logic                    s1_valid_q;
    logic [ADDR_WIDTH-1:0]   s1_addr_q;
    logic [ID_WIDTH-1:0]     s1_id_q;
    logic [2:0]              s1_prot_q;
    logic                    s1_is_ddr_q;
    logic                    s1_v0_q;
    logic                    s1_v1_q;

    // Registered BRAM read outputs
    logic [TAG_WIDTH-1:0]    tag_r0_q;
    logic [TAG_WIDTH-1:0]    tag_r1_q;
    logic [DATA_WIDTH-1:0]   data_r0_q;
    logic [DATA_WIDTH-1:0]   data_r1_q;

    // Miss / refill tracking
    logic                    refill_way_q;
    logic [WORD_BITS-1:0]    beat_cnt_q;
    logic [DATA_WIDTH-1:0]   miss_rdata_q;
    logic [1:0]              miss_rresp_q;
    logic                    inv_during_refill_q;

    // Stage 0 decode
    wire [INDEX_BITS-1:0] s0_set    = S_AXI_ARADDR[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]  s0_word   = S_AXI_ARADDR[LINE_BITS-1:BYTE_BITS];
    wire                  s0_is_ddr = (S_AXI_ARADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                       CACHE_BASE_ADDR[ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);

    // Stage 1 hit detection
    wire [TAG_WIDTH-1:0]  s1_tag    = s1_addr_q[CACHE_ADDR_WIDTH-1:TAG_LSB];
    wire [INDEX_BITS-1:0] s1_set    = s1_addr_q[TAG_LSB-1:LINE_BITS];
    wire [WORD_BITS-1:0]  s1_word   = s1_addr_q[LINE_BITS-1:BYTE_BITS];
    wire                  s1_hit_w0 = s1_is_ddr_q && s1_v0_q && (tag_r0_q == s1_tag);
    wire                  s1_hit_w1 = s1_is_ddr_q && s1_v1_q && (tag_r1_q == s1_tag);
    wire                  s1_hit    = s1_hit_w0 || s1_hit_w1;

    wire s1_hit_valid   = (state_q == ST_IDLE) && s1_valid_q && s1_hit;
    wire s1_hit_consume = s1_hit_valid && S_AXI_RREADY;

    // Accept new AR in ST_IDLE when Stage 1 is empty or being consumed on a hit
    assign S_AXI_ARREADY = (state_q == ST_IDLE) && !invalidate_i && (!s1_valid_q || s1_hit_consume);
    wire s0_accept = S_AXI_ARVALID && S_AXI_ARREADY;

    // Slave R channel
    assign S_AXI_RVALID = s1_hit_valid || (state_q == ST_RESP);
    assign S_AXI_RID    = s1_id_q;
    assign S_AXI_RDATA  = (state_q == ST_RESP) ? miss_rdata_q :
                          (s1_hit_w1 ? data_r1_q : data_r0_q);
    assign S_AXI_RRESP  = (state_q == ST_RESP) ? miss_rresp_q : 2'b00;
    assign S_AXI_RLAST  = 1'b1;

    // Master AR / R channel
    assign M_AXI_ARVALID = (state_q == ST_MISS_AR) || (state_q == ST_BYPASS_AR);
    assign M_AXI_ARID    = s1_id_q;
    assign M_AXI_ARADDR  = (state_q == ST_MISS_AR) ?
                           {s1_addr_q[ADDR_WIDTH-1:LINE_BITS], {LINE_BITS{1'b0}}} :
                           s1_addr_q;
    assign M_AXI_ARLEN   = (state_q == ST_MISS_AR) ? 8'(LINE_WORDS - 1) : 8'd0;
    assign M_AXI_ARSIZE  = BYTE_BITS[2:0];
    assign M_AXI_ARBURST = 2'b01; // INCR
    assign M_AXI_ARLOCK  = 1'b0;
    assign M_AXI_ARCACHE = 4'b0000;
    assign M_AXI_ARPROT  = s1_prot_q;
    assign M_AXI_ARQOS   = 4'b0000;
    assign M_AXI_RREADY  = (state_q == ST_MISS_R) || (state_q == ST_BYPASS_R);

    // Synchronous BRAM ports (clean inference: 1 read port + 1 write port)
    wire refill_data_we    = (state_q == ST_MISS_R) && M_AXI_RVALID;
    wire refill_tag_we     = (state_q == ST_MISS_R) && M_AXI_RVALID && M_AXI_RLAST;
    wire [INDEX_BITS+WORD_BITS-1:0] refill_data_waddr = {s1_set, beat_cnt_q};
    wire [INDEX_BITS+WORD_BITS-1:0] s0_data_raddr     = {s0_set, s0_word};

    always_ff @(posedge clk) begin
        if (s0_accept) begin
            tag_r0_q  <= tag_ram_w0[s0_set];
            tag_r1_q  <= tag_ram_w1[s0_set];
            data_r0_q <= data_ram_w0[s0_data_raddr];
            data_r1_q <= data_ram_w1[s0_data_raddr];
        end
        if (refill_data_we) begin
            if (!refill_way_q) begin
                data_ram_w0[refill_data_waddr] <= M_AXI_RDATA;
            end else begin
                data_ram_w1[refill_data_waddr] <= M_AXI_RDATA;
            end
        end
        if (refill_tag_we) begin
            if (!refill_way_q) begin
                tag_ram_w0[s1_set] <= s1_tag;
            end else begin
                tag_ram_w1[s1_set] <= s1_tag;
            end
        end
    end

    // Main FSM and metadata updates
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q             <= ST_IDLE;
            valid_w0_q          <= '0;
            valid_w1_q          <= '0;
            lru_q               <= '0;
            s1_valid_q          <= 1'b0;
            s1_addr_q           <= '0;
            s1_id_q             <= '0;
            s1_prot_q           <= 3'b100;
            s1_is_ddr_q         <= 1'b0;
            s1_v0_q             <= 1'b0;
            s1_v1_q             <= 1'b0;
            refill_way_q        <= 1'b0;
            beat_cnt_q          <= '0;
            miss_rdata_q        <= '0;
            miss_rresp_q        <= 2'b00;
            inv_during_refill_q <= 1'b0;
        end else begin
            // 1-cycle full invalidation on fence.i
            if (invalidate_i) begin
                valid_w0_q <= '0;
                valid_w1_q <= '0;
                if (state_q == ST_MISS_AR || state_q == ST_MISS_R) begin
                    inv_during_refill_q <= 1'b1;
                end
            end

            case (state_q)
                ST_IDLE: begin
                    // Update LRU on hit
                    if (s1_hit_consume) begin
                        lru_q[s1_set] <= s1_hit_w0 ? 1'b1 : 1'b0;
                    end

                    // Stage 1 miss or bypass transition
                    if (s1_valid_q && !s1_hit) begin
                        if (s1_is_ddr_q) begin
                            state_q             <= ST_MISS_AR;
                            // Prefer invalid way if available, else LRU
                            refill_way_q        <= (!s1_v0_q) ? 1'b0 :
                                                   (!s1_v1_q) ? 1'b1 : lru_q[s1_set];
                            inv_during_refill_q <= invalidate_i;
                            miss_rresp_q        <= 2'b00;
                        end else begin
                            state_q             <= ST_BYPASS_AR;
                        end
                    end else begin
                        // Pipeline advance
                        if (s0_accept) begin
                            s1_valid_q  <= 1'b1;
                            s1_addr_q   <= S_AXI_ARADDR;
                            s1_id_q     <= S_AXI_ARID;
                            s1_prot_q   <= S_AXI_ARPROT;
                            s1_is_ddr_q <= s0_is_ddr;
                            s1_v0_q     <= valid_w0_q[s0_set];
                            s1_v1_q     <= valid_w1_q[s0_set];
                        end else if (s1_hit_consume) begin
                            s1_valid_q  <= 1'b0;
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
                        if (beat_cnt_q == s1_word) begin
                            miss_rdata_q <= M_AXI_RDATA;
                        end
                        if (M_AXI_RRESP != 2'b00) begin
                            miss_rresp_q <= M_AXI_RRESP;
                        end
                        if (M_AXI_RLAST) begin
                            if (!inv_during_refill_q && !invalidate_i && (M_AXI_RRESP == 2'b00) && (miss_rresp_q == 2'b00)) begin
                                if (!refill_way_q) begin
                                    valid_w0_q[s1_set] <= 1'b1;
                                end else begin
                                    valid_w1_q[s1_set] <= 1'b1;
                                end
                                lru_q[s1_set] <= ~refill_way_q;
                            end
                            state_q <= ST_RESP;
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
                        miss_rdata_q <= M_AXI_RDATA;
                        miss_rresp_q <= M_AXI_RRESP;
                        state_q      <= ST_RESP;
                    end
                end

                ST_RESP: begin
                    if (S_AXI_RREADY) begin
                        s1_valid_q <= 1'b0;
                        state_q    <= ST_IDLE;
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
