`timescale 1ns/1ps

// 本测试平台直接检查伪双端口 RAM 包装模块的 AXI-Lite 协议和存储行为。
// 两个实例检查 pdram_axi_controller 的两种读取响应实现，并同时执行 RAM 数据检查。
module pdram_axi_cov_tb;
    localparam int ADDR_WIDTH = 8;
    localparam int DATA_WIDTH = 32;
    localparam int RAM_WORDS = 1 << (ADDR_WIDTH - 2);

    localparam int WRITE_SAME_CYCLE = 0;
    localparam int WRITE_ADDRESS_FIRST = 1;
    localparam int WRITE_DATA_FIRST = 2;

    logic clk;
    logic rst_n;

    logic [ADDR_WIDTH-1:0] d_awaddr;
    logic [2:0] d_awprot;
    logic d_awvalid;
    wire d_awready;
    logic [DATA_WIDTH-1:0] d_wdata;
    logic [DATA_WIDTH/8-1:0] d_wstrb;
    logic d_wvalid;
    wire d_wready;
    wire [1:0] d_bresp;
    wire d_bvalid;
    logic d_bready;
    logic [ADDR_WIDTH-1:0] d_araddr;
    logic [2:0] d_arprot;
    logic d_arvalid;
    wire d_arready;
    wire [DATA_WIDTH-1:0] d_rdata;
    wire [1:0] d_rresp;
    wire d_rvalid;
    logic d_rready;
    wire [DATA_WIDTH-1:0] d_rdata_raw;
    wire [DATA_WIDTH-1:0] d_rdata_fifo_head;
    wire d_rdata_fifo_nonempty;

    logic [ADDR_WIDTH-1:0] q_awaddr;
    logic [2:0] q_awprot;
    logic q_awvalid;
    wire q_awready;
    logic [DATA_WIDTH-1:0] q_wdata;
    logic [DATA_WIDTH/8-1:0] q_wstrb;
    logic q_wvalid;
    wire q_wready;
    wire [1:0] q_bresp;
    wire q_bvalid;
    logic q_bready;
    logic [ADDR_WIDTH-1:0] q_araddr;
    logic [2:0] q_arprot;
    logic q_arvalid;
    wire q_arready;
    wire [DATA_WIDTH-1:0] q_rdata;
    wire [1:0] q_rresp;
    wire q_rvalid;
    logic q_rready;
    wire [DATA_WIDTH-1:0] q_rdata_raw;
    wire [DATA_WIDTH-1:0] q_rdata_fifo_head;
    wire q_rdata_fifo_nonempty;

    logic init_probe_we;
    logic [DATA_WIDTH/8-1:0] init_probe_we_mask;
    logic [3:0] init_probe_waddr;
    logic [DATA_WIDTH-1:0] init_probe_wdata;
    logic [3:0] init_probe_raddr;
    wire [DATA_WIDTH-1:0] init_probe_rdata;

    logic [DATA_WIDTH-1:0] expected_mem [0:RAM_WORDS-1];
    logic [DATA_WIDTH-1:0] registered_expected;

    `include "verif/include/coverage_check_tasks.svh"

    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .INIT_MEM(0),
        .C_S_AXI_ADDR_WIDTH(ADDR_WIDTH),
        .REGISTER_RDATA(1'b0)
    ) dut_direct (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(d_awaddr),
        .S_AXI_AWPROT(d_awprot),
        .S_AXI_AWVALID(d_awvalid),
        .S_AXI_AWREADY(d_awready),
        .S_AXI_WDATA(d_wdata),
        .S_AXI_WSTRB(d_wstrb),
        .S_AXI_WVALID(d_wvalid),
        .S_AXI_WREADY(d_wready),
        .S_AXI_BRESP(d_bresp),
        .S_AXI_BVALID(d_bvalid),
        .S_AXI_BREADY(d_bready),
        .S_AXI_ARADDR(d_araddr),
        .S_AXI_ARPROT(d_arprot),
        .S_AXI_ARVALID(d_arvalid),
        .S_AXI_ARREADY(d_arready),
        .S_AXI_RDATA(d_rdata),
        .S_AXI_RRESP(d_rresp),
        .S_AXI_RVALID(d_rvalid),
        .S_AXI_RREADY(d_rready),
        .S_AXI_RDATA_RAW(d_rdata_raw),
        .S_AXI_RDATA_FIFO_HEAD(d_rdata_fifo_head),
        .S_AXI_RDATA_FIFO_NONEMPTY(d_rdata_fifo_nonempty)
    );

    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .INIT_MEM(0),
        .C_S_AXI_ADDR_WIDTH(ADDR_WIDTH),
        .REGISTER_RDATA(1'b1)
    ) dut_registered (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(q_awaddr),
        .S_AXI_AWPROT(q_awprot),
        .S_AXI_AWVALID(q_awvalid),
        .S_AXI_AWREADY(q_awready),
        .S_AXI_WDATA(q_wdata),
        .S_AXI_WSTRB(q_wstrb),
        .S_AXI_WVALID(q_wvalid),
        .S_AXI_WREADY(q_wready),
        .S_AXI_BRESP(q_bresp),
        .S_AXI_BVALID(q_bvalid),
        .S_AXI_BREADY(q_bready),
        .S_AXI_ARADDR(q_araddr),
        .S_AXI_ARPROT(q_arprot),
        .S_AXI_ARVALID(q_arvalid),
        .S_AXI_ARREADY(q_arready),
        .S_AXI_RDATA(q_rdata),
        .S_AXI_RRESP(q_rresp),
        .S_AXI_RVALID(q_rvalid),
        .S_AXI_RREADY(q_rready),
        .S_AXI_RDATA_RAW(q_rdata_raw),
        .S_AXI_RDATA_FIFO_HEAD(q_rdata_fifo_head),
        .S_AXI_RDATA_FIFO_NONEMPTY(q_rdata_fifo_nonempty)
    );

    // INIT_MEM 有效时源码无条件执行 $readmemh。
    // 使用空字符设备检查该例化配置，避免测试依赖启动目录中的文件。
    gnrl_ram_pseudo_dual #(
        .ADDR_WIDTH(4),
        .DATA_WIDTH(DATA_WIDTH),
        .INIT_MEM(1),
        .INIT_FILE("/dev/null")
    ) init_probe (
        .clk(clk),
        .rst_n(rst_n),
        .we_i(init_probe_we),
        .we_mask_i(init_probe_we_mask),
        .waddr_i(init_probe_waddr),
        .data_i(init_probe_wdata),
        .raddr_i(init_probe_raddr),
        .data_o(init_probe_rdata)
    );

    covergroup pdram_axi_functional_cg with function sample(
        input bit is_write,
        input int write_order,
        input bit partial_write,
        input bit buffered_b_response,
        input bit buffered_read_response,
        input bit registered_read_response,
        input bit fifo_sideband
    );
        option.per_instance = 1;

        cp_operation: coverpoint is_write {
            bins write = {1'b1};
            bins read = {1'b0};
        }
        cp_write_order: coverpoint write_order iff (is_write) {
            bins same_cycle = {WRITE_SAME_CYCLE};
            bins address_first = {WRITE_ADDRESS_FIRST};
            bins data_first = {WRITE_DATA_FIRST};
        }
        cp_write_strobe: coverpoint partial_write iff (is_write) {
            bins full_word = {1'b0};
            bins byte_masked = {1'b1};
        }
        cp_b_response: coverpoint buffered_b_response iff (is_write) {
            bins immediate = {1'b0};
            bins buffered = {1'b1};
        }
        cp_read_response: coverpoint {
            registered_read_response, buffered_read_response
        } iff (!is_write) {
            bins direct = {2'b00};
            bins fifo = {2'b01};
            bins registered = {2'b10};
        }
        cp_read_sideband: coverpoint fifo_sideband iff (!is_write) {
            bins raw = {1'b0};
            bins fifo_head = {1'b1};
        }
    endgroup

    pdram_axi_functional_cg pdram_fc;

    always #5 clk = ~clk;

    function automatic logic [DATA_WIDTH-1:0] merge_bytes(
        input logic [DATA_WIDTH-1:0] old_data,
        input logic [DATA_WIDTH-1:0] new_data,
        input logic [DATA_WIDTH/8-1:0] byte_enable
    );
        logic [DATA_WIDTH-1:0] merged;
        int byte_index;
        begin
            merged = old_data;
            for (byte_index = 0; byte_index < DATA_WIDTH / 8;
                 byte_index++) begin
                if (byte_enable[byte_index]) begin
                    merged[byte_index * 8 +: 8] =
                        new_data[byte_index * 8 +: 8];
                end
            end
            return merged;
        end
    endfunction

    task automatic model_write(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable
    );
        begin
            expected_mem[address[ADDR_WIDTH-1:2]] = merge_bytes(
                expected_mem[address[ADDR_WIDTH-1:2]], data, byte_enable);
        end
    endtask

    task automatic d_send_aw(input logic [ADDR_WIDTH-1:0] address);
        int cycles;
        begin
            @(negedge clk);
            d_awaddr = address;
            d_awvalid = 1'b1;
            cycles = 0;
            while (1) begin
                @(posedge clk);
                if (d_awready === 1'b1) break;
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for direct AWREADY");
            end
            @(negedge clk);
            d_awvalid = 1'b0;
        end
    endtask

    task automatic d_send_w(
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable,
        input bit expect_immediate_b,
        input string label
    );
        begin
            @(negedge clk);
            d_wdata = data;
            d_wstrb = byte_enable;
            d_wvalid = 1'b1;
            @(posedge clk);
            check_bit({label, " WREADY"}, 1'b1, d_wready);
            #1;
            if (expect_immediate_b) begin
                check_bit({label, " immediate BVALID"}, 1'b1, d_bvalid);
                check32({label, " immediate BRESP"}, 32'd0,
                        {30'd0, d_bresp});
            end
            @(negedge clk);
            d_wvalid = 1'b0;
        end
    endtask

    task automatic d_send_aw_w(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable,
        input bit expect_immediate_b,
        input string label
    );
        begin
            @(negedge clk);
            d_awaddr = address;
            d_awvalid = 1'b1;
            d_wdata = data;
            d_wstrb = byte_enable;
            d_wvalid = 1'b1;
            @(posedge clk);
            check_bit({label, " AWREADY"}, 1'b1, d_awready);
            check_bit({label, " WREADY"}, 1'b1, d_wready);
            #1;
            if (expect_immediate_b) begin
                check_bit({label, " BVALID"}, 1'b1, d_bvalid);
                check32({label, " BRESP"}, 32'd0, {30'd0, d_bresp});
            end
            @(negedge clk);
            d_awvalid = 1'b0;
            d_wvalid = 1'b0;
        end
    endtask

    task automatic d_send_aw_w_b_fifo_overlap(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable
    );
        begin
            @(negedge clk);
            d_bready = 1'b1;
            d_awaddr = address;
            d_awvalid = 1'b1;
            d_wdata = data;
            d_wstrb = byte_enable;
            d_wvalid = 1'b1;
            #1;
            check_bit("B FIFO push pop operation selected", 1'b1,
                      dut_direct.axi_controller_inst.bfifo_op == 2'b11);
            @(posedge clk);
            check_bit("B FIFO overlap AWREADY", 1'b1, d_awready);
            check_bit("B FIFO overlap WREADY", 1'b1, d_wready);
            @(negedge clk);
            d_awvalid = 1'b0;
            d_wvalid = 1'b0;
            d_bready = 1'b0;
        end
    endtask

    task automatic d_take_b(input string label);
        int cycles;
        begin
            cycles = 0;
            while (d_bvalid !== 1'b1) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for %s BVALID", label);
            end
            @(negedge clk);
            check32({label, " BRESP"}, 32'd0, {30'd0, d_bresp});
            d_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            d_bready = 1'b0;
        end
    endtask

    task automatic d_issue_ar(input logic [ADDR_WIDTH-1:0] address);
        int cycles;
        begin
            @(negedge clk);
            d_araddr = address;
            d_arvalid = 1'b1;
            cycles = 0;
            while (1) begin
                @(posedge clk);
                if (d_arready === 1'b1) break;
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for direct ARREADY");
            end
            @(negedge clk);
            d_arvalid = 1'b0;
        end
    endtask

    task automatic d_take_r(
        input logic [DATA_WIDTH-1:0] expected,
        input bit expect_fifo,
        input string label
    );
        int cycles;
        begin
            cycles = 0;
            while (d_rvalid !== 1'b1) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for %s RVALID", label);
            end
            #1;
            check32({label, " RDATA"}, expected, d_rdata);
            check32({label, " RRESP"}, 32'd0, {30'd0, d_rresp});
            if (expect_fifo) begin
                check_bit({label, " FIFO sideband valid"}, 1'b1,
                          d_rdata_fifo_nonempty);
                check32({label, " FIFO sideband data"}, expected,
                        d_rdata_fifo_head);
            end else begin
                check_bit({label, " raw sideband"}, 1'b0,
                          d_rdata_fifo_nonempty);
                check32({label, " raw sideband data"}, expected,
                        d_rdata_raw);
            end
            d_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            d_rready = 1'b0;
        end
    endtask

    task automatic q_send_aw(input logic [ADDR_WIDTH-1:0] address);
        int cycles;
        begin
            @(negedge clk);
            q_awaddr = address;
            q_awvalid = 1'b1;
            cycles = 0;
            while (1) begin
                @(posedge clk);
                if (q_awready === 1'b1) break;
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for registered AWREADY");
            end
            @(negedge clk);
            q_awvalid = 1'b0;
        end
    endtask

    task automatic q_send_w(
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable,
        input string label
    );
        begin
            @(negedge clk);
            q_wdata = data;
            q_wstrb = byte_enable;
            q_wvalid = 1'b1;
            @(posedge clk);
            check_bit({label, " WREADY"}, 1'b1, q_wready);
            @(negedge clk);
            q_wvalid = 1'b0;
        end
    endtask

    task automatic q_send_aw_w(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [DATA_WIDTH-1:0] data,
        input logic [DATA_WIDTH/8-1:0] byte_enable,
        input string label
    );
        begin
            @(negedge clk);
            q_awaddr = address;
            q_awvalid = 1'b1;
            q_wdata = data;
            q_wstrb = byte_enable;
            q_wvalid = 1'b1;
            @(posedge clk);
            check_bit({label, " AWREADY"}, 1'b1, q_awready);
            check_bit({label, " WREADY"}, 1'b1, q_wready);
            @(negedge clk);
            q_awvalid = 1'b0;
            q_wvalid = 1'b0;
        end
    endtask

    task automatic q_send_aw_w_b_fifo_overlap(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [DATA_WIDTH-1:0] data
    );
        begin
            @(negedge clk);
            q_bready = 1'b1;
            q_awaddr = address;
            q_awvalid = 1'b1;
            q_wdata = data;
            q_wstrb = 4'hf;
            q_wvalid = 1'b1;
            #1;
            check_bit("registered B FIFO push pop selected", 1'b1,
                      dut_registered.axi_controller_inst.bfifo_op == 2'b11);
            @(posedge clk);
            check_bit("registered B FIFO overlap AWREADY", 1'b1, q_awready);
            @(negedge clk);
            q_awvalid = 1'b0;
            q_wvalid = 1'b0;
            q_bready = 1'b0;
        end
    endtask

    task automatic q_take_b(input string label);
        int cycles;
        begin
            cycles = 0;
            while (q_bvalid !== 1'b1) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for %s BVALID", label);
            end
            #1;
            check32({label, " BRESP"}, 32'd0, {30'd0, q_bresp});
            q_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            q_bready = 1'b0;
        end
    endtask

    task automatic q_take_r(
        input logic [DATA_WIDTH-1:0] expected,
        input bit expect_fifo,
        input string label
    );
        int cycles;
        begin
            cycles = 0;
            while (q_rvalid !== 1'b1) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for %s RVALID", label);
            end
            #1;
            check32({label, " RDATA"}, expected, q_rdata);
            check32({label, " RRESP"}, 32'd0, {30'd0, q_rresp});
            if (expect_fifo) begin
                check_bit({label, " FIFO sideband valid"}, 1'b1,
                          q_rdata_fifo_nonempty);
                check32({label, " FIFO sideband data"}, expected,
                        q_rdata_fifo_head);
            end else begin
                check_bit({label, " raw sideband select"}, 1'b0,
                          q_rdata_fifo_nonempty);
                check32({label, " raw sideband data"}, expected, q_rdata_raw);
            end
            q_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            q_rready = 1'b0;
        end
    endtask

    task automatic q_write_read;
        begin
            @(negedge clk);
            q_awaddr = 8'h48;
            q_awvalid = 1'b1;
            q_wdata = 32'hcaf0_0048;
            q_wstrb = 4'hf;
            q_wvalid = 1'b1;
            @(posedge clk);
            check_bit("registered write AWREADY", 1'b1, q_awready);
            check_bit("registered write WREADY", 1'b1, q_wready);
            @(negedge clk);
            q_awvalid = 1'b0;
            q_wvalid = 1'b0;
            check_bit("registered write buffers response", 1'b1, q_bvalid);
            check32("registered write BRESP", 32'd0, {30'd0, q_bresp});
            q_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            q_bready = 1'b0;

            @(negedge clk);
            q_araddr = 8'h48;
            q_arvalid = 1'b1;
            @(posedge clk);
            #1;
            check_bit("registered response latency first cycle", 1'b0,
                      q_rvalid);
            @(negedge clk);
            q_arvalid = 1'b0;
            @(posedge clk);
            #1;
            check_bit("registered response valid", 1'b1, q_rvalid);
            check32("registered response data", registered_expected, q_rdata);
            check32("registered response raw sideband", registered_expected,
                    q_rdata_raw);
            check_bit("registered response raw sideband select", 1'b0,
                      q_rdata_fifo_nonempty);
            check32("registered response RRESP", 32'd0, {30'd0, q_rresp});
            pdram_fc.sample(1'b0, WRITE_SAME_CYCLE, 1'b0, 1'b0, 1'b0,
                            1'b1, 1'b0);
            @(negedge clk);
            q_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            q_rready = 1'b0;
        end
    endtask

    task automatic q_protocol_stress;
        begin
            // 在寄存响应配置中检查独立地址与数据通道，以及写数据先到时的等待行为。
            q_send_aw(8'h4c);
            q_send_w(32'h4c4c_4c4c, 4'hf, "registered address-first write");
            q_take_b("registered address-first write");

            @(negedge clk);
            q_awaddr = 8'h50;
            q_awvalid = 1'b0;
            q_wdata = 32'h5050_5050;
            q_wstrb = 4'hf;
            q_wvalid = 1'b1;
            @(posedge clk);
            #1;
            check_bit("registered data-first waits for address", 1'b0,
                      q_wready);
            check_bit("registered data-first has no early response", 1'b0,
                      q_bvalid);
            check_bit("registered data-first does not update RAM", 1'b0,
                      dut_registered.axi_controller_inst.ram_we);
            @(negedge clk);
            q_awvalid = 1'b1;
            q_bready = 1'b1;
            @(posedge clk);
            check_bit("registered data-first AWREADY", 1'b1, q_awready);
            check_bit("registered data-first WREADY", 1'b1, q_wready);
            #1;
            check_bit("registered data-first BVALID", 1'b1, q_bvalid);
            @(negedge clk);
            q_awvalid = 1'b0;
            q_wvalid = 1'b0;
            q_bready = 1'b0;
            pdram_fc.sample(1'b1, WRITE_DATA_FIRST, 1'b0, 1'b0, 1'b0,
                            1'b0, 1'b0);

            @(negedge clk);
            q_araddr = 8'h50;
            q_arvalid = 1'b1;
            @(posedge clk);
            check_bit("registered data-first readback ARREADY", 1'b1,
                      q_arready);
            @(negedge clk);
            q_arvalid = 1'b0;
            q_take_r(32'h5050_5050, 1'b1,
                     "registered data-first write readback");

            q_send_aw_w(8'h54, 32'h5454_5454, 4'hf,
                        "registered B FIFO overlap seed");
            check_bit("registered B FIFO overlap seed valid", 1'b1, q_bvalid);
            q_send_aw_w_b_fifo_overlap(8'h58, 32'h5858_5858);
            q_take_b("registered B FIFO overlap replacement");

            // 连续提交两个 AR 请求。
            // REGISTER_RDATA 有效时，响应比直接配置晚一周期进入 FIFO，因此弹出前保留一个空闲时钟沿。
            @(negedge clk);
            q_araddr = 8'h48;
            q_arvalid = 1'b1;
            @(posedge clk);
            check_bit("registered back-to-back read zero ARREADY", 1'b1,
                      q_arready);
            @(negedge clk);
            q_araddr = 8'h4c;
            q_arvalid = 1'b1;
            @(posedge clk);
            check_bit("registered back-to-back read one ARREADY", 1'b1,
                      q_arready);
            @(negedge clk);
            q_arvalid = 1'b0;
            @(posedge clk);
            @(negedge clk);
            check_bit("registered read FIFO becomes nonempty", 1'b1,
                      q_rdata_fifo_nonempty);
            check32("registered read FIFO first head", registered_expected,
                    q_rdata_fifo_head);
            check32("registered read FIFO first response", registered_expected,
                    q_rdata);
            q_rready = 1'b1;
            #1;
            check_bit("registered read FIFO push pop selected", 1'b1,
                      dut_registered.axi_controller_inst.rdata_fifo_op == 2'b11);
            @(posedge clk);
            @(negedge clk);
            q_rready = 1'b0;
            q_take_r(32'h4c4c_4c4c, 1'b1,
                     "registered read FIFO push pop response");
        end
    endtask

    integer i;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        d_awaddr = '0;
        d_awprot = '0;
        d_awvalid = 1'b0;
        d_wdata = '0;
        d_wstrb = '0;
        d_wvalid = 1'b0;
        d_bready = 1'b0;
        d_araddr = '0;
        d_arprot = '0;
        d_arvalid = 1'b0;
        d_rready = 1'b0;
        q_awaddr = '0;
        q_awprot = '0;
        q_awvalid = 1'b0;
        q_wdata = '0;
        q_wstrb = '0;
        q_wvalid = 1'b0;
        q_bready = 1'b0;
        q_araddr = '0;
        q_arprot = '0;
        q_arvalid = 1'b0;
        q_rready = 1'b0;
        init_probe_we = 1'b0;
        init_probe_we_mask = '0;
        init_probe_waddr = '0;
        init_probe_wdata = '0;
        init_probe_raddr = '0;
        registered_expected = 32'hcaf0_0048;
        pass_count = 0;
        fail_count = 0;
        pdram_fc = new();
        for (i = 0; i < RAM_WORDS; i++) begin
            expected_mem[i] = '0;
        end

        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 检查 INIT_MEM 配置完成初始化后仍可写入。
        @(negedge clk);
        init_probe_waddr = 4'h4;
        init_probe_raddr = 4'h4;
        init_probe_wdata = 32'h1a2b_3c4d;
        init_probe_we_mask = 4'hf;
        init_probe_we = 1'b1;
        @(posedge clk);
        @(negedge clk);
        init_probe_we = 1'b0;
        @(posedge clk);
        #1;
        check32("initialized memory instance write/read", 32'h1a2b_3c4d,
                init_probe_rdata);

        // 检查直接 B 响应和伪双端口 RAM 整字写入。
        @(negedge clk);
        d_bready = 1'b1;
        d_send_aw_w(8'h10, 32'h1122_3344, 4'hf, 1'b1,
                    "same-cycle direct write");
        d_bready = 1'b0;
        model_write(8'h10, 32'h1122_3344, 4'hf);
        pdram_fc.sample(1'b1, WRITE_SAME_CYCLE, 1'b0, 1'b0, 1'b0,
                        1'b0, 1'b0);

        // 地址先到的事务检查写地址 FIFO 和字节写掩码。
        d_send_aw(8'h10);
        check_bit("address-first write queues AW", 1'b1,
                  dut_direct.axi_controller_inst.wr_fifo_count == 1);
        d_send_w(32'haabb_ccdd, 4'b0101, 1'b0,
                 "address-first masked write");
        model_write(8'h10, 32'haabb_ccdd, 4'b0101);
        d_take_b("address-first masked write");
        pdram_fc.sample(1'b1, WRITE_ADDRESS_FIRST, 1'b1, 1'b1, 1'b0,
                        1'b0, 1'b0);

        d_issue_ar(8'h10);
        d_take_r(expected_mem[8'h10 >> 2], 1'b0,
                 "direct masked readback");
        pdram_fc.sample(1'b0, WRITE_SAME_CYCLE, 1'b0, 1'b0, 1'b0,
                        1'b0, 1'b0);

        // 写数据先到时必须保持有效，直到写地址到达后两个通道分别完成握手。
        @(negedge clk);
        d_awaddr = 8'h1c;
        d_awvalid = 1'b0;
        d_bready = 1'b1;
        d_wdata = 32'hfeed_001c;
        d_wstrb = 4'hf;
        d_wvalid = 1'b1;
        @(posedge clk);
        #1;
        check_bit("data-first write waits for address", 1'b0, d_wready);
        check_bit("data-first write has no early response", 1'b0, d_bvalid);
        check_bit("data-first write does not update RAM", 1'b0,
                  dut_direct.axi_controller_inst.ram_we);
        @(negedge clk);
        d_awvalid = 1'b1;
        @(posedge clk);
        check_bit("data-first write AWREADY", 1'b1, d_awready);
        check_bit("data-first write WREADY", 1'b1, d_wready);
        #1;
        check_bit("data-first write BVALID", 1'b1, d_bvalid);
        @(negedge clk);
        d_awvalid = 1'b0;
        d_wvalid = 1'b0;
        d_bready = 1'b0;
        model_write(8'h1c, 32'hfeed_001c, 4'hf);
        pdram_fc.sample(1'b1, WRITE_DATA_FIRST, 1'b0, 1'b0, 1'b0,
                        1'b0, 1'b0);
        d_issue_ar(8'h1c);
        d_take_r(expected_mem[8'h1c >> 2], 1'b0,
                 "data-first write readback");

        // 填满并清空写地址 FIFO；先前的掩码写入已经检查初始化数据的各字节通道。
        d_send_aw(8'h20);
        d_send_aw(8'h24);
        d_send_aw(8'h28);
        check_bit("write-address FIFO reaches admission limit", 1'b0,
                  d_awready);
        d_send_w(32'h2020_2020, 4'hf, 1'b0, "queued write zero");
        model_write(8'h20, 32'h2020_2020, 4'hf);
        d_take_b("queued write zero");
        d_send_w(32'h2424_2424, 4'hf, 1'b0, "queued write one");
        model_write(8'h24, 32'h2424_2424, 4'hf);
        d_take_b("queued write one");
        d_send_w(32'h2828_2828, 4'hf, 1'b0, "queued write two");
        model_write(8'h28, 32'h2828_2828, 4'hf);
        d_take_b("queued write two");

        // 填满 B FIFO，确认 AW 接收停止，再清空 FIFO。
        d_send_aw_w(8'h30, 32'h3030_3030, 4'hf, 1'b0,
                    "B FIFO write zero");
        model_write(8'h30, 32'h3030_3030, 4'hf);
        d_send_aw_w(8'h34, 32'h3434_3434, 4'hf, 1'b0,
                    "B FIFO write one");
        model_write(8'h34, 32'h3434_3434, 4'hf);
        d_send_aw_w(8'h38, 32'h3838_3838, 4'hf, 1'b0,
                    "B FIFO write two");
        model_write(8'h38, 32'h3838_3838, 4'hf);
        check_bit("B FIFO reaches admission limit", 1'b0, d_awready);
        d_take_b("B FIFO response zero");
        d_take_b("B FIFO response one");
        d_take_b("B FIFO response two");

        // 保持响应与新写入同周期出现，检查 B FIFO 并发推入弹出。
        d_send_aw_w(8'h40, 32'h4040_4040, 4'hf, 1'b0,
                    "B FIFO overlap seed");
        model_write(8'h40, 32'h4040_4040, 4'hf);
        check_bit("B FIFO overlap seed valid", 1'b1, d_bvalid);
        d_send_aw_w_b_fifo_overlap(8'h44, 32'h4444_4444, 4'hf);
        model_write(8'h44, 32'h4444_4444, 4'hf);
        d_take_b("B FIFO overlap replacement response");
        pdram_fc.sample(1'b1, WRITE_SAME_CYCLE, 1'b0, 1'b1, 1'b0,
                        1'b0, 1'b0);

        // 两个保持读取检查 FIFO 推入、并发推入弹出和响应选择附加信号。
        // 相邻周期持续拉高 ARVALID；普通辅助任务会在独立请求之间插入一个低电平周期。
        @(negedge clk);
        d_araddr = 8'h10;
        d_arvalid = 1'b1;
        @(posedge clk);
        check_bit("back-to-back read zero ARREADY", 1'b1, d_arready);
        @(negedge clk);
        d_araddr = 8'h20;
        d_arvalid = 1'b1;
        @(posedge clk);
        check_bit("back-to-back read one ARREADY", 1'b1, d_arready);
        @(negedge clk);
        d_arvalid = 1'b0;
        check_bit("read FIFO becomes nonempty", 1'b1, d_rdata_fifo_nonempty);
        check32("read FIFO first head", expected_mem[8'h10 >> 2],
                d_rdata_fifo_head);
        check32("read FIFO first response", expected_mem[8'h10 >> 2],
                d_rdata);
        d_rready = 1'b1;
        #1;
        check_bit("read FIFO push pop operation selected", 1'b1,
                  dut_direct.axi_controller_inst.rdata_fifo_op == 2'b11);
        @(posedge clk);
        @(negedge clk);
        d_rready = 1'b0;
        d_take_r(expected_mem[8'h20 >> 2], 1'b1,
                 "read FIFO push pop response");
        pdram_fc.sample(1'b0, WRITE_SAME_CYCLE, 1'b0, 1'b0, 1'b1,
                        1'b0, 1'b1);

        // 填满全部未完成读取项，第五个 AR 保持有效直至 R 握手释放一项，检查并发接收和完成。
        d_issue_ar(8'h20);
        d_issue_ar(8'h24);
        d_issue_ar(8'h28);
        d_issue_ar(8'h30);
        @(posedge clk);
        @(negedge clk);
        check_bit("read FIFO reaches four entries", 1'b1,
                  dut_direct.axi_controller_inst.rdata_fifo_count == 4);
        check_bit("read outstanding blocks AR", 1'b0, d_arready);
        d_araddr = 8'h34;
        d_arvalid = 1'b1;
        check32("full read FIFO response", expected_mem[8'h20 >> 2], d_rdata);
        d_rready = 1'b1;
        @(posedge clk);
        #1;
        check_bit("AR admitted with simultaneous R", 1'b1,
                  dut_direct.axi_controller_inst.read_outstanding_count == 4);
        @(negedge clk);
        d_arvalid = 1'b0;
        d_rready = 1'b0;
        @(posedge clk);
        @(negedge clk);
        d_take_r(expected_mem[8'h24 >> 2], 1'b1, "deep read FIFO one");
        d_take_r(expected_mem[8'h28 >> 2], 1'b1, "deep read FIFO two");
        d_take_r(expected_mem[8'h30 >> 2], 1'b1, "deep read FIFO three");
        d_take_r(expected_mem[8'h34 >> 2], 1'b1, "deep read FIFO four");

        q_write_read();
        q_protocol_stress();

        finish_case("pdram_axi");
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=pdram_axi");
    end
endmodule
