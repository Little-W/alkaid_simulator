`timescale 1ns/1ps

// 本测试平台直接检查 AXI4-Full 至 APB 转接模块的协议行为。
// APB 响应模型覆盖等待、错误和八个地址选择值。
module axi2apb_cov_tb;
    localparam int ADDR_WIDTH = 20;
    localparam int DATA_WIDTH = 32;
    localparam int DEV_COUNT = 8;
    localparam int WAIT_AW = 0;
    localparam int WAIT_W = 1;
    localparam int WAIT_B = 2;
    localparam int WAIT_AR = 3;
    localparam int WAIT_R = 4;

    logic clk;
    logic rst_n;
    logic [1:0] awid;
    logic [ADDR_WIDTH-1:0] awaddr;
    logic [7:0] awlen;
    logic [2:0] awsize;
    logic [1:0] awburst;
    logic awlock;
    logic [3:0] awcache, awqos;
    logic [2:0] awprot;
    logic awvalid;
    wire awready;
    logic [DATA_WIDTH-1:0] wdata;
    logic [DATA_WIDTH/8-1:0] wstrb;
    logic wlast;
    logic wvalid;
    wire wready;
    wire [1:0] bid;
    wire [1:0] bresp;
    wire bvalid;
    logic bready;
    logic [1:0] arid;
    logic [ADDR_WIDTH-1:0] araddr;
    logic [7:0] arlen;
    logic [2:0] arsize;
    logic [1:0] arburst;
    logic arlock;
    logic [3:0] arcache, arqos;
    logic [2:0] arprot;
    logic arvalid;
    wire arready;
    wire [1:0] rid;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0] rresp;
    wire rlast;
    wire rvalid;
    logic rready;

    wire pclk;
    wire presetn;
    wire [DEV_COUNT-1:0] psel;
    wire penable;
    wire [ADDR_WIDTH-1:0] paddr;
    wire pwrite;
    wire [31:0] pwdata;
    logic [31:0] prdata [DEV_COUNT];
    logic [DEV_COUNT-1:0] pready;
    logic [DEV_COUNT-1:0] pslverr;

    int pass_count;
    int fail_count;

    axi2apb #(
        .C_S_AXI_DATA_WIDTH(DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(ADDR_WIDTH),
        .C_APB_ADDR_WIDTH(ADDR_WIDTH)
    ) dut (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID(awid),
        .S_AXI_AWADDR(awaddr),
        .S_AXI_AWLEN(awlen),
        .S_AXI_AWSIZE(awsize),
        .S_AXI_AWBURST(awburst),
        .S_AXI_AWLOCK(awlock),
        .S_AXI_AWCACHE(awcache),
        .S_AXI_AWPROT(awprot),
        .S_AXI_AWQOS(awqos),
        .S_AXI_AWVALID(awvalid),
        .S_AXI_AWREADY(awready),
        .S_AXI_WDATA(wdata),
        .S_AXI_WSTRB(wstrb),
        .S_AXI_WLAST(wlast),
        .S_AXI_WVALID(wvalid),
        .S_AXI_WREADY(wready),
        .S_AXI_BID(bid),
        .S_AXI_BRESP(bresp),
        .S_AXI_BVALID(bvalid),
        .S_AXI_BREADY(bready),
        .S_AXI_ARID(arid),
        .S_AXI_ARADDR(araddr),
        .S_AXI_ARLEN(arlen),
        .S_AXI_ARSIZE(arsize),
        .S_AXI_ARBURST(arburst),
        .S_AXI_ARLOCK(arlock),
        .S_AXI_ARCACHE(arcache),
        .S_AXI_ARPROT(arprot),
        .S_AXI_ARQOS(arqos),
        .S_AXI_ARVALID(arvalid),
        .S_AXI_ARREADY(arready),
        .S_AXI_RID(rid),
        .S_AXI_RDATA(rdata),
        .S_AXI_RRESP(rresp),
        .S_AXI_RLAST(rlast),
        .S_AXI_RVALID(rvalid),
        .S_AXI_RREADY(rready),
        .PCLK(pclk),
        .PRESETn(presetn),
        .PSEL(psel),
        .PENABLE(penable),
        .PADDR(paddr),
        .PWRITE(pwrite),
        .PWDATA(pwdata),
        .PRDATA(prdata),
        .PREADY(pready),
        .PSLVERR(pslverr)
    );

    always #5 clk = ~clk;

    task automatic expect_bit(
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

    task automatic expect_word(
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

    task automatic wait_for(input string label, input int channel);
        int cycles;
        logic ready;
        begin
            cycles = 0;
            ready = 1'b0;
            while (ready !== 1'b1) begin
                case (channel)
                    WAIT_AW: ready = awready;
                    WAIT_W: ready = wready;
                    WAIT_B: ready = bvalid;
                    WAIT_AR: ready = arready;
                    WAIT_R: ready = rvalid;
                    default: $fatal(1, "unknown wait channel %0d", channel);
                endcase
                if (ready === 1'b1) break;
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for %s", label);
            end
        end
    endtask

    task automatic send_write(
        input logic [ADDR_WIDTH-1:0] addr,
        input logic [31:0] data,
        input logic split_channels,
        input logic inject_wait,
        input logic inject_error
    );
        int device;
        begin
            device = addr[14:12];
            pready = '1;
            pslverr = '0;
            if (inject_error) pslverr[device] = 1'b1;
            bready = 1'b0;
            @(negedge clk);
            awid = addr[13:12];
            awaddr = addr;
            awvalid = 1'b1;
            wdata = data;
            wstrb = '1;
            wvalid = !split_channels;
            wait_for("AWREADY", WAIT_AW);
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
            if (split_channels) begin
                wvalid = 1'b1;
                wait_for("WREADY", WAIT_W);
                @(posedge clk);
            end
            @(negedge clk);
            wvalid = 1'b0;
            if (inject_wait) begin
                pready[device] = 1'b0;
                repeat (2) @(posedge clk);
                pready[device] = 1'b1;
            end
            wait_for("BVALID", WAIT_B);
            @(negedge clk);
            expect_bit("write APB direction", 1'b1, pwrite);
            expect_word("write APB data", data, pwdata);
            expect_bit("write response ID", 1'b1, bid == awid);
            expect_bit("write response error", inject_error, bresp[1]);
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;
            pslverr = '0;
        end
    endtask

    task automatic send_read(
        input logic [ADDR_WIDTH-1:0] addr,
        input logic inject_wait,
        input logic inject_error
    );
        int device;
        logic [31:0] expected;
        begin
            device = addr[14:12];
            expected = prdata[device];
            pready = '1;
            pslverr = '0;
            if (inject_error) pslverr[device] = 1'b1;
            rready = 1'b0;
            @(negedge clk);
            arid = addr[13:12];
            araddr = addr;
            arvalid = 1'b1;
            wait_for("ARREADY", WAIT_AR);
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
            if (inject_wait) begin
                pready[device] = 1'b0;
                repeat (2) @(posedge clk);
                pready[device] = 1'b1;
            end
            wait_for("RVALID", WAIT_R);
            @(negedge clk);
            expect_bit("read APB direction", 1'b0, pwrite);
            expect_word("read response data", expected, rdata);
            expect_bit("read response ID", 1'b1, rid == arid);
            expect_bit("single-beat read RLAST", 1'b1, rlast);
            expect_bit("read response error", inject_error, rresp[1]);
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
            pslverr = '0;
        end
    endtask

    task automatic exercise_concurrent_wait;
        begin
            // APB 读取停留在 ACCESS 状态时提交完整写事务，检查返回 IDLE 前的 WRITE_WAIT 状态。
            @(negedge clk);
            araddr = 20'h05000;
            arvalid = 1'b1;
            pready = '0;
            bready = 1'b0;
            rready = 1'b0;
            wait_for("busy ARREADY", WAIT_AR);
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            awaddr = 20'h04000;
            awvalid = 1'b1;
            wdata = 32'hface_cafe;
            wstrb = '1;
            wvalid = 1'b1;
            wait_for("busy AWREADY", WAIT_AW);
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
            wvalid = 1'b0;
            repeat (1) @(posedge clk);
            pready = '1;
            wait_for("busy RVALID", WAIT_R);
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
            wait_for("busy BVALID", WAIT_B);
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;

            // APB 读取尚未完成时先提交 AW 再提交 W，检查分离写通道处理。
            @(negedge clk);
            araddr = 20'h06000;
            arvalid = 1'b1;
            pready = '0;
            wait_for("split busy ARREADY", WAIT_AR);
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            awaddr = 20'h07000;
            awvalid = 1'b1;
            wvalid = 1'b0;
            wait_for("split busy AWREADY", WAIT_AW);
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
            wdata = 32'hdeca_fbad;
            wstrb = '1;
            wvalid = 1'b1;
            wait_for("split busy WREADY", WAIT_W);
            @(posedge clk);
            @(negedge clk);
            wvalid = 1'b0;
            pready = '1;
            wait_for("split busy RVALID", WAIT_R);
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
            wait_for("split busy BVALID", WAIT_B);
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;

            // 先保持写事务，再提交读取，检查 READ_WAIT 及其返回 APB 请求状态的转换。
            @(negedge clk);
            awaddr = 20'h02000;
            awvalid = 1'b1;
            wdata = 32'hbabe_0002;
            wstrb = '1;
            wvalid = 1'b1;
            pready = '0;
            wait_for("read wait AWREADY", WAIT_AW);
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
            wvalid = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            araddr = 20'h03000;
            arvalid = 1'b1;
            wait_for("read wait ARREADY", WAIT_AR);
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
            repeat (1) @(posedge clk);
            pready = '1;
            wait_for("read wait BVALID", WAIT_B);
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;
            wait_for("read wait RVALID", WAIT_R);
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
        end
    endtask

    task automatic check_fault_recovery;
        begin
`ifdef VERILATOR
            // This simulator deliberately does not implement $deposit.  The VCS
            // configuration regression below still exercises this fault-only
            // branch; keep the portable AXI4 channel checks active here.
            $display("INFO: skip VCS-only fault injection under Verilator");
`else
            // 合法 AXI 事务不会产生下列状态编码。
            // 使用受控故障注入检查各防护默认分支，不修改可综合设计。
            @(negedge clk);
            $deposit(dut.awaddr_reg, {ADDR_WIDTH{1'bx}});
            #1;
            $deposit(dut.awaddr_reg, '0);
            force dut.write_state = 3'b111;
            force dut.read_state = 3'b111;
            force dut.apb_state = 2'b11;
            @(posedge clk);
            @(negedge clk);
            release dut.write_state;
            release dut.read_state;
            release dut.apb_state;
            repeat (2) @(posedge clk);
            @(negedge clk);
            expect_bit("write state recovery", 1'b1,
                       dut.write_state == 3'b000);
            expect_bit("read state recovery", 1'b1,
                       dut.read_state == 3'b000);
            expect_bit("APB state recovery", 1'b1,
                       dut.apb_state == 2'b00);
`endif
        end
    endtask

    integer i;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        awid = '0;
        awaddr = '0;
        awlen = '0;
        awsize = 3'd2;
        awburst = 2'b01;
        awlock = 1'b0;
        awcache = '0;
        awqos = '0;
        awprot = '0;
        awvalid = 1'b0;
        wdata = '0;
        wstrb = '0;
        wlast = 1'b1;
        wvalid = 1'b0;
        bready = 1'b0;
        arid = '0;
        araddr = '0;
        arlen = '0;
        arsize = 3'd2;
        arburst = 2'b01;
        arlock = 1'b0;
        arcache = '0;
        arqos = '0;
        arprot = '0;
        arvalid = 1'b0;
        rready = 1'b0;
        pready = '1;
        pslverr = '0;
        pass_count = 0;
        fail_count = 0;
        for (i = 0; i < DEV_COUNT; i++) begin
            prdata[i] = 32'hcafe_0000 + i;
        end

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        for (i = 0; i < DEV_COUNT; i++) begin
            send_write(i << 12, 32'h1234_0000 + i,
                       i[0], (i == 2), (i == 7));
            send_read(i << 12, (i == 5), (i == 6));
        end
        exercise_concurrent_wait();
        check_fault_recovery();
        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=axi2apb pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("COV_CASE_PASS module=axi2apb pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end
endmodule
