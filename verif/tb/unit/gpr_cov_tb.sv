`timescale 1ns/1ps
`include "defines.svh"

module gpr_cov_tb;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic we_i = 1'b0;
    logic [`REG_ADDR_WIDTH-1:0] waddr_i = '0;
    logic [`REG_DATA_WIDTH-1:0] wdata_i = '0;
    logic [`REG_ADDR_WIDTH-1:0] raddr1_i = '0;
    logic [`REG_ADDR_WIDTH-1:0] raddr2_i = '0;
    wire [`REG_DATA_WIDTH-1:0] rdata1_o;
    wire [`REG_DATA_WIDTH-1:0] rdata1_raw_o;
    wire [`REG_DATA_WIDTH-1:0] rdata2_o;
    int unsigned pass_count;
    int unsigned fail_count;

    always #5 clk = ~clk;

    gpr dut (
        .clk,
        .rst_n,
        .we_i,
        .waddr_i,
        .wdata_i,
        .raddr1_i,
        .rdata1_o,
        .rdata1_raw_o,
        .raddr2_i,
        .rdata2_o
    );

`ifndef VERILATOR
    covergroup gpr_cg with function sample(
        bit [4:0] address, bit second_port, bit forwarding, bit zero_register);
        option.per_instance = 1;
        cp_address: coverpoint address { bins registers[] = {[0:31]}; }
        cp_port: coverpoint second_port;
        cp_forwarding: coverpoint forwarding;
        cp_zero_register: coverpoint zero_register;
    endgroup

    gpr_cg functional_coverage = new;
`endif

    task automatic check_equal(
        input logic [31:0] actual,
        input logic [31:0] expected,
        input string item_name
    );
        if (actual !== expected) begin
            fail_count++;
            $error("%s actual=%08x expected=%08x", item_name, actual, expected);
        end else begin
            pass_count++;
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        for (int address = 1; address < 32; address++) begin
            @(negedge clk);
            we_i = 1'b1;
            waddr_i = address[4:0];
            wdata_i = 32'hc000_0000 ^ (address * 32'h0101_0101);
            raddr1_i = address[4:0];
            raddr2_i = address[4:0];
            #1;
            check_equal(rdata1_o, wdata_i, "第一读端口同周期写入转发");
            check_equal(rdata2_o, wdata_i, "第二读端口同周期写入转发");
`ifndef VERILATOR
            functional_coverage.sample(address[4:0], 1'b0, 1'b1, 1'b0);
            functional_coverage.sample(address[4:0], 1'b1, 1'b1, 1'b0);
`endif
            @(posedge clk);
            @(negedge clk);
            we_i = 1'b0;
            #1;
            check_equal(rdata1_o, wdata_i, "第一读端口写后读取");
            check_equal(rdata2_o, wdata_i, "第二读端口写后读取");
`ifndef VERILATOR
            functional_coverage.sample(address[4:0], 1'b0, 1'b0, 1'b0);
            functional_coverage.sample(address[4:0], 1'b1, 1'b0, 1'b0);
`endif
        end

        @(negedge clk);
        we_i = 1'b1;
        waddr_i = 5'd0;
        wdata_i = 32'hffff_ffff;
        raddr1_i = 5'd0;
        raddr2_i = 5'd0;
        #1;
        check_equal(rdata1_o, 32'd0, "第一读端口零寄存器保护");
        check_equal(rdata2_o, 32'd0, "第二读端口零寄存器保护");
`ifndef VERILATOR
        functional_coverage.sample(5'd0, 1'b0, 1'b1, 1'b1);
        functional_coverage.sample(5'd0, 1'b1, 1'b0, 1'b1);
`endif

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=gpr pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
`ifndef VERILATOR
        $display("COV_CASE_PASS module=gpr pass=%0d fail=0 functional=%.2f",
                 pass_count, functional_coverage.get_inst_coverage());
`else
        $display("COV_CASE_PASS module=gpr pass=%0d fail=0", pass_count);
`endif
        $finish;
    end
endmodule
