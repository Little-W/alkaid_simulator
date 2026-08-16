`include "defines.svh"

// 检查dispatch_pipe在暂停期间使过期hot-cache命中失效的功能。
module dispatch_pipe_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic [`CU_BUS_WIDTH-1:0] stall_flag_i;
    logic inst_valid_i;
    logic [`INST_DATA_WIDTH-1:0] inst_i;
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
    wire [`CSR_READ_SEL_WIDTH-1:0] csr_read_sel_o;

    dispatch_pipe #(
        .PIPELINE_STAGES(`PIPELINE_STAGES)
    ) dut (
        .clk,
        .rst_n,
        .stall_flag_i,
        .inst_valid_i,
        .inst_i,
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
        .lsu_hot_cache_way_o,
        .csr_read_sel_o
    );

    task automatic check_csr_read_select(
        input logic [`CSR_ADDR_WIDTH-1:0] csr_addr,
        input logic [`CSR_READ_SEL_WIDTH-1:0] expected_select
    );
        begin
            @(negedge clk);
            inst_i = {csr_addr, 20'h00000};
            if (`PIPELINE_STAGES == 3) begin
                #1;
                check32("dispatch pipe CSR read select", expected_select,
                        csr_read_sel_o);
            end else begin
                @(posedge clk);
                #1;
                check32("dispatch pipe CSR read select", expected_select,
                        csr_read_sel_o);
            end
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        stall_flag_i = '0;
        inst_valid_i = 0;
        inst_i = 32'h0000_0013;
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

        // 枚举专用 CSR 读选择编码，覆盖计数器、只读标识和委托寄存器地址。
        @(negedge clk);
        stall_flag_i = '0;
        req_mem_i = 1'b0;
        mem_op_load_i = 1'b0;
        lsu_hot_cache_hit_i = 1'b0;
        lsu_hot_cache_meta_update_i = 1'b0;
        check_csr_read_select(`CSR_MCYCLE, `CSR_READ_MCYCLE);
        check_csr_read_select(`CSR_MCYCLEH, `CSR_READ_MCYCLEH);
        check_csr_read_select(`CSR_MARCHID, `CSR_READ_MARCHID);
        check_csr_read_select(`CSR_MIMPID, `CSR_READ_MIMPID);
        check_csr_read_select(`CSR_MIDELEG, `CSR_READ_MIDELEG);
        check_csr_read_select(`CSR_TIMEH, `CSR_READ_TIMEH);

        finish_case("dispatch_pipe");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=dispatch_pipe");
    end
endmodule
