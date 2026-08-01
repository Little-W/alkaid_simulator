`default_nettype none

`include "defines.svh"

module exu_bru_formal;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg req_bjp_i;
    (* anyseq *) reg bjp_op_jal_i;
    (* anyseq *) reg bjp_op_beq_i;
    (* anyseq *) reg bjp_op_bne_i;
    (* anyseq *) reg bjp_op_blt_i;
    (* anyseq *) reg bjp_op_bltu_i;
    (* anyseq *) reg bjp_op_bge_i;
    (* anyseq *) reg bjp_op_bgeu_i;
    (* anyseq *) reg bjp_op_jalr_i;
    (* anyseq *) reg pred_taken_i;
    (* anyseq *) reg is_pred_branch_i;
    (* anyseq *) reg is_pred_jalr_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] pred_target_i;
    (* anyseq *) reg [1:0] pred_ghr_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] inst_i;
    (* anyseq *) reg inst_len_2_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] dec_imm_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] bp_update_pc_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] reg1_rdata_i;
    (* anyseq *) reg bjp_pass_op1_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] bjp_bypass_data_op1_i;
    (* anyseq *) reg alu_compare_eq_i;
    (* anyseq *) reg alu_compare_lt_signed_i;
    (* anyseq *) reg alu_compare_lt_unsigned_i;
    (* anyseq *) reg sys_op_fence_i;
    (* anyseq *) reg int_assert_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] int_addr_i;

    wire legacy_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_jump_addr_o;
    wire legacy_fast_rollback_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_fast_rollback_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_fast_rollback_next_addr_o;
    wire legacy_bp_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_bp_update_pc_o;
    wire legacy_bp_update_taken_o;
    wire legacy_bp_update_static_taken_o;
    wire legacy_bp_update_backward_o;
    wire legacy_bp_enh_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_bp_enh_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_bp_enh_update_target_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_bp_enh_update_next_o;
    wire [`BP_KIND_WIDTH-1:0] legacy_bp_enh_update_kind_o;
    wire legacy_bp_enh_update_taken_o;
    wire [1:0] legacy_bp_enh_update_ghr_o;
    wire legacy_jalr_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_jalr_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] legacy_jalr_update_target_o;
    wire legacy_misaligned_fetch_o;

    wire enh_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_jump_addr_o;
    wire enh_fast_rollback_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_fast_rollback_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_fast_rollback_next_addr_o;
    wire enh_bp_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_bp_update_pc_o;
    wire enh_bp_update_taken_o;
    wire enh_bp_update_static_taken_o;
    wire enh_bp_update_backward_o;
    wire enh_bp_enh_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_bp_enh_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_bp_enh_update_target_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_bp_enh_update_next_o;
    wire [`BP_KIND_WIDTH-1:0] enh_bp_enh_update_kind_o;
    wire enh_bp_enh_update_taken_o;
    wire [1:0] enh_bp_enh_update_ghr_o;
    wire enh_jalr_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_jalr_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] enh_jalr_update_target_o;
    wire enh_misaligned_fetch_o;

    exu_bru #(.ENABLE_C(1'b0), .ENABLE_BPU_ENHANCED(1'b0), .BPU_GHR_BITS(2)) legacy_dut (
        .rst_n(rst_n), .req_bjp_i(req_bjp_i), .bjp_op_jal_i(bjp_op_jal_i),
        .bjp_op_beq_i(bjp_op_beq_i), .bjp_op_bne_i(bjp_op_bne_i),
        .bjp_op_blt_i(bjp_op_blt_i), .bjp_op_bltu_i(bjp_op_bltu_i),
        .bjp_op_bge_i(bjp_op_bge_i), .bjp_op_bgeu_i(bjp_op_bgeu_i),
        .bjp_op_jalr_i(bjp_op_jalr_i), .pred_taken_i(pred_taken_i),
        .is_pred_branch_i(is_pred_branch_i), .is_pred_jalr_i(is_pred_jalr_i),
        .pred_target_i(pred_target_i), .pred_ghr_i(pred_ghr_i),
        .bjp_adder_result_i(bjp_adder_result_i), .inst_i(inst_i),
        .inst_len_2_i(inst_len_2_i), .dec_imm_i(dec_imm_i),
        .bp_update_pc_i(bp_update_pc_i), .reg1_rdata_i(reg1_rdata_i),
        .bjp_pass_op1_i(bjp_pass_op1_i), .bjp_bypass_data_op1_i(bjp_bypass_data_op1_i),
        .alu_compare_eq_i(alu_compare_eq_i), .alu_compare_lt_signed_i(alu_compare_lt_signed_i),
        .alu_compare_lt_unsigned_i(alu_compare_lt_unsigned_i), .sys_op_fence_i(sys_op_fence_i),
        .int_assert_i(int_assert_i), .int_addr_i(int_addr_i),
        .jump_flag_o(legacy_jump_flag_o), .jump_addr_o(legacy_jump_addr_o),
        .fast_rollback_valid_o(legacy_fast_rollback_valid_o),
        .fast_rollback_addr_o(legacy_fast_rollback_addr_o),
        .fast_rollback_next_addr_o(legacy_fast_rollback_next_addr_o),
        .bp_update_valid_o(legacy_bp_update_valid_o), .bp_update_pc_o(legacy_bp_update_pc_o),
        .bp_update_taken_o(legacy_bp_update_taken_o),
        .bp_update_static_taken_o(legacy_bp_update_static_taken_o),
        .bp_update_backward_o(legacy_bp_update_backward_o),
        .bp_enh_update_valid_o(legacy_bp_enh_update_valid_o),
        .bp_enh_update_pc_o(legacy_bp_enh_update_pc_o),
        .bp_enh_update_target_o(legacy_bp_enh_update_target_o),
        .bp_enh_update_next_o(legacy_bp_enh_update_next_o),
        .bp_enh_update_kind_o(legacy_bp_enh_update_kind_o),
        .bp_enh_update_taken_o(legacy_bp_enh_update_taken_o),
        .bp_enh_update_ghr_o(legacy_bp_enh_update_ghr_o),
        .jalr_update_valid_o(legacy_jalr_update_valid_o),
        .jalr_update_pc_o(legacy_jalr_update_pc_o),
        .jalr_update_target_o(legacy_jalr_update_target_o),
        .misaligned_fetch_o(legacy_misaligned_fetch_o)
    );

    exu_bru #(.ENABLE_C(1'b1), .ENABLE_BPU_ENHANCED(1'b1), .BPU_GHR_BITS(2)) enh_dut (
        .rst_n(rst_n), .req_bjp_i(req_bjp_i), .bjp_op_jal_i(bjp_op_jal_i),
        .bjp_op_beq_i(bjp_op_beq_i), .bjp_op_bne_i(bjp_op_bne_i),
        .bjp_op_blt_i(bjp_op_blt_i), .bjp_op_bltu_i(bjp_op_bltu_i),
        .bjp_op_bge_i(bjp_op_bge_i), .bjp_op_bgeu_i(bjp_op_bgeu_i),
        .bjp_op_jalr_i(bjp_op_jalr_i), .pred_taken_i(pred_taken_i),
        .is_pred_branch_i(is_pred_branch_i), .is_pred_jalr_i(is_pred_jalr_i),
        .pred_target_i(pred_target_i), .pred_ghr_i(pred_ghr_i),
        .bjp_adder_result_i(bjp_adder_result_i), .inst_i(inst_i),
        .inst_len_2_i(inst_len_2_i), .dec_imm_i(dec_imm_i),
        .bp_update_pc_i(bp_update_pc_i), .reg1_rdata_i(reg1_rdata_i),
        .bjp_pass_op1_i(bjp_pass_op1_i), .bjp_bypass_data_op1_i(bjp_bypass_data_op1_i),
        .alu_compare_eq_i(alu_compare_eq_i), .alu_compare_lt_signed_i(alu_compare_lt_signed_i),
        .alu_compare_lt_unsigned_i(alu_compare_lt_unsigned_i), .sys_op_fence_i(sys_op_fence_i),
        .int_assert_i(int_assert_i), .int_addr_i(int_addr_i),
        .jump_flag_o(enh_jump_flag_o), .jump_addr_o(enh_jump_addr_o),
        .fast_rollback_valid_o(enh_fast_rollback_valid_o),
        .fast_rollback_addr_o(enh_fast_rollback_addr_o),
        .fast_rollback_next_addr_o(enh_fast_rollback_next_addr_o),
        .bp_update_valid_o(enh_bp_update_valid_o), .bp_update_pc_o(enh_bp_update_pc_o),
        .bp_update_taken_o(enh_bp_update_taken_o),
        .bp_update_static_taken_o(enh_bp_update_static_taken_o),
        .bp_update_backward_o(enh_bp_update_backward_o),
        .bp_enh_update_valid_o(enh_bp_enh_update_valid_o),
        .bp_enh_update_pc_o(enh_bp_enh_update_pc_o),
        .bp_enh_update_target_o(enh_bp_enh_update_target_o),
        .bp_enh_update_next_o(enh_bp_enh_update_next_o),
        .bp_enh_update_kind_o(enh_bp_enh_update_kind_o),
        .bp_enh_update_taken_o(enh_bp_enh_update_taken_o),
        .bp_enh_update_ghr_o(enh_bp_enh_update_ghr_o),
        .jalr_update_valid_o(enh_jalr_update_valid_o),
        .jalr_update_pc_o(enh_jalr_update_pc_o),
        .jalr_update_target_o(enh_jalr_update_target_o),
        .misaligned_fetch_o(enh_misaligned_fetch_o)
    );

    wire [`REG_DATA_WIDTH-1:0] bru_op1 =
        bjp_pass_op1_i ? bjp_bypass_data_op1_i : reg1_rdata_i;
    wire [`INST_ADDR_WIDTH-1:0] jalr_target =
        (bru_op1[`INST_ADDR_WIDTH-1:0] + dec_imm_i[`INST_ADDR_WIDTH-1:0]) &
        ~`INST_ADDR_WIDTH'h1;
    wire cond_branch_req = req_bjp_i && (bjp_op_beq_i || bjp_op_bne_i ||
        bjp_op_blt_i || bjp_op_bltu_i || bjp_op_bge_i || bjp_op_bgeu_i);
    wire branch_cond = req_bjp_i && (
        (bjp_op_beq_i  &&  alu_compare_eq_i) ||
        (bjp_op_bne_i  && !alu_compare_eq_i) ||
        (bjp_op_blt_i  &&  alu_compare_lt_signed_i) ||
        (bjp_op_bge_i  && !alu_compare_lt_signed_i) ||
        (bjp_op_bltu_i &&  alu_compare_lt_unsigned_i) ||
        (bjp_op_bgeu_i && !alu_compare_lt_unsigned_i) ||
        bjp_op_jalr_i);
    wire branch_target_active = branch_cond && !bjp_op_jalr_i;
    wire legacy_misaligned_expected = req_bjp_i &&
        ((bjp_op_jal_i && bjp_adder_result_i[1]) ||
         (bjp_op_jalr_i && jalr_target[1]) ||
         (branch_target_active && bjp_adder_result_i[1]));
    wire enh_misaligned_expected = req_bjp_i &&
        ((bjp_op_jal_i && bjp_adder_result_i[0]) ||
         (bjp_op_jalr_i && jalr_target[0]) ||
         (branch_target_active && bjp_adder_result_i[0]));

    always_comb begin
        assert(legacy_misaligned_fetch_o == legacy_misaligned_expected);
        assert(enh_misaligned_fetch_o == enh_misaligned_expected);
        assert(legacy_jump_flag_o == (legacy_jump_flag_o && !legacy_misaligned_fetch_o && !int_assert_i));
        assert(enh_jump_flag_o == (enh_jump_flag_o && !enh_misaligned_fetch_o && !int_assert_i));
        assert(legacy_fast_rollback_valid_o == (legacy_fast_rollback_valid_o && !legacy_misaligned_fetch_o && !int_assert_i));
        assert(enh_fast_rollback_valid_o == (enh_fast_rollback_valid_o && !enh_misaligned_fetch_o && !int_assert_i));
        assert(legacy_bp_update_valid_o == (cond_branch_req && !int_assert_i));
        assert(enh_bp_update_valid_o == (cond_branch_req && !int_assert_i));
        assert(legacy_bp_update_taken_o == branch_cond);
        assert(enh_bp_update_taken_o == branch_cond);
        assert(legacy_jalr_update_valid_o == (req_bjp_i && bjp_op_jalr_i && !int_assert_i));
        assert(enh_jalr_update_valid_o == (req_bjp_i && bjp_op_jalr_i && !int_assert_i));
        assert(legacy_jalr_update_target_o == jalr_target);
        assert(enh_jalr_update_target_o == jalr_target);
        assert(legacy_jalr_update_target_o[0] == 1'b0);
        assert(enh_jalr_update_target_o[0] == 1'b0);
        assert(legacy_bp_enh_update_valid_o == 1'b0);
        assert(enh_bp_enh_update_valid_o == ((req_bjp_i || pred_taken_i) && !int_assert_i));

        cover(req_bjp_i && bjp_op_jal_i && legacy_jump_flag_o);
        cover(req_bjp_i && bjp_op_jalr_i && legacy_jalr_update_valid_o);
        cover(cond_branch_req && legacy_bp_update_valid_o);
        cover(enh_bp_enh_update_valid_o);
        cover(legacy_misaligned_fetch_o);
        cover(enh_misaligned_fetch_o);
    end
endmodule

`default_nettype wire
