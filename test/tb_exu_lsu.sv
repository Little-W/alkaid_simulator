`timescale 1ns/1ps

`include "defines.svh"

module tb_exu_lsu;
    localparam int DATA_W = 32;
    localparam int ADDR_W = 32;

    reg clk;
    reg rst_n;

    reg req_mem_i;
    reg mem_op_lb_i;
    reg mem_op_lh_i;
    reg mem_op_lw_i;
    reg mem_op_lbu_i;
    reg mem_op_lhu_i;
    reg mem_op_load_i;
    reg mem_op_store_i;
    reg [4:0] rd_addr_i;
    reg [31:0] mem_addr_i;
    reg [31:0] mem_wdata_i;
    reg [3:0] mem_wmask_i;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    reg int_assert_i;

    wire mem_stall_o;
    wire mem_busy_o;

    wire [`REG_DATA_WIDTH-1:0] reg_wdata_o;
    wire reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;

    wire [ADDR_W-1:0] M_AXI_AWADDR;
    wire [2:0] M_AXI_AWPROT;
    wire M_AXI_AWVALID;
    wire M_AXI_AWREADY;

    wire [DATA_W-1:0] M_AXI_WDATA;
    wire [DATA_W/8-1:0] M_AXI_WSTRB;
    wire M_AXI_WVALID;
    wire M_AXI_WREADY;

    wire [1:0] M_AXI_BRESP;
    wire M_AXI_BVALID;
    wire M_AXI_BREADY;

    wire [ADDR_W-1:0] M_AXI_ARADDR;
    wire [2:0] M_AXI_ARPROT;
    wire M_AXI_ARVALID;
    wire M_AXI_ARREADY;

    wire [DATA_W-1:0] M_AXI_RDATA;
    wire [1:0] M_AXI_RRESP;
    wire M_AXI_RVALID;
    wire M_AXI_RREADY;

    integer cycle_cnt;

    always #5 clk = ~clk;

    always @(posedge clk) begin
        cycle_cnt <= cycle_cnt + 1;
        if (rst_n && cycle_cnt > 20000) begin
            $fatal(1, "TB timeout");
        end
    end

    exu_lsu dut (
        .clk(clk),
        .rst_n(rst_n),
        .req_mem_i(req_mem_i),
        .mem_op_lb_i(mem_op_lb_i),
        .mem_op_lh_i(mem_op_lh_i),
        .mem_op_lw_i(mem_op_lw_i),
        .mem_op_lbu_i(mem_op_lbu_i),
        .mem_op_lhu_i(mem_op_lhu_i),
        .mem_op_load_i(mem_op_load_i),
        .mem_op_store_i(mem_op_store_i),
        .rd_addr_i(rd_addr_i),
        .mem_addr_i(mem_addr_i),
        .mem_wdata_i(mem_wdata_i),
        .mem_wmask_i(mem_wmask_i),
        .commit_id_i(commit_id_i),
        .int_assert_i(int_assert_i),
        .mem_stall_o(mem_stall_o),
        .mem_busy_o(mem_busy_o),
        .reg_wdata_o(reg_wdata_o),
        .reg_we_o(reg_we_o),
        .reg_waddr_o(reg_waddr_o),
        .commit_id_o(commit_id_o),
        .M_AXI_AWADDR(M_AXI_AWADDR),
        .M_AXI_AWPROT(M_AXI_AWPROT),
        .M_AXI_AWVALID(M_AXI_AWVALID),
        .M_AXI_AWREADY(M_AXI_AWREADY),
        .M_AXI_WDATA(M_AXI_WDATA),
        .M_AXI_WSTRB(M_AXI_WSTRB),
        .M_AXI_WVALID(M_AXI_WVALID),
        .M_AXI_WREADY(M_AXI_WREADY),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID),
        .M_AXI_BREADY(M_AXI_BREADY),
        .M_AXI_ARADDR(M_AXI_ARADDR),
        .M_AXI_ARPROT(M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

    axi_lite_sram #(
        .C_S_AXI_DATA_WIDTH(DATA_W),
        .C_S_AXI_ADDR_WIDTH(ADDR_W),
        .DEPTH_WORDS(1024)
    ) mem (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(M_AXI_AWADDR),
        .S_AXI_AWPROT(M_AXI_AWPROT),
        .S_AXI_AWVALID(M_AXI_AWVALID),
        .S_AXI_AWREADY(M_AXI_AWREADY),
        .S_AXI_WDATA(M_AXI_WDATA),
        .S_AXI_WSTRB(M_AXI_WSTRB),
        .S_AXI_WVALID(M_AXI_WVALID),
        .S_AXI_WREADY(M_AXI_WREADY),
        .S_AXI_BRESP(M_AXI_BRESP),
        .S_AXI_BVALID(M_AXI_BVALID),
        .S_AXI_BREADY(M_AXI_BREADY),
        .S_AXI_ARADDR(M_AXI_ARADDR),
        .S_AXI_ARPROT(M_AXI_ARPROT),
        .S_AXI_ARVALID(M_AXI_ARVALID),
        .S_AXI_ARREADY(M_AXI_ARREADY),
        .S_AXI_RDATA(M_AXI_RDATA),
        .S_AXI_RRESP(M_AXI_RRESP),
        .S_AXI_RVALID(M_AXI_RVALID),
        .S_AXI_RREADY(M_AXI_RREADY)
    );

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

    task automatic issue_store;
        input [31:0] addr;
        input [31:0] data;
        input [3:0] wmask;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        integer timeout;
        begin
            timeout = 0;
            while ((mem_stall_o === 1'b1) && timeout < 200) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (timeout >= 200) begin
                $fatal(1, "issue_store stalled too long");
            end

            @(negedge clk);
            clear_req();
            req_mem_i = 1'b1;
            mem_op_store_i = 1'b1;
            mem_addr_i = addr;
            mem_wdata_i = data;
            mem_wmask_i = wmask;
            commit_id_i = cid;

            @(posedge clk);
            @(negedge clk);
            clear_req();
        end
    endtask

    task automatic issue_load;
        input [31:0] addr;
        input [4:0] rd;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        input lb;
        input lh;
        input lw;
        input lbu;
        input lhu;
        integer timeout;
        begin
            timeout = 0;
            while ((mem_stall_o === 1'b1) && timeout < 200) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (timeout >= 200) begin
                $fatal(1, "issue_load stalled too long");
            end

            @(negedge clk);
            clear_req();
            req_mem_i = 1'b1;
            mem_op_load_i = 1'b1;
            mem_op_lb_i = lb;
            mem_op_lh_i = lh;
            mem_op_lw_i = lw;
            mem_op_lbu_i = lbu;
            mem_op_lhu_i = lhu;
            rd_addr_i = rd;
            mem_addr_i = addr;
            commit_id_i = cid;

            @(posedge clk);
            @(negedge clk);
            clear_req();
        end
    endtask

    task automatic expect_read;
        input [31:0] exp_data;
        input [4:0] exp_rd;
        input [`COMMIT_ID_WIDTH-1:0] exp_cid;
        input [255:0] tag;
        integer timeout;
        begin
            timeout = 0;
            while ((reg_we_o !== 1'b1) && timeout < 400) begin
                @(posedge clk);
                timeout = timeout + 1;
            end

            if (reg_we_o !== 1'b1) begin
                $fatal(1, "expect_read timeout: %0s", tag);
            end

            if (reg_wdata_o !== exp_data) begin
                $fatal(1, "read data mismatch (%0s): got=%h exp=%h", tag, reg_wdata_o, exp_data);
            end

            if (reg_waddr_o !== exp_rd) begin
                $fatal(1, "read rd mismatch (%0s): got=%0d exp=%0d", tag, reg_waddr_o, exp_rd);
            end

            if (commit_id_o !== exp_cid) begin
                $fatal(1, "read commit mismatch (%0s): got=%0d exp=%0d", tag, commit_id_o, exp_cid);
            end

            @(posedge clk);
        end
    endtask

    initial begin
        $dumpfile("wave_exu_lsu.vcd");
        $dumpvars(0, tb_exu_lsu);

        clk = 1'b0;
        rst_n = 1'b0;
        cycle_cnt = 0;
        int_assert_i = 1'b0;
        clear_req();

        repeat (6) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // Basic SW/LW
        issue_store(32'h0000_0010, 32'h1122_3344, 4'hF, 3'd0);
        issue_load(32'h0000_0010, 5'd5, 3'd1, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'h1122_3344, 5'd5, 3'd1, "lw basic");

        // Partial write and verify
        issue_store(32'h0000_0010, 32'hAABB_CCDD, 4'b0011, 3'd2);
        issue_load(32'h0000_0010, 5'd6, 3'd3, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'h1122_CCDD, 5'd6, 3'd3, "lw after partial write");

        // Byte/Halfword load checks
        issue_load(32'h0000_0010, 5'd7, 3'd4, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0);
        expect_read(32'hFFFF_FFDD, 5'd7, 3'd4, "lb +0");

        issue_load(32'h0000_0010, 5'd8, 3'd5, 1'b0, 1'b0, 1'b0, 1'b1, 1'b0);
        expect_read(32'h0000_00DD, 5'd8, 3'd5, "lbu +0");

        issue_load(32'h0000_0010, 5'd9, 3'd6, 1'b0, 1'b1, 1'b0, 1'b0, 1'b0);
        expect_read(32'hFFFF_CCDD, 5'd9, 3'd6, "lh +0");

        issue_load(32'h0000_0010, 5'd10, 3'd7, 1'b0, 1'b0, 1'b0, 1'b0, 1'b1);
        expect_read(32'h0000_CCDD, 5'd10, 3'd7, "lhu +0");

        issue_load(32'h0000_0012, 5'd11, 3'd0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b0);
        expect_read(32'h0000_0022, 5'd11, 3'd0, "lb +2");

        issue_load(32'h0000_0012, 5'd12, 3'd1, 1'b0, 1'b0, 1'b0, 1'b0, 1'b1);
        expect_read(32'h0000_1122, 5'd12, 3'd1, "lhu +2");

        // Multi-address read/write check driven directly by exu_lsu
        issue_store(32'h0000_0020, 32'h0102_0304, 4'hF, 3'd2);
        issue_store(32'h0000_0024, 32'hA0B0_C0D0, 4'hF, 3'd3);
        issue_store(32'h0000_0028, 32'h7FFF_FFFF, 4'hF, 3'd4);
        issue_store(32'h0000_002C, 32'h8000_0001, 4'hF, 3'd5);

        issue_load(32'h0000_0020, 5'd13, 3'd2, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'h0102_0304, 5'd13, 3'd2, "multi addr lw #0");

        issue_load(32'h0000_0024, 5'd14, 3'd3, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'hA0B0_C0D0, 5'd14, 3'd3, "multi addr lw #1");

        issue_load(32'h0000_0028, 5'd15, 3'd4, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'h7FFF_FFFF, 5'd15, 3'd4, "multi addr lw #2");

        issue_load(32'h0000_002C, 5'd16, 3'd5, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
        expect_read(32'h8000_0001, 5'd16, 3'd5, "multi addr lw #3");

        $display("[TB] exu_lsu direct read/write test passed.");
        repeat (4) @(posedge clk);
        $finish;
    end

endmodule
