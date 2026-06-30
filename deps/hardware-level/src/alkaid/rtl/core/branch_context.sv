`include "defines.svh"

// Branch final-context learner adapted to Alkaid's ROB indexing.
// Execute writes the resolved branch/jump context by ROB id.  Commit enqueues
// branch ROB ids in program order, and this block drains one predictor learn
// per cycle.  Fetch-history repair remains on the immediate EXU redirect path.
module branch_context #(
    parameter int unsigned ROB_DEPTH = `OOO_ROB_DEPTH,
    parameter int unsigned ROB_IDX_WIDTH = $clog2(ROB_DEPTH),
    parameter int unsigned LEARN_QUEUE_DEPTH = 16,
    parameter int unsigned LEARN_QUEUE_IDX_WIDTH = $clog2(LEARN_QUEUE_DEPTH),
    parameter int unsigned LEARN_QUEUE_COUNT_WIDTH =
        $clog2(LEARN_QUEUE_DEPTH + 1)
) (
    input wire clk,
    input wire rst_n,

    input wire                        final_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]    final_rob_id_i,
    input wire [`INST_ADDR_WIDTH-1:0] final_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] final_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] final_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] final_counter_i,
    input wire [`BP_KIND_WIDTH-1:0]   final_kind_i,
    input wire                        final_taken_i,
    input wire                        final_redirect_i,
    input wire                        final_static_taken_i,
    input wire                        final_backward_i,

    input wire                        commit0_branch_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]    commit0_rob_id_i,
    input wire                        commit1_branch_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]    commit1_rob_id_i,

    output wire                        learn_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] learn_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] learn_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] learn_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] learn_counter_o,
    output wire [`BP_KIND_WIDTH-1:0]   learn_kind_o,
    output wire                        learn_taken_o,
    output wire                        learn_redirect_o,
    output wire                        learn_static_taken_o,
    output wire                        learn_backward_o
);
    localparam [LEARN_QUEUE_COUNT_WIDTH:0] LEARN_QUEUE_DEPTH_EXT =
        (LEARN_QUEUE_COUNT_WIDTH + 1)'(LEARN_QUEUE_DEPTH);

    logic ctx_valid_q [0:ROB_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] ctx_pc_q [0:ROB_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] ctx_target_q [0:ROB_DEPTH-1];
    logic [`ALKAID_BPU_GHR_BITS-1:0] ctx_history_q [0:ROB_DEPTH-1];
    logic [`ALKAID_BPU_CTR_BITS-1:0] ctx_counter_q [0:ROB_DEPTH-1];
    logic [`BP_KIND_WIDTH-1:0] ctx_kind_q [0:ROB_DEPTH-1];
    logic ctx_taken_q [0:ROB_DEPTH-1];
    logic ctx_redirect_q [0:ROB_DEPTH-1];
    logic ctx_static_taken_q [0:ROB_DEPTH-1];
    logic ctx_backward_q [0:ROB_DEPTH-1];

    logic [ROB_IDX_WIDTH-1:0] learn_queue_q [0:LEARN_QUEUE_DEPTH-1];
    logic [LEARN_QUEUE_IDX_WIDTH-1:0] learn_head_q;
    logic [LEARN_QUEUE_IDX_WIDTH-1:0] learn_tail_q;
    logic [LEARN_QUEUE_COUNT_WIDTH-1:0] learn_count_q;

    function automatic [LEARN_QUEUE_IDX_WIDTH-1:0] queue_inc;
        input [LEARN_QUEUE_IDX_WIDTH-1:0] idx;
        begin
            queue_inc =
                (idx == LEARN_QUEUE_IDX_WIDTH'(LEARN_QUEUE_DEPTH - 1)) ?
                {LEARN_QUEUE_IDX_WIDTH{1'b0}} :
                (idx + LEARN_QUEUE_IDX_WIDTH'(1));
        end
    endfunction

    wire queue_pop = learn_count_q != {LEARN_QUEUE_COUNT_WIDTH{1'b0}};
    wire [ROB_IDX_WIDTH-1:0] learn_rob_id = learn_queue_q[learn_head_q];
    wire [LEARN_QUEUE_IDX_WIDTH-1:0] learn_tail_plus1 =
        queue_inc(learn_tail_q);
    wire [LEARN_QUEUE_COUNT_WIDTH:0] queue_space =
        LEARN_QUEUE_DEPTH_EXT -
        {1'b0, learn_count_q} +
        {{LEARN_QUEUE_COUNT_WIDTH{1'b0}}, queue_pop};
    wire enqueue0 =
        commit0_branch_valid_i &&
        (queue_space != {(LEARN_QUEUE_COUNT_WIDTH + 1){1'b0}});
    wire enqueue1 =
        commit1_branch_valid_i &&
        (queue_space >
         (LEARN_QUEUE_COUNT_WIDTH + 1)'({{LEARN_QUEUE_COUNT_WIDTH{1'b0}},
                                          enqueue0}));
    wire [1:0] enqueue_count = {1'b0, enqueue0} + {1'b0, enqueue1};

    integer reset_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            learn_head_q <= {LEARN_QUEUE_IDX_WIDTH{1'b0}};
            learn_tail_q <= {LEARN_QUEUE_IDX_WIDTH{1'b0}};
            learn_count_q <= {LEARN_QUEUE_COUNT_WIDTH{1'b0}};
            for (reset_i = 0; reset_i < ROB_DEPTH; reset_i = reset_i + 1) begin
                ctx_valid_q[reset_i] <= 1'b0;
                ctx_pc_q[reset_i] <= {`INST_ADDR_WIDTH{1'b0}};
                ctx_target_q[reset_i] <= {`INST_ADDR_WIDTH{1'b0}};
                ctx_history_q[reset_i] <= {`ALKAID_BPU_GHR_BITS{1'b0}};
                ctx_counter_q[reset_i] <= {`ALKAID_BPU_CTR_BITS{1'b0}};
                ctx_kind_q[reset_i] <= `BPKIND_INVALID;
                ctx_taken_q[reset_i] <= 1'b0;
                ctx_redirect_q[reset_i] <= 1'b0;
                ctx_static_taken_q[reset_i] <= 1'b0;
                ctx_backward_q[reset_i] <= 1'b0;
            end
        end else begin
            if (final_valid_i) begin
                ctx_valid_q[final_rob_id_i] <= 1'b1;
                ctx_pc_q[final_rob_id_i] <= final_pc_i;
                ctx_target_q[final_rob_id_i] <= final_target_i;
                ctx_history_q[final_rob_id_i] <= final_history_i;
                ctx_counter_q[final_rob_id_i] <= final_counter_i;
                ctx_kind_q[final_rob_id_i] <= final_kind_i;
                ctx_taken_q[final_rob_id_i] <= final_taken_i;
                ctx_redirect_q[final_rob_id_i] <= final_redirect_i;
                ctx_static_taken_q[final_rob_id_i] <= final_static_taken_i;
                ctx_backward_q[final_rob_id_i] <= final_backward_i;
            end

            if (queue_pop && ctx_valid_q[learn_rob_id]) begin
                ctx_valid_q[learn_rob_id] <= 1'b0;
            end

            if (enqueue0) begin
                learn_queue_q[learn_tail_q] <= commit0_rob_id_i;
            end
            if (enqueue1) begin
                learn_queue_q[enqueue0 ? learn_tail_plus1 : learn_tail_q] <=
                    commit1_rob_id_i;
            end

            if (queue_pop) begin
                learn_head_q <= queue_inc(learn_head_q);
            end
            if (enqueue0 || enqueue1) begin
                learn_tail_q <=
                    (enqueue_count == 2'd2) ? queue_inc(learn_tail_plus1) :
                    (enqueue_count == 2'd1) ? learn_tail_plus1 :
                    learn_tail_q;
            end

            learn_count_q <= learn_count_q +
                             LEARN_QUEUE_COUNT_WIDTH'(enqueue_count) -
                             LEARN_QUEUE_COUNT_WIDTH'(queue_pop);
        end
    end

    assign learn_valid_o = queue_pop && ctx_valid_q[learn_rob_id];
    assign learn_pc_o = ctx_pc_q[learn_rob_id];
    assign learn_target_o = ctx_target_q[learn_rob_id];
    assign learn_history_o = ctx_history_q[learn_rob_id];
    assign learn_counter_o = ctx_counter_q[learn_rob_id];
    assign learn_kind_o = ctx_kind_q[learn_rob_id];
    assign learn_taken_o = ctx_taken_q[learn_rob_id];
    assign learn_redirect_o = ctx_redirect_q[learn_rob_id];
    assign learn_static_taken_o = ctx_static_taken_q[learn_rob_id];
    assign learn_backward_o = ctx_backward_q[learn_rob_id];
endmodule
