`include "defines.svh"

// RV64乘法器独立配置用例，仅使用模块公开接口提交合法请求。
`ifdef MUL_SEGMENTED_RV64_COV
module mul_rv64_segmented_tb;
`else
module mul_rv64_tb;
`endif
`ifdef MUL_SEGMENTED_RV64_COV
    localparam bit USE_SEGMENTED_RV64 = 1'b1;
    localparam string CASE_NAME = "mul_rv64_segmented";
`else
    localparam bit USE_SEGMENTED_RV64 = 1'b0;
    localparam string CASE_NAME = "mul_rv64";
`endif

    logic clk = 1'b0;
    logic rst_n;
    logic [`REG_DATA_WIDTH-1:0] multiplicand_i;
    logic [`REG_DATA_WIDTH-1:0] multiplier_i;
    logic operand_capture_i;
    logic valid_in;
    logic ctrl_ready_i;
    logic [3:0] op_i;
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_i;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    wire [`REG_DATA_WIDTH-1:0] result_o;
    wire valid_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire ready_o;
    wire fast_ready_o;
    wire slow_ready_o;

    always #5 clk = ~clk;

    mul #(
        .AREA_OPT(1'b0),
        .USE_SEGMENTED_RV64(USE_SEGMENTED_RV64)
    ) dut (
        .clk,
        .rst_n,
        .multiplicand_i,
        .multiplier_i,
        .operand_capture_i,
        .valid_in,
        .ctrl_ready_i,
        .op_i,
        .reg_waddr_i,
        .commit_id_i,
        .result_o,
        .valid_o,
        .reg_waddr_o,
        .commit_id_o,
        .ready_o,
        .fast_ready_o,
        .slow_ready_o
    );

`include "coverage_check_tasks.svh"

    task automatic check64(
        input string name,
        input logic [63:0] expected,
        input logic [63:0] actual
    );
        if (actual === expected) begin
            pass_count++;
            $display("COV_PASS %s expected=%016x actual=%016x",
                     name, expected, actual);
        end else begin
            fail_count++;
            $error("COV_FAIL %s expected=%016x actual=%016x",
                   name, expected, actual);
        end
    endtask

    task automatic clear_request();
        multiplicand_i = '0;
        multiplier_i = '0;
        operand_capture_i = 1'b0;
        valid_in = 1'b0;
        op_i = 4'b0000;
        reg_waddr_i = '0;
        commit_id_i = '0;
    endtask

    task automatic run_case(
        input string name,
        input logic [3:0] operation,
        input logic [63:0] multiplicand,
        input logic [63:0] multiplier,
        input logic [63:0] expected,
        input logic [`REG_ADDR_WIDTH-1:0] destination,
        input logic [`COMMIT_ID_WIDTH-1:0] commit_id,
        input bit hold_result
    );
        int timeout;

        // 等待空闲后在下降沿设置请求，确保输入满足建立时间。
        while (!ready_o) begin
            @(posedge clk);
            #1;
        end
        @(negedge clk);
        multiplicand_i = multiplicand;
        multiplier_i = multiplier;
        operand_capture_i = 1'b1;
        valid_in = 1'b1;
        op_i = operation;
        reg_waddr_i = destination;
        commit_id_i = commit_id;

        // 请求在上升沿接收，随后立即撤销，避免重复提交。
        @(posedge clk);
        #1;
        check_bit({name, " request accepted"}, 1'b1,
                  valid_o || !ready_o);
        @(negedge clk);
        clear_request();
        if (hold_result) begin
            ctrl_ready_i = 1'b0;
        end

        timeout = 0;
        while (!valid_o && timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!valid_o) begin
            fail_count++;
            $error("COV_FAIL %s result timed out", name);
        end else begin
            check64({name, " result"}, expected, result_o);
            check32({name, " destination"},
                    destination, reg_waddr_o);
            check32({name, " commit"},
                    commit_id, commit_id_o);
        end

        if (hold_result) begin
            // 写回暂停两个周期，结果及附属信息必须保持不变。
            repeat (2) begin
                @(posedge clk);
                #1;
                check_bit({name, " held valid"}, 1'b1, valid_o);
                check64({name, " held result"}, expected, result_o);
                check32({name, " held destination"},
                        destination, reg_waddr_o);
                check32({name, " held commit"},
                        commit_id, commit_id_o);
            end
            @(negedge clk);
            ctrl_ready_i = 1'b1;
        end

        @(posedge clk);
        #1;
        check_bit({name, " result consumed"}, 1'b0, valid_o);
    endtask

    task automatic run_reset_abort();
        // 在迭代乘法执行期间复位，检查请求被取消且接口恢复空闲。
        while (!ready_o) begin
            @(posedge clk);
            #1;
        end
        @(negedge clk);
        multiplicand_i = 64'h1234_5678_9abc_def0;
        multiplier_i = 64'h1111_2222_3333_4444;
        operand_capture_i = 1'b1;
        valid_in = 1'b1;
        op_i = 4'b0001;
        reg_waddr_i = 5'd7;
        commit_id_i = 2'd2;
        @(posedge clk);
        #1;
        check_bit("RV64 reset-abort request busy", 1'b0, ready_o);
        @(negedge clk);
        clear_request();
        if (USE_SEGMENTED_RV64) begin
            @(posedge clk);
        end else begin
            repeat (3) @(posedge clk);
        end
        @(negedge clk);
        rst_n = 1'b0;
        #1;
        check_bit("RV64 reset-abort valid cleared", 1'b0, valid_o);
        check_bit("RV64 reset-abort ready restored", 1'b1, ready_o);
        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #1;
        check_bit("RV64 reset-abort remains ready", 1'b1, ready_o);
    endtask

`ifndef MUL_SEGMENTED_RV64_COV
    task automatic run_unreachable_rv64_states();
        // The fast MULW path normally bypasses select_result64.  Drive the
        // slow lane once so the source-level MULW selector is exercised.
        force dut.gen_rv64_iter.fast_low_op = 1'b0;
        run_case(
            "RV64 MULW slow selector", 4'b0011,
            64'h0000_0000_8000_0001, 64'h0000_0000_0000_0003,
            64'hffff_ffff_8000_0003, 5'd10, 2'd1, 1'b0);
        release dut.gen_rv64_iter.fast_low_op;

        // Exercise the defensive state default directly; this state is not
        // reachable from a legal request but is part of the RTL source.
        @(negedge clk);
        force dut.gen_rv64_iter.state_q = 2'b11;
        @(posedge clk);
        #1;
        check_bit("RV64 invalid state clears valid", 1'b0, valid_o);
        release dut.gen_rv64_iter.state_q;
    endtask
`endif

    initial begin
        if (`REG_DATA_WIDTH != 64) begin
            $fatal(1, "mul_rv64_tb requires XLEN=64");
        end

        rst_n = 1'b0;
        ctrl_ready_i = 1'b1;
        clear_request();
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #1;
        check_bit("RV64 reset ready", 1'b1, ready_o);
        check_bit("RV64 fast ready", 1'b1, fast_ready_o);
        check_bit("RV64 slow ready", 1'b1, slow_ready_o);

        run_case(
            "RV64 MUL", 4'b0001,
            64'h1234_5678_9abc_def0, 64'hfedc_ba98_7654_3211,
            64'h35a1_df76_f0d5_adf0, 5'd1, 2'd0, 1'b0);
        run_case(
            "RV64 MULW", 4'b0011,
            64'h0000_0000_8000_0001, 64'h0000_0000_0000_0003,
            64'hffff_ffff_8000_0003, 5'd2, 2'd1, 1'b0);
        run_case(
            "RV64 MULH", 4'b0010,
            64'hffff_ffff_ffff_fffe, 64'h4000_0000_0000_0000,
            64'hffff_ffff_ffff_ffff, 5'd3, 2'd2, 1'b0);
        run_case(
            "RV64 MULH positive-negative", 4'b0010,
            64'h0000_0000_0000_0002, 64'hffff_ffff_ffff_fffd,
            64'hffff_ffff_ffff_ffff, 5'd8, 2'd1, 1'b0);
        run_case(
            "RV64 MULH negative-negative", 4'b0010,
            64'hffff_ffff_ffff_fffe, 64'hffff_ffff_ffff_fffd,
            64'h0000_0000_0000_0000, 5'd9, 2'd2, 1'b0);
        run_case(
            "RV64 MULHSU", 4'b0100,
            64'hffff_ffff_ffff_fffe, 64'hffff_ffff_ffff_ffff,
            64'hffff_ffff_ffff_fffe, 5'd4, 2'd3, 1'b0);
        run_case(
            "RV64 MULHU backpressure", 4'b1000,
            64'hffff_ffff_ffff_ffff, 64'hffff_ffff_ffff_ffff,
            64'hffff_ffff_ffff_fffe, 5'd5, 2'd0, 1'b1);
        run_case(
            "RV64 invalid operation", 4'b0000,
            64'h0123_4567_89ab_cdef, 64'h1111_2222_3333_4444,
            64'h0000_0000_0000_0000, 5'd6, 2'd1, 1'b0);
        run_reset_abort();
`ifndef MUL_SEGMENTED_RV64_COV
        run_unreachable_rv64_states();
`endif

        finish_case(CASE_NAME);
    end

    initial begin
        #20us;
        $fatal(1, "MUL_RV64_TEST_TIMEOUT");
    end
endmodule
