`include "defines.svh"
`timescale 1ns/1ps

// RV32面积配置的上电状态恢复用例，仅通过复位和公开接口运行。
module mul_area_recovery_tb;
    logic clk = 1'b0;
    logic rst_n;
    logic [`REG_DATA_WIDTH-1:0] multiplicand_i;
    logic [`REG_DATA_WIDTH-1:0] multiplier_i;
    logic operand_capture_i;
    logic valid_in;
    logic ctrl_ready_i;
    logic [3:0] op_i;
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_i;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    wire [`REG_DATA_WIDTH-1:0] result_o;
    wire valid_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire ready_o;
    wire fast_ready_o;
    wire slow_ready_o;

    logic wrapper_wb_ready;
    logic [`REG_ADDR_WIDTH-1:0] wrapper_reg_waddr_i;
    logic [`REG_DATA_WIDTH-1:0] wrapper_reg1_rdata_i;
    logic [`REG_DATA_WIDTH-1:0] wrapper_reg2_rdata_i;
    logic [`REG_DATA_WIDTH-1:0] wrapper_alu_bypass_op1_i;
    logic [`REG_DATA_WIDTH-1:0] wrapper_alu_bypass_op2_i;
    logic wrapper_mul_pass_op1_i;
    logic wrapper_mul_pass_op2_i;
    logic [`COMMIT_ID_WIDTH-1:0] wrapper_commit_id_i;
    logic wrapper_stage3_id_valid_i;
    logic wrapper_req_mul_i;
    logic wrapper_mul_op_mul_i;
    logic wrapper_mul_op_mulh_i;
    logic wrapper_mul_op_mulhsu_i;
    logic wrapper_mul_op_mulhu_i;
    logic wrapper_int_assert_i;
    wire wrapper_stall_o;
    wire [`REG_DATA_WIDTH-1:0] wrapper_reg_wdata_o;
    wire wrapper_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] wrapper_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] wrapper_commit_id_o;
    wire wrapper_stage3_id_valid_o;
    wire wrapper_normal_bypass_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] wrapper_normal_bypass_id_o;
    wire wrapper_zbc_bypass_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] wrapper_zbc_bypass_id_o;

    // 吞吐配置与面积配置共用同一组请求，专门检查旁路操作数进入单项缓冲后的保存和送出。
    exu_mul #(
        .AREA_OPT(1'b0),
        .SINGLE_CYCLE_RV32(1'b0),
        .COMPACT_STAGE3_WADDR(1'b0),
        .ENABLE_ZBC(1'b0)
    ) throughput_wrapper_dut (
        .clk,
        .rst_n,
        .wb_ready(wrapper_wb_ready),
        .reg_waddr_i(wrapper_reg_waddr_i),
        .reg1_rdata_i(wrapper_reg1_rdata_i),
        .reg2_rdata_i(wrapper_reg2_rdata_i),
        .alu_result_bypass_op1_i(wrapper_alu_bypass_op1_i),
        .alu_result_bypass_op2_i(wrapper_alu_bypass_op2_i),
        .mul_pass_op1_i(wrapper_mul_pass_op1_i),
        .mul_pass_op2_i(wrapper_mul_pass_op2_i),
        .commit_id_i(wrapper_commit_id_i),
        .stage3_ticket_valid_i(wrapper_stage3_id_valid_i),
        .req_mul_i(wrapper_req_mul_i),
        .mul_op_mul_i(wrapper_mul_op_mul_i),
        .mul_op_mulh_i(wrapper_mul_op_mulh_i),
        .mul_op_mulhsu_i(wrapper_mul_op_mulhsu_i),
        .mul_op_mulhu_i(wrapper_mul_op_mulhu_i),
        .mul_op_clmul_i(1'b0),
        .mul_op_clmulh_i(1'b0),
        .mul_op_clmulr_i(1'b0),
        .int_assert_i(wrapper_int_assert_i),
        .mul_stall_flag_o(),
        .reg_wdata_o(),
        .reg_we_o(),
        .reg_waddr_o(),
        .commit_id_o(),
        .stage3_ticket_valid_o(),
        .normal_mul_bypass_valid_o(),
        .normal_mul_bypass_commit_id_o(),
        .zbc_bypass_valid_o(),
        .zbc_bypass_commit_id_o()
    );

    integer wrapper_result_count;
    logic [`REG_DATA_WIDTH-1:0] wrapper_result_data [0:1];
    logic [`REG_ADDR_WIDTH-1:0] wrapper_result_waddr [0:1];
    logic [`COMMIT_ID_WIDTH-1:0] wrapper_result_id [0:1];

    always #5 clk = ~clk;

    mul #(
        .AREA_OPT(1'b1),
        .USE_SEGMENTED_RV64(1'b0)
    ) dut (
        .clk,
        .rst_n,
        .multiplicand_i,
        .multiplier_i,
        .operand_capture_i,
        .valid_in,
        .ctrl_ready_i,
        .op_i,
        .reg_waddr_i,
        .commit_id_i,
        .result_o,
        .valid_o,
        .reg_waddr_o,
        .commit_id_o,
        .ready_o,
        .fast_ready_o,
        .slow_ready_o
    );

    exu_mul #(
        .AREA_OPT(1'b1),
        .SINGLE_CYCLE_RV32(1'b0),
        .COMPACT_STAGE3_WADDR(1'b0),
        .ENABLE_ZBC(1'b0)
    ) wrapper_dut (
        .clk,
        .rst_n,
        .wb_ready(wrapper_wb_ready),
        .reg_waddr_i(wrapper_reg_waddr_i),
        .reg1_rdata_i(wrapper_reg1_rdata_i),
        .reg2_rdata_i(wrapper_reg2_rdata_i),
        .alu_result_bypass_op1_i(wrapper_alu_bypass_op1_i),
        .alu_result_bypass_op2_i(wrapper_alu_bypass_op2_i),
        .mul_pass_op1_i(wrapper_mul_pass_op1_i),
        .mul_pass_op2_i(wrapper_mul_pass_op2_i),
        .commit_id_i(wrapper_commit_id_i),
        .stage3_ticket_valid_i(wrapper_stage3_id_valid_i),
        .req_mul_i(wrapper_req_mul_i),
        .mul_op_mul_i(wrapper_mul_op_mul_i),
        .mul_op_mulh_i(wrapper_mul_op_mulh_i),
        .mul_op_mulhsu_i(wrapper_mul_op_mulhsu_i),
        .mul_op_mulhu_i(wrapper_mul_op_mulhu_i),
        .mul_op_clmul_i(1'b0),
        .mul_op_clmulh_i(1'b0),
        .mul_op_clmulr_i(1'b0),
        .int_assert_i(wrapper_int_assert_i),
        .mul_stall_flag_o(wrapper_stall_o),
        .reg_wdata_o(wrapper_reg_wdata_o),
        .reg_we_o(wrapper_reg_we_o),
        .reg_waddr_o(wrapper_reg_waddr_o),
        .commit_id_o(wrapper_commit_id_o),
        .stage3_ticket_valid_o(wrapper_stage3_id_valid_o),
        .normal_mul_bypass_valid_o(wrapper_normal_bypass_valid_o),
        .normal_mul_bypass_commit_id_o(wrapper_normal_bypass_id_o),
        .zbc_bypass_valid_o(wrapper_zbc_bypass_valid_o),
        .zbc_bypass_commit_id_o(wrapper_zbc_bypass_id_o)
    );

    `include "verif/include/coverage_check_tasks.svh"

    task automatic clear_request();
        multiplicand_i = '0;
        multiplier_i = '0;
        operand_capture_i = 1'b0;
        valid_in = 1'b0;
        op_i = 4'b0000;
        reg_waddr_i = '0;
        commit_id_i = '0;
    endtask

    task automatic clear_wrapper_request();
        wrapper_reg_waddr_i = '0;
        wrapper_reg1_rdata_i = '0;
        wrapper_reg2_rdata_i = '0;
        wrapper_alu_bypass_op1_i = '0;
        wrapper_alu_bypass_op2_i = '0;
        wrapper_mul_pass_op1_i = 1'b0;
        wrapper_mul_pass_op2_i = 1'b0;
        wrapper_commit_id_i = '0;
        wrapper_stage3_id_valid_i = 1'b0;
        wrapper_req_mul_i = 1'b0;
        wrapper_mul_op_mul_i = 1'b0;
        wrapper_mul_op_mulh_i = 1'b0;
        wrapper_mul_op_mulhsu_i = 1'b0;
        wrapper_mul_op_mulhu_i = 1'b0;
        wrapper_int_assert_i = 1'b0;
    endtask

    always @(posedge clk) begin
        #1;
        if (rst_n && wrapper_reg_we_o && (wrapper_result_count < 2)) begin
            wrapper_result_data[wrapper_result_count] = wrapper_reg_wdata_o;
            wrapper_result_waddr[wrapper_result_count] = wrapper_reg_waddr_o;
            wrapper_result_id[wrapper_result_count] = wrapper_commit_id_o;
            wrapper_result_count = wrapper_result_count + 1;
        end
    end

    initial begin
        if (`REG_DATA_WIDTH != 32) begin
            $fatal(1, "mul_area_recovery_tb requires XLEN=32");
        end

        pass_count = 0;
        fail_count = 0;
        ctrl_ready_i = 1'b1;
        wrapper_wb_ready = 1'b1;
        wrapper_result_count = 0;
        clear_request();
        clear_wrapper_request();

        // 首个时钟前不施加复位，使未初始化状态执行已有恢复赋值。
        rst_n = 1'b1;
        @(posedge clk);
        #1;
        check_bit("RV32 area power-on valid cleared", 1'b0, valid_o);
        check_bit("RV32 area power-on ready restored", 1'b1, ready_o);

        @(negedge clk);
        rst_n = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        multiplicand_i = 32'h1234_5678;
        multiplier_i = 32'h0000_0011;
        operand_capture_i = 1'b1;
        valid_in = 1'b1;
        op_i = 4'b0001;
        reg_waddr_i = 5'd9;
        commit_id_i = 2'd2;
        @(posedge clk);
        @(negedge clk);
        clear_request();

        repeat (4) @(posedge clk);
        #1;
        check_bit("RV32 area result valid", 1'b1, valid_o);
        check32("RV32 area result", 32'h3579_bdf8, result_o);
        check32("RV32 area destination", 32'd9, reg_waddr_o);
        check32("RV32 area commit", 32'd2, commit_id_o);

        @(posedge clk);
        #1;
        check_bit("RV32 area result consumed", 1'b0, valid_o);

        // 先启动一条迭代乘法，再在忙碌期间提交第二条请求。第二条请求使用旁路操作数，
        // 捕获后立即改变当前接口，检查等待寄存器是否保持操作数、目的寄存器、提交编号和操作类型。
        @(negedge clk);
        wrapper_req_mul_i = 1'b1;
        wrapper_mul_op_mul_i = 1'b1;
        wrapper_reg1_rdata_i = 32'd7;
        wrapper_reg2_rdata_i = 32'd9;
        wrapper_reg_waddr_i = 5'd10;
        wrapper_commit_id_i = 2'd1;
        wrapper_stage3_id_valid_i = 1'b1;
        @(posedge clk);

        @(negedge clk);
        wrapper_mul_pass_op1_i = 1'b1;
        wrapper_mul_pass_op2_i = 1'b1;
        wrapper_alu_bypass_op1_i = 32'h1234_5678;
        wrapper_alu_bypass_op2_i = 32'h0000_0011;
        wrapper_reg_waddr_i = 5'd11;
        wrapper_commit_id_i = 2'd2;
        @(posedge clk);
        #1;
        check_bit("RV32 area waiting request stalls", 1'b1, wrapper_stall_o);
        check_bit("RV32 throughput buffers bypass request", 1'b1,
                  throughput_wrapper_dut.buffer_req_valid);
        check_bit("RV32 throughput stores bypass operand selector", 1'b1,
                  throughput_wrapper_dut.buffer_sel_op1);
        check_bit("RV32 throughput stores request fields", 1'b1,
                  throughput_wrapper_dut.buffer_sel_meta);

        @(negedge clk);
        wrapper_alu_bypass_op1_i = 32'hffff_ffff;
        wrapper_alu_bypass_op2_i = 32'hffff_ffff;
        wrapper_reg_waddr_i = 5'd12;
        wrapper_commit_id_i = 2'd3;
        wrapper_mul_op_mul_i = 1'b0;
        wrapper_mul_op_mulh_i = 1'b1;

        while (wrapper_stall_o) begin
            @(negedge clk);
        end
        @(posedge clk);
        @(negedge clk);
        clear_wrapper_request();

        wait (wrapper_result_count == 2);
        check32("RV32 area first wrapper result", 32'd63,
                wrapper_result_data[0]);
        check32("RV32 area first wrapper destination", 32'd10,
                wrapper_result_waddr[0]);
        check32("RV32 area first wrapper commit", 32'd1,
                wrapper_result_id[0]);
        check32("RV32 area held wrapper result", 32'h3579_bdf8,
                wrapper_result_data[1]);
        check32("RV32 area held wrapper destination", 32'd11,
                wrapper_result_waddr[1]);
        check32("RV32 area held wrapper commit", 32'd2,
                wrapper_result_id[1]);

        // 面积配置检查完成后，单独撤销下一拍请求，确认吞吐缓冲可以将保存项送入乘法器并清空有效位。
        @(negedge clk);
        wrapper_req_mul_i = 1'b1;
        wrapper_mul_op_mulh_i = 1'b1;
        wrapper_mul_pass_op1_i = 1'b1;
        wrapper_mul_pass_op2_i = 1'b1;
        wrapper_alu_bypass_op1_i = 32'h1234_5678;
        wrapper_alu_bypass_op2_i = 32'h0000_0011;
        wrapper_reg_waddr_i = 5'd13;
        wrapper_commit_id_i = 2'd3;
        @(posedge clk);
        #1;
        check_bit("RV32 throughput isolated request buffered", 1'b1,
                  throughput_wrapper_dut.buffer_req_valid);
        @(negedge clk);
        clear_wrapper_request();
        wait (!throughput_wrapper_dut.buffer_req_valid);
        #1;
        check_bit("RV32 throughput buffer sends request", 1'b0,
                  throughput_wrapper_dut.buffer_req_valid);
        finish_case("mul_area_recovery");
    end

    initial begin
        #2us;
        $fatal(1, "MUL_AREA_RECOVERY_TEST_TIMEOUT");
    end
endmodule
