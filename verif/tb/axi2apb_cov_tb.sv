`timescale 1ns/1ps

// Direct protocol coverage for the AXI-Lite to APB bridge.  The APB model
// deliberately varies ready, error and all eight address-select values.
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
    logic [ADDR_WIDTH-1:0] awaddr;
    logic [2:0] awprot;
    logic awvalid;
    wire awready;
    logic [DATA_WIDTH-1:0] wdata;
    logic [DATA_WIDTH/8-1:0] wstrb;
    logic wvalid;
    wire wready;
    wire [1:0] bresp;
    wire bvalid;
    logic bready;
    logic [ADDR_WIDTH-1:0] araddr;
    logic [2:0] arprot;
    logic arvalid;
    wire arready;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0] rresp;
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
        .S_AXI_AWADDR(awaddr),
        .S_AXI_AWPROT(awprot),
        .S_AXI_AWVALID(awvalid),
        .S_AXI_AWREADY(awready),
        .S_AXI_WDATA(wdata),
        .S_AXI_WSTRB(wstrb),
        .S_AXI_WVALID(wvalid),
        .S_AXI_WREADY(wready),
        .S_AXI_BRESP(bresp),
        .S_AXI_BVALID(bvalid),
        .S_AXI_BREADY(bready),
        .S_AXI_ARADDR(araddr),
        .S_AXI_ARPROT(arprot),
        .S_AXI_ARVALID(arvalid),
        .S_AXI_ARREADY(arready),
        .S_AXI_RDATA(rdata),
        .S_AXI_RRESP(rresp),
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
            // Hold an APB read in ACCESS, then issue a complete write.  This
            // exercises WRITE_WAIT before the bridge returns to IDLE.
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

            // Repeat with AW before W while another APB read is outstanding.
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

            // Start a held write, then issue a read to cover READ_WAIT and
            // its transition back into the APB request state.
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
            // The encodings below are unreachable through legal AXI traffic.
            // Deposit-based fault injection checks each retained default
            // recovery arm without changing the synthesizable design.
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
        end
    endtask

    integer i;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        awaddr = '0;
        awprot = '0;
        awvalid = 1'b0;
        wdata = '0;
        wstrb = '0;
        wvalid = 1'b0;
        bready = 1'b0;
        araddr = '0;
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
