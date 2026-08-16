`include "defines.svh"

// 分别检查reg_wb_fifo深度1和深度2配置的并发推入、弹出行为。
module reg_wb_fifo_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic [31:0] fifo1_wdata_i;
    logic [4:0] fifo1_waddr_i;
    logic [`COMMIT_ID_WIDTH-1:0] fifo1_commit_id_i;
    logic fifo1_push;
    logic fifo1_pop;
    wire [31:0] fifo1_wdata_o;
    wire [4:0] fifo1_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] fifo1_commit_id_o;
    wire fifo1_full;
    wire fifo1_empty;
    wire fifo1_count;

    reg_wb_fifo #(.FIFO_DEPTH(1), .FIFO_PTR_WIDTH(0)) fifo_depth1 (
        .clk,
        .rst_n,
        .wdata_i(fifo1_wdata_i),
        .waddr_i(fifo1_waddr_i),
        .commit_id_i(fifo1_commit_id_i),
        .push(fifo1_push),
        .pop(fifo1_pop),
        .wdata_o(fifo1_wdata_o),
        .waddr_o(fifo1_waddr_o),
        .commit_id_o(fifo1_commit_id_o),
        .full(fifo1_full),
        .empty(fifo1_empty),
        .count(fifo1_count)
    );

    logic [31:0] fifo2_wdata_i;
    logic [4:0] fifo2_waddr_i;
    logic [`COMMIT_ID_WIDTH-1:0] fifo2_commit_id_i;
    logic fifo2_push;
    logic fifo2_pop;
    wire [31:0] fifo2_wdata_o;
    wire [4:0] fifo2_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] fifo2_commit_id_o;
    wire fifo2_full;
    wire fifo2_empty;
    wire [1:0] fifo2_count;

    reg_wb_fifo #(.FIFO_DEPTH(2), .FIFO_PTR_WIDTH(1)) fifo_depth2 (
        .clk,
        .rst_n,
        .wdata_i(fifo2_wdata_i),
        .waddr_i(fifo2_waddr_i),
        .commit_id_i(fifo2_commit_id_i),
        .push(fifo2_push),
        .pop(fifo2_pop),
        .wdata_o(fifo2_wdata_o),
        .waddr_o(fifo2_waddr_o),
        .commit_id_o(fifo2_commit_id_o),
        .full(fifo2_full),
        .empty(fifo2_empty),
        .count(fifo2_count)
    );

    task automatic drive_fifo2(
        input logic do_push, input logic do_pop,
        input logic [31:0] data, input logic [4:0] addr,
        input logic [`COMMIT_ID_WIDTH-1:0] cid);
        @(negedge clk);
        fifo2_push = do_push;
        fifo2_pop = do_pop;
        fifo2_wdata_i = data;
        fifo2_waddr_i = addr;
        fifo2_commit_id_i = cid;
        @(posedge clk);
        #1;
        fifo2_push = 0;
        fifo2_pop = 0;
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        fifo1_wdata_i = 0;
        fifo1_waddr_i = 0;
        fifo1_commit_id_i = 0;
        fifo1_push = 0;
        fifo1_pop = 0;
        fifo2_wdata_i = 0;
        fifo2_waddr_i = 0;
        fifo2_commit_id_i = 0;
        fifo2_push = 0;
        fifo2_pop = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;

        @(negedge clk);
        fifo1_wdata_i = 32'h1111_0001;
        fifo1_waddr_i = 5'd1;
        fifo1_commit_id_i = 'd1;
        fifo1_push = 1;
        @(posedge clk);
        #1;
        check_bit("depth1 push makes full", 1, fifo1_full);

        @(negedge clk);
        fifo1_wdata_i = 32'h2222_0002;
        fifo1_waddr_i = 5'd2;
        fifo1_commit_id_i = 'd2;
        fifo1_push = 1;
        fifo1_pop = 1;
        @(posedge clk);
        #1;
        check32("depth1 simultaneous push/pop data",
                32'h2222_0002, fifo1_wdata_o);
        check32("depth1 simultaneous push/pop metadata",
                {24'd0, 3'd2, 5'd2},
                {24'd0, {{(3-`COMMIT_ID_WIDTH){1'b0}},
                         fifo1_commit_id_o}, fifo1_waddr_o});

        @(negedge clk);
        fifo1_push = 0;
        fifo1_pop = 1;
        @(posedge clk);
        #1;
        fifo1_pop = 0;
        check_bit("depth1 pop makes empty", 1, fifo1_empty);

        drive_fifo2(1, 0, 32'haaaa_0001, 5'd3, 'd0);
        drive_fifo2(1, 0, 32'hbbbb_0002, 5'd4, 'd1);
        check_bit("depth2 second push makes full", 1, fifo2_full);
        check32("depth2 head before shift", 32'haaaa_0001,
                fifo2_wdata_o);

        drive_fifo2(0, 1, 32'd0, 5'd0, 'd0);
        check32("depth2 shift exposes second entry", 32'hbbbb_0002,
                fifo2_wdata_o);
        drive_fifo2(1, 0, 32'hcccc_0003, 5'd5, 'd2);
        check_bit("depth2 refill makes full", 1, fifo2_full);

        drive_fifo2(1, 1, 32'hdddd_0004, 5'd6, 'd3);
        check32("depth2 full simultaneous head", 32'hcccc_0003,
                fifo2_wdata_o);
        drive_fifo2(0, 1, 32'd0, 5'd0, 'd0);
        check32("depth2 simultaneous tail retained", 32'hdddd_0004,
                fifo2_wdata_o);
        drive_fifo2(0, 1, 32'd0, 5'd0, 'd0);
        check_bit("depth2 drains to empty", 1, fifo2_empty);

        // 读指针为未知值时，低位数据应与数组的未知地址读取保持一致。
        // 该检查覆盖读端选择器的默认分支，随后释放强制值恢复正常状态。
        force fifo_depth2.gen_depth2.read_ptr_q = 1'bx;
        #1;
        check_bit("depth2 unknown read pointer returns unknown low bit",
                  1'bx, fifo2_wdata_o[0]);
        release fifo_depth2.gen_depth2.read_ptr_q;

        finish_case("reg_wb_fifo");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=reg_wb_fifo");
    end
endmodule
