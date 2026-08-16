`timescale 1ns/1ps

module plic_priority_arbiter_cov_tb;
    localparam int SOURCE_COUNT = 8;
    localparam int PARAMETER_SOURCE_COUNT = 17;
    localparam int WAIT_CYCLES = $clog2(SOURCE_COUNT) + 2;
    localparam int PARAMETER_WAIT_CYCLES = $clog2(PARAMETER_SOURCE_COUNT) + 2;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic [7:0] priority_inputs [SOURCE_COUNT-1:0];
    logic [SOURCE_COUNT-1:0] valid;
    wire [$clog2(SOURCE_COUNT)-1:0] selected_id;
    wire selected_valid;
    logic [7:0] parameter_priority [PARAMETER_SOURCE_COUNT-1:0];
    logic [PARAMETER_SOURCE_COUNT-1:0] parameter_valid;
    wire [$clog2(PARAMETER_SOURCE_COUNT)-1:0] parameter_selected_id;
    wire parameter_selected_valid;
    int unsigned pass_count;
    int unsigned fail_count;

    always #5 clk = ~clk;

    plic_priority_arbiter #(
        .PLIC_NUM_SOURCES(SOURCE_COUNT)
    ) dut (
        .clk,
        .rst_n,
        .pri_in(priority_inputs),
        .valid_in(valid),
        .find_max_id_out(selected_id),
        .find_max_valid_out(selected_valid)
    );

    plic_priority_arbiter #(
        .PLIC_NUM_SOURCES(PARAMETER_SOURCE_COUNT)
    ) dut_parameter (
        .clk,
        .rst_n,
        .pri_in(parameter_priority),
        .valid_in(parameter_valid),
        .find_max_id_out(parameter_selected_id),
        .find_max_valid_out(parameter_selected_valid)
    );

`ifndef VERILATOR
    covergroup plic_cg with function sample(
        int winner, int valid_count, bit equal_priority, bit no_valid_source);
        option.per_instance = 1;
        cp_winner: coverpoint winner {
            bins sources[] = {[0:7]};
            ignore_bins none = {-1};
        }
        cp_count: coverpoint valid_count {
            bins none = {0};
            bins one = {1};
            bins several = {[2:7]};
            bins all = {8};
        }
        cp_equal_priority: coverpoint equal_priority;
        cp_empty: coverpoint no_valid_source;
    endgroup

    plic_cg functional_coverage = new;
`endif

    task automatic apply_and_check(
        input logic [SOURCE_COUNT-1:0] valid_value,
        input logic [7:0] priority_value[SOURCE_COUNT]
    );
        int expected_id = -1;
        logic [7:0] expected_priority = '0;
        int valid_count = 0;
        bit equal_priority = 1'b0;
        for (int source = 0; source < SOURCE_COUNT; source++) begin
            priority_inputs[source] = priority_value[source];
            if (valid_value[source]) begin
                valid_count++;
                if ((expected_id == -1) ||
                    (priority_value[source] > expected_priority)) begin
                    expected_priority = priority_value[source];
                    expected_id = source;
                    equal_priority = 1'b0;
                end else if (priority_value[source] == expected_priority) begin
                    equal_priority = 1'b1;
                end
            end
        end
        valid = valid_value;
        repeat (WAIT_CYCLES) @(posedge clk);
        #1;
        if (selected_valid !== (valid_count != 0)) begin
            fail_count++;
            $error("仲裁有效状态不匹配，valid=%02x", valid_value);
        end else if ((valid_count != 0) && (selected_id !== expected_id[2:0])) begin
            fail_count++;
            $error("仲裁编号不匹配，valid=%02x actual=%0d expected=%0d",
                   valid_value, selected_id, expected_id);
        end else begin
            pass_count++;
        end
`ifndef VERILATOR
        functional_coverage.sample(
            expected_id, valid_count, equal_priority, valid_count == 0);
`endif
    endtask

    initial begin
        logic [7:0] values[SOURCE_COUNT];
        valid = '0;
        parameter_valid = '0;
        foreach (priority_inputs[index]) priority_inputs[index] = '0;
        foreach (parameter_priority[index]) parameter_priority[index] = '0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        foreach (values[index]) values[index] = 8'(index + 1);
        apply_and_check(8'h00, values);
        for (int winner = 0; winner < SOURCE_COUNT; winner++) begin
            foreach (values[index]) values[index] = 8'd10;
            values[winner] = 8'd200;
            apply_and_check(8'hff, values);
        end
        foreach (values[index]) values[index] = 8'd42;
        apply_and_check(8'hff, values);
        for (int count = 1; count <= SOURCE_COUNT; count++) begin
            foreach (values[index]) values[index] = 8'(index + 1);
            apply_and_check(8'((9'b1 << count) - 1'b1), values);
        end
        for (int iteration = 0; iteration < 64; iteration++) begin
            logic [SOURCE_COUNT-1:0] random_valid;
            random_valid = SOURCE_COUNT'($urandom);
            foreach (values[index]) values[index] = 8'($urandom);
            apply_and_check(random_valid, values);
        end

        parameter_valid[16] = 1'b1;
        parameter_priority[16] = 8'd200;
        repeat (PARAMETER_WAIT_CYCLES) @(posedge clk);
        #1;
        if (!parameter_selected_valid || parameter_selected_id != 5'd16) begin
            fail_count++;
            $error("十七输入配置未选择编号十六的输入");
        end else begin
            pass_count++;
        end
        parameter_valid[0] = 1'b1;
        parameter_priority[0] = 8'd200;
        repeat (PARAMETER_WAIT_CYCLES) @(posedge clk);
        #1;
        if (!parameter_selected_valid || parameter_selected_id != 5'd0) begin
            fail_count++;
            $error("优先级相同时未选择较小编号");
        end else begin
            pass_count++;
        end

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=plic_arbiter pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
`ifndef VERILATOR
        $display(
            "COV_CASE_PASS module=plic_arbiter pass=%0d fail=0 functional=%.2f",
            pass_count, functional_coverage.get_inst_coverage());
`else
        $display("COV_CASE_PASS module=plic_arbiter pass=%0d fail=0", pass_count);
`endif
        $finish;
    end
endmodule
