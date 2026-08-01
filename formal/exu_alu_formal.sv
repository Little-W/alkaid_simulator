`default_nettype none

`include "defines.svh"

module exu_alu_formal;
    (* anyseq *) reg                        rst_n;
    (* anyseq *) reg                        req_alu_i;
    (* anyseq *) reg                        hazard_stall_i;
    (* anyseq *) reg [ `REG_DATA_WIDTH-1:0] alu_op1_i;
    (* anyseq *) reg [ `REG_DATA_WIDTH-1:0] alu_op2_i;
    (* anyseq *) reg [3:0]                  op_sel;
    (* anyseq *) reg [ `REG_ADDR_WIDTH-1:0] alu_rd_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    (* anyseq *) reg                        alu_pass_op1_i;
    (* anyseq *) reg                        alu_pass_op2_i;
    (* anyseq *) reg [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op1_i;
    (* anyseq *) reg [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op2_i;
    (* anyseq *) reg                        wb_ready_i;
    (* anyseq *) reg                        reg_we_i;
    (* anyseq *) reg                        int_assert_i;
    (* anyseq *) reg                        misaligned_fetch_i;

    reg [`ALU_OP_WIDTH-1:0] alu_op_info_i;
    always_comb begin
        alu_op_info_i = {`ALU_OP_WIDTH{1'b0}};
        case (op_sel)
            4'd0:  alu_op_info_i[`ALU_OP_ADD]  = 1'b1;
            4'd1:  alu_op_info_i[`ALU_OP_SUB]  = 1'b1;
            4'd2:  alu_op_info_i[`ALU_OP_XOR]  = 1'b1;
            4'd3:  alu_op_info_i[`ALU_OP_OR]   = 1'b1;
            4'd4:  alu_op_info_i[`ALU_OP_AND]  = 1'b1;
            4'd5:  alu_op_info_i[`ALU_OP_SLL]  = 1'b1;
            4'd6:  alu_op_info_i[`ALU_OP_SRL]  = 1'b1;
            4'd7:  alu_op_info_i[`ALU_OP_SRA]  = 1'b1;
            4'd8:  alu_op_info_i[`ALU_OP_SLT]  = 1'b1;
            4'd9:  alu_op_info_i[`ALU_OP_SLTU] = 1'b1;
            4'd10: alu_op_info_i[`ALU_OP_LUI]  = 1'b1;
            4'd11: alu_op_info_i[`ALU_OP_AUIPC] = 1'b1;
            4'd12: alu_op_info_i[`ALU_OP_JUMP] = 1'b1;
            default: alu_op_info_i[`ALU_OP_ADD] = 1'b1;
        endcase
    end

    wire [ `REG_DATA_WIDTH-1:0] result_o;
    wire                         compare_eq_o;
    wire                         compare_lt_signed_o;
    wire                         compare_lt_unsigned_o;
    wire                         reg_we_o;
    wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire                         alu_stall_o;

    exu_alu dut (
        .rst_n(rst_n),
        .req_alu_i(req_alu_i),
        .hazard_stall_i(hazard_stall_i),
        .alu_op1_i(alu_op1_i),
        .alu_op2_i(alu_op2_i),
        .alu_op_info_i(alu_op_info_i),
        .alu_rd_i(alu_rd_i),
        .commit_id_i(commit_id_i),
        .alu_pass_op1_i(alu_pass_op1_i),
        .alu_pass_op2_i(alu_pass_op2_i),
        .alu_result_bypass_op1_i(alu_result_bypass_op1_i),
        .alu_result_bypass_op2_i(alu_result_bypass_op2_i),
        .wb_ready_i(wb_ready_i),
        .reg_we_i(reg_we_i),
        .alu_stall_o(alu_stall_o),
        .int_assert_i(int_assert_i),
        .misaligned_fetch_i(misaligned_fetch_i),
        .result_o(result_o),
        .compare_eq_o(compare_eq_o),
        .compare_lt_signed_o(compare_lt_signed_o),
        .compare_lt_unsigned_o(compare_lt_unsigned_o),
        .reg_we_o(reg_we_o),
        .reg_waddr_o(reg_waddr_o),
        .commit_id_o(commit_id_o)
    );

    wire [`REG_DATA_WIDTH-1:0] op1 = alu_pass_op1_i ? alu_result_bypass_op1_i : alu_op1_i;
    wire [`REG_DATA_WIDTH-1:0] op2 = alu_pass_op2_i ? alu_result_bypass_op2_i : alu_op2_i;
    wire [4:0] shamt = op2[4:0];

    reg [`REG_DATA_WIDTH-1:0] expected_raw;
    always_comb begin
        case (op_sel)
            4'd0:  expected_raw = op1 + op2;
            4'd1:  expected_raw = op1 - op2;
            4'd2:  expected_raw = op1 ^ op2;
            4'd3:  expected_raw = op1 | op2;
            4'd4:  expected_raw = op1 & op2;
            4'd5:  expected_raw = op1 << shamt;
            4'd6:  expected_raw = op1 >> shamt;
            4'd7:  expected_raw = $signed(op1) >>> shamt;
            4'd8:  expected_raw = {{(`REG_DATA_WIDTH-1){1'b0}}, ($signed(op1) < $signed(op2))};
            4'd9:  expected_raw = {{(`REG_DATA_WIDTH-1){1'b0}}, (op1 < op2)};
            4'd10: expected_raw = op2;
            4'd11: expected_raw = op1 + op2;
            4'd12: expected_raw = op1 + op2;
            default: expected_raw = op1 + op2;
        endcase
    end

    wire result_active = (int_assert_i != `INT_ASSERT) && req_alu_i && reg_we_i;
    wire [`REG_DATA_WIDTH-1:0] expected_result = result_active ? expected_raw : `ZeroWord;
    wire expected_reg_we = !int_assert_i && req_alu_i && reg_we_i;
    wire [`REG_ADDR_WIDTH-1:0] expected_waddr =
        (int_assert_i == `INT_ASSERT || misaligned_fetch_i) ? {`REG_ADDR_WIDTH{1'b0}} : alu_rd_i;

    always_comb begin
        assert(compare_eq_o == (op1 == op2));
        assert(compare_lt_signed_o == ($signed(op1) < $signed(op2)));
        assert(compare_lt_unsigned_o == (op1 < op2));
        assert(result_o == expected_result);
        assert(reg_we_o == expected_reg_we);
        assert(reg_waddr_o == expected_waddr);
        assert(commit_id_o == commit_id_i);
        assert(alu_stall_o == (reg_we_o && !wb_ready_i));

        cover(result_active && (op_sel == 4'd0));
        cover(result_active && (op_sel == 4'd1));
        cover(result_active && (op_sel == 4'd5));
        cover(result_active && (op_sel == 4'd8));
        cover(int_assert_i == `INT_ASSERT);
        cover(misaligned_fetch_i && req_alu_i && reg_we_i);
    end
endmodule

`default_nettype wire
