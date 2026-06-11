/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_dual_decode (
    input wire rst_n,

    input wire inst_valid0_i,
    input wire [`INST_DATA_WIDTH-1:0] inst0_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc0_i,
    input wire pred_branch0_i,
    output wire uop_valid0_o,
    output wire unsupported0_o,
    output wire [`INST_ADDR_WIDTH-1:0] uop_pc0_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_src1_arch0_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_src2_arch0_o,
    output wire uop_src1_used0_o,
    output wire uop_src2_used0_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_dst_arch0_o,
    output wire uop_dst_we0_o,
    output wire [`REG_DATA_WIDTH-1:0] uop_imm0_o,
    output wire uop_op1_pc0_o,
    output wire uop_op2_imm0_o,
    output wire [`ALU_OP_WIDTH-1:0] uop_alu_op0_o,
    output wire [3:0] uop_mul_op0_o,
    output wire [4:0] uop_load_op0_o,
    output wire [2:0] uop_store_op0_o,
    output wire [5:0] uop_branch_op0_o,
    output wire uop_control_flow0_o,
    output wire [`INST_ADDR_WIDTH-1:0] uop_next_pc0_o,

    input wire inst_valid1_i,
    input wire [`INST_DATA_WIDTH-1:0] inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc1_i,
    input wire pred_branch1_i,
    output wire uop_valid1_o,
    output wire unsupported1_o,
    output wire [`INST_ADDR_WIDTH-1:0] uop_pc1_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_src1_arch1_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_src2_arch1_o,
    output wire uop_src1_used1_o,
    output wire uop_src2_used1_o,
    output wire [`REG_ADDR_WIDTH-1:0] uop_dst_arch1_o,
    output wire uop_dst_we1_o,
    output wire [`REG_DATA_WIDTH-1:0] uop_imm1_o,
    output wire uop_op1_pc1_o,
    output wire uop_op2_imm1_o,
    output wire [`ALU_OP_WIDTH-1:0] uop_alu_op1_o,
    output wire [3:0] uop_mul_op1_o,
    output wire [4:0] uop_load_op1_o,
    output wire [2:0] uop_store_op1_o,
    output wire [5:0] uop_branch_op1_o,
    output wire uop_control_flow1_o,
    output wire [`INST_ADDR_WIDTH-1:0] uop_next_pc1_o
);

    /* verilator lint_off UNUSEDSIGNAL */
    wire [`DECINFO_WIDTH-1:0] dec_info0;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info0;
    wire illegal0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`DECINFO_WIDTH-1:0] dec_info1;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info1;
    wire illegal1;
    wire [`REG_DATA_WIDTH-1:0] dec_imm0;
    wire [`REG_DATA_WIDTH-1:0] dec_imm1;

    /* verilator lint_off UNUSEDSIGNAL */
    wire [`BUS_ADDR_WIDTH-1:0] unused_csr_raddr0;
    wire unused_csr_we0;
    wire [`BUS_ADDR_WIDTH-1:0] unused_csr_waddr0;
    wire [`BUS_ADDR_WIDTH-1:0] unused_csr_raddr1;
    wire unused_csr_we1;
    wire [`BUS_ADDR_WIDTH-1:0] unused_csr_waddr1;
    /* verilator lint_on UNUSEDSIGNAL */

    idu_decode u_decode0 (
        .rst_n(rst_n),
        .inst_i(inst0_i),
        .inst_addr_i(pc0_i),
        .inst_valid_i(inst_valid0_i),
        .reg1_raddr_o(uop_src1_arch0_o),
        .reg2_raddr_o(uop_src2_arch0_o),
        .rs1_re_o(uop_src1_used0_o),
        .rs2_re_o(uop_src2_used0_o),
        .csr_raddr_o(unused_csr_raddr0),
        .dec_imm_o(dec_imm0),
        .dec_info_bus_o(dec_info0),
        .inst_addr_o(uop_pc0_o),
        .reg_we_o(uop_dst_we0_o),
        .reg_waddr_o(uop_dst_arch0_o),
        .csr_we_o(unused_csr_we0),
        .csr_waddr_o(unused_csr_waddr0),
        .illegal_inst_o(illegal0),
        .ex_info_bus_o(ex_info0)
    );

    idu_decode u_decode1 (
        .rst_n(rst_n),
        .inst_i(inst1_i),
        .inst_addr_i(pc1_i),
        .inst_valid_i(inst_valid1_i),
        .reg1_raddr_o(uop_src1_arch1_o),
        .reg2_raddr_o(uop_src2_arch1_o),
        .rs1_re_o(uop_src1_used1_o),
        .rs2_re_o(uop_src2_used1_o),
        .csr_raddr_o(unused_csr_raddr1),
        .dec_imm_o(dec_imm1),
        .dec_info_bus_o(dec_info1),
        .inst_addr_o(uop_pc1_o),
        .reg_we_o(uop_dst_we1_o),
        .reg_waddr_o(uop_dst_arch1_o),
        .csr_we_o(unused_csr_we1),
        .csr_waddr_o(unused_csr_waddr1),
        .illegal_inst_o(illegal1),
        .ex_info_bus_o(ex_info1)
    );

    wire nop0 = (inst0_i == `INST_NOP);
    wire nop1 = (inst1_i == `INST_NOP);
    wire mul0 = (ex_info0 == `EX_INFO_MUL);
    wire mul1 = (ex_info1 == `EX_INFO_MUL);
    wire load0 = (inst0_i[6:0] == `INST_TYPE_L) &&
                 ((inst0_i[14:12] == `INST_LB) ||
                  (inst0_i[14:12] == `INST_LH) ||
                  (inst0_i[14:12] == `INST_LW) ||
                  (inst0_i[14:12] == `INST_LBU) ||
                  (inst0_i[14:12] == `INST_LHU));
    wire load1 = (inst1_i[6:0] == `INST_TYPE_L) &&
                 ((inst1_i[14:12] == `INST_LB) ||
                  (inst1_i[14:12] == `INST_LH) ||
                  (inst1_i[14:12] == `INST_LW) ||
                  (inst1_i[14:12] == `INST_LBU) ||
                  (inst1_i[14:12] == `INST_LHU));
    wire store0 = (inst0_i[6:0] == `INST_TYPE_S) &&
                  ((inst0_i[14:12] == `INST_SB) ||
                   (inst0_i[14:12] == `INST_SH) ||
                   (inst0_i[14:12] == `INST_SW));
    wire store1 = (inst1_i[6:0] == `INST_TYPE_S) &&
                  ((inst1_i[14:12] == `INST_SB) ||
                   (inst1_i[14:12] == `INST_SH) ||
                   (inst1_i[14:12] == `INST_SW));
    wire jal0 = (inst0_i[6:0] == `INST_JAL);
    wire jal1 = (inst1_i[6:0] == `INST_JAL);
    wire branch0 = (inst0_i[6:0] == `INST_TYPE_B) &&
                   ((inst0_i[14:12] == `INST_BEQ) ||
                    (inst0_i[14:12] == `INST_BNE) ||
                    (inst0_i[14:12] == `INST_BLT) ||
                    (inst0_i[14:12] == `INST_BGE) ||
                    (inst0_i[14:12] == `INST_BLTU) ||
                    (inst0_i[14:12] == `INST_BGEU));
    wire branch1 = (inst1_i[6:0] == `INST_TYPE_B) &&
                   ((inst1_i[14:12] == `INST_BEQ) ||
                    (inst1_i[14:12] == `INST_BNE) ||
                    (inst1_i[14:12] == `INST_BLT) ||
                    (inst1_i[14:12] == `INST_BGE) ||
                    (inst1_i[14:12] == `INST_BLTU) ||
                    (inst1_i[14:12] == `INST_BGEU));
    wire [`INST_ADDR_WIDTH-1:0] jal_target0 = pc0_i + dec_imm0;
    wire [`INST_ADDR_WIDTH-1:0] jal_target1 = pc1_i + dec_imm1;
    wire [`INST_ADDR_WIDTH-1:0] branch_target0 = pc0_i + dec_imm0;
    wire [`INST_ADDR_WIDTH-1:0] branch_target1 = pc1_i + dec_imm1;
    wire aligned_jal0 = jal0 && (jal_target0[1:0] == 0);
    wire aligned_jal1 = jal1 && (jal_target1[1:0] == 0);
    wire aligned_branch0 = branch0 && (branch_target0[1:0] == 0);
    wire aligned_branch1 = branch1 && (branch_target1[1:0] == 0);
    wire supported0 = (ex_info0 == `EX_INFO_ALU) || mul0 || load0 || store0 ||
                      aligned_jal0 || aligned_branch0 || nop0;
    wire supported1 = (ex_info1 == `EX_INFO_ALU) || mul1 || load1 || store1 ||
                      aligned_jal1 || aligned_branch1 || nop1;

    assign unsupported0_o = inst_valid0_i && (illegal0 || !supported0);
    assign unsupported1_o = inst_valid1_i && (illegal1 || !supported1);
    assign uop_valid0_o = inst_valid0_i && supported0 && !illegal0;
    assign uop_valid1_o = inst_valid1_i && supported1 && !illegal1;

    assign uop_imm0_o = aligned_jal0 ? 32'd4 : dec_imm0;
    assign uop_imm1_o = aligned_jal1 ? 32'd4 : dec_imm1;
    assign uop_op1_pc0_o = aligned_jal0 ||
                           (!nop0 && dec_info0[`DECINFO_ALU_OP1PC]);
    assign uop_op2_imm0_o = aligned_jal0 ||
                            (!nop0 && dec_info0[`DECINFO_ALU_OP2IMM]);
    assign uop_op1_pc1_o = aligned_jal1 ||
                           (!nop1 && dec_info1[`DECINFO_ALU_OP1PC]);
    assign uop_op2_imm1_o = aligned_jal1 ||
                            (!nop1 && dec_info1[`DECINFO_ALU_OP2IMM]);
    assign uop_control_flow0_o = aligned_jal0 || aligned_branch0;
    assign uop_control_flow1_o = aligned_jal1 || aligned_branch1;
    assign uop_next_pc0_o = aligned_jal0 ? jal_target0 :
                            (aligned_branch0 && pred_branch0_i) ?
                            branch_target0 : (pc0_i + 4);
    assign uop_next_pc1_o = aligned_jal1 ? jal_target1 :
                            (aligned_branch1 && pred_branch1_i) ?
                            branch_target1 : (pc1_i + 4);

    assign uop_branch_op0_o = !aligned_branch0 ? 6'b0 :
        (inst0_i[14:12] == `INST_BEQ)  ? 6'b000001 :
        (inst0_i[14:12] == `INST_BNE)  ? 6'b000010 :
        (inst0_i[14:12] == `INST_BLT)  ? 6'b000100 :
        (inst0_i[14:12] == `INST_BGE)  ? 6'b001000 :
        (inst0_i[14:12] == `INST_BLTU) ? 6'b010000 :
                                         6'b100000;
    assign uop_branch_op1_o = !aligned_branch1 ? 6'b0 :
        (inst1_i[14:12] == `INST_BEQ)  ? 6'b000001 :
        (inst1_i[14:12] == `INST_BNE)  ? 6'b000010 :
        (inst1_i[14:12] == `INST_BLT)  ? 6'b000100 :
        (inst1_i[14:12] == `INST_BGE)  ? 6'b001000 :
        (inst1_i[14:12] == `INST_BLTU) ? 6'b010000 :
                                         6'b100000;

    assign uop_mul_op0_o = mul0 ? {
        dec_info0[`DECINFO_MULDIV_MULHU],
        dec_info0[`DECINFO_MULDIV_MULHSU],
        dec_info0[`DECINFO_MULDIV_MULH],
        dec_info0[`DECINFO_MULDIV_MUL]
    } : 4'b0;
    assign uop_mul_op1_o = mul1 ? {
        dec_info1[`DECINFO_MULDIV_MULHU],
        dec_info1[`DECINFO_MULDIV_MULHSU],
        dec_info1[`DECINFO_MULDIV_MULH],
        dec_info1[`DECINFO_MULDIV_MUL]
    } : 4'b0;

    assign uop_load_op0_o = !load0 ? 5'b0 :
        (inst0_i[14:12] == `INST_LB)  ? 5'b00001 :
        (inst0_i[14:12] == `INST_LH)  ? 5'b00010 :
        (inst0_i[14:12] == `INST_LW)  ? 5'b00100 :
        (inst0_i[14:12] == `INST_LBU) ? 5'b01000 :
                                        5'b10000;
    assign uop_load_op1_o = !load1 ? 5'b0 :
        (inst1_i[14:12] == `INST_LB)  ? 5'b00001 :
        (inst1_i[14:12] == `INST_LH)  ? 5'b00010 :
        (inst1_i[14:12] == `INST_LW)  ? 5'b00100 :
        (inst1_i[14:12] == `INST_LBU) ? 5'b01000 :
                                        5'b10000;

    assign uop_store_op0_o = !store0 ? 3'b0 :
        (inst0_i[14:12] == `INST_SB) ? 3'b001 :
        (inst0_i[14:12] == `INST_SH) ? 3'b010 :
                                       3'b100;
    assign uop_store_op1_o = !store1 ? 3'b0 :
        (inst1_i[14:12] == `INST_SB) ? 3'b001 :
        (inst1_i[14:12] == `INST_SH) ? 3'b010 :
                                       3'b100;

    assign uop_alu_op0_o = (nop0 || mul0 || load0 || store0 || aligned_jal0 ||
                             aligned_branch0) ?
        {{(`ALU_OP_WIDTH-1){1'b0}}, 1'b1} : {
        1'b0,
        dec_info0[`DECINFO_ALU_AUIPC],
        dec_info0[`DECINFO_ALU_LUI],
        dec_info0[`DECINFO_ALU_AND],
        dec_info0[`DECINFO_ALU_OR],
        dec_info0[`DECINFO_ALU_SRA],
        dec_info0[`DECINFO_ALU_SRL],
        dec_info0[`DECINFO_ALU_XOR],
        dec_info0[`DECINFO_ALU_SLTU],
        dec_info0[`DECINFO_ALU_SLT],
        dec_info0[`DECINFO_ALU_SLL],
        dec_info0[`DECINFO_ALU_SUB],
        dec_info0[`DECINFO_ALU_ADD]
    };

    assign uop_alu_op1_o = (nop1 || mul1 || load1 || store1 || aligned_jal1 ||
                             aligned_branch1) ?
        {{(`ALU_OP_WIDTH-1){1'b0}}, 1'b1} : {
        1'b0,
        dec_info1[`DECINFO_ALU_AUIPC],
        dec_info1[`DECINFO_ALU_LUI],
        dec_info1[`DECINFO_ALU_AND],
        dec_info1[`DECINFO_ALU_OR],
        dec_info1[`DECINFO_ALU_SRA],
        dec_info1[`DECINFO_ALU_SRL],
        dec_info1[`DECINFO_ALU_XOR],
        dec_info1[`DECINFO_ALU_SLTU],
        dec_info1[`DECINFO_ALU_SLT],
        dec_info1[`DECINFO_ALU_SLL],
        dec_info1[`DECINFO_ALU_SUB],
        dec_info1[`DECINFO_ALU_ADD]
    };

endmodule
