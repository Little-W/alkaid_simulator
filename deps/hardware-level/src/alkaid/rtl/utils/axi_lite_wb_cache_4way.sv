module axi_lite_wb_cache_4way #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 32,
    parameter integer CACHE_WAYS         = 4,
    parameter integer CACHE_BYTES        = 4096,
    parameter integer CACHE_LINE_BYTES   = 32,
    parameter integer UNCACHE_ENABLE     = 0,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] IMEM_BASE_ADDR     = 32'h8000_0000,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] IMEM_END_ADDR      = 32'h8000_ffff,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] DMEM_BASE_ADDR     = 32'h8010_0000,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] DMEM_END_ADDR      = 32'h8010_ffff,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] UNCACHE_BASE_ADDR  = 32'h0000_0000,
    parameter logic [C_S_AXI_ADDR_WIDTH-1:0] UNCACHE_END_OFFSET = 32'h0000_0000,
    parameter integer AR_FIFO_DEPTH      = 8,
    parameter integer AW_FIFO_DEPTH      = 8,
    parameter integer W_FIFO_DEPTH       = 8,
    parameter integer R_FIFO_DEPTH       = 8,
    parameter integer B_FIFO_DEPTH       = 8
) (
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,

    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
    input  wire [                       2 : 0] S_AXI_AWPROT,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,
    input  wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,
    output wire [                       1 : 0] S_AXI_BRESP,
    output wire                                S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,
    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
    input  wire [                       2 : 0] S_AXI_ARPROT,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,
    output wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
    output wire [                       1 : 0] S_AXI_RRESP,
    output wire                                S_AXI_RVALID,
    input  wire                                S_AXI_RREADY,

    output wire [    C_S_AXI_ADDR_WIDTH-1 : 0] M_AXI_AWADDR,
    output wire [                       2 : 0] M_AXI_AWPROT,
    output wire                                M_AXI_AWVALID,
    input  wire                                M_AXI_AWREADY,
    output wire [    C_S_AXI_DATA_WIDTH-1 : 0] M_AXI_WDATA,
    output wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] M_AXI_WSTRB,
    output wire                                M_AXI_WVALID,
    input  wire                                M_AXI_WREADY,
    input  wire [                       1 : 0] M_AXI_BRESP,
    input  wire                                M_AXI_BVALID,
    output wire                                M_AXI_BREADY,
    output wire [    C_S_AXI_ADDR_WIDTH-1 : 0] M_AXI_ARADDR,
    output wire [                       2 : 0] M_AXI_ARPROT,
    output wire                                M_AXI_ARVALID,
    input  wire                                M_AXI_ARREADY,
    input  wire [    C_S_AXI_DATA_WIDTH-1 : 0] M_AXI_RDATA,
    input  wire [                       1 : 0] M_AXI_RRESP,
    input  wire                                M_AXI_RVALID,
    output wire                                M_AXI_RREADY
);
    localparam integer WORD_BYTES        = (C_S_AXI_DATA_WIDTH/8);
    localparam integer LINE_WORDS        = (CACHE_LINE_BYTES/WORD_BYTES);
    localparam integer LINE_OFF_W        = (CACHE_LINE_BYTES <= 1) ? 1 : $clog2(CACHE_LINE_BYTES);
    localparam integer WORD_IDX_W        = (LINE_WORDS <= 1) ? 1 : $clog2(LINE_WORDS);
    localparam integer WAY_IDX_W         = (CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS);
    localparam integer STRB_W            = (C_S_AXI_DATA_WIDTH/8);
    localparam integer FETCH_OUTSTANDING = 8;

    localparam integer RD_PTR_W = (AR_FIFO_DEPTH <= 1) ? 1 : $clog2(AR_FIFO_DEPTH);
    localparam integer RD_CNT_W = (AR_FIFO_DEPTH <= 1) ? 1 : $clog2(AR_FIFO_DEPTH + 1);
    localparam integer AW_PTR_W = (AW_FIFO_DEPTH <= 1) ? 1 : $clog2(AW_FIFO_DEPTH);
    localparam integer AW_CNT_W = (AW_FIFO_DEPTH <= 1) ? 1 : $clog2(AW_FIFO_DEPTH + 1);
    localparam integer W_PTR_W  = (W_FIFO_DEPTH <= 1) ? 1 : $clog2(W_FIFO_DEPTH);
    localparam integer W_CNT_W  = (W_FIFO_DEPTH <= 1) ? 1 : $clog2(W_FIFO_DEPTH + 1);

    wire rst_n = S_AXI_ARESETN;

    function automatic logic addr_in_range(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] addr,
        input logic [C_S_AXI_ADDR_WIDTH-1:0] base,
        input logic [C_S_AXI_ADDR_WIDTH-1:0] last
    );
        addr_in_range = (addr >= base) && (addr <= last);
    endfunction

    function automatic logic addr_in_uncache(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] addr
    );
        logic [C_S_AXI_ADDR_WIDTH-1:0] end_addr;
        begin
            end_addr = UNCACHE_BASE_ADDR + UNCACHE_END_OFFSET;
            if (UNCACHE_ENABLE == 0) begin
                addr_in_uncache = 1'b0;
            end else begin
                addr_in_uncache = (addr >= UNCACHE_BASE_ADDR) && (addr <= end_addr);
            end
        end
    endfunction

    function automatic logic addr_cacheable(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] addr
    );
        logic in_cache_win;
        begin
            in_cache_win = addr_in_range(addr, IMEM_BASE_ADDR, IMEM_END_ADDR) ||
                           addr_in_range(addr, DMEM_BASE_ADDR, DMEM_END_ADDR);
            addr_cacheable = in_cache_win && !addr_in_uncache(addr);
        end
    endfunction

    function automatic [WORD_IDX_W-1:0] get_word_idx(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] addr
    );
        begin
            if (LINE_WORDS <= 1) begin
                get_word_idx = '0;
            end else begin
                get_word_idx = addr[LINE_OFF_W-1 -: WORD_IDX_W];
            end
        end
    endfunction

    function automatic [C_S_AXI_ADDR_WIDTH-1:0] get_line_base(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] addr
    );
        get_line_base = {addr[C_S_AXI_ADDR_WIDTH-1:LINE_OFF_W], {LINE_OFF_W{1'b0}}};
    endfunction

    function automatic [C_S_AXI_DATA_WIDTH-1:0] merge_by_strb(
        input [C_S_AXI_DATA_WIDTH-1:0] base_data,
        input [C_S_AXI_DATA_WIDTH-1:0] new_data,
        input [STRB_W-1:0]            strb
    );
        integer bi;
        begin
            merge_by_strb = base_data;
            for (bi = 0; bi < STRB_W; bi = bi + 1) begin
                if (strb[bi]) begin
                    merge_by_strb[bi*8 +: 8] = new_data[bi*8 +: 8];
                end
            end
        end
    endfunction

    function automatic [RD_PTR_W-1:0] rd_ptr_inc(input [RD_PTR_W-1:0] ptr);
        begin
            if (AR_FIFO_DEPTH <= 1) begin
                rd_ptr_inc = '0;
            end else if (ptr == AR_FIFO_DEPTH-1) begin
                rd_ptr_inc = '0;
            end else begin
                rd_ptr_inc = ptr + 1'b1;
            end
        end
    endfunction

    function automatic [AW_PTR_W-1:0] aw_ptr_inc(input [AW_PTR_W-1:0] ptr);
        begin
            if (AW_FIFO_DEPTH <= 1) begin
                aw_ptr_inc = '0;
            end else if (ptr == AW_FIFO_DEPTH-1) begin
                aw_ptr_inc = '0;
            end else begin
                aw_ptr_inc = ptr + 1'b1;
            end
        end
    endfunction

    function automatic [W_PTR_W-1:0] w_ptr_inc(input [W_PTR_W-1:0] ptr);
        begin
            if (W_FIFO_DEPTH <= 1) begin
                w_ptr_inc = '0;
            end else if (ptr == W_FIFO_DEPTH-1) begin
                w_ptr_inc = '0;
            end else begin
                w_ptr_inc = ptr + 1'b1;
            end
        end
    endfunction

    // ---------------------------------------------------------------------
    // Cache ctrl / refill engine interface
    // ---------------------------------------------------------------------
    logic                          ctrl_lookup_valid;
    logic                          ctrl_lookup_is_write;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ctrl_lookup_addr;
    logic                          ctrl_resp_valid;
    logic                          ctrl_resp_hit;
    logic [C_S_AXI_DATA_WIDTH-1:0] ctrl_resp_rdata;
    logic [WAY_IDX_W-1:0]          ctrl_resp_hit_way;
    logic [WAY_IDX_W-1:0]          ctrl_resp_alloc_way;
    logic                          ctrl_resp_fill_line_match;
    logic                          ctrl_resp_fill_word_ready;

    logic                          ctrl_fill_start;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ctrl_fill_start_addr;
    logic [WAY_IDX_W-1:0]          ctrl_fill_start_way;
    logic                          ctrl_fill_word_valid;
    logic                          ctrl_fill_word_ok;
    logic [WORD_IDX_W-1:0]         ctrl_fill_word_idx;
    logic [C_S_AXI_DATA_WIDTH-1:0] ctrl_fill_word_data;
    logic                          ctrl_fill_done;

    logic                          ctrl_upd_valid;
    wire                           ctrl_upd_ready;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ctrl_upd_addr;
    logic [WAY_IDX_W-1:0]          ctrl_upd_way;
    logic [C_S_AXI_DATA_WIDTH-1:0] ctrl_upd_data;
    logic [STRB_W-1:0]             ctrl_upd_strb;

    logic                          ctrl_fill_active;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ctrl_fill_line_base;
    logic [WAY_IDX_W-1:0]          ctrl_fill_way;

    // ---------------------------------------------------------------------
    // Read request FIFO (slave-side outstanding)
    // ---------------------------------------------------------------------
    logic [C_S_AXI_ADDR_WIDTH-1:0] rd_addr_fifo      [0:AR_FIFO_DEPTH-1];
    logic [2:0]                    rd_prot_fifo      [0:AR_FIFO_DEPTH-1];
    logic                          rd_cacheable_fifo [0:AR_FIFO_DEPTH-1];
    logic [RD_PTR_W-1:0]           rd_head_q;
    logic [RD_PTR_W-1:0]           rd_tail_q;
    logic [RD_CNT_W-1:0]           rd_count_q;

    logic                          rd_cur_valid_q;
    logic                          rd_cur_cacheable_q;
    logic                          rd_cur_lookup_wait_q;
    logic                          rd_cur_wait_fill_q;
    logic                          rd_cur_need_fill_start_q;
    logic                          rd_cur_wait_uncache_q;
    logic                          rd_cur_uncache_ar_sent_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0] rd_cur_addr_q;
    logic [2:0]                    rd_cur_prot_q;
    logic [WORD_IDX_W-1:0]         rd_cur_word_idx_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0] rd_cur_line_base_q;
    logic [WAY_IDX_W-1:0]          rd_cur_alloc_way_q;

    logic                          rd_resp_valid_q;
    logic [C_S_AXI_DATA_WIDTH-1:0] rd_resp_data_q;
    logic [1:0]                    rd_resp_resp_q;

    // ---------------------------------------------------------------------
    // Write request FIFOs (slave-side outstanding)
    // ---------------------------------------------------------------------
    logic [C_S_AXI_ADDR_WIDTH-1:0] aw_addr_fifo [0:AW_FIFO_DEPTH-1];
    logic [2:0]                    aw_prot_fifo [0:AW_FIFO_DEPTH-1];
    logic [AW_PTR_W-1:0]           aw_head_q;
    logic [AW_PTR_W-1:0]           aw_tail_q;
    logic [AW_CNT_W-1:0]           aw_count_q;

    logic [C_S_AXI_DATA_WIDTH-1:0] w_data_fifo  [0:W_FIFO_DEPTH-1];
    logic [STRB_W-1:0]             w_strb_fifo  [0:W_FIFO_DEPTH-1];
    logic [W_PTR_W-1:0]            w_head_q;
    logic [W_PTR_W-1:0]            w_tail_q;
    logic [W_CNT_W-1:0]            w_count_q;

    logic                          wr_cur_valid_q;
    logic                          wr_cur_cacheable_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0] wr_cur_addr_q;
    logic [2:0]                    wr_cur_prot_q;
    logic [C_S_AXI_DATA_WIDTH-1:0] wr_cur_data_q;
    logic [STRB_W-1:0]             wr_cur_strb_q;
    logic                          wr_cur_aw_sent_q;
    logic                          wr_cur_w_sent_q;
    logic                          wr_cur_bus_done_q;
    logic [1:0]                    wr_cur_bresp_q;
    logic                          wr_cur_lookup_wait_q;
    logic                          wr_cur_lookup_done_q;
    logic                          wr_cur_hit_upd_pending_q;
    logic [WAY_IDX_W-1:0]          wr_cur_hit_way_q;

    logic                          wr_resp_valid_q;
    logic [1:0]                    wr_resp_resp_q;

    // ---------------------------------------------------------------------
    // Active fill-line write overlay
    // ---------------------------------------------------------------------
    logic [LINE_WORDS-1:0]         fill_overlay_valid_q;
    logic [STRB_W-1:0]             fill_overlay_strb_q [0:LINE_WORDS-1];
    logic [C_S_AXI_DATA_WIDTH-1:0] fill_overlay_data_q [0:LINE_WORDS-1];

    // ---------------------------------------------------------------------
    // Fetch engine / shared read master port
    // ---------------------------------------------------------------------
    logic                          fetch_start;
    logic [2:0]                    fetch_start_prot_q;
    wire                           fetch_busy;
    wire                           fetch_done;
    wire                           fetch_word_valid;
    wire [C_S_AXI_DATA_WIDTH-1:0]  fetch_word_data;
    wire [1:0]                     fetch_word_resp;
    wire [WORD_IDX_W-1:0]          fetch_word_idx;
    wire [C_S_AXI_ADDR_WIDTH-1:0]  fetch_m_araddr;
    wire [2:0]                     fetch_m_arprot;
    wire                           fetch_m_arvalid;
    wire                           fetch_m_arready;
    wire                           fetch_m_rready;

    wire                           rd_fifo_full;
    wire                           aw_fifo_full;
    wire                           w_fifo_full;
    wire                           rd_accept_fire;
    wire                           aw_accept_fire;
    wire                           w_accept_fire;

    wire                           rd_can_start_new;
    wire                           rd_fifo_launch;
    wire                           rd_direct_launch;
    wire                           rd_start_any;
    wire [C_S_AXI_ADDR_WIDTH-1:0]  rd_start_addr;
    wire [2:0]                     rd_start_prot;
    wire                           rd_start_cacheable;
    wire [WORD_IDX_W-1:0]          rd_start_word_idx;
    wire [C_S_AXI_ADDR_WIDTH-1:0]  rd_start_line_base;
    wire                           rd_start_lookup_pulse;

    wire                           wr_can_load_new;
    wire                           wr_load_new;
    wire                           wr_start_lookup_pulse;
    wire [WORD_IDX_W-1:0]          wr_cur_word_idx;
    wire [C_S_AXI_ADDR_WIDTH-1:0]  wr_cur_line_base;

    wire                           rd_wait_fetch_word_match;
    wire                           rd_lookup_fetch_word_match_now;
    wire                           fetch_overlay_hit;
    wire [C_S_AXI_DATA_WIDTH-1:0]  fetch_word_data_merged;
    integer                        ov_i;

    // ---------------------------------------------------------------------
    // Front-end ready/valid
    // ---------------------------------------------------------------------
    assign rd_fifo_full   = (rd_count_q == AR_FIFO_DEPTH);
    assign aw_fifo_full   = (aw_count_q == AW_FIFO_DEPTH);
    assign w_fifo_full    = (w_count_q  == W_FIFO_DEPTH);

    assign S_AXI_ARREADY  = rst_n && !rd_fifo_full;
    assign S_AXI_AWREADY  = rst_n && !aw_fifo_full;
    assign S_AXI_WREADY   = rst_n && !w_fifo_full;

    assign rd_accept_fire = S_AXI_ARVALID && S_AXI_ARREADY;
    assign aw_accept_fire = S_AXI_AWVALID && S_AXI_AWREADY;
    assign w_accept_fire  = S_AXI_WVALID  && S_AXI_WREADY;

    assign S_AXI_RVALID   = rd_resp_valid_q;
    assign S_AXI_RDATA    = rd_resp_data_q;
    assign S_AXI_RRESP    = rd_resp_resp_q;

    assign S_AXI_BVALID   = wr_resp_valid_q;
    assign S_AXI_BRESP    = wr_resp_resp_q;

    // ---------------------------------------------------------------------
    // Read launch selection. Empty queue head can bypass FIFO for 1-cycle hit.
    // ---------------------------------------------------------------------
    assign rd_can_start_new     = rst_n && !rd_cur_valid_q && !rd_resp_valid_q;
    assign rd_fifo_launch       = rd_can_start_new && (rd_count_q != 0);
    assign rd_direct_launch     = rd_can_start_new && (rd_count_q == 0) && rd_accept_fire;
    assign rd_start_any         = rd_fifo_launch || rd_direct_launch;
    assign rd_start_addr        = rd_fifo_launch ? rd_addr_fifo[rd_head_q]      : S_AXI_ARADDR;
    assign rd_start_prot        = rd_fifo_launch ? rd_prot_fifo[rd_head_q]      : S_AXI_ARPROT;
    assign rd_start_cacheable   = rd_fifo_launch ? rd_cacheable_fifo[rd_head_q] : addr_cacheable(S_AXI_ARADDR);
    assign rd_start_word_idx    = get_word_idx(rd_start_addr);
    assign rd_start_line_base   = get_line_base(rd_start_addr);
    assign rd_start_lookup_pulse = rd_start_any && rd_start_cacheable;

    // ---------------------------------------------------------------------
    // Write load / lookup
    // ---------------------------------------------------------------------
    assign wr_can_load_new      = rst_n && !wr_cur_valid_q && !wr_resp_valid_q && (aw_count_q != 0) && (w_count_q != 0);
    assign wr_load_new          = wr_can_load_new;
    assign wr_cur_word_idx      = get_word_idx(wr_cur_addr_q);
    assign wr_cur_line_base     = get_line_base(wr_cur_addr_q);
    assign wr_start_lookup_pulse = wr_cur_valid_q && wr_cur_cacheable_q && !wr_cur_lookup_wait_q &&
                                   !wr_cur_lookup_done_q && !wr_cur_hit_upd_pending_q && !rd_start_lookup_pulse;

    // ---------------------------------------------------------------------
    // Shared ctrl lookup arbitration (read priority)
    // ---------------------------------------------------------------------
    assign ctrl_lookup_valid    = rd_start_lookup_pulse || wr_start_lookup_pulse;
    assign ctrl_lookup_is_write = !rd_start_lookup_pulse;
    assign ctrl_lookup_addr     = rd_start_lookup_pulse ? rd_start_addr : wr_cur_addr_q;

    // ---------------------------------------------------------------------
    // Fill data merge with active fill-line overlay
    // ---------------------------------------------------------------------
    assign fetch_overlay_hit     = fill_overlay_valid_q[fetch_word_idx];
    assign fetch_word_data_merged = fetch_overlay_hit ?
                                    merge_by_strb(fetch_word_data, fill_overlay_data_q[fetch_word_idx], fill_overlay_strb_q[fetch_word_idx]) :
                                    fetch_word_data;

    assign ctrl_fill_word_valid = fetch_word_valid;
    assign ctrl_fill_word_ok    = (fetch_word_resp == 2'b00);
    assign ctrl_fill_word_idx   = fetch_word_idx;
    assign ctrl_fill_word_data  = fetch_word_data_merged;
    assign ctrl_fill_done       = fetch_done;

    // ---------------------------------------------------------------------
    // Current write hit update -> ctrl write port (consumed when no fill beat)
    // ---------------------------------------------------------------------
    assign ctrl_upd_valid = wr_cur_hit_upd_pending_q && ctrl_upd_ready;
    assign ctrl_upd_addr  = wr_cur_addr_q;
    assign ctrl_upd_way   = wr_cur_hit_way_q;
    assign ctrl_upd_data  = wr_cur_data_q;
    assign ctrl_upd_strb  = wr_cur_strb_q;

    // ---------------------------------------------------------------------
    // Fill-wait beat matching
    // ---------------------------------------------------------------------
    assign rd_wait_fetch_word_match = rd_cur_valid_q && rd_cur_wait_fill_q && fetch_word_valid && ctrl_fill_active &&
                                      (ctrl_fill_line_base == rd_cur_line_base_q) && (fetch_word_idx == rd_cur_word_idx_q);
    assign rd_lookup_fetch_word_match_now = rd_cur_valid_q && rd_cur_lookup_wait_q && ctrl_resp_valid && fetch_word_valid &&
                                            ctrl_resp_fill_line_match && (ctrl_fill_line_base == rd_cur_line_base_q) &&
                                            (fetch_word_idx == rd_cur_word_idx_q);

    // ---------------------------------------------------------------------
    // Master port sharing: refill owns AR/R while active. Otherwise uncached read uses it.
    // ---------------------------------------------------------------------
    assign M_AXI_ARADDR  = fetch_busy ? fetch_m_araddr : rd_cur_addr_q;
    assign M_AXI_ARPROT  = fetch_busy ? fetch_m_arprot : rd_cur_prot_q;
    assign M_AXI_ARVALID = fetch_busy ? fetch_m_arvalid : (rd_cur_valid_q && rd_cur_wait_uncache_q && !rd_cur_uncache_ar_sent_q);
    assign fetch_m_arready = fetch_busy ? M_AXI_ARREADY : 1'b0;

    assign M_AXI_RREADY = fetch_busy ? fetch_m_rready : (rd_cur_valid_q && rd_cur_wait_uncache_q && rd_cur_uncache_ar_sent_q);

    assign M_AXI_AWADDR  = wr_cur_addr_q;
    assign M_AXI_AWPROT  = wr_cur_prot_q;
    assign M_AXI_AWVALID = wr_cur_valid_q && !wr_cur_aw_sent_q;
    assign M_AXI_WDATA   = wr_cur_data_q;
    assign M_AXI_WSTRB   = wr_cur_strb_q;
    assign M_AXI_WVALID  = wr_cur_valid_q && !wr_cur_w_sent_q;
    assign M_AXI_BREADY  = wr_cur_valid_q && !wr_resp_valid_q;

    // ---------------------------------------------------------------------
    // Submodules
    // ---------------------------------------------------------------------
    axi_lite_wb_cache_ctrl #(
        .C_AXI_ADDR_WIDTH (C_S_AXI_ADDR_WIDTH),
        .C_AXI_DATA_WIDTH (C_S_AXI_DATA_WIDTH),
        .CACHE_WAYS       (CACHE_WAYS),
        .CACHE_BYTES      (CACHE_BYTES),
        .CACHE_LINE_BYTES (CACHE_LINE_BYTES)
    ) u_ctrl (
        .clk                     (S_AXI_ACLK),
        .rst_n                   (rst_n),
        .lookup_valid_i          (ctrl_lookup_valid),
        .lookup_is_write_i       (ctrl_lookup_is_write),
        .lookup_addr_i           (ctrl_lookup_addr),
        .resp_valid_o            (ctrl_resp_valid),
        .resp_hit_o              (ctrl_resp_hit),
        .resp_rdata_o            (ctrl_resp_rdata),
        .resp_hit_way_o          (ctrl_resp_hit_way),
        .resp_alloc_way_o        (ctrl_resp_alloc_way),
        .resp_fill_line_match_o  (ctrl_resp_fill_line_match),
        .resp_fill_word_ready_o  (ctrl_resp_fill_word_ready),
        .fill_start_i            (ctrl_fill_start),
        .fill_start_addr_i       (ctrl_fill_start_addr),
        .fill_start_way_i        (ctrl_fill_start_way),
        .fill_word_valid_i       (ctrl_fill_word_valid),
        .fill_word_ok_i          (ctrl_fill_word_ok),
        .fill_word_idx_i         (ctrl_fill_word_idx),
        .fill_word_data_i        (ctrl_fill_word_data),
        .fill_done_i             (ctrl_fill_done),
        .upd_valid_i             (ctrl_upd_valid),
        .upd_ready_o             (ctrl_upd_ready),
        .upd_addr_i              (ctrl_upd_addr),
        .upd_way_i               (ctrl_upd_way),
        .upd_data_i              (ctrl_upd_data),
        .upd_strb_i              (ctrl_upd_strb),
        .fill_active_o           (ctrl_fill_active),
        .fill_line_base_o        (ctrl_fill_line_base),
        .fill_way_o              (ctrl_fill_way)
    );

    axi_lite_cache_fetch #(
        .C_AXI_ADDR_WIDTH (C_S_AXI_ADDR_WIDTH),
        .C_AXI_DATA_WIDTH (C_S_AXI_DATA_WIDTH),
        .LINE_BYTES       (CACHE_LINE_BYTES),
        .OUTSTANDING      (FETCH_OUTSTANDING)
    ) u_fetch (
        .clk              (S_AXI_ACLK),
        .rst_n            (rst_n),
        .start_i          (fetch_start),
        .line_base_addr_i (get_line_base(ctrl_fill_start_addr)),
        .first_word_idx_i (get_word_idx(ctrl_fill_start_addr)),
        .arprot_i         (fetch_start_prot_q),
        .busy_o           (fetch_busy),
        .done_o           (fetch_done),
        .word_valid_o     (fetch_word_valid),
        .word_data_o      (fetch_word_data),
        .word_resp_o      (fetch_word_resp),
        .word_idx_o       (fetch_word_idx),
        .M_AXI_ARADDR     (fetch_m_araddr),
        .M_AXI_ARPROT     (fetch_m_arprot),
        .M_AXI_ARVALID    (fetch_m_arvalid),
        .M_AXI_ARREADY    (fetch_m_arready),
        .M_AXI_RDATA      (M_AXI_RDATA),
        .M_AXI_RRESP      (M_AXI_RRESP),
        .M_AXI_RVALID     (M_AXI_RVALID),
        .M_AXI_RREADY     (fetch_m_rready)
    );

    // ---------------------------------------------------------------------
    // FIFOs
    // ---------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge rst_n) begin
        if (!rst_n) begin
            rd_head_q  <= '0;
            rd_tail_q  <= '0;
            rd_count_q <= '0;
        end else begin
            if (rd_accept_fire && !rd_direct_launch) begin
                rd_addr_fifo[rd_tail_q]      <= S_AXI_ARADDR;
                rd_prot_fifo[rd_tail_q]      <= S_AXI_ARPROT;
                rd_cacheable_fifo[rd_tail_q] <= addr_cacheable(S_AXI_ARADDR);
                rd_tail_q                    <= rd_ptr_inc(rd_tail_q);
            end

            case ({(rd_accept_fire && !rd_direct_launch), rd_fifo_launch})
                2'b10: rd_count_q <= rd_count_q + 1'b1;
                2'b01: rd_count_q <= rd_count_q - 1'b1;
                default: rd_count_q <= rd_count_q;
            endcase

            if (rd_fifo_launch) begin
                rd_head_q <= rd_ptr_inc(rd_head_q);
            end
        end
    end

    always_ff @(posedge S_AXI_ACLK or negedge rst_n) begin
        if (!rst_n) begin
            aw_head_q  <= '0;
            aw_tail_q  <= '0;
            aw_count_q <= '0;
        end else begin
            if (aw_accept_fire) begin
                aw_addr_fifo[aw_tail_q] <= S_AXI_AWADDR;
                aw_prot_fifo[aw_tail_q] <= S_AXI_AWPROT;
                aw_tail_q               <= aw_ptr_inc(aw_tail_q);
            end
            if (wr_load_new) begin
                aw_head_q  <= aw_ptr_inc(aw_head_q);
            end
            case ({aw_accept_fire, wr_load_new})
                2'b10: aw_count_q <= aw_count_q + 1'b1;
                2'b01: aw_count_q <= aw_count_q - 1'b1;
                default: aw_count_q <= aw_count_q;
            endcase
        end
    end

    always_ff @(posedge S_AXI_ACLK or negedge rst_n) begin
        if (!rst_n) begin
            w_head_q  <= '0;
            w_tail_q  <= '0;
            w_count_q <= '0;
        end else begin
            if (w_accept_fire) begin
                w_data_fifo[w_tail_q] <= S_AXI_WDATA;
                w_strb_fifo[w_tail_q] <= S_AXI_WSTRB;
                w_tail_q              <= w_ptr_inc(w_tail_q);
            end
            if (wr_load_new) begin
                w_head_q  <= w_ptr_inc(w_head_q);
            end
            case ({w_accept_fire, wr_load_new})
                2'b10: w_count_q <= w_count_q + 1'b1;
                2'b01: w_count_q <= w_count_q - 1'b1;
                default: w_count_q <= w_count_q;
            endcase
        end
    end

    // ---------------------------------------------------------------------
    // Read path
    // ---------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge rst_n) begin
        if (!rst_n) begin
            rd_cur_valid_q            <= 1'b0;
            rd_cur_cacheable_q        <= 1'b0;
            rd_cur_lookup_wait_q      <= 1'b0;
            rd_cur_wait_fill_q        <= 1'b0;
            rd_cur_need_fill_start_q  <= 1'b0;
            rd_cur_wait_uncache_q     <= 1'b0;
            rd_cur_uncache_ar_sent_q  <= 1'b0;
            rd_cur_addr_q             <= '0;
            rd_cur_prot_q             <= 3'b000;
            rd_cur_word_idx_q         <= '0;
            rd_cur_line_base_q        <= '0;
            rd_cur_alloc_way_q        <= '0;
            rd_resp_valid_q           <= 1'b0;
            rd_resp_data_q            <= '0;
            rd_resp_resp_q            <= 2'b00;
            ctrl_fill_start           <= 1'b0;
            ctrl_fill_start_addr      <= '0;
            ctrl_fill_start_way       <= '0;
            fetch_start               <= 1'b0;
            fetch_start_prot_q        <= 3'b000;
        end else begin
            ctrl_fill_start <= 1'b0;
            fetch_start     <= 1'b0;

            if (rd_start_any) begin
                rd_cur_valid_q           <= 1'b1;
                rd_cur_cacheable_q       <= rd_start_cacheable;
                rd_cur_lookup_wait_q     <= rd_start_cacheable;
                rd_cur_wait_fill_q       <= 1'b0;
                rd_cur_need_fill_start_q <= 1'b0;
                rd_cur_wait_uncache_q    <= !rd_start_cacheable;
                rd_cur_uncache_ar_sent_q <= 1'b0;
                rd_cur_addr_q            <= rd_start_addr;
                rd_cur_prot_q            <= rd_start_prot;
                rd_cur_word_idx_q        <= rd_start_word_idx;
                rd_cur_line_base_q       <= rd_start_line_base;
                rd_cur_alloc_way_q       <= '0;
            end

            if (rd_cur_valid_q && rd_cur_wait_uncache_q && !rd_cur_uncache_ar_sent_q && !fetch_busy && M_AXI_ARREADY) begin
                rd_cur_uncache_ar_sent_q <= 1'b1;
            end

            if (rd_cur_valid_q && rd_cur_wait_uncache_q && rd_cur_uncache_ar_sent_q && !fetch_busy && M_AXI_RVALID) begin
                rd_cur_wait_uncache_q    <= 1'b0;
                rd_cur_uncache_ar_sent_q <= 1'b0;
                rd_resp_valid_q          <= 1'b1;
                rd_resp_data_q           <= M_AXI_RDATA;
                rd_resp_resp_q           <= M_AXI_RRESP;
            end

            if (ctrl_resp_valid && rd_cur_lookup_wait_q) begin
                rd_cur_lookup_wait_q <= 1'b0;
                if (ctrl_resp_hit) begin
                    rd_resp_valid_q <= 1'b1;
                    rd_resp_data_q  <= ctrl_resp_rdata;
                    rd_resp_resp_q  <= 2'b00;
                end else if (rd_lookup_fetch_word_match_now) begin
                    rd_resp_valid_q <= 1'b1;
                    rd_resp_data_q  <= fetch_word_data_merged;
                    rd_resp_resp_q  <= fetch_word_resp;
                end else begin
                    rd_cur_wait_fill_q       <= 1'b1;
                    rd_cur_need_fill_start_q <= !ctrl_resp_fill_line_match;
                    rd_cur_alloc_way_q       <= ctrl_resp_alloc_way;
                    if (!ctrl_fill_active && !fetch_busy && !ctrl_resp_fill_line_match) begin
                        ctrl_fill_start      <= 1'b1;
                        ctrl_fill_start_addr <= rd_cur_addr_q;
                        ctrl_fill_start_way  <= ctrl_resp_alloc_way;
                        fetch_start          <= 1'b1;
                        fetch_start_prot_q   <= rd_cur_prot_q;
                        rd_cur_need_fill_start_q <= 1'b0;
                    end
                end
            end

            if (rd_cur_valid_q && rd_cur_wait_fill_q && rd_cur_need_fill_start_q && !ctrl_fill_active && !fetch_busy) begin
                ctrl_fill_start      <= 1'b1;
                ctrl_fill_start_addr <= rd_cur_addr_q;
                ctrl_fill_start_way  <= rd_cur_alloc_way_q;
                fetch_start          <= 1'b1;
                fetch_start_prot_q   <= rd_cur_prot_q;
                rd_cur_need_fill_start_q <= 1'b0;
            end

            if (rd_wait_fetch_word_match) begin
                rd_cur_wait_fill_q <= 1'b0;
                rd_resp_valid_q    <= 1'b1;
                rd_resp_data_q     <= fetch_word_data_merged;
                rd_resp_resp_q     <= fetch_word_resp;
            end

            if (rd_resp_valid_q && S_AXI_RREADY) begin
                rd_resp_valid_q <= 1'b0;
                rd_cur_valid_q  <= 1'b0;
            end
        end
    end

    // ---------------------------------------------------------------------
    // Write path
    // ---------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge rst_n) begin
        if (!rst_n) begin
            wr_cur_valid_q           <= 1'b0;
            wr_cur_cacheable_q       <= 1'b0;
            wr_cur_addr_q            <= '0;
            wr_cur_prot_q            <= 3'b000;
            wr_cur_data_q            <= '0;
            wr_cur_strb_q            <= '0;
            wr_cur_aw_sent_q         <= 1'b0;
            wr_cur_w_sent_q          <= 1'b0;
            wr_cur_bus_done_q        <= 1'b0;
            wr_cur_bresp_q           <= 2'b00;
            wr_cur_lookup_wait_q     <= 1'b0;
            wr_cur_lookup_done_q     <= 1'b0;
            wr_cur_hit_upd_pending_q <= 1'b0;
            wr_cur_hit_way_q         <= '0;
            wr_resp_valid_q          <= 1'b0;
            wr_resp_resp_q           <= 2'b00;

            for (ov_i = 0; ov_i < LINE_WORDS; ov_i = ov_i + 1) begin
                fill_overlay_valid_q[ov_i] <= 1'b0;
                fill_overlay_strb_q[ov_i]  <= '0;
                fill_overlay_data_q[ov_i]  <= '0;
            end
        end else begin
            if (wr_load_new) begin
                wr_cur_valid_q           <= 1'b1;
                wr_cur_cacheable_q       <= addr_cacheable(aw_addr_fifo[aw_head_q]);
                wr_cur_addr_q            <= aw_addr_fifo[aw_head_q];
                wr_cur_prot_q            <= aw_prot_fifo[aw_head_q];
                wr_cur_data_q            <= w_data_fifo[w_head_q];
                wr_cur_strb_q            <= w_strb_fifo[w_head_q];
                wr_cur_aw_sent_q         <= 1'b0;
                wr_cur_w_sent_q          <= 1'b0;
                wr_cur_bus_done_q        <= 1'b0;
                wr_cur_bresp_q           <= 2'b00;
                wr_cur_lookup_wait_q     <= 1'b0;
                wr_cur_lookup_done_q     <= !addr_cacheable(aw_addr_fifo[aw_head_q]);
                wr_cur_hit_upd_pending_q <= 1'b0;
                wr_cur_hit_way_q         <= '0;
            end

            if (wr_cur_valid_q && !wr_cur_aw_sent_q && M_AXI_AWREADY) begin
                wr_cur_aw_sent_q <= 1'b1;
            end
            if (wr_cur_valid_q && !wr_cur_w_sent_q && M_AXI_WREADY) begin
                wr_cur_w_sent_q <= 1'b1;
            end
            if (wr_cur_valid_q && M_AXI_BVALID && M_AXI_BREADY) begin
                wr_cur_bus_done_q <= 1'b1;
                wr_cur_bresp_q    <= M_AXI_BRESP;
            end

            if (wr_start_lookup_pulse) begin
                wr_cur_lookup_wait_q <= 1'b1;
            end else if (ctrl_resp_valid && wr_cur_lookup_wait_q) begin
                wr_cur_lookup_wait_q <= 1'b0;
                if (ctrl_resp_hit) begin
                    wr_cur_hit_upd_pending_q <= 1'b1;
                    wr_cur_hit_way_q         <= ctrl_resp_hit_way;
                end else if (ctrl_resp_fill_line_match) begin
                    fill_overlay_valid_q[wr_cur_word_idx] <= 1'b1;
                    fill_overlay_strb_q[wr_cur_word_idx]  <= fill_overlay_strb_q[wr_cur_word_idx] | wr_cur_strb_q;
                    fill_overlay_data_q[wr_cur_word_idx]  <= merge_by_strb(fill_overlay_data_q[wr_cur_word_idx], wr_cur_data_q, wr_cur_strb_q);
                    wr_cur_lookup_done_q                  <= 1'b1;
                end else begin
                    wr_cur_lookup_done_q <= 1'b1;
                end
            end

            if (wr_cur_hit_upd_pending_q && ctrl_upd_ready) begin
                wr_cur_hit_upd_pending_q <= 1'b0;
                wr_cur_lookup_done_q     <= 1'b1;
            end

            if (ctrl_fill_start) begin
                for (ov_i = 0; ov_i < LINE_WORDS; ov_i = ov_i + 1) begin
                    fill_overlay_valid_q[ov_i] <= 1'b0;
                    fill_overlay_strb_q[ov_i]  <= '0;
                    fill_overlay_data_q[ov_i]  <= '0;
                end
            end else if (fetch_word_valid && ctrl_fill_active && fill_overlay_valid_q[fetch_word_idx]) begin
                fill_overlay_valid_q[fetch_word_idx] <= 1'b0;
                fill_overlay_strb_q[fetch_word_idx]  <= '0;
                fill_overlay_data_q[fetch_word_idx]  <= '0;
            end

            if (!wr_resp_valid_q && wr_cur_valid_q && wr_cur_bus_done_q && wr_cur_lookup_done_q && !wr_cur_hit_upd_pending_q) begin
                wr_resp_valid_q <= 1'b1;
                wr_resp_resp_q  <= wr_cur_bresp_q;
            end

            if (wr_resp_valid_q && S_AXI_BREADY) begin
                wr_resp_valid_q          <= 1'b0;
                wr_cur_valid_q           <= 1'b0;
                wr_cur_cacheable_q       <= 1'b0;
                wr_cur_lookup_wait_q     <= 1'b0;
                wr_cur_lookup_done_q     <= 1'b0;
                wr_cur_hit_upd_pending_q <= 1'b0;
            end
        end
    end

    initial begin
        if ((CACHE_LINE_BYTES % WORD_BYTES) != 0) begin
            $fatal(1, "%m CACHE_LINE_BYTES must be a multiple of WORD_BYTES");
        end
        if (AR_FIFO_DEPTH < 1 || AW_FIFO_DEPTH < 1 || W_FIFO_DEPTH < 1) begin
            $fatal(1, "%m FIFO depths must be >= 1");
        end
    end
endmodule
