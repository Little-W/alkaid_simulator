`default_nettype none

`include "defines.svh"

module exu_bypass_bank_formal;
    reg clk;

    (* anyseq *) reg                         alu_write_en_i;
    (* anyseq *) reg                         alu_write_bank_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0]   alu_write_data_i;
    (* anyseq *) reg                         lsu_write_en_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0]   lsu_write_data_i;
    (* anyseq *) reg                         mul_write_en_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0]   mul_write_data_i;
    (* anyseq *) reg [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i;
    (* anyseq *) reg [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i;
    (* anyseq *) reg                         bypass_bank_op1_i;
    (* anyseq *) reg                         bypass_bank_op2_i;

    wire [`REG_DATA_WIDTH-1:0] legacy_bypass_data_op1_o;
    wire [`REG_DATA_WIDTH-1:0] legacy_bypass_data_op2_o;
    wire                       legacy_alu_bypass_bank_o;
    wire [`REG_DATA_WIDTH-1:0] assoc_bypass_data_op1_o;
    wire [`REG_DATA_WIDTH-1:0] assoc_bypass_data_op2_o;
    wire                       assoc_alu_bypass_bank_o;

    exu_bypass_bank #(
        .ENABLE_MISALIGNED_DATA  (1'b0),
        .USE_ASSOC_BYPASS_SELECT (1'b0)
    ) legacy_dut (
        .clk                (clk),
        .alu_write_en_i     (alu_write_en_i),
        .alu_write_bank_i   (alu_write_bank_i),
        .alu_write_data_i   (alu_write_data_i),
        .lsu_write_en_i     (lsu_write_en_i),
        .lsu_write_data_i   (lsu_write_data_i),
        .mul_write_en_i     (mul_write_en_i),
        .mul_write_data_i   (mul_write_data_i),
        .bypass_src_op1_i   (bypass_src_op1_i),
        .bypass_src_op2_i   (bypass_src_op2_i),
        .bypass_bank_op1_i  (bypass_bank_op1_i),
        .bypass_bank_op2_i  (bypass_bank_op2_i),
        .bypass_data_op1_o  (legacy_bypass_data_op1_o),
        .bypass_data_op2_o  (legacy_bypass_data_op2_o),
        .alu_bypass_bank_o  (legacy_alu_bypass_bank_o)
    );

    exu_bypass_bank #(
        .ENABLE_MISALIGNED_DATA  (1'b1),
        .USE_ASSOC_BYPASS_SELECT (1'b1)
    ) assoc_dut (
        .clk                (clk),
        .alu_write_en_i     (alu_write_en_i),
        .alu_write_bank_i   (alu_write_bank_i),
        .alu_write_data_i   (alu_write_data_i),
        .lsu_write_en_i     (lsu_write_en_i),
        .lsu_write_data_i   (lsu_write_data_i),
        .mul_write_en_i     (mul_write_en_i),
        .mul_write_data_i   (mul_write_data_i),
        .bypass_src_op1_i   (bypass_src_op1_i),
        .bypass_src_op2_i   (bypass_src_op2_i),
        .bypass_bank_op1_i  (bypass_bank_op1_i),
        .bypass_bank_op2_i  (bypass_bank_op2_i),
        .bypass_data_op1_o  (assoc_bypass_data_op1_o),
        .bypass_data_op2_o  (assoc_bypass_data_op2_o),
        .alu_bypass_bank_o  (assoc_alu_bypass_bank_o)
    );

    always @(posedge clk) begin
        assert(legacy_alu_bypass_bank_o == alu_write_bank_i);
        assert(assoc_alu_bypass_bank_o == alu_write_bank_i);

        cover(alu_write_en_i && !alu_write_bank_i);
        cover(alu_write_en_i && alu_write_bank_i);
        cover(lsu_write_en_i);
        cover(mul_write_en_i);
        cover(bypass_src_op1_i == `BYPASS_SRC_ALU);
        cover(bypass_src_op1_i == `BYPASS_SRC_LSU);
        cover(bypass_src_op1_i == `BYPASS_SRC_MUL);
        cover(bypass_src_op2_i == `BYPASS_SRC_ALU);
        cover(bypass_src_op2_i == `BYPASS_SRC_LSU);
        cover(bypass_src_op2_i == `BYPASS_SRC_MUL);
    end
endmodule

`default_nettype wire

