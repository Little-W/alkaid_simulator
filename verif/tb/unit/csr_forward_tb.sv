`timescale 1ns/1ps

`include "defines.svh"

// 本测试平台检查较深流水线中相邻 CSR 写入和读取的前递次序。
// 第一条 CSR 写指令先被接受，相关读取指令在下一周期执行。
module csr_forward_tb;
    logic clk;
    logic rst_n;
    logic we_i;
    logic [`BUS_ADDR_WIDTH-1:0] raddr_i;
    logic [`CSR_READ_SEL_WIDTH-1:0] rsel_i;
    logic [`BUS_ADDR_WIDTH-1:0] waddr_i;
    logic [`REG_DATA_WIDTH-1:0] data_i;
    logic clint_we_i;
    logic [`BUS_ADDR_WIDTH-1:0] clint_raddr_i;
    logic [`BUS_ADDR_WIDTH-1:0] clint_waddr_i;
    logic [`REG_DATA_WIDTH-1:0] clint_data_i;
    logic inst_valid_i;
    wire [`REG_DATA_WIDTH-1:0] clint_data_o;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mtvec;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mepc;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mstatus;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mie;
    wire [`REG_DATA_WIDTH-1:0] data_o;

    integer checks;
    integer failures;
    localparam logic [`BUS_ADDR_WIDTH-1:0] MSCRATCH_ADDR =
        {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MSCRATCH};
    localparam logic [`BUS_ADDR_WIDTH-1:0] MTVEC_ADDR =
        {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MTVEC};

    csr #(
        .ENABLE_RV64(1'b0)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(we_i),
        .raddr_i(raddr_i),
        .rsel_i(rsel_i),
        .waddr_i(waddr_i),
        .data_i(data_i),
        .clint_we_i(clint_we_i),
        .clint_raddr_i(clint_raddr_i),
        .clint_waddr_i(clint_waddr_i),
        .clint_data_i(clint_data_i),
        .inst_valid_i(inst_valid_i),
        .clint_data_o(clint_data_o),
        .clint_csr_mtvec(clint_csr_mtvec),
        .clint_csr_mepc(clint_csr_mepc),
        .clint_csr_mstatus(clint_csr_mstatus),
        .clint_csr_mie(clint_csr_mie),
        .data_o(data_o)
    );

    always #5 clk = ~clk;

    task automatic check32(
        input string name,
        input logic [`REG_DATA_WIDTH-1:0] expected,
        input logic [`REG_DATA_WIDTH-1:0] actual
    );
        begin
            checks = checks + 1;
            if (actual !== expected) begin
                failures = failures + 1;
                $display("CHECK_FAIL %s expected=0x%08x actual=0x%08x",
                         name, expected, actual);
            end
        end
    endtask

    task automatic check_bit(
        input string name,
        input logic expected,
        input logic actual
    );
        begin
            checks = checks + 1;
            if (actual !== expected) begin
                failures = failures + 1;
                $display("CHECK_FAIL %s expected=%0b actual=%0b",
                         name, expected, actual);
            end
        end
    endtask

    task automatic check_clint_read(
        input string name,
        input logic [11:0] address
    );
        begin
            clint_raddr_i = {{(`BUS_ADDR_WIDTH-12){1'b0}}, address};
            #1;
            check_bit(name, 1'b1, (^clint_data_o !== 1'bx));
        end
    endtask

    initial begin
        clk = 1'b0;
        // 复位信号产生一次真实下降沿，确保事件驱动仿真器初始化异步复位寄存器。
        rst_n = 1'b1;
        we_i = `WriteDisable;
        raddr_i = MSCRATCH_ADDR;
        rsel_i = `CSR_READ_MSCRATCH;
        waddr_i = '0;
        data_i = '0;
        clint_we_i = `WriteDisable;
        clint_raddr_i = '0;
        clint_waddr_i = '0;
        clint_data_i = '0;
        inst_valid_i = 1'b0;
        checks = 0;
        failures = 0;

        #1;
        rst_n = 1'b0;
        repeat (2) @(posedge clk);
        #2;
        // 复位结束后检查按 CSR 地址选择的读取通路。
        raddr_i = MTVEC_ADDR;
        rsel_i = `CSR_READ_MTVEC;
        #1;
        raddr_i = MSCRATCH_ADDR;
        rsel_i = `CSR_READ_MSCRATCH;
        #1;
        check_bit("reset clears CSR write history", 1'b0,
                  dut.csr_wb_history_valid);
        check32("reset CSR read", `ZeroWord, data_o);

        rst_n = 1'b1;
        @(negedge clk);
        // 逐项读取全部已实现 CSR 地址，确认 CLINT 读端口不会产生未知值。
        check_clint_read("CLINT read MCYCLE", `CSR_MCYCLE);
        check_clint_read("CLINT read MCYCLEH", `CSR_MCYCLEH);
        check_clint_read("CLINT read CYCLE", `CSR_CYCLE);
        check_clint_read("CLINT read CYCLEH", `CSR_CYCLEH);
        check_clint_read("CLINT read MINSTRET", `CSR_MINSTRET);
        check_clint_read("CLINT read MINSTRETH", `CSR_MINSTRETH);
        check_clint_read("CLINT read MTVEC", `CSR_MTVEC);
        check_clint_read("CLINT read MCAUSE", `CSR_MCAUSE);
        check_clint_read("CLINT read MEPC", `CSR_MEPC);
        check_clint_read("CLINT read MIE", `CSR_MIE);
        check_clint_read("CLINT read MSTATUS", `CSR_MSTATUS);
        check_clint_read("CLINT read MSCRATCH", `CSR_MSCRATCH);
        check_clint_read("CLINT read MVENDORID", `CSR_MVENDORID);
        check_clint_read("CLINT read MARCHID", `CSR_MARCHID);
        check_clint_read("CLINT read MIMPID", `CSR_MIMPID);
        check_clint_read("CLINT read MHARTID", `CSR_MHARTID);
        check_clint_read("CLINT read MISA", `CSR_MISA);
        check_clint_read("CLINT read MEDELEG", `CSR_MEDELEG);
        check_clint_read("CLINT read MIDELEG", `CSR_MIDELEG);
        check_clint_read("CLINT read MIP", `CSR_MIP);
        check_clint_read("CLINT read MTVAL", `CSR_MTVAL);
        check_clint_read("CLINT read MCOUNTEREN", `CSR_MCOUNTEREN);
        check_clint_read("CLINT read MCOUNTINHIBIT", `CSR_MCOUNTINHIBIT);
        check_clint_read("CLINT read TIME", `CSR_TIME);
        check_clint_read("CLINT read TIMEH", `CSR_TIMEH);
        clint_raddr_i = MSCRATCH_ADDR;

        we_i = `WriteEnable;
        waddr_i = MSCRATCH_ADDR;
        data_i = 32'h0000_0018;
        #1;
        check32("current WBU write wins", 32'h0000_0018, data_o);

        // CSR 寄存器更新由存储单元延后一拍完成。
        // 下列检查临时改变存储输出，确认一周期写入记录能够向相关读取提供数据。
        @(posedge clk);
        #2;
        we_i = `WriteDisable;
        waddr_i = '0;
        data_i = '0;
        check_bit("history captures accepted CSR WBU write", 1'b1,
                  dut.csr_wb_history_valid);
        raddr_i = MTVEC_ADDR;
        rsel_i = `CSR_READ_MTVEC;
        #1;
        check32("history is address-qualified", `ZeroWord, data_o);

        raddr_i = MSCRATCH_ADDR;
        rsel_i = `CSR_READ_MSCRATCH;
        force dut.mscratch_dfflr.qout_r = 32'hcafe_babe;
        #1;
        check32("one-cycle CSR history forwarding", 32'h0000_0018, data_o);

        clint_we_i = `WriteEnable;
        clint_waddr_i = MSCRATCH_ADDR;
        clint_data_i = 32'h1357_9bdf;
        #1;
        check32("live CLINT write outranks CSR history", 32'h1357_9bdf,
                data_o);

        we_i = `WriteEnable;
        waddr_i = MSCRATCH_ADDR;
        data_i = 32'h2468_ace0;
        #1;
        check32("current WBU write outranks CLINT write", 32'h2468_ace0,
                data_o);

        release dut.mscratch_dfflr.qout_r;
        we_i = `WriteDisable;
        clint_we_i = `WriteDisable;
        @(posedge clk);
        #2;
        check_bit("history expires after one cycle", 1'b0,
                  dut.csr_wb_history_valid);

        rst_n = 1'b0;
        #1;
        check_bit("asynchronous reset clears history", 1'b0,
                  dut.csr_wb_history_valid);

        if (failures != 0) begin
            $display("COV_CASE_FAIL module=csr_forward pass=%0d fail=%0d",
                     checks, failures);
            $fatal(1, "csr forwarding regression failed");
        end
        $display("COV_CASE_PASS module=csr_forward pass=%0d fail=%0d",
                 checks, failures);
        $finish;
    end
endmodule
