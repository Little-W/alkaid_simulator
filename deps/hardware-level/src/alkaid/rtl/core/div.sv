/*         
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com
                                                                         
 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:
                                                                         
 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.
                                                                         
 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

module div (
    input wire clk,
    input wire rst_n,

    input wire [`REG_DATA_WIDTH-1:0] dividend_i,
    input wire [`REG_DATA_WIDTH-1:0] divisor_i,
    input wire                       start_i,
    input wire                       ctrl_ready_i,
    input wire [3:0]                 op_i,
    input wire                       word_i,

    output reg [`REG_DATA_WIDTH-1:0] result_o,
    output reg                       busy_o,
    output reg                       valid_o
);

    localparam int XLEN = `REG_DATA_WIDTH;
    localparam int IDX_WIDTH = $clog2(XLEN);

    function automatic [XLEN-1:0] sext32(input [31:0] value);
        begin
            sext32 = {{(XLEN-32){value[31]}}, value};
        end
    endfunction

    function automatic [XLEN-1:0] narrow_operand(input [XLEN-1:0] value, input word);
        begin
            narrow_operand = word ? {{(XLEN-32){1'b0}}, value[31:0]} : value;
        end
    endfunction

    function automatic [XLEN-1:0] abs_operand(
        input [XLEN-1:0] value,
        input             word,
        input             signed_op
    );
        reg [XLEN-1:0] narrowed;
        reg            sign_bit;
        begin
            narrowed = narrow_operand(value, word);
            sign_bit = signed_op && (word ? value[31] : value[XLEN-1]);
            abs_operand = sign_bit ? (~narrowed + {{(XLEN-1){1'b0}}, 1'b1}) : narrowed;
        end
    endfunction

    function automatic [XLEN-1:0] format_result(
        input [XLEN-1:0] raw_value,
        input             negate,
        input             word
    );
        reg [XLEN-1:0] signed_value;
        begin
            signed_value  = negate ? (~raw_value + {{(XLEN-1){1'b0}}, 1'b1}) : raw_value;
            format_result = word ? sext32(signed_value[31:0]) : signed_value;
        end
    endfunction

    function automatic [IDX_WIDTH-1:0] start_bit_idx(input word);
        begin
            start_bit_idx = word ? 31 : (XLEN - 1);
        end
    endfunction

    wire signed_div   = op_i[0];
    wire unsigned_div = op_i[1];
    wire signed_rem   = op_i[2];
    wire unsigned_rem = op_i[3];
    wire div_op       = signed_div || unsigned_div;
    wire rem_op       = signed_rem || unsigned_rem;
    wire signed_op    = signed_div || signed_rem;

    wire divisor_zero =
        word_i ? (divisor_i[31:0] == 32'b0) : (divisor_i == {XLEN{1'b0}});

    wire signed_overflow =
        signed_op
        && (dividend_i == {1'b1, {(XLEN-1){1'b0}}})
        && (divisor_i == {XLEN{1'b1}});
    wire signed_overflow_w =
        signed_op && (dividend_i[31:0] == 32'h8000_0000) && (divisor_i[31:0] == 32'hffff_ffff);

    wire special_case = divisor_zero || (word_i ? signed_overflow_w : signed_overflow);

    reg [XLEN-1:0] dividend_mag_r;
    reg [XLEN:0]   divisor_mag_r;
    reg [XLEN:0]   remainder_r;
    reg [XLEN-1:0] quotient_r;
    reg [IDX_WIDTH-1:0] bit_idx_r;
    reg result_neg_r;
    reg result_rem_r;
    reg result_word_r;

    wire [XLEN:0] rem_shift = {remainder_r[XLEN-1:0], dividend_mag_r[bit_idx_r]};
    wire          rem_ge_divisor = rem_shift >= divisor_mag_r;
    wire [XLEN:0] rem_after = rem_ge_divisor ? (rem_shift - divisor_mag_r) : rem_shift;

    reg [XLEN-1:0] quotient_after;
    always @(*) begin
        quotient_after = quotient_r;
        if (rem_ge_divisor) begin
            quotient_after[bit_idx_r] = 1'b1;
        end
    end

    wire [XLEN-1:0] raw_iter_result = result_rem_r ? rem_after[XLEN-1:0] : quotient_after;
    wire [XLEN-1:0] iter_result = format_result(raw_iter_result, result_neg_r, result_word_r);

    reg [XLEN-1:0] special_result;
    always @(*) begin
        special_result = {XLEN{1'b0}};
        if (divisor_zero) begin
            if (div_op) begin
                special_result = word_i ? sext32(32'hffff_ffff) : {XLEN{1'b1}};
            end else begin
                special_result = word_i ? sext32(dividend_i[31:0]) : dividend_i;
            end
        end else if (word_i ? signed_overflow_w : signed_overflow) begin
            if (div_op) begin
                special_result = word_i ? sext32(32'h8000_0000) : {1'b1, {(XLEN-1){1'b0}}};
            end else begin
                special_result = {XLEN{1'b0}};
            end
        end
    end

    wire dividend_sign = word_i ? dividend_i[31] : dividend_i[XLEN-1];
    wire divisor_sign  = word_i ? divisor_i[31] : divisor_i[XLEN-1];
    wire start_result_neg = signed_op && ((div_op && (dividend_sign ^ divisor_sign)) ||
                                          (rem_op && dividend_sign));

    always @(posedge clk) begin
        if (!rst_n) begin
            result_o       <= `ZeroWord;
            busy_o         <= 1'b0;
            valid_o        <= 1'b0;
            dividend_mag_r <= {XLEN{1'b0}};
            divisor_mag_r  <= {(XLEN + 1){1'b0}};
            remainder_r    <= {(XLEN + 1){1'b0}};
            quotient_r     <= {XLEN{1'b0}};
            bit_idx_r      <= {IDX_WIDTH{1'b0}};
            result_neg_r   <= 1'b0;
            result_rem_r   <= 1'b0;
            result_word_r  <= 1'b0;
        end else if (start_i && !busy_o && (!valid_o || ctrl_ready_i)) begin
            valid_o <= 1'b0;
            if (special_case) begin
                result_o <= special_result;
                busy_o   <= 1'b0;
                valid_o  <= 1'b1;
            end else begin
                dividend_mag_r <= abs_operand(dividend_i, word_i, signed_op);
                divisor_mag_r  <= {1'b0, abs_operand(divisor_i, word_i, signed_op)};
                remainder_r    <= {(XLEN + 1){1'b0}};
                quotient_r     <= {XLEN{1'b0}};
                bit_idx_r      <= start_bit_idx(word_i);
                result_neg_r   <= start_result_neg;
                result_rem_r   <= rem_op;
                result_word_r  <= word_i;
                busy_o         <= 1'b1;
            end
        end else if (busy_o) begin
            remainder_r <= rem_after;
            quotient_r  <= quotient_after;
            if (bit_idx_r == {IDX_WIDTH{1'b0}}) begin
                result_o <= iter_result;
                busy_o   <= 1'b0;
                valid_o  <= 1'b1;
            end else begin
                bit_idx_r <= bit_idx_r - {{(IDX_WIDTH-1){1'b0}}, 1'b1};
            end
        end else if (valid_o && ctrl_ready_i) begin
            valid_o <= 1'b0;
        end
    end

endmodule
