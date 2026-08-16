`timescale 1ns/1ps

`include "defines.svh"

// 本测试平台直接检查压缩取指字拆分模块。
// 激励序列检查各输出指令形式和高半字保存状态更新。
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

    `include "verif/include/coverage_check_tasks.svh"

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

        // 以三十二位指令开始的对齐 AXI 字必须在一个周期内通过。
        drive_fetch(32'h0000_0100, 32'hab00_0003, 1'b1);
        check_output("low full", 1'b1, 32'hab00_0003, 32'h0000_0100, 1'b0);
        step();

        // 取指地址指向高半字时，可以直接输出一条压缩指令。
        drive_fetch(32'h0000_0102, 32'h0001_1111, 1'b1);
        check_output("upper compressed", 1'b1, 32'h0000_0001,
                     32'h0000_0102, 1'b1);
        step();

        // 低半字压缩指令先输出，并保存高半字压缩指令。
        // 保存的高半字随后输出，不再消耗第二个取指字。
        drive_fetch(32'h0000_0200, 32'h0002_0001, 1'b1);
        check_output("low compressed", 1'b1, 32'h0000_0001,
                     32'h0000_0200, 1'b1);
        step();
        drive_fetch(32'h0000_0204, '0, 1'b0);
        check_bit("pending compressed stalls fetch", 1'b1, fetch_stall_o);
        check_output("pending compressed", 1'b1, 32'h0000_0002,
                     32'h0000_0202, 1'b1);
        step();

        // 高半字也可以是一条三十二位指令的起始部分。
        // 下一次取指提供其剩余半字，并保存紧随其后的高半字。
        // 该高半字与下一取指字的低半字组成完整三十二位指令。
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

        // 开始下方清除测试前，先移除已经保存的完整指令。
        @(negedge clk);
        flush_i = 1'b1;
        fetch_valid_i = 1'b0;
        #1;
        step();
        @(negedge clk);
        flush_i = 1'b0;

        // 暂停期间保持状态，再确认清除操作会在输出前删除已保存的指令片段。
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
