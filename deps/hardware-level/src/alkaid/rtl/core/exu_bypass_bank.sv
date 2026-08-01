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

module exu_bypass_bank #(
    parameter bit ENABLE_MISALIGNED_DATA     = 1'b0,
    parameter bit USE_ASSOC_BYPASS_SELECT    = ENABLE_MISALIGNED_DATA
) (
    input wire clk,

    input wire                        alu_write_en_i,
    input wire                        alu_write_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_write_data_i,
    input wire                        lsu_write_en_i,
    input wire [ `REG_DATA_WIDTH-1:0] lsu_write_data_i,
    input wire                        mul_write_en_i,
    input wire [ `REG_DATA_WIDTH-1:0] mul_write_data_i,

    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                         bypass_bank_op1_i,
    input wire                         bypass_bank_op2_i,

    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op2_o,
    output wire                        alu_bypass_bank_o
);

    reg [`REG_DATA_WIDTH-1:0] alu_bank0;
    reg [`REG_DATA_WIDTH-1:0] alu_bank1;
    reg [`REG_DATA_WIDTH-1:0] lsu_bank0;
    reg [`REG_DATA_WIDTH-1:0] mul_bank0;

    assign alu_bypass_bank_o = alu_write_bank_i;

    always_ff @(posedge clk) begin
        if (alu_write_en_i) begin
            if (alu_write_bank_i) begin
                alu_bank1 <= alu_write_data_i;
            end else begin
                alu_bank0 <= alu_write_data_i;
            end
        end

        if (lsu_write_en_i) begin
            lsu_bank0 <= lsu_write_data_i;
        end

        if (mul_write_en_i) begin
            mul_bank0 <= mul_write_data_i;
        end
    end

    wire [`REG_DATA_WIDTH-1:0] alu_data_op1 =
        bypass_bank_op1_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] alu_data_op2 =
        bypass_bank_op2_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lsu_data_op1 = lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] lsu_data_op2 = lsu_bank0;
    wire [`REG_DATA_WIDTH-1:0] mul_data_op1 = mul_bank0;
    wire [`REG_DATA_WIDTH-1:0] mul_data_op2 = mul_bank0;

    generate
        if (USE_ASSOC_BYPASS_SELECT) begin : gen_assoc_bypass_select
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
        end else begin : gen_legacy_bypass_select
            assign bypass_data_op1_o =
                bypass_src_op1_i[1] ?
                    (bypass_src_op1_i[0] ? mul_data_op1 : lsu_data_op1) :
                    alu_data_op1;
            assign bypass_data_op2_o =
                bypass_src_op2_i[1] ?
                    (bypass_src_op2_i[0] ? mul_data_op2 : lsu_data_op2) :
                    alu_data_op2;
        end
    endgenerate


`ifdef FORMAL
    reg [`REG_DATA_WIDTH-1:0] formal_alu0_shadow;
    reg [`REG_DATA_WIDTH-1:0] formal_alu1_shadow;
    reg [`REG_DATA_WIDTH-1:0] formal_lsu_shadow;
    reg [`REG_DATA_WIDTH-1:0] formal_mul_shadow;
    reg                       formal_alu0_valid = 1'b0;
    reg                       formal_alu1_valid = 1'b0;
    reg                       formal_lsu_valid  = 1'b0;
    reg                       formal_mul_valid  = 1'b0;

    wire formal_op1_selects_lsu = (bypass_src_op1_i == `BYPASS_SRC_LSU);
    wire formal_op1_selects_mul = (bypass_src_op1_i == `BYPASS_SRC_MUL);
    wire formal_op2_selects_lsu = (bypass_src_op2_i == `BYPASS_SRC_LSU);
    wire formal_op2_selects_mul = (bypass_src_op2_i == `BYPASS_SRC_MUL);

    wire [`REG_DATA_WIDTH-1:0] formal_op1_alu_shadow =
        bypass_bank_op1_i ? formal_alu1_shadow : formal_alu0_shadow;
    wire [`REG_DATA_WIDTH-1:0] formal_op2_alu_shadow =
        bypass_bank_op2_i ? formal_alu1_shadow : formal_alu0_shadow;
    wire formal_op1_alu_valid =
        bypass_bank_op1_i ? formal_alu1_valid : formal_alu0_valid;
    wire formal_op2_alu_valid =
        bypass_bank_op2_i ? formal_alu1_valid : formal_alu0_valid;

    wire [`REG_DATA_WIDTH-1:0] formal_op1_expected =
        formal_op1_selects_lsu ? formal_lsu_shadow :
        formal_op1_selects_mul ? formal_mul_shadow :
        formal_op1_alu_shadow;
    wire [`REG_DATA_WIDTH-1:0] formal_op2_expected =
        formal_op2_selects_lsu ? formal_lsu_shadow :
        formal_op2_selects_mul ? formal_mul_shadow :
        formal_op2_alu_shadow;
    wire formal_op1_expected_valid =
        formal_op1_selects_lsu ? formal_lsu_valid :
        formal_op1_selects_mul ? formal_mul_valid :
        formal_op1_alu_valid;
    wire formal_op2_expected_valid =
        formal_op2_selects_lsu ? formal_lsu_valid :
        formal_op2_selects_mul ? formal_mul_valid :
        formal_op2_alu_valid;

    always_ff @(posedge clk) begin
        assert(alu_bypass_bank_o == alu_write_bank_i);

        if (formal_alu0_valid) begin
            assert(alu_bank0 == formal_alu0_shadow);
        end
        if (formal_alu1_valid) begin
            assert(alu_bank1 == formal_alu1_shadow);
        end
        if (formal_lsu_valid) begin
            assert(lsu_bank0 == formal_lsu_shadow);
        end
        if (formal_mul_valid) begin
            assert(mul_bank0 == formal_mul_shadow);
        end

        if (formal_op1_expected_valid) begin
            assert(bypass_data_op1_o == formal_op1_expected);
        end
        if (formal_op2_expected_valid) begin
            assert(bypass_data_op2_o == formal_op2_expected);
        end

        cover(formal_alu0_valid && formal_alu1_valid &&
              formal_lsu_valid && formal_mul_valid);
        cover(formal_op1_expected_valid && (bypass_src_op1_i == `BYPASS_SRC_ALU));
        cover(formal_op1_expected_valid && (bypass_src_op1_i == `BYPASS_SRC_LSU));
        cover(formal_op1_expected_valid && (bypass_src_op1_i == `BYPASS_SRC_MUL));
        cover(formal_op2_expected_valid && (bypass_src_op2_i == `BYPASS_SRC_ALU));
        cover(formal_op2_expected_valid && (bypass_src_op2_i == `BYPASS_SRC_LSU));
        cover(formal_op2_expected_valid && (bypass_src_op2_i == `BYPASS_SRC_MUL));

        if (alu_write_en_i) begin
            if (alu_write_bank_i) begin
                formal_alu1_shadow <= alu_write_data_i;
                formal_alu1_valid <= 1'b1;
            end else begin
                formal_alu0_shadow <= alu_write_data_i;
                formal_alu0_valid <= 1'b1;
            end
        end

        if (lsu_write_en_i) begin
            formal_lsu_shadow <= lsu_write_data_i;
            formal_lsu_valid <= 1'b1;
        end

        if (mul_write_en_i) begin
            formal_mul_shadow <= mul_write_data_i;
            formal_mul_valid <= 1'b1;
        end
    end
`endif

endmodule
