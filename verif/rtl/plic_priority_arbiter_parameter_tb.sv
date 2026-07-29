module plic_priority_arbiter_parameter_tb;
    localparam int NUM_SOURCES = 17;
    localparam int PIPELINE_STAGES = $clog2(NUM_SOURCES);

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic [7:0] pri_in [NUM_SOURCES-1:0];
    logic [NUM_SOURCES-1:0] valid_in;
    logic [$clog2(NUM_SOURCES)-1:0] max_id;
    logic max_valid;

    plic_priority_arbiter #(
        .PLIC_NUM_SOURCES(NUM_SOURCES)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .pri_in(pri_in),
        .valid_in(valid_in),
        .find_max_id_out(max_id),
        .find_max_valid_out(max_valid)
    );

    always #5 clk = ~clk;

    task automatic wait_for_pipeline();
        repeat (PIPELINE_STAGES + 2) @(posedge clk);
        #1;
    endtask

    initial begin
        valid_in = '0;
        foreach (pri_in[i]) pri_in[i] = '0;

        repeat (2) @(posedge clk);
        rst_n = 1'b1;

        // Source 16 is the input lost by the former 2**N+1 sizing formula.
        valid_in[16] = 1'b1;
        pri_in[16] = 8'd200;
        wait_for_pipeline();
        if (!max_valid || max_id != 5'd16) begin
            $fatal(1, "source 16 lost: valid=%0b id=%0d", max_valid, max_id);
        end

        // Also check deterministic low-ID selection for an equal-priority tie.
        valid_in[0] = 1'b1;
        pri_in[0] = 8'd200;
        wait_for_pipeline();
        if (!max_valid || max_id != 5'd0) begin
            $fatal(1, "tie break mismatch: valid=%0b id=%0d", max_valid, max_id);
        end

        valid_in = '0;
        wait_for_pipeline();
        if (max_valid) begin
            $fatal(1, "valid remained asserted after inputs were cleared");
        end

        $display("PLIC_PARAMETER_TEST_PASS");
        $finish;
    end
endmodule
