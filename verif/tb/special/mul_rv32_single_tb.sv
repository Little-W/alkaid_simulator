`include "defines.svh"

module mul_rv32_single_tb;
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
        .SINGLE_CYCLE_RV32(1'b1),
        .COMPACT_STAGE3_WADDR(1'b0)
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
        input logic [31:0] expected);
        @(negedge clk);
        multiplicand_i = 32'd17;
        multiplier_i = 32'd19;
        operand_capture_i = 1'b1;
        valid_in = 1'b1;
        op_i = operation;
        reg_waddr_i = 5'd7;
        commit_id_i = 3'd2;
        @(posedge clk);
        #1;
        clear_request();
        if (!valid_o || result_o !== expected) begin
            $fatal(1, "RV32_SINGLE_FAIL %s valid=%0b result=%08x expected=%08x",
                   name, valid_o, result_o, expected);
        end
        $display("RV32_SINGLE_PASS %s result=%08x", name, result_o);
        @(posedge clk);
        #1;
    endtask

    initial begin
        rst_n = 1'b0;
        ctrl_ready_i = 1'b1;
        clear_request();
        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        run_case("MULW selector", 4'b0011, 32'd323);
        run_case("invalid selector", 4'b0000, 32'd0);
        $display("COV_CASE_PASS module=mul_rv32_single pass=2 fail=0");
        $finish;
    end
endmodule
