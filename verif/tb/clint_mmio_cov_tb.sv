`timescale 1ns/1ps

`include "defines.svh"

// Direct AXI-Lite coverage for the CLINT register bank and its core-facing
// exception/interrupt state machine.  The standalone 64-bit instance covers
// the high-word lanes; the clint instance exercises the product 32-bit port.
module clint_mmio_cov_tb;
    logic clk = 1'b0;
    logic rst_n;

    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    // Standalone 64-bit CLINT-SWI AXI-Lite port.
    logic [15:0] swi64_awaddr;
    logic [2:0]  swi64_awprot;
    logic        swi64_awvalid;
    wire         swi64_awready;
    logic [63:0] swi64_wdata;
    logic [7:0]  swi64_wstrb;
    logic        swi64_wvalid;
    wire         swi64_wready;
    wire [1:0]   swi64_bresp;
    wire         swi64_bvalid;
    logic        swi64_bready;
    logic [15:0] swi64_araddr;
    logic [2:0]  swi64_arprot;
    logic        swi64_arvalid;
    wire         swi64_arready;
    wire [63:0]  swi64_rdata;
    wire [1:0]   swi64_rresp;
    wire         swi64_rvalid;
    logic        swi64_rready;
    wire         swi64_timer_irq;
    wire         swi64_soft_irq;

    clint_swi #(
        .C_S_AXI_DATA_WIDTH(64),
        .C_S_AXI_ADDR_WIDTH(16)
    ) u_swi64 (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR (swi64_awaddr),
        .S_AXI_AWPROT (swi64_awprot),
        .S_AXI_AWVALID(swi64_awvalid),
        .S_AXI_AWREADY(swi64_awready),
        .S_AXI_WDATA  (swi64_wdata),
        .S_AXI_WSTRB  (swi64_wstrb),
        .S_AXI_WVALID(swi64_wvalid),
        .S_AXI_WREADY(swi64_wready),
        .S_AXI_BRESP  (swi64_bresp),
        .S_AXI_BVALID (swi64_bvalid),
        .S_AXI_BREADY (swi64_bready),
        .S_AXI_ARADDR (swi64_araddr),
        .S_AXI_ARPROT (swi64_arprot),
        .S_AXI_ARVALID(swi64_arvalid),
        .S_AXI_ARREADY(swi64_arready),
        .S_AXI_RDATA  (swi64_rdata),
        .S_AXI_RRESP  (swi64_rresp),
        .S_AXI_RVALID (swi64_rvalid),
        .S_AXI_RREADY(swi64_rready),
        .timer_irq    (swi64_timer_irq),
        .soft_irq     (swi64_soft_irq)
    );

    // Full clint, including the product 32-bit CLINT-SWI instance.
    logic [`INST_ADDR_WIDTH-1:0] c_inst_addr;
    logic [`REG_DATA_WIDTH-1:0]  c_inst_data;
    logic                        c_inst_valid;
    logic                        c_jump_flag;
    logic [`INST_ADDR_WIDTH-1:0] c_jump_addr;
    logic                        c_atom_busy;
    logic                        c_ecall;
    logic                        c_ebreak;
    logic                        c_mret;
    logic                        c_illegal;
    logic                        c_misaligned_load;
    logic                        c_misaligned_store;
    logic                        c_misaligned_fetch;
    logic                        c_ext_irq;
    logic [`CU_BUS_WIDTH-1:0]    c_stall;
    logic [`REG_DATA_WIDTH-1:0]  c_csr_data;
    logic [`REG_DATA_WIDTH-1:0]  c_mtvec;
    logic [`REG_DATA_WIDTH-1:0]  c_mepc;
    logic [`REG_DATA_WIDTH-1:0]  c_mstatus;
    logic [`REG_DATA_WIDTH-1:0]  c_mie;
    logic                        c_exu_stall;
    wire                         c_we;
    wire [`BUS_ADDR_WIDTH-1:0]   c_waddr;
    wire [`BUS_ADDR_WIDTH-1:0]   c_raddr;
    wire [`REG_DATA_WIDTH-1:0]   c_data;
    wire [`INST_ADDR_WIDTH-1:0]  c_int_addr;
    wire                         c_int_jump;
    wire                         c_int_assert;

    logic [`CLINT_AXI_ADDR_WIDTH-1:0] c_awaddr;
    logic [2:0]                       c_awprot;
    logic                             c_awvalid;
    wire                              c_awready;
    logic [`CLINT_AXI_DATA_WIDTH-1:0] c_wdata;
    logic [(`CLINT_AXI_DATA_WIDTH/8)-1:0] c_wstrb;
    logic                             c_wvalid;
    wire                              c_wready;
    wire [1:0]                        c_bresp;
    wire                              c_bvalid;
    logic                             c_bready;
    logic [`CLINT_AXI_ADDR_WIDTH-1:0] c_araddr;
    logic [2:0]                       c_arprot;
    logic                             c_arvalid;
    wire                              c_arready;
    wire [`CLINT_AXI_DATA_WIDTH-1:0] c_rdata;
    wire [1:0]                        c_rresp;
    wire                              c_rvalid;
    logic                             c_rready;

    clint #(
        .PIPELINE_STAGES(`PIPELINE_STAGES)
    ) u_clint (
        .clk                 (clk),
        .rst_n               (rst_n),
        .inst_addr_i         (c_inst_addr),
        .inst_data_i         (c_inst_data),
        .inst_valid_i        (c_inst_valid),
        .jump_flag_i         (c_jump_flag),
        .jump_addr_i         (c_jump_addr),
        .atom_opt_busy_i     (c_atom_busy),
        .sys_op_ecall_i      (c_ecall),
        .sys_op_ebreak_i     (c_ebreak),
        .sys_op_mret_i       (c_mret),
        .illegal_inst_i      (c_illegal),
        .misaligned_load_i   (c_misaligned_load),
        .misaligned_store_i  (c_misaligned_store),
        .misaligned_fetch_i  (c_misaligned_fetch),
        .ext_int_req_i       (c_ext_irq),
        .stall_flag_i        (c_stall),
        .data_i              (c_csr_data),
        .csr_mtvec           (c_mtvec),
        .csr_mepc            (c_mepc),
        .csr_mstatus         (c_mstatus),
        .csr_mie             (c_mie),
        .exu_stall_i         (c_exu_stall),
        .we_o                (c_we),
        .waddr_o             (c_waddr),
        .raddr_o             (c_raddr),
        .data_o              (c_data),
        .int_addr_o          (c_int_addr),
        .int_jump_o          (c_int_jump),
        .int_assert_o        (c_int_assert),
        .S_AXI_ACLK          (clk),
        .S_AXI_ARESETN       (rst_n),
        .S_AXI_AWADDR        (c_awaddr),
        .S_AXI_AWPROT        (c_awprot),
        .S_AXI_AWVALID       (c_awvalid),
        .S_AXI_AWREADY       (c_awready),
        .S_AXI_WDATA         (c_wdata),
        .S_AXI_WSTRB         (c_wstrb),
        .S_AXI_WVALID        (c_wvalid),
        .S_AXI_WREADY        (c_wready),
        .S_AXI_BRESP         (c_bresp),
        .S_AXI_BVALID        (c_bvalid),
        .S_AXI_BREADY        (c_bready),
        .S_AXI_ARADDR        (c_araddr),
        .S_AXI_ARPROT        (c_arprot),
        .S_AXI_ARVALID       (c_arvalid),
        .S_AXI_ARREADY       (c_arready),
        .S_AXI_RDATA         (c_rdata),
        .S_AXI_RRESP         (c_rresp),
        .S_AXI_RVALID        (c_rvalid),
        .S_AXI_RREADY        (c_rready)
    );

    task automatic check64(
        input string name,
        input logic [63:0] expected,
        input logic [63:0] actual
    );
        if (actual === expected) begin
            pass_count++;
            $display("COV_PASS %s expected=%016x actual=%016x", name, expected, actual);
        end else begin
            fail_count++;
            $error("COV_FAIL %s expected=%016x actual=%016x", name, expected, actual);
        end
    endtask

    task automatic swi64_write(
        input logic [15:0] addr,
        input logic [63:0] data,
        input logic [7:0] strb
    );
        integer cycles;
        begin
            @(negedge clk);
            swi64_awaddr  = addr;
            swi64_awprot  = 3'b000;
            swi64_awvalid = 1'b1;
            cycles = 0;
            while (!swi64_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT-SWI64 AW timeout");
            end
            @(posedge clk);
            @(negedge clk);
            swi64_awvalid = 1'b0;
            swi64_wdata   = data;
            swi64_wstrb   = strb;
            swi64_wvalid  = 1'b1;
            cycles = 0;
            while (!swi64_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT-SWI64 W timeout");
            end
            @(posedge clk);
            @(negedge clk);
            swi64_wvalid = 1'b0;
            swi64_wstrb  = '0;
            cycles = 0;
            while (!swi64_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT-SWI64 B timeout");
            end
            #1;
            check32("clint_swi64 write response", 32'd0, {30'd0, swi64_bresp});
            @(negedge clk);
            swi64_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            swi64_bready = 1'b0;
        end
    endtask

    task automatic swi64_read(
        input logic [15:0] addr,
        output logic [63:0] data
    );
        integer cycles;
        begin
            @(negedge clk);
            swi64_araddr  = addr;
            swi64_arprot  = 3'b000;
            swi64_arvalid = 1'b1;
            cycles = 0;
            while (!swi64_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT-SWI64 AR timeout");
            end
            @(posedge clk);
            @(negedge clk);
            swi64_arvalid = 1'b0;
            cycles = 0;
            while (!swi64_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT-SWI64 R timeout");
            end
            #1;
            data = swi64_rdata;
            check32("clint_swi64 read response", 32'd0, {30'd0, swi64_rresp});
            @(negedge clk);
            swi64_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            swi64_rready = 1'b0;
        end
    endtask

    task automatic clint_axi_write(
        input logic [`CLINT_AXI_ADDR_WIDTH-1:0] addr,
        input logic [`CLINT_AXI_DATA_WIDTH-1:0] data,
        input logic [(`CLINT_AXI_DATA_WIDTH/8)-1:0] strb
    );
        integer cycles;
        begin
            @(negedge clk);
            c_awaddr  = addr;
            c_awprot  = 3'b000;
            c_awvalid = 1'b1;
            cycles = 0;
            while (!c_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT AW timeout");
            end
            @(posedge clk);
            @(negedge clk);
            c_awvalid = 1'b0;
            c_wdata   = data;
            c_wstrb   = strb;
            c_wvalid  = 1'b1;
            cycles = 0;
            while (!c_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT W timeout");
            end
            @(posedge clk);
            @(negedge clk);
            c_wvalid = 1'b0;
            c_wstrb  = '0;
            cycles = 0;
            while (!c_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT B timeout");
            end
            #1;
            check32("clint write response", 32'd0, {30'd0, c_bresp});
            @(negedge clk);
            c_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            c_bready = 1'b0;
        end
    endtask

    task automatic clint_axi_read(
        input logic [`CLINT_AXI_ADDR_WIDTH-1:0] addr,
        output logic [`CLINT_AXI_DATA_WIDTH-1:0] data
    );
        integer cycles;
        begin
            @(negedge clk);
            c_araddr  = addr;
            c_arprot  = 3'b000;
            c_arvalid = 1'b1;
            cycles = 0;
            while (!c_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT AR timeout");
            end
            @(posedge clk);
            @(negedge clk);
            c_arvalid = 1'b0;
            cycles = 0;
            while (!c_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "CLINT R timeout");
            end
            #1;
            data = c_rdata;
            check32("clint read response", 32'd0, {30'd0, c_rresp});
            @(negedge clk);
            c_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            c_rready = 1'b0;
        end
    endtask

    task automatic expect_trap(
        input string name,
        input logic [31:0] expected_cause,
        input logic expected_mtval,
        input logic [31:0] expected_mtval_data,
        input logic [31:0] expected_mepc,
        input logic [31:0] expected_redirect
    );
        integer cycle;
        logic seen_mepc;
        logic seen_mstatus;
        logic seen_mcause;
        logic seen_mtval;
        logic seen_redirect;
        logic [31:0] observed_mepc;
        logic [31:0] observed_mstatus;
        logic [31:0] observed_mcause;
        logic [31:0] observed_mtval;
        logic [31:0] observed_redirect;
        begin
            seen_mepc = 1'b0;
            seen_mstatus = 1'b0;
            seen_mcause = 1'b0;
            seen_mtval = 1'b0;
            seen_redirect = 1'b0;
            observed_mepc = '0;
            observed_mstatus = '0;
            observed_mcause = '0;
            observed_mtval = '0;
            observed_redirect = '0;
            for (cycle = 0; cycle < 12; cycle++) begin
                @(posedge clk);
                #1;
                if (c_we && (c_waddr[11:0] == `CSR_MEPC)) begin
                    seen_mepc = 1'b1;
                    observed_mepc = c_data;
                end
                if (c_we && (c_waddr[11:0] == `CSR_MSTATUS)) begin
                    seen_mstatus = 1'b1;
                    observed_mstatus = c_data;
                end
                if (c_we && (c_waddr[11:0] == `CSR_MTVAL)) begin
                    seen_mtval = 1'b1;
                    observed_mtval = c_data;
                end
                if (c_we && (c_waddr[11:0] == `CSR_MCAUSE)) begin
                    seen_mcause = 1'b1;
                    observed_mcause = c_data;
                end
                if (c_int_jump) begin
                    seen_redirect = 1'b1;
                    observed_redirect = c_int_addr;
                end
            end
            check_bit({name, " MEPC write"}, 1'b1, seen_mepc);
            check32({name, " MEPC"}, expected_mepc, observed_mepc);
            check_bit({name, " MSTATUS write"}, 1'b1, seen_mstatus);
            check32({name, " MSTATUS"}, 32'h0000_0080, observed_mstatus);
            check_bit({name, " MCAUSE write"}, 1'b1, seen_mcause);
            check32({name, " MCAUSE"}, expected_cause, observed_mcause);
            check_bit({name, " MTVAL write"}, expected_mtval, seen_mtval);
            if (expected_mtval) check32({name, " MTVAL"}, expected_mtval_data, observed_mtval);
            check_bit({name, " redirect"}, 1'b1, seen_redirect);
            check32({name, " redirect address"}, expected_redirect, observed_redirect);
        end
    endtask

    task automatic expect_mret;
        integer cycle;
        logic seen_mstatus;
        logic seen_redirect;
        logic [31:0] observed_mstatus;
        logic [31:0] observed_redirect;
        begin
            seen_mstatus = 1'b0;
            seen_redirect = 1'b0;
            observed_mstatus = '0;
            observed_redirect = '0;
            for (cycle = 0; cycle < 10; cycle++) begin
                @(posedge clk);
                #1;
                if (c_we && (c_waddr[11:0] == `CSR_MSTATUS)) begin
                    seen_mstatus = 1'b1;
                    observed_mstatus = c_data;
                end
                if (c_int_jump) begin
                    seen_redirect = 1'b1;
                    observed_redirect = c_int_addr;
                end
            end
            check_bit("clint mret MSTATUS write", 1'b1, seen_mstatus);
            check32("clint mret MSTATUS", 32'h0000_0088, observed_mstatus);
            check_bit("clint mret redirect", 1'b1, seen_redirect);
            check32("clint mret redirect address", c_mepc, observed_redirect);
        end
    endtask

    // These case defaults cannot be entered with a legal two-state AXI
    // transaction.  Inject X only to verify that their recovery assignments
    // restore the protocol engines before the test ends.
    task automatic recover_swi64_defaults;
        begin
            @(negedge clk);
            force u_swi64.state_write = 2'bxx;
            #1;
            check_bit("clint_swi64 write state injection", 1'b1,
                      u_swi64.state_write === 2'bxx);
            @(posedge clk);
            #0;
            release u_swi64.state_write;
            #1;
            check_bit("clint_swi64 write default clears AWREADY", 1'b0, swi64_awready);
            check_bit("clint_swi64 write default clears WREADY", 1'b0, swi64_wready);
            check_bit("clint_swi64 write default clears BVALID", 1'b0, swi64_bvalid);
            @(posedge clk);
            #1;
            check_bit("clint_swi64 write default recovers", 1'b1, swi64_awready);

            @(negedge clk);
            force u_swi64.state_read = 2'b01;
            #1;
            check_bit("clint_swi64 read state injection", 1'b1,
                      u_swi64.state_read === 2'b01);
            @(posedge clk);
            #1;
            check_bit("clint_swi64 read default clears RVALID", 1'b0, swi64_rvalid);
            release u_swi64.state_read;
            @(negedge clk);
            $deposit(u_swi64.state_read, 2'b00);
            @(posedge clk);
            #1;
            check_bit("clint_swi64 read default recovers", 1'b1, swi64_arready);

            // The nested reset-low arms are reachable only when the outer
            // four-state comparison takes its non-reset path.  Keep both
            // engines idle for one X-reset clock, then restore normal AXI
            // operation before continuing.
            @(negedge clk);
            force u_swi64.state_write = 2'b00;
            force u_swi64.state_read = 2'b00;
            force u_swi64.S_AXI_ARESETN = 1'bx;
            @(posedge clk);
            #1;
            check_bit("clint_swi64 X-reset write idle", 1'b1,
                      u_swi64.state_write == 2'b00);
            check_bit("clint_swi64 X-reset read idle", 1'b1,
                      u_swi64.state_read == 2'b00);
            release u_swi64.S_AXI_ARESETN;
            release u_swi64.state_write;
            release u_swi64.state_read;
            @(posedge clk);
            #1;
            check_bit("clint_swi64 X-reset write recovery", 1'b1, swi64_awready);
            check_bit("clint_swi64 X-reset read recovery", 1'b1, swi64_arready);
        end
    endtask

    task automatic recover_swi32_defaults;
        begin
            // The product-width CLINT-SWI has the same write-engine recovery
            // behavior as the 64-bit instance, but is intentionally exercised
            // through its own AXI port so the VDB retains this hierarchy.
            @(negedge clk);
            force u_clint.u_clint_swi.state_write = 2'bxx;
            @(posedge clk);
            #1;
            check_bit("clint_swi32 write default clears AWREADY", 1'b0, c_awready);
            check_bit("clint_swi32 write default clears WREADY", 1'b0, c_wready);
            check_bit("clint_swi32 write default clears BVALID", 1'b0, c_bvalid);
            release u_clint.u_clint_swi.state_write;
            @(negedge clk);
            $deposit(u_clint.u_clint_swi.state_write, 2'b00);
            @(posedge clk);
            #1;
            check_bit("clint_swi32 write default recovers", 1'b1, c_awready);

            // Hit the nested four-state reset paths locally without changing
            // the parent CLINT reset or architectural trap state.
            @(negedge clk);
            force u_clint.u_clint_swi.state_write = 2'b00;
            force u_clint.u_clint_swi.state_read = 2'b00;
            force u_clint.u_clint_swi.S_AXI_ARESETN = 1'bx;
            @(posedge clk);
            #1;
            check_bit("clint_swi32 X-reset write idle", 1'b1,
                      u_clint.u_clint_swi.state_write == 2'b00);
            check_bit("clint_swi32 X-reset read idle", 1'b1,
                      u_clint.u_clint_swi.state_read == 2'b00);
            release u_clint.u_clint_swi.S_AXI_ARESETN;
            release u_clint.u_clint_swi.state_write;
            release u_clint.u_clint_swi.state_read;
            @(posedge clk);
            #1;
            check_bit("clint_swi32 X-reset write recovery", 1'b1, c_awready);
            check_bit("clint_swi32 X-reset read recovery", 1'b1, c_arready);
        end
    endtask

    task automatic recover_clint_default;
        begin
            @(negedge clk);
            // VCS does not permit $deposit on a typedef-enum variable.  A
            // one-cycle invalid encoding exercises the same RTL default arm;
            // after release, the following clock applies its idle recovery.
            force u_clint.int_state = 7'b0000010;
            #1;
            check_bit("clint interrupt-state injection", 1'b1,
                      u_clint.int_state === 7'b0000010);
            @(posedge clk);
            #1;
            release u_clint.int_state;
            @(posedge clk);
            #1;
            check_bit("clint interrupt-state default recovers", 1'b1,
                      u_clint.int_state == 7'b0000001);
        end
    endtask

    logic [63:0] read64_data;
    logic [`CLINT_AXI_DATA_WIDTH-1:0] clint_read_data;

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 1'b0;

        swi64_awaddr = '0;
        swi64_awprot = '0;
        swi64_awvalid = 1'b0;
        swi64_wdata = '0;
        swi64_wstrb = '0;
        swi64_wvalid = 1'b0;
        swi64_bready = 1'b0;
        swi64_araddr = '0;
        swi64_arprot = '0;
        swi64_arvalid = 1'b0;
        swi64_rready = 1'b0;

        c_inst_addr = 32'h8000_0080;
        c_inst_data = 32'hdead_beef;
        c_inst_valid = 1'b0;
        c_jump_flag = 1'b0;
        c_jump_addr = 32'h8000_0140;
        c_atom_busy = 1'b0;
        c_ecall = 1'b0;
        c_ebreak = 1'b0;
        c_mret = 1'b0;
        c_illegal = 1'b0;
        c_misaligned_load = 1'b0;
        c_misaligned_store = 1'b0;
        c_misaligned_fetch = 1'b0;
        c_ext_irq = 1'b0;
        c_stall = '0;
        c_csr_data = '0;
        c_mtvec = 32'h0000_0100;
        c_mepc = 32'h8000_0044;
        c_mstatus = 32'h0000_0008;
        c_mie = (32'h1 << 11) | (32'h1 << 7) | (32'h1 << 3);
        c_exu_stall = 1'b0;
        c_awaddr = '0;
        c_awprot = '0;
        c_awvalid = 1'b0;
        c_wdata = '0;
        c_wstrb = '0;
        c_wvalid = 1'b0;
        c_bready = 1'b0;
        c_araddr = '0;
        c_arprot = '0;
        c_arvalid = 1'b0;
        c_rready = 1'b0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // 64-bit register access: low/high lanes, byte enables, and default read.
        swi64_write(`CLINT_MSIP_ADDR, 64'h0000_0000_0000_0001, 8'h01);
        swi64_read(`CLINT_MSIP_ADDR, read64_data);
        check64("clint_swi64 MSIP set", 64'h0000_0000_0000_0001, read64_data);
        check_bit("clint_swi64 soft irq asserted", 1'b1, swi64_soft_irq);
        swi64_write(`CLINT_MSIP_ADDR, 64'h0000_0000_0000_0000, 8'h00);
        swi64_read(`CLINT_MSIP_ADDR, read64_data);
        check64("clint_swi64 zero strobe retains MSIP", 64'h0000_0000_0000_0001, read64_data);
        swi64_write(`CLINT_MSIP_ADDR, 64'h0000_0000_0000_0000, 8'h01);
        swi64_read(`CLINT_MSIP_ADDR, read64_data);
        check64("clint_swi64 MSIP clear", 64'h0000_0000_0000_0000, read64_data);

        swi64_write(`CLINT_MTIMECMP_ADDR, 64'hffff_ffff_ffff_ffff, 8'hff);
        swi64_read(`CLINT_MTIMECMP_ADDR, read64_data);
        check64("clint_swi64 MTIMECMP low lane", 64'h0000_0000_ffff_ffff, read64_data);
        swi64_read(`CLINT_MTIMECMP_ADDR_H, read64_data);
        check64("clint_swi64 MTIMECMP high lane", 64'hffff_ffff_0000_0000, read64_data);
        swi64_write(`CLINT_MTIMECMP_ADDR_H, 64'hfeed_face_0000_0000, 8'hf0);
        swi64_read(`CLINT_MTIMECMP_ADDR_H, read64_data);
        check64("clint_swi64 MTIMECMP high-address write", 64'hfeed_face_0000_0000,
                read64_data);
        check_bit("clint_swi64 timer irq masked by max compare", 1'b0, swi64_timer_irq);
        swi64_write(`CLINT_MTIME_ADDR, 64'h1234_5678_0000_0010, 8'hff);
        swi64_read(`CLINT_MTIME_ADDR, read64_data);
        check_bit("clint_swi64 MTIME low word advances", 1'b1,
                  read64_data[31:0] >= 32'h0000_0010);
        swi64_read(`CLINT_MTIME_ADDR_H, read64_data);
        check64("clint_swi64 MTIME high word", 64'h1234_5678_0000_0000, read64_data);
        swi64_write(`CLINT_MTIME_ADDR_H, 64'h8765_4321_0000_0000, 8'hf0);
        swi64_read(`CLINT_MTIME_ADDR_H, read64_data);
        check64("clint_swi64 MTIME high word byte lane", 64'h8765_4321_0000_0000, read64_data);
        swi64_write(16'h2222, 64'hcaf0_0000_0000_0000, 8'hff);
        swi64_write(`CLINT_MTIMECMP_ADDR, 64'h0000_0000_0000_0000, 8'hff);
        repeat (2) @(posedge clk);
        check_bit("clint_swi64 timer irq asserted", 1'b1, swi64_timer_irq);
        swi64_read(16'h1234, read64_data);
        check64("clint_swi64 default read", 64'h0, read64_data);

        // Product-width CLINT-SWI: cover every architectural register word
        // and the default decoder through the integrated AXI-Lite port.
        clint_axi_read(`CLINT_MTIMECMP_ADDR, clint_read_data);
        check32("clint_swi32 MTIMECMP low reset", 32'hffff_ffff, clint_read_data);
        clint_axi_read(`CLINT_MTIMECMP_ADDR_H, clint_read_data);
        check32("clint_swi32 MTIMECMP high reset", 32'hffff_ffff, clint_read_data);
        clint_axi_write(`CLINT_MTIME_ADDR, 32'h1234_5678, 4'b1111);
        clint_axi_read(`CLINT_MTIME_ADDR, clint_read_data);
        check_bit("clint_swi32 MTIME low readable", 1'b1,
                  (^clint_read_data !== 1'bx));
        clint_axi_write(`CLINT_MTIME_ADDR_H, 32'h8765_4321, 4'b1111);
        clint_axi_read(`CLINT_MTIME_ADDR_H, clint_read_data);
        check_bit("clint_swi32 MTIME high readable", 1'b1,
                  (^clint_read_data !== 1'bx));
        clint_axi_write(16'h2222, 32'hcaf0_0000, 4'b1111);
        clint_axi_read(16'h1234, clint_read_data);
        check32("clint_swi32 default read", 32'h0, clint_read_data);

        // Exu stall must suppress a synchronous exception.
        @(negedge clk);
        c_inst_valid = 1'b1;
        c_ecall = 1'b1;
        c_exu_stall = 1'b1;
        @(posedge clk);
        #1;
        check_bit("clint stalled ecall does not assert", 1'b0, c_int_assert);
        @(negedge clk);
        c_ecall = 1'b0;
        c_inst_valid = 1'b0;
        c_exu_stall = 1'b0;

        // Ecall and ebreak follow the normal MEPC/MSTATUS/MCAUSE sequence.
        @(negedge clk);
        c_inst_valid = 1'b1;
        c_ecall = 1'b1;
        @(posedge clk);
        #1;
        check_bit("clint ecall pending", 1'b1, c_int_assert);
        @(negedge clk);
        c_ecall = 1'b0;
        c_inst_valid = 1'b0;
        expect_trap("clint ecall", 32'd11, 1'b0, 32'd0, 32'h8000_0080, 32'h0000_0100);

        @(negedge clk);
        c_inst_addr = 32'h8000_0084;
        c_inst_valid = 1'b1;
        c_ebreak = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_ebreak = 1'b0;
        c_inst_valid = 1'b0;
        expect_trap("clint ebreak", 32'd3, 1'b0, 32'd0, 32'h8000_0084, 32'h0000_0100);

        // Illegal and alignment faults cover MTVAL and the distinct causes.
        @(negedge clk);
        c_inst_addr = 32'h8000_0088;
        c_inst_data = 32'hfeed_c0de;
        c_inst_valid = 1'b1;
        c_illegal = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_illegal = 1'b0;
        c_inst_valid = 1'b0;
        expect_trap("clint illegal", 32'd2, 1'b1, 32'hfeed_c0de, 32'h8000_0088, 32'h0000_0100);

        @(negedge clk);
        c_inst_addr = 32'h8000_008c;
        c_inst_valid = 1'b1;
        c_misaligned_load = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_misaligned_load = 1'b0;
        c_inst_valid = 1'b0;
        expect_trap("clint misaligned load", 32'd4, 1'b1, 32'd0, 32'h8000_008c, 32'h0000_0100);

        @(negedge clk);
        c_inst_addr = 32'h8000_0090;
        c_inst_valid = 1'b1;
        c_misaligned_store = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_misaligned_store = 1'b0;
        c_inst_valid = 1'b0;
        expect_trap("clint misaligned store", 32'd6, 1'b1, 32'd0, 32'h8000_0090, 32'h0000_0100);

        @(negedge clk);
        c_inst_addr = 32'h8000_0094;
        c_misaligned_fetch = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_misaligned_fetch = 1'b0;
        expect_trap("clint misaligned fetch", 32'd0, 1'b1, 32'd0, 32'h8000_0094, 32'h0000_0100);

        // Atomically busy execution suppresses an external request until release.
        c_mtvec = 32'h0000_0101;
        @(negedge clk);
        c_inst_valid = 1'b1;
        c_atom_busy = 1'b1;
        c_ext_irq = 1'b1;
        @(posedge clk);
        #1;
        check_bit("clint busy external irq does not assert", 1'b0, c_int_assert);
        @(negedge clk);
        c_atom_busy = 1'b0;
        @(posedge clk);
        #1;
        check_bit("clint external irq pending", 1'b1, c_int_assert);
        @(negedge clk);
        c_inst_valid = 1'b0;
        expect_trap("clint external irq", 32'h8000_000b, 1'b0, 32'd0, 32'h8000_0098, 32'h0000_012c);
        c_ext_irq = 1'b0;
        c_mtvec = 32'h0000_0100;

        // Product AXI traffic raises software and timer interrupts through clint_swi.
        c_inst_addr = 32'h8000_0098;
        c_inst_valid = 1'b1;
        c_atom_busy = 1'b1;
        clint_axi_write(`CLINT_MSIP_ADDR, 32'h0000_0001, 4'b0001);
        @(negedge clk);
        c_atom_busy = 1'b0;
        @(posedge clk);
        #1;
        check_bit("clint software irq pending", 1'b1, c_int_assert);
        @(negedge clk);
        c_inst_valid = 1'b0;
        expect_trap("clint software irq", 32'h8000_0003, 1'b0, 32'd0, 32'h8000_009c, 32'h0000_0100);
        clint_axi_read(`CLINT_MSIP_ADDR, clint_read_data);
        check32("clint software IRQ register", 32'h0000_0001, clint_read_data);
        clint_axi_write(`CLINT_MSIP_ADDR, 32'h0000_0000, 4'b0001);

        c_inst_addr = 32'h8000_009c;
        c_inst_valid = 1'b1;
        c_atom_busy = 1'b1;
        clint_axi_write(`CLINT_MTIMECMP_ADDR, 32'h0000_0000, 4'b1111);
        clint_axi_write(`CLINT_MTIMECMP_ADDR_H, 32'h0000_0000, 4'b1111);
        @(negedge clk);
        c_atom_busy = 1'b0;
        @(posedge clk);
        #1;
        check_bit("clint timer irq pending", 1'b1, c_int_assert);
        @(negedge clk);
        c_inst_valid = 1'b0;
        expect_trap("clint timer irq", 32'h8000_0007, 1'b0, 32'd0, 32'h8000_00a0, 32'h0000_0100);
        clint_axi_write(`CLINT_MTIMECMP_ADDR, 32'hffff_ffff, 4'b1111);
        clint_axi_write(`CLINT_MTIMECMP_ADDR_H, 32'hffff_ffff, 4'b1111);

        // MRET restores MIE from MPIE and redirects to MEPC.
        c_mstatus = 32'h0000_0080;
        @(negedge clk);
        c_mret = 1'b1;
        @(posedge clk);
        @(negedge clk);
        c_mret = 1'b0;
        expect_mret();

        recover_swi64_defaults();
        recover_swi32_defaults();
        recover_clint_default();

        finish_case("clint_mmio");
    end

    initial begin
        #2ms;
        $fatal(1, "COV_CASE_TIMEOUT module=clint_mmio");
    end
endmodule
