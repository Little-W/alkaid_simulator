/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_alu_pipeline (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire sync_valid_i,
    input wire [`REG_ADDR_WIDTH-1:0] sync_arch_i,
    input wire [`REG_DATA_WIDTH-1:0] sync_data_i,
    output wire sync_ready_o,

    input wire inst_valid0_i,
    input wire [`INST_DATA_WIDTH-1:0] inst0_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc0_i,
    input wire pred_branch0_i,
    input wire inst_valid1_i,
    input wire [`INST_DATA_WIDTH-1:0] inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc1_i,
    input wire pred_branch1_i,
    output wire input_ready_o,
    output wire unsupported0_o,
    output wire unsupported1_o,

    output wire complete_valid0_o,
    output wire [`INST_ADDR_WIDTH-1:0] complete_pc0_o,
    output wire complete_valid1_o,
    output wire [`INST_ADDR_WIDTH-1:0] complete_pc1_o,
    output wire retire_valid0_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_pc0_o,
    output wire retire_we0_o,
    output wire [`REG_ADDR_WIDTH-1:0] retire_arch0_o,
    output wire [`REG_DATA_WIDTH-1:0] retire_data0_o,
    output wire retire_valid1_o,
    output wire [`INST_ADDR_WIDTH-1:0] retire_pc1_o,
    output wire retire_we1_o,
    output wire [`REG_ADDR_WIDTH-1:0] retire_arch1_o,
    output wire [`REG_DATA_WIDTH-1:0] retire_data1_o,
    output wire empty_o,
    output wire [`OOO_ROB_INDEX_WIDTH:0] rob_count_o
);

    wire uop_valid0;
    wire [`INST_ADDR_WIDTH-1:0] uop_pc0;
    wire [`REG_ADDR_WIDTH-1:0] uop_src1_arch0;
    wire [`REG_ADDR_WIDTH-1:0] uop_src2_arch0;
    wire uop_src1_used0;
    wire uop_src2_used0;
    wire [`REG_ADDR_WIDTH-1:0] uop_dst_arch0;
    wire uop_dst_we0;
    wire [`REG_DATA_WIDTH-1:0] uop_imm0;
    wire uop_op1_pc0;
    wire uop_op2_imm0;
    wire [`ALU_OP_WIDTH-1:0] uop_alu_op0;
    wire [3:0] uop_mul_op0;
    wire [4:0] uop_load_op0;
    wire [2:0] uop_store_op0;
    wire [5:0] uop_branch_op0;
    wire uop_control_flow0;
    wire [`INST_ADDR_WIDTH-1:0] uop_next_pc0;
    wire uop_valid1;
    wire [`INST_ADDR_WIDTH-1:0] uop_pc1;
    wire [`REG_ADDR_WIDTH-1:0] uop_src1_arch1;
    wire [`REG_ADDR_WIDTH-1:0] uop_src2_arch1;
    wire uop_src1_used1;
    wire uop_src2_used1;
    wire [`REG_ADDR_WIDTH-1:0] uop_dst_arch1;
    wire uop_dst_we1;
    wire [`REG_DATA_WIDTH-1:0] uop_imm1;
    wire uop_op1_pc1;
    wire uop_op2_imm1;
    wire [`ALU_OP_WIDTH-1:0] uop_alu_op1;
    wire [3:0] uop_mul_op1;
    wire [4:0] uop_load_op1;
    wire [2:0] uop_store_op1;
    wire [5:0] uop_branch_op1;
    wire uop_control_flow1;
    wire [`INST_ADDR_WIDTH-1:0] uop_next_pc1;

    ooo_dual_decode u_dual_decode (
        .rst_n(rst_n),
        .inst_valid0_i(inst_valid0_i),
        .inst0_i(inst0_i),
        .pc0_i(pc0_i),
        .pred_branch0_i(pred_branch0_i),
        .uop_valid0_o(uop_valid0),
        .unsupported0_o(unsupported0_o),
        .uop_pc0_o(uop_pc0),
        .uop_src1_arch0_o(uop_src1_arch0),
        .uop_src2_arch0_o(uop_src2_arch0),
        .uop_src1_used0_o(uop_src1_used0),
        .uop_src2_used0_o(uop_src2_used0),
        .uop_dst_arch0_o(uop_dst_arch0),
        .uop_dst_we0_o(uop_dst_we0),
        .uop_imm0_o(uop_imm0),
        .uop_op1_pc0_o(uop_op1_pc0),
        .uop_op2_imm0_o(uop_op2_imm0),
        .uop_alu_op0_o(uop_alu_op0),
        .uop_mul_op0_o(uop_mul_op0),
        .uop_load_op0_o(uop_load_op0),
        .uop_store_op0_o(uop_store_op0),
        .uop_branch_op0_o(uop_branch_op0),
        .uop_control_flow0_o(uop_control_flow0),
        .uop_next_pc0_o(uop_next_pc0),
        .inst_valid1_i(inst_valid1_i),
        .inst1_i(inst1_i),
        .pc1_i(pc1_i),
        .pred_branch1_i(pred_branch1_i),
        .uop_valid1_o(uop_valid1),
        .unsupported1_o(unsupported1_o),
        .uop_pc1_o(uop_pc1),
        .uop_src1_arch1_o(uop_src1_arch1),
        .uop_src2_arch1_o(uop_src2_arch1),
        .uop_src1_used1_o(uop_src1_used1),
        .uop_src2_used1_o(uop_src2_used1),
        .uop_dst_arch1_o(uop_dst_arch1),
        .uop_dst_we1_o(uop_dst_we1),
        .uop_imm1_o(uop_imm1),
        .uop_op1_pc1_o(uop_op1_pc1),
        .uop_op2_imm1_o(uop_op2_imm1),
        .uop_alu_op1_o(uop_alu_op1),
        .uop_mul_op1_o(uop_mul_op1),
        .uop_load_op1_o(uop_load_op1),
        .uop_store_op1_o(uop_store_op1),
        .uop_branch_op1_o(uop_branch_op1),
        .uop_control_flow1_o(uop_control_flow1),
        .uop_next_pc1_o(uop_next_pc1)
    );

    wire pair_supported = !unsupported0_o && !unsupported1_o;
    wire backend_ready;
    assign input_ready_o = backend_ready && pair_supported;

    ooo_int_backend u_backend (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .sync_valid_i(sync_valid_i),
        .sync_arch_i(sync_arch_i),
        .sync_data_i(sync_data_i),
        .sync_ready_o(sync_ready_o),
        .dispatch_valid0_i(uop_valid0 && pair_supported),
        .dispatch_pc0_i(uop_pc0),
        .dispatch_src1_arch0_i(uop_src1_arch0),
        .dispatch_src2_arch0_i(uop_src2_arch0),
        .dispatch_src1_used0_i(uop_src1_used0),
        .dispatch_src2_used0_i(uop_src2_used0),
        .dispatch_dst_arch0_i(uop_dst_arch0),
        .dispatch_dst_we0_i(uop_dst_we0),
        .dispatch_imm0_i(uop_imm0),
        .dispatch_op1_pc0_i(uop_op1_pc0),
        .dispatch_op2_imm0_i(uop_op2_imm0),
        .dispatch_alu_op0_i(uop_alu_op0),
        .dispatch_mul_op0_i(uop_mul_op0),
        .dispatch_load_op0_i(uop_load_op0),
        .dispatch_store_op0_i(uop_store_op0),
        .dispatch_branch_op0_i(uop_branch_op0),
        .dispatch_control_flow0_i(uop_control_flow0),
        .dispatch_next_pc0_i(uop_next_pc0),
        .dispatch_valid1_i(uop_valid1 && pair_supported),
        .dispatch_pc1_i(uop_pc1),
        .dispatch_src1_arch1_i(uop_src1_arch1),
        .dispatch_src2_arch1_i(uop_src2_arch1),
        .dispatch_src1_used1_i(uop_src1_used1),
        .dispatch_src2_used1_i(uop_src2_used1),
        .dispatch_dst_arch1_i(uop_dst_arch1),
        .dispatch_dst_we1_i(uop_dst_we1),
        .dispatch_imm1_i(uop_imm1),
        .dispatch_op1_pc1_i(uop_op1_pc1),
        .dispatch_op2_imm1_i(uop_op2_imm1),
        .dispatch_alu_op1_i(uop_alu_op1),
        .dispatch_mul_op1_i(uop_mul_op1),
        .dispatch_load_op1_i(uop_load_op1),
        .dispatch_store_op1_i(uop_store_op1),
        .dispatch_branch_op1_i(uop_branch_op1),
        .dispatch_control_flow1_i(uop_control_flow1),
        .dispatch_next_pc1_i(uop_next_pc1),
        .dispatch_ready_o(backend_ready),
        .complete_valid0_o(complete_valid0_o),
        .complete_pc0_o(complete_pc0_o),
        .complete_valid1_o(complete_valid1_o),
        .complete_pc1_o(complete_pc1_o),
        .retire_valid0_o(retire_valid0_o),
        .retire_pc0_o(retire_pc0_o),
        .retire_we0_o(retire_we0_o),
        .retire_arch0_o(retire_arch0_o),
        .retire_data0_o(retire_data0_o),
        .retire_control_flow0_o(),
        .retire_cond_branch0_o(),
        .retire_mispredict0_o(),
        .retire_next_pc0_o(),
        .retire_valid1_o(retire_valid1_o),
        .retire_pc1_o(retire_pc1_o),
        .retire_we1_o(retire_we1_o),
        .retire_arch1_o(retire_arch1_o),
        .retire_data1_o(retire_data1_o),
        .retire_control_flow1_o(),
        .retire_cond_branch1_o(),
        .retire_mispredict1_o(),
        .retire_next_pc1_o(),
        .empty_o(empty_o),
        .rob_count_o(rob_count_o),
        .mem_busy_o(),
        .store_pending_o(),
        .M_AXI_AWADDR(),
        .M_AXI_AWPROT(),
        .M_AXI_AWVALID(),
        .M_AXI_AWREADY(1'b0),
        .M_AXI_WDATA(),
        .M_AXI_WSTRB(),
        .M_AXI_WVALID(),
        .M_AXI_WREADY(1'b0),
        .M_AXI_BRESP(2'b0),
        .M_AXI_BVALID(1'b0),
        .M_AXI_BREADY(),
        .M_AXI_ARADDR(),
        .M_AXI_ARPROT(),
        .M_AXI_ARVALID(),
        .M_AXI_ARREADY(1'b0),
        .M_AXI_RDATA(32'b0),
        .M_AXI_RRESP(2'b0),
        .M_AXI_RVALID(1'b0),
        .M_AXI_RREADY()
    );

endmodule
