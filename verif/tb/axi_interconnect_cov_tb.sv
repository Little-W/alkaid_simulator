`timescale 1ns/1ps

// Direct AXI-Lite fabric test.  Every owned address target is represented by
// a protocol responder, while the masters use independent AW and W transfers
// and deliberately hold read/write responses before acknowledging them.
module axi_interconnect_cov_tb #(
    parameter bit BUFFERED_CONFIG = 1'b1
);
    localparam int TARGETS = 6;
    localparam int IMEM_T  = 0;
    localparam int DMEM_T  = 1;
    localparam int DM_T    = 2;
    localparam int APB_T   = 3;
    localparam int CLINT_T = 4;
    localparam int PLIC_T  = 5;

    localparam logic [31:0] IMEM_BASE  = `ITCM_BASE_ADDR;
    localparam logic [31:0] DMEM_BASE  = `DTCM_BASE_ADDR;
    localparam logic [31:0] DM_BASE    = `DM_BASE_ADDR;
    localparam logic [31:0] APB_BASE   = `APB_BASE_ADDR;
    localparam logic [31:0] CLINT_BASE = `CLINT_BASE_ADDR;
    localparam logic [31:0] PLIC_BASE  = `PLIC_BASE_ADDR;

    logic clk;
    logic rst_n;
    int pass_count;
    int fail_count;

    always #5 clk = ~clk;

    function automatic logic [31:0] target_tag(input int target);
        case (target)
            IMEM_T:  target_tag = 32'ha000_0000;
            DMEM_T:  target_tag = 32'hb000_0000;
            DM_T:    target_tag = 32'hc000_0000;
            APB_T:   target_tag = 32'hd000_0000;
            CLINT_T: target_tag = 32'he000_0000;
            default: target_tag = 32'hf000_0000;
        endcase
    endfunction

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

    task automatic check2(
        input string label,
        input logic [1:0] expected,
        input logic [1:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%02x actual=%02x", label, expected, actual);
        end
    endtask

    // Master 0 is the read-only instruction port.
    logic [31:0] m0_araddr;
    logic [2:0]  m0_arprot;
    logic        m0_arvalid;
    wire         m0_arready;
    wire [31:0]  m0_rdata;
    wire [1:0]   m0_rresp;
    wire         m0_rvalid;
    logic        m0_rready;

    // Master 1 is the read/write data and system port.
    logic [31:0] m1_awaddr;
    logic [2:0]  m1_awprot;
    logic        m1_awvalid;
    wire         m1_awready;
    logic [31:0] m1_wdata;
    logic [3:0]  m1_wstrb;
    logic        m1_wvalid;
    wire         m1_wready;
    wire [1:0]   m1_bresp;
    wire         m1_bvalid;
    logic        m1_bready;
    logic [31:0] m1_araddr;
    logic [2:0]  m1_arprot;
    logic        m1_arvalid;
    wire         m1_arready;
    wire [31:0]  m1_rdata;
    wire [1:0]   m1_rresp;
    wire         m1_rvalid;
    logic        m1_rready;

    // Target bank indices: IMEM, DMEM, debug module, APB, CLINT, and PLIC.
    wire [31:0] t_awaddr [0:TARGETS-1];
    wire [2:0]  t_awprot [0:TARGETS-1];
    wire [TARGETS-1:0] t_awvalid;
    wire [TARGETS-1:0] t_awready;
    wire [31:0] t_wdata [0:TARGETS-1];
    wire [3:0]  t_wstrb [0:TARGETS-1];
    wire [TARGETS-1:0] t_wvalid;
    wire [TARGETS-1:0] t_wready;
    logic [1:0] t_bresp [0:TARGETS-1];
    logic [TARGETS-1:0] t_bvalid;
    wire [TARGETS-1:0] t_bready;
    wire [31:0] t_araddr [0:TARGETS-1];
    wire [2:0]  t_arprot [0:TARGETS-1];
    wire [TARGETS-1:0] t_arvalid;
    wire [TARGETS-1:0] t_arready;
    logic [31:0] t_rdata [0:TARGETS-1];
    logic [1:0]  t_rresp [0:TARGETS-1];
    logic [TARGETS-1:0] t_rvalid;
    wire [TARGETS-1:0] t_rready;
    logic [TARGETS-1:0] t_error_read;
    logic [TARGETS-1:0] t_error_write;
    logic [TARGETS-1:0] t_aw_seen;
    logic [TARGETS-1:0] t_w_seen;
    logic [31:0] t_ar_count [0:TARGETS-1];
    logic [31:0] t_aw_count [0:TARGETS-1];
    logic [31:0] t_w_count [0:TARGETS-1];

    for (genvar target = 0; target < TARGETS; target = target + 1) begin : gen_target_ready
        assign t_awready[target] = !t_bvalid[target];
        assign t_wready[target] = !t_bvalid[target];
        assign t_arready[target] = !t_rvalid[target];
    end

    // Each target permits AW/W in either order and maintains B/R until the
    // fabric accepts the response.  Distinct tags make routing checks direct.
    integer target_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            t_bvalid <= '0;
            t_rvalid <= '0;
            t_aw_seen <= '0;
            t_w_seen <= '0;
            for (target_i = 0; target_i < TARGETS; target_i = target_i + 1) begin
                t_bresp[target_i] <= 2'b00;
                t_rdata[target_i] <= '0;
                t_rresp[target_i] <= 2'b00;
                t_ar_count[target_i] <= '0;
                t_aw_count[target_i] <= '0;
                t_w_count[target_i] <= '0;
            end
        end else begin
            for (target_i = 0; target_i < TARGETS; target_i = target_i + 1) begin
                if (t_bvalid[target_i] && t_bready[target_i]) begin
                    t_bvalid[target_i] <= 1'b0;
                    t_aw_seen[target_i] <= 1'b0;
                    t_w_seen[target_i] <= 1'b0;
                end
                if (t_awvalid[target_i] && t_awready[target_i]) begin
                    t_aw_seen[target_i] <= 1'b1;
                    t_aw_count[target_i] <= t_aw_count[target_i] + 1'b1;
                end
                if (t_wvalid[target_i] && t_wready[target_i]) begin
                    t_w_seen[target_i] <= 1'b1;
                    t_w_count[target_i] <= t_w_count[target_i] + 1'b1;
                end
                if (!t_bvalid[target_i] &&
                    (t_aw_seen[target_i] ||
                     (t_awvalid[target_i] && t_awready[target_i])) &&
                    (t_w_seen[target_i] ||
                     (t_wvalid[target_i] && t_wready[target_i]))) begin
                    t_bvalid[target_i] <= 1'b1;
                    t_bresp[target_i] <= t_error_write[target_i] ? 2'b10 : 2'b00;
                end
                if (t_rvalid[target_i] && t_rready[target_i]) begin
                    t_rvalid[target_i] <= 1'b0;
                end
                if (t_arvalid[target_i] && t_arready[target_i]) begin
                    t_rvalid[target_i] <= 1'b1;
                    t_rdata[target_i] <= target_tag(target_i) ^ t_araddr[target_i];
                    t_rresp[target_i] <= t_error_read[target_i] ? 2'b10 : 2'b00;
                    t_ar_count[target_i] <= t_ar_count[target_i] + 1'b1;
                end
            end
        end
    end

    axi_interconnect #(
        .M0_AXI_PINGPONG_STAGES(BUFFERED_CONFIG ? 1 : 0),
        .M1_AXI_PINGPONG_STAGES(BUFFERED_CONFIG ? 1 : 0),
        .ENABLE_DCACHE(BUFFERED_CONFIG),
        .DCACHE_ENTRIES(4)
    ) dut (
        .clk,
        .rst_n,
        .M0_AXI_ARADDR(m0_araddr),
        .M0_AXI_ARPROT(m0_arprot),
        .M0_AXI_ARVALID(m0_arvalid),
        .M0_AXI_ARREADY(m0_arready),
        .M0_AXI_RDATA(m0_rdata),
        .M0_AXI_RRESP(m0_rresp),
        .M0_AXI_RVALID(m0_rvalid),
        .M0_AXI_RREADY(m0_rready),
        .M1_AXI_AWADDR(m1_awaddr),
        .M1_AXI_AWPROT(m1_awprot),
        .M1_AXI_AWVALID(m1_awvalid),
        .M1_AXI_AWREADY(m1_awready),
        .M1_AXI_WDATA(m1_wdata),
        .M1_AXI_WSTRB(m1_wstrb),
        .M1_AXI_WVALID(m1_wvalid),
        .M1_AXI_WREADY(m1_wready),
        .M1_AXI_BRESP(m1_bresp),
        .M1_AXI_BVALID(m1_bvalid),
        .M1_AXI_BREADY(m1_bready),
        .M1_AXI_ARADDR(m1_araddr),
        .M1_AXI_ARPROT(m1_arprot),
        .M1_AXI_ARVALID(m1_arvalid),
        .M1_AXI_ARREADY(m1_arready),
        .M1_AXI_RDATA(m1_rdata),
        .M1_AXI_RRESP(m1_rresp),
        .M1_AXI_RVALID(m1_rvalid),
        .M1_AXI_RREADY(m1_rready),
        .M1_AXI_READ_HIT_O(),
        .OM0_AXI_ACLK(),
        .OM0_AXI_ARESETN(),
        .OM0_AXI_AWADDR(t_awaddr[APB_T]),
        .OM0_AXI_AWPROT(t_awprot[APB_T]),
        .OM0_AXI_AWVALID(t_awvalid[APB_T]),
        .OM0_AXI_AWREADY(t_awready[APB_T]),
        .OM0_AXI_WDATA(t_wdata[APB_T]),
        .OM0_AXI_WSTRB(t_wstrb[APB_T]),
        .OM0_AXI_WVALID(t_wvalid[APB_T]),
        .OM0_AXI_WREADY(t_wready[APB_T]),
        .OM0_AXI_BRESP(t_bresp[APB_T]),
        .OM0_AXI_BVALID(t_bvalid[APB_T]),
        .OM0_AXI_BREADY(t_bready[APB_T]),
        .OM0_AXI_ARADDR(t_araddr[APB_T]),
        .OM0_AXI_ARPROT(t_arprot[APB_T]),
        .OM0_AXI_ARVALID(t_arvalid[APB_T]),
        .OM0_AXI_ARREADY(t_arready[APB_T]),
        .OM0_AXI_RDATA(t_rdata[APB_T]),
        .OM0_AXI_RRESP(t_rresp[APB_T]),
        .OM0_AXI_RVALID(t_rvalid[APB_T]),
        .OM0_AXI_RREADY(t_rready[APB_T]),
        .OM1_AXI_ACLK(),
        .OM1_AXI_ARESETN(),
        .OM1_AXI_AWADDR(t_awaddr[CLINT_T]),
        .OM1_AXI_AWPROT(t_awprot[CLINT_T]),
        .OM1_AXI_AWVALID(t_awvalid[CLINT_T]),
        .OM1_AXI_AWREADY(t_awready[CLINT_T]),
        .OM1_AXI_WDATA(t_wdata[CLINT_T]),
        .OM1_AXI_WSTRB(t_wstrb[CLINT_T]),
        .OM1_AXI_WVALID(t_wvalid[CLINT_T]),
        .OM1_AXI_WREADY(t_wready[CLINT_T]),
        .OM1_AXI_BRESP(t_bresp[CLINT_T]),
        .OM1_AXI_BVALID(t_bvalid[CLINT_T]),
        .OM1_AXI_BREADY(t_bready[CLINT_T]),
        .OM1_AXI_ARADDR(t_araddr[CLINT_T]),
        .OM1_AXI_ARPROT(t_arprot[CLINT_T]),
        .OM1_AXI_ARVALID(t_arvalid[CLINT_T]),
        .OM1_AXI_ARREADY(t_arready[CLINT_T]),
        .OM1_AXI_RDATA(t_rdata[CLINT_T]),
        .OM1_AXI_RRESP(t_rresp[CLINT_T]),
        .OM1_AXI_RVALID(t_rvalid[CLINT_T]),
        .OM1_AXI_RREADY(t_rready[CLINT_T]),
        .OM2_AXI_ACLK(),
        .OM2_AXI_ARESETN(),
        .OM2_AXI_AWADDR(t_awaddr[PLIC_T]),
        .OM2_AXI_AWPROT(t_awprot[PLIC_T]),
        .OM2_AXI_AWVALID(t_awvalid[PLIC_T]),
        .OM2_AXI_AWREADY(t_awready[PLIC_T]),
        .OM2_AXI_WDATA(t_wdata[PLIC_T]),
        .OM2_AXI_WSTRB(t_wstrb[PLIC_T]),
        .OM2_AXI_WVALID(t_wvalid[PLIC_T]),
        .OM2_AXI_WREADY(t_wready[PLIC_T]),
        .OM2_AXI_BRESP(t_bresp[PLIC_T]),
        .OM2_AXI_BVALID(t_bvalid[PLIC_T]),
        .OM2_AXI_BREADY(t_bready[PLIC_T]),
        .OM2_AXI_ARADDR(t_araddr[PLIC_T]),
        .OM2_AXI_ARPROT(t_arprot[PLIC_T]),
        .OM2_AXI_ARVALID(t_arvalid[PLIC_T]),
        .OM2_AXI_ARREADY(t_arready[PLIC_T]),
        .OM2_AXI_RDATA(t_rdata[PLIC_T]),
        .OM2_AXI_RRESP(t_rresp[PLIC_T]),
        .OM2_AXI_RVALID(t_rvalid[PLIC_T]),
        .OM2_AXI_RREADY(t_rready[PLIC_T]),
        .IMEM_AXI_AWADDR(t_awaddr[IMEM_T]),
        .IMEM_AXI_AWPROT(t_awprot[IMEM_T]),
        .IMEM_AXI_AWVALID(t_awvalid[IMEM_T]),
        .IMEM_AXI_AWREADY(t_awready[IMEM_T]),
        .IMEM_AXI_WDATA(t_wdata[IMEM_T]),
        .IMEM_AXI_WSTRB(t_wstrb[IMEM_T]),
        .IMEM_AXI_WVALID(t_wvalid[IMEM_T]),
        .IMEM_AXI_WREADY(t_wready[IMEM_T]),
        .IMEM_AXI_BRESP(t_bresp[IMEM_T]),
        .IMEM_AXI_BVALID(t_bvalid[IMEM_T]),
        .IMEM_AXI_BREADY(t_bready[IMEM_T]),
        .IMEM_AXI_ARADDR(t_araddr[IMEM_T]),
        .IMEM_AXI_ARPROT(t_arprot[IMEM_T]),
        .IMEM_AXI_ARVALID(t_arvalid[IMEM_T]),
        .IMEM_AXI_ARREADY(t_arready[IMEM_T]),
        .IMEM_AXI_RDATA(t_rdata[IMEM_T]),
        .IMEM_AXI_RRESP(t_rresp[IMEM_T]),
        .IMEM_AXI_RVALID(t_rvalid[IMEM_T]),
        .IMEM_AXI_RREADY(t_rready[IMEM_T]),
        .IMEM_AXI_RDATA_RAW(t_rdata[IMEM_T]),
        .IMEM_AXI_RDATA_FIFO_HEAD(32'h0000_0000),
        .IMEM_AXI_RDATA_FIFO_NONEMPTY(1'b0),
        .DMEM_AXI_AWADDR(t_awaddr[DMEM_T]),
        .DMEM_AXI_AWPROT(t_awprot[DMEM_T]),
        .DMEM_AXI_AWVALID(t_awvalid[DMEM_T]),
        .DMEM_AXI_AWREADY(t_awready[DMEM_T]),
        .DMEM_AXI_WDATA(t_wdata[DMEM_T]),
        .DMEM_AXI_WSTRB(t_wstrb[DMEM_T]),
        .DMEM_AXI_WVALID(t_wvalid[DMEM_T]),
        .DMEM_AXI_WREADY(t_wready[DMEM_T]),
        .DMEM_AXI_BRESP(t_bresp[DMEM_T]),
        .DMEM_AXI_BVALID(t_bvalid[DMEM_T]),
        .DMEM_AXI_BREADY(t_bready[DMEM_T]),
        .DMEM_AXI_ARADDR(t_araddr[DMEM_T]),
        .DMEM_AXI_ARPROT(t_arprot[DMEM_T]),
        .DMEM_AXI_ARVALID(t_arvalid[DMEM_T]),
        .DMEM_AXI_ARREADY(t_arready[DMEM_T]),
        .DMEM_AXI_RDATA(t_rdata[DMEM_T]),
        .DMEM_AXI_RRESP(t_rresp[DMEM_T]),
        .DMEM_AXI_RVALID(t_rvalid[DMEM_T]),
        .DMEM_AXI_RREADY(t_rready[DMEM_T]),
        .DM_AXI_AWADDR(t_awaddr[DM_T]),
        .DM_AXI_AWPROT(t_awprot[DM_T]),
        .DM_AXI_AWVALID(t_awvalid[DM_T]),
        .DM_AXI_AWREADY(t_awready[DM_T]),
        .DM_AXI_WDATA(t_wdata[DM_T]),
        .DM_AXI_WSTRB(t_wstrb[DM_T]),
        .DM_AXI_WVALID(t_wvalid[DM_T]),
        .DM_AXI_WREADY(t_wready[DM_T]),
        .DM_AXI_BRESP(t_bresp[DM_T]),
        .DM_AXI_BVALID(t_bvalid[DM_T]),
        .DM_AXI_BREADY(t_bready[DM_T]),
        .DM_AXI_ARADDR(t_araddr[DM_T]),
        .DM_AXI_ARPROT(t_arprot[DM_T]),
        .DM_AXI_ARVALID(t_arvalid[DM_T]),
        .DM_AXI_ARREADY(t_arready[DM_T]),
        .DM_AXI_RDATA(t_rdata[DM_T]),
        .DM_AXI_RRESP(t_rresp[DM_T]),
        .DM_AXI_RVALID(t_rvalid[DM_T]),
        .DM_AXI_RREADY(t_rready[DM_T])
    );

    task automatic m0_read(
        input logic [31:0] addr,
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = addr;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            cycles = 0;
            while (!m0_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M0 ARREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 100) $fatal(1, "timeout waiting for M0 RVALID");
            end
            @(negedge clk);
            check32("M0 read data", expected_data, m0_rdata);
            check2("M0 read response", expected_resp, m0_rresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    task automatic m1_read(
        input logic [31:0] addr,
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            m1_araddr = addr;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            while (!m1_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M1 ARREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m1_arvalid = 1'b0;
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M1 RVALID");
            end
            @(negedge clk);
            check32("M1 read data", expected_data, m1_rdata);
            check2("M1 read response", expected_resp, m1_rresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
        end
    endtask

    task automatic m0_issue(input logic [31:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = addr;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            cycles = 0;
            while (!m0_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 100) $fatal(1, "timeout issuing buffered M0 read");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
        end
    endtask

    task automatic m0_drain(input logic [31:0] expected_data);
        int cycles;
        begin
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 160) $fatal(1, "timeout draining buffered M0 read");
            end
            @(negedge clk);
            check32("M0 buffered read data", expected_data, m0_rdata);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    task automatic m1_write(
        input logic [31:0] addr,
        input logic [31:0] data,
        input logic w_first,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            if (w_first) begin
                @(negedge clk);
                m1_wdata = data;
                m1_wstrb = 4'hf;
                m1_wvalid = 1'b1;
                cycles = 0;
                while (!m1_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 WREADY addr=%08x", addr);
                end
                @(posedge clk);
                @(negedge clk);
                m1_wvalid = 1'b0;
            end
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            while (!m1_awready) begin
                @(posedge clk);
                cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 AWREADY addr=%08x", addr);
            end
            @(posedge clk);
            @(negedge clk);
            m1_awvalid = 1'b0;
            if (!w_first) begin
                m1_wdata = data;
                m1_wstrb = 4'hf;
                m1_wvalid = 1'b1;
                cycles = 0;
                while (!m1_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 WREADY addr=%08x", addr);
                end
                @(posedge clk);
                @(negedge clk);
                m1_wvalid = 1'b0;
            end
            cycles = 0;
            while (!m1_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M1 BVALID");
            end
            @(negedge clk);
            check2("M1 write response", expected_resp, m1_bresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b0;
        end
    endtask

    task automatic m1_issue_read(input logic [31:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m1_araddr = addr;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            while (!m1_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 read");
            end
            @(posedge clk);
            @(negedge clk);
            m1_arvalid = 1'b0;
        end
    endtask

    task automatic m1_drain_read(input logic [31:0] expected_data);
        int cycles;
        begin
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout draining direct M1 read");
            end
            @(negedge clk);
            check32("direct M1 read data", expected_data, m1_rdata);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
        end
    endtask

    task automatic m1_issue_write(
        input logic [31:0] addr,
        input logic [31:0] data
    );
        int cycles;
        begin
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            while (!m1_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 AW");
            end
            @(posedge clk);
            @(negedge clk);
            m1_awvalid = 1'b0;
            m1_wdata = data;
            m1_wstrb = 4'hf;
            m1_wvalid = 1'b1;
            cycles = 0;
            while (!m1_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 W");
            end
            @(posedge clk);
            @(negedge clk);
            m1_wvalid = 1'b0;
        end
    endtask

    task automatic m1_drain_write(input logic [1:0] expected_resp);
        int cycles;
        begin
            cycles = 0;
            while (!m1_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout draining direct M1 write");
            end
            @(negedge clk);
            check2("direct M1 write response", expected_resp, m1_bresp);
            m1_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b0;
        end
    endtask

    task automatic m1_issue_aw_only(input logic [31:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            while (!m1_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct AW-only request");
            end
            @(posedge clk);
            @(negedge clk);
            m1_awvalid = 1'b0;
        end
    endtask

    task automatic direct_multi_target_sequences;
        begin
            // The unbuffered transport permits requests from distinct targets
            // to be active together.  Drain the two responses in the selected
            // order, then retain two AW beats to cover write-owner retention.
            m1_issue_read(DM_BASE + 32'h0040);
            m1_issue_read(APB_BASE + 32'h0040);
            m1_drain_read(target_tag(DM_T) ^ (DM_BASE + 32'h0040));
            m1_drain_read(target_tag(APB_T) ^ (APB_BASE + 32'h0040));

            m1_issue_write(CLINT_BASE + 32'h0040, 32'hc1e0_0040);
            m1_issue_write(PLIC_BASE + 32'h0040, 32'hf11c_0040);
            m1_drain_write(2'b00);
            m1_drain_write(2'b00);

            m1_issue_aw_only(DMEM_BASE + 32'h0040);
            m1_issue_aw_only(PLIC_BASE + 32'h0044);
            repeat (2) @(posedge clk);
        end
    endtask

    task automatic m0_m1_imem_contention;
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = IMEM_BASE + 32'h40;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            m1_araddr = IMEM_BASE + 32'h44;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            while (!(m0_arready && m1_arready)) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout accepting IMEM contention");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
            m1_arvalid = 1'b0;
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for priority M1 response");
            end
            @(negedge clk);
            check32("M1 wins simultaneous IMEM read", target_tag(IMEM_T) ^
                    (IMEM_BASE + 32'h44), m1_rdata);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for deferred M0 response");
            end
            @(negedge clk);
            check32("M0 receives deferred IMEM read", target_tag(IMEM_T) ^
                    (IMEM_BASE + 32'h40), m0_rdata);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        m0_araddr = '0;
        m0_arprot = '0;
        m0_arvalid = 1'b0;
        m0_rready = 1'b0;
        m1_awaddr = '0;
        m1_awprot = '0;
        m1_awvalid = 1'b0;
        m1_wdata = '0;
        m1_wstrb = '0;
        m1_wvalid = 1'b0;
        m1_bready = 1'b0;
        m1_araddr = '0;
        m1_arprot = '0;
        m1_arvalid = 1'b0;
        m1_rready = 1'b0;
        t_error_read = '0;
        t_error_write = '0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        m0_read(IMEM_BASE + 32'h0004, target_tag(IMEM_T) ^
                (IMEM_BASE + 32'h0004), 2'b00);
        m1_read(DMEM_BASE + 32'h0008, target_tag(DMEM_T) ^
                (DMEM_BASE + 32'h0008), 2'b00);
        check32("DMEM cache miss count", 32'd1, t_ar_count[DMEM_T]);
        m1_read(DMEM_BASE + 32'h0008, target_tag(DMEM_T) ^
                (DMEM_BASE + 32'h0008), 2'b00);
        if (BUFFERED_CONFIG) begin
            check32("DMEM cache hit count", 32'd1, t_ar_count[DMEM_T]);
        end else begin
            check32("DMEM direct read count", 32'd2, t_ar_count[DMEM_T]);
        end
        m1_read(DM_BASE + 32'h0004, target_tag(DM_T) ^
                (DM_BASE + 32'h0004), 2'b00);
        m1_read(APB_BASE + 32'h0020, target_tag(APB_T) ^
                (APB_BASE + 32'h0020), 2'b00);
        m1_read(CLINT_BASE + 32'h0004, target_tag(CLINT_T) ^
                (CLINT_BASE + 32'h0004), 2'b00);
        t_error_read[PLIC_T] = 1'b1;
        m1_read(PLIC_BASE + 32'h0004, target_tag(PLIC_T) ^
                (PLIC_BASE + 32'h0004), 2'b10);
        t_error_read[PLIC_T] = 1'b0;

        m1_write(IMEM_BASE + 32'h0008, 32'h1111_0001, 1'b0, 2'b00);
        m1_write(DMEM_BASE + 32'h0010, 32'h2222_0002, BUFFERED_CONFIG, 2'b00);
        m1_write(DM_BASE + 32'h0008, 32'h3333_0003, 1'b0, 2'b00);
        m1_write(APB_BASE + 32'h0024, 32'h4444_0004, BUFFERED_CONFIG, 2'b00);
        m1_write(CLINT_BASE + 32'h0008, 32'h5555_0005, 1'b0, 2'b00);
        t_error_write[PLIC_T] = 1'b1;
        m1_write(PLIC_BASE + 32'h0008, 32'h6666_0006, BUFFERED_CONFIG, 2'b10);
        t_error_write[PLIC_T] = 1'b0;

        m0_m1_imem_contention();

        // Fill both the ingress response storage and the fabric-side M0 FIFO,
        // then drain in order.  This covers the response buffering used when
        // instruction fetch is temporarily backpressured.
        m0_issue(IMEM_BASE + 32'h0080);
        m0_issue(IMEM_BASE + 32'h0084);
        m0_issue(IMEM_BASE + 32'h0088);
        m0_issue(IMEM_BASE + 32'h008c);
        repeat (4) @(posedge clk);
        m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0080));
        m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0084));
        m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0088));
        m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h008c));

        check32("IMEM reads", 32'd7, t_ar_count[IMEM_T]);
        check32("DMEM reads", BUFFERED_CONFIG ? 32'd1 : 32'd2,
                t_ar_count[DMEM_T]);
        check32("DM reads", 32'd1, t_ar_count[DM_T]);
        check32("APB reads", 32'd1, t_ar_count[APB_T]);
        check32("CLINT reads", 32'd1, t_ar_count[CLINT_T]);
        check32("PLIC reads", 32'd1, t_ar_count[PLIC_T]);
        for (int target = 0; target < TARGETS; target++) begin
            check32("target AW count", 32'd1, t_aw_count[target]);
            check32("target W count", 32'd1, t_w_count[target]);
        end

        if (!BUFFERED_CONFIG) begin
            direct_multi_target_sequences();
        end

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=axi_interconnect pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("COV_CASE_PASS module=axi_interconnect pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=axi_interconnect");
    end
endmodule
