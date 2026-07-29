`include "defines.svh"

interface alkaid_retire_if(input logic clk);
    logic        rst_n;
    logic        commit_valid;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id;
    logic [31:0] pc;
    logic [31:0] inst;
    logic        gpr_we;
    logic [4:0]  gpr_rd;
    logic [31:0] gpr_wdata;

    logic        if_valid;
    logic        dispatch_valid;
    logic [31:0] issue_inst;
    logic        exu_alu_active;
    logic        exu_mul_active;
    logic        exu_div_active;
    logic        exu_lsu_active;
    logic        branch_rollback;

    logic        tohost_done;
    logic [31:0] tohost_data;

    property p_commit_known;
        @(posedge clk) disable iff (!rst_n)
            commit_valid |-> !$isunknown({pc, inst, gpr_we, gpr_rd, gpr_wdata});
    endproperty

    property p_pc_aligned;
        @(posedge clk) disable iff (!rst_n)
            commit_valid |-> (pc[1:0] == 2'b00);
    endproperty

    property p_x0_not_written;
        @(posedge clk) disable iff (!rst_n)
            commit_valid && gpr_we |-> (gpr_rd != 5'd0);
    endproperty

    a_commit_known: assert property (p_commit_known);
    a_pc_aligned: assert property (p_pc_aligned);
    a_x0_not_written: assert property (p_x0_not_written);
endinterface
