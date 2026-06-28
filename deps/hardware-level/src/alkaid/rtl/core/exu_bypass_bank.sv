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

module exu_bypass_bank (
    input wire clk,

    input wire                        alu_write_en_i,
    input wire                        alu_write_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_write_data_i,
    input wire                        alu1_write_en_i,
    input wire                        alu1_write_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu1_write_data_i,
    input wire                        lsu_write_en_i,
    input wire [ `REG_DATA_WIDTH-1:0] lsu_write_data_i,
    input wire                        mul_write_en_i,
    input wire [ `REG_DATA_WIDTH-1:0] mul_write_data_i,

    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                         bypass_bank_op1_i,
    input wire                         bypass_bank_op2_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op2_i,
    input wire                         lane1_bypass_bank_op1_i,
    input wire                         lane1_bypass_bank_op2_i,

    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op2_o,
    output wire [ `REG_DATA_WIDTH-1:0] lane1_bypass_data_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] lane1_bypass_data_op2_o,
    output wire                        alu_bypass_bank_o,
    output wire                        alu1_bypass_bank_o,
    output wire                        lsu_bypass_bank_o,
    output wire                        mul_bypass_bank_o
);

    reg [`REG_DATA_WIDTH-1:0] alu_bank0;
    reg [`REG_DATA_WIDTH-1:0] alu_bank1;
    reg [`REG_DATA_WIDTH-1:0] lsu_bank0;
    reg [`REG_DATA_WIDTH-1:0] lsu_bank1;
    reg [`REG_DATA_WIDTH-1:0] mul_bank0;
    reg [`REG_DATA_WIDTH-1:0] mul_bank1;
    reg                       lsu_write_bank = 1'b0;
    reg                       mul_write_bank = 1'b0;

    assign alu_bypass_bank_o = alu_write_bank_i;
    assign alu1_bypass_bank_o = alu1_write_bank_i;
    assign lsu_bypass_bank_o = lsu_write_bank;
    assign mul_bypass_bank_o = mul_write_bank;

    always_ff @(posedge clk) begin
        if (lsu_write_en_i) begin
            lsu_write_bank <= ~lsu_write_bank;
        end
        if (mul_write_en_i) begin
            mul_write_bank <= ~mul_write_bank;
        end
    end

    always_ff @(posedge clk) begin
        if (alu_write_en_i) begin
            if (alu_write_bank_i) begin
                alu_bank1 <= alu_write_data_i;
            end else begin
                alu_bank0 <= alu_write_data_i;
            end
        end

        if (alu1_write_en_i) begin
            if (alu1_write_bank_i) begin
                alu_bank1 <= alu1_write_data_i;
            end else begin
                alu_bank0 <= alu1_write_data_i;
            end
        end

        if (lsu_write_en_i) begin
            if (lsu_write_bank) begin
                lsu_bank1 <= lsu_write_data_i;
            end else begin
                lsu_bank0 <= lsu_write_data_i;
            end
        end

        if (mul_write_en_i) begin
            if (mul_write_bank) begin
                mul_bank1 <= mul_write_data_i;
            end else begin
                mul_bank0 <= mul_write_data_i;
            end
        end
    end

    wire [`REG_DATA_WIDTH-1:0] alu_data_op1 =
        bypass_bank_op1_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] alu_data_op2 =
        bypass_bank_op2_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lsu_data_op1 =
        bypass_bank_op1_i ? lsu_bank1 : lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lsu_data_op2 =
        bypass_bank_op2_i ? lsu_bank1 : lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] mul_data_op1 =
        bypass_bank_op1_i ? mul_bank1 : mul_bank0;
    wire [`REG_DATA_WIDTH-1:0] mul_data_op2 =
        bypass_bank_op2_i ? mul_bank1 : mul_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_alu_data_op1 =
        lane1_bypass_bank_op1_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_alu_data_op2 =
        lane1_bypass_bank_op2_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_lsu_data_op1 =
        lane1_bypass_bank_op1_i ? lsu_bank1 : lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_lsu_data_op2 =
        lane1_bypass_bank_op2_i ? lsu_bank1 : lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_mul_data_op1 =
        lane1_bypass_bank_op1_i ? mul_bank1 : mul_bank0;
    wire [`REG_DATA_WIDTH-1:0] lane1_mul_data_op2 =
        lane1_bypass_bank_op2_i ? mul_bank1 : mul_bank0;

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire [`REG_DATA_WIDTH-1:0] src0_op1_data =
        bypass_src_op1_i[1] ? lsu_data_op1 : alu_data_op1;
    wire [`REG_DATA_WIDTH-1:0] src1_op1_data =
        bypass_src_op1_i[1] ? mul_data_op1 : alu_data_op1;
    wire [`REG_DATA_WIDTH-1:0] src0_op2_data =
        bypass_src_op2_i[1] ? lsu_data_op2 : alu_data_op2;
    wire [`REG_DATA_WIDTH-1:0] src1_op2_data =
        bypass_src_op2_i[1] ? mul_data_op2 : alu_data_op2;

    assign bypass_data_op1_o =
        bypass_src_op1_i[0] ? src1_op1_data : src0_op1_data;
    assign bypass_data_op2_o =
        bypass_src_op2_i[0] ? src1_op2_data : src0_op2_data;

    wire [`REG_DATA_WIDTH-1:0] lane1_src0_op1_data =
        lane1_bypass_src_op1_i[1] ? lane1_lsu_data_op1 : lane1_alu_data_op1;
    wire [`REG_DATA_WIDTH-1:0] lane1_src1_op1_data =
        lane1_bypass_src_op1_i[1] ? lane1_mul_data_op1 : lane1_alu_data_op1;
    wire [`REG_DATA_WIDTH-1:0] lane1_src0_op2_data =
        lane1_bypass_src_op2_i[1] ? lane1_lsu_data_op2 : lane1_alu_data_op2;
    wire [`REG_DATA_WIDTH-1:0] lane1_src1_op2_data =
        lane1_bypass_src_op2_i[1] ? lane1_mul_data_op2 : lane1_alu_data_op2;

    assign lane1_bypass_data_op1_o =
        lane1_bypass_src_op1_i[0] ? lane1_src1_op1_data : lane1_src0_op1_data;
    assign lane1_bypass_data_op2_o =
        lane1_bypass_src_op2_i[0] ? lane1_src1_op2_data : lane1_src0_op2_data;
`else
    assign bypass_data_op1_o =
        bypass_src_op1_i[1] ?
            (bypass_src_op1_i[0] ? mul_data_op1 : lsu_data_op1) :
            alu_data_op1;
    assign bypass_data_op2_o =
        bypass_src_op2_i[1] ?
            (bypass_src_op2_i[0] ? mul_data_op2 : lsu_data_op2) :
            alu_data_op2;
    assign lane1_bypass_data_op1_o =
        lane1_bypass_src_op1_i[1] ?
            (lane1_bypass_src_op1_i[0] ? lane1_mul_data_op1 : lane1_lsu_data_op1) :
            lane1_alu_data_op1;
    assign lane1_bypass_data_op2_o =
        lane1_bypass_src_op2_i[1] ?
            (lane1_bypass_src_op2_i[0] ? lane1_mul_data_op2 : lane1_lsu_data_op2) :
            lane1_alu_data_op2;
`endif

endmodule
