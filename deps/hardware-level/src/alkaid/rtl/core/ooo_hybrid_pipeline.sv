/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_hybrid_pipeline (
    input wire clk,
    input wire rst_n,
    input wire flush_i,

    input wire input_valid0_i,
    input wire [`INST_DATA_WIDTH-1:0] input_inst0_i,
    input wire [`INST_ADDR_WIDTH-1:0] input_pc0_i,
    input wire input_pred_branch0_i,
    input wire input_valid1_i,
    input wire [`INST_DATA_WIDTH-1:0] input_inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] input_pc1_i,
    input wire input_pred_branch1_i,
    output wire input_ready_o,

    output wire [`BUS_ADDR_WIDTH-1:0] csr_raddr_o,
    input wire [`REG_DATA_WIDTH-1:0] csr_rdata_i,
    output wire csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,

    output wire redirect_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] redirect_pc_o,

    output wire branch_update_valid0_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_update_pc0_o,
    output wire branch_update_taken0_o,
    output wire branch_update_valid1_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_update_pc1_o,
    output wire branch_update_taken1_o,

    output wire event_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] event_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] event_inst_o,
    output wire event_control_flow_o,
    output wire [`INST_ADDR_WIDTH-1:0] event_next_pc_o,
    output wire event_sys_ecall_o,
    output wire event_sys_ebreak_o,
    output wire event_sys_mret_o,
    output wire event_illegal_o,
    output wire event_misaligned_load_o,
    output wire event_misaligned_store_o,
    output wire event_misaligned_fetch_o,
    output wire [1:0] retire_count_o,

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

    output wire backend_empty_o,
    output wire busy_o,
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

    wire pipeline_flush;
    wire queue_valid0;
    wire [`INST_DATA_WIDTH-1:0] queue_inst0;
    wire [`INST_ADDR_WIDTH-1:0] queue_pc0;
    wire queue_pred0;
    wire queue_valid1;
    wire [`INST_DATA_WIDTH-1:0] queue_inst1;
    wire [`INST_ADDR_WIDTH-1:0] queue_pc1;
    wire queue_pred1;
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] queue_count;
    wire [1:0] queue_pop_count;

    ooo_fetch_queue u_fetch_queue (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(pipeline_flush),
        .input_valid0_i(input_valid0_i),
        .input_inst0_i(input_inst0_i),
        .input_pc0_i(input_pc0_i),
        .input_pred_branch0_i(input_pred_branch0_i),
        .input_valid1_i(input_valid1_i),
        .input_inst1_i(input_inst1_i),
        .input_pc1_i(input_pc1_i),
        .input_pred_branch1_i(input_pred_branch1_i),
        .input_ready_o(input_ready_o),
        .pop_count_i(queue_pop_count),
        .output_valid0_o(queue_valid0),
        .output_inst0_o(queue_inst0),
        .output_pc0_o(queue_pc0),
        .output_pred_branch0_o(queue_pred0),
        .output_valid1_o(queue_valid1),
        .output_inst1_o(queue_inst1),
        .output_pc1_o(queue_pc1),
        .output_pred_branch1_o(queue_pred1),
        .entry_count_o(queue_count)
    );

    wire uop_valid0;
    wire unsupported0;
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
    wire unsupported1;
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
        .inst_valid0_i(queue_valid0),
        .inst0_i(queue_inst0),
        .pc0_i(queue_pc0),
        .pred_branch0_i(queue_pred0),
        .uop_valid0_o(uop_valid0),
        .unsupported0_o(unsupported0),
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
        .inst_valid1_i(queue_valid1),
        .inst1_i(queue_inst1),
        .pc1_i(queue_pc1),
        .pred_branch1_i(queue_pred1),
        .uop_valid1_o(uop_valid1),
        .unsupported1_o(unsupported1),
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

    wire backend_ready;
    wire backend_sync_ready;
    wire backend_mem_busy;
    wire [31:0] backend_awaddr;
    wire [2:0] backend_awprot;
    wire backend_awvalid;
    wire [31:0] backend_wdata;
    wire [3:0] backend_wstrb;
    wire backend_wvalid;
    wire backend_bready;
    wire [31:0] backend_araddr;
    wire [2:0] backend_arprot;
    wire backend_arvalid;
    wire backend_rready;
    /* verilator lint_off UNUSEDSIGNAL */
    wire complete_valid0;
    wire [`INST_ADDR_WIDTH-1:0] complete_pc0;
    wire complete_valid1;
    wire [`INST_ADDR_WIDTH-1:0] complete_pc1;
    wire [`OOO_ROB_INDEX_WIDTH:0] backend_rob_count;
    /* verilator lint_on UNUSEDSIGNAL */
    wire backend_retire_control_flow0;
    wire backend_retire_cond_branch0;
    wire backend_retire_mispredict0;
    wire [`INST_ADDR_WIDTH-1:0] backend_retire_next_pc0;
    wire backend_retire_control_flow1;
    wire backend_retire_cond_branch1;
    wire backend_retire_mispredict1;
    wire [`INST_ADDR_WIDTH-1:0] backend_retire_next_pc1;
    reg pending_sync_valid;
    reg [`REG_ADDR_WIDTH-1:0] pending_sync_arch;
    reg [`REG_DATA_WIDTH-1:0] pending_sync_data;

    wire serial_ready;
    wire serial_busy;
    wire serial_mem_busy;
    wire serial_done;
    wire [`INST_ADDR_WIDTH-1:0] serial_done_pc;
    wire [`INST_DATA_WIDTH-1:0] serial_done_inst;
    wire serial_reg_we;
    wire [`REG_ADDR_WIDTH-1:0] serial_reg_arch;
    wire [`REG_DATA_WIDTH-1:0] serial_reg_data;
    wire serial_csr_we;
    wire [`BUS_ADDR_WIDTH-1:0] serial_csr_addr;
    wire [`REG_DATA_WIDTH-1:0] serial_csr_data;
    wire serial_jump;
    wire [`INST_ADDR_WIDTH-1:0] serial_jump_addr;
    wire serial_control_flow;
    wire [`INST_ADDR_WIDTH-1:0] serial_next_pc;
    wire serial_sys_ecall;
    wire serial_sys_ebreak;
    wire serial_sys_mret;
    wire serial_illegal;
    wire serial_misaligned_load;
    wire serial_misaligned_store;
    wire serial_misaligned_fetch;
    wire [31:0] serial_awaddr;
    wire [2:0] serial_awprot;
    wire serial_awvalid;
    wire [31:0] serial_wdata;
    wire [3:0] serial_wstrb;
    wire serial_wvalid;
    wire serial_bready;
    wire [31:0] serial_araddr;
    wire [2:0] serial_arprot;
    wire serial_arvalid;
    wire serial_rready;
    wire [`REG_ADDR_WIDTH-1:0] serial_rs1_arch;
    wire [`REG_ADDR_WIDTH-1:0] serial_rs2_arch;
    wire [`REG_DATA_WIDTH-1:0] serial_rs1_data;
    wire [`REG_DATA_WIDTH-1:0] serial_rs2_data;
    wire serial_csr_forward = serial_done && serial_csr_we &&
                              (serial_csr_addr == csr_raddr_o) &&
                              (serial_csr_addr[11:4] != 8'h7a);
    wire [`REG_DATA_WIDTH-1:0] serial_csr_rdata =
        serial_csr_forward ? serial_csr_data : csr_rdata_i;
    wire direct_sync_valid = serial_done && serial_reg_we &&
                             (serial_reg_arch != `ZeroReg);
    wire backend_sync_valid = pending_sync_valid || direct_sync_valid;
    wire [`REG_ADDR_WIDTH-1:0] backend_sync_arch =
        pending_sync_valid ? pending_sync_arch : serial_reg_arch;
    wire [`REG_DATA_WIDTH-1:0] backend_sync_data =
        pending_sync_valid ? pending_sync_data : serial_reg_data;
    wire pending_sync_fire = pending_sync_valid && backend_sync_ready;
    wire direct_sync_fire = direct_sync_valid && backend_sync_ready &&
                            !pending_sync_valid;

    wire serial_trap = serial_done &&
        (serial_sys_ecall || serial_sys_ebreak || serial_sys_mret ||
         serial_illegal || serial_misaligned_load ||
         serial_misaligned_store || serial_misaligned_fetch);
    wire backend_redirect = backend_retire_mispredict0 ||
                            backend_retire_mispredict1;
    assign redirect_valid_o = (serial_done && serial_jump) ||
                              backend_redirect;
    assign redirect_pc_o = (serial_done && serial_jump) ? serial_jump_addr :
                           (backend_retire_mispredict1 ?
                            backend_retire_next_pc1 :
                            backend_retire_next_pc0);
    assign pipeline_flush = flush_i || redirect_valid_o || serial_trap;

    wire [1:0] backend_retire_count =
        {1'b0, retire_valid0_o} + {1'b0, retire_valid1_o};
    wire backend_retiring_all =
        (backend_rob_count != 0) &&
        (backend_rob_count ==
         {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}}, backend_retire_count});
    wire backend_drained = !pending_sync_valid &&
                           ((backend_empty_o && backend_sync_ready) ||
                            backend_retiring_all);
    wire serial_start = queue_valid0 && unsupported0 && backend_drained &&
                        serial_ready && !pipeline_flush;
    wire dispatch_enable = !serial_busy && !pending_sync_valid &&
                           !pipeline_flush && !unsupported0;
    wire backend_dispatch_valid0 = uop_valid0 && dispatch_enable;
    wire backend_dispatch_valid1 = uop_valid1 && backend_dispatch_valid0 &&
                                   !unsupported1;
    wire backend_dispatch_fire = backend_ready && backend_dispatch_valid0;
    assign queue_pop_count = serial_start ? 2'd1 :
                             (backend_dispatch_fire ?
                              (backend_dispatch_valid1 ? 2'd2 : 2'd1) :
                              2'd0);

    ooo_int_backend u_backend (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(pipeline_flush),
        .sync_valid_i(backend_sync_valid),
        .sync_arch_i(backend_sync_arch),
        .sync_data_i(backend_sync_data),
        .sync_ready_o(backend_sync_ready),
        .dispatch_valid0_i(backend_dispatch_valid0),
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
        .dispatch_valid1_i(backend_dispatch_valid1),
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
        .complete_valid0_o(complete_valid0),
        .complete_pc0_o(complete_pc0),
        .complete_valid1_o(complete_valid1),
        .complete_pc1_o(complete_pc1),
        .retire_valid0_o(retire_valid0_o),
        .retire_pc0_o(retire_pc0_o),
        .retire_we0_o(retire_we0_o),
        .retire_arch0_o(retire_arch0_o),
        .retire_data0_o(retire_data0_o),
        .retire_control_flow0_o(backend_retire_control_flow0),
        .retire_cond_branch0_o(backend_retire_cond_branch0),
        .retire_mispredict0_o(backend_retire_mispredict0),
        .retire_next_pc0_o(backend_retire_next_pc0),
        .retire_valid1_o(retire_valid1_o),
        .retire_pc1_o(retire_pc1_o),
        .retire_we1_o(retire_we1_o),
        .retire_arch1_o(retire_arch1_o),
        .retire_data1_o(retire_data1_o),
        .retire_control_flow1_o(backend_retire_control_flow1),
        .retire_cond_branch1_o(backend_retire_cond_branch1),
        .retire_mispredict1_o(backend_retire_mispredict1),
        .retire_next_pc1_o(backend_retire_next_pc1),
        .empty_o(backend_empty_o),
        .rob_count_o(backend_rob_count),
        .mem_busy_o(backend_mem_busy),
        .store_pending_o(),
        .M_AXI_AWADDR(backend_awaddr),
        .M_AXI_AWPROT(backend_awprot),
        .M_AXI_AWVALID(backend_awvalid),
        .M_AXI_AWREADY(M_AXI_AWREADY && !serial_busy),
        .M_AXI_WDATA(backend_wdata),
        .M_AXI_WSTRB(backend_wstrb),
        .M_AXI_WVALID(backend_wvalid),
        .M_AXI_WREADY(M_AXI_WREADY && !serial_busy),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID && !serial_busy),
        .M_AXI_BREADY(backend_bready),
        .M_AXI_ARADDR(backend_araddr),
        .M_AXI_ARPROT(backend_arprot),
        .M_AXI_ARVALID(backend_arvalid),
        .M_AXI_ARREADY(M_AXI_ARREADY && !serial_busy),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID && !serial_busy),
        .M_AXI_RREADY(backend_rready)
    );

    ooo_commit_gpr u_gpr (
        .clk(clk),
        .rst_n(rst_n),
        .commit_valid0_i(retire_valid0_o),
        .commit_we0_i(retire_we0_o),
        .commit_arch0_i(retire_arch0_o),
        .commit_data0_i(retire_data0_o),
        .commit_valid1_i(retire_valid1_o),
        .commit_we1_i(retire_we1_o),
        .commit_arch1_i(retire_arch1_o),
        .commit_data1_i(retire_data1_o),
        .serial_we_i(serial_done && serial_reg_we),
        .serial_arch_i(serial_reg_arch),
        .serial_data_i(serial_reg_data),
        .raddr1_i(serial_rs1_arch),
        .rdata1_o(serial_rs1_data),
        .raddr2_i(serial_rs2_arch),
        .rdata2_o(serial_rs2_data)
    );

    ooo_serial_exec u_serial_exec (
        .clk(clk),
        .rst_n(rst_n),
        .int_assert_i(flush_i),
        .start_i(serial_start),
        .start_ready_o(serial_ready),
        .inst_i(queue_inst0),
        .pc_i(queue_pc0),
        .pred_branch_i(queue_pred0),
        .rs1_data_i(serial_rs1_data),
        .rs2_data_i(serial_rs2_data),
        .rs1_arch_o(serial_rs1_arch),
        .rs2_arch_o(serial_rs2_arch),
        .csr_raddr_o(csr_raddr_o),
        .csr_rdata_i(serial_csr_rdata),
        .busy_o(serial_busy),
        .done_o(serial_done),
        .done_pc_o(serial_done_pc),
        .done_inst_o(serial_done_inst),
        .done_reg_we_o(serial_reg_we),
        .done_reg_arch_o(serial_reg_arch),
        .done_reg_data_o(serial_reg_data),
        .done_csr_we_o(serial_csr_we),
        .done_csr_addr_o(serial_csr_addr),
        .done_csr_data_o(serial_csr_data),
        .done_jump_o(serial_jump),
        .done_jump_addr_o(serial_jump_addr),
        .done_control_flow_o(serial_control_flow),
        .done_next_pc_o(serial_next_pc),
        .done_sys_ecall_o(serial_sys_ecall),
        .done_sys_ebreak_o(serial_sys_ebreak),
        .done_sys_mret_o(serial_sys_mret),
        .done_illegal_o(serial_illegal),
        .done_misaligned_load_o(serial_misaligned_load),
        .done_misaligned_store_o(serial_misaligned_store),
        .done_misaligned_fetch_o(serial_misaligned_fetch),
        .mem_busy_o(serial_mem_busy),
        .M_AXI_AWADDR(serial_awaddr),
        .M_AXI_AWPROT(serial_awprot),
        .M_AXI_AWVALID(serial_awvalid),
        .M_AXI_AWREADY(M_AXI_AWREADY && serial_busy),
        .M_AXI_WDATA(serial_wdata),
        .M_AXI_WSTRB(serial_wstrb),
        .M_AXI_WVALID(serial_wvalid),
        .M_AXI_WREADY(M_AXI_WREADY && serial_busy),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID && serial_busy),
        .M_AXI_BREADY(serial_bready),
        .M_AXI_ARADDR(serial_araddr),
        .M_AXI_ARPROT(serial_arprot),
        .M_AXI_ARVALID(serial_arvalid),
        .M_AXI_ARREADY(M_AXI_ARREADY && serial_busy),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID && serial_busy),
        .M_AXI_RREADY(serial_rready)
    );

    assign M_AXI_ARADDR = serial_busy ? serial_araddr : backend_araddr;
    assign M_AXI_ARPROT = serial_busy ? serial_arprot : backend_arprot;
    assign M_AXI_ARVALID = serial_busy ? serial_arvalid : backend_arvalid;
    assign M_AXI_RREADY = serial_busy ? serial_rready : backend_rready;
    assign M_AXI_AWADDR = serial_busy ? serial_awaddr : backend_awaddr;
    assign M_AXI_AWPROT = serial_busy ? serial_awprot : backend_awprot;
    assign M_AXI_AWVALID = serial_busy ? serial_awvalid : backend_awvalid;
    assign M_AXI_WDATA = serial_busy ? serial_wdata : backend_wdata;
    assign M_AXI_WSTRB = serial_busy ? serial_wstrb : backend_wstrb;
    assign M_AXI_WVALID = serial_busy ? serial_wvalid : backend_wvalid;
    assign M_AXI_BREADY = serial_busy ? serial_bready : backend_bready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending_sync_valid <= 1'b0;
            pending_sync_arch <= `ZeroReg;
            pending_sync_data <= `ZeroWord;
        end else if (direct_sync_valid && !direct_sync_fire) begin
            pending_sync_valid <= 1'b1;
            pending_sync_arch <= serial_reg_arch;
            pending_sync_data <= serial_reg_data;
        end else if (pending_sync_fire) begin
            pending_sync_valid <= 1'b0;
        end
    end

    assign csr_we_o = serial_done && serial_csr_we;
    assign csr_waddr_o = serial_csr_addr;
    assign csr_wdata_o = serial_csr_data;

    assign branch_update_valid0_o = retire_valid0_o &&
                                    backend_retire_cond_branch0;
    assign branch_update_pc0_o = retire_pc0_o;
    assign branch_update_taken0_o = backend_retire_next_pc0 !=
                                    (retire_pc0_o + 4);
    assign branch_update_valid1_o = retire_valid1_o &&
                                    backend_retire_cond_branch1;
    assign branch_update_pc1_o = retire_pc1_o;
    assign branch_update_taken1_o = backend_retire_next_pc1 !=
                                    (retire_pc1_o + 4);

    assign event_valid_o = serial_done || retire_valid0_o || retire_valid1_o;
    assign event_pc_o = serial_done ? serial_done_pc :
                        (retire_valid1_o ? retire_pc1_o : retire_pc0_o);
    assign event_inst_o = serial_done ? serial_done_inst : `INST_NOP;
    assign event_control_flow_o = serial_done ? serial_control_flow :
                                  (retire_valid1_o ?
                                   backend_retire_control_flow1 :
                                   backend_retire_control_flow0);
    assign event_next_pc_o = serial_done ? serial_next_pc :
                             (retire_valid1_o ? backend_retire_next_pc1 :
                              backend_retire_next_pc0);
    assign event_sys_ecall_o = serial_done && serial_sys_ecall;
    assign event_sys_ebreak_o = serial_done && serial_sys_ebreak;
    assign event_sys_mret_o = serial_done && serial_sys_mret;
    assign event_illegal_o = serial_done && serial_illegal;
    assign event_misaligned_load_o = serial_done && serial_misaligned_load;
    assign event_misaligned_store_o = serial_done && serial_misaligned_store;
    assign event_misaligned_fetch_o = serial_done && serial_misaligned_fetch;
    assign retire_count_o = {1'b0, retire_valid0_o} +
                            {1'b0, retire_valid1_o} +
                            {1'b0, serial_done};
    assign mem_busy_o = backend_mem_busy || serial_mem_busy;
    assign busy_o = (queue_count != 0) || !backend_empty_o || serial_busy ||
                    serial_done;

endmodule
