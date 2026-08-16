`timescale 1ns/1ps

`include "defines.svh"

// 本测试平台直接检查默认 p3、p4、p5 片上系统未例化的自研基础 RTL 模块。
// 每个被测模块都通过公开端口驱动，小容量存储器使用较小参数，使运行结果保持确定。
module owned_leaf_cov_tb;
    logic clk = 1'b0;
    logic rst_n;

    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic trans_start;
    logic trans_end;
    wire [3:0] trans_count;
    wire [3:0] trans_count_nxt;
    wire trans_active;
    wire trans_active_nxt;
    bus_trans_cnt #(.COUNTER_WIDTH(4)) u_bus_trans_cnt (
        .clk(clk),
        .rst_n(rst_n),
        .transaction_start(trans_start),
        .transaction_end(trans_end),
        .outstanding_count(trans_count),
        .outstanding_count_nxt(trans_count_nxt),
        .has_active_transaction(trans_active),
        .has_active_transaction_nxt(trans_active_nxt)
    );

    logic ram_we;
    logic [3:0] ram_mask;
    logic [5:0] ram_addr;
    logic [31:0] ram_wdata;
    wire [31:0] ram_rdata;
    gnrl_ram #(
        .ADDR_WIDTH(6),
        .DATA_WIDTH(32),
        .INIT_MEM(0)
    ) u_gnrl_ram (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(ram_we),
        .we_mask_i(ram_mask),
        .addr_i(ram_addr),
        .data_i(ram_wdata),
        .data_o(ram_rdata)
    );

    logic init_we;
    logic [3:0] init_mask;
    logic [5:0] init_addr;
    logic [31:0] init_wdata;
    wire [31:0] init_rdata;
    gnrl_ram #(
        .ADDR_WIDTH(6),
        .DATA_WIDTH(32),
        .INIT_MEM(1),
        .INIT_FILE("verif/data/owned_leaf_init.mem")
    ) u_gnrl_ram_init (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(init_we),
        .we_mask_i(init_mask),
        .addr_i(init_addr),
        .data_i(init_wdata),
        .data_o(init_rdata)
    );

    logic pd_we;
    logic [3:0] pd_mask;
    logic [5:0] pd_waddr;
    logic [5:0] pd_raddr;
    logic [31:0] pd_wdata;
    wire [31:0] pd_rdata;
    gnrl_ram_pseudo_dual #(
        .ADDR_WIDTH(6),
        .DATA_WIDTH(32),
        .INIT_MEM(0)
    ) u_gnrl_ram_pseudo_dual (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(pd_we),
        .we_mask_i(pd_mask),
        .waddr_i(pd_waddr),
        .data_i(pd_wdata),
        .raddr_i(pd_raddr),
        .data_o(pd_rdata)
    );

    logic ram4_we;
    logic [1:0] ram4_waddr;
    logic [31:0] ram4_wdata;
    logic [1:0] ram4_raddr0;
    logic [1:0] ram4_raddr1;
    logic [1:0] ram4_raddr2;
    logic [1:0] ram4_raddr3;
    wire [31:0] ram4_rdata0;
    wire [31:0] ram4_rdata1;
    wire [31:0] ram4_rdata2;
    wire [31:0] ram4_rdata3;
    gnrl_ram_4r1w_async #(
        .DATA_WIDTH(32),
        .ADDR_WIDTH(2),
        .DEPTH(4)
    ) u_gnrl_ram_4r1w_async (
        .clk(clk),
        .write_enable_i(ram4_we),
        .write_addr_i(ram4_waddr),
        .write_data_i(ram4_wdata),
        .read0_addr_i(ram4_raddr0),
        .read0_data_o(ram4_rdata0),
        .read1_addr_i(ram4_raddr1),
        .read1_data_o(ram4_rdata1),
        .read2_addr_i(ram4_raddr2),
        .read2_data_o(ram4_rdata2),
        .read3_addr_i(ram4_raddr3),
        .read3_data_o(ram4_rdata3)
    );

    logic ticket_push;
    logic ticket_pop;
    logic [`REG_DATA_WIDTH-1:0] ticket_wdata;
    logic [`COMMIT_ID_WIDTH-1:0] ticket_commit;
    wire [`REG_DATA_WIDTH-1:0] ticket_rdata;
    wire [`COMMIT_ID_WIDTH-1:0] ticket_rcommit;
    wire ticket_full;
    wire ticket_empty;
    reg_wb_ticket_fifo u_reg_wb_ticket_fifo (
        .clk(clk),
        .rst_n(rst_n),
        .wdata_i(ticket_wdata),
        .commit_id_i(ticket_commit),
        .push(ticket_push),
        .pop(ticket_pop),
        .wdata_o(ticket_rdata),
        .commit_id_o(ticket_rcommit),
        .full(ticket_full),
        .empty(ticket_empty)
    );

    logic gate_test_mode;
    logic gate_enable;
    wire gated_clk;
    e203_clkgate u_e203_clkgate (
        .clk_in(clk),
        .test_mode(gate_test_mode),
        .clock_en(gate_enable),
        .clk_out(gated_clk)
    );

    task automatic tick;
        begin
            @(posedge clk);
            #2;
        end
    endtask

    task automatic write_gnrl_ram(
        input logic [5:0] address,
        input logic [31:0] data,
        input logic [3:0] mask
    );
        begin
            @(negedge clk);
            ram_addr = address;
            ram_wdata = data;
            ram_mask = mask;
            ram_we = 1'b1;
            tick();
            @(negedge clk);
            ram_we = 1'b0;
            ram_mask = '0;
        end
    endtask

    task automatic read_gnrl_ram(
        input logic [5:0] address,
        input logic [31:0] expected
    );
        begin
            @(negedge clk);
            ram_addr = address;
            tick();
            check32("gnrl_ram read", expected, ram_rdata);
        end
    endtask

    task automatic write_pseudo_dual(
        input logic [5:0] address,
        input logic [31:0] data,
        input logic [3:0] mask
    );
        begin
            @(negedge clk);
            pd_waddr = address;
            pd_wdata = data;
            pd_mask = mask;
            pd_we = 1'b1;
            tick();
            @(negedge clk);
            pd_we = 1'b0;
            pd_mask = '0;
        end
    endtask

    task automatic write_ram4(
        input logic [1:0] address,
        input logic [31:0] data
    );
        begin
            @(negedge clk);
            ram4_waddr = address;
            ram4_wdata = data;
            ram4_we = 1'b1;
            tick();
            @(negedge clk);
            ram4_we = 1'b0;
        end
    endtask

    task automatic ticket_step(
        input logic push,
        input logic pop,
        input logic [31:0] data,
        input logic [`COMMIT_ID_WIDTH-1:0] commit
    );
        begin
            @(negedge clk);
            ticket_push = push;
            ticket_pop = pop;
            ticket_wdata = data;
            ticket_commit = commit;
            tick();
            @(negedge clk);
            ticket_push = 1'b0;
            ticket_pop = 1'b0;
        end
    endtask

    initial begin
        rst_n = 1'b0;
        trans_start = 1'b0;
        trans_end = 1'b0;
        ram_we = 1'b0;
        ram_mask = '0;
        ram_addr = '0;
        ram_wdata = '0;
        init_we = 1'b0;
        init_mask = '0;
        init_addr = '0;
        init_wdata = '0;
        pd_we = 1'b0;
        pd_mask = '0;
        pd_waddr = '0;
        pd_raddr = '0;
        pd_wdata = '0;
        ram4_we = 1'b0;
        ram4_waddr = '0;
        ram4_wdata = '0;
        ram4_raddr0 = '0;
        ram4_raddr1 = '0;
        ram4_raddr2 = '0;
        ram4_raddr3 = '0;
        ticket_push = 1'b0;
        ticket_pop = 1'b0;
        ticket_wdata = '0;
        ticket_commit = '0;
        gate_test_mode = 1'b0;
        gate_enable = 1'b0;

        repeat (2) tick();
        rst_n = 1'b1;
        tick();

        check32("counter reset", 32'd0, {28'd0, trans_count});
        trans_start = 1'b1;
        trans_end = 1'b0;
        #1;
        check_bit("counter next active", 1'b1, trans_active_nxt);
        tick();
        check32("counter increment", 32'd1, {28'd0, trans_count});
        trans_start = 1'b1;
        trans_end = 1'b1;
        tick();
        check32("counter hold both", 32'd1, {28'd0, trans_count});
        trans_start = 1'b0;
        trans_end = 1'b0;
        tick();
        check32("counter hold idle", 32'd1, {28'd0, trans_count});
        trans_end = 1'b1;
        #1;
        check_bit("counter decrements inactive", 1'b0, trans_active_nxt);
        tick();
        check32("counter decrement", 32'd0, {28'd0, trans_count});
        trans_end = 1'b0;

        write_gnrl_ram(6'h04, 32'h1122_3344, 4'b1111);
        write_gnrl_ram(6'h04, 32'haabb_ccdd, 4'b0101);
        read_gnrl_ram(6'h04, 32'h11bb_33dd);
        @(negedge clk);
        init_addr = 6'h04;
        tick();
        check32("initialized RAM", 32'h1122_3344, init_rdata);

        write_pseudo_dual(6'h08, 32'h0102_0304, 4'b1111);
        write_pseudo_dual(6'h08, 32'ha0b0_c0d0, 4'b1010);
        @(negedge clk);
        pd_raddr = 6'h08;
        tick();
        check32("pseudo dual RAM", 32'ha002_c004, pd_rdata);

        // 两次写入分别访问两个 bank，四个异步读口分别读取两个地址。
        write_ram4(2'b00, 32'h1357_9bdf);
        write_ram4(2'b10, 32'h2468_ace0);
        @(negedge clk);
        ram4_raddr0 = 2'b00;
        ram4_raddr1 = 2'b10;
        ram4_raddr2 = 2'b00;
        ram4_raddr3 = 2'b10;
        #1;
        check32("four-read RAM port0 bank0", 32'h1357_9bdf, ram4_rdata0);
        check32("four-read RAM port1 bank1", 32'h2468_ace0, ram4_rdata1);
        check32("four-read RAM port2 bank0", 32'h1357_9bdf, ram4_rdata2);
        check32("four-read RAM port3 bank1", 32'h2468_ace0, ram4_rdata3);
        ram4_raddr0 = 2'b10;
        ram4_raddr1 = 2'b00;
        ram4_raddr2 = 2'b10;
        ram4_raddr3 = 2'b00;
        #1;
        check32("four-read RAM port0 bank1", 32'h2468_ace0, ram4_rdata0);
        check32("four-read RAM port1 bank0", 32'h1357_9bdf, ram4_rdata1);
        check32("four-read RAM port2 bank1", 32'h2468_ace0, ram4_rdata2);
        check32("four-read RAM port3 bank0", 32'h1357_9bdf, ram4_rdata3);

        check_bit("ticket empty after reset", 1'b1, ticket_empty);
        ticket_step(1'b1, 1'b0, 32'h1111_0001, 'h1);
        check_bit("ticket nonempty", 1'b0, ticket_empty);
        check32("ticket head data", 32'h1111_0001, ticket_rdata);
        ticket_step(1'b1, 1'b0, 32'h2222_0002, 'h2);
        check_bit("ticket full", 1'b1, ticket_full);
        ticket_step(1'b1, 1'b1, 32'h3333_0003, 'h3);
        check32("ticket simultaneous replacement", 32'h2222_0002,
                ticket_rdata);
        ticket_step(1'b0, 1'b1, '0, '0);
        check32("ticket final data", 32'h3333_0003, ticket_rdata);
        ticket_step(1'b0, 1'b1, '0, '0);
        check_bit("ticket empty after pops", 1'b1, ticket_empty);

        @(negedge clk);
        gate_enable = 1'b1;
        #1;
        check_bit("clock gate transparent low", 1'b0, gated_clk);
        @(posedge clk);
        #1;
        check_bit("clock gate enabled high", 1'b1, gated_clk);
        @(negedge clk);
        gate_enable = 1'b0;
        gate_test_mode = 1'b1;
        @(posedge clk);
        #1;
        check_bit("clock gate test high", 1'b1, gated_clk);
        gate_test_mode = 1'b0;
        @(negedge clk);
        #1;
        @(posedge clk);
        #1;
        check_bit("clock gate FPGA high", 1'b1, gated_clk);

        finish_case("owned_leaf");
    end

    initial begin
        #2ms;
        $fatal(1, "COV_CASE_TIMEOUT module=owned_leaf");
    end
endmodule
