`timescale 1ns/1ps

// 下列 AXI-Lite 从设备模型只用于本文件的直接总线测试
// 模型独立接受 AW 和 W 握手，并保持响应直至主设备接受
module axi_lite_cov_responder #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32,
    parameter logic [DATA_WIDTH-1:0] DATA_TAG = 32'hc000_0000
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire [ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [2:0]            S_AXI_AWPROT,
    input  wire                  S_AXI_AWVALID,
    output wire                  S_AXI_AWREADY,
    input  wire [DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                  S_AXI_WVALID,
    output wire                  S_AXI_WREADY,
    output logic [1:0]           S_AXI_BRESP,
    output logic                 S_AXI_BVALID,
    input  wire                  S_AXI_BREADY,
    input  wire [ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [2:0]            S_AXI_ARPROT,
    input  wire                  S_AXI_ARVALID,
    output wire                  S_AXI_ARREADY,
    output logic [DATA_WIDTH-1:0] S_AXI_RDATA,
    output logic [1:0]           S_AXI_RRESP,
    output logic                 S_AXI_RVALID,
    input  wire                  S_AXI_RREADY,
    input  wire                  error_read_i,
    input  wire                  error_write_i,
    output logic [31:0]          ar_count_o,
    output logic [31:0]          aw_count_o,
    output logic [31:0]          w_count_o
);
    logic aw_seen_q;
    logic w_seen_q;
    wire aw_fire = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_fire = S_AXI_WVALID && S_AXI_WREADY;
    wire ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;

    assign S_AXI_AWREADY = !S_AXI_BVALID;
    assign S_AXI_WREADY = !S_AXI_BVALID;
    assign S_AXI_ARREADY = !S_AXI_RVALID;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_seen_q <= 1'b0;
            w_seen_q <= 1'b0;
            S_AXI_BVALID <= 1'b0;
            S_AXI_BRESP <= 2'b00;
            S_AXI_RVALID <= 1'b0;
            S_AXI_RRESP <= 2'b00;
            S_AXI_RDATA <= '0;
            ar_count_o <= '0;
            aw_count_o <= '0;
            w_count_o <= '0;
        end else begin
            if (S_AXI_BVALID && S_AXI_BREADY) begin
                S_AXI_BVALID <= 1'b0;
                aw_seen_q <= 1'b0;
                w_seen_q <= 1'b0;
            end
            if (aw_fire) begin
                aw_seen_q <= 1'b1;
                aw_count_o <= aw_count_o + 1'b1;
            end
            if (w_fire) begin
                w_seen_q <= 1'b1;
                w_count_o <= w_count_o + 1'b1;
            end
            if (!S_AXI_BVALID && (aw_seen_q || aw_fire) &&
                (w_seen_q || w_fire)) begin
                S_AXI_BVALID <= 1'b1;
                S_AXI_BRESP <= error_write_i ? 2'b10 : 2'b00;
            end

            if (S_AXI_RVALID && S_AXI_RREADY) begin
                S_AXI_RVALID <= 1'b0;
            end
            if (ar_fire) begin
                S_AXI_RVALID <= 1'b1;
                S_AXI_RRESP <= error_read_i ? 2'b10 : 2'b00;
                S_AXI_RDATA <= DATA_TAG ^ S_AXI_ARADDR;
                ar_count_o <= ar_count_o + 1'b1;
            end
        end
    end
endmodule

// 本测试平台直接检查全部可选 AXI-Lite 输入模块的协议行为
// 互连测试使用片上系统中的相同模块，本顶层额外检查旁路配置和缓存内部行为
module axi_buffer_cache_cov_tb #(
    // The default keeps the established 32-bit directed coverage unchanged.
    // The RV64 case enables a second cache with a 64-bit master-facing bus.
    parameter bit ENABLE_RV64_CACHE = 1'b0
);
    logic clk;
    logic rst_n;
    int pass_count;
    int fail_count;

    always #5 clk = ~clk;

    task automatic check_bit(
        input string label,
        input logic expected,
        input logic actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%0b actual=%0b", label, expected, actual);
        end
    endtask

    task automatic check32(
        input string label,
        input logic [31:0] expected,
        input logic [31:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%08x actual=%08x", label, expected, actual);
        end
    endtask

    task automatic check64(
        input string label,
        input logic [63:0] expected,
        input logic [63:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%016x actual=%016x", label, expected, actual);
        end
    endtask

    // 分别例化一级双缓冲和直接旁路配置。
    logic pp_in_valid;
    wire pp_in_ready;
    logic [7:0] pp_in_data;
    wire pp_out_valid;
    logic pp_out_ready;
    wire [7:0] pp_out_data;
    logic pp0_in_valid;
    wire pp0_in_ready;
    logic [7:0] pp0_in_data;
    wire pp0_out_valid;
    logic pp0_out_ready;
    wire [7:0] pp0_out_data;
    logic pp2_in_valid;
    wire pp2_in_ready;
    logic [7:0] pp2_in_data;
    wire pp2_out_valid;
    logic pp2_out_ready;
    wire [7:0] pp2_out_data;

    axi_channel_fifo #(.DATA_WIDTH(8), .STAGES(1)) u_pp1 (
        .clk, .rst_n,
        .in_valid(pp_in_valid), .in_ready(pp_in_ready), .in_data(pp_in_data),
        .out_valid(pp_out_valid), .out_ready(pp_out_ready), .out_data(pp_out_data)
    );

    axi_channel_fifo #(.DATA_WIDTH(8), .STAGES(0)) u_pp0 (
        .clk, .rst_n,
        .in_valid(pp0_in_valid), .in_ready(pp0_in_ready), .in_data(pp0_in_data),
        .out_valid(pp0_out_valid), .out_ready(pp0_out_ready), .out_data(pp0_out_data)
    );

    axi_channel_fifo #(.DATA_WIDTH(8), .STAGES(2)) u_pp2 (
        .clk, .rst_n,
        .in_valid(pp2_in_valid), .in_ready(pp2_in_ready), .in_data(pp2_in_data),
        .out_valid(pp2_out_valid), .out_ready(pp2_out_ready), .out_data(pp2_out_data)
    );

    task automatic pp1_send(input logic [7:0] data);
        int cycles;
        begin
            @(negedge clk);
            pp_in_data = data;
            pp_in_valid = 1'b1;
            cycles = 0;
            while (!pp_in_ready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "timeout waiting for pp1 input");
            end
            @(posedge clk);
            @(negedge clk);
            pp_in_valid = 1'b0;
        end
    endtask

    task automatic pp1_receive(input logic [7:0] expected);
        int cycles;
        begin
            cycles = 0;
            while (!pp_out_valid) begin
                @(negedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for pp1 output");
            end
            check32("pingpong pipeline data", {24'h0, expected},
                    {24'h0, pp_out_data});
            @(negedge clk);
            pp_out_ready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            pp_out_ready = 1'b0;
        end
    endtask

    // 该实例检查只读输入接口
    logic [31:0] rp_s_araddr;
    logic [2:0] rp_s_arprot;
    logic rp_s_arvalid;
    wire rp_s_arready;
    wire [31:0] rp_s_rdata;
    wire [1:0] rp_s_rresp;
    wire rp_s_rvalid;
    logic rp_s_rready;
    wire [31:0] rp_m_araddr;
    wire [2:0] rp_m_arprot;
    wire rp_m_arvalid;
    wire rp_m_arready;
    wire [31:0] rp_m_rdata;
    wire [1:0] rp_m_rresp;
    wire rp_m_rvalid;
    wire rp_m_rready;
    logic rp_error_read;
    logic rp_error_write;
    wire [31:0] rp_ar_count;
    wire [31:0] rp_aw_count;
    wire [31:0] rp_w_count;

    axi_full_read_pingpong #(.STAGES(1)) u_read_pingpong (
        .clk, .rst_n,
        .S_AXI_ARADDR(rp_s_araddr), .S_AXI_ARPROT(rp_s_arprot),
        .S_AXI_ARVALID(rp_s_arvalid), .S_AXI_ARREADY(rp_s_arready),
        .S_AXI_RDATA(rp_s_rdata), .S_AXI_RRESP(rp_s_rresp),
        .S_AXI_RVALID(rp_s_rvalid), .S_AXI_RREADY(rp_s_rready),
        .M_AXI_ARADDR(rp_m_araddr), .M_AXI_ARPROT(rp_m_arprot),
        .M_AXI_ARVALID(rp_m_arvalid), .M_AXI_ARREADY(rp_m_arready),
        .M_AXI_RDATA(rp_m_rdata), .M_AXI_RRESP(rp_m_rresp),
        .M_AXI_RVALID(rp_m_rvalid), .M_AXI_RREADY(rp_m_rready)
    );

    axi_lite_cov_responder #(.DATA_TAG(32'ha100_0000)) u_rp_target (
        .clk, .rst_n,
        .S_AXI_AWADDR('0), .S_AXI_AWPROT('0), .S_AXI_AWVALID(1'b0),
        .S_AXI_AWREADY(), .S_AXI_WDATA('0), .S_AXI_WSTRB('0),
        .S_AXI_WVALID(1'b0), .S_AXI_WREADY(), .S_AXI_BRESP(),
        .S_AXI_BVALID(), .S_AXI_BREADY(1'b0),
        .S_AXI_ARADDR(rp_m_araddr), .S_AXI_ARPROT(rp_m_arprot),
        .S_AXI_ARVALID(rp_m_arvalid), .S_AXI_ARREADY(rp_m_arready),
        .S_AXI_RDATA(rp_m_rdata), .S_AXI_RRESP(rp_m_rresp),
        .S_AXI_RVALID(rp_m_rvalid), .S_AXI_RREADY(rp_m_rready),
        .error_read_i(rp_error_read), .error_write_i(rp_error_write),
        .ar_count_o(rp_ar_count), .aw_count_o(rp_aw_count),
        .w_count_o(rp_w_count)
    );

    task automatic rp_read(
        input logic [31:0] addr,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            rp_s_araddr = addr;
            rp_s_arvalid = 1'b1;
            cycles = 0;
            while (!rp_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for read-pingpong AR");
            end
            @(posedge clk);
            @(negedge clk);
            rp_s_arvalid = 1'b0;
            cycles = 0;
            while (!rp_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 40) $fatal(1, "timeout waiting for read-pingpong R");
            end
            check32("read-pingpong data", 32'ha100_0000 ^ addr, rp_s_rdata);
            check32("read-pingpong response", {30'h0, expected_resp},
                    {30'h0, rp_s_rresp});
            repeat (2) @(posedge clk);
            @(negedge clk);
            rp_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rp_s_rready = 1'b0;
        end
    endtask

    // 该实例检查包含独立 AW 和 W 通道的完整输入接口
    logic [31:0] p_s_awaddr;
    logic [2:0] p_s_awprot;
    logic p_s_awvalid;
    wire p_s_awready;
    logic [31:0] p_s_wdata;
    logic [3:0] p_s_wstrb;
    logic p_s_wvalid;
    wire p_s_wready;
    wire [1:0] p_s_bresp;
    wire p_s_bvalid;
    logic p_s_bready;
    logic [31:0] p_s_araddr;
    logic [2:0] p_s_arprot;
    logic p_s_arvalid;
    wire p_s_arready;
    wire [31:0] p_s_rdata;
    wire [1:0] p_s_rresp;
    wire p_s_rvalid;
    logic p_s_rready;
    wire [31:0] p_m_awaddr;
    wire [2:0] p_m_awprot;
    wire p_m_awvalid;
    wire p_m_awready;
    wire [31:0] p_m_wdata;
    wire [3:0] p_m_wstrb;
    wire p_m_wvalid;
    wire p_m_wready;
    wire [1:0] p_m_bresp;
    wire p_m_bvalid;
    wire p_m_bready;
    wire [31:0] p_m_araddr;
    wire [2:0] p_m_arprot;
    wire p_m_arvalid;
    wire p_m_arready;
    wire [31:0] p_m_rdata;
    wire [1:0] p_m_rresp;
    wire p_m_rvalid;
    wire p_m_rready;
    logic p_error_read;
    logic p_error_write;
    wire [31:0] p_ar_count;
    wire [31:0] p_aw_count;
    wire [31:0] p_w_count;

    axi_full_pingpong #(.STAGES(1)) u_pingpong (
        .clk, .rst_n,
        .S_AXI_AWADDR(p_s_awaddr), .S_AXI_AWPROT(p_s_awprot),
        .S_AXI_AWVALID(p_s_awvalid), .S_AXI_AWREADY(p_s_awready),
        .S_AXI_WDATA(p_s_wdata), .S_AXI_WSTRB(p_s_wstrb),
        .S_AXI_WVALID(p_s_wvalid), .S_AXI_WREADY(p_s_wready),
        .S_AXI_BRESP(p_s_bresp), .S_AXI_BVALID(p_s_bvalid),
        .S_AXI_BREADY(p_s_bready), .S_AXI_ARADDR(p_s_araddr),
        .S_AXI_ARPROT(p_s_arprot), .S_AXI_ARVALID(p_s_arvalid),
        .S_AXI_ARREADY(p_s_arready), .S_AXI_RDATA(p_s_rdata),
        .S_AXI_RRESP(p_s_rresp), .S_AXI_RVALID(p_s_rvalid),
        .S_AXI_RREADY(p_s_rready), .M_AXI_AWADDR(p_m_awaddr),
        .M_AXI_AWPROT(p_m_awprot), .M_AXI_AWVALID(p_m_awvalid),
        .M_AXI_AWREADY(p_m_awready), .M_AXI_WDATA(p_m_wdata),
        .M_AXI_WSTRB(p_m_wstrb), .M_AXI_WVALID(p_m_wvalid),
        .M_AXI_WREADY(p_m_wready), .M_AXI_BRESP(p_m_bresp),
        .M_AXI_BVALID(p_m_bvalid), .M_AXI_BREADY(p_m_bready),
        .M_AXI_ARADDR(p_m_araddr), .M_AXI_ARPROT(p_m_arprot),
        .M_AXI_ARVALID(p_m_arvalid), .M_AXI_ARREADY(p_m_arready),
        .M_AXI_RDATA(p_m_rdata), .M_AXI_RRESP(p_m_rresp),
        .M_AXI_RVALID(p_m_rvalid), .M_AXI_RREADY(p_m_rready)
    );

    axi_lite_cov_responder #(.DATA_TAG(32'hb100_0000)) u_p_target (
        .clk, .rst_n,
        .S_AXI_AWADDR(p_m_awaddr), .S_AXI_AWPROT(p_m_awprot),
        .S_AXI_AWVALID(p_m_awvalid), .S_AXI_AWREADY(p_m_awready),
        .S_AXI_WDATA(p_m_wdata), .S_AXI_WSTRB(p_m_wstrb),
        .S_AXI_WVALID(p_m_wvalid), .S_AXI_WREADY(p_m_wready),
        .S_AXI_BRESP(p_m_bresp), .S_AXI_BVALID(p_m_bvalid),
        .S_AXI_BREADY(p_m_bready), .S_AXI_ARADDR(p_m_araddr),
        .S_AXI_ARPROT(p_m_arprot), .S_AXI_ARVALID(p_m_arvalid),
        .S_AXI_ARREADY(p_m_arready), .S_AXI_RDATA(p_m_rdata),
        .S_AXI_RRESP(p_m_rresp), .S_AXI_RVALID(p_m_rvalid),
        .S_AXI_RREADY(p_m_rready), .error_read_i(p_error_read),
        .error_write_i(p_error_write), .ar_count_o(p_ar_count),
        .aw_count_o(p_aw_count), .w_count_o(p_w_count)
    );

    task automatic p_write(
        input logic [31:0] addr,
        input logic [31:0] data,
        input logic w_first,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            if (w_first) begin
                @(negedge clk);
                p_s_wdata = data;
                p_s_wstrb = 4'hf;
                p_s_wvalid = 1'b1;
                cycles = 0;
                while (!p_s_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 30) $fatal(1, "timeout waiting for pingpong W");
                end
                @(posedge clk);
                @(negedge clk);
                p_s_wvalid = 1'b0;
            end
            @(negedge clk);
            p_s_awaddr = addr;
            p_s_awvalid = 1'b1;
            cycles = 0;
            while (!p_s_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for pingpong AW");
            end
            @(posedge clk);
            @(negedge clk);
            p_s_awvalid = 1'b0;
            if (!w_first) begin
                p_s_wdata = data;
                p_s_wstrb = 4'hf;
                p_s_wvalid = 1'b1;
                cycles = 0;
                while (!p_s_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 30) $fatal(1, "timeout waiting for pingpong W");
                end
                @(posedge clk);
                @(negedge clk);
                p_s_wvalid = 1'b0;
            end
            cycles = 0;
            while (!p_s_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for pingpong B");
            end
            check32("pingpong write response", {30'h0, expected_resp},
                    {30'h0, p_s_bresp});
            repeat (2) @(posedge clk);
            @(negedge clk);
            p_s_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            p_s_bready = 1'b0;
        end
    endtask

    task automatic p_read(
        input logic [31:0] addr,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            p_s_araddr = addr;
            p_s_arvalid = 1'b1;
            cycles = 0;
            while (!p_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for pingpong AR");
            end
            @(posedge clk);
            @(negedge clk);
            p_s_arvalid = 1'b0;
            cycles = 0;
            while (!p_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for pingpong R");
            end
            check32("pingpong read data", 32'hb100_0000 ^ addr, p_s_rdata);
            check32("pingpong read response", {30'h0, expected_resp},
                    {30'h0, p_s_rresp});
            @(negedge clk);
            p_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            p_s_rready = 1'b0;
        end
    endtask

    // 该实例检查带缓存的 DTCM 输入接口
    logic [15:0] dc_s_awaddr;
    logic [2:0] dc_s_awprot;
    logic dc_s_awvalid;
    wire dc_s_awready;
    logic [31:0] dc_s_wdata;
    logic [3:0] dc_s_wstrb;
    logic dc_s_wvalid;
    wire dc_s_wready;
    wire [1:0] dc_s_bresp;
    wire dc_s_bvalid;
    logic dc_s_bready;
    logic [15:0] dc_s_araddr;
    logic [2:0] dc_s_arprot;
    logic dc_s_arvalid;
    wire dc_s_arready;
    wire [31:0] dc_s_rdata;
    wire [1:0] dc_s_rresp;
    wire dc_s_rvalid;
    logic dc_s_rready;
    wire [15:0] dc_m_awaddr;
    wire [2:0] dc_m_awprot;
    wire dc_m_awvalid;
    wire dc_m_awready;
    wire [31:0] dc_m_wdata;
    wire [3:0] dc_m_wstrb;
    wire dc_m_wvalid;
    wire dc_m_wready;
    wire [1:0] dc_m_bresp;
    wire dc_m_bvalid;
    wire dc_m_bready;
    wire [15:0] dc_m_araddr;
    wire [2:0] dc_m_arprot;
    wire dc_m_arvalid;
    wire dc_m_arready;
    wire [31:0] dc_m_rdata;
    wire [1:0] dc_m_rresp;
    wire dc_m_rvalid;
    wire dc_m_rready;
    logic dc_error_read;
    logic dc_error_write;
    wire [31:0] dc_ar_count;
    wire [31:0] dc_aw_count;
    wire [31:0] dc_w_count;

    axi_lite_cache #(
        .ENABLE_CACHE(1'b1), .READ_ONLY(1'b0), .CACHE_WAYS(2),
        .CACHE_ENTRIES(4),
        .C_AXI_ADDR_WIDTH(16), .CACHE_ADDR_WIDTH(12),
        .CACHE_BASE_ADDR(16'h8000)
    ) u_dcache (
        .clk, .rst_n, .invalidate_i(1'b0),
        .S_AXI_AWADDR(dc_s_awaddr), .S_AXI_AWPROT(dc_s_awprot),
        .S_AXI_AWVALID(dc_s_awvalid), .S_AXI_AWREADY(dc_s_awready),
        .S_AXI_WDATA(dc_s_wdata), .S_AXI_WSTRB(dc_s_wstrb),
        .S_AXI_WVALID(dc_s_wvalid), .S_AXI_WREADY(dc_s_wready),
        .S_AXI_BRESP(dc_s_bresp), .S_AXI_BVALID(dc_s_bvalid),
        .S_AXI_BREADY(dc_s_bready), .S_AXI_ARADDR(dc_s_araddr),
        .S_AXI_ARPROT(dc_s_arprot), .S_AXI_ARVALID(dc_s_arvalid),
        .S_AXI_ARREADY(dc_s_arready), .S_AXI_RDATA(dc_s_rdata),
        .S_AXI_RRESP(dc_s_rresp), .S_AXI_RVALID(dc_s_rvalid),
        .S_AXI_RREADY(dc_s_rready), .M_AXI_AWADDR(dc_m_awaddr),
        .M_AXI_AWPROT(dc_m_awprot), .M_AXI_AWVALID(dc_m_awvalid),
        .M_AXI_AWREADY(dc_m_awready), .M_AXI_WDATA(dc_m_wdata),
        .M_AXI_WSTRB(dc_m_wstrb), .M_AXI_WVALID(dc_m_wvalid),
        .M_AXI_WREADY(dc_m_wready), .M_AXI_BRESP(dc_m_bresp),
        .M_AXI_BVALID(dc_m_bvalid), .M_AXI_BREADY(dc_m_bready),
        .M_AXI_ARADDR(dc_m_araddr), .M_AXI_ARPROT(dc_m_arprot),
        .M_AXI_ARVALID(dc_m_arvalid), .M_AXI_ARREADY(dc_m_arready),
        .M_AXI_RDATA(dc_m_rdata), .M_AXI_RRESP(dc_m_rresp),
        .M_AXI_RVALID(dc_m_rvalid), .M_AXI_RREADY(dc_m_rready)
    );

    axi_lite_cov_responder #(.ADDR_WIDTH(16), .DATA_TAG(32'hc100_0000)) u_dc_target (
        .clk, .rst_n,
        .S_AXI_AWADDR(dc_m_awaddr), .S_AXI_AWPROT(dc_m_awprot),
        .S_AXI_AWVALID(dc_m_awvalid), .S_AXI_AWREADY(dc_m_awready),
        .S_AXI_WDATA(dc_m_wdata), .S_AXI_WSTRB(dc_m_wstrb),
        .S_AXI_WVALID(dc_m_wvalid), .S_AXI_WREADY(dc_m_wready),
        .S_AXI_BRESP(dc_m_bresp), .S_AXI_BVALID(dc_m_bvalid),
        .S_AXI_BREADY(dc_m_bready), .S_AXI_ARADDR(dc_m_araddr),
        .S_AXI_ARPROT(dc_m_arprot), .S_AXI_ARVALID(dc_m_arvalid),
        .S_AXI_ARREADY(dc_m_arready), .S_AXI_RDATA(dc_m_rdata),
        .S_AXI_RRESP(dc_m_rresp), .S_AXI_RVALID(dc_m_rvalid),
        .S_AXI_RREADY(dc_m_rready), .error_read_i(dc_error_read),
        .error_write_i(dc_error_write), .ar_count_o(dc_ar_count),
        .aw_count_o(dc_aw_count), .w_count_o(dc_w_count)
    );

    task automatic dc_read(
        input logic [15:0] addr,
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            dc_s_araddr = addr;
            dc_s_arvalid = 1'b1;
            cycles = 0;
            while (!dc_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for dcache AR");
            end
            @(posedge clk);
            @(negedge clk);
            dc_s_arvalid = 1'b0;
            cycles = 0;
            while (!dc_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for dcache R");
            end
            check32("dcache read data", expected_data, dc_s_rdata);
            check32("dcache read response", {30'h0, expected_resp},
                    {30'h0, dc_s_rresp});
            repeat (2) @(posedge clk);
            @(negedge clk);
            dc_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            dc_s_rready = 1'b0;
        end
    endtask

    task automatic dc_warm_hit_one_cycle(
        input logic [15:0] addr,
        input logic [31:0] expected_data
    );
        begin
            @(negedge clk);
            dc_s_araddr = addr;
            dc_s_arvalid = 1'b1;
            dc_s_rready = 1'b1;
            #1;
            check_bit("dcache warm hit ARREADY", 1'b1, dc_s_arready);
            check_bit("dcache warm hit has no same-cycle RVALID", 1'b0,
                      dc_s_rvalid);
            check_bit("dcache warm hit does not forward AR", 1'b0,
                      dc_m_arvalid);
            @(posedge clk);
            @(negedge clk);
            dc_s_arvalid = 1'b0;
            dc_s_rready = 1'b0;
            #1;
            check_bit("dcache warm response arrives in one cycle", 1'b1,
                      dc_s_rvalid);
            check32("dcache one-cycle warm response data", expected_data,
                    dc_s_rdata);
            dc_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            dc_s_rready = 1'b0;
            #1;
            check_bit("dcache warm response is consumed", 1'b0,
                      dc_s_rvalid);
        end
    endtask

    task automatic dc_write(
        input logic [15:0] addr,
        input logic [31:0] data,
        input logic [3:0] strb,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            dc_s_awaddr = addr;
            dc_s_awvalid = 1'b1;
            cycles = 0;
            while (!dc_s_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for dcache AW");
            end
            @(posedge clk);
            @(negedge clk);
            dc_s_awvalid = 1'b0;
            dc_s_wdata = data;
            dc_s_wstrb = strb;
            dc_s_wvalid = 1'b1;
            cycles = 0;
            while (!dc_s_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for dcache W");
            end
            @(posedge clk);
            @(negedge clk);
            dc_s_wvalid = 1'b0;
            cycles = 0;
            while (!dc_s_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for dcache B");
            end
            check32("dcache write response", {30'h0, expected_resp},
                    {30'h0, dc_s_bresp});
            @(negedge clk);
            dc_s_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            dc_s_bready = 1'b0;
        end
    endtask

    // RV64 DCache coverage: the actual cache boundary is 64 bits wide and
    // high physical addresses must survive both the miss path and a warm hit.
    logic [63:0] rv64_dc_s_awaddr;
    logic [2:0] rv64_dc_s_awprot;
    logic rv64_dc_s_awvalid;
    wire rv64_dc_s_awready;
    logic [63:0] rv64_dc_s_wdata;
    logic [7:0] rv64_dc_s_wstrb;
    logic rv64_dc_s_wvalid;
    wire rv64_dc_s_wready;
    wire [1:0] rv64_dc_s_bresp;
    wire rv64_dc_s_bvalid;
    logic rv64_dc_s_bready;
    logic [63:0] rv64_dc_s_araddr;
    logic [2:0] rv64_dc_s_arprot;
    logic rv64_dc_s_arvalid;
    wire rv64_dc_s_arready;
    wire [63:0] rv64_dc_s_rdata;
    wire [1:0] rv64_dc_s_rresp;
    wire rv64_dc_s_rvalid;
    logic rv64_dc_s_rready;
    wire [63:0] rv64_dc_m_awaddr;
    wire [2:0] rv64_dc_m_awprot;
    wire rv64_dc_m_awvalid;
    wire rv64_dc_m_awready;
    wire [63:0] rv64_dc_m_wdata;
    wire [7:0] rv64_dc_m_wstrb;
    wire rv64_dc_m_wvalid;
    wire rv64_dc_m_wready;
    wire [1:0] rv64_dc_m_bresp;
    wire rv64_dc_m_bvalid;
    wire rv64_dc_m_bready;
    wire [63:0] rv64_dc_m_araddr;
    wire [2:0] rv64_dc_m_arprot;
    wire rv64_dc_m_arvalid;
    wire rv64_dc_m_arready;
    wire [63:0] rv64_dc_m_rdata;
    wire [1:0] rv64_dc_m_rresp;
    wire rv64_dc_m_rvalid;
    wire rv64_dc_m_rready;
    logic rv64_dc_error_read;
    logic rv64_dc_error_write;
    wire [31:0] rv64_dc_ar_count;
    wire [31:0] rv64_dc_aw_count;
    wire [31:0] rv64_dc_w_count;

    axi_lite_cache #(
        .ENABLE_CACHE(1'b1), .READ_ONLY(1'b0), .CACHE_WAYS(2),
        .CACHE_ENTRIES(4), .C_AXI_DATA_WIDTH(64), .C_AXI_ADDR_WIDTH(64),
        .CACHE_ADDR_WIDTH(32), .CACHE_BASE_ADDR(64'h0000_0001_8000_0000)
    ) u_rv64_dcache (
        .clk, .rst_n, .invalidate_i(1'b0),
        .S_AXI_AWADDR(rv64_dc_s_awaddr), .S_AXI_AWPROT(rv64_dc_s_awprot),
        .S_AXI_AWVALID(rv64_dc_s_awvalid), .S_AXI_AWREADY(rv64_dc_s_awready),
        .S_AXI_WDATA(rv64_dc_s_wdata), .S_AXI_WSTRB(rv64_dc_s_wstrb),
        .S_AXI_WVALID(rv64_dc_s_wvalid), .S_AXI_WREADY(rv64_dc_s_wready),
        .S_AXI_BRESP(rv64_dc_s_bresp), .S_AXI_BVALID(rv64_dc_s_bvalid),
        .S_AXI_BREADY(rv64_dc_s_bready),
        .S_AXI_ARADDR(rv64_dc_s_araddr), .S_AXI_ARPROT(rv64_dc_s_arprot),
        .S_AXI_ARVALID(rv64_dc_s_arvalid), .S_AXI_ARREADY(rv64_dc_s_arready),
        .S_AXI_RDATA(rv64_dc_s_rdata), .S_AXI_RRESP(rv64_dc_s_rresp),
        .S_AXI_RVALID(rv64_dc_s_rvalid), .S_AXI_RREADY(rv64_dc_s_rready),
        .M_AXI_AWADDR(rv64_dc_m_awaddr), .M_AXI_AWPROT(rv64_dc_m_awprot),
        .M_AXI_AWVALID(rv64_dc_m_awvalid), .M_AXI_AWREADY(rv64_dc_m_awready),
        .M_AXI_WDATA(rv64_dc_m_wdata), .M_AXI_WSTRB(rv64_dc_m_wstrb),
        .M_AXI_WVALID(rv64_dc_m_wvalid), .M_AXI_WREADY(rv64_dc_m_wready),
        .M_AXI_BRESP(rv64_dc_m_bresp), .M_AXI_BVALID(rv64_dc_m_bvalid),
        .M_AXI_BREADY(rv64_dc_m_bready),
        .M_AXI_ARADDR(rv64_dc_m_araddr), .M_AXI_ARPROT(rv64_dc_m_arprot),
        .M_AXI_ARVALID(rv64_dc_m_arvalid), .M_AXI_ARREADY(rv64_dc_m_arready),
        .M_AXI_RDATA(rv64_dc_m_rdata), .M_AXI_RRESP(rv64_dc_m_rresp),
        .M_AXI_RVALID(rv64_dc_m_rvalid), .M_AXI_RREADY(rv64_dc_m_rready)
    );

    axi_lite_cov_responder #(
        .ADDR_WIDTH(64), .DATA_WIDTH(64),
        .DATA_TAG(64'hc100_0000_0000_0000)
    ) u_rv64_dc_target (
        .clk, .rst_n,
        .S_AXI_AWADDR(rv64_dc_m_awaddr), .S_AXI_AWPROT(rv64_dc_m_awprot),
        .S_AXI_AWVALID(rv64_dc_m_awvalid), .S_AXI_AWREADY(rv64_dc_m_awready),
        .S_AXI_WDATA(rv64_dc_m_wdata), .S_AXI_WSTRB(rv64_dc_m_wstrb),
        .S_AXI_WVALID(rv64_dc_m_wvalid), .S_AXI_WREADY(rv64_dc_m_wready),
        .S_AXI_BRESP(rv64_dc_m_bresp), .S_AXI_BVALID(rv64_dc_m_bvalid),
        .S_AXI_BREADY(rv64_dc_m_bready),
        .S_AXI_ARADDR(rv64_dc_m_araddr), .S_AXI_ARPROT(rv64_dc_m_arprot),
        .S_AXI_ARVALID(rv64_dc_m_arvalid), .S_AXI_ARREADY(rv64_dc_m_arready),
        .S_AXI_RDATA(rv64_dc_m_rdata), .S_AXI_RRESP(rv64_dc_m_rresp),
        .S_AXI_RVALID(rv64_dc_m_rvalid), .S_AXI_RREADY(rv64_dc_m_rready),
        .error_read_i(rv64_dc_error_read),
        .error_write_i(rv64_dc_error_write),
        .ar_count_o(rv64_dc_ar_count), .aw_count_o(rv64_dc_aw_count),
        .w_count_o(rv64_dc_w_count)
    );

    task automatic rv64_dc_read(
        input logic [63:0] addr,
        input logic [63:0] expected_data
    );
        int cycles;
        begin
            @(negedge clk);
            rv64_dc_s_araddr = addr;
            rv64_dc_s_arvalid = 1'b1;
            cycles = 0;
            while (!rv64_dc_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for RV64 DCache AR");
            end
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_arvalid = 1'b0;
            cycles = 0;
            while (!rv64_dc_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for RV64 DCache R");
            end
            check64("RV64 DCache read data", expected_data, rv64_dc_s_rdata);
            check32("RV64 DCache read response", 32'h0000_0000,
                    {30'h0, rv64_dc_s_rresp});
            @(negedge clk);
            rv64_dc_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_rready = 1'b0;
        end
    endtask

    task automatic rv64_dc_warm_hit_one_cycle(
        input logic [63:0] addr,
        input logic [63:0] expected_data
    );
        begin
            @(negedge clk);
            rv64_dc_s_araddr = addr;
            rv64_dc_s_arvalid = 1'b1;
            rv64_dc_s_rready = 1'b1;
            #1;
            check_bit("RV64 DCache warm hit ARREADY", 1'b1,
                      rv64_dc_s_arready);
            check_bit("RV64 DCache warm hit does not forward AR", 1'b0,
                      rv64_dc_m_arvalid);
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_arvalid = 1'b0;
            rv64_dc_s_rready = 1'b0;
            #1;
            check_bit("RV64 DCache warm response arrives in one cycle", 1'b1,
                      rv64_dc_s_rvalid);
            check64("RV64 DCache one-cycle warm response data", expected_data,
                    rv64_dc_s_rdata);
            rv64_dc_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_rready = 1'b0;
        end
    endtask

    task automatic rv64_dc_write(
        input logic [63:0] addr,
        input logic [63:0] data,
        input logic [7:0] strb
    );
        int cycles;
        begin
            @(negedge clk);
            rv64_dc_s_awaddr = addr;
            rv64_dc_s_awvalid = 1'b1;
            cycles = 0;
            while (!rv64_dc_s_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for RV64 DCache AW");
            end
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_awvalid = 1'b0;
            rv64_dc_s_wdata = data;
            rv64_dc_s_wstrb = strb;
            rv64_dc_s_wvalid = 1'b1;
            cycles = 0;
            while (!rv64_dc_s_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for RV64 DCache W");
            end
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_wvalid = 1'b0;
            cycles = 0;
            while (!rv64_dc_s_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for RV64 DCache B");
            end
            check32("RV64 DCache write response", 32'h0000_0000,
                    {30'h0, rv64_dc_s_bresp});
            @(negedge clk);
            rv64_dc_s_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rv64_dc_s_bready = 1'b0;
        end
    endtask

    // 只读入口缓存单独覆盖 READ_ONLY 分支的 AR/R 行为
    logic ic_invalidate;
    logic [15:0] ic_s_awaddr;
    logic [2:0] ic_s_awprot;
    logic ic_s_awvalid;
    wire ic_s_awready;
    logic [31:0] ic_s_wdata;
    logic [3:0] ic_s_wstrb;
    logic ic_s_wvalid;
    wire ic_s_wready;
    wire [1:0] ic_s_bresp;
    wire ic_s_bvalid;
    logic ic_s_bready;
    logic [15:0] ic_s_araddr;
    logic [2:0] ic_s_arprot;
    logic ic_s_arvalid;
    wire ic_s_arready;
    wire [31:0] ic_s_rdata;
    wire [1:0] ic_s_rresp;
    wire ic_s_rvalid;
    logic ic_s_rready;
    wire [15:0] ic_m_awaddr;
    wire [2:0] ic_m_awprot;
    wire ic_m_awvalid;
    wire ic_m_awready;
    wire [31:0] ic_m_wdata;
    wire [3:0] ic_m_wstrb;
    wire ic_m_wvalid;
    wire ic_m_wready;
    wire [1:0] ic_m_bresp;
    wire ic_m_bvalid;
    wire ic_m_bready;
    wire [15:0] ic_m_araddr;
    wire [2:0] ic_m_arprot;
    wire ic_m_arvalid;
    wire ic_m_arready;
    wire [31:0] ic_m_rdata;
    wire [1:0] ic_m_rresp;
    wire ic_m_rvalid;
    wire ic_m_rready;
    wire [31:0] ic_ar_count;
    wire [31:0] ic_aw_count;
    wire [31:0] ic_w_count;

    axi_lite_cache #(
        .ENABLE_CACHE(1'b1), .READ_ONLY(1'b1), .CACHE_ENTRIES(4), .CACHE_WAYS(2),
        .C_AXI_ADDR_WIDTH(16), .CACHE_ADDR_WIDTH(12),
        .CACHE_BASE_ADDR(16'h8000)
    ) u_icache (
        .clk, .rst_n, .invalidate_i(ic_invalidate),
        .S_AXI_AWADDR(ic_s_awaddr), .S_AXI_AWPROT(ic_s_awprot),
        .S_AXI_AWVALID(ic_s_awvalid), .S_AXI_AWREADY(ic_s_awready),
        .S_AXI_WDATA(ic_s_wdata), .S_AXI_WSTRB(ic_s_wstrb),
        .S_AXI_WVALID(ic_s_wvalid), .S_AXI_WREADY(ic_s_wready),
        .S_AXI_BRESP(ic_s_bresp), .S_AXI_BVALID(ic_s_bvalid),
        .S_AXI_BREADY(ic_s_bready), .S_AXI_ARADDR(ic_s_araddr),
        .S_AXI_ARPROT(ic_s_arprot), .S_AXI_ARVALID(ic_s_arvalid),
        .S_AXI_ARREADY(ic_s_arready), .S_AXI_RDATA(ic_s_rdata),
        .S_AXI_RRESP(ic_s_rresp), .S_AXI_RVALID(ic_s_rvalid),
        .S_AXI_RREADY(ic_s_rready), .M_AXI_AWADDR(ic_m_awaddr),
        .M_AXI_AWPROT(ic_m_awprot), .M_AXI_AWVALID(ic_m_awvalid),
        .M_AXI_AWREADY(ic_m_awready), .M_AXI_WDATA(ic_m_wdata),
        .M_AXI_WSTRB(ic_m_wstrb), .M_AXI_WVALID(ic_m_wvalid),
        .M_AXI_WREADY(ic_m_wready), .M_AXI_BRESP(ic_m_bresp),
        .M_AXI_BVALID(ic_m_bvalid), .M_AXI_BREADY(ic_m_bready),
        .M_AXI_ARADDR(ic_m_araddr), .M_AXI_ARPROT(ic_m_arprot),
        .M_AXI_ARVALID(ic_m_arvalid), .M_AXI_ARREADY(ic_m_arready),
        .M_AXI_RDATA(ic_m_rdata), .M_AXI_RRESP(ic_m_rresp),
        .M_AXI_RVALID(ic_m_rvalid), .M_AXI_RREADY(ic_m_rready)
    );

    axi_lite_cov_responder #(.ADDR_WIDTH(16), .DATA_TAG(32'he100_0000)) u_ic_target (
        .clk, .rst_n,
        .S_AXI_AWADDR(ic_m_awaddr), .S_AXI_AWPROT(ic_m_awprot),
        .S_AXI_AWVALID(ic_m_awvalid), .S_AXI_AWREADY(ic_m_awready),
        .S_AXI_WDATA(ic_m_wdata), .S_AXI_WSTRB(ic_m_wstrb),
        .S_AXI_WVALID(ic_m_wvalid), .S_AXI_WREADY(ic_m_wready),
        .S_AXI_BRESP(ic_m_bresp), .S_AXI_BVALID(ic_m_bvalid),
        .S_AXI_BREADY(ic_m_bready), .S_AXI_ARADDR(ic_m_araddr),
        .S_AXI_ARPROT(ic_m_arprot), .S_AXI_ARVALID(ic_m_arvalid),
        .S_AXI_ARREADY(ic_m_arready), .S_AXI_RDATA(ic_m_rdata),
        .S_AXI_RRESP(ic_m_rresp), .S_AXI_RVALID(ic_m_rvalid),
        .S_AXI_RREADY(ic_m_rready), .error_read_i(1'b0),
        .error_write_i(1'b0), .ar_count_o(ic_ar_count),
        .aw_count_o(ic_aw_count), .w_count_o(ic_w_count)
    );

    task automatic ic_read(
        input logic [15:0] addr,
        input logic [31:0] expected_data,
        input logic expect_downstream
    );
        int cycles;
        begin
            @(negedge clk);
            ic_s_araddr = addr;
            ic_s_arvalid = 1'b1;
            cycles = 0;
            while (!ic_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 30) $fatal(1, "timeout waiting for icache AR");
            end
            @(posedge clk);
            @(negedge clk);
            ic_s_arvalid = 1'b0;
            #1;
            if (expect_downstream) begin
                check_bit("icache miss/noncacheable registered AR", 1'b1,
                          ic_m_arvalid);
                check32("icache registered ARADDR", {16'h0, addr},
                        {16'h0, ic_m_araddr});
            end
            cycles = 0;
            while (!ic_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 50) $fatal(1, "timeout waiting for icache R");
            end
            check32("icache read data", expected_data, ic_s_rdata);
            check32("icache read response", 32'h0000_0000,
                    {30'h0, ic_s_rresp});
            @(negedge clk);
            ic_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ic_s_rready = 1'b0;
        end
    endtask

    task automatic ic_warm_hit_registered_response(
        input logic [15:0] addr,
        input logic [31:0] expected_data
    );
        begin
            @(negedge clk);
            ic_s_araddr = addr;
            ic_s_arvalid = 1'b1;
            ic_s_rready = 1'b1;
            #1;
            check_bit("icache warm hit ARREADY", 1'b1, ic_s_arready);
            check_bit("icache registered warm hit has no same-cycle RVALID", 1'b0,
                      ic_s_rvalid);
            check_bit("icache warm hit does not forward AR", 1'b0,
                      ic_m_arvalid);
            @(posedge clk);
            @(negedge clk);
            ic_s_arvalid = 1'b0;
            ic_s_rready = 1'b0;
            #1;
            check_bit("icache registered warm response arrives next cycle", 1'b1,
                      ic_s_rvalid);
            check32("icache registered warm response data", expected_data,
                    ic_s_rdata);
            ic_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ic_s_rready = 1'b0;
            #1;
            check_bit("icache registered warm response is consumed", 1'b0,
                      ic_s_rvalid);
        end
    endtask

    task automatic ic_warm_hit_backpressure(
        input logic [15:0] addr,
        input logic [31:0] expected_data
    );
        begin
            @(negedge clk);
            ic_s_araddr = addr;
            ic_s_arvalid = 1'b1;
            ic_s_rready = 1'b0;
            #1;
            check_bit("icache stalled warm hit ARREADY", 1'b1,
                      ic_s_arready);
            check_bit("icache stalled warm hit has no same-cycle RVALID", 1'b0,
                      ic_s_rvalid);
            check_bit("icache stalled warm hit does not forward AR", 1'b0,
                      ic_m_arvalid);
            @(posedge clk);
            @(negedge clk);
            ic_s_arvalid = 1'b0;
            #1;
            check_bit("icache buffers stalled warm response", 1'b1,
                      ic_s_rvalid);
            check32("icache buffered warm RDATA", expected_data,
                    ic_s_rdata);
            repeat (2) begin
                @(posedge clk);
                @(negedge clk);
                #1;
                check_bit("icache holds backpressured response", 1'b1,
                          ic_s_rvalid);
                check32("icache holds backpressured data", expected_data,
                        ic_s_rdata);
            end
            ic_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ic_s_rready = 1'b0;
            #1;
            check_bit("icache releases buffered warm response", 1'b0,
                      ic_s_rvalid);
        end
    endtask

    task automatic ic_miss_then_invalidate(
        input logic [15:0] addr,
        input logic [31:0] expected_data
    );
        int cycles;
        begin
            @(negedge clk);
            ic_s_araddr = addr;
            ic_s_arvalid = 1'b1;
            ic_s_rready = 1'b0;
            @(posedge clk);
            @(negedge clk);
            ic_s_arvalid = 1'b0;
            #1;
            check_bit("icache stale-fill test registered miss", 1'b1,
                      ic_m_arvalid);
            check32("icache stale-fill registered ARADDR", {16'h0, addr},
                    {16'h0, ic_m_araddr});
            // 快速目录在上游 AR 握手前完成未命中判断
            // 下游 AR 握手时清除缓存，确保本次返回数据不写入缓存行
            ic_invalidate = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ic_invalidate = 1'b0;
            #1;
            check_bit("icache stale-fill target response pending", 1'b1,
                      ic_m_rvalid);
            cycles = 0;
            while (!ic_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) begin
                    $fatal(1, "timeout waiting for invalidated miss response");
                end
            end
            check32("icache invalidated miss still returns data", expected_data,
                    ic_s_rdata);
            @(negedge clk);
            ic_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            ic_s_rready = 1'b0;
        end
    endtask

    // 关闭缓存的实例用于检查旁路模式的协议行为
    logic [15:0] bp_s_awaddr;
    logic [2:0] bp_s_awprot;
    logic bp_s_awvalid;
    wire bp_s_awready;
    logic [31:0] bp_s_wdata;
    logic [3:0] bp_s_wstrb;
    logic bp_s_wvalid;
    wire bp_s_wready;
    wire [1:0] bp_s_bresp;
    wire bp_s_bvalid;
    logic bp_s_bready;
    logic [15:0] bp_s_araddr;
    logic [2:0] bp_s_arprot;
    logic bp_s_arvalid;
    wire bp_s_arready;
    wire [31:0] bp_s_rdata;
    wire [1:0] bp_s_rresp;
    wire bp_s_rvalid;
    logic bp_s_rready;
    wire [15:0] bp_m_awaddr;
    wire [2:0] bp_m_awprot;
    wire bp_m_awvalid;
    wire bp_m_awready;
    wire [31:0] bp_m_wdata;
    wire [3:0] bp_m_wstrb;
    wire bp_m_wvalid;
    wire bp_m_wready;
    wire [1:0] bp_m_bresp;
    wire bp_m_bvalid;
    wire bp_m_bready;
    wire [15:0] bp_m_araddr;
    wire [2:0] bp_m_arprot;
    wire bp_m_arvalid;
    wire bp_m_arready;
    wire [31:0] bp_m_rdata;
    wire [1:0] bp_m_rresp;
    wire bp_m_rvalid;
    wire bp_m_rready;
    logic bp_error_read;
    logic bp_error_write;
    wire [31:0] bp_ar_count;
    wire [31:0] bp_aw_count;
    wire [31:0] bp_w_count;

    axi_lite_cache #(
        .ENABLE_CACHE(1'b0), .READ_ONLY(1'b0), .C_AXI_ADDR_WIDTH(16),
        .CACHE_ADDR_WIDTH(12), .CACHE_BASE_ADDR(16'h8000)
    ) u_dcache_bypass (
        .clk, .rst_n, .invalidate_i(1'b0),
        .S_AXI_AWADDR(bp_s_awaddr), .S_AXI_AWPROT(bp_s_awprot),
        .S_AXI_AWVALID(bp_s_awvalid), .S_AXI_AWREADY(bp_s_awready),
        .S_AXI_WDATA(bp_s_wdata), .S_AXI_WSTRB(bp_s_wstrb),
        .S_AXI_WVALID(bp_s_wvalid), .S_AXI_WREADY(bp_s_wready),
        .S_AXI_BRESP(bp_s_bresp), .S_AXI_BVALID(bp_s_bvalid),
        .S_AXI_BREADY(bp_s_bready), .S_AXI_ARADDR(bp_s_araddr),
        .S_AXI_ARPROT(bp_s_arprot), .S_AXI_ARVALID(bp_s_arvalid),
        .S_AXI_ARREADY(bp_s_arready), .S_AXI_RDATA(bp_s_rdata),
        .S_AXI_RRESP(bp_s_rresp), .S_AXI_RVALID(bp_s_rvalid),
        .S_AXI_RREADY(bp_s_rready), .M_AXI_AWADDR(bp_m_awaddr),
        .M_AXI_AWPROT(bp_m_awprot), .M_AXI_AWVALID(bp_m_awvalid),
        .M_AXI_AWREADY(bp_m_awready), .M_AXI_WDATA(bp_m_wdata),
        .M_AXI_WSTRB(bp_m_wstrb), .M_AXI_WVALID(bp_m_wvalid),
        .M_AXI_WREADY(bp_m_wready), .M_AXI_BRESP(bp_m_bresp),
        .M_AXI_BVALID(bp_m_bvalid), .M_AXI_BREADY(bp_m_bready),
        .M_AXI_ARADDR(bp_m_araddr), .M_AXI_ARPROT(bp_m_arprot),
        .M_AXI_ARVALID(bp_m_arvalid), .M_AXI_ARREADY(bp_m_arready),
        .M_AXI_RDATA(bp_m_rdata), .M_AXI_RRESP(bp_m_rresp),
        .M_AXI_RVALID(bp_m_rvalid), .M_AXI_RREADY(bp_m_rready)
    );

    axi_lite_cov_responder #(.ADDR_WIDTH(16), .DATA_TAG(32'hd100_0000)) u_bp_target (
        .clk, .rst_n,
        .S_AXI_AWADDR(bp_m_awaddr), .S_AXI_AWPROT(bp_m_awprot),
        .S_AXI_AWVALID(bp_m_awvalid), .S_AXI_AWREADY(bp_m_awready),
        .S_AXI_WDATA(bp_m_wdata), .S_AXI_WSTRB(bp_m_wstrb),
        .S_AXI_WVALID(bp_m_wvalid), .S_AXI_WREADY(bp_m_wready),
        .S_AXI_BRESP(bp_m_bresp), .S_AXI_BVALID(bp_m_bvalid),
        .S_AXI_BREADY(bp_m_bready), .S_AXI_ARADDR(bp_m_araddr),
        .S_AXI_ARPROT(bp_m_arprot), .S_AXI_ARVALID(bp_m_arvalid),
        .S_AXI_ARREADY(bp_m_arready), .S_AXI_RDATA(bp_m_rdata),
        .S_AXI_RRESP(bp_m_rresp), .S_AXI_RVALID(bp_m_rvalid),
        .S_AXI_RREADY(bp_m_rready), .error_read_i(bp_error_read),
        .error_write_i(bp_error_write), .ar_count_o(bp_ar_count),
        .aw_count_o(bp_aw_count), .w_count_o(bp_w_count)
    );

    task automatic bp_read(input logic [15:0] addr);
        int cycles;
        begin
            @(negedge clk);
            bp_s_araddr = addr;
            bp_s_arvalid = 1'b1;
            cycles = 0;
            while (!bp_s_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "timeout waiting for bypass AR");
            end
            @(posedge clk);
            @(negedge clk);
            bp_s_arvalid = 1'b0;
            cycles = 0;
            while (!bp_s_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "timeout waiting for bypass R");
            end
            check32("dcache bypass data", 32'hd100_0000 ^ addr, bp_s_rdata);
            @(negedge clk);
            bp_s_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bp_s_rready = 1'b0;
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        pp_in_valid = 1'b0;
        pp_in_data = '0;
        pp_out_ready = 1'b0;
        pp0_in_valid = 1'b0;
        pp0_in_data = '0;
        pp0_out_ready = 1'b0;
        rp_s_araddr = '0;
        rp_s_arprot = '0;
        rp_s_arvalid = 1'b0;
        rp_s_rready = 1'b0;
        rp_error_read = 1'b0;
        rp_error_write = 1'b0;
        p_s_awaddr = '0;
        p_s_awprot = '0;
        p_s_awvalid = 1'b0;
        p_s_wdata = '0;
        p_s_wstrb = '0;
        p_s_wvalid = 1'b0;
        p_s_bready = 1'b0;
        p_s_araddr = '0;
        p_s_arprot = '0;
        p_s_arvalid = 1'b0;
        p_s_rready = 1'b0;
        p_error_read = 1'b0;
        p_error_write = 1'b0;
        dc_s_awaddr = '0;
        dc_s_awprot = '0;
        dc_s_awvalid = 1'b0;
        dc_s_wdata = '0;
        dc_s_wstrb = '0;
        dc_s_wvalid = 1'b0;
        dc_s_bready = 1'b0;
        dc_s_araddr = '0;
        dc_s_arprot = '0;
        dc_s_arvalid = 1'b0;
        dc_s_rready = 1'b0;
        dc_error_read = 1'b0;
        dc_error_write = 1'b0;
        rv64_dc_s_awaddr = '0;
        rv64_dc_s_awprot = '0;
        rv64_dc_s_awvalid = 1'b0;
        rv64_dc_s_wdata = '0;
        rv64_dc_s_wstrb = '0;
        rv64_dc_s_wvalid = 1'b0;
        rv64_dc_s_bready = 1'b0;
        rv64_dc_s_araddr = '0;
        rv64_dc_s_arprot = '0;
        rv64_dc_s_arvalid = 1'b0;
        rv64_dc_s_rready = 1'b0;
        rv64_dc_error_read = 1'b0;
        rv64_dc_error_write = 1'b0;
        ic_invalidate = 1'b0;
        ic_s_awaddr = '0;
        ic_s_awprot = '0;
        ic_s_awvalid = 1'b0;
        ic_s_wdata = '0;
        ic_s_wstrb = '0;
        ic_s_wvalid = 1'b0;
        ic_s_bready = 1'b0;
        ic_s_araddr = '0;
        ic_s_arprot = '0;
        ic_s_arvalid = 1'b0;
        ic_s_rready = 1'b0;
        bp_s_awaddr = '0;
        bp_s_awprot = '0;
        bp_s_awvalid = 1'b0;
        bp_s_wdata = '0;
        bp_s_wstrb = '0;
        bp_s_wvalid = 1'b0;
        bp_s_bready = 1'b0;
        bp_s_araddr = '0;
        bp_s_arprot = '0;
        bp_s_arvalid = 1'b0;
        bp_s_rready = 1'b0;
        bp_error_read = 1'b0;
        bp_error_write = 1'b0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 旁路模式不保存事务，并在同一周期传递握手
        @(negedge clk);
        pp0_in_data = 8'h5a;
        pp0_in_valid = 1'b1;
        pp0_out_ready = 1'b1;
        #1;
        check_bit("pipeline bypass valid", 1'b1, pp0_out_valid);
        check32("pipeline bypass data", 32'h0000005a, {24'h0, pp0_out_data});
        @(posedge clk);
        @(negedge clk);
        pp0_in_valid = 1'b0;
        pp0_out_ready = 1'b0;
        pp2_in_valid = 1'b0;
        pp2_in_data = '0;
        pp2_out_ready = 1'b0;

        // A two-entry FIFO uses a registered head and tail rather than a
        // fall-through path.  With one valid head, downstream READY must not
        // alter upstream READY.  A simultaneous pop/push stores the incoming
        // beat in the tail; it becomes the head only after this clock edge.
        pp1_send(8'h0a);
        check32("two-entry FIFO initial head", 32'h0000000a,
                {24'h0, pp_out_data});
        pp_out_ready = 1'b0;
        #1;
        check_bit("two-entry FIFO local ready while stalled", 1'b1, pp_in_ready);
        pp_out_ready = 1'b1;
        #1;
        check_bit("two-entry FIFO ready isolated from output ready", 1'b1, pp_in_ready);
        pp_in_data = 8'h0b;
        pp_in_valid = 1'b1;
        @(posedge clk);
        @(negedge clk);
        pp_in_valid = 1'b0;
        check_bit("two-entry FIFO replacement valid", 1'b1, pp_out_valid);
        check32("two-entry FIFO replacement head", 32'h0000000b,
                {24'h0, pp_out_data});
        pp_out_ready = 1'b0;
        pp1_receive(8'h0b);

        // STAGES=1 is one clock of delay and provides exactly two registered
        // slots: a visible head and an isolated tail.
        pp1_send(8'h11);
        pp1_send(8'h22);
        repeat (2) @(posedge clk);
        check_bit("pipeline full backpressure", 1'b0, pp_in_ready);
        pp1_receive(8'h11);
        pp1_receive(8'h22);
        pp1_send(8'h33);
        pp1_send(8'h44);
        repeat (2) @(posedge clk);
        check_bit("pipeline full backpressure after refill", 1'b0, pp_in_ready);
        pp1_receive(8'h33);
        pp1_receive(8'h44);

        // STAGES measures delay, not capacity: the two-stage form must keep
        // a new word invisible for one complete additional clock after the
        // first registered double-buffer stage accepts it.
        @(negedge clk);
        pp2_in_data = 8'h5c;
        pp2_in_valid = 1'b1;
        check_bit("two-cycle FIFO input ready", 1'b1, pp2_in_ready);
        @(posedge clk);
        @(negedge clk);
        pp2_in_valid = 1'b0;
        check_bit("two-cycle FIFO no early output", 1'b0, pp2_out_valid);
        @(posedge clk);
        @(negedge clk);
        check_bit("two-cycle FIFO output valid", 1'b1, pp2_out_valid);
        check32("two-cycle FIFO output data", 32'h0000005c, {24'h0, pp2_out_data});
        pp2_out_ready = 1'b1;
        @(posedge clk);
        @(negedge clk);
        pp2_out_ready = 1'b0;

        rp_read(32'h0000_1004, 2'b00);
        rp_error_read = 1'b1;
        rp_read(32'h0000_1010, 2'b10);
        rp_error_read = 1'b0;
        check32("read-pingpong request count", 32'd2, rp_ar_count);

        p_write(32'h0000_2000, 32'h0123_4567, 1'b0, 2'b00);
        p_error_write = 1'b1;
        p_write(32'h0000_2004, 32'h89ab_cdef, 1'b1, 2'b10);
        p_error_write = 1'b0;
        p_read(32'h0000_2010, 2'b00);
        p_error_read = 1'b1;
        p_read(32'h0000_2014, 2'b10);
        p_error_read = 1'b0;
        check32("pingpong AW count", 32'd2, p_aw_count);
        check32("pingpong W count", 32'd2, p_w_count);
        check32("pingpong AR count", 32'd2, p_ar_count);

        dc_read(16'h8004, 32'hc100_8004, 2'b00);
        check32("dcache first miss count", 32'd1, dc_ar_count);
        dc_warm_hit_one_cycle(16'h8004, 32'hc100_8004);
        check32("dcache hit does not issue AR", 32'd1, dc_ar_count);
        dc_write(16'h8004, 32'hdead_beef, 4'b0011, 2'b00);
        dc_read(16'h8004, 32'hc100_beef, 2'b00);
        check32("dcache write-through count", 32'd1, dc_aw_count);
        dc_error_read = 1'b1;
        dc_read(16'h8010, 32'hc100_8010, 2'b10);
        dc_error_read = 1'b0;
        dc_read(16'h8010, 32'hc100_8010, 2'b00);
        check32("dcache error retry issues AR", 32'd3, dc_ar_count);
        dc_read(16'h7004, 32'hc100_7004, 2'b00);
        dc_read(16'h7004, 32'hc100_7004, 2'b00);
        check32("dcache noncacheable requests", 32'd5, dc_ar_count);

        // 三个地址使用相同组索引，两路 DCache 应保留前两行
        // 第三次填充按真 LRU 替换较早访问的一路，所有热命中均为一周期返回
        dc_read(16'h800c, 32'hc100_800c, 2'b00);
        dc_read(16'h8014, 32'hc100_8014, 2'b00);
        dc_warm_hit_one_cycle(16'h800c, 32'hc100_800c);
        dc_warm_hit_one_cycle(16'h8014, 32'hc100_8014);
        check32("dcache two-way retains same-set lines", 32'd7,
                dc_ar_count);
        dc_read(16'h801c, 32'hc100_801c, 2'b00);
        dc_warm_hit_one_cycle(16'h8014, 32'hc100_8014);
        dc_read(16'h800c, 32'hc100_800c, 2'b00);
        check32("dcache true-LRU replacement", 32'd9, dc_ar_count);

        if (ENABLE_RV64_CACHE) begin
            // 0x1_8000_0018 is above 4 GiB.  The returned high dword proves
            // that neither address nor 64-bit cache data is silently narrowed.
            rv64_dc_read(64'h0000_0001_8000_0018,
                         64'hc100_0001_8000_0018);
            check32("RV64 DCache first high-address miss", 32'd1,
                    rv64_dc_ar_count);
            rv64_dc_warm_hit_one_cycle(64'h0000_0001_8000_0018,
                                       64'hc100_0001_8000_0018);
            check32("RV64 DCache warm hit has no downstream read", 32'd1,
                    rv64_dc_ar_count);
            // Update only the upper four byte lanes, then verify that the
            // full 64-bit cached value preserves the untouched low half.
            rv64_dc_write(64'h0000_0001_8000_0018,
                          64'hdead_beef_cafe_1234, 8'hf0);
            check32("RV64 DCache write-through count", 32'd1,
                    rv64_dc_aw_count);
            rv64_dc_warm_hit_one_cycle(64'h0000_0001_8000_0018,
                                       64'hdead_beef_8000_0018);
            check32("RV64 DCache write keeps warm line", 32'd1,
                    rv64_dc_ar_count);
        end

        // 首次可缓存请求未命中并填充 ICache，随后检查热命中严格在下一周期返回
        // R 通道 stall 时，命中响应数据和有效状态维持不变
        ic_read(16'h8004, 32'he100_8004, 1'b1);
        check32("icache first miss count", 32'd1, ic_ar_count);
        ic_warm_hit_registered_response(16'h8004, 32'he100_8004);
        check32("icache registered warm hit does not issue AR", 32'd1,
                ic_ar_count);
        ic_warm_hit_backpressure(16'h8004, 32'he100_8004);
        check32("icache buffered warm hit does not issue AR", 32'd1,
                ic_ar_count);

        // 已完成的失效操作清除现有缓存行
        // 未命中响应等待期间再次失效时，返回数据仍交付，但该数据不能重新填入 ICache
        @(negedge clk);
        ic_invalidate = 1'b1;
        @(posedge clk);
        @(negedge clk);
        ic_invalidate = 1'b0;
        ic_read(16'h8004, 32'he100_8004, 1'b1);
        check32("icache invalidate kills prior hit", 32'd2, ic_ar_count);
        ic_miss_then_invalidate(16'h8010, 32'he100_8010);
        check32("icache invalidated miss was issued", 32'd3, ic_ar_count);
        ic_read(16'h8010, 32'he100_8010, 1'b1);
        check32("icache stale fill is not retained", 32'd4, ic_ar_count);

        // 缓存地址范围之外的请求使用 AXI-Lite 直通方式，且不会产生缓存命中
        ic_read(16'h7004, 32'he100_7004, 1'b1);
        ic_read(16'h7004, 32'he100_7004, 1'b1);
        check32("icache noncacheable requests pass through", 32'd6,
                ic_ar_count);

        // 两个地址落在同一组时，两路 ICache 应同时保留它们，第三次填充才替换较早使用的一路
        repeat (4) @(posedge clk);
        ic_read(16'h8004, 32'he100_8004, 1'b1);
        ic_read(16'h800c, 32'he100_800c, 1'b1);
        ic_warm_hit_registered_response(16'h8004, 32'he100_8004);
        ic_warm_hit_registered_response(16'h800c, 32'he100_800c);
        check32("icache two-way retained both same-set lines", 32'd8,
                ic_ar_count);
        ic_read(16'h8014, 32'he100_8014, 1'b1);
        ic_warm_hit_registered_response(16'h800c, 32'he100_800c);
        ic_read(16'h8004, 32'he100_8004, 1'b1);
        check32("icache two-way replacement chooses least-recent line", 32'd10,
                ic_ar_count);

        bp_read(16'h1234);
        check32("dcache bypass request count", 32'd1, bp_ar_count);

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=axi_buffer_cache pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("COV_CASE_PASS module=axi_buffer_cache pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end

    initial begin
        #20us;
        $fatal(1, "COV_CASE_TIMEOUT module=axi_buffer_cache");
    end
endmodule
