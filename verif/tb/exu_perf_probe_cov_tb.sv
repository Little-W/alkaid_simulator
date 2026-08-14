`timescale 1ns/1ps

`include "defines.svh"

// Unit stimulus for the performance probes bound by the system testbench.
// The probes are intentionally instantiated directly here so every counter
// condition can be tested without forcing an internal DUT signal or depending
// on a particular memory image.
module exu_perf_probe_cov_tb;
    localparam int ADDR_WIDTH      = 32;
    localparam int DATA_WIDTH      = 32;
    localparam int BUS_BYTES       = DATA_WIDTH / 8;
    localparam int BYTE_IDX_WIDTH  = $clog2(BUS_BYTES);
    localparam int FIFO_DEPTH      = 4;
    localparam int FIFO_PTR_WIDTH  = $clog2(FIFO_DEPTH);
    localparam int FIFO_CNT_WIDTH  = $clog2(FIFO_DEPTH + 1);

    logic clk = 1'b0;
    logic rst_n;
    always #5 clk = ~clk;

    logic mul_is_op;
    logic mul_valid_in;
    logic mul_ctrl_ready;
    logic mul_valid;
    logic mul_ctrl_stall;
    logic mul_buffer_write;

    logic lsu_read_req_valid;
    logic [ADDR_WIDTH-1:0] lsu_mem_addr;
    logic [BYTE_IDX_WIDTH-1:0] lsu_mem_addr_index;
    logic [`REG_ADDR_WIDTH-1:0] lsu_rd_addr;
    logic [`COMMIT_ID_WIDTH-1:0] lsu_commit_id;
    logic [2:0] lsu_load_type;
    logic [FIFO_PTR_WIDTH-1:0] lsu_read_wr_ptr;
    logic [FIFO_PTR_WIDTH-1:0] lsu_read_rd_ptr;
    logic [FIFO_CNT_WIDTH-1:0] lsu_read_count;
    logic lsu_queued_response;
    logic [BYTE_IDX_WIDTH-1:0] lsu_curr_addr_index;
    logic [`REG_ADDR_WIDTH-1:0] lsu_curr_rd_addr;
    logic [`COMMIT_ID_WIDTH-1:0] lsu_curr_commit_id;
    logic [2:0] lsu_curr_load_type;
    logic [DATA_WIDTH-1:0] lsu_rdata;
    logic [`REG_DATA_WIDTH-1:0] lsu_reg_wdata;
    logic lsu_read_full;
    logic lsu_after_write_clear;
    logic lsu_write_resp_pending;
    logic lsu_write_fifo_empty;
    logic lsu_arvalid;
    logic lsu_arready;
    logic lsu_write_resp_fire;
    logic lsu_write_addr_fire;

    int check_count;
    int fail_count;

    exu_mul_perf_probe u_mul_probe (
        .clk             (clk),
        .rst_n           (rst_n),
        .is_mul_op       (mul_is_op),
        .mul_valid_in    (mul_valid_in),
        .ctrl_ready      (mul_ctrl_ready),
        .mul_valid       (mul_valid),
        .ctrl_stall      (mul_ctrl_stall),
        .buffer_write_en (mul_buffer_write)
    );

    exu_lsu_perf_probe #(
        .C_M_AXI_ADDR_WIDTH (ADDR_WIDTH),
        .C_M_AXI_DATA_WIDTH (DATA_WIDTH),
        .FIFO_DEPTH         (FIFO_DEPTH)
    ) u_lsu_probe (
        .clk                    (clk),
        .rst_n                  (rst_n),
        .read_req_valid        (lsu_read_req_valid),
        .effective_mem_addr_i  (lsu_mem_addr),
        .mem_addr_index        (lsu_mem_addr_index),
        .effective_rd_addr_i   (lsu_rd_addr),
        .effective_commit_id_i (lsu_commit_id),
        .effective_load_type_i (lsu_load_type),
        .read_fifo_wr_ptr      (lsu_read_wr_ptr),
        .read_fifo_rd_ptr      (lsu_read_rd_ptr),
        .read_fifo_count       (lsu_read_count),
        .queued_read_response  (lsu_queued_response),
        .curr_mem_addr_index   (lsu_curr_addr_index),
        .curr_rd_addr          (lsu_curr_rd_addr),
        .curr_commit_id        (lsu_curr_commit_id),
        .curr_load_type        (lsu_curr_load_type),
        .M_AXI_RDATA           (lsu_rdata),
        .current_reg_wdata     (lsu_reg_wdata),
        .read_fifo_full        (lsu_read_full),
        .read_after_write_clear(lsu_after_write_clear),
        .write_resp_pending    (lsu_write_resp_pending),
        .write_fifo_empty      (lsu_write_fifo_empty),
        .M_AXI_ARVALID         (lsu_arvalid),
        .M_AXI_ARREADY         (lsu_arready),
        .write_resp_fire       (lsu_write_resp_fire),
        .write_addr_fire       (lsu_write_addr_fire)
    );

    task automatic check32(
        input logic [31:0] actual,
        input logic [31:0] expected,
        input string name
    );
        check_count++;
        if (actual !== expected) begin
            fail_count++;
            $display("COV_FAIL %s expected=%08x actual=%08x",
                     name, expected, actual);
        end
    endtask

    task automatic clear_mul_inputs();
        mul_is_op       = 1'b0;
        mul_valid_in    = 1'b0;
        mul_ctrl_ready  = 1'b0;
        mul_valid       = 1'b0;
        mul_ctrl_stall  = 1'b0;
        mul_buffer_write = 1'b0;
    endtask

    task automatic clear_lsu_inputs();
        lsu_read_req_valid = 1'b0;
        lsu_mem_addr       = '0;
        lsu_mem_addr_index = '0;
        lsu_rd_addr        = '0;
        lsu_commit_id      = '0;
        lsu_load_type      = '0;
        lsu_read_wr_ptr    = '0;
        lsu_read_rd_ptr    = '0;
        lsu_read_count     = '0;
        lsu_queued_response = 1'b0;
        lsu_curr_addr_index  = '0;
        lsu_curr_rd_addr     = '0;
        lsu_curr_commit_id   = '0;
        lsu_curr_load_type   = '0;
        lsu_rdata            = '0;
        lsu_reg_wdata        = '0;
        lsu_read_full        = 1'b0;
        lsu_after_write_clear = 1'b1;
        lsu_write_resp_pending = 1'b0;
        lsu_write_fifo_empty = 1'b1;
        lsu_arvalid          = 1'b0;
        lsu_arready          = 1'b0;
        lsu_write_resp_fire  = 1'b0;
        lsu_write_addr_fire  = 1'b0;
    endtask

    // Issue one read and return its response after an exact number of cycles.
    // The explicit pointer selection makes the latency counter index stable.
    task automatic issue_read_with_latency(
        input int delay_cycles,
        input logic [FIFO_PTR_WIDTH-1:0] slot
    );
        int gap;
        @(negedge clk);
        lsu_read_req_valid = 1'b1;
        lsu_mem_addr       = 32'h0000_1000 + (slot * 4);
        lsu_mem_addr_index = '0;
        lsu_read_wr_ptr    = slot;
        lsu_arvalid        = 1'b1;
        lsu_arready        = 1'b1;
        lsu_after_write_clear = 1'b1;
        @(posedge clk);
        #1;
        @(negedge clk);
        lsu_read_req_valid = 1'b0;
        lsu_arvalid        = 1'b0;
        lsu_arready        = 1'b0;
        lsu_queued_response = 1'b0;
        for (gap = 1; gap < delay_cycles; gap++) begin
            @(posedge clk);
            #1;
            @(negedge clk);
        end
        lsu_read_rd_ptr = slot;
        lsu_queued_response = 1'b1;
        @(posedge clk);
        #1;
        @(negedge clk);
        lsu_queued_response = 1'b0;
        lsu_read_rd_ptr = '0;
    endtask

    initial begin
        check_count = 0;
        fail_count = 0;
        clear_mul_inputs();
        clear_lsu_inputs();
        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // Two accepted requests exercise the back-to-back acceptance path.
        @(negedge clk);
        mul_is_op        = 1'b1;
        mul_valid_in     = 1'b1;
        mul_ctrl_ready   = 1'b1;
        mul_valid        = 1'b1;
        mul_ctrl_stall   = 1'b1;
        mul_buffer_write = 1'b1;
        @(posedge clk);
        #1;
        @(posedge clk);
        #1;
        clear_mul_inputs();
        @(negedge clk);

        // A request followed by a response at each latency bucket.
        issue_read_with_latency(1, 0);
        issue_read_with_latency(2, 0);
        issue_read_with_latency(3, 0);
        issue_read_with_latency(4, 0);
        issue_read_with_latency(5, 0);

        // Record a pending store, then observe same-word and different-word
        // load blocking.  Word address bits intentionally differ by 4 bytes.
        @(negedge clk);
        clear_lsu_inputs();
        lsu_mem_addr = 32'h0000_2000;
        lsu_write_addr_fire = 1'b1;
        @(posedge clk);
        #1;
        @(negedge clk);
        lsu_write_addr_fire = 1'b0;
        lsu_read_req_valid = 1'b1;
        lsu_after_write_clear = 1'b0;
        lsu_mem_addr = 32'h0000_2000;
        @(posedge clk);
        #1;
        @(negedge clk);
        lsu_mem_addr = 32'h0000_2004;
        @(posedge clk);
        #1;
        @(negedge clk);
        clear_lsu_inputs();

        // Exercise full-read and AR-ready backpressure counters.
        @(negedge clk);
        lsu_read_req_valid = 1'b1;
        lsu_read_full = 1'b1;
        @(posedge clk);
        #1;
        @(negedge clk);
        clear_lsu_inputs();
        lsu_read_req_valid = 1'b1;
        lsu_arvalid = 1'b1;
        lsu_arready = 1'b0;
        @(posedge clk);
        #1;
        @(negedge clk);
        clear_lsu_inputs();

        // Write-response and non-empty write-FIFO occupancy are independent
        // of the read path and can be sampled in one cycle.
        @(negedge clk);
        lsu_write_resp_pending = 1'b1;
        lsu_write_fifo_empty = 1'b0;
        @(posedge clk);
        #1;
        @(negedge clk);
        clear_lsu_inputs();

        // Fill every pending-store slot and wrap the write pointer.  The
        // wrapped address collides with the first entry, while a response in
        // the same cycle clears that entry and advances the read pointer.
        @(negedge clk);
        lsu_write_addr_fire = 1'b1;
        repeat (15) begin
            @(posedge clk);
            #1;
            @(negedge clk);
        end
        lsu_write_resp_fire = 1'b1;
        @(posedge clk);
        #1;
        @(negedge clk);
        clear_lsu_inputs();

        check32(u_mul_probe.perf_req_mul, 32'd2, "MUL request count");
        check32(u_mul_probe.perf_accept, 32'd2, "MUL accept count");
        check32(u_mul_probe.perf_back_to_back_accept, 32'd1,
                "MUL back-to-back count");
        check32(u_mul_probe.perf_result_valid, 32'd2,
                "MUL result-valid count");
        check32(u_mul_probe.perf_wb_stall, 32'd2, "MUL wb-stall count");
        check32(u_mul_probe.perf_buffer_write, 32'd2,
                "MUL buffer-write count");
        check32(u_lsu_probe.perf_read_latency_1, 32'd1, "LSU latency-1");
        check32(u_lsu_probe.perf_read_latency_2, 32'd1, "LSU latency-2");
        check32(u_lsu_probe.perf_read_latency_3, 32'd1, "LSU latency-3");
        check32(u_lsu_probe.perf_read_latency_4, 32'd1, "LSU latency-4");
        check32(u_lsu_probe.perf_read_latency_5p, 32'd1, "LSU latency-5+");
        check32(u_lsu_probe.perf_read_req_cycle, 32'd9,
                "LSU read-request count");
        check32(u_lsu_probe.perf_read_req_block_read_full, 32'd1,
                "LSU read-FIFO-full block");
        check32(u_lsu_probe.perf_read_req_wait_ready, 32'd1,
                "LSU AR-ready wait");
        check32(u_lsu_probe.perf_read_req_block_store, 32'd2,
                "LSU store block");
        check32(u_lsu_probe.perf_read_block_store_same_word, 32'd1,
                "LSU same-word store block");
        check32(u_lsu_probe.perf_read_block_store_diff_word, 32'd1,
                "LSU different-word store block");
        check32(u_lsu_probe.perf_write_resp_pending_cycle, 32'd1,
                "LSU write-response pending");
        check32(u_lsu_probe.perf_write_fifo_nonempty_cycle, 32'd1,
                "LSU write-FIFO occupancy");
        check32(u_lsu_probe.perf_store_pending_overflow, 32'd1,
                "LSU pending-store overflow");

        if (fail_count != 0) begin
            $display("COV_FAIL module=perf_probe pass=%0d fail=%0d",
                     check_count, fail_count);
            $fatal(1, "performance probe checks failed");
        end
        $display("COV_CASE_PASS module=perf_probe pass=%0d fail=%0d",
                 check_count, fail_count);
        $finish;
    end
endmodule
