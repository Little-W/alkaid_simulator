`timescale 1ns/1ps

`include "defines.svh"

module bru_enhanced_jump_split_equiv_tb;
    logic rst_n;
    logic req_bjp_i;
    logic bjp_op_jal_i;
    logic bjp_op_beq_i;
    logic bjp_op_bne_i;
    logic bjp_op_jalr_i;
    logic pred_taken_i;
    logic cond_branch_taken_i;
    logic target_bit_i;
    logic sys_op_fence_i;
    wire flush_flag_o;

    exu_bru #(
        .PIPELINE_STAGES(5),
        .ENABLE_C(1'b0),
        .ENABLE_BPU_LEGACY(1'b1),
        .ENABLE_BPU_ENHANCED(1'b1),
        .BPU_GHR_BITS(2)
    ) u_dut (
        .rst_n(rst_n),
        .req_bjp_i(req_bjp_i),
        .bjp_op_jal_i(bjp_op_jal_i),
        .bjp_op_beq_i(bjp_op_beq_i),
        .bjp_op_bne_i(bjp_op_bne_i),
        .bjp_op_blt_i(1'b0),
        .bjp_op_bltu_i(1'b0),
        .bjp_op_bge_i(1'b0),
        .bjp_op_bgeu_i(1'b0),
        .bjp_op_jalr_i(bjp_op_jalr_i),
        .pred_taken_i(pred_taken_i),
        .is_pred_branch_i(1'b0),
        .is_pred_jalr_i(1'b0),
        .pred_target_i('0),
        .pred_ghr_i('0),
        .bjp_adder_result_i({29'b0, target_bit_i, 2'b00}),
        .inst_i('0),
        .inst_len_2_i(1'b0),
        .dec_imm_i({29'b0, target_bit_i, 2'b00}),
        .bp_update_pc_i('0),
        .reg1_rdata_i('0),
        .bjp_pass_op1_i(1'b0),
        .bjp_bypass_data_op1_i('0),
        .cond_branch_taken_i(cond_branch_taken_i),
        .sys_op_fence_i(sys_op_fence_i),
        .int_assert_i(1'b0),
        .jump_flag_o(),
        .flush_flag_o(flush_flag_o),
        .jump_addr_o(),
        .jump_sequential_addr_o(),
        .ifu_generic_redirect_o(),
        .cond_taken_redirect_o(),
        .cond_rollback_redirect_o(),
        .bp_update_valid_o(),
        .bp_update_pc_o(),
        .bp_update_taken_o(),
        .bp_update_static_taken_o(),
        .bp_update_backward_o(),
        .bp_enh_update_valid_o(),
        .bp_enh_update_pc_o(),
        .bp_enh_update_target_o(),
        .bp_enh_update_next_o(),
        .bp_enh_update_kind_o(),
        .bp_enh_update_taken_o(),
        .bp_enh_update_ghr_o(),
        .jalr_update_valid_o(),
        .jalr_update_pc_o(),
        .jalr_update_target_o(),
        .misaligned_fetch_o(),
        .link_misaligned_o()
    );

    function automatic logic old_flush_flag(
        input logic req_bjp,
        input logic jal,
        input logic jalr,
        input logic beq,
        input logic bne,
        input logic pred_taken,
        input logic cond_taken,
        input logic target_bit,
        input logic fence
    );
        logic cond_req;
        logic actual_taken;
        logic target_miss;
        begin
            cond_req = req_bjp && (beq | bne);
            actual_taken = req_bjp &&
                (jal || jalr || (cond_req && cond_taken));
            target_miss = pred_taken && actual_taken &&
                (1'b0 != target_bit);
            old_flush_flag =
                (pred_taken && !actual_taken) |
                (!pred_taken && actual_taken) |
                target_miss | fence;
        end
    endfunction

    logic four_state [0:3];
    logic expected_flush;
    integer i_req;
    integer i_jal;
    integer i_jalr;
    integer i_beq;
    integer i_bne;
    integer i_pred;
    integer i_cond;
    integer i_target;
    integer i_fence;
    integer pass_count;
    integer fail_count;

    initial begin
        four_state[0] = 1'b0;
        four_state[1] = 1'b1;
        four_state[2] = 1'bx;
        four_state[3] = 1'bz;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;

        for (i_req = 0; i_req < 4; i_req = i_req + 1) begin
            for (i_jal = 0; i_jal < 4; i_jal = i_jal + 1) begin
                for (i_jalr = 0; i_jalr < 4; i_jalr = i_jalr + 1) begin
                    for (i_beq = 0; i_beq < 4; i_beq = i_beq + 1) begin
                        for (i_bne = 0; i_bne < 4; i_bne = i_bne + 1) begin
                            for (i_pred = 0; i_pred < 4; i_pred = i_pred + 1) begin
                                for (i_cond = 0; i_cond < 4; i_cond = i_cond + 1) begin
                                    for (i_target = 0; i_target < 4; i_target = i_target + 1) begin
                                        for (i_fence = 0; i_fence < 4; i_fence = i_fence + 1) begin
                                            req_bjp_i = four_state[i_req];
                                            bjp_op_jal_i = four_state[i_jal];
                                            bjp_op_jalr_i = four_state[i_jalr];
                                            bjp_op_beq_i = four_state[i_beq];
                                            bjp_op_bne_i = four_state[i_bne];
                                            pred_taken_i = four_state[i_pred];
                                            cond_branch_taken_i = four_state[i_cond];
                                            target_bit_i = four_state[i_target];
                                            sys_op_fence_i = four_state[i_fence];
                                            #1;
                                            expected_flush = old_flush_flag(
                                                req_bjp_i, bjp_op_jal_i,
                                                bjp_op_jalr_i, bjp_op_beq_i,
                                                bjp_op_bne_i, pred_taken_i,
                                                cond_branch_taken_i, target_bit_i,
                                                sys_op_fence_i);
                                            if (flush_flag_o !== expected_flush) begin
                                                fail_count = fail_count + 1;
                                                if (fail_count <= 8) begin
                                                    $display("MISMATCH req=%b jal=%b jalr=%b beq=%b bne=%b pred=%b cond=%b target=%b fence=%b expected=%b actual=%b",
                                                        req_bjp_i, bjp_op_jal_i,
                                                        bjp_op_jalr_i, bjp_op_beq_i,
                                                        bjp_op_bne_i, pred_taken_i,
                                                        cond_branch_taken_i, target_bit_i,
                                                        sys_op_fence_i, expected_flush,
                                                        flush_flag_o);
                                                end
                                            end else begin
                                                pass_count = pass_count + 1;
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if (fail_count != 0) begin
            $fatal(1, "BRU_ENHANCED_JUMP_SPLIT_EQUIV_FAIL pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("BRU_ENHANCED_JUMP_SPLIT_EQUIV_PASS pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end
endmodule
