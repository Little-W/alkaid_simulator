`include "defines.svh"

// RV32面积配置的上电状态恢复用例，仅通过复位和公开接口运行。
module mul_area_recovery_tb;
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
        .AREA_OPT(1'b1),
        .USE_SEGMENTED_RV64(1'b0)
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

    task automatic clear_request();
        multiplicand_i = '0;
        multiplier_i = '0;
        operand_capture_i = 1'b0;
        valid_in = 1'b0;
        op_i = 4'b0000;
        reg_waddr_i = '0;
        commit_id_i = '0;
    endtask

    initial begin
        if (`REG_DATA_WIDTH != 32) begin
            $fatal(1, "mul_area_recovery_tb requires XLEN=32");
        end

        pass_count = 0;
        fail_count = 0;
        ctrl_ready_i = 1'b1;
        clear_request();

        // 首个时钟前不施加复位，使未初始化状态执行已有恢复赋值。
        rst_n = 1'b1;
        @(posedge clk);
        #1;
        check_bit("RV32 area power-on valid cleared", 1'b0, valid_o);
        check_bit("RV32 area power-on ready restored", 1'b1, ready_o);

        @(negedge clk);
        rst_n = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        multiplicand_i = 32'h1234_5678;
        multiplier_i = 32'h0000_0011;
        operand_capture_i = 1'b1;
        valid_in = 1'b1;
        op_i = 4'b0001;
        reg_waddr_i = 5'd9;
        commit_id_i = 2'd2;
        @(posedge clk);
        @(negedge clk);
        clear_request();

        repeat (4) @(posedge clk);
        #1;
        check_bit("RV32 area result valid", 1'b1, valid_o);
        check32("RV32 area result", 32'h3579_bdf8, result_o);
        check32("RV32 area destination", 32'd9, reg_waddr_o);
        check32("RV32 area commit", 32'd2, commit_id_o);

        @(posedge clk);
        #1;
        check_bit("RV32 area result consumed", 1'b0, valid_o);
        finish_case("mul_area_recovery");
    end

    initial begin
        #2us;
        $fatal(1, "MUL_AREA_RECOVERY_TEST_TIMEOUT");
    end
endmodule
