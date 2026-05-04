`timescale 1 ns / 1 ps

`include "defines.svh"

// ToHost程序地址,用于监控测试是否结束
`define PC_WRITE_TOHOST 32'h00000040

`define ITCM alkaid_soc_top_0.u_core.u_mems.u_itcm

module fpga_top (
    input  wire       clk,      // 系统时钟
    input  wire       rst_n,    // 低电平有效复位
    input  wire       uart0_rxd,
    output wire       uart0_txd,
    output reg        led_pass, // 测试通过指示灯
    output reg        led_fail  // 测试失败指示灯
);

    wire clkfb_mmcm;
    wire clkfb_buf;
    wire clk_100_unbuf;
    wire clk_100;
    wire mmcm_locked;

    MMCME2_BASE #(
        .BANDWIDTH("OPTIMIZED"),
        .CLKFBOUT_MULT_F(20.000),
        .CLKFBOUT_PHASE(0.000),
        .CLKIN1_PERIOD(20.000),
        .CLKOUT0_DIVIDE_F(10.000),
        .CLKOUT0_DUTY_CYCLE(0.500),
        .CLKOUT0_PHASE(0.000),
        .DIVCLK_DIVIDE(1),
        .REF_JITTER1(0.010),
        .STARTUP_WAIT("FALSE")
    ) u_mmcm (
        .CLKIN1(clk),
        .CLKFBIN(clkfb_buf),
        .RST(!rst_n),
        .PWRDWN(1'b0),
        .CLKFBOUT(clkfb_mmcm),
        .CLKFBOUTB(),
        .CLKOUT0(clk_100_unbuf),
        .CLKOUT0B(),
        .CLKOUT1(),
        .CLKOUT1B(),
        .CLKOUT2(),
        .CLKOUT2B(),
        .CLKOUT3(),
        .CLKOUT3B(),
        .CLKOUT4(),
        .CLKOUT5(),
        .CLKOUT6(),
        .LOCKED(mmcm_locked)
    );

    BUFG u_clkfb_buf (
        .I(clkfb_mmcm),
        .O(clkfb_buf)
    );

    BUFG u_clk100_buf (
        .I(clk_100_unbuf),
        .O(clk_100)
    );

    reg [7:0] rst_shift;
    wire      soc_rst_n = rst_shift[7];

    always @(posedge clk_100 or negedge rst_n) begin
        if (!rst_n) begin
            rst_shift <= 8'b0;
        end else if (!mmcm_locked) begin
            rst_shift <= 8'b0;
        end else begin
            rst_shift <= {rst_shift[6:0], 1'b1};
        end
    end

    // 通用寄存器访问 - 用于结果判断
    wire    [   31:0] x3 = alkaid_soc_top_0.u_core.u_gpr.regs[3];
    wire    [   31:0] pc = alkaid_soc_top_0.u_core.u_ifu.u_ifu_ifetch.pc_o;
    wire              sim_end_req;
    wire              sim_stdout_valid;
    wire    [    7:0] sim_stdout_data;
    wire              sim_dump_en;
    wire              unused_sim_outputs = &{1'b0, sim_end_req, sim_stdout_valid, sim_dump_en, sim_stdout_data};
    wire    [   31:0] gpio0_out;
    wire    [   31:0] gpio0_dir;
    wire    [   31:0] gpio1_out;
    wire    [   31:0] gpio1_dir;
    wire              unused_gpio_outputs = &{1'b0, gpio0_out, gpio0_dir, gpio1_out, gpio1_dir};

    // 计算ITCM的深度和字节大小
    localparam ITCM_DEPTH = (1 << (`ITCM_ADDR_WIDTH - 2));  // ITCM中的字数

    // 添加PC监控变量
    reg [31:0] pc_write_to_host_cnt;
    reg [31:0] cycle_count;
    reg [31:0] last_pc;  // 添加一个寄存器来存储上一次的PC值
    reg test_completed;  // 测试完成标志

    // 周期计数器 - 保持同步实现
    always @(posedge clk_100) begin
        if (!soc_rst_n) begin
            cycle_count <= 32'b0;
            last_pc     <= 32'b0;  // 初始化上一次的PC值
        end else begin
            cycle_count <= cycle_count + 1'b1;
            last_pc     <= pc;  // 在时钟边缘更新上一次的PC值，用于检测变化
        end
    end

    // PC监控逻辑
    always @(posedge clk_100) begin
        if (!soc_rst_n) begin
            pc_write_to_host_cnt <= 32'b0;
            test_completed <= 1'b0;
            led_pass <= 1'b0;
            led_fail <= 1'b0;
        end else begin
            // 检测PC到达指定地址
            if (pc == `PC_WRITE_TOHOST && pc != last_pc) begin
                pc_write_to_host_cnt <= pc_write_to_host_cnt + 1'b1;
            end
            
            // 检测测试结束条件
            if (pc_write_to_host_cnt == 32'd8 && !test_completed) begin
                test_completed <= 1'b1;
                
                // 根据x3寄存器的值判断测试通过或失败
                if (x3 == 1) begin
                    led_pass <= 1'b1;  // 测试通过，点亮通过指示灯
                    led_fail <= 1'b0;
                end else begin
                    led_pass <= 1'b0;
                    led_fail <= 1'b1;  // 测试失败，点亮失败指示灯
                end
            end
        end
    end

    // 实例化顶层模块
    alioth_soc_top alkaid_soc_top_0 (
        .clk           (clk_100),
        .rst_n         (soc_rst_n),
        .uart0_rxd_i   (uart0_rxd),
        .uart0_txd_o   (uart0_txd),
        .gpio0_in_i    (32'b0),
        .gpio0_out_o   (gpio0_out),
        .gpio0_dir_o   (gpio0_dir),
        .gpio1_in_i    (32'b0),
        .gpio1_out_o   (gpio1_out),
        .gpio1_dir_o   (gpio1_dir),
        .low_speed_clk_i(clk_100),
        .sim_end_req_o (sim_end_req),
        .sim_stdout_valid_o(sim_stdout_valid),
        .sim_stdout_data_o(sim_stdout_data),
        .sim_dump_en_o (sim_dump_en)
    );

endmodule
