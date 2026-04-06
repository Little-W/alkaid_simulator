`timescale 1ns/1ps

interface exu_lsu_stream_if #(
    parameter int COMMIT_ID_WIDTH = 3,
    parameter int BURST_MAX = 4
) (
    input logic clk,
    input logic [31:0] cycle_cnt
);
    typedef struct packed {
        logic [31:0] addr;
        logic [4:0] rd;
        logic [COMMIT_ID_WIDTH-1:0] cid;
        logic lb;
        logic lh;
        logic lw;
        logic lbu;
        logic lhu;
    } load_req_t;

    logic req_mem_i;
    logic mem_op_lb_i;
    logic mem_op_lh_i;
    logic mem_op_lw_i;
    logic mem_op_lbu_i;
    logic mem_op_lhu_i;
    logic mem_op_load_i;
    logic mem_op_store_i;
    logic [4:0] rd_addr_i;
    logic [31:0] mem_addr_i;
    logic [31:0] mem_wdata_i;
    logic [3:0] mem_wmask_i;
    logic [COMMIT_ID_WIDTH-1:0] commit_id_i;
    logic int_assert_i;

    logic mem_stall_o;
    logic mem_busy_o;

    logic [31:0] reg_wdata_o;
    logic reg_we_o;
    logic [4:0] reg_waddr_o;
    logic [COMMIT_ID_WIDTH-1:0] commit_id_o;

    task automatic clear_req;
        begin
            req_mem_i = 1'b0;
            mem_op_lb_i = 1'b0;
            mem_op_lh_i = 1'b0;
            mem_op_lw_i = 1'b0;
            mem_op_lbu_i = 1'b0;
            mem_op_lhu_i = 1'b0;
            mem_op_load_i = 1'b0;
            mem_op_store_i = 1'b0;
            rd_addr_i = '0;
            mem_addr_i = '0;
            mem_wdata_i = '0;
            mem_wmask_i = '0;
            commit_id_i = '0;
        end
    endtask

    task automatic issue_load_burst4;
        input load_req_t req0;
        input load_req_t req1;
        input load_req_t req2;
        input load_req_t req3;
        output logic [31:0] issue_cycle0;
        output logic [31:0] issue_cycle1;
        output logic [31:0] issue_cycle2;
        output logic [31:0] issue_cycle3;
        bit accepted;
        begin
            @(negedge clk);
            req_mem_i = 1'b1;
            mem_op_load_i = 1'b1;
            mem_op_store_i = 1'b0;

            mem_op_lb_i = req0.lb;
            mem_op_lh_i = req0.lh;
            mem_op_lw_i = req0.lw;
            mem_op_lbu_i = req0.lbu;
            mem_op_lhu_i = req0.lhu;
            rd_addr_i = req0.rd;
            mem_addr_i = req0.addr;
            commit_id_i = req0.cid;
            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (mem_stall_o !== 1'b1) begin
                    issue_cycle0 = cycle_cnt;
                    accepted = 1'b1;
                end
            end

            @(negedge clk);
            mem_op_lb_i = req1.lb;
            mem_op_lh_i = req1.lh;
            mem_op_lw_i = req1.lw;
            mem_op_lbu_i = req1.lbu;
            mem_op_lhu_i = req1.lhu;
            rd_addr_i = req1.rd;
            mem_addr_i = req1.addr;
            commit_id_i = req1.cid;
            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (mem_stall_o !== 1'b1) begin
                    issue_cycle1 = cycle_cnt;
                    accepted = 1'b1;
                end
            end

            @(negedge clk);
            mem_op_lb_i = req2.lb;
            mem_op_lh_i = req2.lh;
            mem_op_lw_i = req2.lw;
            mem_op_lbu_i = req2.lbu;
            mem_op_lhu_i = req2.lhu;
            rd_addr_i = req2.rd;
            mem_addr_i = req2.addr;
            commit_id_i = req2.cid;
            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (mem_stall_o !== 1'b1) begin
                    issue_cycle2 = cycle_cnt;
                    accepted = 1'b1;
                end
            end

            @(negedge clk);
            mem_op_lb_i = req3.lb;
            mem_op_lh_i = req3.lh;
            mem_op_lw_i = req3.lw;
            mem_op_lbu_i = req3.lbu;
            mem_op_lhu_i = req3.lhu;
            rd_addr_i = req3.rd;
            mem_addr_i = req3.addr;
            commit_id_i = req3.cid;
            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (mem_stall_o !== 1'b1) begin
                    issue_cycle3 = cycle_cnt;
                    accepted = 1'b1;
                end
            end

            @(negedge clk);
            clear_req();
        end
    endtask
endinterface
