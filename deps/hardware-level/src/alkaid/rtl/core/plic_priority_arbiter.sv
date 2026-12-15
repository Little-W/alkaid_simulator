`default_nettype none

// PLIC 优先级仲裁器：在有效中断源中选择优先级最高者，优先级相同时取编号较小者。
module plic_priority_arbiter #(
    parameter int PLIC_NUM_SOURCES = 32
) (
    input  wire                                clk,
    input  wire                                rst_n,
    input  wire [                         7:0] pri_in             [PLIC_NUM_SOURCES-1:0], // 各中断源 8 位优先级
    input  wire [        PLIC_NUM_SOURCES-1:0] valid_in,                                 // 各中断源有效掩码
    output wire [$clog2(PLIC_NUM_SOURCES)-1:0] find_max_id_out,                          // 选中中断源编号
    output wire                                find_max_valid_out                        // 选中中断源有效标志
);

    // -------------------------------------------------------------------------
    // 内部参数
    // -------------------------------------------------------------------------
    localparam integer NUM_SOURCES      = PLIC_NUM_SOURCES;
    localparam integer MAX_SOURCES_POW2 = 1 << $clog2(NUM_SOURCES);
    localparam integer NUM_STAGES       = $clog2(MAX_SOURCES_POW2);
    localparam integer MID_STAGE        = NUM_STAGES / 2;
    localparam integer ID_WIDTH         = $clog2(MAX_SOURCES_POW2);

    // -------------------------------------------------------------------------
    // 内部信号声明
    // -------------------------------------------------------------------------
    // 单棵统一二叉树：将 {valid, priority} 拼接比较（>=），有效源恒胜无效源，
    // 同优先级时左侧（编号较小）恒胜。在树中点 MID_STAGE 插入单拍流水（打拍信号）
    // 以将每级组合深度控制在 <= 7 LUT6，同时远低于原双树 4 级流水面积。
    logic                tree_v   [0:NUM_STAGES][0:MAX_SOURCES_POW2-1];
    logic [         7:0] tree_pri [0:NUM_STAGES][0:MAX_SOURCES_POW2-1];
    logic [ID_WIDTH-1:0] tree_id  [0:NUM_STAGES][0:MAX_SOURCES_POW2-1];

    // 末级输出寄存（打拍信号），隔离仲裁树输出至下游 PLIC 查表路径
    logic [ID_WIDTH-1:0] find_max_id_q;
    logic                find_max_valid_q;

    // -------------------------------------------------------------------------
    // 叶节点映射与补零填充
    // -------------------------------------------------------------------------
    genvar i;
    generate
        for (i = 0; i < NUM_SOURCES; i = i + 1) begin : gen_leaf_valid
            assign tree_v  [0][i] = valid_in[i];
            assign tree_pri[0][i] = valid_in[i] ? pri_in[i] : 8'd0;
            assign tree_id [0][i] = i[ID_WIDTH-1:0];
        end
        for (i = NUM_SOURCES; i < MAX_SOURCES_POW2; i = i + 1) begin : gen_leaf_pad
            assign tree_v  [0][i] = 1'b0;
            assign tree_pri[0][i] = 8'd0;
            assign tree_id [0][i] = {ID_WIDTH{1'b0}};
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 二叉比较树与中点流水打拍（150 MHz 时序拆分）
    // -------------------------------------------------------------------------
    genvar stage, j;
    generate
        for (stage = 0; stage < NUM_STAGES; stage = stage + 1) begin : gen_tree_stage
            localparam integer NUM_PAIRS = (MAX_SOURCES_POW2 >> stage) >> 1;
            for (j = 0; j < NUM_PAIRS; j = j + 1) begin : gen_cmp
                logic                pick_l;
                logic                nxt_v;
                logic [         7:0] nxt_pri;
                logic [ID_WIDTH-1:0] nxt_id;

                assign pick_l  = ({tree_v[stage][2*j], tree_pri[stage][2*j]} >=
                                  {tree_v[stage][2*j+1], tree_pri[stage][2*j+1]});
                assign nxt_v   = tree_v[stage][2*j] | tree_v[stage][2*j+1];
                assign nxt_pri = pick_l ? tree_pri[stage][2*j] : tree_pri[stage][2*j+1];
                assign nxt_id  = pick_l ? tree_id [stage][2*j] : tree_id [stage][2*j+1];

                if (stage == (MID_STAGE - 1)) begin : gen_mid_pipe
                    // 中点流水寄存器（打拍信号），将比较树拆为两段平衡组合级以满足 150 MHz 时序
                    always_ff @(posedge clk or negedge rst_n) begin
                        if (!rst_n) begin
                            tree_v  [stage+1][j] <= 1'b0;
                            tree_pri[stage+1][j] <= 8'd0;
                            tree_id [stage+1][j] <= {ID_WIDTH{1'b0}};
                        end else begin
                            tree_v  [stage+1][j] <= nxt_v;
                            tree_pri[stage+1][j] <= nxt_pri;
                            tree_id [stage+1][j] <= nxt_id;
                        end
                    end
                end else begin : gen_comb_stage
                    assign tree_v  [stage+1][j] = nxt_v;
                    assign tree_pri[stage+1][j] = nxt_pri;
                    assign tree_id [stage+1][j] = nxt_id;
                end
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 时序逻辑：末级输出寄存（打拍信号）
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            find_max_id_q    <= {ID_WIDTH{1'b0}};
            find_max_valid_q <= 1'b0;
        end else begin
            find_max_id_q    <= tree_id[NUM_STAGES][0];
            find_max_valid_q <= tree_v[NUM_STAGES][0];
        end
    end

    // -------------------------------------------------------------------------
    // 输出连续赋值
    // -------------------------------------------------------------------------
    assign find_max_id_out    = find_max_id_q;
    assign find_max_valid_out = find_max_valid_q;

endmodule

`default_nettype wire
