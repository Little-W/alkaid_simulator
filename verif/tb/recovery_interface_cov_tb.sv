`timescale 1ns/1ps

`include "defines.svh"

module recovery_bru_probe #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_BPU_LEGACY = 1'b1,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0
) (
    input wire rst_n,
    input wire req_bjp_i,
    input wire bjp_op_jal_i,
    input wire bjp_op_beq_i,
    input wire bjp_op_bne_i,
    input wire bjp_op_blt_i,
    input wire bjp_op_bltu_i,
    input wire bjp_op_bge_i,
    input wire bjp_op_bgeu_i,
    input wire bjp_op_jalr_i,
    input wire pred_taken_i,
    input wire is_pred_branch_i,
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire inst_len_2_i,
    input wire [`REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [`REG_DATA_WIDTH-1:0] reg1_rdata_i,
    input wire bjp_pass_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] bjp_bypass_data_op1_i,
    input wire cond_branch_taken_i,
    input wire sys_op_fence_i,
    input wire int_assert_i,
    output wire jump_flag_o,
    output wire flush_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire ifu_generic_redirect_o,
    output wire cond_taken_redirect_o,
    output wire cond_rollback_redirect_o,
    output wire misaligned_fetch_o
);
    exu_bru #(
        .PIPELINE_STAGES(PIPELINE_STAGES),
        .ENABLE_C(ENABLE_C),
        .ENABLE_BPU_LEGACY(ENABLE_BPU_LEGACY),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
        .BPU_GHR_BITS(2)
    ) u_bru (
        .rst_n(rst_n),
        .req_bjp_i(req_bjp_i),
        .bjp_op_jal_i(bjp_op_jal_i),
        .bjp_op_beq_i(bjp_op_beq_i),
        .bjp_op_bne_i(bjp_op_bne_i),
        .bjp_op_blt_i(bjp_op_blt_i),
        .bjp_op_bltu_i(bjp_op_bltu_i),
        .bjp_op_bge_i(bjp_op_bge_i),
        .bjp_op_bgeu_i(bjp_op_bgeu_i),
        .bjp_op_jalr_i(bjp_op_jalr_i),
        .pred_taken_i(pred_taken_i),
        .is_pred_branch_i(is_pred_branch_i),
        .is_pred_jalr_i(is_pred_jalr_i),
        .pred_target_i(pred_target_i),
        .pred_ghr_i(2'b00),
        .bjp_adder_result_i(bjp_adder_result_i),
        .inst_i(inst_i),
        .inst_len_2_i(inst_len_2_i),
        .dec_imm_i(dec_imm_i),
        .bp_update_pc_i(bp_update_pc_i),
        .reg1_rdata_i(reg1_rdata_i),
        .bjp_pass_op1_i(bjp_pass_op1_i),
        .bjp_bypass_data_op1_i(bjp_bypass_data_op1_i),
        .cond_branch_taken_i(cond_branch_taken_i),
        .sys_op_fence_i(sys_op_fence_i),
        .int_assert_i(int_assert_i),
        .jump_flag_o(jump_flag_o),
        .flush_flag_o(flush_flag_o),
        .jump_addr_o(jump_addr_o),
        .jump_sequential_addr_o(),
        .ifu_generic_redirect_o(ifu_generic_redirect_o),
        .cond_taken_redirect_o(cond_taken_redirect_o),
        .cond_rollback_redirect_o(cond_rollback_redirect_o),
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
        .misaligned_fetch_o(misaligned_fetch_o),
        .link_misaligned_o()
    );
endmodule

// 检查统一 BRU 恢复接口，以及 P3/P4/P5、预测器和压缩指令配置。
module recovery_interface_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    logic rst_n;
    logic req_bjp_i;
    logic bjp_op_jal_i;
    logic bjp_op_beq_i;
    logic bjp_op_bne_i;
    logic bjp_op_blt_i;
    logic bjp_op_bltu_i;
    logic bjp_op_bge_i;
    logic bjp_op_bgeu_i;
    logic bjp_op_jalr_i;
    logic pred_taken_i;
    logic is_pred_branch_i;
    logic is_pred_jalr_i;
    logic [`INST_ADDR_WIDTH-1:0] pred_target_i;
    logic [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i;
    logic [`INST_DATA_WIDTH-1:0] inst_i;
    logic inst_len_2_i;
    logic [`REG_DATA_WIDTH-1:0] dec_imm_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_update_pc_i;
    logic [`REG_DATA_WIDTH-1:0] reg1_rdata_i;
    logic bjp_pass_op1_i;
    logic [`REG_DATA_WIDTH-1:0] bjp_bypass_data_op1_i;
    logic cond_branch_taken_i;
    logic sys_op_fence_i;
    logic int_assert_i;

    wire p3l_jump, p3l_flush, p3l_generic, p3l_taken, p3l_rollback, p3l_misaligned;
    wire p3e_jump, p3e_flush, p3e_generic, p3e_taken, p3e_rollback, p3e_misaligned;
    wire p4l_jump, p4l_flush, p4l_generic, p4l_taken, p4l_rollback, p4l_misaligned;
    wire p4e_jump, p4e_flush, p4e_generic, p4e_taken, p4e_rollback, p4e_misaligned;
    wire p5l_jump, p5l_flush, p5l_generic, p5l_taken, p5l_rollback, p5l_misaligned;
    wire p5e_jump, p5e_flush, p5e_generic, p5e_taken, p5e_rollback, p5e_misaligned;
    wire p3n_jump, p3n_flush, p3n_generic, p3n_taken, p3n_rollback, p3n_misaligned;
    wire [`INST_ADDR_WIDTH-1:0] p3l_addr, p3e_addr, p4l_addr, p4e_addr;
    wire [`INST_ADDR_WIDTH-1:0] p5l_addr, p5e_addr, p3n_addr;

    recovery_bru_probe #(.PIPELINE_STAGES(3), .ENABLE_C(1'b0),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b0)) u_p3_legacy (.*,
        .jump_flag_o(p3l_jump), .flush_flag_o(p3l_flush), .jump_addr_o(p3l_addr),
        .ifu_generic_redirect_o(p3l_generic), .cond_taken_redirect_o(p3l_taken),
        .cond_rollback_redirect_o(p3l_rollback), .misaligned_fetch_o(p3l_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(3), .ENABLE_C(1'b0),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b1)) u_p3_enhanced (.*,
        .jump_flag_o(p3e_jump), .flush_flag_o(p3e_flush), .jump_addr_o(p3e_addr),
        .ifu_generic_redirect_o(p3e_generic), .cond_taken_redirect_o(p3e_taken),
        .cond_rollback_redirect_o(p3e_rollback), .misaligned_fetch_o(p3e_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(4), .ENABLE_C(1'b1),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b0)) u_p4_legacy (.*,
        .jump_flag_o(p4l_jump), .flush_flag_o(p4l_flush), .jump_addr_o(p4l_addr),
        .ifu_generic_redirect_o(p4l_generic), .cond_taken_redirect_o(p4l_taken),
        .cond_rollback_redirect_o(p4l_rollback), .misaligned_fetch_o(p4l_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(4), .ENABLE_C(1'b1),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b1)) u_p4_enhanced (.*,
        .jump_flag_o(p4e_jump), .flush_flag_o(p4e_flush), .jump_addr_o(p4e_addr),
        .ifu_generic_redirect_o(p4e_generic), .cond_taken_redirect_o(p4e_taken),
        .cond_rollback_redirect_o(p4e_rollback), .misaligned_fetch_o(p4e_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(5), .ENABLE_C(1'b0),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b0)) u_p5_legacy (.*,
        .jump_flag_o(p5l_jump), .flush_flag_o(p5l_flush), .jump_addr_o(p5l_addr),
        .ifu_generic_redirect_o(p5l_generic), .cond_taken_redirect_o(p5l_taken),
        .cond_rollback_redirect_o(p5l_rollback), .misaligned_fetch_o(p5l_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(5), .ENABLE_C(1'b0),
                         .ENABLE_BPU_LEGACY(1'b1), .ENABLE_BPU_ENHANCED(1'b1)) u_p5_enhanced (.*,
        .jump_flag_o(p5e_jump), .flush_flag_o(p5e_flush), .jump_addr_o(p5e_addr),
        .ifu_generic_redirect_o(p5e_generic), .cond_taken_redirect_o(p5e_taken),
        .cond_rollback_redirect_o(p5e_rollback), .misaligned_fetch_o(p5e_misaligned));
    recovery_bru_probe #(.PIPELINE_STAGES(3), .ENABLE_C(1'b0),
                         .ENABLE_BPU_LEGACY(1'b0), .ENABLE_BPU_ENHANCED(1'b0)) u_p3_no_bpu (.*,
        .jump_flag_o(p3n_jump), .flush_flag_o(p3n_flush), .jump_addr_o(p3n_addr),
        .ifu_generic_redirect_o(p3n_generic), .cond_taken_redirect_o(p3n_taken),
        .cond_rollback_redirect_o(p3n_rollback), .misaligned_fetch_o(p3n_misaligned));

    logic priority_resolved;
    logic [`INST_ADDR_WIDTH-1:0] priority_resolved_addr;
    logic priority_taken;
    logic priority_rollback;
    logic priority_interrupt;
    logic [`INST_ADDR_WIDTH-1:0] priority_interrupt_addr;
    logic priority_direct;
    logic [`INST_ADDR_WIDTH-1:0] priority_direct_addr;
    logic priority_predict;
    logic [`INST_ADDR_WIDTH-1:0] priority_predict_addr;
    logic priority_stall;
    logic priority_arready;
    wire [`INST_ADDR_WIDTH-1:0] priority_pc;

    wire priority_bru_pc_redirect = priority_resolved || priority_taken || priority_rollback;
    ifu_ifetch #(.ENABLE_C(1'b0), .ENABLE_DIRECT_PC_BANK(1'b0)) u_ifetch_priority (
        .clk(clk), .rst_n(rst_n),
        .resolved_jump_flag_i(priority_resolved),
        .bru_pc_redirect_i(priority_bru_pc_redirect),
        .resolved_jump_addr_i(priority_resolved_addr),
        .cond_taken_redirect_i(priority_taken),
        .cond_rollback_redirect_i(priority_rollback),
        .direct_cond_pc_i(priority_resolved_addr),
        .interrupt_jump_flag_i(priority_interrupt),
        .interrupt_jump_addr_i(priority_interrupt_addr),
        .direct_predict_flag_i(priority_direct),
        .direct_predict_addr_i(priority_direct_addr),
        .predict_jump_flag_i(priority_predict),
        .predict_jump_addr_i(priority_predict_addr),
        .normal_recovery_fire_i(priority_resolved),
        .stall_pc_i(priority_stall), .axi_arready_i(priority_arready),
        .pc_o(priority_pc), .pc_next_o(), .pc_sequential_o(),
        .normal_recovery_valid_o(), .pc_misaligned_o()
    );

    wire [`INST_ADDR_WIDTH-1:0] p5e_pc;
    ifu_ifetch #(.ENABLE_C(1'b0), .ENABLE_DIRECT_PC_BANK(1'b1)) u_ifetch_p5_enhanced (
        .clk(clk), .rst_n(rst_n),
        .resolved_jump_flag_i(p5e_generic),
        .bru_pc_redirect_i(p5e_jump),
        .resolved_jump_addr_i(p5e_addr),
        .cond_taken_redirect_i(p5e_taken), .cond_rollback_redirect_i(p5e_rollback),
        .direct_cond_pc_i(p5e_addr),
        .interrupt_jump_flag_i(1'b0), .interrupt_jump_addr_i('0),
        .direct_predict_flag_i(1'b0), .direct_predict_addr_i('0),
        .predict_jump_flag_i(1'b0), .predict_jump_addr_i('0),
        .normal_recovery_fire_i(p5e_generic), .stall_pc_i(1'b0), .axi_arready_i(1'b1),
        .pc_o(p5e_pc), .pc_next_o(), .pc_sequential_o(),
        .normal_recovery_valid_o(), .pc_misaligned_o()
    );

    wire [`INST_ADDR_WIDTH-1:0] p4e_pc;
    ifu_ifetch #(.ENABLE_C(1'b1), .ENABLE_DIRECT_PC_BANK(1'b0)) u_ifetch_p4_enhanced_c (
        .clk(clk), .rst_n(rst_n),
        .resolved_jump_flag_i(p4e_generic),
        .bru_pc_redirect_i(p4e_jump),
        .resolved_jump_addr_i(p4e_addr),
        .cond_taken_redirect_i(p4e_taken), .cond_rollback_redirect_i(p4e_rollback),
        .direct_cond_pc_i(p4e_addr),
        .interrupt_jump_flag_i(1'b0), .interrupt_jump_addr_i('0),
        .direct_predict_flag_i(1'b0), .direct_predict_addr_i('0),
        .predict_jump_flag_i(1'b0), .predict_jump_addr_i('0),
        .normal_recovery_fire_i(p4e_generic), .stall_pc_i(1'b0), .axi_arready_i(1'b1),
        .pc_o(p4e_pc), .pc_next_o(), .pc_sequential_o(),
        .normal_recovery_valid_o(), .pc_misaligned_o()
    );

    logic bank_resolved;
    logic [`INST_ADDR_WIDTH-1:0] bank_resolved_addr;
    logic bank_cond_taken;
    logic bank_cond_rollback;
    logic bank_direct;
    logic [`INST_ADDR_WIDTH-1:0] bank_direct_addr;
    wire [`INST_ADDR_WIDTH-1:0] bank_pc;
    ifu_ifetch #(.ENABLE_C(1'b0), .ENABLE_DIRECT_PC_BANK(1'b1)) u_ifetch_direct_bank (
        .clk(clk), .rst_n(rst_n),
        .resolved_jump_flag_i(bank_resolved),
        .bru_pc_redirect_i(bank_resolved),
        .resolved_jump_addr_i(bank_resolved_addr),
        .cond_taken_redirect_i(bank_cond_taken),
        .cond_rollback_redirect_i(bank_cond_rollback),
        .direct_cond_pc_i(bank_resolved_addr),
        .interrupt_jump_flag_i(1'b0), .interrupt_jump_addr_i('0),
        .direct_predict_flag_i(bank_direct), .direct_predict_addr_i(bank_direct_addr),
        .predict_jump_flag_i(1'b0), .predict_jump_addr_i('0),
        .normal_recovery_fire_i(bank_resolved), .stall_pc_i(1'b0), .axi_arready_i(1'b1),
        .pc_o(bank_pc), .pc_next_o(), .pc_sequential_o(),
        .normal_recovery_valid_o(), .pc_misaligned_o()
    );

    task automatic clear_bru_inputs;
        begin
            req_bjp_i = 1'b0;
            bjp_op_jal_i = 1'b0;
            bjp_op_beq_i = 1'b0;
            bjp_op_bne_i = 1'b0;
            bjp_op_blt_i = 1'b0;
            bjp_op_bltu_i = 1'b0;
            bjp_op_bge_i = 1'b0;
            bjp_op_bgeu_i = 1'b0;
            bjp_op_jalr_i = 1'b0;
            pred_taken_i = 1'b0;
            is_pred_branch_i = 1'b0;
            is_pred_jalr_i = 1'b0;
            pred_target_i = '0;
            bjp_adder_result_i = 32'h8000_1040;
            inst_i = 32'h0000_0013;
            inst_len_2_i = 1'b0;
            dec_imm_i = '0;
            bp_update_pc_i = 32'h8000_1000;
            reg1_rdata_i = '0;
            bjp_pass_op1_i = 1'b0;
            bjp_bypass_data_op1_i = '0;
            cond_branch_taken_i = 1'b0;
            sys_op_fence_i = 1'b0;
            int_assert_i = 1'b0;
        end
    endtask

    task automatic clear_ifetch_inputs;
        begin
            priority_resolved = 1'b0;
            priority_resolved_addr = '0;
            priority_taken = 1'b0;
            priority_rollback = 1'b0;
            priority_interrupt = 1'b0;
            priority_interrupt_addr = '0;
            priority_direct = 1'b0;
            priority_direct_addr = '0;
            priority_predict = 1'b0;
            priority_predict_addr = '0;
            priority_stall = 1'b0;
            priority_arready = 1'b1;
            bank_resolved = 1'b0;
            bank_resolved_addr = '0;
            bank_cond_taken = 1'b0;
            bank_cond_rollback = 1'b0;
            bank_direct = 1'b0;
            bank_direct_addr = '0;
        end
    endtask

    task automatic reset_frontends;
        begin
            rst_n = 1'b0;
            clear_bru_inputs();
            clear_ifetch_inputs();
            repeat (2) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;
            #1;
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        reset_frontends();

        // 预测不跳、实际跳：增强且非压缩使用 taken 事件与统一目标地址。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        cond_branch_taken_i = 1'b1;
        bjp_adder_result_i = 32'h8000_1040;
        #1;
        check_bit("P3 enhanced taken event", 1'b1, p3e_taken);
        check_bit("P3 enhanced taken generic clear", 1'b0, p3e_generic);
        check32("P3 enhanced taken unified address", 32'h8000_1040, p3e_addr);
        check_bit("P5 enhanced taken event", 1'b1, p5e_taken);
        check_bit("P5 enhanced taken rollback clear", 1'b0, p5e_rollback);
        check_bit("P5 enhanced taken generic clear", 1'b0, p5e_generic);
        check32("P5 enhanced taken unified address", 32'h8000_1040, p5e_addr);
        check_bit("P4 enhanced C taken event disabled", 1'b0, p4e_taken);
        check_bit("P4 enhanced C taken generic", 1'b1, p4e_generic);
        check32("P4 enhanced C taken address", 32'h8000_1040, p4e_addr);
        check_bit("P3 legacy taken retains jump", 1'b1, p3l_jump);
        check_bit("P3 legacy taken event disabled", 1'b0, p3l_taken);
        check_bit("P5 legacy taken retains jump", 1'b1, p5l_jump);
        check_bit("P5 legacy taken event disabled", 1'b0, p5l_taken);
        check_bit("no BPU taken generic", 1'b1, p3n_generic);
        @(posedge clk);
        #1;
        check32("P5 enhanced IFetch taken PC", 32'h8000_1040, p5e_pc);
        check32("P4 enhanced C IFetch taken PC", 32'h8000_1040, p4e_pc);

        // 预测跳、实际不跳：C=0 恢复到 +4，C=1 恢复到实际长度 +2。
        reset_frontends();
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        pred_taken_i = 1'b1;
        is_pred_branch_i = 1'b1;
        inst_len_2_i = 1'b1;
        bp_update_pc_i = 32'h8000_1100;
        #1;
        check_bit("P3 enhanced rollback event", 1'b1, p3e_rollback);
        check_bit("P3 enhanced rollback generic clear", 1'b0, p3e_generic);
        check32("P3 enhanced rollback unified address", 32'h8000_1104, p3e_addr);
        check_bit("P5 enhanced rollback event", 1'b1, p5e_rollback);
        check_bit("P5 enhanced rollback generic clear", 1'b0, p5e_generic);
        check32("P5 enhanced rollback unified address", 32'h8000_1104, p5e_addr);
        check_bit("P4 enhanced C rollback event disabled", 1'b0, p4e_rollback);
        check_bit("P4 enhanced C rollback generic", 1'b1, p4e_generic);
        check32("P4 enhanced C rollback address", 32'h8000_1102, p4e_addr);
        check_bit("P3 legacy rollback event disabled", 1'b0, p3l_rollback);
        check_bit("P5 legacy rollback event disabled", 1'b0, p5l_rollback);
        check_bit("no BPU rollback has no recovery", 1'b0, p3n_jump);
        @(posedge clk);
        #1;
        check32("P5 enhanced IFetch rollback PC", 32'h8000_1104, p5e_pc);
        check32("P4 enhanced C IFetch rollback PC", 32'h8000_1102, p4e_pc);

        // P4 的压缩指令回滚采用顺序地址。即使未采用的条件目标低位为 1，
        // 也不能屏蔽该通用 PC 修正。
        reset_frontends();
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        pred_taken_i = 1'b1;
        is_pred_branch_i = 1'b1;
        inst_len_2_i = 1'b1;
        bp_update_pc_i = 32'h8000_1160;
        bjp_adder_result_i = 32'h8000_1163;
        #1;
        check_bit("P4 legacy C unaligned rollback generic", 1'b1,
                  p4l_generic);
        check_bit("P4 enhanced C unaligned rollback generic", 1'b1,
                  p4e_generic);
        check_bit("P4 enhanced C unaligned rollback fetch clear", 1'b0,
                  p4e_misaligned);
        check_bit("P4 enhanced C unaligned rollback flush", 1'b1,
                  p4e_flush);
        check32("P4 enhanced C unaligned rollback address", 32'h8000_1162,
                p4e_addr);
        @(posedge clk);
        #1;
        check32("P4 enhanced C unaligned rollback IFetch PC", 32'h8000_1162,
                p4e_pc);

        // A BTB JAL-class alias may retain pred_taken while not asserting the
        // conditional class bit.  Direction recovery must still use the
        // saved prediction direction, not the BTB class.
        reset_frontends();
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        pred_taken_i = 1'b1;
        is_pred_branch_i = 1'b0;
        is_pred_jalr_i = 1'b0;
        bp_update_pc_i = 32'h8000_1180;
        #1;
        check_bit("P5 enhanced alias rollback event", 1'b1, p5e_rollback);
        check_bit("P5 enhanced alias taken clear", 1'b0, p5e_taken);
        check_bit("P5 enhanced alias rollback generic clear", 1'b0,
                  p5e_generic);
        check32("P5 enhanced alias rollback address", 32'h8000_1184,
                p5e_addr);
        @(posedge clk);
        #1;
        check32("P5 enhanced IFetch alias rollback PC", 32'h8000_1184,
                p5e_pc);

        // If that alias predicts the right target, a taken branch needs no
        // recovery.  A wrong target remains on the generic actual-target path.
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        cond_branch_taken_i = 1'b1;
        pred_taken_i = 1'b1;
        pred_target_i = 32'h8000_11c0;
        bjp_adder_result_i = 32'h8000_11c0;
        #1;
        check_bit("P5 enhanced alias matching taken clear", 1'b0, p5e_taken);
        check_bit("P5 enhanced alias matching rollback clear", 1'b0,
                  p5e_rollback);
        check_bit("P5 enhanced alias matching generic clear", 1'b0,
                  p5e_generic);

        // 实际跳转且目标地址预测错误属于通用恢复，不属于方向错误。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        cond_branch_taken_i = 1'b1;
        pred_taken_i = 1'b1;
        // Keep both class bits low to cover a BTB alias that reports JAL.
        // The target mismatch must not overlap either direct event.
        is_pred_branch_i = 1'b0;
        pred_target_i = 32'h8000_1280;
        bjp_adder_result_i = 32'h8000_1240;
        #1;
        check_bit("P5 enhanced target miss taken clear", 1'b0, p5e_taken);
        check_bit("P5 enhanced target miss rollback clear", 1'b0, p5e_rollback);
        check_bit("P5 enhanced target miss generic", 1'b1, p5e_generic);
        check32("P5 enhanced target miss address", 32'h8000_1240, p5e_addr);
        check_bit("P4 enhanced C target miss generic", 1'b1, p4e_generic);
        check_bit("P4 legacy C target miss generic", 1'b1, p4l_generic);

        // P5 的非压缩目标地址低两位必须对齐。条件目标预测错误仍要刷新，
        // 但不能对 IFU 发出通用 PC 修正。
        reset_frontends();
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        cond_branch_taken_i = 1'b1;
        pred_taken_i = 1'b1;
        is_pred_branch_i = 1'b1;
        pred_target_i = 32'h8000_1280;
        bjp_adder_result_i = 32'h8000_1282;
        #1;
        check_bit("P5 enhanced unaligned target miss taken clear", 1'b0,
                  p5e_taken);
        check_bit("P5 enhanced unaligned target miss rollback clear", 1'b0,
                  p5e_rollback);
        check_bit("P5 enhanced unaligned target miss generic clear", 1'b0,
                  p5e_generic);
        check_bit("P5 enhanced unaligned target miss fetch", 1'b1,
                  p5e_misaligned);
        check_bit("P5 enhanced unaligned target miss flush", 1'b1,
                  p5e_flush);
        check_bit("P5 enhanced unaligned target miss jump clear", 1'b0,
                  p5e_jump);

        // JAL 和 JALR 的未对齐目标也只保留刷新；JALR 会先清除最低位，
        // 因此在 P5 中使用地址 bit1 覆盖四字节对齐检查。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jal_i = 1'b1;
        bjp_adder_result_i = 32'h8000_1382;
        #1;
        check_bit("P5 enhanced JAL unaligned generic clear", 1'b0,
                  p5e_generic);
        check_bit("P5 enhanced JAL unaligned fetch", 1'b1,
                  p5e_misaligned);
        check_bit("P5 enhanced JAL unaligned flush", 1'b1, p5e_flush);
        check_bit("P5 enhanced JAL unaligned jump clear", 1'b0, p5e_jump);

        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jalr_i = 1'b1;
        reg1_rdata_i = 32'h8001_6402;
        #1;
        check_bit("P5 enhanced JALR unaligned generic clear", 1'b0,
                  p5e_generic);
        check_bit("P5 enhanced JALR unaligned fetch", 1'b1,
                  p5e_misaligned);
        check_bit("P5 enhanced JALR unaligned flush", 1'b1, p5e_flush);
        check_bit("P5 enhanced JALR unaligned jump clear", 1'b0, p5e_jump);

        // JAL、JALR 和 fence 继续走通用恢复。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jal_i = 1'b1;
        bjp_adder_result_i = 32'h8000_1300;
        #1;
        check_bit("P5 enhanced JAL generic", 1'b1, p5e_generic);
        check_bit("P5 enhanced JAL condition clear", 1'b0, p5e_taken);
        check32("P5 enhanced JAL address", 32'h8000_1300, p5e_addr);

        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jalr_i = 1'b1;
        reg1_rdata_i = 32'h8001_4001;
        dec_imm_i = 32'h0000_0010;
        #1;
        check_bit("P5 enhanced JALR generic", 1'b1, p5e_generic);
        check_bit("P5 enhanced JALR condition clear", 1'b0, p5e_taken);
        check32("P5 enhanced JALR address", 32'h8001_4010, p5e_addr);
        check_bit("P3 legacy JALR generic", 1'b1, p3l_generic);
        check_bit("P3 enhanced JALR generic", 1'b1, p3e_generic);
        check_bit("P4 legacy JALR generic", 1'b1, p4l_generic);
        check_bit("P4 enhanced JALR generic", 1'b1, p4e_generic);
        check_bit("P5 legacy JALR jump", 1'b1, p5l_jump);
        check_bit("P5 legacy JALR generic", 1'b1, p5l_generic);
        check_bit("no BPU JALR generic", 1'b1, p3n_generic);

        @(negedge clk);
        clear_bru_inputs();
        sys_op_fence_i = 1'b1;
        bp_update_pc_i = 32'h8000_1500;
        #1;
        check_bit("P5 enhanced fence generic", 1'b1, p5e_generic);
        check32("P5 enhanced fence address", 32'h8000_1504, p5e_addr);
        check_bit("P5 legacy fence generic", 1'b1, p5l_generic);

        // 中断断言与未对齐目标均不能发布条件或通用 PC 恢复。
        // 这里先让未预测 JALR 产生通用恢复条件，再分别检查两种屏蔽条件。
        // 该指令形式在 P3、P4、P5 和三类预测器配置中都属于通用 PC 修正。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jalr_i = 1'b1;
        reg1_rdata_i = 32'h8001_5000;
        int_assert_i = 1'b1;
        #1;
        check_bit("P3 legacy interrupt generic clear", 1'b0, p3l_generic);
        check_bit("P3 enhanced interrupt generic clear", 1'b0, p3e_generic);
        check_bit("P4 legacy interrupt generic clear", 1'b0, p4l_generic);
        check_bit("P4 enhanced interrupt generic clear", 1'b0, p4e_generic);
        check_bit("P5 legacy interrupt generic clear", 1'b0, p5l_generic);
        check_bit("P5 enhanced interrupt generic clear", 1'b0, p5e_generic);
        check_bit("no BPU interrupt generic clear", 1'b0, p3n_generic);
        check_bit("P5 enhanced interrupt jump clear", 1'b0, p5e_jump);
        check_bit("P5 enhanced interrupt flush clear", 1'b0, p5e_flush);

        // 非压缩指令要求 JALR 目标按四字节对齐。目标地址的第 1 位为 1 时，
        // P3、P5 和未启用预测器的实例必须取消通用 PC 修正。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_jalr_i = 1'b1;
        reg1_rdata_i = 32'h8001_6002;
        #1;
        check_bit("P3 legacy unaligned generic clear", 1'b0, p3l_generic);
        check_bit("P3 enhanced unaligned generic clear", 1'b0, p3e_generic);
        check_bit("P5 legacy unaligned generic clear", 1'b0, p5l_generic);
        check_bit("P5 enhanced unaligned generic clear", 1'b0, p5e_generic);
        check_bit("no BPU unaligned generic clear", 1'b0, p3n_generic);
        check_bit("P5 enhanced unaligned fetch", 1'b1, p5e_misaligned);
        check_bit("P5 enhanced unaligned jump clear", 1'b0, p5e_jump);
        check_bit("P5 enhanced unaligned flush retained", 1'b1, p5e_flush);

        // 压缩指令只要求两字节对齐，JALR 会清除最低位，不能构造未对齐 JALR。
        // 改用实际跳转的条件分支，目标地址最低位为 1 时 P4 的两种预测器均须屏蔽通用请求。
        @(negedge clk);
        clear_bru_inputs();
        req_bjp_i = 1'b1;
        bjp_op_beq_i = 1'b1;
        cond_branch_taken_i = 1'b1;
        bjp_adder_result_i = 32'h8001_6103;
        #1;
        check_bit("P4 legacy unaligned generic clear", 1'b0, p4l_generic);
        check_bit("P4 enhanced unaligned generic clear", 1'b0, p4e_generic);
        check_bit("P4 enhanced unaligned fetch", 1'b1, p4e_misaligned);
        check_bit("P4 enhanced unaligned jump clear", 1'b0, p4e_jump);
        check_bit("P4 enhanced unaligned flush retained", 1'b1, p4e_flush);

        // IFetch 优先级、暂停和 AXI 背压。
        // 单 PC 写使能下，预测和恢复仍可越过 AXI 背压更新 PC。
        reset_frontends();
        @(negedge clk);
        clear_ifetch_inputs();
        priority_arready = 1'b0;
        priority_direct = 1'b1;
        priority_direct_addr = 32'h8000_2100;
        priority_predict = 1'b1;
        priority_predict_addr = 32'h8000_2110;
        @(posedge clk);
        #1;
        check32("IFetch direct prediction over generic and AXI hold",
                32'h8000_2100, priority_pc);

        @(negedge clk);
        priority_direct = 1'b0;
        priority_predict_addr = 32'h8000_2120;
        @(posedge clk);
        #1;
        check32("IFetch generic prediction over AXI hold",
                32'h8000_2120, priority_pc);

        @(negedge clk);
        priority_predict = 1'b0;
        priority_taken = 1'b1;
        priority_resolved_addr = 32'h8000_2130;
        @(posedge clk);
        #1;
        check32("IFetch BRU recovery over AXI hold",
                32'h8000_2130, priority_pc);

        reset_frontends();
        @(negedge clk);
        priority_direct = 1'b1;
        priority_direct_addr = 32'h8000_2000;
        @(posedge clk);
        #1;
        check32("IFetch direct prediction", 32'h8000_2000, priority_pc);

        // 正式集成不会同时给出这两类预测控制。该输入用于确认即使出现
        // 重叠，条件分支的实际地址仍然优先于直接预测地址。
        @(negedge clk);
        priority_taken = 1'b1;
        priority_resolved_addr = 32'h8000_2030;
        @(posedge clk);
        #1;
        check32("IFetch condition recovery over direct prediction",
                32'h8000_2030, priority_pc);

        @(negedge clk);
        priority_direct = 1'b0;
        priority_predict = 1'b1;
        priority_predict_addr = 32'h8000_2010;
        priority_taken = 1'b1;
        priority_resolved_addr = 32'h8000_2040;
        @(posedge clk);
        #1;
        check32("IFetch condition over prediction", 32'h8000_2040, priority_pc);

        @(negedge clk);
        priority_taken = 1'b0;
        priority_resolved = 1'b1;
        priority_resolved_addr = 32'h8000_2050;
        @(posedge clk);
        #1;
        check32("IFetch generic recovery over prediction", 32'h8000_2050, priority_pc);

        @(negedge clk);
        priority_resolved = 1'b0;
        priority_predict = 1'b0;
        priority_arready = 1'b0;
        @(posedge clk);
        #1;
        check32("IFetch AXI backpressure holds PC", 32'h8000_2050, priority_pc);

        @(negedge clk);
        priority_interrupt = 1'b1;
        priority_interrupt_addr = 32'h9000_0000;
        priority_taken = 1'b1;
        priority_resolved_addr = 32'h8000_2060;
        @(posedge clk);
        #1;
        check32("IFetch interrupt priority", 32'h9000_0000, priority_pc);

        @(negedge clk);
        priority_interrupt = 1'b0;
        priority_taken = 1'b0;
        priority_arready = 1'b1;
        priority_stall = 1'b1;
        @(posedge clk);
        #1;
        check32("IFetch explicit stall holds PC", 32'h9000_0000, priority_pc);

        // P5 旧预测器的直接 PC 数据组保持直接预测和通用恢复的时序。
        reset_frontends();
        @(negedge clk);
        bank_direct = 1'b1;
        bank_direct_addr = 32'h8000_3000;
        @(posedge clk);
        #1;
        check32("direct PC bank prediction", 32'h8000_3000, bank_pc);

        @(negedge clk);
        bank_direct = 1'b0;
        bank_cond_taken = 1'b1;
        bank_resolved_addr = 32'h8000_3020;
        @(posedge clk);
        #1;
        check32("direct PC bank condition address", 32'h8000_3020, bank_pc);

        @(negedge clk);
        bank_cond_taken = 1'b0;
        bank_resolved = 1'b1;
        bank_resolved_addr = 32'h8000_3040;
        @(posedge clk);
        #1;
        check32("direct PC bank recovery", 32'h8000_3040, bank_pc);

        finish_case("recovery_interface");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=recovery_interface");
    end
endmodule
