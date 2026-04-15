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

    function automatic [XLEN-1:0] sext32(input [31:0] value);
        begin
            sext32 = {{(XLEN-32){value[31]}}, value};
        end
    endfunction

    wire signed [XLEN-1:0] dividend_s = $signed(dividend_i);
    wire signed [XLEN-1:0] divisor_s  = $signed(divisor_i);
    wire signed [31:0] dividend_sw = $signed(dividend_i[31:0]);
    wire signed [31:0] divisor_sw  = $signed(divisor_i[31:0]);
    wire [31:0] dividend_w = dividend_i[31:0];
    wire [31:0] divisor_w  = divisor_i[31:0];

    wire signed_div = op_i[0];
    wire unsigned_div = op_i[1];
    wire signed_rem = op_i[2];
    wire unsigned_rem = op_i[3];

    wire signed_overflow =
        (dividend_i == {1'b1, {(XLEN-1){1'b0}}}) && (divisor_i == {XLEN{1'b1}});
    wire signed_overflow_w = (dividend_w == 32'h8000_0000) && (divisor_w == 32'hffff_ffff);

    reg [`REG_DATA_WIDTH-1:0] result_nxt;
    always @(*) begin
        result_nxt = `ZeroWord;

        if (word_i) begin
            if (signed_div) begin
                if (divisor_w == 32'b0) begin
                    result_nxt = sext32(32'hffff_ffff);
                end else if (signed_overflow_w) begin
                    result_nxt = sext32(32'h8000_0000);
                end else begin
                    result_nxt = sext32(dividend_sw / divisor_sw);
                end
            end else if (unsigned_div) begin
                if (divisor_w == 32'b0) begin
                    result_nxt = sext32(32'hffff_ffff);
                end else begin
                    result_nxt = sext32(dividend_w / divisor_w);
                end
            end else if (signed_rem) begin
                if (divisor_w == 32'b0) begin
                    result_nxt = sext32(dividend_w);
                end else if (signed_overflow_w) begin
                    result_nxt = `ZeroWord;
                end else begin
                    result_nxt = sext32(dividend_sw % divisor_sw);
                end
            end else if (unsigned_rem) begin
                if (divisor_w == 32'b0) begin
                    result_nxt = sext32(dividend_w);
                end else begin
                    result_nxt = sext32(dividend_w % divisor_w);
                end
            end
        end else begin
            if (signed_div) begin
                if (divisor_i == `ZeroWord) begin
                    result_nxt = {XLEN{1'b1}};
                end else if (signed_overflow) begin
                    result_nxt = {1'b1, {(XLEN-1){1'b0}}};
                end else begin
                    result_nxt = dividend_s / divisor_s;
                end
            end else if (unsigned_div) begin
                if (divisor_i == `ZeroWord) begin
                    result_nxt = {XLEN{1'b1}};
                end else begin
                    result_nxt = dividend_i / divisor_i;
                end
            end else if (signed_rem) begin
                if (divisor_i == `ZeroWord) begin
                    result_nxt = dividend_i;
                end else if (signed_overflow) begin
                    result_nxt = `ZeroWord;
                end else begin
                    result_nxt = dividend_s % divisor_s;
                end
            end else if (unsigned_rem) begin
                if (divisor_i == `ZeroWord) begin
                    result_nxt = dividend_i;
                end else begin
                    result_nxt = dividend_i % divisor_i;
                end
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            result_o <= `ZeroWord;
            busy_o   <= 1'b0;
            valid_o  <= 1'b0;
        end else if (ctrl_ready_i) begin
            result_o <= result_nxt;
            valid_o  <= start_i;
            busy_o   <= 1'b0;
        end
    end

endmodule
