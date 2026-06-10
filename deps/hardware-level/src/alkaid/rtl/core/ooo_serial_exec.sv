/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_serial_exec (
    input wire clk,
    input wire rst_n,
    input wire int_assert_i,

    input wire start_i,
    output wire start_ready_o,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire pred_branch_i,
    input wire [`REG_DATA_WIDTH-1:0] rs1_data_i,
    input wire [`REG_DATA_WIDTH-1:0] rs2_data_i,
    output wire [`REG_ADDR_WIDTH-1:0] rs1_arch_o,
    output wire [`REG_ADDR_WIDTH-1:0] rs2_arch_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_o,
    input wire [`REG_DATA_WIDTH-1:0] csr_rdata_i,

    output wire busy_o,
    output reg done_o,
    output reg [`INST_ADDR_WIDTH-1:0] done_pc_o,
    output reg [`INST_DATA_WIDTH-1:0] done_inst_o,
    output reg done_reg_we_o,
    output reg [`REG_ADDR_WIDTH-1:0] done_reg_arch_o,
    output reg [`REG_DATA_WIDTH-1:0] done_reg_data_o,
    output reg done_csr_we_o,
    output reg [`BUS_ADDR_WIDTH-1:0] done_csr_addr_o,
    output reg [`REG_DATA_WIDTH-1:0] done_csr_data_o,
    output reg done_jump_o,
    output reg [`INST_ADDR_WIDTH-1:0] done_jump_addr_o,
    output reg done_control_flow_o,
    output reg [`INST_ADDR_WIDTH-1:0] done_next_pc_o,
    output reg done_sys_ecall_o,
    output reg done_sys_ebreak_o,
    output reg done_sys_mret_o,
    output reg done_illegal_o,
    output reg done_misaligned_load_o,
    output reg done_misaligned_store_o,
    output reg done_misaligned_fetch_o,
    output wire mem_busy_o,

    output wire [31:0] M_AXI_AWADDR,
    output wire [2:0] M_AXI_AWPROT,
    output wire M_AXI_AWVALID,
    input wire M_AXI_AWREADY,
    output wire [31:0] M_AXI_WDATA,
    output wire [3:0] M_AXI_WSTRB,
    output wire M_AXI_WVALID,
    input wire M_AXI_WREADY,
    input wire [1:0] M_AXI_BRESP,
    input wire M_AXI_BVALID,
    output wire M_AXI_BREADY,
    output wire [31:0] M_AXI_ARADDR,
    output wire [2:0] M_AXI_ARPROT,
    output wire M_AXI_ARVALID,
    input wire M_AXI_ARREADY,
    input wire [31:0] M_AXI_RDATA,
    input wire [1:0] M_AXI_RRESP,
    input wire M_AXI_RVALID,
    output wire M_AXI_RREADY
);

    localparam STATE_IDLE = 4'd0;
    localparam STATE_MUL = 4'd1;
    localparam STATE_DIV = 4'd2;
    localparam STATE_LOAD_ADDR = 4'd3;
    localparam STATE_LOAD_DATA = 4'd4;
    localparam STATE_STORE_REQ = 4'd5;
    localparam STATE_STORE_RESP = 4'd6;
    localparam STATE_LOAD_ADDR_SECOND = 4'd7;
    localparam STATE_LOAD_DATA_SECOND = 4'd8;
    localparam STATE_STORE_REQ_SECOND = 4'd9;
    localparam STATE_STORE_RESP_SECOND = 4'd10;

    reg [3:0] state;
    reg [`INST_ADDR_WIDTH-1:0] active_pc;
    reg [`INST_DATA_WIDTH-1:0] active_inst;
    reg active_reg_we;
    reg [`REG_ADDR_WIDTH-1:0] active_reg_arch;
    reg [31:0] active_mem_addr;
    reg [31:0] active_mem_wdata;
    reg [3:0] active_mem_wmask;
    reg [31:0] load_first_word;
    reg active_mem_lb;
    reg active_mem_lh;
    reg active_mem_lw;
    reg active_mem_lbu;
    reg active_mem_lhu;
    reg store_aw_sent;
    reg store_w_sent;

    assign start_ready_o = (state == STATE_IDLE) && !int_assert_i;
    assign busy_o = (state != STATE_IDLE);
    wire start_fire = start_i && start_ready_o;

    wire [`REG_DATA_WIDTH-1:0] dec_imm;
    wire [`DECINFO_WIDTH-1:0] dec_info;
    wire dec_reg_we;
    wire [`REG_ADDR_WIDTH-1:0] dec_reg_arch;
    wire illegal;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`INST_ADDR_WIDTH-1:0] unused_dec_pc;
    wire unused_csr_we;
    wire [`BUS_ADDR_WIDTH-1:0] unused_csr_waddr;
    wire [`EX_INFO_BUS_WIDTH-1:0] unused_ex_info;
    wire unused_rs1_used;
    wire unused_rs2_used;
    /* verilator lint_on UNUSEDSIGNAL */

    idu_decode u_decode (
        .rst_n(rst_n),
        .inst_i(inst_i),
        .inst_addr_i(pc_i),
        .inst_valid_i(start_i),
        .reg1_raddr_o(rs1_arch_o),
        .reg2_raddr_o(rs2_arch_o),
        .rs1_re_o(unused_rs1_used),
        .rs2_re_o(unused_rs2_used),
        .csr_raddr_o(csr_raddr_o),
        .dec_imm_o(dec_imm),
        .dec_info_bus_o(dec_info),
        .inst_addr_o(unused_dec_pc),
        .reg_we_o(dec_reg_we),
        .reg_waddr_o(dec_reg_arch),
        .csr_we_o(unused_csr_we),
        .csr_waddr_o(unused_csr_waddr),
        .illegal_inst_o(illegal),
        .ex_info_bus_o(unused_ex_info)
    );

    wire req_alu;
    wire [31:0] alu_op1;
    wire [31:0] alu_op2;
    wire [`ALU_OP_WIDTH-1:0] alu_op;
    wire req_bjp;
    wire bjp_jal;
    wire bjp_beq;
    wire bjp_bne;
    wire bjp_blt;
    wire bjp_bltu;
    wire bjp_bge;
    wire bjp_bgeu;
    wire bjp_jalr;
    wire [31:0] bjp_target;
    wire [31:0] bjp_next_pc;
    wire op1_eq_op2;
    wire op1_ge_op2_signed;
    wire op1_ge_op2_unsigned;
    wire [31:0] mul_op1;
    wire [31:0] mul_op2;
    wire mul_op_mul;
    wire mul_op_mulh;
    wire mul_op_mulhsu;
    wire mul_op_mulhu;
    wire req_mul;
    wire [31:0] div_op1;
    wire [31:0] div_op2;
    wire div_op_div;
    wire div_op_divu;
    wire div_op_rem;
    wire div_op_remu;
    wire req_div;
    wire req_csr;
    wire [31:0] csr_op1;
    wire [31:0] csr_addr;
    wire csr_csrrw;
    wire csr_csrrs;
    wire csr_csrrc;
    wire req_mem;
    wire mem_op_lb;
    wire mem_op_lh;
    wire mem_op_lw;
    wire mem_op_lbu;
    wire mem_op_lhu;
    wire mem_op_load;
    wire mem_op_store;
    wire [31:0] mem_addr;
    wire [3:0] mem_wmask;
    wire [31:0] mem_wdata;
    /* verilator lint_off UNUSEDSIGNAL */
    wire sys_nop;
    wire sys_dret;
    /* verilator lint_on UNUSEDSIGNAL */
    wire sys_mret;
    wire sys_ecall;
    wire sys_ebreak;
    wire sys_fence;
    wire misaligned_load;
    wire misaligned_store;

    dispatch_logic u_dispatch_logic (
        .dec_info_bus_i(dec_info),
        .dec_imm_i(dec_imm),
        .dec_pc_i(pc_i),
        .rs1_rdata_i(rs1_data_i),
        .rs2_rdata_i(rs2_data_i),
        .req_alu_o(req_alu),
        .alu_op1_o(alu_op1),
        .alu_op2_o(alu_op2),
        .alu_op_info_o(alu_op),
        .req_bjp_o(req_bjp),
        .bjp_op_jal_o(bjp_jal),
        .bjp_op_beq_o(bjp_beq),
        .bjp_op_bne_o(bjp_bne),
        .bjp_op_blt_o(bjp_blt),
        .bjp_op_bltu_o(bjp_bltu),
        .bjp_op_bge_o(bjp_bge),
        .bjp_op_bgeu_o(bjp_bgeu),
        .bjp_op_jalr_o(bjp_jalr),
        .bjp_adder_result_o(bjp_target),
        .bjp_next_pc_o(bjp_next_pc),
        .op1_eq_op2_o(op1_eq_op2),
        .op1_ge_op2_signed_o(op1_ge_op2_signed),
        .op1_ge_op2_unsigned_o(op1_ge_op2_unsigned),
        .mul_op1_o(mul_op1),
        .mul_op2_o(mul_op2),
        .mul_op_mul_o(mul_op_mul),
        .mul_op_mulh_o(mul_op_mulh),
        .mul_op_mulhsu_o(mul_op_mulhsu),
        .mul_op_mulhu_o(mul_op_mulhu),
        .req_mul_o(req_mul),
        .div_op1_o(div_op1),
        .div_op2_o(div_op2),
        .div_op_div_o(div_op_div),
        .div_op_divu_o(div_op_divu),
        .div_op_rem_o(div_op_rem),
        .div_op_remu_o(div_op_remu),
        .req_div_o(req_div),
        .req_csr_o(req_csr),
        .csr_op1_o(csr_op1),
        .csr_addr_o(csr_addr),
        .csr_csrrw_o(csr_csrrw),
        .csr_csrrs_o(csr_csrrs),
        .csr_csrrc_o(csr_csrrc),
        .req_mem_o(req_mem),
        .mem_op_lb_o(mem_op_lb),
        .mem_op_lh_o(mem_op_lh),
        .mem_op_lw_o(mem_op_lw),
        .mem_op_lbu_o(mem_op_lbu),
        .mem_op_lhu_o(mem_op_lhu),
        .mem_op_load_o(mem_op_load),
        .mem_op_store_o(mem_op_store),
        .mem_addr_o(mem_addr),
        .mem_wmask_o(mem_wmask),
        .mem_wdata_o(mem_wdata),
        .sys_op_nop_o(sys_nop),
        .sys_op_mret_o(sys_mret),
        .sys_op_ecall_o(sys_ecall),
        .sys_op_ebreak_o(sys_ebreak),
        .sys_op_fence_o(sys_fence),
        .sys_op_dret_o(sys_dret),
        .misaligned_load_o(misaligned_load),
        .misaligned_store_o(misaligned_store)
    );

    wire [`REG_DATA_WIDTH-1:0] alu_result;
    ooo_alu u_alu (
        .src1_i(alu_op1),
        .src2_i(alu_op2),
        .pc_i(pc_i),
        .imm_i(0),
        .op1_pc_i(1'b0),
        .op2_imm_i(1'b0),
        .op_i(alu_op),
        .result_o(alu_result)
    );

    wire conditional_taken =
        (bjp_beq && op1_eq_op2) ||
        (bjp_bne && !op1_eq_op2) ||
        (bjp_blt && !op1_ge_op2_signed) ||
        (bjp_bge && op1_ge_op2_signed) ||
        (bjp_bltu && !op1_ge_op2_unsigned) ||
        (bjp_bgeu && op1_ge_op2_unsigned);
    wire conditional_branch =
        bjp_beq || bjp_bne || bjp_blt || bjp_bge || bjp_bltu || bjp_bgeu;
    wire control_flow_taken =
        req_bjp && (conditional_taken || bjp_jal || bjp_jalr);
    wire [31:0] actual_target = bjp_jalr ? (bjp_target & ~32'h1) : bjp_target;
    wire branch_misaligned = req_bjp &&
                             (conditional_taken || bjp_jal || bjp_jalr) &&
                             (actual_target[1:0] != 0);
    wire branch_correction = !branch_misaligned && (
        bjp_jalr ||
        (conditional_branch && conditional_taken && !pred_branch_i) ||
        (conditional_branch && !conditional_taken && pred_branch_i) ||
        sys_fence
    );
    wire [31:0] correction_pc =
        (sys_fence || (conditional_branch && !conditional_taken)) ?
        bjp_next_pc : actual_target;

    wire [31:0] csr_new_value =
        ({32{csr_csrrw}} & csr_op1) |
        ({32{csr_csrrs}} & (csr_rdata_i | csr_op1)) |
        ({32{csr_csrrc}} & (csr_rdata_i & ~csr_op1));

    wire mul_valid;
    wire [31:0] mul_result;
    wire [4:0] mul_waddr;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`COMMIT_ID_WIDTH-1:0] unused_mul_commit;
    wire unused_mul_stall;
    /* verilator lint_on UNUSEDSIGNAL */
    exu_mul u_mul (
        .clk(clk),
        .rst_n(rst_n),
        .wb_ready(1'b1),
        .reg_waddr_i(dec_reg_arch),
        .reg1_rdata_i(mul_op1),
        .reg2_rdata_i(mul_op2),
        .alu_result_bypass_i(0),
        .mul_pass_op1_i(1'b0),
        .mul_pass_op2_i(1'b0),
        .commit_id_i({`COMMIT_ID_WIDTH{1'b0}}),
        .req_mul_i(start_fire && req_mul),
        .mul_op_mul_i(mul_op_mul),
        .mul_op_mulh_i(mul_op_mulh),
        .mul_op_mulhsu_i(mul_op_mulhsu),
        .mul_op_mulhu_i(mul_op_mulhu),
        .int_assert_i(int_assert_i),
        .mul_stall_flag_o(unused_mul_stall),
        .reg_wdata_o(mul_result),
        .reg_we_o(mul_valid),
        .reg_waddr_o(mul_waddr),
        .commit_id_o(unused_mul_commit)
    );

    wire div_valid;
    wire [31:0] div_result;
    wire [4:0] div_waddr;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`COMMIT_ID_WIDTH-1:0] unused_div_commit;
    wire unused_div_stall;
    /* verilator lint_on UNUSEDSIGNAL */
    exu_div u_div (
        .clk(clk),
        .rst_n(rst_n),
        .wb_ready(1'b1),
        .reg_waddr_i(dec_reg_arch),
        .reg1_rdata_i(div_op1),
        .reg2_rdata_i(div_op2),
        .alu_result_bypass_i(0),
        .div_pass_op1_i(1'b0),
        .div_pass_op2_i(1'b0),
        .commit_id_i({`COMMIT_ID_WIDTH{1'b0}}),
        .req_div_i(start_fire && req_div),
        .div_op_div_i(div_op_div),
        .div_op_divu_i(div_op_divu),
        .div_op_rem_i(div_op_rem),
        .div_op_remu_i(div_op_remu),
        .int_assert_i(int_assert_i),
        .div_stall_flag_o(unused_div_stall),
        .reg_wdata_o(div_result),
        .reg_we_o(div_valid),
        .reg_waddr_o(div_waddr),
        .commit_id_o(unused_div_commit)
    );

    wire store_aw_fire = M_AXI_AWVALID && M_AXI_AWREADY;
    wire store_w_fire = M_AXI_WVALID && M_AXI_WREADY;
    wire store_request_complete =
        (store_aw_sent || store_aw_fire) && (store_w_sent || store_w_fire);
    wire store_response_fire = M_AXI_BVALID && M_AXI_BREADY;
    wire load_addr_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    wire load_response_fire = M_AXI_RVALID && M_AXI_RREADY;
    wire [63:0] load_single_window =
        {32'b0, M_AXI_RDATA} >> {active_mem_addr[1:0], 3'b000};
    wire [63:0] load_cross_window =
        {M_AXI_RDATA, load_first_word} >>
        {active_mem_addr[1:0], 3'b000};
    wire load_second_phase = (state == STATE_LOAD_ADDR_SECOND) ||
                             (state == STATE_LOAD_DATA_SECOND);
    wire [63:0] load_window =
        load_second_phase ? load_cross_window : load_single_window;
    wire [7:0] load_byte = load_window[7:0];
    wire [15:0] load_half = load_window[15:0];
    wire [31:0] load_result =
        active_mem_lb ? {{24{load_byte[7]}}, load_byte} :
        active_mem_lbu ? {24'b0, load_byte} :
        active_mem_lh ? {{16{load_half[15]}}, load_half} :
        active_mem_lhu ? {16'b0, load_half} :
        active_mem_lw ? load_window[31:0] : 32'b0;
    wire [7:0] store_byte_mask =
        {4'b0, active_mem_wmask} << active_mem_addr[1:0];
    wire [63:0] store_data_window =
        {32'b0, active_mem_wdata} <<
        {active_mem_addr[1:0], 3'b000};
    wire load_crosses_word =
        (active_mem_lw && (active_mem_addr[1:0] != 0)) ||
        ((active_mem_lh || active_mem_lhu) &&
         (active_mem_addr[1:0] == 2'b11));
    wire store_crosses_word = (store_byte_mask[7:4] != 0);
    wire store_second_phase = (state == STATE_STORE_REQ_SECOND) ||
                              (state == STATE_STORE_RESP_SECOND);

    assign mem_busy_o = (state == STATE_LOAD_ADDR) ||
                        (state == STATE_LOAD_DATA) ||
                        (state == STATE_LOAD_ADDR_SECOND) ||
                        (state == STATE_LOAD_DATA_SECOND) ||
                        (state == STATE_STORE_REQ) ||
                        (state == STATE_STORE_RESP) ||
                        (state == STATE_STORE_REQ_SECOND) ||
                        (state == STATE_STORE_RESP_SECOND);
    assign M_AXI_AWADDR = {active_mem_addr[31:2], 2'b00} +
                          (store_second_phase ? 32'd4 : 32'd0);
    assign M_AXI_AWPROT = 3'b0;
    assign M_AXI_AWVALID = ((state == STATE_STORE_REQ) ||
                            (state == STATE_STORE_REQ_SECOND)) &&
                           !store_aw_sent;
    assign M_AXI_WDATA = store_second_phase ?
                         store_data_window[63:32] :
                         store_data_window[31:0];
    assign M_AXI_WSTRB = store_second_phase ?
                         store_byte_mask[7:4] :
                         store_byte_mask[3:0];
    assign M_AXI_WVALID = ((state == STATE_STORE_REQ) ||
                           (state == STATE_STORE_REQ_SECOND)) &&
                          !store_w_sent;
    assign M_AXI_BREADY = (state == STATE_STORE_REQ) ||
                          (state == STATE_STORE_RESP) ||
                          (state == STATE_STORE_REQ_SECOND) ||
                          (state == STATE_STORE_RESP_SECOND);
    assign M_AXI_ARADDR = {active_mem_addr[31:2], 2'b00} +
                          (load_second_phase ? 32'd4 : 32'd0);
    assign M_AXI_ARPROT = 3'b0;
    assign M_AXI_ARVALID = (state == STATE_LOAD_ADDR) ||
                           (state == STATE_LOAD_ADDR_SECOND);
    assign M_AXI_RREADY = (state == STATE_LOAD_ADDR) ||
                          (state == STATE_LOAD_DATA) ||
                          (state == STATE_LOAD_ADDR_SECOND) ||
                          (state == STATE_LOAD_DATA_SECOND);

    /* verilator lint_off UNUSEDSIGNAL */
    wire [1:0] unused_bresp = M_AXI_BRESP;
    wire [1:0] unused_rresp = M_AXI_RRESP;
    /* verilator lint_on UNUSEDSIGNAL */

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= STATE_IDLE;
            active_pc <= 0;
            active_inst <= `INST_NOP;
            active_reg_we <= 0;
            active_reg_arch <= 0;
            active_mem_addr <= 0;
            active_mem_wdata <= 0;
            active_mem_wmask <= 0;
            load_first_word <= 0;
            active_mem_lb <= 0;
            active_mem_lh <= 0;
            active_mem_lw <= 0;
            active_mem_lbu <= 0;
            active_mem_lhu <= 0;
            store_aw_sent <= 0;
            store_w_sent <= 0;
            done_o <= 0;
            done_pc_o <= 0;
            done_inst_o <= `INST_NOP;
            done_reg_we_o <= 0;
            done_reg_arch_o <= 0;
            done_reg_data_o <= 0;
            done_csr_we_o <= 0;
            done_csr_addr_o <= 0;
            done_csr_data_o <= 0;
            done_jump_o <= 0;
            done_jump_addr_o <= 0;
            done_control_flow_o <= 0;
            done_next_pc_o <= 0;
            done_sys_ecall_o <= 0;
            done_sys_ebreak_o <= 0;
            done_sys_mret_o <= 0;
            done_illegal_o <= 0;
            done_misaligned_load_o <= 0;
            done_misaligned_store_o <= 0;
            done_misaligned_fetch_o <= 0;
        end else begin
            done_o <= 0;
            done_reg_we_o <= 0;
            done_csr_we_o <= 0;
            done_jump_o <= 0;
            done_control_flow_o <= 0;
            done_sys_ecall_o <= 0;
            done_sys_ebreak_o <= 0;
            done_sys_mret_o <= 0;
            done_illegal_o <= 0;
            done_misaligned_load_o <= 0;
            done_misaligned_store_o <= 0;
            done_misaligned_fetch_o <= 0;

            if (start_fire) begin
                active_pc <= pc_i;
                active_inst <= inst_i;
                active_reg_we <= dec_reg_we;
                active_reg_arch <= dec_reg_arch;
                if (illegal || branch_misaligned) begin
                    state <= STATE_IDLE;
                    done_o <= 1;
                    done_pc_o <= pc_i;
                    done_inst_o <= inst_i;
                    done_next_pc_o <= pc_i + 4;
                    done_illegal_o <= illegal;
                    done_misaligned_fetch_o <= branch_misaligned;
                end else if (req_mul) begin
                    state <= STATE_MUL;
                end else if (req_div) begin
                    state <= STATE_DIV;
                end else if (req_mem && mem_op_load) begin
                    state <= STATE_LOAD_ADDR;
                    active_mem_addr <= mem_addr;
                    active_mem_lb <= mem_op_lb;
                    active_mem_lh <= mem_op_lh;
                    active_mem_lw <= mem_op_lw;
                    active_mem_lbu <= mem_op_lbu;
                    active_mem_lhu <= mem_op_lhu;
                end else if (req_mem && mem_op_store) begin
                    state <= STATE_STORE_REQ;
                    active_mem_addr <= mem_addr;
                    active_mem_wdata <= rs2_data_i;
                    active_mem_wmask <= (mem_wmask == 4'hf) ? 4'hf :
                                        ((mem_wmask == 4'h3) ||
                                         (mem_wmask == 4'hc)) ? 4'h3 :
                                        4'h1;
                    store_aw_sent <= 1'b0;
                    store_w_sent <= 1'b0;
                end else begin
                    state <= STATE_IDLE;
                    done_o <= 1;
                    done_pc_o <= pc_i;
                    done_inst_o <= inst_i;
                    done_reg_we_o <= dec_reg_we && (req_alu || req_csr);
                    done_reg_arch_o <= dec_reg_arch;
                    done_reg_data_o <= req_csr ? csr_rdata_i : alu_result;
                    done_csr_we_o <= req_csr;
                    done_csr_addr_o <= csr_addr;
                    done_csr_data_o <= csr_new_value;
                    done_jump_o <= branch_correction;
                    done_jump_addr_o <= correction_pc;
                    done_control_flow_o <= control_flow_taken;
                    done_next_pc_o <= control_flow_taken ?
                                      actual_target : (pc_i + 4);
                    done_sys_ecall_o <= sys_ecall;
                    done_sys_ebreak_o <= sys_ebreak;
                    done_sys_mret_o <= sys_mret;
                end
            end else if ((state == STATE_MUL) && mul_valid) begin
                state <= STATE_IDLE;
                done_o <= 1;
                done_pc_o <= active_pc;
                done_inst_o <= active_inst;
                done_next_pc_o <= active_pc + 4;
                done_reg_we_o <= active_reg_we;
                done_reg_arch_o <= mul_waddr;
                done_reg_data_o <= mul_result;
            end else if ((state == STATE_DIV) && div_valid) begin
                state <= STATE_IDLE;
                done_o <= 1;
                done_pc_o <= active_pc;
                done_inst_o <= active_inst;
                done_next_pc_o <= active_pc + 4;
                done_reg_we_o <= active_reg_we;
                done_reg_arch_o <= div_waddr;
                done_reg_data_o <= div_result;
            end else if (state == STATE_LOAD_ADDR) begin
                if (load_addr_fire) begin
                    if (load_response_fire) begin
                        if (load_crosses_word) begin
                            load_first_word <= M_AXI_RDATA;
                            state <= STATE_LOAD_ADDR_SECOND;
                        end else begin
                            state <= STATE_IDLE;
                            done_o <= 1;
                            done_pc_o <= active_pc;
                            done_inst_o <= active_inst;
                            done_next_pc_o <= active_pc + 4;
                            done_reg_we_o <= active_reg_we;
                            done_reg_arch_o <= active_reg_arch;
                            done_reg_data_o <= load_result;
                        end
                    end else begin
                        state <= STATE_LOAD_DATA;
                    end
                end
            end else if ((state == STATE_LOAD_DATA) && load_response_fire) begin
                if (load_crosses_word) begin
                    load_first_word <= M_AXI_RDATA;
                    state <= STATE_LOAD_ADDR_SECOND;
                end else begin
                    state <= STATE_IDLE;
                    done_o <= 1;
                    done_pc_o <= active_pc;
                    done_inst_o <= active_inst;
                    done_next_pc_o <= active_pc + 4;
                    done_reg_we_o <= active_reg_we;
                    done_reg_arch_o <= active_reg_arch;
                    done_reg_data_o <= load_result;
                end
            end else if (state == STATE_LOAD_ADDR_SECOND) begin
                if (load_addr_fire) begin
                    if (load_response_fire) begin
                        state <= STATE_IDLE;
                        done_o <= 1;
                        done_pc_o <= active_pc;
                        done_inst_o <= active_inst;
                        done_next_pc_o <= active_pc + 4;
                        done_reg_we_o <= active_reg_we;
                        done_reg_arch_o <= active_reg_arch;
                        done_reg_data_o <= load_result;
                    end else begin
                        state <= STATE_LOAD_DATA_SECOND;
                    end
                end
            end else if ((state == STATE_LOAD_DATA_SECOND) &&
                         load_response_fire) begin
                state <= STATE_IDLE;
                done_o <= 1;
                done_pc_o <= active_pc;
                done_inst_o <= active_inst;
                done_next_pc_o <= active_pc + 4;
                done_reg_we_o <= active_reg_we;
                done_reg_arch_o <= active_reg_arch;
                done_reg_data_o <= load_result;
            end else if (state == STATE_STORE_REQ) begin
                if (store_aw_fire) store_aw_sent <= 1'b1;
                if (store_w_fire) store_w_sent <= 1'b1;
                if (store_request_complete) begin
                    if (store_response_fire) begin
                        if (store_crosses_word) begin
                            state <= STATE_STORE_REQ_SECOND;
                            store_aw_sent <= 1'b0;
                            store_w_sent <= 1'b0;
                        end else begin
                            state <= STATE_IDLE;
                            done_o <= 1;
                            done_pc_o <= active_pc;
                            done_inst_o <= active_inst;
                            done_next_pc_o <= active_pc + 4;
                        end
                    end else begin
                        state <= STATE_STORE_RESP;
                    end
                end
            end else if ((state == STATE_STORE_RESP) && store_response_fire) begin
                if (store_crosses_word) begin
                    state <= STATE_STORE_REQ_SECOND;
                    store_aw_sent <= 1'b0;
                    store_w_sent <= 1'b0;
                end else begin
                    state <= STATE_IDLE;
                    done_o <= 1;
                    done_pc_o <= active_pc;
                    done_inst_o <= active_inst;
                    done_next_pc_o <= active_pc + 4;
                end
            end else if (state == STATE_STORE_REQ_SECOND) begin
                if (store_aw_fire) store_aw_sent <= 1'b1;
                if (store_w_fire) store_w_sent <= 1'b1;
                if (store_request_complete) begin
                    if (store_response_fire) begin
                        state <= STATE_IDLE;
                        done_o <= 1;
                        done_pc_o <= active_pc;
                        done_inst_o <= active_inst;
                        done_next_pc_o <= active_pc + 4;
                    end else begin
                        state <= STATE_STORE_RESP_SECOND;
                    end
                end
            end else if ((state == STATE_STORE_RESP_SECOND) &&
                         store_response_fire) begin
                state <= STATE_IDLE;
                done_o <= 1;
                done_pc_o <= active_pc;
                done_inst_o <= active_inst;
                done_next_pc_o <= active_pc + 4;
            end
        end
    end

endmodule
