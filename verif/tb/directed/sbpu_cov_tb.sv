`include "defines.svh"

// 检查固定宽度指令配置下两级返回地址栈的压入、弹出和预测目标。
module sbpu_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic [`INST_DATA_WIDTH-1:0] inst_i;
    logic inst_valid_i;
    logic inst_len_2_i;
    logic [`INST_ADDR_WIDTH-1:0] pc_i;
    logic [`INST_ADDR_WIDTH-1:0] request_pc_i;
    logic [`INST_ADDR_WIDTH-1:0] direct_target_i;
    logic jalr_hit_meta_i;
    logic fetch_meta_addr_push_i;
    logic fetch_meta_addr_push_ptr_i;
    logic fetch_meta_addr_rd_ptr_i;
    logic fetch_meta_inst_push_i;
    logic fetch_meta_inst_wr_ptr_i;
    logic fetch_meta_inst_rd_ptr_i;
    logic fetch_meta_inst_empty_i;
    logic fetch_meta_direct_i;
    logic any_stall_i;
    logic bp_update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_update_pc_i;
    logic bp_update_taken_i;
    logic bp_update_static_taken_i;
    logic bp_update_backward_i;
    logic jalr_update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i;
    logic [`INST_ADDR_WIDTH-1:0] jalr_update_target_i;
    wire branch_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] branch_addr_o;
    wire is_pred_branch_o;
    wire is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_o;
    wire jalr_request_hit_o;

    sbpu #(
        .ENABLE_RV64(1'b0),
        .ENABLE_C(1'b0),
        .BPU_RAS_DEPTH(2)
    ) dut (
        .clk,
        .rst_n,
        .inst_i,
        .inst_valid_i,
        .inst_len_2_i,
        .pc_i,
        .request_pc_i,
        .direct_target_i,
        .jalr_hit_meta_i,
        .fetch_meta_addr_push_i,
        .fetch_meta_addr_push_ptr_i,
        .fetch_meta_addr_rd_ptr_i,
        .fetch_meta_inst_push_i,
        .fetch_meta_inst_wr_ptr_i,
        .fetch_meta_inst_rd_ptr_i,
        .fetch_meta_inst_empty_i,
        .fetch_meta_direct_i,
        .any_stall_i,
        .bp_update_valid_i,
        .bp_update_pc_i,
        .bp_update_taken_i,
        .bp_update_static_taken_i,
        .bp_update_backward_i,
        .jalr_update_valid_i,
        .jalr_update_pc_i,
        .jalr_update_target_i,
        .branch_taken_o,
        .branch_addr_o,
        .is_pred_branch_o,
        .is_pred_jalr_o,
        .pred_target_o,
        .jalr_request_hit_o
    );

    task automatic clear_inputs();
        inst_i = 32'h0000_0013;
        inst_valid_i = 1'b0;
        inst_len_2_i = 1'b0;
        pc_i = '0;
        request_pc_i = '0;
        direct_target_i = '0;
        jalr_hit_meta_i = 1'b0;
        fetch_meta_addr_push_i = 1'b0;
        fetch_meta_addr_push_ptr_i = 1'b0;
        fetch_meta_addr_rd_ptr_i = 1'b0;
        fetch_meta_inst_push_i = 1'b0;
        fetch_meta_inst_wr_ptr_i = 1'b0;
        fetch_meta_inst_rd_ptr_i = 1'b0;
        fetch_meta_inst_empty_i = 1'b1;
        fetch_meta_direct_i = 1'b0;
        any_stall_i = 1'b0;
        bp_update_valid_i = 1'b0;
        bp_update_pc_i = '0;
        bp_update_taken_i = 1'b0;
        bp_update_static_taken_i = 1'b0;
        bp_update_backward_i = 1'b0;
        jalr_update_valid_i = 1'b0;
        jalr_update_pc_i = '0;
        jalr_update_target_i = '0;
    endtask

    task automatic issue_instruction(
        input logic [`INST_DATA_WIDTH-1:0] instruction,
        input logic [`INST_ADDR_WIDTH-1:0] address
    );
        @(negedge clk);
        inst_i = instruction;
        pc_i = address;
        request_pc_i = address;
        inst_valid_i = 1'b1;
        @(posedge clk);
        #1;
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        clear_inputs();
        rst_n = 1'b0;
        repeat (2) @(posedge clk);
        rst_n = 1'b1;

        issue_instruction(32'h0000_00ef, 32'h0000_1000);
        check_bit("SBPU RAS first call nonempty", 1'b1,
                  branch_taken_o);
        check_bit("SBPU RAS first return address", 1'b1,
                  branch_taken_o);

        issue_instruction(32'h0000_00ef, 32'h0000_2000);
        check_bit("SBPU RAS second call full", 1'b1,
                  branch_taken_o);
        check_bit("SBPU RAS newest return address", 1'b1,
                  branch_taken_o);

        @(negedge clk);
        inst_i = 32'h0000_8067;
        pc_i = 32'h0000_3000;
        request_pc_i = pc_i;
        #1;
        check_bit("SBPU first return predicted", 1'b1,
                  is_pred_jalr_o);
        check32("SBPU first return target", 32'h0000_2004,
                pred_target_o);
        @(posedge clk);
        #1;
        check_bit("SBPU RAS first pop keeps return prediction", 1'b1,
                  is_pred_jalr_o);
        check32("SBPU RAS older return promoted", 32'h0000_1004,
                pred_target_o);

        @(negedge clk);
        pc_i = 32'h0000_4000;
        request_pc_i = pc_i;
        #1;
        check_bit("SBPU second return predicted", 1'b1,
                  is_pred_jalr_o);
        check32("SBPU second return target", 32'h0000_1004,
                pred_target_o);
        @(posedge clk);
        #1;
        check_bit("SBPU RAS second pop empties stack", 1'b0,
                  is_pred_jalr_o);
        check_bit("SBPU empty RAS suppresses return prediction", 1'b0,
                  is_pred_jalr_o);

        // 重新填满返回地址栈后执行第三次调用，检查满栈替换和 bank1 栈顶选择。
        issue_instruction(32'h0000_00ef, 32'h0000_5000);
        issue_instruction(32'h0000_00ef, 32'h0000_6000);
        issue_instruction(32'h0000_00ef, 32'h0000_7000);
        @(negedge clk);
        inst_i = 32'h0000_8067;
        pc_i = 32'h0000_8000;
        request_pc_i = pc_i;
        #1;
        check_bit("SBPU full RAS return predicted", 1'b1, is_pred_jalr_o);
        check32("SBPU full RAS newest return target", 32'h0000_7004,
                pred_target_o);
        @(posedge clk);
        #1;

        finish_case("sbpu");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=sbpu");
    end
endmodule
