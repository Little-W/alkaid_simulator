`default_nettype none

`include "defines.svh"

module idu_decode_formal;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] inst_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] inst_addr_i;
    (* anyseq *) reg inst_valid_i;

    wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_o;
    wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_o;
    wire rs1_re_o;
    wire rs2_re_o;
    wire [`REG_DATA_WIDTH-1:0] dec_imm_o;
    wire [`DECINFO_WIDTH-1:0] dec_info_bus_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire csr_we_o;
    wire illegal_inst_o;
    wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o;

    idu_decode #(
        .ENABLE_RV64(1'b0),
        .ENABLE_ZBA(1'b0),
        .ENABLE_ZBB(1'b0),
        .ENABLE_ZBS(1'b0),
        .ENABLE_A(1'b0)
    ) dut (
        .rst_n(rst_n), .inst_i(inst_i), .inst_addr_i(inst_addr_i),
        .inst_valid_i(inst_valid_i), .reg1_raddr_o(reg1_raddr_o),
        .reg2_raddr_o(reg2_raddr_o), .rs1_re_o(rs1_re_o), .rs2_re_o(rs2_re_o),
        .dec_imm_o(dec_imm_o), .dec_info_bus_o(dec_info_bus_o),
        .inst_addr_o(inst_addr_o), .reg_we_o(reg_we_o), .reg_waddr_o(reg_waddr_o),
        .csr_we_o(csr_we_o), .illegal_inst_o(illegal_inst_o),
        .ex_info_bus_o(ex_info_bus_o)
    );

    localparam [31:0] INST_ADDI_X3_X1_5  = 32'h00508193;
    localparam [31:0] INST_ADD_X3_X1_X2  = 32'h002081b3;
    localparam [31:0] INST_LW_X3_8_X1    = 32'h0080a183;
    localparam [31:0] INST_SW_X2_8_X1    = 32'h0020a423;
    localparam [31:0] INST_BEQ_X1_X2_0   = 32'h00208063;
    localparam [31:0] INST_JAL_X1_0      = 32'h000000ef;
    localparam [31:0] INST_JALR_X1_X2_0  = 32'h000100e7;
    localparam [31:0] INST_MUL_X3_X1_X2  = 32'h022081b3;
    localparam [31:0] INST_DIV_X3_X1_X2  = 32'h0220c1b3;
    localparam [31:0] INST_CSRRW_MSTATUS = 32'h300091f3;
    localparam [31:0] INST_LD_RV64_ONLY  = 32'h0000b183;

    always @* begin
        assert(inst_addr_o == inst_addr_i);

        if (inst_i == INST_ADDI_X3_X1_5) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_ALU);
            assert(dec_info_bus_o[`DECINFO_ALU_ADD]);
            assert(dec_info_bus_o[`DECINFO_ALU_OP2IMM]);
            assert(reg1_raddr_o == 5'd1);
            assert(rs1_re_o);
            assert(!rs2_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(dec_imm_o == `REG_DATA_WIDTH'd5);
            assert(ex_info_bus_o == `EX_INFO_ALU);
            assert(!csr_we_o);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_ADD_X3_X1_X2) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_ALU);
            assert(dec_info_bus_o[`DECINFO_ALU_ADD]);
            assert(rs1_re_o && rs2_re_o);
            assert(reg1_raddr_o == 5'd1);
            assert(reg2_raddr_o == 5'd2);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(ex_info_bus_o == `EX_INFO_ALU);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_LW_X3_8_X1) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MEM);
            assert(dec_info_bus_o[`DECINFO_MEM_LW]);
            assert(dec_info_bus_o[`DECINFO_MEM_OP_LOAD]);
            assert(rs1_re_o && !rs2_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(dec_imm_o == `REG_DATA_WIDTH'd8);
            assert(ex_info_bus_o == `EX_INFO_LOAD);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_SW_X2_8_X1) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MEM);
            assert(dec_info_bus_o[`DECINFO_MEM_SW]);
            assert(dec_info_bus_o[`DECINFO_MEM_OP_STORE]);
            assert(rs1_re_o && rs2_re_o);
            assert(!reg_we_o);
            assert(dec_imm_o == `REG_DATA_WIDTH'd8);
            assert(ex_info_bus_o == `EX_INFO_OTHER);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_BEQ_X1_X2_0) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_BJP);
            assert(dec_info_bus_o[`DECINFO_BJP_BEQ]);
            assert(rs1_re_o && rs2_re_o);
            assert(!reg_we_o);
            assert(ex_info_bus_o == `EX_INFO_BJP);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_JAL_X1_0) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_BJP);
            assert(dec_info_bus_o[`DECINFO_BJP_JUMP]);
            assert(!rs1_re_o && !rs2_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd1));
            assert(ex_info_bus_o == `EX_INFO_BJP);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_JALR_X1_X2_0) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_BJP);
            assert(dec_info_bus_o[`DECINFO_BJP_JUMP]);
            assert(dec_info_bus_o[`DECINFO_BJP_OP1RS1]);
            assert(rs1_re_o && !rs2_re_o);
            assert(reg1_raddr_o == 5'd2);
            assert(reg_we_o && (reg_waddr_o == 5'd1));
            assert(ex_info_bus_o == `EX_INFO_BJP);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_MUL_X3_X1_X2) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MULDIV);
            assert(dec_info_bus_o[`DECINFO_MULDIV_MUL]);
            assert(dec_info_bus_o[`DECINFO_MULDIV_OP_MUL]);
            assert(rs1_re_o && rs2_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(ex_info_bus_o == `EX_INFO_MUL);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_DIV_X3_X1_X2) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MULDIV);
            assert(dec_info_bus_o[`DECINFO_MULDIV_DIV]);
            assert(dec_info_bus_o[`DECINFO_MULDIV_OP_DIV]);
            assert(rs1_re_o && rs2_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(ex_info_bus_o == `EX_INFO_DIV);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_CSRRW_MSTATUS) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_CSR);
            assert(dec_info_bus_o[`DECINFO_CSR_CSRRW]);
            assert(dec_info_bus_o[`DECINFO_CSR_CSRADDR] == `CSR_MSTATUS);
            assert(rs1_re_o);
            assert(reg_we_o && (reg_waddr_o == 5'd3));
            assert(csr_we_o);
            assert(ex_info_bus_o == `EX_INFO_CSR);
            assert(!illegal_inst_o);
        end

        if (inst_i == `INST_ECALL) begin
            assert(dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_SYS);
            assert(dec_info_bus_o[`DECINFO_SYS_ECALL]);
            assert(!reg_we_o && !csr_we_o);
            assert(ex_info_bus_o == `EX_INFO_OTHER);
            assert(!illegal_inst_o);
        end

        if (inst_i == INST_LD_RV64_ONLY) begin
            assert(illegal_inst_o);
        end

        cover(inst_i == INST_ADDI_X3_X1_5);
        cover(inst_i == INST_LW_X3_8_X1);
        cover(inst_i == INST_SW_X2_8_X1);
        cover(inst_i == INST_BEQ_X1_X2_0);
        cover(inst_i == INST_MUL_X3_X1_X2);
        cover(inst_i == INST_DIV_X3_X1_X2);
        cover(inst_i == INST_CSRRW_MSTATUS);
    end
endmodule

`default_nettype wire
