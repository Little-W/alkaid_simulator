`default_nettype none

`include "defines.svh"

module mul_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] multiplicand_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] multiplier_i;
    (* anyseq *) reg valid_in;
    (* anyseq *) reg ctrl_ready_i;
    (* anyseq *) reg [3:0] op_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] reg_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;

    wire [`REG_DATA_WIDTH-1:0] result_o;
    wire valid_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire ready_o;

    reg f_past_valid = 1'b0;
    reg [2:0] f_past_count = 3'd0;

    initial assume(!rst_n);

    mul dut (
        .clk(clk),
        .rst_n(rst_n),
        .multiplicand_i(multiplicand_i),
        .multiplier_i(multiplier_i),
        .valid_in(valid_in),
        .ctrl_ready_i(ctrl_ready_i),
        .op_i(op_i),
        .reg_waddr_i(reg_waddr_i),
        .commit_id_i(commit_id_i),
        .result_o(result_o),
        .valid_o(valid_o),
        .reg_waddr_o(reg_waddr_o),
        .commit_id_o(commit_id_o),
        .ready_o(ready_o)
    );

    wire fast_low_op = (op_i == 4'b0001) || (op_i == 4'b0011);
    wire input_fire = valid_in && ready_o;
    wire operand_zero = (multiplicand_i == `ZeroWord) || (multiplier_i == `ZeroWord);
    wire multiplier_one = (multiplier_i == {{(`REG_DATA_WIDTH-1){1'b0}}, 1'b1});
    wire multiplicand_one = (multiplicand_i == {{(`REG_DATA_WIDTH-1){1'b0}}, 1'b1});
    wire [`REG_DATA_WIDTH-1:0] signed_high_by_one = {`REG_DATA_WIDTH{multiplicand_i[`REG_DATA_WIDTH-1]}};

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_count != 3'd7)
            f_past_count <= f_past_count + 3'd1;

        if (f_past_valid)
            assume(rst_n);

        if (!rst_n) begin
            assert(!valid_o);
        end

        if (f_past_valid && $past(rst_n) && $past(input_fire && fast_low_op)) begin
            assert(valid_o);
            assert(reg_waddr_o == $past(reg_waddr_i));
            assert(commit_id_o == $past(commit_id_i));
            if ($past(operand_zero))
                assert(result_o == `ZeroWord);
            if ($past(multiplier_one))
                assert(result_o == $past(multiplicand_i));
            if ($past(multiplicand_one))
                assert(result_o == $past(multiplier_i));
        end

        if ((f_past_count >= 3'd2) && $past(rst_n, 2) &&
            $past(input_fire && !fast_low_op, 2)) begin
            assert(valid_o);
            assert(reg_waddr_o == $past(reg_waddr_i, 2));
            assert(commit_id_o == $past(commit_id_i, 2));
            if ($past(operand_zero, 2))
                assert(result_o == `ZeroWord);
            if ($past((op_i == 4'b1000) && (multiplier_one || multiplicand_one), 2))
                assert(result_o == `ZeroWord);
            if ($past((op_i == 4'b0010) && multiplier_one, 2))
                assert(result_o == $past(signed_high_by_one, 2));
            if ($past((op_i == 4'b0100) && multiplier_one, 2))
                assert(result_o == $past(signed_high_by_one, 2));
        end

        if (f_past_valid && $past(valid_o && !ctrl_ready_i)) begin
            assert(valid_o);
            assert(result_o == $past(result_o));
            assert(reg_waddr_o == $past(reg_waddr_o));
            assert(commit_id_o == $past(commit_id_o));
        end

        cover(f_past_valid && $past(rst_n) && $past(input_fire && (op_i == 4'b0001)) && valid_o);
        cover((f_past_count >= 3'd2) && $past(rst_n, 2) &&
              $past(input_fire && (op_i == 4'b0010), 2) && valid_o);
        cover((f_past_count >= 3'd2) && $past(rst_n, 2) &&
              $past(input_fire && (op_i == 4'b1000), 2) && valid_o);
    end
endmodule

`default_nettype wire
