`include "defines.svh"

// 检查 ifu_axi_master 的普通 AXI 读请求、读错误和指令队列并行操作。
module ifu_axi_master_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic stall_axi_i;
    logic stall_request_i;
    logic jump_flag_i;
    logic [`INST_ADDR_WIDTH-1:0] pc_i;
    wire read_resp_error_o;
    wire [`INST_DATA_WIDTH-1:0] inst_data_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_valid_o;
    wire pc_stall_o;
    wire M_AXI_ARVALID;
    logic M_AXI_ARREADY;
    wire [1:0] M_AXI_ARID;
    wire [7:0] M_AXI_ARLEN;
    wire [2:0] M_AXI_ARSIZE;
    wire [1:0] M_AXI_ARBURST;
    wire M_AXI_ARLOCK;
    wire [3:0] M_AXI_ARCACHE;
    wire [3:0] M_AXI_ARQOS;
    logic [1:0] M_AXI_RID;
    logic [31:0] M_AXI_RDATA;
    logic [1:0] M_AXI_RRESP;
    logic M_AXI_RLAST;
    logic M_AXI_RVALID;
    wire M_AXI_RREADY;
    wire [31:0] M_AXI_ARADDR;

    ifu_axi_master dut (
        .clk,
        .rst_n,
        .stall_axi_i,
        .stall_request_i,
        .jump_flag_i,
        .pc_i,
        .read_resp_error_o,
        .inst_data_o,
        .inst_addr_o,
        .direct_target_o(),
        .jalr_request_hit_i(1'b0),
        .jalr_hit_meta_o(),
        .inst_valid_o,
        .pc_stall_o,
        .meta_addr_push_o(),
        .meta_addr_push_ptr_o(),
        .meta_addr_rd_ptr_o(),
        .meta_inst_push_o(),
        .meta_inst_wr_ptr_o(),
        .meta_inst_rd_ptr_o(),
        .meta_inst_fifo_empty_o(),
        .meta_direct_response_o(),
        .M_AXI_ARID,
        .M_AXI_ARADDR,
        .M_AXI_ARLEN,
        .M_AXI_ARSIZE,
        .M_AXI_ARBURST,
        .M_AXI_ARLOCK,
        .M_AXI_ARCACHE,
        .M_AXI_ARPROT(),
        .M_AXI_ARQOS,
        .M_AXI_ARVALID,
        .M_AXI_ARREADY,
        .M_AXI_RID,
        .M_AXI_RDATA,
        .M_AXI_RRESP,
        .M_AXI_RLAST,
        .M_AXI_RVALID,
        .M_AXI_RREADY
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        stall_axi_i = 0;
        stall_request_i = 0;
        jump_flag_i = 0;
        pc_i = 32'h8000_0000;
        M_AXI_ARREADY = 0;
        M_AXI_RID = 0;
        M_AXI_RDATA = 32'h0000_0013;
        M_AXI_RRESP = 0;
        M_AXI_RLAST = 1;
        M_AXI_RVALID = 0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1;
        M_AXI_ARREADY = 1;
        #1;
        check_bit("IFU normal AR request", 1, M_AXI_ARVALID);
        check32("IFU normal AR address", 32'h8000_0000,
                M_AXI_ARADDR);
        check32("IFU full AXI AR ID", 32'd0, {30'd0, M_AXI_ARID});
        check32("IFU full AXI single-beat length", 32'd0,
                {24'd0, M_AXI_ARLEN});
        check32("IFU full AXI word size", 32'd2,
                {29'd0, M_AXI_ARSIZE});
        check32("IFU full AXI increment burst", 32'd1,
                {30'd0, M_AXI_ARBURST});
        check_bit("IFU full AXI unlocked request", 0, M_AXI_ARLOCK);
        @(posedge clk);
        #1;

        @(negedge clk);
        M_AXI_ARREADY = 0;
        M_AXI_RRESP = 2'b10;
        M_AXI_RVALID = 1;
        @(posedge clk);
        #1;
        M_AXI_RVALID = 0;
        M_AXI_RRESP = 0;
        check_bit("IFU sticky AXI read error", 1,
                  read_resp_error_o);

        // 重新复位后连续发出两个请求，在第二个响应到达时同时推入和弹出。
        @(negedge clk);
        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        stall_axi_i = 0;
        M_AXI_ARREADY = 1;
        pc_i = 32'h8000_1000;
        @(posedge clk);
        @(negedge clk);
        pc_i = 32'h8000_1004;
        @(posedge clk);

        @(negedge clk);
        M_AXI_ARREADY = 0;
        stall_axi_i = 1;
        M_AXI_RVALID = 1;
        M_AXI_RDATA = 32'h0000_0013;
        @(posedge clk);
        #1;
        check32("IFU buffered response count", 32'd1,
                dut.inst_fifo_count);

        @(negedge clk);
        stall_axi_i = 0;
        M_AXI_RDATA = 32'h0010_0093;
        #1;
        check32("IFU simultaneous queue operation", 32'd3,
                dut.inst_fifo_op);
        @(posedge clk);
        #1;
        M_AXI_RVALID = 0;
        check32("IFU simultaneous queue count retained", 32'd1,
                dut.inst_fifo_count);

        // RVC 高半字由流整理器发射时，响应消费需要暂停，
        // 但下一个顺序取指 AR 必须能够并行发出。
        @(negedge clk);
        rst_n = 0;
        M_AXI_RVALID = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        stall_axi_i = 1;
        stall_request_i = 0;
        M_AXI_ARREADY = 1;
        pc_i = 32'h8000_2000;
        #1;
        check_bit("IFU request proceeds during consume stall", 1,
                  M_AXI_ARVALID);
        check32("IFU prefetched AR address", 32'h8000_2000,
                M_AXI_ARADDR);
        @(posedge clk);
        #1;
        check32("IFU prefetch request queued", 32'd1,
                dut.addr_fifo_count);

        @(negedge clk);
        stall_request_i = 1;
        #1;
        check_bit("IFU request backpressure remains independent", 0,
                  M_AXI_ARVALID);

        finish_case("ifu_axi_master");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=ifu_axi_master");
    end
endmodule
