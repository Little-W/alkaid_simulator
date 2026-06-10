/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_alu (
    input wire [`REG_DATA_WIDTH-1:0] src1_i,
    input wire [`REG_DATA_WIDTH-1:0] src2_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire [`REG_DATA_WIDTH-1:0] imm_i,
    input wire op1_pc_i,
    input wire op2_imm_i,
    input wire [`ALU_OP_WIDTH-1:0] op_i,
    output reg [`REG_DATA_WIDTH-1:0] result_o
);

    wire [`REG_DATA_WIDTH-1:0] op1 = op1_pc_i ? pc_i : src1_i;
    wire [`REG_DATA_WIDTH-1:0] op2 = op2_imm_i ? imm_i : src2_i;

    always @(*) begin
        result_o = {`REG_DATA_WIDTH{1'b0}};
        case (1'b1)
            op_i[`ALU_OP_ADD]:   result_o = op1 + op2;
            op_i[`ALU_OP_SUB]:   result_o = op1 - op2;
            op_i[`ALU_OP_SLL]:   result_o = op1 << op2[4:0];
            op_i[`ALU_OP_SLT]:   result_o = {{31{1'b0}},
                                             ($signed(op1) < $signed(op2))};
            op_i[`ALU_OP_SLTU]:  result_o = {{31{1'b0}}, (op1 < op2)};
            op_i[`ALU_OP_XOR]:   result_o = op1 ^ op2;
            op_i[`ALU_OP_SRL]:   result_o = op1 >> op2[4:0];
            op_i[`ALU_OP_SRA]:   result_o = $signed(op1) >>> op2[4:0];
            op_i[`ALU_OP_OR]:    result_o = op1 | op2;
            op_i[`ALU_OP_AND]:   result_o = op1 & op2;
            op_i[`ALU_OP_LUI]:   result_o = op2;
            op_i[`ALU_OP_AUIPC]: result_o = op1 + op2;
            op_i[`ALU_OP_JUMP]:  result_o = pc_i + 32'd4;
            default:             result_o = {`REG_DATA_WIDTH{1'b0}};
        endcase
    end

endmodule
