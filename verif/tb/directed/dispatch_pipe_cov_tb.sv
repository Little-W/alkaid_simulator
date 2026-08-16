`include "defines.svh"

// 检查dispatch_pipe在暂停期间使过期hot-cache命中失效的功能。
module dispatch_pipe_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic [`CU_BUS_WIDTH-1:0] stall_flag_i;
    logic inst_valid_i;
    logic req_mem_i;
    logic mem_op_load_i;
    logic alu_result_sel_lsb_i;
    logic lsu_hot_cache_hit_i;
    logic lsu_hot_cache_way_i;
    logic lsu_hot_cache_raw_hit_i;
    logic lsu_hot_cache_raw_way_i;
    logic lsu_hot_cache_meta_update_i;
    wire req_mem_o;
    wire lsu_hot_cache_hit_o;
    wire lsu_hot_cache_way_o;

    dispatch_pipe dut (
        .clk,
        .rst_n,
        .stall_flag_i,
        .inst_valid_i,
        .req_mem_i,
        .mem_op_load_i,
        .alu_result_sel_lsb_i,
        .lsu_hot_cache_hit_i,
        .lsu_hot_cache_way_i,
        .lsu_hot_cache_raw_hit_i,
        .lsu_hot_cache_raw_way_i,
        .lsu_hot_cache_epoch_i('0),
        .lsu_hot_cache_meta_update_i,
        .req_mem_o,
        .lsu_hot_cache_hit_o,
        .lsu_hot_cache_way_o
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        stall_flag_i = '0;
        inst_valid_i = 0;
        req_mem_i = 0;
        mem_op_load_i = 0;
        alu_result_sel_lsb_i = 0;
        lsu_hot_cache_hit_i = 0;
        lsu_hot_cache_way_i = 0;
        lsu_hot_cache_raw_hit_i = 0;
        lsu_hot_cache_raw_way_i = 0;
        lsu_hot_cache_meta_update_i = 0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1;
        inst_valid_i = 1;
        req_mem_i = 1;
        mem_op_load_i = 1;
        lsu_hot_cache_hit_i = 1;
        @(posedge clk);
        #1;
        check_bit("dispatch pipe initial hot hit", 1,
                  lsu_hot_cache_hit_o);

        @(negedge clk);
        stall_flag_i[`CU_STALL_DISPATCH] = 1'b1;
        lsu_hot_cache_meta_update_i = 1;
        @(posedge clk);
        #1;
        lsu_hot_cache_meta_update_i = 0;
        check_bit("dispatch pipe stale hot hit suppressed", 0,
                  lsu_hot_cache_hit_o);
        check_bit("dispatch pipe stale way suppressed", 0,
                  lsu_hot_cache_way_o);

        finish_case("dispatch_pipe");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=dispatch_pipe");
    end
endmodule
