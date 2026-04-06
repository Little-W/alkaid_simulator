module axi_lite_wb_cache_ctrl #(
    parameter integer C_AXI_ADDR_WIDTH = 32,
    parameter integer C_AXI_DATA_WIDTH = 32,
    parameter integer CACHE_WAYS       = 4,
    parameter integer CACHE_BYTES      = 4096,
    parameter integer CACHE_LINE_BYTES = 32
) (
    input  wire                             clk,
    input  wire                             rst_n,

    input  wire                             lookup_valid_i,
    input  wire                             lookup_is_write_i,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      lookup_addr_i,
    output logic                            resp_valid_o,
    output logic                            resp_hit_o,
    output logic [C_AXI_DATA_WIDTH-1:0]     resp_rdata_o,
    output logic [((CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS))-1:0] resp_hit_way_o,
    output logic [((CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS))-1:0] resp_alloc_way_o,
    output logic                            resp_fill_line_match_o,
    output logic                            resp_fill_word_ready_o,

    input  wire                             fill_start_i,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      fill_start_addr_i,
    input  wire [((CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS))-1:0] fill_start_way_i,
    input  wire                             fill_word_valid_i,
    input  wire                             fill_word_ok_i,
    input  wire [((CACHE_LINE_BYTES/(C_AXI_DATA_WIDTH/8)) <= 1 ? 1 : $clog2(CACHE_LINE_BYTES/(C_AXI_DATA_WIDTH/8)))-1:0] fill_word_idx_i,
    input  wire [C_AXI_DATA_WIDTH-1:0]      fill_word_data_i,
    input  wire                             fill_done_i,

    input  wire                             upd_valid_i,
    output wire                             upd_ready_o,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      upd_addr_i,
    input  wire [((CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS))-1:0] upd_way_i,
    input  wire [C_AXI_DATA_WIDTH-1:0]      upd_data_i,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0]  upd_strb_i,

    output logic                            fill_active_o,
    output logic [C_AXI_ADDR_WIDTH-1:0]     fill_line_base_o,
    output logic [((CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS))-1:0] fill_way_o
);
    localparam integer WORD_BYTES = (C_AXI_DATA_WIDTH/8);
    localparam integer LINE_WORDS = (CACHE_LINE_BYTES/WORD_BYTES);
    localparam integer TOTAL_LINES = (CACHE_LINE_BYTES == 0) ? 0 : (CACHE_BYTES / CACHE_LINE_BYTES);
    localparam integer SETS       = (CACHE_WAYS == 0) ? 0 : (TOTAL_LINES / CACHE_WAYS);
    localparam integer WORD_IDX_W = (LINE_WORDS <= 1) ? 1 : $clog2(LINE_WORDS);
    localparam integer WORD_OFF_W = (WORD_BYTES <= 1) ? 1 : $clog2(WORD_BYTES);
    localparam integer LINE_OFF_W = (CACHE_LINE_BYTES <= 1) ? 1 : $clog2(CACHE_LINE_BYTES);
    localparam integer SET_IDX_W  = (SETS <= 1) ? 1 : $clog2(SETS);
    localparam integer WAY_IDX_W  = (CACHE_WAYS <= 1) ? 1 : $clog2(CACHE_WAYS);
    localparam integer TAG_W      = C_AXI_ADDR_WIDTH - SET_IDX_W - LINE_OFF_W;
    localparam integer RAM_ADDR_W = SET_IDX_W + WORD_IDX_W + WORD_OFF_W;
    localparam integer LRU_W      = CACHE_WAYS * CACHE_WAYS;

    typedef logic [TAG_W-1:0]                  tag_t;
    typedef logic [SET_IDX_W-1:0]             set_idx_t;
    typedef logic [WORD_IDX_W-1:0]            word_idx_t;
    typedef logic [WAY_IDX_W-1:0]             way_idx_t;
    typedef logic [LRU_W-1:0]                 lru_t;

    tag_t                                     tag_mem   [0:SETS-1][0:CACHE_WAYS-1];
    logic [LINE_WORDS-1:0]                    vmask_mem [0:SETS-1][0:CACHE_WAYS-1];
    lru_t                                     lru_mem   [0:SETS-1];

    logic [RAM_ADDR_W-1:0]                    ram_raddr;
    logic [C_AXI_DATA_WIDTH-1:0]              ram_rdata [0:CACHE_WAYS-1];

    logic                                     data_we;
    logic [(C_AXI_DATA_WIDTH/8)-1:0]          data_wmask;
    logic [RAM_ADDR_W-1:0]                    data_waddr;
    logic [C_AXI_DATA_WIDTH-1:0]              data_wdata;
    way_idx_t                                 data_wway;

    set_idx_t                                 lookup_set;
    tag_t                                     lookup_tag;
    word_idx_t                                lookup_word;
    logic [CACHE_WAYS-1:0]                    way_line_match_vec;
    logic [CACHE_WAYS-1:0]                    way_hit_vec;
    logic [CACHE_WAYS-1:0]                    way_any_valid_vec;
    logic                                     hit_comb;
    logic [C_AXI_DATA_WIDTH-1:0]              hit_data_comb;
    way_idx_t                                 hit_way_comb;
    way_idx_t                                 alloc_way_comb;

    set_idx_t                                 fill_set_q;
    tag_t                                     fill_tag_q;
    way_idx_t                                 fill_way_q;

    wire                                      upd_fire;

    function automatic logic is_pow2(input integer value);
        begin
            if (value <= 0) begin
                is_pow2 = 1'b0;
            end else begin
                is_pow2 = ((value & (value - 1)) == 0);
            end
        end
    endfunction

    function automatic set_idx_t get_set(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        begin
            if (SETS <= 1) begin
                get_set = '0;
            end else begin
                get_set = addr[LINE_OFF_W + SET_IDX_W - 1 -: SET_IDX_W];
            end
        end
    endfunction

    function automatic tag_t get_tag(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        get_tag = addr[C_AXI_ADDR_WIDTH-1 -: TAG_W];
    endfunction

    function automatic word_idx_t get_word(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        begin
            if (LINE_WORDS <= 1) begin
                get_word = '0;
            end else begin
                get_word = addr[LINE_OFF_W-1 -: WORD_IDX_W];
            end
        end
    endfunction

    function automatic [RAM_ADDR_W-1:0] pack_ram_addr(
        input set_idx_t  set_idx,
        input word_idx_t word_idx
    );
        pack_ram_addr = {set_idx, word_idx, {WORD_OFF_W{1'b0}}};
    endfunction

    function automatic lru_t lru_touch(
        input lru_t     cur,
        input way_idx_t touched_way
    );
        lru_t nxt;
        integer i;
        integer j;
        begin
            nxt = cur;
            for (i = 0; i < CACHE_WAYS; i = i + 1) begin
                for (j = 0; j < CACHE_WAYS; j = j + 1) begin
                    if (i == j) begin
                        nxt[i*CACHE_WAYS + j] = 1'b0;
                    end else if (i == touched_way) begin
                        nxt[i*CACHE_WAYS + j] = 1'b0;
                    end else if (j == touched_way) begin
                        nxt[i*CACHE_WAYS + j] = 1'b1;
                    end
                end
            end
            lru_touch = nxt;
        end
    endfunction

    function automatic way_idx_t pick_victim(
        input lru_t                  cur,
        input logic [CACHE_WAYS-1:0] any_valid
    );
        integer i;
        integer j;
        logic found;
        logic is_lru;
        begin
            pick_victim = '0;
            found = 1'b0;
            is_lru = 1'b0;
            for (i = 0; i < CACHE_WAYS; i = i + 1) begin
                if (!any_valid[i] && !found) begin
                    pick_victim = way_idx_t'(i);
                    found = 1'b1;
                end
            end
            if (!found) begin
                for (i = 0; i < CACHE_WAYS; i = i + 1) begin
                    is_lru = 1'b1;
                    for (j = 0; j < CACHE_WAYS; j = j + 1) begin
                        if (i != j) begin
                            is_lru = is_lru & cur[i*CACHE_WAYS + j];
                        end
                    end
                    if (is_lru && !found) begin
                        pick_victim = way_idx_t'(i);
                        found = 1'b1;
                    end
                end
            end
        end
    endfunction

    genvar w;
    generate
        for (w = 0; w < CACHE_WAYS; w = w + 1) begin : g_way_ram
            gnrl_ram_pseudo_dual_async #(
                .ADDR_WIDTH (RAM_ADDR_W),
                .DATA_WIDTH (C_AXI_DATA_WIDTH),
                .INIT_MEM   (0),
                .INIT_FILE  ("")
            ) u_data_ram (
                .clk       (clk),
                .rst_n     (rst_n),
                .we_i      (data_we && (data_wway == way_idx_t'(w))),
                .we_mask_i (data_wmask),
                .waddr_i   (data_waddr),
                .data_i    (data_wdata),
                .raddr_i   (ram_raddr),
                .data_o    (ram_rdata[w])
            );
        end
    endgenerate

    assign lookup_set  = get_set(lookup_addr_i);
    assign lookup_tag  = get_tag(lookup_addr_i);
    assign lookup_word = get_word(lookup_addr_i);
    assign ram_raddr   = pack_ram_addr(lookup_set, lookup_word);

    integer wi;
    always_comb begin
        for (wi = 0; wi < CACHE_WAYS; wi = wi + 1) begin
            way_line_match_vec[wi] = (|vmask_mem[lookup_set][wi]) && (tag_mem[lookup_set][wi] == lookup_tag);
            way_hit_vec[wi]        = vmask_mem[lookup_set][wi][lookup_word] && (tag_mem[lookup_set][wi] == lookup_tag);
            way_any_valid_vec[wi]  = |vmask_mem[lookup_set][wi];
        end
    end

    integer hk;
    always_comb begin
        hit_comb      = 1'b0;
        hit_data_comb = '0;
        hit_way_comb  = '0;
        for (hk = 0; hk < CACHE_WAYS; hk = hk + 1) begin
            if (way_hit_vec[hk]) begin
                hit_comb      = 1'b1;
                hit_way_comb  = way_idx_t'(hk);
                hit_data_comb = ram_rdata[hk];
            end
        end
    end

    always_comb begin
        alloc_way_comb = pick_victim(lru_mem[lookup_set], way_any_valid_vec);
    end

    assign upd_ready_o = !(fill_word_valid_i && fill_word_ok_i && fill_active_o);
    assign upd_fire    = upd_valid_i && upd_ready_o;

    always_comb begin
        data_we    = 1'b0;
        data_wmask = '0;
        data_waddr = '0;
        data_wdata = '0;
        data_wway  = '0;

        if (fill_word_valid_i && fill_word_ok_i && fill_active_o) begin
            data_we    = 1'b1;
            data_wmask = {(C_AXI_DATA_WIDTH/8){1'b1}};
            data_waddr = pack_ram_addr(fill_set_q, fill_word_idx_i);
            data_wdata = fill_word_data_i;
            data_wway  = fill_way_q;
        end else if (upd_fire) begin
            data_we    = 1'b1;
            data_wmask = upd_strb_i;
            data_waddr = pack_ram_addr(get_set(upd_addr_i), get_word(upd_addr_i));
            data_wdata = upd_data_i;
            data_wway  = upd_way_i;
        end
    end

    integer s;
    integer v;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            resp_valid_o            <= 1'b0;
            resp_hit_o              <= 1'b0;
            resp_rdata_o            <= '0;
            resp_hit_way_o          <= '0;
            resp_alloc_way_o        <= '0;
            resp_fill_line_match_o  <= 1'b0;
            resp_fill_word_ready_o  <= 1'b0;
            fill_active_o           <= 1'b0;
            fill_line_base_o        <= '0;
            fill_way_o              <= '0;
            fill_set_q              <= '0;
            fill_tag_q              <= '0;
            fill_way_q              <= '0;
            for (s = 0; s < SETS; s = s + 1) begin
                lru_mem[s] <= '0;
                for (v = 0; v < CACHE_WAYS; v = v + 1) begin
                    tag_mem[s][v]   <= '0;
                    vmask_mem[s][v] <= '0;
                end
            end
        end else begin
            resp_valid_o <= lookup_valid_i;
            if (lookup_valid_i) begin
                resp_hit_o             <= hit_comb;
                resp_rdata_o           <= hit_data_comb;
                resp_hit_way_o         <= hit_way_comb;
                resp_alloc_way_o       <= alloc_way_comb;
                resp_fill_line_match_o <= fill_active_o && (fill_set_q == lookup_set) && (fill_tag_q == lookup_tag);
                resp_fill_word_ready_o <= fill_active_o && (fill_set_q == lookup_set) && (fill_tag_q == lookup_tag) && vmask_mem[lookup_set][fill_way_q][lookup_word];
                if (hit_comb) begin
                    lru_mem[lookup_set] <= lru_touch(lru_mem[lookup_set], hit_way_comb);
                end
            end else begin
                resp_hit_o             <= 1'b0;
                resp_rdata_o           <= '0;
                resp_hit_way_o         <= '0;
                resp_alloc_way_o       <= '0;
                resp_fill_line_match_o <= 1'b0;
                resp_fill_word_ready_o <= 1'b0;
            end

            if (fill_start_i) begin
                fill_active_o    <= 1'b1;
                fill_set_q       <= get_set(fill_start_addr_i);
                fill_tag_q       <= get_tag(fill_start_addr_i);
                fill_way_q       <= fill_start_way_i;
                fill_way_o       <= fill_start_way_i;
                fill_line_base_o <= {fill_start_addr_i[C_AXI_ADDR_WIDTH-1:LINE_OFF_W], {LINE_OFF_W{1'b0}}};
                tag_mem[get_set(fill_start_addr_i)][fill_start_way_i]   <= get_tag(fill_start_addr_i);
                vmask_mem[get_set(fill_start_addr_i)][fill_start_way_i] <= '0;
                lru_mem[get_set(fill_start_addr_i)]                     <= lru_touch(lru_mem[get_set(fill_start_addr_i)], fill_start_way_i);
            end

            if (fill_word_valid_i && fill_word_ok_i && fill_active_o) begin
                vmask_mem[fill_set_q][fill_way_q][fill_word_idx_i] <= 1'b1;
            end

            if (upd_fire) begin
                vmask_mem[get_set(upd_addr_i)][upd_way_i][get_word(upd_addr_i)] <= 1'b1;
                lru_mem[get_set(upd_addr_i)] <= lru_touch(lru_mem[get_set(upd_addr_i)], upd_way_i);
            end

            if (fill_done_i) begin
                fill_active_o <= 1'b0;
            end
        end
    end

    initial begin
        if (CACHE_WAYS < 1) begin
            $fatal(1, "%m CACHE_WAYS must be >= 1");
        end
        if (CACHE_BYTES < CACHE_LINE_BYTES) begin
            $fatal(1, "%m CACHE_BYTES must be >= CACHE_LINE_BYTES");
        end
        if ((CACHE_BYTES % CACHE_LINE_BYTES) != 0) begin
            $fatal(1, "%m CACHE_BYTES must be a multiple of CACHE_LINE_BYTES");
        end
        if ((TOTAL_LINES % CACHE_WAYS) != 0) begin
            $fatal(1, "%m total lines must be divisible by CACHE_WAYS");
        end
        if (!is_pow2(SETS)) begin
            $fatal(1, "%m SETS must be a power of 2; current SETS=%0d", SETS);
        end
        if ((CACHE_LINE_BYTES % WORD_BYTES) != 0) begin
            $fatal(1, "%m CACHE_LINE_BYTES must be a multiple of WORD_BYTES");
        end
    end
endmodule
