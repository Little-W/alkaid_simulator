`default_nettype none

`include "defines.svh"

module dispatch_logic_formal;
    (* anyseq *) reg [`DECINFO_WIDTH-1:0] dec_info_bus_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] dec_imm_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] dec_pc_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] rs1_rdata_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] mem_rs1_rdata_i;

    wire req_alu_o;
    wire [`ALU_OP_WIDTH-1:0] alu_op_info_o;
    wire req_bjp_o, bjp_op_jal_o, bjp_op_beq_o, bjp_op_bne_o, bjp_op_blt_o;
    wire bjp_op_bltu_o, bjp_op_bge_o, bjp_op_bgeu_o, bjp_op_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_o;
    wire mul_op_mul_o, mul_op_mulh_o, mul_op_mulhsu_o, mul_op_mulhu_o, req_mul_o;
    wire div_op_div_o, div_op_divu_o, div_op_rem_o, div_op_remu_o, div_op_word_o, req_div_o;
    wire req_csr_o, csr_csrrw_o, csr_csrrs_o, csr_csrrc_o;
    wire req_mem_o, mem_op_lb_o, mem_op_lh_o, mem_op_lw_o, mem_op_lbu_o, mem_op_lhu_o;
    wire mem_op_lwu_o, mem_op_ld_o, mem_op_load_o, mem_op_store_o, mem_op_sb_o, mem_op_sh_o;
    wire mem_op_sw_o, mem_op_sd_o, mem_op_amo_o, mem_op_amo_d_o;
    wire [`AMO_OP_WIDTH-1:0] mem_amo_op_o;
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o;
    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o;
    wire misaligned_load_o, misaligned_store_o;
    wire sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o, sys_op_ebreak_o, sys_op_fence_o, sys_op_dret_o;

    dispatch_logic #(
        .ENABLE_RV64(1'b0), .ENABLE_ZBA(1'b0), .ENABLE_ZBB(1'b0), .ENABLE_ZBS(1'b0),
        .ENABLE_A(1'b0), .ENABLE_MISALIGNED_DATA(1'b0), .ENABLE_BPU_ENHANCED(1'b0)
    ) dut (.*);

    wire [`DECINFO_GRP_WIDTH-1:0] grp = dec_info_bus_i[`DECINFO_GRP_BUS];
    wire op_alu = (grp == `DECINFO_GRP_ALU);
    wire op_bjp = (grp == `DECINFO_GRP_BJP);
    wire op_muldiv = (grp == `DECINFO_GRP_MULDIV);
    wire op_csr = (grp == `DECINFO_GRP_CSR);
    wire op_mem = (grp == `DECINFO_GRP_MEM);
    wire op_sys = (grp == `DECINFO_GRP_SYS);
    wire [`DECINFO_WIDTH-1:0] muldiv_info = {`DECINFO_WIDTH{op_muldiv}} & dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] csr_info = {`DECINFO_WIDTH{op_csr}} & dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] mem_info = {`DECINFO_WIDTH{op_mem}} & dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] sys_info = {`DECINFO_WIDTH{op_sys}} & dec_info_bus_i;
    wire [`DECINFO_WIDTH-1:0] bjp_info = {`DECINFO_WIDTH{op_bjp}} & dec_info_bus_i;
    wire bjp_jump = bjp_info[`DECINFO_BJP_JUMP];
    wire bjp_op1_rs1 = bjp_info[`DECINFO_BJP_OP1RS1];
    wire bjp_cond = op_bjp && !bjp_jump;
    wire bjp_eq = bjp_cond && (bjp_info[`DECINFO_BJP_BEQ] || bjp_info[`DECINFO_BJP_BNE]);
    wire bjp_signed = bjp_cond && (bjp_info[`DECINFO_BJP_BLT] || bjp_info[`DECINFO_BJP_BGE]);
    wire bjp_unsigned = bjp_cond && (bjp_info[`DECINFO_BJP_BLTU] || bjp_info[`DECINFO_BJP_BGEU]);

    always_comb begin
        assert(req_bjp_o == op_bjp);
        assert(req_mem_o == op_mem);
        assert(req_csr_o == op_csr);
        assert(req_mul_o == muldiv_info[`DECINFO_MULDIV_OP_MUL]);
        assert(req_div_o == muldiv_info[`DECINFO_MULDIV_OP_DIV]);
        assert(mul_op_mul_o == muldiv_info[`DECINFO_MULDIV_MUL]);
        assert(mul_op_mulh_o == muldiv_info[`DECINFO_MULDIV_MULH]);
        assert(mul_op_mulhsu_o == muldiv_info[`DECINFO_MULDIV_MULHSU]);
        assert(mul_op_mulhu_o == muldiv_info[`DECINFO_MULDIV_MULHU]);
        assert(div_op_div_o == muldiv_info[`DECINFO_MULDIV_DIV]);
        assert(div_op_divu_o == muldiv_info[`DECINFO_MULDIV_DIVU]);
        assert(div_op_rem_o == muldiv_info[`DECINFO_MULDIV_REM]);
        assert(div_op_remu_o == muldiv_info[`DECINFO_MULDIV_REMU]);
        assert(div_op_word_o == 1'b0);
        assert(csr_csrrw_o == csr_info[`DECINFO_CSR_CSRRW]);
        assert(csr_csrrs_o == csr_info[`DECINFO_CSR_CSRRS]);
        assert(csr_csrrc_o == csr_info[`DECINFO_CSR_CSRRC]);
        assert(bjp_op_jal_o == (bjp_jump && !bjp_op1_rs1));
        assert(bjp_op_jalr_o == bjp_op1_rs1);
        assert(bjp_op_beq_o == bjp_info[`DECINFO_BJP_BEQ]);
        assert(bjp_op_bne_o == bjp_info[`DECINFO_BJP_BNE]);
        assert(bjp_op_blt_o == bjp_info[`DECINFO_BJP_BLT]);
        assert(bjp_op_bltu_o == bjp_info[`DECINFO_BJP_BLTU]);
        assert(bjp_op_bge_o == bjp_info[`DECINFO_BJP_BGE]);
        assert(bjp_op_bgeu_o == bjp_info[`DECINFO_BJP_BGEU]);
        assert(bjp_adder_result_o == (op_bjp ? dec_pc_i + dec_imm_i[`INST_ADDR_WIDTH-1:0] : `ZeroWord));
        assert(mem_addr_o == (op_mem ? mem_rs1_rdata_i + dec_imm_i[`BUS_ADDR_WIDTH-1:0] : `ZeroWord));
        assert(mem_op_sb_o == mem_info[`DECINFO_MEM_SB]);
        assert(mem_op_sh_o == mem_info[`DECINFO_MEM_SH]);
        assert(mem_op_sw_o == mem_info[`DECINFO_MEM_SW]);
        assert(mem_op_sd_o == 1'b0);
        assert(mem_op_amo_o == 1'b0);
        assert(mem_op_amo_d_o == 1'b0);
        assert(mem_amo_op_o == `AMO_OP_NONE);
        assert(sys_op_nop_o == sys_info[`DECINFO_SYS_NOP]);
        assert(sys_op_mret_o == sys_info[`DECINFO_SYS_MRET]);
        assert(sys_op_ecall_o == sys_info[`DECINFO_SYS_ECALL]);
        assert(sys_op_ebreak_o == sys_info[`DECINFO_SYS_EBREAK]);
        assert(sys_op_fence_o == sys_info[`DECINFO_SYS_FENCE]);
        assert(sys_op_dret_o == sys_info[`DECINFO_SYS_DRET]);
        assert(req_alu_o == (op_alu || bjp_jump || bjp_cond));
        assert(!op_bjp || (alu_op_info_o[`ALU_OP_SUB] == bjp_eq));
        assert(!op_bjp || (alu_op_info_o[`ALU_OP_SLT] == bjp_signed));
        assert(!op_bjp || (alu_op_info_o[`ALU_OP_SLTU] == bjp_unsigned));

        cover(op_mem && mem_info[`DECINFO_MEM_SW]);
        cover(op_bjp && bjp_jump && bjp_op1_rs1);
        cover(op_bjp && bjp_cond);
        cover(op_muldiv && muldiv_info[`DECINFO_MULDIV_OP_DIV]);
        cover(op_csr && csr_info[`DECINFO_CSR_CSRRW]);
        cover(op_sys && sys_info[`DECINFO_SYS_ECALL]);
    end
endmodule

`default_nettype wire
