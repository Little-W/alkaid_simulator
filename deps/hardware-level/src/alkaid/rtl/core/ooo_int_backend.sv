/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_int_backend (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire sync_valid_i,
    input wire [`REG_ADDR_WIDTH-1:0] sync_arch_i,
    input wire [`REG_DATA_WIDTH-1:0] sync_data_i,
    output wire sync_ready_o,

    input wire dispatch_valid0_i,
    input wire [`INST_ADDR_WIDTH-1:0] dispatch_pc0_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_src1_arch0_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_src2_arch0_i,
    input wire dispatch_src1_used0_i,
    input wire dispatch_src2_used0_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_dst_arch0_i,
    input wire dispatch_dst_we0_i,
    input wire [`REG_DATA_WIDTH-1:0] dispatch_imm0_i,
    input wire dispatch_op1_pc0_i,
    input wire dispatch_op2_imm0_i,
    input wire [`ALU_OP_WIDTH-1:0] dispatch_alu_op0_i,
    input wire [3:0] dispatch_mul_op0_i,
    input wire [4:0] dispatch_load_op0_i,
    input wire [2:0] dispatch_store_op0_i,
    input wire [5:0] dispatch_branch_op0_i,
    input wire dispatch_control_flow0_i,
    input wire [`INST_ADDR_WIDTH-1:0] dispatch_next_pc0_i,

    input wire dispatch_valid1_i,
    input wire [`INST_ADDR_WIDTH-1:0] dispatch_pc1_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_src1_arch1_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_src2_arch1_i,
    input wire dispatch_src1_used1_i,
    input wire dispatch_src2_used1_i,
    input wire [`REG_ADDR_WIDTH-1:0] dispatch_dst_arch1_i,
    input wire dispatch_dst_we1_i,
    input wire [`REG_DATA_WIDTH-1:0] dispatch_imm1_i,
    input wire dispatch_op1_pc1_i,
    input wire dispatch_op2_imm1_i,
    input wire [`ALU_OP_WIDTH-1:0] dispatch_alu_op1_i,
    input wire [3:0] dispatch_mul_op1_i,
    input wire [4:0] dispatch_load_op1_i,
    input wire [2:0] dispatch_store_op1_i,
    input wire [5:0] dispatch_branch_op1_i,
    input wire dispatch_control_flow1_i,
    input wire [`INST_ADDR_WIDTH-1:0] dispatch_next_pc1_i,
    output wire dispatch_ready_o,

    output wire complete_valid0_o,
    output wire [`INST_ADDR_WIDTH-1:0] complete_pc0_o,
    output wire complete_valid1_o,
    output wire [`INST_ADDR_WIDTH-1:0] complete_pc1_o,

    output wire retire_valid0_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_pc0_o,
    output wire retire_we0_o,
    output wire [`REG_ADDR_WIDTH-1:0] retire_arch0_o,
    output wire [`REG_DATA_WIDTH-1:0] retire_data0_o,
    output wire retire_control_flow0_o,
    output wire retire_cond_branch0_o,
    output wire retire_mispredict0_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_next_pc0_o,
    output wire retire_valid1_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_pc1_o,
    output wire retire_we1_o,
    output wire [`REG_ADDR_WIDTH-1:0] retire_arch1_o,
    output wire [`REG_DATA_WIDTH-1:0] retire_data1_o,
    output wire retire_control_flow1_o,
    output wire retire_cond_branch1_o,
    output wire retire_mispredict1_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_next_pc1_o,
    output wire empty_o,
    output wire [`OOO_ROB_INDEX_WIDTH:0] rob_count_o,
    output wire mem_busy_o,
    output wire store_pending_o,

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

    localparam PAYLOAD_OP_LSB = 0;
    localparam PAYLOAD_OP_MSB = PAYLOAD_OP_LSB + `ALU_OP_WIDTH - 1;
    localparam PAYLOAD_MUL_LSB = PAYLOAD_OP_MSB + 1;
    localparam PAYLOAD_MUL_MSB = PAYLOAD_MUL_LSB + 3;
    localparam PAYLOAD_LOAD_LSB = PAYLOAD_MUL_MSB + 1;
    localparam PAYLOAD_LOAD_MSB = PAYLOAD_LOAD_LSB + 4;
    localparam PAYLOAD_STORE_LSB = PAYLOAD_LOAD_MSB + 1;
    localparam PAYLOAD_STORE_MSB = PAYLOAD_STORE_LSB + 2;
    localparam PAYLOAD_BRANCH_LSB = PAYLOAD_STORE_MSB + 1;
    localparam PAYLOAD_BRANCH_MSB = PAYLOAD_BRANCH_LSB + 5;
    localparam PAYLOAD_OP1_PC = PAYLOAD_BRANCH_MSB + 1;
    localparam PAYLOAD_OP2_IMM = PAYLOAD_OP1_PC + 1;
    localparam PAYLOAD_IMM_LSB = PAYLOAD_OP2_IMM + 1;
    localparam PAYLOAD_IMM_MSB = PAYLOAD_IMM_LSB + `REG_DATA_WIDTH - 1;
    localparam PAYLOAD_PC_LSB = PAYLOAD_IMM_MSB + 1;
    localparam PAYLOAD_PC_MSB = PAYLOAD_PC_LSB + `INST_ADDR_WIDTH - 1;
    localparam PAYLOAD_WIDTH = PAYLOAD_PC_MSB + 1;

    wire rename_ready;
    wire iq_ready;
    wire rob_ready;
    wire dispatch_fire = dispatch_ready_o &&
                         (dispatch_valid0_i || dispatch_valid1_i);
    assign dispatch_ready_o = rename_ready && iq_ready && rob_ready && !flush_i;

    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src1_phys0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src2_phys0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst_phys0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] stale_phys0;
    wire src1_ready0;
    wire src2_ready0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src1_phys1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src2_phys1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst_phys1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] stale_phys1;
    wire src1_ready1;
    wire src2_ready1;

    wire [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag0;
    wire [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_phys0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_stale0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_phys1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_stale1;

    reg wb_valid0;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_dst0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] wb_rob_tag0;
    reg [`REG_DATA_WIDTH-1:0] wb_data0;
    reg [`INST_ADDR_WIDTH-1:0] wb_pc0;
    reg wb_valid1;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_dst1;
    reg [`OOO_ROB_TAG_WIDTH-1:0] wb_rob_tag1;
    reg [`REG_DATA_WIDTH-1:0] wb_data1;
    reg [`INST_ADDR_WIDTH-1:0] wb_pc1;

    wire wakeup_valid0 = wb_valid0 && (wb_dst0 != 0);
    wire wakeup_valid1 = wb_valid1 && (wb_dst1 != 0);
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] sync_phys;
    wire sync_fire = sync_valid_i && sync_ready_o;
    assign sync_ready_o = empty_o && !wb_valid0 && !wb_valid1 && !flush_i;

    ooo_rename u_rename (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .rename_accept_i(dispatch_fire),
        .sync_valid_i(sync_fire),
        .sync_arch_i(sync_arch_i),
        .sync_phys_o(sync_phys),
        .rename_valid0_i(dispatch_valid0_i),
        .src1_arch0_i(dispatch_src1_arch0_i),
        .src2_arch0_i(dispatch_src2_arch0_i),
        .src1_used0_i(dispatch_src1_used0_i),
        .src2_used0_i(dispatch_src2_used0_i),
        .dst_arch0_i(dispatch_dst_arch0_i),
        .dst_we0_i(dispatch_dst_we0_i),
        .rename_valid1_i(dispatch_valid1_i),
        .src1_arch1_i(dispatch_src1_arch1_i),
        .src2_arch1_i(dispatch_src2_arch1_i),
        .src1_used1_i(dispatch_src1_used1_i),
        .src2_used1_i(dispatch_src2_used1_i),
        .dst_arch1_i(dispatch_dst_arch1_i),
        .dst_we1_i(dispatch_dst_we1_i),
        .rename_ready_o(rename_ready),
        .src1_phys0_o(src1_phys0),
        .src2_phys0_o(src2_phys0),
        .src1_ready0_o(src1_ready0),
        .src2_ready0_o(src2_ready0),
        .dst_phys0_o(dst_phys0),
        .stale_phys0_o(stale_phys0),
        .src1_phys1_o(src1_phys1),
        .src2_phys1_o(src2_phys1),
        .src1_ready1_o(src1_ready1),
        .src2_ready1_o(src2_ready1),
        .dst_phys1_o(dst_phys1),
        .stale_phys1_o(stale_phys1),
        .commit_valid0_i(retire_valid0_o),
        .commit_we0_i(retire_we0_o),
        .commit_arch0_i(retire_arch0_o),
        .commit_phys0_i(retire_phys0),
        .commit_stale0_i(retire_stale0),
        .commit_valid1_i(retire_valid1_o),
        .commit_we1_i(retire_we1_o),
        .commit_arch1_i(retire_arch1_o),
        .commit_phys1_i(retire_phys1),
        .commit_stale1_i(retire_stale1),
        .wb_valid0_i(wakeup_valid0),
        .wb_phys0_i(wb_dst0),
        .wb_valid1_i(wakeup_valid1),
        .wb_phys1_i(wb_dst1)
    );

    wire [PAYLOAD_WIDTH-1:0] dispatch_payload0 = {
        dispatch_pc0_i,
        dispatch_imm0_i,
        dispatch_op2_imm0_i,
        dispatch_op1_pc0_i,
        dispatch_branch_op0_i,
        dispatch_store_op0_i,
        dispatch_load_op0_i,
        dispatch_mul_op0_i,
        dispatch_alu_op0_i
    };
    wire [PAYLOAD_WIDTH-1:0] dispatch_payload1 = {
        dispatch_pc1_i,
        dispatch_imm1_i,
        dispatch_op2_imm1_i,
        dispatch_op1_pc1_i,
        dispatch_branch_op1_i,
        dispatch_store_op1_i,
        dispatch_load_op1_i,
        dispatch_mul_op1_i,
        dispatch_alu_op1_i
    };

    wire iq_issue_valid0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_src1_0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_src2_0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_dst0;
    wire [`OOO_ROB_TAG_WIDTH-1:0] iq_issue_rob_tag0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask0;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [PAYLOAD_WIDTH-1:0] iq_issue_payload0;
    wire iq_issue_valid1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_src1_1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_src2_1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] iq_issue_dst1;
    wire [`OOO_ROB_TAG_WIDTH-1:0] iq_issue_rob_tag1;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask1;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [PAYLOAD_WIDTH-1:0] iq_issue_payload1;
    wire iq_issue_accept0;
    wire iq_issue_is_load0;
    wire load_query_safe;
    wire iq_empty;
    wire load_ready;
    wire load_done;
    wire store_ready;
    wire store_busy;
    wire [3:0] load_query_forward_mask;
    wire [31:0] load_query_forward_data;
    wire direct_issue0_candidate;
    wire load_query_from_direct;
    wire load_query_valid;
    wire [`OOO_ROB_TAG_WIDTH-1:0] load_query_rob_tag;
    wire [`REG_DATA_WIDTH-1:0] load_query_addr;
    wire [4:0] load_query_op;
    wire dispatch_is_load0 = (dispatch_load_op0_i != 0);
    wire dispatch_is_load1 = (dispatch_load_op1_i != 0);
    wire dispatch_is_store0 = (dispatch_store_op0_i != 0);
    wire dispatch_is_store1 = (dispatch_store_op1_i != 0);
    wire dispatch_is_memory0 = dispatch_is_load0 || dispatch_is_store0;
    wire dispatch_is_memory1 = dispatch_is_load1 || dispatch_is_store1;
    wire memory_ready = load_ready && store_ready;
    assign direct_issue0_candidate =
        dispatch_fire && iq_empty && dispatch_valid0_i &&
        src1_ready0 && src2_ready0 && !load_done &&
        (!dispatch_is_memory0 || memory_ready);
    assign load_query_from_direct =
        direct_issue0_candidate && dispatch_is_load0;
    wire direct_issue0 = direct_issue0_candidate &&
                         (!dispatch_is_load0 || load_query_safe);
    wire direct_issue1 = dispatch_fire && iq_empty && dispatch_valid1_i &&
                         src1_ready1 && src2_ready1 && !load_done &&
                         !dispatch_is_memory1;
    wire [`OOO_FU_MASK_WIDTH-1:0] alu_fu_mask =
        {{(`OOO_FU_MASK_WIDTH-1){1'b0}}, 1'b1} << `OOO_FU_ALU;
    wire [`OOO_FU_MASK_WIDTH-1:0] load_fu_mask =
        {{(`OOO_FU_MASK_WIDTH-1){1'b0}}, 1'b1} << `OOO_FU_MEMORY;
    wire [`OOO_FU_MASK_WIDTH-1:0] dispatch_fu_mask0 =
        dispatch_is_memory0 ? load_fu_mask : alu_fu_mask;
    wire [`OOO_FU_MASK_WIDTH-1:0] dispatch_fu_mask1 =
        dispatch_is_memory1 ? load_fu_mask : alu_fu_mask;
    wire [`OOO_FU_MASK_WIDTH-1:0] issue0_fu_mask =
        load_done ? {`OOO_FU_MASK_WIDTH{1'b0}} :
        (alu_fu_mask | (memory_ready ? load_fu_mask :
                        {`OOO_FU_MASK_WIDTH{1'b0}}));
    wire [`OOO_FU_MASK_WIDTH-1:0] issue1_fu_mask =
        load_done ? {`OOO_FU_MASK_WIDTH{1'b0}} : alu_fu_mask;

    ooo_issue_queue #(
        .PAYLOAD_WIDTH(PAYLOAD_WIDTH)
    ) u_issue_queue (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .dispatch_accept_i(dispatch_fire),
        .dispatch_bypass0_i(direct_issue0),
        .dispatch_bypass1_i(direct_issue1),
        .dispatch_valid0_i(dispatch_valid0_i),
        .dispatch_src1_0_i(src1_phys0),
        .dispatch_src2_0_i(src2_phys0),
        .dispatch_src1_ready0_i(src1_ready0),
        .dispatch_src2_ready0_i(src2_ready0),
        .dispatch_dst0_i(dst_phys0),
        .dispatch_rob_tag0_i(alloc_tag0),
        .dispatch_fu_mask0_i(dispatch_fu_mask0),
        .dispatch_payload0_i(dispatch_payload0),
        .dispatch_valid1_i(dispatch_valid1_i),
        .dispatch_src1_1_i(src1_phys1),
        .dispatch_src2_1_i(src2_phys1),
        .dispatch_src1_ready1_i(src1_ready1),
        .dispatch_src2_ready1_i(src2_ready1),
        .dispatch_dst1_i(dst_phys1),
        .dispatch_rob_tag1_i(alloc_tag1),
        .dispatch_fu_mask1_i(dispatch_fu_mask1),
        .dispatch_payload1_i(dispatch_payload1),
        .dispatch_ready_o(iq_ready),
        .wakeup_valid0_i(wakeup_valid0),
        .wakeup_dst0_i(wb_dst0),
        .wakeup_valid1_i(wakeup_valid1),
        .wakeup_dst1_i(wb_dst1),
        .issue_accept0_i(iq_issue_accept0),
        .issue_fu_mask0_i(issue0_fu_mask),
        .issue_valid0_o(iq_issue_valid0),
        .issue_src1_0_o(iq_issue_src1_0),
        .issue_src2_0_o(iq_issue_src2_0),
        .issue_dst0_o(iq_issue_dst0),
        .issue_rob_tag0_o(iq_issue_rob_tag0),
        .issue_fu_mask0_o(issue_fu_mask0),
        .issue_payload0_o(iq_issue_payload0),
        .issue_accept1_i(1'b1),
        .issue_fu_mask1_i(issue1_fu_mask),
        .issue_valid1_o(iq_issue_valid1),
        .issue_src1_1_o(iq_issue_src1_1),
        .issue_src2_1_o(iq_issue_src2_1),
        .issue_dst1_o(iq_issue_dst1),
        .issue_rob_tag1_o(iq_issue_rob_tag1),
        .issue_fu_mask1_o(issue_fu_mask1),
        .issue_payload1_o(iq_issue_payload1),
        .empty_o(iq_empty)
    );

    wire issue_valid0 = direct_issue0 ||
                        (iq_issue_valid0 && iq_issue_accept0);
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src1_0 =
        direct_issue0_candidate ? src1_phys0 : iq_issue_src1_0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src2_0 =
        direct_issue0_candidate ? src2_phys0 : iq_issue_src2_0;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_dst0 =
        direct_issue0 ? dst_phys0 : iq_issue_dst0;
    wire [`OOO_ROB_TAG_WIDTH-1:0] issue_rob_tag0 =
        direct_issue0 ? alloc_tag0 : iq_issue_rob_tag0;
    wire [PAYLOAD_WIDTH-1:0] issue_payload0 =
        direct_issue0 ? dispatch_payload0 : iq_issue_payload0;
    wire issue_valid1 = direct_issue1 || iq_issue_valid1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src1_1 =
        direct_issue1 ? src1_phys1 : iq_issue_src1_1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src2_1 =
        direct_issue1 ? src2_phys1 : iq_issue_src2_1;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_dst1 =
        direct_issue1 ? dst_phys1 : iq_issue_dst1;
    wire [`OOO_ROB_TAG_WIDTH-1:0] issue_rob_tag1 =
        direct_issue1 ? alloc_tag1 : iq_issue_rob_tag1;
    wire [PAYLOAD_WIDTH-1:0] issue_payload1 =
        direct_issue1 ? dispatch_payload1 : iq_issue_payload1;

    wire [`REG_DATA_WIDTH-1:0] issue_src1_data0;
    wire [`REG_DATA_WIDTH-1:0] issue_src2_data0;
    wire [`REG_DATA_WIDTH-1:0] issue_src1_data1;
    wire [`REG_DATA_WIDTH-1:0] issue_src2_data1;

    ooo_prf u_prf (
        .clk(clk),
        .rst_n(rst_n),
        .raddr0_i(issue_src1_0),
        .raddr1_i(issue_src2_0),
        .raddr2_i(issue_src1_1),
        .raddr3_i(issue_src2_1),
        .rdata0_o(issue_src1_data0),
        .rdata1_o(issue_src2_data0),
        .rdata2_o(issue_src1_data1),
        .rdata3_o(issue_src2_data1),
        .wb_valid0_i(sync_fire || wakeup_valid0),
        .wb_addr0_i(sync_fire ? sync_phys : wb_dst0),
        .wb_data0_i(sync_fire ? sync_data_i : wb_data0),
        .wb_valid1_i(wakeup_valid1),
        .wb_addr1_i(wb_dst1),
        .wb_data1_i(wb_data1)
    );

    wire [`REG_DATA_WIDTH-1:0] issue_result0;
    wire [`REG_DATA_WIDTH-1:0] issue_result1;
    wire [3:0] issue_mul_op0 =
        issue_payload0[PAYLOAD_MUL_MSB:PAYLOAD_MUL_LSB];
    wire [3:0] issue_mul_op1 =
        issue_payload1[PAYLOAD_MUL_MSB:PAYLOAD_MUL_LSB];
    wire [4:0] issue_load_op0 =
        issue_payload0[PAYLOAD_LOAD_MSB:PAYLOAD_LOAD_LSB];
    wire [4:0] issue_load_op1 =
        issue_payload1[PAYLOAD_LOAD_MSB:PAYLOAD_LOAD_LSB];
    wire [2:0] issue_store_op0 =
        issue_payload0[PAYLOAD_STORE_MSB:PAYLOAD_STORE_LSB];
    wire [2:0] issue_store_op1 =
        issue_payload1[PAYLOAD_STORE_MSB:PAYLOAD_STORE_LSB];
    wire [5:0] issue_branch_op0 =
        issue_payload0[PAYLOAD_BRANCH_MSB:PAYLOAD_BRANCH_LSB];
    wire [5:0] issue_branch_op1 =
        issue_payload1[PAYLOAD_BRANCH_MSB:PAYLOAD_BRANCH_LSB];
    wire [`INST_ADDR_WIDTH-1:0] issue_pc0 =
        issue_payload0[PAYLOAD_PC_MSB:PAYLOAD_PC_LSB];
    wire [`INST_ADDR_WIDTH-1:0] issue_pc1 =
        issue_payload1[PAYLOAD_PC_MSB:PAYLOAD_PC_LSB];
    wire issue_is_load0 = (issue_load_op0 != 0);
    wire issue_is_store0 = (issue_store_op0 != 0);
    /* verilator lint_off UNUSEDSIGNAL */
    wire issue_is_load1 = (issue_load_op1 != 0);
    wire issue_is_store1 = (issue_store_op1 != 0);
    /* verilator lint_on UNUSEDSIGNAL */
    assign iq_issue_is_load0 =
        (iq_issue_payload0[PAYLOAD_LOAD_MSB:PAYLOAD_LOAD_LSB] != 0);
    assign iq_issue_accept0 = !iq_issue_is_load0 ||
                              (!load_query_from_direct && load_query_safe);

    function automatic branch_taken;
        input [`REG_DATA_WIDTH-1:0] operand1;
        input [`REG_DATA_WIDTH-1:0] operand2;
        input [5:0] op;
        begin
            branch_taken =
                (op[0] && (operand1 == operand2)) ||
                (op[1] && (operand1 != operand2)) ||
                (op[2] && ($signed(operand1) < $signed(operand2))) ||
                (op[3] && ($signed(operand1) >= $signed(operand2))) ||
                (op[4] && (operand1 < operand2)) ||
                (op[5] && (operand1 >= operand2));
        end
    endfunction

    ooo_alu u_alu0 (
        .src1_i(issue_src1_data0),
        .src2_i(issue_src2_data0),
        .pc_i(issue_pc0),
        .imm_i(issue_payload0[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB]),
        .op1_pc_i(issue_payload0[PAYLOAD_OP1_PC]),
        .op2_imm_i(issue_payload0[PAYLOAD_OP2_IMM]),
        .op_i(issue_payload0[PAYLOAD_OP_MSB:PAYLOAD_OP_LSB]),
        .result_o(issue_result0)
    );

    ooo_alu u_alu1 (
        .src1_i(issue_src1_data1),
        .src2_i(issue_src2_data1),
        .pc_i(issue_pc1),
        .imm_i(issue_payload1[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB]),
        .op1_pc_i(issue_payload1[PAYLOAD_OP1_PC]),
        .op2_imm_i(issue_payload1[PAYLOAD_OP2_IMM]),
        .op_i(issue_payload1[PAYLOAD_OP_MSB:PAYLOAD_OP_LSB]),
        .result_o(issue_result1)
    );

    function automatic [`REG_DATA_WIDTH-1:0] mul_result;
        input [`REG_DATA_WIDTH-1:0] operand1;
        input [`REG_DATA_WIDTH-1:0] operand2;
        input [3:0] op;
        reg operand1_signed;
        reg operand2_signed;
        reg operand1_negative;
        reg operand2_negative;
        reg [`REG_DATA_WIDTH-1:0] operand1_abs;
        reg [`REG_DATA_WIDTH-1:0] operand2_abs;
        reg [`DOUBLE_REG_WIDTH-1:0] product_abs;
        reg [`DOUBLE_REG_WIDTH-1:0] product;
        begin
            operand1_signed = op[0] || op[1] || op[2];
            operand2_signed = op[0] || op[1];
            operand1_negative = operand1_signed && operand1[31];
            operand2_negative = operand2_signed && operand2[31];
            operand1_abs = operand1_negative ? -operand1 : operand1;
            operand2_abs = operand2_negative ? -operand2 : operand2;
            product_abs = operand1_abs * operand2_abs;
            product = (operand1_negative ^ operand2_negative) ?
                      -product_abs : product_abs;
            mul_result = op[0] ? product[31:0] : product[63:32];
        end
    endfunction

    wire [`REG_DATA_WIDTH-1:0] execute_result0 =
        (issue_branch_op0 != 0) ?
        (branch_taken(issue_src1_data0, issue_src2_data0, issue_branch_op0) ?
         issue_pc0 + issue_payload0[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB] :
         issue_pc0 + 4) :
        (issue_mul_op0 != 0) ?
        mul_result(issue_src1_data0, issue_src2_data0, issue_mul_op0) :
        issue_result0;
    wire [`REG_DATA_WIDTH-1:0] execute_result1 =
        (issue_branch_op1 != 0) ?
        (branch_taken(issue_src1_data1, issue_src2_data1, issue_branch_op1) ?
         issue_pc1 + issue_payload1[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB] :
         issue_pc1 + 4) :
        (issue_mul_op1 != 0) ?
        mul_result(issue_src1_data1, issue_src2_data1, issue_mul_op1) :
        issue_result1;

    wire [`INST_ADDR_WIDTH-1:0] load_done_pc;
    wire [`OOO_ROB_TAG_WIDTH-1:0] load_done_rob_tag;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] load_done_dst;
    wire [`REG_DATA_WIDTH-1:0] load_done_data;
    wire load_busy;
    wire store_commit_done;
    wire [`OOO_ROB_TAG_WIDTH-1:0] store_commit_done_tag;
    wire store_head_valid;
    wire [`OOO_ROB_TAG_WIDTH-1:0] store_head_tag;
    assign load_query_valid =
        load_query_from_direct || (iq_issue_valid0 && iq_issue_is_load0);
    assign load_query_rob_tag =
        load_query_from_direct ? alloc_tag0 : iq_issue_rob_tag0;
    assign load_query_addr =
        issue_src1_data0 +
        (load_query_from_direct ?
         dispatch_imm0_i :
         iq_issue_payload0[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB]);
    assign load_query_op =
        load_query_from_direct ?
        dispatch_load_op0_i :
        iq_issue_payload0[PAYLOAD_LOAD_MSB:PAYLOAD_LOAD_LSB];

    ooo_load_unit u_load_unit (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .req_valid_i(issue_valid0 && issue_is_load0),
        .req_ready_o(load_ready),
        .req_pc_i(issue_pc0),
        .req_rob_tag_i(issue_rob_tag0),
        .req_dst_i(issue_dst0),
        .req_addr_i(issue_src1_data0 +
                    issue_payload0[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB]),
        .req_op_i(issue_load_op0),
        .req_forward_mask_i(load_query_forward_mask),
        .req_forward_data_i(load_query_forward_data),
        .done_o(load_done),
        .done_pc_o(load_done_pc),
        .done_rob_tag_o(load_done_rob_tag),
        .done_dst_o(load_done_dst),
        .done_data_o(load_done_data),
        .busy_o(load_busy),
        .M_AXI_ARADDR(M_AXI_ARADDR),
        .M_AXI_ARPROT(M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

    ooo_store_unit u_store_unit (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .alloc_accept_i(dispatch_fire),
        .alloc_valid0_i(dispatch_valid0_i && dispatch_is_store0),
        .alloc_rob_tag0_i(alloc_tag0),
        .alloc_valid1_i(dispatch_valid1_i && dispatch_is_store1),
        .alloc_rob_tag1_i(alloc_tag1),
        .req_valid_i(issue_valid0 && issue_is_store0),
        .req_ready_o(store_ready),
        .req_rob_tag_i(issue_rob_tag0),
        .req_addr_i(issue_src1_data0 +
                    issue_payload0[PAYLOAD_IMM_MSB:PAYLOAD_IMM_LSB]),
        .req_data_i(issue_src2_data0),
        .req_op_i(issue_store_op0),
        .commit_valid_i(store_head_valid),
        .commit_rob_tag_i(store_head_tag),
        .commit_done_o(store_commit_done),
        .commit_done_rob_tag_o(store_commit_done_tag),
        .busy_o(store_busy),
        .load_query_valid_i(load_query_valid),
        .load_query_rob_tag_i(load_query_rob_tag),
        .load_query_addr_i(load_query_addr),
        .load_query_op_i(load_query_op),
        .load_query_safe_o(load_query_safe),
        .load_query_forward_mask_o(load_query_forward_mask),
        .load_query_forward_data_o(load_query_forward_data),
        .M_AXI_AWADDR(M_AXI_AWADDR),
        .M_AXI_AWPROT(M_AXI_AWPROT),
        .M_AXI_AWVALID(M_AXI_AWVALID),
        .M_AXI_AWREADY(M_AXI_AWREADY),
        .M_AXI_WDATA(M_AXI_WDATA),
        .M_AXI_WSTRB(M_AXI_WSTRB),
        .M_AXI_WVALID(M_AXI_WVALID),
        .M_AXI_WREADY(M_AXI_WREADY),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID),
        .M_AXI_BREADY(M_AXI_BREADY)
    );
    assign mem_busy_o = load_busy || store_busy;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || flush_i) begin
            wb_valid0 <= 1'b0;
            wb_dst0 <= 0;
            wb_rob_tag0 <= 0;
            wb_data0 <= 0;
            wb_pc0 <= 0;
            wb_valid1 <= 1'b0;
            wb_dst1 <= 0;
            wb_rob_tag1 <= 0;
            wb_data1 <= 0;
            wb_pc1 <= 0;
        end else if (load_done) begin
            wb_valid0 <= 1'b1;
            wb_dst0 <= load_done_dst;
            wb_rob_tag0 <= load_done_rob_tag;
            wb_data0 <= load_done_data;
            wb_pc0 <= load_done_pc;
            wb_valid1 <= 1'b0;
            wb_dst1 <= 0;
            wb_rob_tag1 <= 0;
            wb_data1 <= 0;
            wb_pc1 <= 0;
        end else begin
            wb_valid0 <= issue_valid0 && !issue_is_load0;
            wb_dst0 <= issue_dst0;
            wb_rob_tag0 <= issue_rob_tag0;
            wb_data0 <= execute_result0;
            wb_pc0 <= issue_pc0;
            wb_valid1 <= issue_valid1;
            wb_dst1 <= issue_dst1;
            wb_rob_tag1 <= issue_rob_tag1;
            wb_data1 <= execute_result1;
            wb_pc1 <= issue_pc1;
        end
    end

    assign complete_valid0_o = wb_valid0;
    assign complete_pc0_o = wb_pc0;
    assign complete_valid1_o = wb_valid1;
    assign complete_pc1_o = wb_pc1;

    /* verilator lint_off UNUSEDSIGNAL */
    wire retire_serial0;
    wire retire_serial1;
    /* verilator lint_on UNUSEDSIGNAL */
    wire rob_empty;
    assign empty_o = rob_empty && !load_busy && !store_busy;

    ooo_rob u_rob (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .alloc_accept_i(dispatch_fire),
        .alloc_valid0_i(dispatch_valid0_i),
        .alloc_pc0_i(dispatch_pc0_i),
        .alloc_we0_i(dispatch_dst_we0_i),
        .alloc_arch0_i(dispatch_dst_arch0_i),
        .alloc_phys0_i(dst_phys0),
        .alloc_stale0_i(stale_phys0),
        .alloc_serial0_i(1'b0),
        .alloc_store0_i(dispatch_store_op0_i != 0),
        .alloc_branch0_i(dispatch_control_flow0_i),
        .alloc_cond_branch0_i(dispatch_branch_op0_i != 0),
        .alloc_next_pc0_i(dispatch_next_pc0_i),
        .alloc_valid1_i(dispatch_valid1_i),
        .alloc_pc1_i(dispatch_pc1_i),
        .alloc_we1_i(dispatch_dst_we1_i),
        .alloc_arch1_i(dispatch_dst_arch1_i),
        .alloc_phys1_i(dst_phys1),
        .alloc_stale1_i(stale_phys1),
        .alloc_serial1_i(1'b0),
        .alloc_store1_i(dispatch_store_op1_i != 0),
        .alloc_branch1_i(dispatch_control_flow1_i),
        .alloc_cond_branch1_i(dispatch_branch_op1_i != 0),
        .alloc_next_pc1_i(dispatch_next_pc1_i),
        .alloc_ready_o(rob_ready),
        .alloc_tag0_o(alloc_tag0),
        .alloc_tag1_o(alloc_tag1),
        .complete_valid0_i(wb_valid0),
        .complete_tag0_i(wb_rob_tag0),
        .complete_data0_i(wb_data0),
        .complete_valid1_i(wb_valid1),
        .complete_tag1_i(wb_rob_tag1),
        .complete_data1_i(wb_data1),
        .store_commit_done_i(store_commit_done),
        .store_commit_tag_i(store_commit_done_tag),
        .store_head_valid_o(store_head_valid),
        .store_head_tag_o(store_head_tag),
        .store_pending_o(store_pending_o),
        .retire_valid0_o(retire_valid0_o),
        .retire_pc0_o(retire_pc0_o),
        .retire_we0_o(retire_we0_o),
        .retire_arch0_o(retire_arch0_o),
        .retire_phys0_o(retire_phys0),
        .retire_stale0_o(retire_stale0),
        .retire_data0_o(retire_data0_o),
        .retire_serial0_o(retire_serial0),
        .retire_branch0_o(retire_control_flow0_o),
        .retire_cond_branch0_o(retire_cond_branch0_o),
        .retire_mispredict0_o(retire_mispredict0_o),
        .retire_next_pc0_o(retire_next_pc0_o),
        .retire_valid1_o(retire_valid1_o),
        .retire_pc1_o(retire_pc1_o),
        .retire_we1_o(retire_we1_o),
        .retire_arch1_o(retire_arch1_o),
        .retire_phys1_o(retire_phys1),
        .retire_stale1_o(retire_stale1),
        .retire_data1_o(retire_data1_o),
        .retire_serial1_o(retire_serial1),
        .retire_branch1_o(retire_control_flow1_o),
        .retire_cond_branch1_o(retire_cond_branch1_o),
        .retire_mispredict1_o(retire_mispredict1_o),
        .retire_next_pc1_o(retire_next_pc1_o),
        .empty_o(rob_empty),
        .entry_count_o(rob_count_o)
    );

endmodule
