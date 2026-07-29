`include "defines.svh"

// 检查dispatch对普通LSU完成标志和提交编号的延迟寄存功能。
module dispatch_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    logic rst_n;
    logic exu_lsu_bypass_valid_i;
    logic exu_lsu_bypass_hot_valid_i;
    logic exu_lsu_dtcm_bypass_lookahead_valid_i;
    logic [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_i;
    logic [`BUS_ADDR_WIDTH-1:0] exu_lsu_bypass_data_i;

    dispatch dut (
        .clk,
        .rst_n,
        .exu_lsu_bypass_valid_i,
        .exu_lsu_bypass_hot_valid_i,
        .exu_lsu_dtcm_bypass_lookahead_valid_i,
        .exu_lsu_bypass_commit_id_i,
        .exu_lsu_bypass_data_i
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        exu_lsu_bypass_valid_i = 0;
        exu_lsu_bypass_hot_valid_i = 0;
        exu_lsu_dtcm_bypass_lookahead_valid_i = 0;
        exu_lsu_bypass_commit_id_i = 0;
        exu_lsu_bypass_data_i = 0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1;
        exu_lsu_bypass_valid_i = 1;
        exu_lsu_bypass_commit_id_i = 'd2;
        exu_lsu_bypass_data_i = 32'hcafe_babe;
        @(posedge clk);
        #1;
        exu_lsu_bypass_valid_i = 0;
        check_bit("dispatch delayed LSU valid", 1'b1,
                  dut.exu_lsu_normal_bypass_valid_q);
        check32("dispatch delayed LSU commit ID", 32'd2,
                dut.exu_lsu_normal_bypass_commit_id_q);

        finish_case("dispatch");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=dispatch");
    end
endmodule
