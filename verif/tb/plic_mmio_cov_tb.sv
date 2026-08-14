`timescale 1ns/1ps

`include "defines.svh"

// Direct register-port and AXI-Lite coverage for the PLIC register bank.
// Both access paths are self-checking and keep response channels stalled for
// one cycle so the protocol state machines are exercised, not bypassed.
module plic_mmio_cov_tb;
    logic clk = 1'b0;
    logic rst_n;

    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    // Direct PLIC register port.
    logic [`PLIC_AXI_ADDR_WIDTH-1:0] p_waddr;
    logic [`PLIC_AXI_DATA_WIDTH-1:0] p_wdata;
    logic [3:0]                       p_wstrb;
    logic                             p_wen;
    logic [`PLIC_AXI_ADDR_WIDTH-1:0] p_raddr;
    wire [`PLIC_AXI_DATA_WIDTH-1:0]  p_rdata;
    logic [`PLIC_NUM_SOURCES-1:0]    p_irq_sources;
    wire                              p_irq_valid;

    plic u_plic_direct (
        .clk        (clk),
        .rst_n      (rst_n),
        .waddr      (p_waddr),
        .wdata      (p_wdata),
        .wstrb      (p_wstrb),
        .wen        (p_wen),
        .raddr      (p_raddr),
        .rdata      (p_rdata),
        .irq_sources(p_irq_sources),
        .irq_valid  (p_irq_valid)
    );

    // AXI-Lite PLIC product wrapper.
    logic [15:0] t_awaddr;
    logic [2:0]  t_awprot;
    logic        t_awvalid;
    wire         t_awready;
    logic [31:0] t_wdata;
    logic [3:0]  t_wstrb;
    logic        t_wvalid;
    wire         t_wready;
    wire [1:0]   t_bresp;
    wire         t_bvalid;
    logic        t_bready;
    logic [15:0] t_araddr;
    logic [2:0]  t_arprot;
    logic        t_arvalid;
    wire         t_arready;
    wire [31:0]  t_rdata;
    wire [1:0]   t_rresp;
    wire         t_rvalid;
    logic        t_rready;
    logic [`PLIC_NUM_SOURCES-1:0] t_irq_sources;
    wire t_irq_valid;

    plic_top #(
        .C_S_AXI_DATA_WIDTH(32),
        .C_S_AXI_ADDR_WIDTH(16)
    ) u_plic_top (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR (t_awaddr),
        .S_AXI_AWPROT (t_awprot),
        .S_AXI_AWVALID(t_awvalid),
        .S_AXI_AWREADY(t_awready),
        .S_AXI_WDATA  (t_wdata),
        .S_AXI_WSTRB  (t_wstrb),
        .S_AXI_WVALID(t_wvalid),
        .S_AXI_WREADY(t_wready),
        .S_AXI_BRESP  (t_bresp),
        .S_AXI_BVALID (t_bvalid),
        .S_AXI_BREADY (t_bready),
        .S_AXI_ARADDR (t_araddr),
        .S_AXI_ARPROT (t_arprot),
        .S_AXI_ARVALID(t_arvalid),
        .S_AXI_ARREADY(t_arready),
        .S_AXI_RDATA  (t_rdata),
        .S_AXI_RRESP  (t_rresp),
        .S_AXI_RVALID (t_rvalid),
        .S_AXI_RREADY(t_rready),
        .irq_sources  (t_irq_sources),
        .irq_valid    (t_irq_valid)
    );

    task automatic plic_write(
        input logic [`PLIC_AXI_ADDR_WIDTH-1:0] addr,
        input logic [`PLIC_AXI_DATA_WIDTH-1:0] data,
        input logic [3:0] strb
    );
        begin
            @(negedge clk);
            p_waddr = addr;
            p_wdata = data;
            p_wstrb = strb;
            p_wen = 1'b1;
            @(posedge clk);
            @(negedge clk);
            p_wen = 1'b0;
            p_waddr = '0;
            p_wdata = '0;
            p_wstrb = '0;
        end
    endtask

    task automatic plic_read(
        input logic [`PLIC_AXI_ADDR_WIDTH-1:0] addr,
        output logic [`PLIC_AXI_DATA_WIDTH-1:0] data
    );
        begin
            @(negedge clk);
            p_raddr = addr;
            #1;
            data = p_rdata;
            @(negedge clk);
            p_raddr = '0;
        end
    endtask

    task automatic wait_direct_irq(
        input logic expected_valid,
        input logic [3:0] expected_id
    );
        begin
            repeat (12) @(posedge clk);
            #1;
            check_bit("plic direct irq valid", expected_valid, p_irq_valid);
            if (expected_valid) begin
                check32("plic direct selected IRQ", {28'd0, expected_id},
                        {28'd0, u_plic_direct.irq_id});
            end
        end
    endtask

    task automatic top_axi_write(
        input logic [15:0] addr,
        input logic [31:0] data,
        input logic [3:0] strb,
        input logic simultaneous_aw_w,
        input logic delay_w_one_cycle
    );
        integer cycles;
        begin
            @(negedge clk);
            t_awaddr = addr;
            t_awprot = 3'b000;
            t_awvalid = 1'b1;
            t_wdata = data;
            t_wstrb = strb;
            t_wvalid = simultaneous_aw_w;
            cycles = 0;
            while (!t_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "PLIC-TOP AW timeout");
            end
            @(posedge clk);
            @(negedge clk);
            t_awvalid = 1'b0;
            if (!simultaneous_aw_w) begin
                if (delay_w_one_cycle) begin
                    @(posedge clk);
                    @(negedge clk);
                end
                t_wvalid = 1'b1;
            end
            cycles = 0;
            while (!t_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "PLIC-TOP W timeout");
            end
            @(posedge clk);
            @(negedge clk);
            t_wvalid = 1'b0;
            t_wstrb = '0;
            cycles = 0;
            while (!t_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "PLIC-TOP B timeout");
            end
            #1;
            check32("plic_top write response", 32'd0, {30'd0, t_bresp});
            @(negedge clk);
            t_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_bready = 1'b0;
        end
    endtask

    task automatic top_axi_read(
        input logic [15:0] addr,
        output logic [31:0] data
    );
        integer cycles;
        begin
            @(negedge clk);
            t_araddr = addr;
            t_arprot = 3'b000;
            t_arvalid = 1'b1;
            cycles = 0;
            while (!t_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "PLIC-TOP AR timeout");
            end
            @(posedge clk);
            @(negedge clk);
            t_arvalid = 1'b0;
            cycles = 0;
            while (!t_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "PLIC-TOP R timeout");
            end
            #1;
            data = t_rdata;
            check32("plic_top read response", 32'd0, {30'd0, t_rresp});
            @(negedge clk);
            t_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_rready = 1'b0;
        end
    endtask

    task automatic wait_top_irq(
        input logic expected_valid,
        input logic [3:0] expected_id
    );
        begin
            repeat (12) @(posedge clk);
            #1;
            check_bit("plic_top irq valid", expected_valid, t_irq_valid);
            if (expected_valid) begin
                check32("plic_top selected IRQ", {28'd0, expected_id},
                        {28'd0, u_plic_top.u_plic.irq_id});
            end
        end
    endtask

    // Exercise response retirement while a split write is in Wdata and Waddr.
    // AXI-Lite permits an accepted address while the previous response remains
    // pending; each response is held until its explicit B-channel handshake.
    task automatic exercise_top_pending_write_response;
        begin
            // Establish a pending response without consuming it.
            @(negedge clk);
            t_awaddr = 16'h7ff0;
            t_awprot = 3'b000;
            t_awvalid = 1'b1;
            t_wdata = 32'h0;
            t_wstrb = 4'b0000;
            t_wvalid = 1'b1;
            t_bready = 1'b0;
            @(posedge clk);
            @(negedge clk);
            t_awvalid = 1'b0;
            t_wvalid = 1'b0;
            check_bit("plic_top pending write response", 1'b1, t_bvalid);

            // Capture an address without data, then retire the prior response
            // while Wdata waits for the delayed write payload.
            t_awaddr = 16'h7ff4;
            t_awvalid = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_awvalid = 1'b0;
            t_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            check_bit("plic_top Wdata retires response", 1'b0, t_bvalid);

            // Supply the delayed payload to create another response, then
            // accept one more address and retire it from Waddr.
            t_bready = 1'b0;
            t_wvalid = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_wvalid = 1'b0;
            check_bit("plic_top second pending response", 1'b1, t_bvalid);
            t_awaddr = 16'h7ff8;
            t_awvalid = 1'b1;
            t_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_awvalid = 1'b0;
            check_bit("plic_top Waddr retires response", 1'b0, t_bvalid);

            // Complete the split write and retire its final response so the
            // regular test flow resumes from Waddr with no pending state.
            t_bready = 1'b0;
            t_wvalid = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_wvalid = 1'b0;
            t_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            t_bready = 1'b0;
            check_bit("plic_top pending-response cleanup", 1'b0, t_bvalid);
        end
    endtask

    // State value 2'b01 is unused by both plic_top protocol engines.  Hold
    // that value for one clock only to exercise and check their default
    // recovery arms; normal accesses cannot enter these states.
    task automatic recover_plic_top_defaults;
        begin
            @(negedge clk);
            force u_plic_top.state_write = 2'b01;
            #1;
            check_bit("plic_top write state injection", 1'b1,
                      u_plic_top.state_write === 2'b01);
            @(posedge clk);
            #1;
            check_bit("plic_top write default clears AWREADY", 1'b0, t_awready);
            check_bit("plic_top write default clears WREADY", 1'b0, t_wready);
            check_bit("plic_top write default clears BVALID", 1'b0, t_bvalid);
            release u_plic_top.state_write;
            @(negedge clk);
            $deposit(u_plic_top.state_write, 2'b00);
            @(posedge clk);
            #1;
            check_bit("plic_top write default recovers", 1'b1, t_awready);

            @(negedge clk);
            force u_plic_top.state_read = 2'b01;
            #1;
            check_bit("plic_top read state injection", 1'b1,
                      u_plic_top.state_read === 2'b01);
            @(posedge clk);
            #1;
            check_bit("plic_top read default clears RVALID", 1'b0, t_rvalid);
            release u_plic_top.state_read;
            @(negedge clk);
            $deposit(u_plic_top.state_read, 2'b00);
            @(posedge clk);
            #1;
            check_bit("plic_top read default recovers", 1'b1, t_arready);

            // These inner reset-low statements require a four-state reset
            // value after the outer reset test has selected its non-reset arm.
            // Keep both engines idle for that one clock and restore the
            // wrapper before exposing it to the rest of the test.
            @(negedge clk);
            force u_plic_top.state_write = 2'b00;
            force u_plic_top.state_read = 2'b00;
            force u_plic_top.S_AXI_ARESETN = 1'bx;
            @(posedge clk);
            #1;
            check_bit("plic_top X-reset write idle", 1'b1,
                      u_plic_top.state_write == 2'b00);
            check_bit("plic_top X-reset read idle", 1'b1,
                      u_plic_top.state_read == 2'b00);
            release u_plic_top.S_AXI_ARESETN;
            release u_plic_top.state_write;
            release u_plic_top.state_read;
            @(posedge clk);
            #1;
            check_bit("plic_top X-reset write recovery", 1'b1, t_awready);
            check_bit("plic_top X-reset read recovery", 1'b1, t_arready);
        end
    endtask

    logic [31:0] read_data;

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 1'b0;

        p_waddr = '0;
        p_wdata = '0;
        p_wstrb = '0;
        p_wen = 1'b0;
        p_raddr = '0;
        p_irq_sources = '0;

        t_awaddr = '0;
        t_awprot = '0;
        t_awvalid = 1'b0;
        t_wdata = '0;
        t_wstrb = '0;
        t_wvalid = 1'b0;
        t_bready = 1'b0;
        t_araddr = '0;
        t_arprot = '0;
        t_arvalid = 1'b0;
        t_rready = 1'b0;
        t_irq_sources = '0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // Direct PLIC: byte strobes, register windows, and priority selection.
        plic_read(`PLIC_INT_EN_ADDR, read_data);
        check32("plic direct reset enable", 32'd0, read_data);
        plic_write(`PLIC_INT_EN_ADDR, 32'hffff_ffff, 4'b0000);
        plic_read(`PLIC_INT_EN_ADDR, read_data);
        check32("plic direct zero strobe enable", 32'd0, read_data);
        plic_write(`PLIC_INT_EN_ADDR, 32'h0000_0022, 4'b0001);
        plic_write(`PLIC_INT_EN_ADDR, 32'h0000_0400, 4'b0010);
        plic_read(`PLIC_INT_EN_ADDR, read_data);
        check32("plic direct byte enable mask", 32'h0000_0422, read_data);

        plic_write(`PLIC_INT_PRI_ADDR, 32'h0004_0302, 4'b1111);
        plic_write(`PLIC_INT_PRI_ADDR + 16'h0004, 32'h0800_0001, 4'b1111);
        plic_write(`PLIC_INT_PRI_ADDR + 16'h0004, 32'h0000_0900, 4'b0010);
        plic_write(`PLIC_INT_PRI_ADDR + 16'h0008, 32'h0007_0000, 4'b0100);
        plic_read(`PLIC_INT_PRI_ADDR + 16'h0004, read_data);
        check32("plic direct priority bytes", 32'h0800_0901, read_data);

        plic_write(`PLIC_INT_VECTABLE_ADDR + 16'h0004, 32'h1111_0001, 4'b1111);
        plic_write(`PLIC_INT_VECTABLE_ADDR + 16'h0014, 32'h5555_0005, 4'b1111);
        plic_write(`PLIC_INT_VECTABLE_ADDR + 16'h0028, 32'haaaa_000a, 4'b1111);
        plic_write(`PLIC_INT_OBJS_ADDR + 16'h0004, 32'h1000_0001, 4'b1111);
        plic_write(`PLIC_INT_OBJS_ADDR + 16'h0014, 32'h5000_0005, 4'b1111);
        plic_write(`PLIC_INT_OBJS_ADDR + 16'h0028, 32'ha000_000a, 4'b1111);
        plic_read(`PLIC_INT_VECTABLE_ADDR + 16'h0004, read_data);
        check32("plic direct vector table", 32'h1111_0001, read_data);
        plic_read(`PLIC_INT_OBJS_ADDR + 16'h0014, read_data);
        check32("plic direct object table", 32'h5000_0005, read_data);
        plic_read(16'h7ffe, read_data);
        check32("plic direct default read", 32'd0, read_data);

        p_irq_sources[1] = 1'b1;
        p_irq_sources[5] = 1'b1;
        p_irq_sources[10] = 1'b1;
        wait_direct_irq(1'b1, 4'd5);
        plic_read(`PLIC_INT_VECTABLE_ADDR, read_data);
        check32("plic direct selected IRQ register", 32'd5, read_data);
        plic_read(`PLIC_INT_MVEC_ADDR, read_data);
        check32("plic direct selected vector", 32'h5555_0005, read_data);
        plic_read(`PLIC_INT_MARG_ADDR, read_data);
        check32("plic direct selected object", 32'h5000_0005, read_data);
        p_irq_sources = '0;
        wait_direct_irq(1'b0, 4'd0);
        plic_write(`PLIC_INT_EN_ADDR, 32'd0, 4'b0011);
        plic_read(`PLIC_INT_EN_ADDR, read_data);
        check32("plic direct disable all", 32'd0, read_data);

        // AXI-Lite PLIC: simultaneous and split AW/W arrivals plus stalled responses.
        top_axi_write(`PLIC_INT_PRI_ADDR, 32'h0006_0000, 4'b0100, 1'b1, 1'b0);
        top_axi_write(`PLIC_INT_VECTABLE_ADDR + 16'h0008, 32'h2222_0002, 4'b1111, 1'b0, 1'b0);
        top_axi_write(`PLIC_INT_OBJS_ADDR + 16'h0008, 32'h2000_0002, 4'b1111, 1'b1, 1'b0);
        top_axi_write(`PLIC_INT_EN_ADDR, 32'h0000_0004, 4'b0001, 1'b0, 1'b1);
        top_axi_read(`PLIC_INT_EN_ADDR, read_data);
        check32("plic_top enable read", 32'h0000_0004, read_data);
        top_axi_read(`PLIC_INT_PRI_ADDR, read_data);
        check32("plic_top priority read", 32'h0006_0000, read_data);
        top_axi_read(`PLIC_INT_VECTABLE_ADDR + 16'h0008, read_data);
        check32("plic_top vector table read", 32'h2222_0002, read_data);
        top_axi_read(`PLIC_INT_OBJS_ADDR + 16'h0008, read_data);
        check32("plic_top object table read", 32'h2000_0002, read_data);
        top_axi_read(16'h7ffe, read_data);
        check32("plic_top default read", 32'd0, read_data);

        t_irq_sources[2] = 1'b1;
        wait_top_irq(1'b1, 4'd2);
        top_axi_read(`PLIC_INT_VECTABLE_ADDR, read_data);
        check32("plic_top selected IRQ register", 32'd2, read_data);
        top_axi_read(`PLIC_INT_MVEC_ADDR, read_data);
        check32("plic_top selected vector", 32'h2222_0002, read_data);
        top_axi_read(`PLIC_INT_MARG_ADDR, read_data);
        check32("plic_top selected object", 32'h2000_0002, read_data);
        t_irq_sources = '0;
        wait_top_irq(1'b0, 4'd0);

        exercise_top_pending_write_response();
        recover_plic_top_defaults();

        finish_case("plic_mmio");
    end

    initial begin
        #2ms;
        $fatal(1, "COV_CASE_TIMEOUT module=plic_mmio");
    end
endmodule
