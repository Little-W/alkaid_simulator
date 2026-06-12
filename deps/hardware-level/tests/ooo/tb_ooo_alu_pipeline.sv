`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_alu_pipeline;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg v0, v1;
    reg [31:0] inst0, inst1, pc0, pc1;
    wire ready, unsupported0, unsupported1;
    wire cv0, cv1;
    wire [31:0] cpc0, cpc1;
    wire rv0, rv1, rwe0, rwe1;
    wire [31:0] rpc0, rpc1, rd0, rd1;
    wire [4:0] ra0, ra1;
    wire empty;
    wire [`OOO_ROB_INDEX_WIDTH:0] count;
    reg check_first_window = 0;
    integer first_retire_seen = 0;
    integer timeout;

    ooo_alu_pipeline dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .sync_valid_i(1'b0), .sync_arch_i(5'b0), .sync_data_i(32'b0),
        .sync_ready_o(),
        .inst_valid0_i(v0), .inst0_i(inst0), .pc0_i(pc0),
        .pred_branch0_i(1'b0),
        .inst_valid1_i(v1), .inst1_i(inst1), .pc1_i(pc1),
        .pred_branch1_i(1'b0),
        .input_ready_o(ready),
        .unsupported0_o(unsupported0), .unsupported1_o(unsupported1),
        .complete_valid0_o(cv0), .complete_pc0_o(cpc0),
        .complete_valid1_o(cv1), .complete_pc1_o(cpc1),
        .retire_valid0_o(rv0), .retire_pc0_o(rpc0),
        .retire_we0_o(rwe0), .retire_arch0_o(ra0), .retire_data0_o(rd0),
        .retire_valid1_o(rv1), .retire_pc1_o(rpc1),
        .retire_we1_o(rwe1), .retire_arch1_o(ra1), .retire_data1_o(rd1),
        .empty_o(empty), .rob_count_o(count)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_input;
        begin
            v0=0; v1=0; inst0=`INST_NOP; inst1=`INST_NOP; pc0=0; pc1=0;
        end
    endtask

    task check_first_retire;
        input [31:0] retire_pc;
        input [4:0] retire_arch;
        input [31:0] retire_data;
        begin
            case (first_retire_seen)
                0: if (retire_pc != 32'h1000 || retire_arch != 1 ||
                       retire_data != 10)
                       $fatal(1, "decoded first retirement mismatch");
                1: if (retire_pc != 32'h1004 || retire_arch != 2 ||
                       retire_data != 11)
                       $fatal(1, "decoded second retirement mismatch");
                2: if (retire_pc != 32'h1008 || retire_arch != 3 ||
                       retire_data != 12)
                       $fatal(1, "decoded third retirement mismatch");
                3: if (retire_pc != 32'h100c || retire_arch != 4 ||
                       retire_data != 40)
                       $fatal(1, "decoded fourth retirement mismatch");
                default: $fatal(1, "unexpected decoded retirement");
            endcase
            first_retire_seen = first_retire_seen + 1;
        end
    endtask

    always @(negedge clk) begin
        if (rst_n && check_first_window) begin
            if (rv0) check_first_retire(rpc0, ra0, rd0);
            if (rv1) check_first_retire(rpc1, ra1, rd1);
        end
    end

    initial begin
        clear_input();
        tick();
        rst_n=1;
        tick();

        // addi x1,x0,10; addi x2,x1,1
        check_first_window=1;
        v0=1; pc0=32'h1000; inst0=32'h00a00093;
        v1=1; pc1=32'h1004; inst1=32'h00108113;
        #1;
        if (!ready || unsupported0 || unsupported1)
            $fatal(1, "decoded first pair was not accepted");
        tick();
        clear_input();

        // addi x3,x2,1; addi x4,x0,40
        v0=1; pc0=32'h1008; inst0=32'h00110193;
        v1=1; pc1=32'h100c; inst1=32'h02800213;
        #1;
        if (!ready || unsupported0 || unsupported1)
            $fatal(1, "decoded second pair was not accepted");
        tick();
        clear_input();
        timeout=0;
        while ((first_retire_seen < 4) && (timeout < 20)) begin
            tick();
            timeout=timeout+1;
        end
        check_first_window=0;
        if (first_retire_seen != 4)
            $fatal(1, "decoded first window retirement timeout");
        if (!empty || count != 0) $fatal(1, "decoded pipeline did not drain");

        // An aligned direct JAL is predicted in the frontend and executes as PC+4.
        v0=1; pc0=32'h1800; inst0=32'h0080056f; // jal x10,+8
        #1;
        if (!ready || unsupported0)
            $fatal(1, "aligned JAL was not accepted by OoO backend");
        tick();
        clear_input();
        timeout=0;
        while (!(rv0 && rpc0 == 32'h1800) && (timeout < 10)) begin
            tick();
            timeout=timeout+1;
        end
        if (!(rv0 && rpc0 == 32'h1800 && rwe0 && ra0 == 10 &&
              rd0 == 32'h1804))
            $fatal(1, "aligned JAL link result mismatch");
        tick();
        if (!empty) $fatal(1, "JAL did not drain");

        // A 2-byte-aligned target is illegal without the compressed extension.
        v0=1; pc0=32'h1800; inst0=32'h0020006f; // jal x0,+2
        #1;
        if (!unsupported0 || ready)
            $fatal(1, "misaligned JAL was not handed to serial execution");
        clear_input();

        // A conditional branch executes speculatively and retires in order.
        v0=1; pc0=32'h2000; inst0=32'h00000463; // beq x0,x0,+8
        #1;
        if (unsupported0 || !ready)
            $fatal(1, "aligned branch was not accepted by OoO backend");
        tick();
        clear_input();
        timeout=0;
        while (!(rv0 && rpc0 == 32'h2000) && (timeout < 10)) begin
            tick();
            timeout=timeout+1;
        end
        if (!(rv0 && rpc0 == 32'h2000 && !rwe0))
            $fatal(1, "OoO branch retirement mismatch");
        tick();
        if (!empty) $fatal(1, "branch did not drain");

        v0=1; pc0=32'h2000; inst0=32'h00000163; // beq x0,x0,+2
        #1;
        if (!unsupported0 || ready)
            $fatal(1, "misaligned branch was not handed to serial execution");
        clear_input();

        $display("tb_ooo_alu_pipeline: PASS");
        $finish;
    end
endmodule
