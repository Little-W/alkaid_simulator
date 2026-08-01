`default_nettype none

`include "defines.svh"

module div_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] dividend_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] divisor_i;
    (* anyseq *) reg start_i;
    (* anyseq *) reg ctrl_ready_i;
    (* anyseq *) reg [4:0] op_i;

    wire [`REG_DATA_WIDTH-1:0] result_o;
    wire busy_o;
    wire valid_o;

    reg f_past_valid = 1'b0;
    reg [5:0] divu_one_age = 6'd0;
    reg [5:0] divzero_age = 6'd0;
    reg [`REG_DATA_WIDTH-1:0] divu_one_dividend_q;
    reg [`REG_DATA_WIDTH-1:0] divzero_dividend_q;
    reg divzero_quotient_q;

    initial assume(!rst_n);

    div dut (
        .clk(clk),
        .rst_n(rst_n),
        .dividend_i(dividend_i),
        .divisor_i(divisor_i),
        .start_i(start_i),
        .ctrl_ready_i(ctrl_ready_i),
        .op_i(op_i),
        .result_o(result_o),
        .busy_o(busy_o),
        .valid_o(valid_o)
    );

    wire idle_ready = !busy_o && !valid_o && ctrl_ready_i;
    wire start_fire = start_i && idle_ready;
    wire op_divu = op_i[1];
    wire op_div = op_i[0];
    wire op_rem = op_i[2];
    wire op_remu = op_i[3];
    wire op_quotient = op_div || op_divu;

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);

        if (!rst_n) begin
            assert(!busy_o);
            assert(!valid_o);
            divu_one_age <= 6'd0;
            divzero_age <= 6'd0;
        end else begin
            if (start_fire && op_divu && (divisor_i == {{(`REG_DATA_WIDTH-1){1'b0}}, 1'b1})) begin
                divu_one_age <= 6'd1;
                divu_one_dividend_q <= dividend_i;
            end else if (divu_one_age != 6'd0 && !valid_o) begin
                divu_one_age <= divu_one_age + 6'd1;
            end else if (valid_o) begin
                divu_one_age <= 6'd0;
            end

            if (start_fire && ((op_div || op_divu) || (op_rem || op_remu)) && (divisor_i == `ZeroWord)) begin
                divzero_age <= 6'd1;
                divzero_dividend_q <= dividend_i;
                divzero_quotient_q <= op_quotient;
            end else if (divzero_age != 6'd0 && !valid_o) begin
                divzero_age <= divzero_age + 6'd1;
            end else if (valid_o) begin
                divzero_age <= 6'd0;
            end
        end

        assert(!(busy_o && valid_o));

        if (f_past_valid && $past(valid_o && !ctrl_ready_i)) begin
            assert(valid_o);
            assert(result_o == $past(result_o));
        end

        if (divzero_age == 6'd2) begin
            assert(valid_o);
            if (divzero_quotient_q)
                assert(result_o == {`REG_DATA_WIDTH{1'b1}});
            else
                assert(result_o == divzero_dividend_q);
        end

        if (divu_one_age == 6'd35) begin
            assert(valid_o);
            assert(result_o == divu_one_dividend_q);
        end

        cover(divzero_age == 6'd2 && valid_o);
        cover(divu_one_age == 6'd35 && valid_o);
    end
endmodule

`default_nettype wire
