// ============================================================================
// 模块名称: plic_priority_arbiter
// 功能描述: PLIC 流水线优先级仲裁器
//           在有效中断源中通过二叉树流水比较选出最高优先级中断号；当所有
//           有效源优先级相同时，退化为固定优先级（选择编号最小的中断源）。
// ============================================================================
module plic_priority_arbiter #(
    parameter int PLIC_NUM_SOURCES = 32   // 支持的外部中断源数量
) (
    input  logic                                clk,
    input  logic                                rst_n,
    input  logic [7:0]                          pri_in             [PLIC_NUM_SOURCES-1:0],
    input  logic [PLIC_NUM_SOURCES-1:0]         valid_in,
    output logic [$clog2(PLIC_NUM_SOURCES)-1:0] find_max_id_out,
    output logic                                find_max_valid_out
);

    localparam int NUM_SOURCES      = PLIC_NUM_SOURCES;
    localparam int MAX_SOURCES_POW2 = 1 << $clog2(NUM_SOURCES);
    localparam int NUM_STAGES       = $clog2(MAX_SOURCES_POW2);
    localparam int ID_WIDTH         = $clog2(MAX_SOURCES_POW2);

    // 优先级比较树每级寄存器
    logic [         7:0] pri_regs [NUM_STAGES:0][MAX_SOURCES_POW2-1:0];
    logic [ID_WIDTH-1:0] id_regs  [NUM_STAGES:0][MAX_SOURCES_POW2-1:0];

    // 有效标志流水寄存器
    logic [NUM_STAGES:0] valid_regs;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) valid_regs[0] <= 1'b0;
        else        valid_regs[0] <= |valid_in;
    end

    genvar vstage;
    generate
        for (vstage = 0; vstage < NUM_STAGES; vstage = vstage + 1) begin : valid_regsline
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) valid_regs[vstage+1] <= 1'b0;
                else        valid_regs[vstage+1] <= valid_regs[vstage];
            end
        end
    endgenerate

    // 第 0 级输入装填与 2 的幂次补齐
    genvar i;
    generate
        for (i = 0; i < NUM_SOURCES; i = i + 1) begin : stage0_initial
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pri_regs[0][i] <= 8'd0;
                    id_regs[0][i]  <= '0;
                end else begin
                    pri_regs[0][i] <= valid_in[i] ? pri_in[i] : 8'd0;
                    id_regs[0][i]  <= ID_WIDTH'(i);
                end
            end
        end
        for (i = NUM_SOURCES; i < MAX_SOURCES_POW2; i = i + 1) begin : stage0_pad
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pri_regs[0][i] <= 8'd0;
                    id_regs[0][i]  <= '0;
                end else begin
                    pri_regs[0][i] <= 8'd0;
                    id_regs[0][i]  <= ID_WIDTH'(i);
                end
            end
        end
    endgenerate

    // 优先级二叉树两两比较流水线
    genvar stage;
    generate
        for (stage = 0; stage < NUM_STAGES; stage = stage + 1) begin : arbiter_pipeline
            localparam int NUM_ELEMENTS_PREV = MAX_SOURCES_POW2 >> stage;
            localparam int NUM_PAIRS_CURR    = NUM_ELEMENTS_PREV >> 1;

            genvar j;
            for (j = 0; j < NUM_PAIRS_CURR; j = j + 1) begin : compare_pair
                logic [         7:0] pri_l;
                logic [         7:0] pri_r;
                logic [ID_WIDTH-1:0] id_l;
                logic [ID_WIDTH-1:0] id_r;
                logic [         7:0] next_pri;
                logic [ID_WIDTH-1:0] next_id;

                assign pri_l    = pri_regs[stage][2*j];
                assign pri_r    = pri_regs[stage][2*j+1];
                assign id_l     = id_regs[stage][2*j];
                assign id_r     = id_regs[stage][2*j+1];
                assign next_pri = (pri_r > pri_l) ? pri_r : pri_l;
                assign next_id  = (pri_r > pri_l) ? id_r  : id_l;

                if (stage == NUM_STAGES - 1) begin : gen_terminal_pair
                    always_ff @(posedge clk or negedge rst_n) begin
                        if (!rst_n) id_regs[stage+1][j] <= '0;
                        else        id_regs[stage+1][j] <= next_id;
                    end
                end else begin : gen_intermediate_pair
                    always_ff @(posedge clk or negedge rst_n) begin
                        if (!rst_n) begin
                            pri_regs[stage+1][j] <= 8'd0;
                            id_regs[stage+1][j]  <= '0;
                        end else begin
                            pri_regs[stage+1][j] <= next_pri;
                            id_regs[stage+1][j]  <= next_id;
                        end
                    end
                end
            end
        end
    endgenerate

    // 固定编号最小优先流水线（用于所有源优先级相同场景的确定性仲裁）
    logic [ID_WIDTH-1:0] fixed_id_regs [NUM_STAGES:0][MAX_SOURCES_POW2-1:0];

    generate
        for (i = 0; i < NUM_SOURCES; i = i + 1) begin : fixed_stage0_initial
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) fixed_id_regs[0][i] <= {ID_WIDTH{1'b1}};
                else        fixed_id_regs[0][i] <= valid_in[i] ? ID_WIDTH'(i) : {ID_WIDTH{1'b1}};
            end
        end
        for (i = NUM_SOURCES; i < MAX_SOURCES_POW2; i = i + 1) begin : fixed_stage0_pad
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) fixed_id_regs[0][i] <= {ID_WIDTH{1'b1}};
                else        fixed_id_regs[0][i] <= {ID_WIDTH{1'b1}};
            end
        end
    endgenerate

    generate
        for (stage = 0; stage < NUM_STAGES; stage = stage + 1) begin : fixed_pipeline
            localparam int NUM_ELEMENTS_PREV = MAX_SOURCES_POW2 >> stage;
            localparam int NUM_PAIRS_CURR    = NUM_ELEMENTS_PREV >> 1;

            genvar j;
            for (j = 0; j < NUM_PAIRS_CURR; j = j + 1) begin : fixed_compare_pair
                logic [ID_WIDTH-1:0] id_l;
                logic [ID_WIDTH-1:0] id_r;
                logic [ID_WIDTH-1:0] next_id;

                assign id_l    = fixed_id_regs[stage][2*j];
                assign id_r    = fixed_id_regs[stage][2*j+1];
                assign next_id = (id_l < id_r) ? id_l : id_r;

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) fixed_id_regs[stage+1][j] <= {ID_WIDTH{1'b1}};
                    else        fixed_id_regs[stage+1][j] <= next_id;
                end
            end
        end
    endgenerate

    // 全等优先级检测与流水对齐
    logic all_pri_equal;
    always_comb begin
        all_pri_equal = 1'b1;
        for (int k = 1; k < NUM_SOURCES; k = k + 1) begin
            if (pri_regs[0][k] != pri_regs[0][0]) begin
                all_pri_equal = 1'b0;
            end
        end
    end

    logic [NUM_STAGES:0] all_pri_equal_regs;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) all_pri_equal_regs[0] <= 1'b0;
        else        all_pri_equal_regs[0] <= all_pri_equal;
    end

    genvar estage;
    generate
        for (estage = 0; estage < NUM_STAGES; estage = estage + 1) begin : all_pri_equal_pipeline
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) all_pri_equal_regs[estage+1] <= 1'b0;
                else        all_pri_equal_regs[estage+1] <= all_pri_equal_regs[estage];
            end
        end
    endgenerate

    assign find_max_id_out    = all_pri_equal_regs[NUM_STAGES] ? fixed_id_regs[NUM_STAGES][0] : id_regs[NUM_STAGES][0];
    assign find_max_valid_out = valid_regs[NUM_STAGES];

endmodule
