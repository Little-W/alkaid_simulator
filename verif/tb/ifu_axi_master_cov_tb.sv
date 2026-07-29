`include "defines.svh"

// 检查ifu_axi_master快速重定向、AXI读错误和指令队列并行操作。
module ifu_axi_master_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    logic rst_n;
    logic stall_axi_i;
    logic jump_flag_i;
    logic fast_redirect_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i;
    logic [`INST_ADDR_WIDTH-1:0] pc_i;
    wire read_resp_error_o;
    wire [`INST_DATA_WIDTH-1:0] inst_data_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_valid_o;
    wire pc_stall_o;
    wire fast_redirect_fire_o;
    wire M_AXI_ARVALID;
    logic M_AXI_ARREADY;
    logic [31:0] M_AXI_RDATA;
    logic [1:0] M_AXI_RRESP;
    logic M_AXI_RVALID;
    wire M_AXI_RREADY;
    wire [31:0] M_AXI_ARADDR;

    ifu_axi_master dut (
        .clk,
        .rst_n,
        .stall_axi_i,
        .jump_flag_i,
        .fast_redirect_valid_i,
        .fast_redirect_addr_i,
        .pc_i,
        .read_resp_error_o,
        .inst_data_o,
        .inst_addr_o,
        .inst_valid_o,
        .pc_stall_o,
        .fast_redirect_fire_o,
        .meta_addr_push_o(),
        .meta_addr_push_ptr_o(),
        .meta_addr_rd_ptr_o(),
        .meta_inst_push_o(),
        .meta_inst_wr_ptr_o(),
        .meta_inst_rd_ptr_o(),
        .meta_inst_fifo_empty_o(),
        .M_AXI_ARADDR,
        .M_AXI_ARPROT(),
        .M_AXI_ARVALID,
        .M_AXI_ARREADY,
        .M_AXI_RDATA,
        .M_AXI_RRESP,
        .M_AXI_RVALID,
        .M_AXI_RREADY
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        stall_axi_i = 0;
        jump_flag_i = 0;
        fast_redirect_valid_i = 0;
        fast_redirect_addr_i = 32'h8000_0200;
        pc_i = 32'h8000_0000;
        M_AXI_ARREADY = 0;
        M_AXI_RDATA = 32'h0000_0013;
        M_AXI_RRESP = 0;
        M_AXI_RVALID = 0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1;
        fast_redirect_valid_i = 1;
        M_AXI_ARREADY = 1;
        #1;
        check_bit("IFU fast redirect handshake", 1,
                  fast_redirect_fire_o);
        check32("IFU fast redirect address", 32'h8000_0200,
                M_AXI_ARADDR);
        @(posedge clk);
        #1;

        @(negedge clk);
        fast_redirect_valid_i = 0;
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

        finish_case("ifu_axi_master");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=ifu_axi_master");
    end
endmodule
