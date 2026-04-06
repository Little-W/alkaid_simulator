module axi_lite_cache_fetch #(
    parameter integer C_AXI_ADDR_WIDTH = 32,
    parameter integer C_AXI_DATA_WIDTH = 32,
    parameter integer LINE_BYTES       = 32,
    parameter integer OUTSTANDING      = 8
) (
    input  wire                             clk,
    input  wire                             rst_n,

    input  wire                             start_i,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      line_base_addr_i,
    input  wire [((LINE_BYTES/(C_AXI_DATA_WIDTH/8)) <= 1 ? 1 : $clog2(LINE_BYTES/(C_AXI_DATA_WIDTH/8)))-1:0] first_word_idx_i,
    input  wire [2:0]                       arprot_i,
    output logic                            busy_o,
    output wire                             done_o,

    output wire                             word_valid_o,
    output wire [C_AXI_DATA_WIDTH-1:0]      word_data_o,
    output wire [1:0]                       word_resp_o,
    output wire [((LINE_BYTES/(C_AXI_DATA_WIDTH/8)) <= 1 ? 1 : $clog2(LINE_BYTES/(C_AXI_DATA_WIDTH/8)))-1:0] word_idx_o,

    output logic [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output logic [2:0]                      M_AXI_ARPROT,
    output logic                            M_AXI_ARVALID,
    input  wire                             M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]      M_AXI_RDATA,
    input  wire [1:0]                       M_AXI_RRESP,
    input  wire                             M_AXI_RVALID,
    output logic                            M_AXI_RREADY
);
    localparam integer WORD_BYTES = (C_AXI_DATA_WIDTH/8);
    localparam integer LINE_WORDS = (LINE_BYTES/WORD_BYTES);
    localparam integer WORD_IDX_W = (LINE_WORDS <= 1) ? 1 : $clog2(LINE_WORDS);
    localparam integer LINE_OFF_W = (LINE_BYTES <= 1) ? 1 : $clog2(LINE_BYTES);
    localparam integer WORD_OFF_W = (WORD_BYTES <= 1) ? 1 : $clog2(WORD_BYTES);
    localparam integer CNT_W      = (LINE_WORDS <= 1) ? 1 : $clog2(LINE_WORDS + 1);
    localparam integer OUTS_LIM   = (OUTSTANDING < 1) ? 1 : OUTSTANDING;
    localparam integer OUTS_W     = (OUTS_LIM <= 1) ? 1 : $clog2(OUTS_LIM + 1);

    logic [C_AXI_ADDR_WIDTH-1:0] line_base_q;
    logic [2:0]                  arprot_q;
    logic [WORD_IDX_W-1:0]       first_word_idx_q;
    logic [CNT_W-1:0]            issue_cnt_q;
    logic [CNT_W-1:0]            recv_cnt_q;
    logic [OUTS_W-1:0]           inflight_cnt_q;

    wire [WORD_IDX_W-1:0] issue_word_idx;
    wire [WORD_IDX_W-1:0] recv_word_idx;
    wire                  issue_fire;
    wire                  recv_fire;
    wire                  recv_last;

    function automatic [WORD_IDX_W-1:0] wrap_word_idx(
        input [WORD_IDX_W-1:0] base,
        input integer          ofs
    );
        integer tmp;
        begin
            tmp = base + ofs;
            while (tmp >= LINE_WORDS) begin
                tmp = tmp - LINE_WORDS;
            end
            wrap_word_idx = WORD_IDX_W'(tmp);
        end
    endfunction

    assign issue_word_idx = wrap_word_idx(first_word_idx_q, issue_cnt_q);
    assign recv_word_idx  = wrap_word_idx(first_word_idx_q, recv_cnt_q);

    always_comb begin
        M_AXI_ARVALID = 1'b0;
        M_AXI_ARADDR  = '0;
        M_AXI_ARPROT  = arprot_q;
        if (busy_o && (issue_cnt_q < LINE_WORDS) && (inflight_cnt_q < OUTS_LIM)) begin
            M_AXI_ARVALID = 1'b1;
            M_AXI_ARADDR  = line_base_q + ({{(C_AXI_ADDR_WIDTH-WORD_IDX_W-WORD_OFF_W){1'b0}}, issue_word_idx, {WORD_OFF_W{1'b0}}});
        end
    end

    assign issue_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    assign recv_fire  = M_AXI_RVALID && M_AXI_RREADY;
    assign recv_last  = recv_fire && (recv_cnt_q == LINE_WORDS-1);

    always_comb begin
        M_AXI_RREADY = busy_o;
    end

    assign word_valid_o = recv_fire;
    assign word_data_o  = M_AXI_RDATA;
    assign word_resp_o  = M_AXI_RRESP;
    assign word_idx_o   = recv_word_idx;
    assign done_o       = recv_last;

    initial begin
        if (WORD_BYTES <= 0) begin
            $fatal(1, "%m WORD_BYTES must be > 0");
        end
        if (LINE_BYTES <= 0) begin
            $fatal(1, "%m LINE_BYTES must be > 0");
        end
        if ((LINE_BYTES % WORD_BYTES) != 0) begin
            $fatal(1, "%m LINE_BYTES must be a multiple of WORD_BYTES");
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_o           <= 1'b0;
            line_base_q      <= '0;
            arprot_q         <= 3'b000;
            first_word_idx_q <= '0;
            issue_cnt_q      <= '0;
            recv_cnt_q       <= '0;
            inflight_cnt_q   <= '0;
        end else begin
            if (start_i && !busy_o) begin
                busy_o           <= 1'b1;
                line_base_q      <= line_base_addr_i;
                arprot_q         <= arprot_i;
                first_word_idx_q <= first_word_idx_i;
                issue_cnt_q      <= '0;
                recv_cnt_q       <= '0;
                inflight_cnt_q   <= '0;
            end else if (busy_o) begin
                case ({issue_fire, recv_fire})
                    2'b10: begin
                        issue_cnt_q    <= issue_cnt_q + 1'b1;
                        inflight_cnt_q <= inflight_cnt_q + 1'b1;
                    end
                    2'b01: begin
                        recv_cnt_q     <= recv_cnt_q + 1'b1;
                        inflight_cnt_q <= inflight_cnt_q - 1'b1;
                    end
                    2'b11: begin
                        issue_cnt_q    <= issue_cnt_q + 1'b1;
                        recv_cnt_q     <= recv_cnt_q + 1'b1;
                    end
                    default: begin
                    end
                endcase

                if (recv_last) begin
                    busy_o <= 1'b0;
                end
            end
        end
    end
endmodule
