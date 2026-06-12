`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_ifu;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    reg jump = 0;
    reg [31:0] jump_addr = 0;
    reg invalidate = 0;
    reg output_ready = 0;
    reg branch_update_valid0 = 0;
    reg [31:0] branch_update_pc0 = 0;
    reg branch_update_taken0 = 0;
    reg branch_update_valid1 = 0;
    reg [31:0] branch_update_pc1 = 0;
    reg branch_update_taken1 = 0;
    always #5 clk = ~clk;

    wire v0, v1, p0, p1, error;
    wire [31:0] inst0, inst1, pc0, pc1;
    wire [31:0] araddr;
    wire [2:0] arprot;
    wire arvalid, rready;
    reg arready = 0;
    reg [31:0] rdata = 0;
    reg [1:0] rresp = 0;
    reg rvalid = 0;

    ooo_ifu dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .jump_flag_i(jump), .jump_addr_i(jump_addr),
        .invalidate_i(invalidate),
        .output_ready_i(output_ready),
        .branch_update_valid0_i(branch_update_valid0),
        .branch_update_pc0_i(branch_update_pc0),
        .branch_update_taken0_i(branch_update_taken0),
        .branch_update_valid1_i(branch_update_valid1),
        .branch_update_pc1_i(branch_update_pc1),
        .branch_update_taken1_i(branch_update_taken1),
        .output_valid0_o(v0), .output_inst0_o(inst0), .output_pc0_o(pc0),
        .output_pred_branch0_o(p0),
        .output_valid1_o(v1), .output_inst1_o(inst1), .output_pc1_o(pc1),
        .output_pred_branch1_o(p1), .read_resp_error_o(error),
        .M_AXI_ARADDR(araddr), .M_AXI_ARPROT(arprot),
        .M_AXI_ARVALID(arvalid), .M_AXI_ARREADY(arready),
        .M_AXI_RDATA(rdata), .M_AXI_RRESP(rresp), .M_AXI_RVALID(rvalid),
        .M_AXI_RREADY(rready)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task respond;
        input [31:0] expected_addr;
        input [31:0] data;
        begin
            while (!arvalid) tick();
            if (araddr != expected_addr)
                $fatal(1, "unexpected request address %h", araddr);
            arready = 1;
            tick();
            arready = 0;
            while (!rready) tick();
            rdata = data;
            rvalid = 1;
            tick();
            rvalid = 0;
        end
    endtask

    initial begin
        tick();
        rst_n = 1;
        tick();

        respond(32'h80000000, 32'h00100093);
        respond(32'h80000004, 32'h00200113);
        if (!v0 || !v1 || pc0 != 32'h80000000 || pc1 != 32'h80000004)
            $fatal(1, "dual cache hit unavailable");
        if (inst0 != 32'h00100093 || inst1 != 32'h00200113)
            $fatal(1, "dual cache data mismatch");

        output_ready = 1;
        tick();
        output_ready = 0;

        // Redirect while an old-path request is outstanding. Its response
        // must be drained but must not populate the cache as current data.
        while (!arvalid) tick();
        arready = 1;
        tick();
        arready = 0;
        jump_addr = 32'h80000100;
        jump = 1;
        tick();
        jump = 0;
        rdata = 32'hdeadbeef;
        rvalid = 1;
        tick();
        rvalid = 0;

        respond(32'h80000100, 32'h0000006f);
        if (!v0 || v1 || pc0 != 32'h80000100 || inst0 != 32'h0000006f)
            $fatal(1, "redirect/JAL prediction mismatch");

        invalidate = 1;
        tick();
        invalidate = 0;
        if (v0 || v1) $fatal(1, "instruction cache invalidate failed");
        respond(32'h80000100, 32'h00100093);
        if (!v0 || inst0 != 32'h00100093)
            $fatal(1, "instruction cache did not refill after invalidate");
        if (error) $fatal(1, "unexpected read response error");

        jump_addr = 32'h80000200;
        jump = 1;
        tick();
        jump = 0;
        respond(32'h80000200, 32'h00000463);
        respond(32'h80000204, 32'h00100093);
        if (!v0 || !v1 || p0)
            $fatal(1, "cold forward branch prediction mismatch");

        branch_update_pc0 = 32'h80000200;
        branch_update_taken0 = 1;
        branch_update_valid0 = 1;
        tick();
        branch_update_valid0 = 0;
        if (!v0 || v1 || !p0)
            $fatal(1, "trained forward branch prediction mismatch");

        branch_update_taken0 = 0;
        branch_update_valid0 = 1;
        branch_update_pc1 = branch_update_pc0;
        branch_update_taken1 = 0;
        branch_update_valid1 = 1;
        tick();
        branch_update_valid0 = 0;
        branch_update_valid1 = 0;
        if (!v0 || !v1 || p0)
            $fatal(1, "same-entry dual branch update mismatch");

        // This PC aliases the branch above in the I-cache index, but not in
        // the larger BHT. Training it must not change the current prediction.
        branch_update_pc0 = 32'h80000600;
        branch_update_taken0 = 1;
        branch_update_valid0 = 1;
        tick();
        tick();
        branch_update_valid0 = 0;
        if (!v0 || !v1 || p0)
            $fatal(1, "BHT prediction incorrectly used I-cache index");

        $display("tb_ooo_ifu: PASS");
        $finish;
    end
endmodule
