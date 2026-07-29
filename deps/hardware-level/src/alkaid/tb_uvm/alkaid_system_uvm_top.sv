`timescale 1ns/1ps

module alkaid_system_uvm_top;
    import uvm_pkg::*;
    import alkaid_system_pkg::*;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic tck_i = 1'b0;
    logic tms_i = 1'b0;
    logic tdi_i = 1'b0;
    logic uart_rx = 1'b1;
    wire tdo_o;
    wire dump_en;
    wire uart_tx;

    always #10 clk = ~clk;
    initial begin
        repeat (20) @(posedge clk);
        rst_n <= 1'b1;
    end

    tb_top u_tb(
        .clk(clk),
        .rst_n(rst_n),
        .tck_i(tck_i),
        .tms_i(tms_i),
        .tdi_i(tdi_i),
        .tdo_o(tdo_o),
        .dump_en(dump_en),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx)
    );
    alkaid_retire_if retire_vif(clk);

    assign retire_vif.rst_n = u_tb.rst_n;
    assign retire_vif.commit_valid =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.commit_valid_o;
    assign retire_vif.commit_id =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.commit_id_o;
    assign retire_vif.pc =
        u_tb.commit_probe_fifo[retire_vif.commit_id].inst_addr;
    assign retire_vif.inst =
        u_tb.commit_probe_fifo[retire_vif.commit_id].inst;
    assign retire_vif.gpr_we =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_we_o;
    assign retire_vif.gpr_rd =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_waddr_o;
    assign retire_vif.gpr_wdata =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_wdata_o;

    assign retire_vif.if_valid = u_tb.if_inst_valid;
    assign retire_vif.dispatch_valid =
        u_tb.alkaid_soc_top_0.u_core.u_dispatch.issue_accept;
    assign retire_vif.issue_inst =
        u_tb.alkaid_soc_top_0.u_core.u_dispatch.issue_inst;
    assign retire_vif.exu_alu_active =
        u_tb.alkaid_soc_top_0.u_core.u_exu.req_alu_i;
    assign retire_vif.exu_mul_active =
        u_tb.alkaid_soc_top_0.u_core.u_exu.req_mul_i;
    assign retire_vif.exu_div_active =
        u_tb.alkaid_soc_top_0.u_core.u_exu.req_div_i;
    assign retire_vif.exu_lsu_active =
        u_tb.alkaid_soc_top_0.u_core.u_exu.req_mem_i;
    assign retire_vif.branch_rollback = u_tb.exu_bjp_rollback;

    assign retire_vif.tohost_done =
        u_tb.riscv_dv_tohost_en &&
        u_tb.riscv_dv_have_aw &&
        u_tb.riscv_dv_have_w &&
        (u_tb.riscv_dv_pair_addr == u_tb.riscv_dv_tohost_addr) &&
        (|u_tb.riscv_dv_pair_strb);
    assign retire_vif.tohost_data = u_tb.riscv_dv_pair_data;

    initial begin
        uvm_config_db#(virtual alkaid_retire_if)::set(
            null, "uvm_test_top", "vif", retire_vif);
        run_test();
    end
endmodule
