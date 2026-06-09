`define verilator5
`define verilator5
`define DISABLE_TIMEOUT
`timescale 1 ns / 1 ps

`include "defines.svh"

`ifdef JTAGVPI
`define NO_TIMEOUT
`endif

// 宏定义控制寄存器调试输出
// `define DEBUG_DISPLAY_REGS 1
// `define ENABLE_IRQ_MONITOR // 监控IRQ相关信号变化
// `define ENABLE_EXT_IRQ_MONITOR // 监控外部中断源变化 
`define ENABLE_DUMP_EN
// ToHost程序地址,用于监控测试是否结束
`ifdef ENABLE_PC_WRITE_TOHOST
`define PC_WRITE_TOHOST `INST_ADDR_WIDTH'h8000_0040
`endif

`define ITCM alkaid_soc_top_0.u_imem.ram_inst
`define DTCM alkaid_soc_top_0.u_dmem.ram_inst

`define inst_commit_valid alkaid_soc_top_0.u_core.u_wbu.commit_valid_o
`define inst_commit_id alkaid_soc_top_0.u_core.u_wbu.commit_id_o
`define inst_wb_data alkaid_soc_top_0.u_core.u_wbu.reg_wdata_o
`define inst_wb_waddr alkaid_soc_top_0.u_core.u_wbu.reg_waddr_o
`define inst_fifo alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_entry

// 支持dump使能区间
parameter DUMP_START_CYCLE = 133262798;
parameter DUMP_END_CYCLE = 136262728;  // 可根据需要修改，默认最大32位无符号数

module tb_top (
    input clk,
    input rst_n,

    // JTAG接口作为外部输入
    input  tck_i,
    input  tms_i,
    input  tdi_i,
    output tdo_o,
    output dump_en, // dump_en输出端口

    // UART接口引脚
    output uart_tx,
    input  uart_rx
);

    // 通用寄存器访问 - 仅用于错误信息显示
    wire [`REG_DATA_WIDTH-1:0] x3 = alkaid_soc_top_0.u_core.u_gpr.regs[3];
    // 添加通用寄存器监控 - 用于结果判断
    wire [`INST_ADDR_WIDTH-1:0] pc = alkaid_soc_top_0.u_core.u_dispatch.pipe_inst_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] if_pc = alkaid_soc_top_0.u_core.u_ifu.u_ifu_ifetch.pc_o;
    wire [`INST_ADDR_WIDTH-1:0] if_inst_addr = alkaid_soc_top_0.u_core.u_ifu.inst_addr_o;
    wire [`INST_DATA_WIDTH-1:0] if_inst = alkaid_soc_top_0.u_core.u_ifu.inst_o;
    wire if_inst_valid = alkaid_soc_top_0.u_core.u_ifu.inst_valid_o;
    wire if_arvalid = alkaid_soc_top_0.u_core.M0_AXI_ARVALID;
    wire if_arready = alkaid_soc_top_0.u_core.M0_AXI_ARREADY;
    wire if_rvalid = alkaid_soc_top_0.u_core.M0_AXI_RVALID;
    wire if_rready = alkaid_soc_top_0.u_core.M0_AXI_RREADY;
    wire if_jump_flag = alkaid_soc_top_0.u_core.u_ifu.jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] if_jump_addr = alkaid_soc_top_0.u_core.u_ifu.jump_addr;
    wire if_branch_taken = alkaid_soc_top_0.u_core.u_ifu.branch_taken;
    wire [`INST_ADDR_WIDTH-1:0] if_branch_addr = alkaid_soc_top_0.u_core.u_ifu.branch_addr;
    wire ctrl_jump_flag = alkaid_soc_top_0.u_core.ctrl_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] ctrl_jump_addr = alkaid_soc_top_0.u_core.ctrl_jump_addr_o;
    wire [31:0] csr_cyclel = alkaid_soc_top_0.u_core.u_csr.cycle[31:0];
    wire [31:0] csr_cycleh = alkaid_soc_top_0.u_core.u_csr.cycleh[31:0];
    wire [31:0] csr_instret = alkaid_soc_top_0.u_core.u_csr.minstret[31:0];
    wire swi = alkaid_soc_top_0.u_clint.soft_irq;
    wire timer_irq = alkaid_soc_top_0.u_clint.timer_irq;
    wire [10:0] irq_sources = alkaid_soc_top_0.u_plic.irq_sources;  // 修改为11位
    wire irq_valid = alkaid_soc_top_0.u_plic.irq_valid;


    integer r;
    integer h;
    reg [8*300:1] testcase;
    integer dumpwave;
    reg [3:0] commit_hist_ptr;
    reg [`INST_ADDR_WIDTH-1:0] commit_pc_hist   [0:15];
    reg [`INST_DATA_WIDTH-1:0] commit_inst_hist [0:15];

    // 计算ITCM和DTCM的深度和字节大小
    localparam BUS_BYTES = `BUS_DATA_WIDTH / 8;
    localparam BUS_ADDR_OFFSET = $clog2(BUS_BYTES);
    localparam ITCM_DEPTH = (1 << (`ITCM_ADDR_WIDTH - BUS_ADDR_OFFSET));  // ITCM中的总线字数
    localparam ITCM_BYTE_SIZE = ITCM_DEPTH * BUS_BYTES;  // 总字节数
    localparam DTCM_DEPTH = (1 << (`DTCM_ADDR_WIDTH - BUS_ADDR_OFFSET));  // DTCM中的总线字数
    localparam DTCM_BYTE_SIZE = DTCM_DEPTH * BUS_BYTES;  // 总字节数

    // 创建与ITCM和DTCM容量相同的临时字节数组
    reg     [ 7:0] itcm_prog_mem                                             [0:ITCM_BYTE_SIZE-1];
    reg     [ 7:0] dtcm_prog_mem                                             [0:DTCM_BYTE_SIZE-1];
    integer        i;
    integer        j;

    wire    [63:0] cycle = {csr_cycleh, csr_cyclel};  // 合并cycle高低位
    wire    [31:0] current_cycle = csr_cyclel[31:0];
    wire    [31:0] current_cycleh = csr_cycleh[31:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            commit_hist_ptr <= 4'd0;
            for (h = 0; h < 16; h = h + 1) begin
                commit_pc_hist[h]   <= {`INST_ADDR_WIDTH{1'b0}};
                commit_inst_hist[h] <= {`INST_DATA_WIDTH{1'b0}};
            end
        end else if (`inst_commit_valid) begin
            commit_pc_hist[commit_hist_ptr]   <= `inst_fifo[`inst_commit_id].inst_addr;
            commit_inst_hist[commit_hist_ptr] <= `inst_fifo[`inst_commit_id].inst;
            commit_hist_ptr <= commit_hist_ptr + 4'd1;
        end
    end

    // always @(posedge clk) begin
    //     if(`inst_commit_valid) begin
    //         // 仅在指令提交有效时更新
    //         $display("Cycle: %d, PC: 0x%08x, Inst: 0x%08x, Reg: x%02d, Data: 0x%08x",
    //                  current_cycle, `inst_fifo[`inst_commit_id].inst_addr,
    //                  `inst_fifo[`inst_commit_id].inst,
    //                  `inst_wb_waddr, `inst_wb_data);
    //     end
    // end

`ifdef ENABLE_DUMP_EN
    reg dump_en_reg;
    assign dump_en = dump_en_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dump_en_reg <= 1'b0;
        end else begin
            // 支持dump使能区间
            if (cycle >= DUMP_START_CYCLE && cycle < DUMP_END_CYCLE) dump_en_reg <= 1'b1;
            else dump_en_reg <= 1'b0;
        end
    end
`else
    assign dump_en = 1'b1;
`endif

`ifdef ENABLE_PC_WRITE_TOHOST
    // 添加PC监控变量
    reg  [31:0] pc_write_to_host_cnt;
    reg  [31:0] pc_write_to_host_cycle;
    reg         pc_write_to_host_flag;
    reg  [`INST_ADDR_WIDTH-1:0] last_pc;  // 保留用于监测PC变化
    reg         test_summary_printed;
    real        ipc;
    real        bp_dir_acc;
    real        bp_full_acc;

    // 不再自己维护周期和指令计数，直接从CSR获取
    wire [31:0] current_instructions = csr_instret[31:0];

    // 周期计数器 - 同步更新last_pc和tohost监控状态，避免pc异步触发额外delta收敛
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            last_pc <= {`INST_ADDR_WIDTH{1'b0}};
            pc_write_to_host_cnt <= 32'b0;
            pc_write_to_host_flag <= 1'b0;
            pc_write_to_host_cycle <= 32'b0;
            test_summary_printed <= 1'b0;
        end else begin
            if (pc == `PC_WRITE_TOHOST && pc != last_pc) begin
                pc_write_to_host_cnt <= pc_write_to_host_cnt + 1'b1;
                if (pc_write_to_host_flag == 1'b0) begin
                    pc_write_to_host_cycle <= current_cycle;  // 使用CSR获取的cycle值
                    pc_write_to_host_flag  <= 1'b1;
                end
            end
            last_pc <= pc;  // 仍然保留PC变化监测，用于触发to_host判断
        end
    end
`endif

    // 超时监控 - 使用mcycleh的最高位作为超时
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Reset logic
        end else begin
`ifndef NO_TIMEOUT
`ifndef DISABLE_TIMEOUT
            if (current_cycle[20] == 1'b1) begin
                $display("Time Out !!!");
                $finish;
            end
`endif
`endif
        end
    end

    // PC卡死检测相关变量
    reg [`INST_ADDR_WIDTH-1:0] pc_last;
    reg [ 7:0] pc_stuck_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_last      <= {`INST_ADDR_WIDTH{1'b0}};
            pc_stuck_cnt <= 8'b0;
        end else begin
            // PC stuck detection: if PC does not change for 100 cycles, terminate simulation
            if (pc == pc_last) begin
                pc_stuck_cnt <= pc_stuck_cnt + 1'b1;
            end else begin
                pc_stuck_cnt <= 8'b0;
                pc_last      <= pc;
            end
            if (pc_stuck_cnt >= 8'd100) begin
                $display(
                    "PC stuck detection: PC has not changed for 100 cycles, simulation terminated!");
                $display("Dispatch PC value when stuck: 0x%0h", pc_last);
                $display("IF PC: 0x%0h, IF inst_valid=%b, IF inst_addr=0x%0h, IF inst=0x%08x",
                         if_pc, if_inst_valid, if_inst_addr, if_inst);
                $display("IF AXI: ARVALID=%b ARREADY=%b RVALID=%b RREADY=%b",
                         if_arvalid, if_arready, if_rvalid, if_rready);
                $display("IF jump: jump=%b jump_addr=0x%0h branch_taken=%b branch_addr=0x%0h",
                         if_jump_flag, if_jump_addr, if_branch_taken, if_branch_addr);
                $display("CTRL jump: jump=%b jump_addr=0x%0h", ctrl_jump_flag, ctrl_jump_addr);
                for (h = 0; h < 16; h = h + 1) begin
                    $display("Commit hist[%0d]: PC=0x%0h INST=0x%08x",
                             h, commit_pc_hist[(commit_hist_ptr + h) & 4'hf],
                             commit_inst_hist[(commit_hist_ptr + h) & 4'hf]);
                end
                $finish;
            end
        end
    end

    // 测试用例解析
    initial begin
        $display("!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!");
        if ($value$plusargs("itcm_init=%s", testcase)) begin
            // 只输出有效的testcase内容
            display_testcase_name();
            $display("");
        end else begin
            $display("No itcm_init defined!");
            $finish;
        end

        // 初始化内存数组
        for (i = 0; i < ITCM_BYTE_SIZE; i = i + 1) begin
            itcm_prog_mem[i] = 8'h00;
        end
        for (i = 0; i < DTCM_BYTE_SIZE; i = i + 1) begin
            dtcm_prog_mem[i] = 8'h00;
        end

        // 从分割后的.verilog文件中读取字节数据
        $readmemh({testcase, "_itcm.verilog"}, itcm_prog_mem);
        $readmemh({testcase, "_dtcm.verilog"}, dtcm_prog_mem);

        // 处理小端序格式并更新到ITCM
        for (i = 0; i < ITCM_DEPTH; i = i + 1) begin  // 遍历ITCM的每个总线字
            `ITCM.mem_r[i] = {`BUS_DATA_WIDTH{1'b0}};
            for (j = 0; j < BUS_BYTES; j = j + 1) begin
                `ITCM.mem_r[i][j*8+:8] = itcm_prog_mem[i*BUS_BYTES+j];
            end
        end

        // 处理小端序格式并更新到DTCM
        for (i = 0; i < DTCM_DEPTH; i = i + 1) begin  // 遍历DTCM的每个总线字
            `DTCM.mem_r[i] = {`BUS_DATA_WIDTH{1'b0}};
            for (j = 0; j < BUS_BYTES; j = j + 1) begin
                `DTCM.mem_r[i][j*8+:8] = dtcm_prog_mem[i*BUS_BYTES+j];
            end
        end

        $display("Successfully loaded instructions to ITCM and data to DTCM");
        $display("ITCM 0x00: %h", `ITCM.mem_r[0]);
        $display("ITCM 0x01: %h", `ITCM.mem_r[1]);
        $display("ITCM 0x02: %h", `ITCM.mem_r[2]);
        $display("ITCM 0x03: %h", `ITCM.mem_r[3]);
        $display("ITCM 0x04: %h", `ITCM.mem_r[4]);
        $display("DTCM 0x00: %h", `DTCM.mem_r[0]);
        $display("DTCM 0x01: %h", `DTCM.mem_r[1]);
    end

`ifdef ENABLE_PC_WRITE_TOHOST
    // 对pc_write_to_host_cnt的变化进行监控
    always @(posedge clk) begin
        if (rst_n && !test_summary_printed && pc_write_to_host_cnt == 32'd2) begin
            test_summary_printed <= 1'b1;
            // 计算IPC - 使用CSR计数器
            ipc = (current_instructions > 0 && current_cycle > 0) ? 
                (current_instructions * 1.0) / current_cycle : 0.0;
            bp_dir_acc = (alkaid_soc_top_0.u_core.u_exu.u_bru.bp_total_cnt > 0) ?
                         (alkaid_soc_top_0.u_core.u_exu.u_bru.bp_dir_hit_cnt * 1.0) /
                             alkaid_soc_top_0.u_core.u_exu.u_bru.bp_total_cnt : 0.0;
            bp_full_acc = (alkaid_soc_top_0.u_core.u_exu.u_bru.bp_total_cnt > 0) ?
                          (alkaid_soc_top_0.u_core.u_exu.u_bru.bp_full_hit_cnt * 1.0) /
                              alkaid_soc_top_0.u_core.u_exu.u_bru.bp_total_cnt : 0.0;

            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~ Test Result Summary ~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            // 使用处理过的输出代替直接输出testcase
            $write("~TESTCASE: ");
            display_testcase_name();
            $display("~");
            $display("~~~~~~~~~~~~~~Total cycle_count value: %d ~~~~~~~~~~~~~", current_cycle);
            $display("~~~~~The test ending reached at cycle: %d ~~~~~~~~~~~~~",
                     pc_write_to_host_cycle);
            $display("~~~~~~~~~~Total instructions executed: %d ~~~~~~~~~~~~~",
                     current_instructions);
            $display("~~~~~~~~~~~~~~~~~~ IPC value: %.4f ~~~~~~~~~~~~~~~~~~", ipc);
            $display("~~~~~~~~~~~~ Branch prediction stats ~~~~~~~~~~~~~~~~~~~");
            $display("~BP_TOTAL: %0d  DIR_HIT: %0d  FULL_HIT: %0d ~~~~~~~~~~~~~",
                     alkaid_soc_top_0.u_core.u_exu.u_bru.bp_total_cnt,
                     alkaid_soc_top_0.u_core.u_exu.u_bru.bp_dir_hit_cnt,
                     alkaid_soc_top_0.u_core.u_exu.u_bru.bp_full_hit_cnt);
            $display("~BP_DIR_ACC: %.2f%%  BP_FULL_ACC: %.2f%% ~~~~~~~~~~~~~~",
                     bp_dir_acc * 100.0,
                     bp_full_acc * 100.0);
            $display("~~~~~~~~~~~~~~~The final x3 Reg value: %d ~~~~~~~~~~~~~", x3);
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");

            if (x3 == 1) begin
                $display("~~~~~~~~~~~~~~~~~~~ TEST_PASS ~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~ #####     ##     ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~ #    #   #  #   #       #     ~~~~~~~~~");
                $display("~~~~~~~~~ #    #  #    #   ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~ #####   ######       #       #~~~~~~~~~");
                $display("~~~~~~~~~ #       #    #  #    #  #    #~~~~~~~~~");
                $display("~~~~~~~~~ #       #    #   ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            end else begin
                $display("~~~~~~~~~~~~~~~~~~~ TEST_FAIL ~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~######    ##       #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#        #  #      #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#####   #    #     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       ######     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       #    #     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       #    #     #    ######~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("fail testnum = %2d", x3);
                for (r = 0; r < 32; r = r + 1)
                $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_gpr.regs[r]);
            end
            // 输出性能指标，方便脚本提取
            $display("PERF_METRIC: CYCLES=%-d INSTS=%-d IPC=%.4f", current_cycle,
                     current_instructions, ipc);
            $finish;
        end
    end
`endif

    // 添加一个任务来显示处理过的testcase名称
    task automatic display_testcase_name;
        integer       i;
        reg     [7:0] ch;
        reg           printing;

        printing = 0;

        // 跳过前导空格和空字符
        for (i = 300; i >= 1; i = i - 1) begin
            ch = testcase[i*8-:8];

            // 如果找到有效字符，开始打印
            if (!printing && ch != " " && ch != 8'h00 && ch != 8'h20) begin
                printing = 1;
            end

            // 如果处于打印模式且碰到结束字符，则停止
            if (printing && (ch == 8'h00 || ch == 8'h0A)) begin
                printing = 0;
                // 完成打印
                break;
            end

            // 处于打印模式且有有效字符时输出
            if (printing && ch >= 8'h20) begin
                $write("%c", ch);
            end
        end
    endtask

    /*
`ifdef JTAGVPI
    wire jtag_TDI;
    wire jtag_TDO;
    wire jtag_TCK;
    wire jtag_TMS;
    assign jtag_TDI = tdi_i;
    assign tdo_o    = jtag_TDO;
    assign jtag_TCK = tck_i;
    assign jtag_TMS = tms_i;
`else
    wire jtag_TDI = 1'b0;
    wire jtag_TDO;
    wire jtag_TCK = 1'b0;
    wire jtag_TMS = 1'b0;
    wire jtag_TRST = 1'b0;
`endif
    */

    // 主时钟64分频，生成低速时钟 lfextclk
    wire       lfextclk;
    reg  [5:0] cnt;
    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            cnt <= 0;
        end else begin
            cnt <= cnt + 1;
        end
    end
    assign lfextclk = cnt[5];

    // 实例化顶层模块
    alioth_soc_top alkaid_soc_top_0 (
        .clk            (clk),
        .rst_n          (rst_n),
        .low_speed_clk_i(lfextclk),
        // UART端口连接
        .uart0_txd_o    (uart_tx),
        .uart0_rxd_i    (uart_rx)
    );

    // 添加可选的寄存器调试输出功能
`ifdef DEBUG_DISPLAY_REGS
    // 监控GPR寄存器写入
    wire        write_gpr_reg = alkaid_soc_top_0.u_core.u_gpr.we_i;
    wire [ 4:0] write_gpr_addr = alkaid_soc_top_0.u_core.u_gpr.waddr_i;

    // 监控CSR寄存器写入
    wire        write_csr_reg = alkaid_soc_top_0.u_core.u_csr.we_i;
    wire [31:0] write_csr_addr = alkaid_soc_top_0.u_core.u_csr.waddr_i;

    always @(posedge clk) begin
        if (write_gpr_reg && (write_gpr_addr == 5'd31)) begin
            $display("\n");
            $display("GPR Register Status:");
            for (r = 0; r < 32; r = r + 1)
            $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_gpr.regs[r]);
        end else if (write_csr_reg && (write_csr_addr[11:0] == 12'hc00)) begin
            $display("\n");
            $display("CSR Register Status:");
            $display("cycle = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[31:0]);
            $display("cycleh = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[63:32]);
            $display("mtvec = 0x%x", alkaid_soc_top_0.u_core.u_csr.mtvec);
            $display("mstatus = 0x%x", alkaid_soc_top_0.u_core.u_csr.mstatus);
            $display("mepc = 0x%x", alkaid_soc_top_0.u_core.u_csr.mepc);
            $display("mie = 0x%x", alkaid_soc_top_0.u_core.u_csr.mie);
            $display("mcause = 0x%x", alkaid_soc_top_0.u_core.u_csr.mcause);
            $display("mscratch = 0x%x", alkaid_soc_top_0.u_core.u_csr.mscratch);
        end
    end
`endif

`ifdef ENABLE_IRQ_MONITOR
    // 监控swi变化并打印pc和cycle
    reg swi_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            swi_last <= 1'b0;
        end else begin
            if (swi != swi_last) begin
                $display("------------------------------------------------------------");
                $display("swi changed to %b at pc=0x%08x, cycle=%0d", swi, pc, cycle);
                $display("------------------------------------------------------------");
                swi_last <= swi;
            end
        end
    end

    // 监控timer_irq变化并打印pc和cycle
    reg timer_irq_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timer_irq_last <= 1'b0;
        end else begin
            if (timer_irq != timer_irq_last) begin
                $display("------------------------------------------------------------");
                $display("timer_irq changed to %b at pc=0x%08x, cycle=%0d", timer_irq, pc, cycle);
                $display("------------------------------------------------------------");
                timer_irq_last <= timer_irq;
            end
        end
    end
`endif

`ifdef ENABLE_EXT_IRQ_MONITOR
    // 监控irq_sources和irq_valid变化
    reg [10:0] irq_sources_last;  // 修改为11位
    reg        irq_valid_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            irq_sources_last <= 11'b0;  // 修改为11位
            irq_valid_last   <= 1'b0;
        end else begin
            if (irq_sources != irq_sources_last) begin
                $display("------------------------------------------------------------");
                $display("irq_sources changed to %b at pc=0x%08x, cycle=%0d", irq_sources, pc,
                         cycle);
                $display("------------------------------------------------------------");
                irq_sources_last <= irq_sources;
            end
            if (irq_valid != irq_valid_last) begin
                $display("------------------------------------------------------------");
                $display("irq_valid changed to %b at pc=0x%08x, cycle=%0d", irq_valid, pc, cycle);
                $display("------------------------------------------------------------");
                irq_valid_last <= irq_valid;
            end
        end
    end

`endif
endmodule
