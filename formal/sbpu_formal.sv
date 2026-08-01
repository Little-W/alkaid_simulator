`default_nettype none

`include "defines.svh"

module sbpu_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] inst_i;
    (* anyseq *) reg inst_valid_i;
    (* anyseq *) reg inst_len_2_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] pc_i;
    (* anyseq *) reg any_stall_i;
    (* anyseq *) reg bp_update_valid_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] bp_update_pc_i;
    (* anyseq *) reg bp_update_taken_i;
    (* anyseq *) reg bp_update_static_taken_i;
    (* anyseq *) reg bp_update_backward_i;
    (* anyseq *) reg jalr_update_valid_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] jalr_update_target_i;

    wire branch_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] branch_addr_o;
    wire is_pred_branch_o;
    wire is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_o;

    sbpu #(
        .ENABLE_RV64(1'b0),
        .ENABLE_C(1'b0),
        .BPU_BHT_ENTRIES(32),
        .ENABLE_BPU_LOOP_PRED(1'b1),
        .BPU_LOOP_ENTRIES(8),
        .BPU_LOOP_TAG_WIDTH(10),
        .BPU_LOOP_COUNT_WIDTH(5),
        .ENABLE_BPU_CORR_PRED(1'b1),
        .BPU_CORR_HISTORY_ENTRIES(32),
        .BPU_CORR_HISTORY_BITS(2),
        .BPU_CORR_PHT_ENTRIES(128),
        .BPU_JALR_ENTRIES(8),
        .BPU_RAS_DEPTH(2)
    ) dut (
        .clk(clk), .rst_n(rst_n), .inst_i(inst_i), .inst_valid_i(inst_valid_i),
        .inst_len_2_i(inst_len_2_i), .pc_i(pc_i), .any_stall_i(any_stall_i),
        .bp_update_valid_i(bp_update_valid_i), .bp_update_pc_i(bp_update_pc_i),
        .bp_update_taken_i(bp_update_taken_i),
        .bp_update_static_taken_i(bp_update_static_taken_i),
        .bp_update_backward_i(bp_update_backward_i),
        .jalr_update_valid_i(jalr_update_valid_i),
        .jalr_update_pc_i(jalr_update_pc_i),
        .jalr_update_target_i(jalr_update_target_i),
        .branch_taken_o(branch_taken_o), .branch_addr_o(branch_addr_o),
        .is_pred_branch_o(is_pred_branch_o), .is_pred_jalr_o(is_pred_jalr_o),
        .pred_target_o(pred_target_o)
    );

    localparam [31:0] INST_JAL_ZERO = 32'h0000006f;
    localparam [31:0] INST_JAL_FOUR = 32'h0040006f;

    always @* begin
        assert(pred_target_o == branch_addr_o);

        if (!inst_valid_i || any_stall_i)
            assert(!branch_taken_o);

        if (inst_i == INST_JAL_ZERO && inst_valid_i && !any_stall_i) begin
            assert(branch_taken_o);
            assert(branch_addr_o == pc_i);
            assert(!is_pred_branch_o);
        end

        if (inst_i == INST_JAL_FOUR && inst_valid_i && !any_stall_i) begin
            assert(branch_taken_o);
            assert(branch_addr_o == pc_i + `INST_ADDR_WIDTH'd4);
            assert(!is_pred_branch_o);
        end

        cover(inst_i == INST_JAL_ZERO && inst_valid_i && !any_stall_i && branch_taken_o);
        cover(!inst_valid_i && !branch_taken_o);
        cover(any_stall_i && !branch_taken_o);
    end
endmodule

`default_nettype wire
