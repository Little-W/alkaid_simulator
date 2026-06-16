`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_int_backend;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    reg sync_valid = 0;
    reg [4:0] sync_arch = 0;
    reg [31:0] sync_data = 0;
    wire sync_ready;
    always #5 clk = ~clk;

    reg v0, v1;
    reg [31:0] pc0, pc1;
    reg [4:0] s1a0, s2a0, da0, s1a1, s2a1, da1;
    reg s1u0, s2u0, dwe0, s1u1, s2u1, dwe1;
    reg [31:0] imm0, imm1;
    reg op1pc0, op2imm0, op1pc1, op2imm1;
    reg [`ALU_OP_WIDTH-1:0] aluop0, aluop1;
    reg [3:0] mulop0, mulop1;
    reg [4:0] loadop0, loadop1;
    reg [2:0] storeop0, storeop1;
    reg [5:0] branchop0, branchop1;
    reg control_flow0, control_flow1;
    reg [31:0] next_pc0, next_pc1;
    wire ready;
    wire cv0, cv1;
    wire [31:0] cpc0, cpc1;
    wire rv0, rv1, rwe0, rwe1;
    wire rcf0, rcf1;
    wire rmp0, rmp1;
    wire [31:0] rpc0, rpc1, rd0, rd1;
    wire [31:0] rnpc0, rnpc1;
    wire [4:0] ra0, ra1;
    wire empty;
    wire [`OOO_ROB_INDEX_WIDTH:0] count;
    wire store_pending;
    wire [31:0] awaddr, wdata;
    wire [3:0] wstrb;
    wire awvalid, wvalid, bready;
    wire [31:0] araddr;
    wire arvalid, rready;
    reg bvalid = 0;
    reg check_first_window = 0;
    integer first_retire_seen = 0;

    ooo_int_backend dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .sync_valid_i(sync_valid), .sync_arch_i(sync_arch),
        .sync_data_i(sync_data), .sync_ready_o(sync_ready),
        .dispatch_valid0_i(v0), .dispatch_pc0_i(pc0),
        .dispatch_src1_arch0_i(s1a0), .dispatch_src2_arch0_i(s2a0),
        .dispatch_src1_used0_i(s1u0), .dispatch_src2_used0_i(s2u0),
        .dispatch_dst_arch0_i(da0), .dispatch_dst_we0_i(dwe0),
        .dispatch_imm0_i(imm0), .dispatch_op1_pc0_i(op1pc0),
        .dispatch_op2_imm0_i(op2imm0), .dispatch_alu_op0_i(aluop0),
        .dispatch_mul_op0_i(mulop0),
        .dispatch_load_op0_i(loadop0),
        .dispatch_store_op0_i(storeop0),
        .dispatch_branch_op0_i(branchop0),
        .dispatch_control_flow0_i(control_flow0),
        .dispatch_next_pc0_i(next_pc0),
        .dispatch_valid1_i(v1), .dispatch_pc1_i(pc1),
        .dispatch_src1_arch1_i(s1a1), .dispatch_src2_arch1_i(s2a1),
        .dispatch_src1_used1_i(s1u1), .dispatch_src2_used1_i(s2u1),
        .dispatch_dst_arch1_i(da1), .dispatch_dst_we1_i(dwe1),
        .dispatch_imm1_i(imm1), .dispatch_op1_pc1_i(op1pc1),
        .dispatch_op2_imm1_i(op2imm1), .dispatch_alu_op1_i(aluop1),
        .dispatch_mul_op1_i(mulop1),
        .dispatch_load_op1_i(loadop1),
        .dispatch_store_op1_i(storeop1),
        .dispatch_branch_op1_i(branchop1),
        .dispatch_control_flow1_i(control_flow1),
        .dispatch_next_pc1_i(next_pc1),
        .dispatch_ready_o(ready),
        .complete_valid0_o(cv0), .complete_pc0_o(cpc0),
        .complete_valid1_o(cv1), .complete_pc1_o(cpc1),
        .retire_valid0_o(rv0), .retire_pc0_o(rpc0),
        .retire_we0_o(rwe0), .retire_arch0_o(ra0), .retire_data0_o(rd0),
        .retire_control_flow0_o(rcf0), .retire_next_pc0_o(rnpc0),
        .retire_cond_branch0_o(),
        .retire_mispredict0_o(rmp0),
        .retire_valid1_o(rv1), .retire_pc1_o(rpc1),
        .retire_we1_o(rwe1), .retire_arch1_o(ra1), .retire_data1_o(rd1),
        .retire_control_flow1_o(rcf1), .retire_next_pc1_o(rnpc1),
        .retire_cond_branch1_o(),
        .retire_mispredict1_o(rmp1),
        .empty_o(empty), .rob_count_o(count), .mem_busy_o(),
        .store_pending_o(store_pending),
        .M_AXI_AWADDR(awaddr), .M_AXI_AWPROT(), .M_AXI_AWVALID(awvalid),
        .M_AXI_AWREADY(1'b1), .M_AXI_WDATA(wdata), .M_AXI_WSTRB(wstrb),
        .M_AXI_WVALID(wvalid), .M_AXI_WREADY(1'b1),
        .M_AXI_BRESP(2'b0), .M_AXI_BVALID(bvalid), .M_AXI_BREADY(bready),
        .M_AXI_ARADDR(araddr), .M_AXI_ARPROT(), .M_AXI_ARVALID(arvalid),
        .M_AXI_ARREADY(1'b0), .M_AXI_RDATA(32'b0), .M_AXI_RRESP(2'b0),
        .M_AXI_RVALID(1'b0), .M_AXI_RREADY(rready)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_dispatch;
        begin
            v0=0; v1=0; pc0=0; pc1=0;
            s1a0=0; s2a0=0; da0=0; s1a1=0; s2a1=0; da1=0;
            s1u0=0; s2u0=0; dwe0=0; s1u1=0; s2u1=0; dwe1=0;
            imm0=0; imm1=0; op1pc0=0; op2imm0=0; op1pc1=0; op2imm1=0;
            aluop0=0; aluop1=0;
            mulop0=0; mulop1=0;
            loadop0=0; loadop1=0;
            storeop0=0; storeop1=0;
            branchop0=0; branchop1=0;
            control_flow0=0; control_flow1=0; next_pc0=0; next_pc1=0;
        end
    endtask

    task set_addi0;
        input [31:0] pc;
        input [4:0] src;
        input src_used;
        input [4:0] dst;
        input [31:0] imm;
        begin
            v0=1; pc0=pc; s1a0=src; s1u0=src_used; s2a0=0; s2u0=0;
            da0=dst; dwe0=1; imm0=imm; op1pc0=0; op2imm0=1;
            aluop0=0; aluop0[`ALU_OP_ADD]=1'b1;
            control_flow0=0; next_pc0=pc+4;
        end
    endtask

    task set_addi1;
        input [31:0] pc;
        input [4:0] src;
        input src_used;
        input [4:0] dst;
        input [31:0] imm;
        begin
            v1=1; pc1=pc; s1a1=src; s1u1=src_used; s2a1=0; s2u1=0;
            da1=dst; dwe1=1; imm1=imm; op1pc1=0; op2imm1=1;
            aluop1=0; aluop1[`ALU_OP_ADD]=1'b1;
            control_flow1=0; next_pc1=pc+4;
        end
    endtask

    task set_sw0;
        input [31:0] pc;
        input [4:0] base;
        input [4:0] data_src;
        input [31:0] addr_imm;
        begin
            v0=1; pc0=pc; s1a0=base; s1u0=1; s2a0=data_src; s2u0=1;
            da0=0; dwe0=0; imm0=addr_imm; op1pc0=0; op2imm0=1;
            aluop0=0; storeop0=3'b100; control_flow0=0; next_pc0=pc+4;
        end
    endtask

    task set_lw0;
        input [31:0] pc;
        input [4:0] base;
        input [4:0] dst;
        input [31:0] addr_imm;
        begin
            v0=1; pc0=pc; s1a0=base; s1u0=1; s2a0=0; s2u0=0;
            da0=dst; dwe0=1; imm0=addr_imm; op1pc0=0; op2imm0=1;
            aluop0=0; loadop0=5'b00100; control_flow0=0; next_pc0=pc+4;
        end
    endtask

    task check_first_retire;
        input [31:0] retire_pc;
        input [31:0] retire_data;
        begin
            case (first_retire_seen)
                0: if (retire_pc != 32'h1000 || retire_data != 10)
                       $fatal(1, "first retirement mismatch");
                1: if (retire_pc != 32'h1004 || retire_data != 11)
                       $fatal(1, "second retirement mismatch");
                2: if (retire_pc != 32'h1008 || retire_data != 12)
                       $fatal(1, "third retirement mismatch");
                3: if (retire_pc != 32'h100c || retire_data != 40)
                       $fatal(1, "fourth retirement mismatch");
                default: $fatal(1, "unexpected extra retirement");
            endcase
            first_retire_seen = first_retire_seen + 1;
        end
    endtask

    always @(negedge clk) begin
        if (rst_n && check_first_window) begin
            if (rv0) check_first_retire(rpc0, rd0);
            if (rv1) check_first_retire(rpc1, rd1);
        end
    end

    integer timeout;
    initial begin
        clear_dispatch();
        tick();
        rst_n=1;
        tick();

        // x1=10; x2=x1+1
        check_first_window=1;
        set_addi0(32'h1000, 0, 0, 1, 10);
        set_addi1(32'h1004, 1, 1, 2, 1);
        #1;
        if (!ready) $fatal(1, "backend rejected first dual dispatch");
        tick();
        clear_dispatch();

        // x3=x2+1 is older but blocked; x4=40 is independent and may pass it.
        set_addi0(32'h1008, 2, 1, 3, 1);
        set_addi1(32'h100c, 0, 0, 4, 40);
        #1;
        if (!ready) $fatal(1, "backend rejected second dual dispatch");
        tick();
        clear_dispatch();
        timeout=0;
        while ((first_retire_seen < 4) && (timeout < 20)) begin
            tick();
            timeout=timeout+1;
        end
        check_first_window=0;
        if (first_retire_seen != 4)
            $fatal(1, "backend first window retirement timeout");
        if (!empty || count != 0) $fatal(1, "backend did not drain");

        // A drained serialized operation may update the committed physical state.
        sync_valid=1; sync_arch=4; sync_data=100;
        #1;
        if (!sync_ready) $fatal(1, "backend rejected drained-state sync");
        tick();
        sync_valid=0;
        set_addi0(32'h1800, 4, 1, 5, 1);
        tick();
        clear_dispatch();
        timeout=0;
        while (!(rv0 && ra0 == 5 && rd0 == 101) && (timeout < 10)) begin
            tick();
            timeout=timeout+1;
        end
        if (!(rv0 && ra0 == 5 && rd0 == 101))
            $fatal(1, "serialized result was not visible to OoO execution");
        tick();

        // Flush must remove speculative work and restore the committed map.
        set_addi0(32'h2000, 4, 1, 4, 2);
        tick();
        clear_dispatch();
        flush=1;
        tick();
        flush=0;
        tick();
        if (!empty || rv0 || rv1) $fatal(1, "backend flush failed");

        // A dispatch-bypass load may use store queue forwarding even while the
        // older store's B response is still pending.
        sync_valid=1; sync_arch=6; sync_data=32'h1234abcd;
        #1;
        if (!sync_ready) $fatal(1, "backend rejected store-data sync");
        tick();
        sync_valid=0;

        set_sw0(32'h3000, 0, 6, 32'h8010_7000);
        #1;
        if (!ready) $fatal(1, "backend rejected forwarding setup store");
        tick();
        clear_dispatch();
        timeout=0;
        while (!bready && (timeout < 10)) begin
            tick();
            timeout=timeout+1;
        end
        if (!bready) $fatal(1, "setup store did not reach response FIFO");

        set_lw0(32'h3004, 0, 7, 32'h8010_7000);
        #1;
        if (!ready) $fatal(1, "backend rejected direct forwarded load");
        if (!dut.load_query_from_direct || !dut.direct_issue0 ||
            dut.load_query_forward_mask != 4'b1111)
            $fatal(1, "direct load did not use store forwarding");
        tick();
        clear_dispatch();
        timeout=0;
        while (!(rv0 && ra0 == 7 && rd0 == 32'h1234abcd) &&
               (timeout < 10)) begin
            if (arvalid)
                $fatal(1, "fully forwarded direct load issued AXI read");
            tick();
            timeout=timeout+1;
        end
        if (!(rv0 && ra0 == 7 && rd0 == 32'h1234abcd))
            $fatal(1, "direct forwarded load did not retire");
        bvalid=1;
        tick();
        bvalid=0;
        timeout=0;
        while (!empty && (timeout < 10)) begin
            tick();
            timeout=timeout+1;
        end
        if (!empty) $fatal(1, "backend did not drain after forwarded load");

        $display("tb_ooo_int_backend: PASS");
        $finish;
    end
endmodule
