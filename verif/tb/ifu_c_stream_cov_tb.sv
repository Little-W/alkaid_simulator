`timescale 1ns/1ps

`include "defines.svh"

// Directly exercise the compressed-fetch word splitter.  The sequence covers
// each emitted instruction form and every retained-upper-half update.
module ifu_c_stream_cov_tb;
    logic clk = 1'b0;
    logic rst_n;
    logic flush_i;
    logic stall_i;
    logic [`INST_DATA_WIDTH-1:0] fetch_inst_i;
    logic [`INST_ADDR_WIDTH-1:0] fetch_addr_i;
    logic fetch_valid_i;
    wire fetch_stall_o;
    wire [`INST_DATA_WIDTH-1:0] inst_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_len_2_o;
    wire inst_valid_o;

    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    ifu_c_stream dut (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .stall_i(stall_i),
        .fetch_inst_i(fetch_inst_i),
        .fetch_addr_i(fetch_addr_i),
        .fetch_valid_i(fetch_valid_i),
        .fetch_stall_o(fetch_stall_o),
        .inst_o(inst_o),
        .inst_addr_o(inst_addr_o),
        .inst_len_2_o(inst_len_2_o),
        .inst_valid_o(inst_valid_o)
    );

    task automatic step;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task automatic drive_fetch(
        input logic [`INST_ADDR_WIDTH-1:0] address,
        input logic [31:0] instruction,
        input logic valid
    );
        begin
            @(negedge clk);
            fetch_addr_i = address;
            fetch_inst_i = instruction;
            fetch_valid_i = valid;
            #1;
        end
    endtask

    task automatic check_output(
        input string label,
        input logic valid,
        input logic [31:0] instruction,
        input logic [`INST_ADDR_WIDTH-1:0] address,
        input logic len2
    );
        begin
            check_bit({label, " valid"}, valid, inst_valid_o);
            if (valid) begin
                check32({label, " data"}, instruction, inst_o);
                check32({label, " address"}, address, inst_addr_o);
                check_bit({label, " length"}, len2, inst_len_2_o);
            end
        end
    endtask

    initial begin
        rst_n = 1'b0;
        flush_i = 1'b0;
        stall_i = 1'b0;
        fetch_inst_i = '0;
        fetch_addr_i = '0;
        fetch_valid_i = 1'b0;

        step();
        rst_n = 1'b1;
        step();
        check_output("idle", 1'b0, '0, '0, 1'b0);

        // An aligned AXI word beginning with a 32-bit instruction passes
        // through in one cycle.
        drive_fetch(32'h0000_0100, 32'hab00_0003, 1'b1);
        check_output("low full", 1'b1, 32'hab00_0003, 32'h0000_0100, 1'b0);
        step();

        // A fetch word whose address points at the upper half can directly
        // emit a compressed instruction.
        drive_fetch(32'h0000_0102, 32'h0001_1111, 1'b1);
        check_output("upper compressed", 1'b1, 32'h0000_0001,
                     32'h0000_0102, 1'b1);
        step();

        // Low compressed emits first and saves a compressed upper half.  The
        // saved half then emits without consuming a second fetch word.
        drive_fetch(32'h0000_0200, 32'h0002_0001, 1'b1);
        check_output("low compressed", 1'b1, 32'h0000_0001,
                     32'h0000_0200, 1'b1);
        step();
        drive_fetch(32'h0000_0204, '0, 1'b0);
        check_bit("pending compressed stalls fetch", 1'b1, fetch_stall_o);
        check_output("pending compressed", 1'b1, 32'h0000_0002,
                     32'h0000_0202, 1'b1);
        step();

        // The upper half can instead start a 32-bit instruction.  The next
        // fetch supplies its lower half and also stores a following upper
        // 32-bit instruction.
        drive_fetch(32'h0000_0302, 32'h0003_2222, 1'b1);
        check_output("upper full retained", 1'b0, '0, '0, 1'b0);
        step();
        drive_fetch(32'h0000_0304, 32'h0003_3333, 1'b1);
        check_output("pending full", 1'b1, 32'h3333_0003,
                     32'h0000_0302, 1'b0);
        step();
        drive_fetch(32'h0000_0308, 32'h4444_0001, 1'b1);
        check_output("second pending full", 1'b1, 32'h0001_0003,
                     32'h0000_0306, 1'b0);
        step();

        // Remove the retained full instruction before starting the flush
        // scenario below.
        @(negedge clk);
        flush_i = 1'b1;
        fetch_valid_i = 1'b0;
        #1;
        step();
        @(negedge clk);
        flush_i = 1'b0;

        // Hold state while stalled, then prove a flush removes the retained
        // fragment before it can be emitted.
        drive_fetch(32'h0000_0400, 32'h0003_0001, 1'b1);
        check_output("flush setup compressed", 1'b1, 32'h0000_0001,
                     32'h0000_0400, 1'b1);
        step();
        @(negedge clk);
        stall_i = 1'b1;
        fetch_valid_i = 1'b0;
        #1;
        check_bit("downstream stall", 1'b1, fetch_stall_o);
        check_output("stalled pending", 1'b0, '0, '0, 1'b0);
        step();
        @(negedge clk);
        stall_i = 1'b0;
        flush_i = 1'b1;
        #1;
        step();
        @(negedge clk);
        flush_i = 1'b0;
        #1;
        check_output("flushed", 1'b0, '0, '0, 1'b0);

        finish_case("ifu_c_stream");
    end

    initial begin
        #20us;
        $fatal(1, "COV_CASE_TIMEOUT module=ifu_c_stream");
    end
endmodule
