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

    input wire [ `REG_DATA_WIDTH-1:0] branch_raw_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] branch_raw_op2_i,

    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] bypass_data_op2_o,
    output wire                        branch_compare_eq_o,
    output wire                        branch_compare_lt_signed_o,
    output wire                        branch_compare_lt_unsigned_o,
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

    // Keep the conditional-branch compare cone at the bank boundary.  The
    // shared bypass outputs below also feed ALU, MUL and store data paths; using
    // those buses for branch resolution makes their mux nodes both physically
    // remote and high fanout.  These branch-only selects read the same bank Qs
    // and fall back to the dispatch payload whenever no bypass source is
    // selected.  No state or extra branch latency is introduced.
    wire [`REG_DATA_WIDTH-1:0] branch_alu_data_op1 =
        bypass_bank_op1_i ? alu_bank1 : alu_bank0;
    wire [`REG_DATA_WIDTH-1:0] branch_alu_data_op2 =
        bypass_bank_op2_i ? alu_bank1 : alu_bank0;
    // HDU deliberately stalls MUL-to-branch dependencies until writeback, so
    // valid branch sources are NONE, ALU or LSU.  Keep mul_bank0 off this
    // redirect cone while leaving the shared ALU/MUL/store bypass protocol
    // below unchanged.
    wire [`REG_DATA_WIDTH-1:0] branch_bypass_data_op1 =
        bypass_src_op1_i[1] ? lsu_bank0 : branch_alu_data_op1;
    wire [`REG_DATA_WIDTH-1:0] branch_bypass_data_op2 =
        bypass_src_op2_i[1] ? lsu_bank0 : branch_alu_data_op2;
    wire [`REG_DATA_WIDTH-1:0] branch_compare_op1 =
        (|bypass_src_op1_i) ? branch_bypass_data_op1 : branch_raw_op1_i;
    wire [`REG_DATA_WIDTH-1:0] branch_compare_op2 =
        (|bypass_src_op2_i) ? branch_bypass_data_op2 : branch_raw_op2_i;

    // Keep equality independent of the ordered-compare subtract carry chain.
    // Direct XOR reduction avoids making BEQ/BNE wait for carry propagation
    // before the zero detect, while the subtract still supplies both LT forms.
    wire [`REG_DATA_WIDTH:0] branch_compare_sub =
        {1'b0, branch_compare_op1} - {1'b0, branch_compare_op2};
    wire branch_compare_signs_differ =
        branch_compare_op1[`REG_DATA_WIDTH-1] ^
        branch_compare_op2[`REG_DATA_WIDTH-1];
    assign branch_compare_eq_o =
        ~|(branch_compare_op1 ^ branch_compare_op2);
    assign branch_compare_lt_signed_o =
        branch_compare_signs_differ ?
            branch_compare_op1[`REG_DATA_WIDTH-1] :
            branch_compare_sub[`REG_DATA_WIDTH-1];
    assign branch_compare_lt_unsigned_o =
        branch_compare_sub[`REG_DATA_WIDTH];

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

endmodule
