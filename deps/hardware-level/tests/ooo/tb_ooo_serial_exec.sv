`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_serial_exec;
    reg clk=0, rst_n=0, start=0, pred=0, int_assert=0;
    always #5 clk=~clk;
    reg [31:0] inst, pc, rs1_data, rs2_data, csr_data;
    wire ready, busy, done;
    wire [4:0] rs1_arch, rs2_arch, done_arch;
    wire [31:0] csr_raddr, done_pc, done_inst, done_data;
    wire done_we, csr_we, jump, control_flow, ecall, ebreak, mret, illegal;
    wire ml, ms, mf, mem_busy;
    wire [31:0] csr_addr, csr_wdata, jump_addr, next_pc;

    wire [31:0] awaddr, wdata, araddr;
    wire [2:0] awprot, arprot;
    wire awvalid, wvalid, bready, arvalid, rready;
    wire [3:0] wstrb;
    reg awready=0, wready=0, bvalid=0, arready=0, rvalid=0;
    reg [31:0] rdata=0;

    ooo_serial_exec dut (
        .clk(clk), .rst_n(rst_n), .int_assert_i(int_assert),
        .start_i(start), .start_ready_o(ready), .inst_i(inst), .pc_i(pc),
        .pred_branch_i(pred), .rs1_data_i(rs1_data), .rs2_data_i(rs2_data),
        .rs1_arch_o(rs1_arch), .rs2_arch_o(rs2_arch),
        .csr_raddr_o(csr_raddr), .csr_rdata_i(csr_data),
        .busy_o(busy), .done_o(done), .done_pc_o(done_pc), .done_inst_o(done_inst),
        .done_reg_we_o(done_we), .done_reg_arch_o(done_arch),
        .done_reg_data_o(done_data), .done_csr_we_o(csr_we),
        .done_csr_addr_o(csr_addr), .done_csr_data_o(csr_wdata),
        .done_jump_o(jump), .done_jump_addr_o(jump_addr),
        .done_control_flow_o(control_flow), .done_next_pc_o(next_pc),
        .done_sys_ecall_o(ecall), .done_sys_ebreak_o(ebreak),
        .done_sys_mret_o(mret), .done_illegal_o(illegal),
        .done_misaligned_load_o(ml), .done_misaligned_store_o(ms),
        .done_misaligned_fetch_o(mf), .mem_busy_o(mem_busy),
        .M_AXI_AWADDR(awaddr), .M_AXI_AWPROT(awprot), .M_AXI_AWVALID(awvalid),
        .M_AXI_AWREADY(awready), .M_AXI_WDATA(wdata), .M_AXI_WSTRB(wstrb),
        .M_AXI_WVALID(wvalid), .M_AXI_WREADY(wready), .M_AXI_BRESP(2'b0),
        .M_AXI_BVALID(bvalid), .M_AXI_BREADY(bready), .M_AXI_ARADDR(araddr),
        .M_AXI_ARPROT(arprot), .M_AXI_ARVALID(arvalid), .M_AXI_ARREADY(arready),
        .M_AXI_RDATA(rdata), .M_AXI_RRESP(2'b0), .M_AXI_RVALID(rvalid),
        .M_AXI_RREADY(rready)
    );

    task tick;
        begin @(posedge clk); #1; end
    endtask

    task launch;
        input [31:0] new_pc;
        input [31:0] new_inst;
        input [31:0] new_rs1;
        input [31:0] new_rs2;
        input [31:0] new_csr;
        input new_pred;
        begin
            while (!ready) tick();
            pc=new_pc; inst=new_inst; rs1_data=new_rs1; rs2_data=new_rs2;
            csr_data=new_csr; pred=new_pred; start=1;
            tick();
            start=0;
        end
    endtask

    task wait_done;
        integer timeout;
        begin
            timeout=0;
            while (!done && timeout < 80) begin
                tick();
                timeout=timeout+1;
            end
            if (!done) $fatal(1, "serial execution timeout");
        end
    endtask

    initial begin
        inst=`INST_NOP; pc=0; rs1_data=0; rs2_data=0; csr_data=0;
        tick(); rst_n=1; tick();

        launch(32'h1000, 32'h022081b3, 6, 7, 0, 0); // mul x3,x1,x2
        if (rs1_arch != 1 || rs2_arch != 2) $fatal(1, "serial decode addresses failed");
        wait_done();
        if (!done_we || done_arch != 3 || done_data != 42)
            $fatal(1, "serialized multiply failed");
        tick();

        launch(32'h1004, 32'h0220c233, 20, 3, 0, 0); // div x4,x1,x2
        wait_done();
        if (!done_we || done_arch != 4 || done_data != 6)
            $fatal(1, "serialized divide failed");
        tick();

        launch(32'h2000, 32'h00208463, 5, 5, 0, 0); // beq x1,x2,+8
        if (!done || !jump || jump_addr != 32'h2008 || !control_flow ||
            next_pc != 32'h2008 || done_we)
            $fatal(1, "serialized branch correction failed");
        tick();

        launch(32'h3000, 32'h300092f3, 32'hdeadbeef, 0, 32'h12345678, 0);
        if (!done || !done_we || done_arch != 5 || done_data != 32'h12345678)
            $fatal(1, "serialized CSR register result failed");
        if (!csr_we || csr_addr != 32'h300 || csr_wdata != 32'hdeadbeef)
            $fatal(1, "serialized CSR write failed");
        tick();

        launch(32'h3800, 32'h0020a423, 32'h1000, 32'hdeadbeef, 0, 0);
        if (!awvalid || awaddr != 32'h1008 || !wvalid ||
            wdata != 32'hdeadbeef || wstrb != 4'hf)
            $fatal(1, "serialized store request failed");
        awready=1;
        tick();
        awready=0; wready=1;
        tick();
        wready=0; bvalid=1;
        tick();
        bvalid=0;
        if (!done || done_we)
            $fatal(1, "serialized store completion failed");
        tick();

        launch(32'h3900, 32'h0040a283, 32'h1000, 0, 0, 0);
        if (!arvalid || araddr != 32'h1004)
            $fatal(1, "serialized load request failed");
        arready=1;
        tick();
        arready=0; rdata=32'h87654321; rvalid=1;
        tick();
        rvalid=0;
        if (!done || !done_we || done_arch != 5 ||
            done_data != 32'h87654321)
            $fatal(1, "serialized load completion failed");
        tick();

        launch(32'h3904, 32'h0010a283, 32'h1000, 0, 0, 0);
        if (!arvalid || araddr != 32'h1000)
            $fatal(1, "misaligned load first address failed");
        arready=1;
        tick();
        arready=0; rdata=32'h44332211; rvalid=1;
        tick();
        rvalid=0;
        if (!arvalid || araddr != 32'h1004)
            $fatal(1, "misaligned load second address failed");
        arready=1;
        tick();
        arready=0; rdata=32'h88776655; rvalid=1;
        tick();
        rvalid=0;
        if (!done || !done_we || done_arch != 5 ||
            done_data != 32'h55443322 || ml)
            $fatal(1, "misaligned load completion failed");
        tick();

        launch(32'h3908, 32'h0020a0a3, 32'h1000, 32'hdeadbeef, 0, 0);
        if (!awvalid || awaddr != 32'h1000 || !wvalid ||
            wdata != 32'hadbeef00 || wstrb != 4'he)
            $fatal(1, "misaligned store first request failed");
        awready=1; wready=1;
        tick();
        awready=0; wready=0; bvalid=1;
        tick();
        bvalid=0;
        if (!awvalid || awaddr != 32'h1004 || !wvalid ||
            wdata != 32'h000000de || wstrb != 4'h1)
            $fatal(1, "misaligned store second request failed");
        awready=1; wready=1;
        tick();
        awready=0; wready=0; bvalid=1;
        tick();
        bvalid=0;
        if (!done || done_we || ms)
            $fatal(1, "misaligned store completion failed");
        tick();

        launch(32'h4000, 32'h0080036f, 0, 0, 0, 0); // jal x6,+8, predicted by IFU
        if (!done || !done_we || done_arch != 6 || done_data != 32'h4004 ||
            jump || !control_flow || next_pc != 32'h4008)
            $fatal(1, "serialized JAL link failed");
        tick();

        launch(32'h5000, `INST_ECALL, 0, 0, 0, 0);
        if (!done || !ecall || ebreak || mret || illegal)
            $fatal(1, "serialized system operation failed");

        $display("tb_ooo_serial_exec: PASS");
        $finish;
    end
endmodule
