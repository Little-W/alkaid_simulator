`timescale 1ns/1ps
`include "defines.svh"

module alkaid_unit_tb;
    import uvm_pkg::*;
    import alkaid_unit_pkg::*;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    alkaid_unit_if vif(clk);

    mul u_mul (
        .clk(vif.clk),
        .rst_n(vif.rst_n),
        .multiplicand_i(vif.mul_a),
        .multiplier_i(vif.mul_b),
        .operand_capture_i(vif.mul_operand_capture),
        .valid_in(vif.mul_valid_in),
        .ctrl_ready_i(vif.mul_ctrl_ready),
        .op_i(vif.mul_op),
        .reg_waddr_i(vif.mul_rd_in),
        .commit_id_i(vif.mul_cid_in),
        .result_o(vif.mul_result),
        .valid_o(vif.mul_valid_out),
        .reg_waddr_o(vif.mul_rd_out),
        .commit_id_o(vif.mul_cid_out),
        .ready_o(vif.mul_ready),
        .fast_ready_o(vif.mul_fast_ready),
        .slow_ready_o(vif.mul_slow_ready)
    );

    div u_div (
        .clk(vif.clk),
        .rst_n(vif.rst_n),
        .dividend_i(vif.div_a),
        .divisor_i(vif.div_b),
        .start_i(vif.div_start),
        .ctrl_ready_i(vif.div_ctrl_ready),
        .op_i(vif.div_op),
        .result_o(vif.div_result),
        .busy_o(vif.div_busy),
        .valid_o(vif.div_valid)
    );

    gpr u_gpr (
        .clk(vif.clk),
        .rst_n(vif.rst_n),
        .we_i(vif.gpr_we),
        .waddr_i(vif.gpr_waddr),
        .wdata_i(vif.gpr_wdata),
        .raddr1_i(vif.gpr_raddr1),
        .rdata1_o(vif.gpr_rdata1),
        .rdata1_raw_o(vif.gpr_rdata1_raw),
        .raddr2_i(vif.gpr_raddr2),
        .rdata2_o(vif.gpr_rdata2)
    );

    agu u_agu (
        .op_mem(vif.agu_op_mem),
        .mem_info(vif.agu_info),
        .mem_addr_i(vif.agu_addr_in),
        .mem_op_lb_o(vif.agu_lb),
        .mem_op_lh_o(vif.agu_lh),
        .mem_op_lw_o(vif.agu_lw),
        .mem_op_lbu_o(vif.agu_lbu),
        .mem_op_lhu_o(vif.agu_lhu),
        .mem_op_lwu_o(vif.agu_lwu),
        .mem_op_ld_o(vif.agu_ld),
        .mem_op_load_o(vif.agu_load),
        .mem_op_store_o(vif.agu_store),
        .mem_addr_o(vif.agu_addr_out),
        .mem_wmask_o(vif.agu_wmask),
        .misaligned_load_o(vif.agu_misaligned_load),
        .misaligned_store_o(vif.agu_misaligned_store)
    );

    rvc_decompressor u_rvc (
        .inst_i(vif.rvc_in),
        .inst_o(vif.rvc_out)
    );

    hot_cache_pending_match #(
        .TAG_WIDTH(4),
        .IDX_WIDTH(3),
        .WAYS(2)
    ) u_hot_cache_pending_match (
        .lookup_cacheable_i(vif.hot_lookup_cacheable),
        .lookup_idx_i(vif.hot_lookup_idx),
        .lookup_tag_i(vif.hot_lookup_tag),
        .stored_valid0_i(vif.hot_stored_valid0),
        .stored_tag0_i(vif.hot_stored_tag0),
        .stored_valid1_i(vif.hot_stored_valid1),
        .stored_tag1_i(vif.hot_stored_tag1),
        .pending_valid_i(vif.hot_pending_valid),
        .pending_clear_i(vif.hot_pending_clear),
        .pending_full_i(vif.hot_pending_full),
        .pending_idx_i(vif.hot_pending_idx),
        .pending_tag_i(vif.hot_pending_tag),
        .pending_way_i(vif.hot_pending_way),
        .match0_o(vif.hot_match0),
        .match1_o(vif.hot_match1)
    );

    plic_priority_arbiter #(
        .PLIC_NUM_SOURCES(8)
    ) u_plic_priority_arbiter (
        .clk(vif.clk),
        .rst_n(vif.rst_n),
        .pri_in(vif.plic_pri),
        .valid_in(vif.plic_valid),
        .find_max_id_out(vif.plic_id),
        .find_max_valid_out(vif.plic_out_valid)
    );

    initial begin
        uvm_config_db#(virtual alkaid_unit_if)::set(
            null, "uvm_test_top", "vif", vif);
        run_test();
    end
endmodule
