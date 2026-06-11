`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_hybrid_pipeline;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg input_valid;
    reg [31:0] input_inst;
    reg [31:0] input_pc;
    reg input_pred;
    reg input_valid1;
    reg [31:0] input_inst1;
    reg [31:0] input_pc1;
    reg input_pred1;
    wire input_ready;

    wire [31:0] csr_raddr;
    wire csr_we;
    wire [31:0] csr_waddr;
    wire [31:0] csr_wdata;
    wire redirect;
    wire [31:0] redirect_pc;
    wire event_valid;
    wire [31:0] event_pc;
    wire [31:0] event_inst;
    wire event_control_flow;
    wire [31:0] event_next_pc;
    wire event_ecall, event_ebreak, event_mret, event_illegal;
    wire event_ml, event_ms, event_mf;
    wire [1:0] retire_count;
    wire rv0, rv1, rwe0, rwe1;
    wire [31:0] rpc0, rpc1, rd0, rd1;
    wire [4:0] ra0, ra1;
    wire backend_empty, busy, mem_busy;

    wire [31:0] awaddr, wdata, araddr;
    wire [2:0] awprot, arprot;
    wire awvalid, wvalid, bready, arvalid, rready;
    wire [3:0] wstrb;
    reg awready = 0;
    reg wready = 0;
    reg bvalid = 0;
    reg arready = 0;
    reg [31:0] rdata = 0;
    reg rvalid = 0;

    ooo_hybrid_pipeline dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .input_valid0_i(input_valid), .input_inst0_i(input_inst),
        .input_pc0_i(input_pc), .input_pred_branch0_i(input_pred),
        .input_valid1_i(input_valid1), .input_inst1_i(input_inst1),
        .input_pc1_i(input_pc1), .input_pred_branch1_i(input_pred1),
        .input_ready_o(input_ready),
        .csr_raddr_o(csr_raddr), .csr_rdata_i(32'h00001234),
        .csr_we_o(csr_we), .csr_waddr_o(csr_waddr), .csr_wdata_o(csr_wdata),
        .redirect_valid_o(redirect), .redirect_pc_o(redirect_pc),
        .event_valid_o(event_valid), .event_pc_o(event_pc),
        .event_inst_o(event_inst), .event_control_flow_o(event_control_flow),
        .event_next_pc_o(event_next_pc), .event_sys_ecall_o(event_ecall),
        .event_sys_ebreak_o(event_ebreak), .event_sys_mret_o(event_mret),
        .event_illegal_o(event_illegal), .event_misaligned_load_o(event_ml),
        .event_misaligned_store_o(event_ms),
        .event_misaligned_fetch_o(event_mf), .retire_count_o(retire_count),
        .retire_valid0_o(rv0), .retire_pc0_o(rpc0), .retire_we0_o(rwe0),
        .retire_arch0_o(ra0), .retire_data0_o(rd0),
        .retire_valid1_o(rv1), .retire_pc1_o(rpc1), .retire_we1_o(rwe1),
        .retire_arch1_o(ra1), .retire_data1_o(rd1),
        .backend_empty_o(backend_empty), .busy_o(busy), .mem_busy_o(mem_busy),
        .M_AXI_AWADDR(awaddr), .M_AXI_AWPROT(awprot),
        .M_AXI_AWVALID(awvalid), .M_AXI_AWREADY(awready),
        .M_AXI_WDATA(wdata), .M_AXI_WSTRB(wstrb), .M_AXI_WVALID(wvalid),
        .M_AXI_WREADY(wready), .M_AXI_BRESP(2'b0), .M_AXI_BVALID(bvalid),
        .M_AXI_BREADY(bready), .M_AXI_ARADDR(araddr),
        .M_AXI_ARPROT(arprot), .M_AXI_ARVALID(arvalid),
        .M_AXI_ARREADY(arready), .M_AXI_RDATA(rdata), .M_AXI_RRESP(2'b0),
        .M_AXI_RVALID(rvalid), .M_AXI_RREADY(rready)
    );

    reg saw_dual_retire = 0;
    reg saw_mul = 0;
    reg saw_x4 = 0;
    reg saw_csr = 0;
    reg saw_x8 = 0;
    reg saw_redirect = 0;
    reg saw_target = 0;
    reg saw_load = 0;
    reg saw_load_dependent = 0;
    reg saw_load_bypass = 0;
    reg saw_store_bypass = 0;
    reg saw_store_retire = 0;
    reg saw_post_store_load = 0;

    always @(posedge clk) begin
        #1;
        if (rst_n) begin
            if (rv0 && rv1) saw_dual_retire = 1;
            if ((rv0 && rpc0 == 32'h1008) || (rv1 && rpc1 == 32'h1008))
                saw_mul = 1;
            if (rv0 && rwe0 && ra0 == 4 && rd0 == 43) saw_x4 = 1;
            if (rv1 && rwe1 && ra1 == 4 && rd1 == 43) saw_x4 = 1;
            if (csr_we && csr_waddr == 32'h300 && csr_wdata == 43)
                saw_csr = 1;
            if (rv0 && rwe0 && ra0 == 8 && rd0 == 32'h00001235)
                saw_x8 = 1;
            if (rv1 && rwe1 && ra1 == 8 && rd1 == 32'h00001235)
                saw_x8 = 1;
            if (redirect && redirect_pc == 32'h1020 &&
                event_control_flow && event_next_pc == 32'h1020)
                saw_redirect = 1;
            if ((rv0 && rpc0 == 32'h101c) || (rv1 && rpc1 == 32'h101c))
                $fatal(1, "wrong-path instruction retired");
            if (rv0 && rwe0 && ra0 == 9 && rd0 == 9) saw_target = 1;
            if (rv1 && rwe1 && ra1 == 9 && rd1 == 9) saw_target = 1;
            if (rv0 && rwe0 && ra0 == 11 && rd0 == 32'h12345678)
                saw_load = 1;
            if (rv1 && rwe1 && ra1 == 11 && rd1 == 32'h12345678)
                saw_load = 1;
            if (rv0 && rwe0 && ra0 == 13 && rd0 == 32'h12345679)
                saw_load_dependent = 1;
            if (rv1 && rwe1 && ra1 == 13 && rd1 == 32'h12345679)
                saw_load_dependent = 1;
            if (mem_busy &&
                ((dut.complete_valid0 && dut.complete_pc0 == 32'h1038) ||
                 (dut.complete_valid1 && dut.complete_pc1 == 32'h1038)))
                saw_load_bypass = 1;
            if ((dut.complete_valid0 && dut.complete_pc0 == 32'h1044) ||
                (dut.complete_valid1 && dut.complete_pc1 == 32'h1044))
                saw_store_bypass = 1;
            if ((rv0 && rpc0 == 32'h1040) || (rv1 && rpc1 == 32'h1040))
                saw_store_retire = 1;
            if (rv0 && rwe0 && ra0 == 15 && rd0 == 32'hfeedbeef)
                saw_post_store_load = 1;
            if (rv1 && rwe1 && ra1 == 15 && rd1 == 32'hfeedbeef)
                saw_post_store_load = 1;
            if (retire_count > 2)
                $fatal(1, "retire count exceeded dual-commit width");
            if (event_ecall || event_ebreak || event_mret || event_illegal ||
                event_ml || event_ms || event_mf)
                $fatal(1, "unexpected serial exception");
        end
    end

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task send_inst;
        input [31:0] pc;
        input [31:0] inst;
        input pred;
        begin
            input_pc = pc;
            input_inst = inst;
            input_pred = pred;
            input_valid = 1;
            input_valid1 = 0;
            while (!input_ready) tick();
            tick();
            input_valid = 0;
        end
    endtask

    task send_pair;
        input [31:0] pc0;
        input [31:0] inst0;
        input [31:0] pc1;
        input [31:0] inst1;
        begin
            input_pc = pc0;
            input_inst = inst0;
            input_pred = 0;
            input_valid = 1;
            input_pc1 = pc1;
            input_inst1 = inst1;
            input_pred1 = 0;
            input_valid1 = 1;
            while (!input_ready) tick();
            tick();
            input_valid = 0;
            input_valid1 = 0;
        end
    endtask

    integer timeout;
    initial begin
        input_valid = 0;
        input_inst = `INST_NOP;
        input_pc = 0;
        input_pred = 0;
        input_valid1 = 0;
        input_inst1 = `INST_NOP;
        input_pc1 = 0;
        input_pred1 = 0;
        tick();
        rst_n = 1;
        tick();

        send_pair(32'h1000, 32'h00600093,       // addi x1,x0,6
                  32'h1004, 32'h00700113);      // addi x2,x0,7
        send_inst(32'h1008, 32'h022081b3, 0); // mul x3,x1,x2
        send_inst(32'h100c, 32'h00118213, 0); // addi x4,x3,1
        send_inst(32'h1010, 32'h300213f3, 0); // csrrw x7,mstatus,x4
        send_inst(32'h1014, 32'h00138413, 0); // addi x8,x7,1
        send_inst(32'h1018, 32'h00840463, 0); // beq x8,x8,+8

        // Keep one wrong-path instruction available while the branch drains.
        input_pc = 32'h101c;
        input_inst = 32'h06300493; // addi x9,x0,99
        input_pred = 0;
        input_valid = 1;
        while (!input_ready && !redirect) tick();
        if (!redirect) tick();
        input_valid = 0;

        timeout = 0;
        while (!saw_redirect && timeout < 160) begin
            tick();
            timeout = timeout + 1;
        end
        if (!saw_redirect) $fatal(1, "branch redirect timeout");

        send_inst(32'h1020, 32'h00900493, 0); // addi x9,x0,9
        send_inst(32'h1024, `INST_NOP, 0);

        timeout = 0;
        while ((!saw_target || busy) && timeout < 160) begin
            tick();
            timeout = timeout + 1;
        end

        if (!saw_dual_retire) $fatal(1, "continuous fetch never formed dual retirement");
        if (!saw_mul) $fatal(1, "serialized multiply did not retire");
        if (!saw_x4) $fatal(1, "multiply result was not synchronized to dependent ALU");
        if (!saw_csr) $fatal(1, "serialized CSR write did not commit");
        if (!saw_x8) $fatal(1, "CSR register result was not synchronized");
        if (!saw_target) $fatal(1, "redirect target did not retire");
        if (busy || !backend_empty) $fatal(1, "hybrid pipeline did not drain");

        send_inst(32'h1030, 32'h10000513, 0); // addi x10,x0,0x100
        timeout = 0;
        while (busy && timeout < 40) begin
            tick();
            timeout = timeout + 1;
        end
        send_pair(32'h1034, 32'h00052583,      // lw x11,0(x10)
                  32'h1038, 32'h00c00613);     // addi x12,x0,12
        send_inst(32'h103c, 32'h00158693, 0); // addi x13,x11,1
        timeout = 0;
        while (!arvalid && timeout < 40) begin
            tick();
            timeout = timeout + 1;
        end
        if (!arvalid || araddr != 32'h100)
            $fatal(1, "OoO load request mismatch");
        repeat (3) tick();
        if (!saw_load_bypass)
            $fatal(1, "younger independent ALU did not bypass waiting load");
        arready = 1;
        rvalid = 1;
        rdata = 32'h12345678;
        tick();
        arready = 0;
        rvalid = 0;
        timeout = 0;
        while ((!saw_load_dependent || busy) && timeout < 80) begin
            tick();
            timeout = timeout + 1;
        end
        if (!saw_load) $fatal(1, "OoO load did not retire");
        if (!saw_load_dependent)
            $fatal(1, "OoO load result did not wake dependent ALU");
        if (busy || !backend_empty) $fatal(1, "OoO load window did not drain");

        send_pair(32'h1040, 32'h00c52023,      // sw x12,0(x10)
                  32'h1044, 32'h00e00713);     // addi x14,x0,14
        send_inst(32'h1048, 32'h00052783, 0); // lw x15,0(x10)
        timeout = 0;
        while (!awvalid && timeout < 40) begin
            tick();
            timeout = timeout + 1;
        end
        if (!awvalid || !wvalid || awaddr != 32'h100 ||
            wdata != 32'h0000000c || wstrb != 4'hf)
            $fatal(1, "OoO store request mismatch");
        repeat (3) begin
            tick();
            if (arvalid)
                $fatal(1, "younger load bypassed uncommitted store");
        end
        if (!saw_store_bypass)
            $fatal(1, "younger independent ALU did not bypass waiting store");

        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        tick();
        if (!saw_store_retire)
            $fatal(1, "store did not retire into write-response buffer");
        if (arvalid)
            $fatal(1, "younger load issued before store write response");
        bvalid = 1;
        tick();
        bvalid = 0;
        timeout = 0;
        while (!arvalid && timeout < 40) begin
            tick();
            timeout = timeout + 1;
        end
        if (!arvalid || araddr != 32'h100)
            $fatal(1, "younger load did not issue after store commit");
        arready = 1;
        rvalid = 1;
        rdata = 32'hfeedbeef;
        tick();
        arready = 0;
        rvalid = 0;
        timeout = 0;
        while ((!saw_post_store_load || busy) && timeout < 80) begin
            tick();
            timeout = timeout + 1;
        end
        if (!saw_post_store_load)
            $fatal(1, "post-store load did not retire");
        if (busy || !backend_empty)
            $fatal(1, "OoO store window did not drain");

        $display("tb_ooo_hybrid_pipeline: PASS");
        $finish;
    end
endmodule
