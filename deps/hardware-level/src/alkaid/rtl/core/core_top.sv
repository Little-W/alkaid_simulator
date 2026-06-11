/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module core_top (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] clint_int_addr_i,
    input wire clint_int_jump_i,
    input wire clint_int_assert_i,

    output wire [`INST_ADDR_WIDTH-1:0] clint_inst_addr_o,
    output wire [`INST_DATA_WIDTH-1:0] clint_inst_data_o,
    output wire clint_inst_valid_o,
    output wire clint_jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] clint_jump_addr_o,
    output wire [`CU_BUS_WIDTH-1:0] clint_stall_flag_o,
    output wire clint_atom_opt_busy_o,
    output wire clint_sys_op_ecall_o,
    output wire clint_sys_op_ebreak_o,
    output wire clint_sys_op_mret_o,
    output wire clint_illegal_inst_o,
    output wire clint_misaligned_load_o,
    output wire clint_misaligned_store_o,
    output wire clint_misaligned_fetch_o,
    output wire clint_exu_stall_o,

    input wire clint_we_i,
    input wire [`BUS_ADDR_WIDTH-1:0] clint_waddr_i,
    input wire [`BUS_ADDR_WIDTH-1:0] clint_raddr_i,
    input wire [`REG_DATA_WIDTH-1:0] clint_data_i,
    output wire [`REG_DATA_WIDTH-1:0] clint_data_o,
    output wire [`REG_DATA_WIDTH-1:0] clint_csr_mtvec_o,
    output wire [`REG_DATA_WIDTH-1:0] clint_csr_mepc_o,
    output wire [`REG_DATA_WIDTH-1:0] clint_csr_mstatus_o,
    output wire [`REG_DATA_WIDTH-1:0] clint_csr_mie_o,
    input wire [10:0] irq_sources,

    output wire [`INST_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    output wire [2:0] M0_AXI_ARPROT,
    output wire M0_AXI_ARVALID,
    input wire M0_AXI_ARREADY,
    input wire [`INST_DATA_WIDTH-1:0] M0_AXI_RDATA,
    input wire [1:0] M0_AXI_RRESP,
    input wire M0_AXI_RVALID,
    output wire M0_AXI_RREADY,

    output wire [31:0] M1_AXI_AWADDR,
    output wire [2:0] M1_AXI_AWPROT,
    output wire M1_AXI_AWVALID,
    input wire M1_AXI_AWREADY,
    output wire [31:0] M1_AXI_WDATA,
    output wire [3:0] M1_AXI_WSTRB,
    output wire M1_AXI_WVALID,
    input wire M1_AXI_WREADY,
    input wire [1:0] M1_AXI_BRESP,
    input wire M1_AXI_BVALID,
    output wire M1_AXI_BREADY,
    output wire [31:0] M1_AXI_ARADDR,
    output wire [2:0] M1_AXI_ARPROT,
    output wire M1_AXI_ARVALID,
    input wire M1_AXI_ARREADY,
    input wire [31:0] M1_AXI_RDATA,
    input wire [1:0] M1_AXI_RRESP,
    input wire M1_AXI_RVALID,
    output wire M1_AXI_RREADY
);

    wire [`INST_DATA_WIDTH-1:0] if_inst0;
    wire [`INST_ADDR_WIDTH-1:0] if_pc0;
    wire if_pred_branch0;
    wire if_valid0;
    wire [`INST_DATA_WIDTH-1:0] if_inst1;
    wire [`INST_ADDR_WIDTH-1:0] if_pc1;
    wire if_pred_branch1;
    wire if_valid1;
    wire pipeline_input_ready;
    wire pipeline_redirect;
    wire [`INST_ADDR_WIDTH-1:0] pipeline_redirect_pc;
    wire pipeline_busy;
    wire pipeline_mem_busy;
    wire backend_empty;
    wire [1:0] retire_count;
    wire branch_update_valid0;
    wire [`INST_ADDR_WIDTH-1:0] branch_update_pc0;
    wire branch_update_taken0;
    wire branch_update_valid1;
    wire [`INST_ADDR_WIDTH-1:0] branch_update_pc1;
    wire branch_update_taken1;

    wire event_valid;
    wire [`INST_ADDR_WIDTH-1:0] event_pc;
    wire [`INST_DATA_WIDTH-1:0] event_inst;
    wire event_control_flow;
    wire [`INST_ADDR_WIDTH-1:0] event_next_pc;
    wire event_ecall;
    wire event_ebreak;
    wire event_mret;
    wire event_illegal;
    wire event_misaligned_load;
    wire event_misaligned_store;
    wire event_misaligned_fetch;

    wire [`BUS_ADDR_WIDTH-1:0] pipeline_csr_raddr;
    wire [`REG_DATA_WIDTH-1:0] pipeline_csr_rdata;
    wire pipeline_csr_we;
    wire [`BUS_ADDR_WIDTH-1:0] pipeline_csr_waddr;
    wire [`REG_DATA_WIDTH-1:0] pipeline_csr_wdata;

    wire front_flush =
        pipeline_redirect || clint_int_assert_i || clint_int_jump_i;
    wire front_jump = pipeline_redirect || clint_int_jump_i;
    wire [`INST_ADDR_WIDTH-1:0] front_jump_pc =
        clint_int_jump_i ? clint_int_addr_i : pipeline_redirect_pc;
    wire ifu_invalidate = event_valid &&
                          (event_inst[6:0] == 7'b0001111) &&
                          (event_inst[14:12] == 3'b001);
    wire [`CU_BUS_WIDTH-1:0] ifu_stall_flag = {
        1'b0, 1'b0, !pipeline_input_ready && !front_flush, front_flush
    };

    /* verilator lint_off UNUSEDSIGNAL */
    wire ifu_read_resp_error;
    wire [10:0] unused_irq_sources = irq_sources;
    /* verilator lint_on UNUSEDSIGNAL */

    ooo_ifu u_ifu (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(front_flush),
        .jump_flag_i(front_jump),
        .jump_addr_i(front_jump_pc),
        .invalidate_i(ifu_invalidate),
        .output_ready_i(pipeline_input_ready),
        .branch_update_valid0_i(branch_update_valid0),
        .branch_update_pc0_i(branch_update_pc0),
        .branch_update_taken0_i(branch_update_taken0),
        .branch_update_valid1_i(branch_update_valid1),
        .branch_update_pc1_i(branch_update_pc1),
        .branch_update_taken1_i(branch_update_taken1),
        .output_valid0_o(if_valid0),
        .output_inst0_o(if_inst0),
        .output_pc0_o(if_pc0),
        .output_pred_branch0_o(if_pred_branch0),
        .output_valid1_o(if_valid1),
        .output_inst1_o(if_inst1),
        .output_pc1_o(if_pc1),
        .output_pred_branch1_o(if_pred_branch1),
        .read_resp_error_o(ifu_read_resp_error),
        .M_AXI_ARADDR(M0_AXI_ARADDR),
        .M_AXI_ARPROT(M0_AXI_ARPROT),
        .M_AXI_ARVALID(M0_AXI_ARVALID),
        .M_AXI_ARREADY(M0_AXI_ARREADY),
        .M_AXI_RDATA(M0_AXI_RDATA),
        .M_AXI_RRESP(M0_AXI_RRESP),
        .M_AXI_RVALID(M0_AXI_RVALID),
        .M_AXI_RREADY(M0_AXI_RREADY)
    );

    wire retire_valid0;
    wire [`INST_ADDR_WIDTH-1:0] retire_pc0;
    wire retire_we0;
    wire [`REG_ADDR_WIDTH-1:0] retire_arch0;
    wire [`REG_DATA_WIDTH-1:0] retire_data0;
    wire retire_valid1;
    wire [`INST_ADDR_WIDTH-1:0] retire_pc1;
    wire retire_we1;
    wire [`REG_ADDR_WIDTH-1:0] retire_arch1;
    wire [`REG_DATA_WIDTH-1:0] retire_data1;

    ooo_hybrid_pipeline u_pipeline (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(clint_int_assert_i || clint_int_jump_i),
        .input_valid0_i(if_valid0 && !front_flush),
        .input_inst0_i(if_inst0),
        .input_pc0_i(if_pc0),
        .input_pred_branch0_i(if_pred_branch0),
        .input_valid1_i(if_valid1 && !front_flush),
        .input_inst1_i(if_inst1),
        .input_pc1_i(if_pc1),
        .input_pred_branch1_i(if_pred_branch1),
        .input_ready_o(pipeline_input_ready),
        .csr_raddr_o(pipeline_csr_raddr),
        .csr_rdata_i(pipeline_csr_rdata),
        .csr_we_o(pipeline_csr_we),
        .csr_waddr_o(pipeline_csr_waddr),
        .csr_wdata_o(pipeline_csr_wdata),
        .redirect_valid_o(pipeline_redirect),
        .redirect_pc_o(pipeline_redirect_pc),
        .branch_update_valid0_o(branch_update_valid0),
        .branch_update_pc0_o(branch_update_pc0),
        .branch_update_taken0_o(branch_update_taken0),
        .branch_update_valid1_o(branch_update_valid1),
        .branch_update_pc1_o(branch_update_pc1),
        .branch_update_taken1_o(branch_update_taken1),
        .event_valid_o(event_valid),
        .event_pc_o(event_pc),
        .event_inst_o(event_inst),
        .event_control_flow_o(event_control_flow),
        .event_next_pc_o(event_next_pc),
        .event_sys_ecall_o(event_ecall),
        .event_sys_ebreak_o(event_ebreak),
        .event_sys_mret_o(event_mret),
        .event_illegal_o(event_illegal),
        .event_misaligned_load_o(event_misaligned_load),
        .event_misaligned_store_o(event_misaligned_store),
        .event_misaligned_fetch_o(event_misaligned_fetch),
        .retire_count_o(retire_count),
        .retire_valid0_o(retire_valid0),
        .retire_pc0_o(retire_pc0),
        .retire_we0_o(retire_we0),
        .retire_arch0_o(retire_arch0),
        .retire_data0_o(retire_data0),
        .retire_valid1_o(retire_valid1),
        .retire_pc1_o(retire_pc1),
        .retire_we1_o(retire_we1),
        .retire_arch1_o(retire_arch1),
        .retire_data1_o(retire_data1),
        .backend_empty_o(backend_empty),
        .busy_o(pipeline_busy),
        .mem_busy_o(pipeline_mem_busy),
        .M_AXI_AWADDR(M1_AXI_AWADDR),
        .M_AXI_AWPROT(M1_AXI_AWPROT),
        .M_AXI_AWVALID(M1_AXI_AWVALID),
        .M_AXI_AWREADY(M1_AXI_AWREADY),
        .M_AXI_WDATA(M1_AXI_WDATA),
        .M_AXI_WSTRB(M1_AXI_WSTRB),
        .M_AXI_WVALID(M1_AXI_WVALID),
        .M_AXI_WREADY(M1_AXI_WREADY),
        .M_AXI_BRESP(M1_AXI_BRESP),
        .M_AXI_BVALID(M1_AXI_BVALID),
        .M_AXI_BREADY(M1_AXI_BREADY),
        .M_AXI_ARADDR(M1_AXI_ARADDR),
        .M_AXI_ARPROT(M1_AXI_ARPROT),
        .M_AXI_ARVALID(M1_AXI_ARVALID),
        .M_AXI_ARREADY(M1_AXI_ARREADY),
        .M_AXI_RDATA(M1_AXI_RDATA),
        .M_AXI_RRESP(M1_AXI_RRESP),
        .M_AXI_RVALID(M1_AXI_RVALID),
        .M_AXI_RREADY(M1_AXI_RREADY)
    );

    csr u_csr (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(pipeline_csr_we),
        .raddr_i(pipeline_csr_raddr),
        .waddr_i(pipeline_csr_waddr),
        .data_i(pipeline_csr_wdata),
        .clint_we_i(clint_we_i),
        .clint_raddr_i(clint_raddr_i),
        .clint_waddr_i(clint_waddr_i),
        .clint_data_i(clint_data_i),
        .retire_count_i(retire_count),
        .clint_data_o(clint_data_o),
        .clint_csr_mtvec(clint_csr_mtvec_o),
        .clint_csr_mepc(clint_csr_mepc_o),
        .clint_csr_mstatus(clint_csr_mstatus_o),
        .clint_csr_mie(clint_csr_mie_o),
        .data_o(pipeline_csr_rdata)
    );

    /* verilator lint_off UNUSEDSIGNAL */
    reg [`INST_ADDR_WIDTH-1:0] debug_commit_pc;
    reg [`INST_DATA_WIDTH-1:0] debug_commit_inst;
    /* verilator lint_on UNUSEDSIGNAL */
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            debug_commit_pc <= `PC_RESET_ADDR;
            debug_commit_inst <= `INST_NOP;
        end else if (event_valid) begin
            debug_commit_pc <= event_pc;
            debug_commit_inst <= event_inst;
        end
    end

    assign clint_inst_addr_o = event_pc;
    assign clint_inst_data_o = event_inst;
    assign clint_inst_valid_o = event_valid;
    assign clint_jump_flag_o = event_control_flow;
    assign clint_jump_addr_o = event_next_pc;
    assign clint_stall_flag_o = ifu_stall_flag;
    assign clint_atom_opt_busy_o = pipeline_busy || pipeline_mem_busy;
    assign clint_sys_op_ecall_o = event_ecall;
    assign clint_sys_op_ebreak_o = event_ebreak;
    assign clint_sys_op_mret_o = event_mret;
    assign clint_illegal_inst_o = event_illegal;
    assign clint_misaligned_load_o = event_misaligned_load;
    assign clint_misaligned_store_o = event_misaligned_store;
    assign clint_misaligned_fetch_o = event_misaligned_fetch;
    assign clint_exu_stall_o = 1'b0;

    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_backend_empty = backend_empty;
    wire unused_retire_valid0 = retire_valid0;
    wire [`INST_ADDR_WIDTH-1:0] unused_retire_pc0 = retire_pc0;
    wire unused_retire_we0 = retire_we0;
    wire [`REG_ADDR_WIDTH-1:0] unused_retire_arch0 = retire_arch0;
    wire [`REG_DATA_WIDTH-1:0] unused_retire_data0 = retire_data0;
    wire unused_retire_valid1 = retire_valid1;
    wire [`INST_ADDR_WIDTH-1:0] unused_retire_pc1 = retire_pc1;
    wire unused_retire_we1 = retire_we1;
    wire [`REG_ADDR_WIDTH-1:0] unused_retire_arch1 = retire_arch1;
    wire [`REG_DATA_WIDTH-1:0] unused_retire_data1 = retire_data1;
    /* verilator lint_on UNUSEDSIGNAL */

endmodule
