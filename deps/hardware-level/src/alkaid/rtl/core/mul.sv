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

// Multiplier with RV32/RV64 semantics. The interface keeps the old
// valid/ready handshake so the surrounding pipeline does not need to change.
module mul (
    input wire clk,
    input wire rst_n,

    input wire [`REG_DATA_WIDTH-1:0] multiplicand_i,
    input wire [`REG_DATA_WIDTH-1:0] multiplier_i,
    input wire                       valid_in,
    input wire                       ctrl_ready_i,
    input wire [3:0]                 op_i,
    input wire                       word_i,
    input wire [`REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    output reg [`REG_DATA_WIDTH-1:0] result_o,
    output reg                       valid_o,
    output reg [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output reg [`COMMIT_ID_WIDTH-1:0] commit_id_o
);

    localparam int XLEN = `REG_DATA_WIDTH;
    localparam int DOUBLE_XLEN = 2 * XLEN;

    function automatic [XLEN-1:0] sext32(input [31:0] value);
        begin
            sext32 = {{(XLEN-32){value[31]}}, value};
        end
    endfunction

    wire [31:0] multiplicand_w = multiplicand_i[31:0];
    wire [31:0] multiplier_w   = multiplier_i[31:0];
    wire [63:0] product_w      = multiplicand_w * multiplier_w;

    wire signed [DOUBLE_XLEN-1:0] multiplicand_ss =
        $signed({{XLEN{multiplicand_i[XLEN-1]}}, multiplicand_i});
    wire signed [DOUBLE_XLEN-1:0] multiplier_ss =
        $signed({{XLEN{multiplier_i[XLEN-1]}}, multiplier_i});
    wire signed [DOUBLE_XLEN-1:0] multiplicand_su =
        $signed({{XLEN{multiplicand_i[XLEN-1]}}, multiplicand_i});
    wire signed [DOUBLE_XLEN-1:0] multiplier_su =
        $signed({{XLEN{1'b0}}, multiplier_i});
    wire [DOUBLE_XLEN-1:0] multiplicand_uu = {{XLEN{1'b0}}, multiplicand_i};
    wire [DOUBLE_XLEN-1:0] multiplier_uu   = {{XLEN{1'b0}}, multiplier_i};

    wire signed [DOUBLE_XLEN-1:0] product_ss = multiplicand_ss * multiplier_ss;
    wire signed [DOUBLE_XLEN-1:0] product_su = multiplicand_su * multiplier_su;
    wire [DOUBLE_XLEN-1:0] product_uu        = multiplicand_uu * multiplier_uu;

    reg [`REG_DATA_WIDTH-1:0] result_nxt;
    always @(*) begin
        if (word_i) begin
            result_nxt = sext32(product_w[31:0]);
        end else begin
            case (op_i)
                4'b0001: result_nxt = product_uu[XLEN-1:0];  // MUL
                4'b0010: result_nxt = product_ss[DOUBLE_XLEN-1:XLEN];  // MULH
                4'b0100: result_nxt = product_su[DOUBLE_XLEN-1:XLEN];  // MULHSU
                4'b1000: result_nxt = product_uu[DOUBLE_XLEN-1:XLEN];  // MULHU
                default: result_nxt = `ZeroWord;
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            result_o    <= `ZeroWord;
            valid_o     <= 1'b0;
            reg_waddr_o <= {`REG_ADDR_WIDTH{1'b0}};
            commit_id_o <= {`COMMIT_ID_WIDTH{1'b0}};
        end else if (ctrl_ready_i) begin
            result_o    <= result_nxt;
            valid_o     <= valid_in;
            reg_waddr_o <= reg_waddr_i;
            commit_id_o <= commit_id_i;
        end
    end

endmodule
