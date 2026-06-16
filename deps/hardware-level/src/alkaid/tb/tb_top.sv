`timescale 1 ns / 1 ps

`include "defines.svh"

`ifdef JTAGVPI
`define NO_TIMEOUT
`endif

// 宏定义控制寄存器调试输出
// `define DEBUG_DISPLAY_REGS 1

// ToHost程序地址,用于监控测试是否结束
`define PC_WRITE_TOHOST 32'h80000040

`define ITCM alkaid_soc_top_0.u_imem.ram_inst
`define DTCM alkaid_soc_top_0.u_dmem.ram_inst

module tb_top ();
    // 定义信号
    reg  clk;
    reg  rst_n;

    // JTAG接口信号
    reg  tck_i;
    reg  tms_i;
    reg  tdi_i;
    wire tdo_o;

    // UART和GPIO接口信号
    reg         uart0_rxd_i;
    wire        uart0_txd_o;
    reg  [31:0] gpio0_in_i;
    wire [31:0] gpio0_out_o;
    wire [31:0] gpio0_dir_o;
    reg  [31:0] gpio1_in_i;
    wire [31:0] gpio1_out_o;
    wire [31:0] gpio1_dir_o;

    // 主时钟64分频，生成低速时钟 lfextclk
    wire       lfextclk;
    reg  [5:0] cnt;

    // 生成50MHz时钟信号
    always #10 clk = ~clk;

    // 通用寄存器访问 - 仅用于错误信息显示
    wire    [   31:0] x3 = alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[3];
    // 添加通用寄存器监控 - 用于结果判断
    wire    [   31:0] pc = alkaid_soc_top_0.u_core.debug_commit_pc;
    wire    [   31:0] csr_cycle = alkaid_soc_top_0.u_core.u_csr.mcycle[31:0];
    wire    [   31:0] csr_cycleh = alkaid_soc_top_0.u_core.u_csr.mcycleh[31:0];
    wire    [   31:0] csr_instret = alkaid_soc_top_0.u_core.u_csr.minstret[31:0];
    wire    [   63:0] cycle = {csr_cycleh, csr_cycle};
    wire    [  10:0] irq_sources = alkaid_soc_top_0.u_plic.irq_sources;
    wire              irq_valid = alkaid_soc_top_0.u_plic.irq_valid;
    wire              swi = alkaid_soc_top_0.u_clint.soft_irq;
    wire              timer_irq = alkaid_soc_top_0.u_clint.timer_irq;

    integer           r;
    reg     [8*300:1] testcase;
    integer           dumpwave;
    real              ipc;

    // 计算ITCM和DTCM的深度和字节大小
    localparam int unsigned ItcmDepth = (1 << (`ITCM_ADDR_WIDTH - 2));  // ITCM中的字数
    localparam int unsigned ItcmByteSize = ItcmDepth * 4;  // 总字节数
    localparam int unsigned DtcmDepth = (1 << (`DTCM_ADDR_WIDTH - 2));  // DTCM中的字数
    localparam int unsigned DtcmByteSize = DtcmDepth * 4;  // 总字节数

    // 创建与ITCM/DTCM容量相同的临时字节数组
    reg [7:0] itcm_prog_mem[ItcmByteSize];
    reg [7:0] dtcm_prog_mem[DtcmByteSize];
    integer i;

    // 添加PC监控变量
    reg [31:0] pc_write_to_host_cnt;
    reg [31:0] pc_write_to_host_cycle;
    reg pc_write_to_host_flag;

    // 不再自己维护周期和指令计数，直接从CSR获取
    wire [31:0] current_cycle = csr_cycle[31:0];
    wire [31:0] current_instructions = csr_instret[31:0];

    reg perf_window_enabled;
    reg perf_finish_enabled;
    reg perf_window_active;
    reg perf_window_done;
    reg [31:0] perf_start_pc;
    reg [31:0] perf_stop_pc;
    reg [63:0] perf_cycles;
    reg [63:0] perf_retired;
    reg [63:0] perf_issue_insts;
    reg [63:0] perf_dual_issue_cycles;
    reg [63:0] perf_retire_cycles;
    reg [63:0] perf_dual_retire_cycles;
    reg [63:0] perf_serial_insts;
    reg [63:0] perf_serial_loads;
    reg [63:0] perf_serial_stores;
    reg [63:0] perf_serial_jalr;
    reg [63:0] perf_serial_div;
    reg [63:0] perf_serial_system;
    reg [63:0] perf_serial_other;
    reg [63:0] perf_redirects;
    reg [63:0] perf_full_forward_loads;
    reg [63:0] perf_partial_forward_loads;
    reg [63:0] perf_load_store_overlap_cycles;
    reg [2:0] perf_max_outstanding_writes;

    initial begin
        perf_window_enabled =
            $value$plusargs("perf_start_pc=%h", perf_start_pc) &&
            $value$plusargs("perf_stop_pc=%h", perf_stop_pc);
        perf_finish_enabled = $test$plusargs("perf_finish");
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_window_active <= 1'b0;
            perf_window_done <= 1'b0;
            perf_cycles <= 0;
            perf_retired <= 0;
            perf_issue_insts <= 0;
            perf_dual_issue_cycles <= 0;
            perf_retire_cycles <= 0;
            perf_dual_retire_cycles <= 0;
            perf_serial_insts <= 0;
            perf_serial_loads <= 0;
            perf_serial_stores <= 0;
            perf_serial_jalr <= 0;
            perf_serial_div <= 0;
            perf_serial_system <= 0;
            perf_serial_other <= 0;
            perf_redirects <= 0;
            perf_full_forward_loads <= 0;
            perf_partial_forward_loads <= 0;
            perf_load_store_overlap_cycles <= 0;
            perf_max_outstanding_writes <= 0;
        end else if (perf_window_enabled && !perf_window_active &&
                     !perf_window_done && (pc == perf_start_pc)) begin
            perf_window_active <= 1'b1;
            perf_cycles <= 0;
            perf_retired <= 0;
            perf_issue_insts <= 0;
            perf_dual_issue_cycles <= 0;
            perf_retire_cycles <= 0;
            perf_dual_retire_cycles <= 0;
            perf_serial_insts <= 0;
            perf_serial_loads <= 0;
            perf_serial_stores <= 0;
            perf_serial_jalr <= 0;
            perf_serial_div <= 0;
            perf_serial_system <= 0;
            perf_serial_other <= 0;
            perf_redirects <= 0;
            perf_full_forward_loads <= 0;
            perf_partial_forward_loads <= 0;
            perf_load_store_overlap_cycles <= 0;
            perf_max_outstanding_writes <= 0;
            $display("OOO_PERF_BEGIN pc=0x%08x", pc);
        end else if (perf_window_active && (pc == perf_stop_pc)) begin
            perf_window_active <= 1'b0;
            perf_window_done <= 1'b1;
            $display("OOO_PERF cycles=%0d retired=%0d issue_insts=%0d dual_issue_cycles=%0d retire_cycles=%0d dual_retire_cycles=%0d serial_insts=%0d redirects=%0d",
                     perf_cycles, perf_retired, perf_issue_insts,
                     perf_dual_issue_cycles, perf_retire_cycles,
                     perf_dual_retire_cycles, perf_serial_insts,
                     perf_redirects);
            $display("OOO_SERIAL_CLASSES loads=%0d stores=%0d jalr=%0d div=%0d system=%0d other=%0d",
                     perf_serial_loads, perf_serial_stores, perf_serial_jalr,
                     perf_serial_div, perf_serial_system, perf_serial_other);
            $display("OOO_MEMORY_FORWARD full=%0d partial=%0d load_store_overlap=%0d max_outstanding_writes=%0d",
                     perf_full_forward_loads, perf_partial_forward_loads,
                     perf_load_store_overlap_cycles,
                     perf_max_outstanding_writes);
            if (perf_finish_enabled)
                $finish;
        end else if (perf_window_active) begin
            perf_cycles <= perf_cycles + 1;
            perf_retired <= perf_retired +
                alkaid_soc_top_0.u_core.retire_valid0 +
                alkaid_soc_top_0.u_core.retire_valid1 +
                alkaid_soc_top_0.u_core.u_pipeline.serial_done;
            perf_issue_insts <= perf_issue_insts +
                alkaid_soc_top_0.u_core.u_pipeline.u_backend.issue_valid0 +
                alkaid_soc_top_0.u_core.u_pipeline.u_backend.issue_valid1;
            perf_dual_issue_cycles <= perf_dual_issue_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.u_backend.issue_valid0 &&
                 alkaid_soc_top_0.u_core.u_pipeline.u_backend.issue_valid1);
            perf_retire_cycles <= perf_retire_cycles +
                (alkaid_soc_top_0.u_core.retire_valid0 ||
                 alkaid_soc_top_0.u_core.retire_valid1 ||
                 alkaid_soc_top_0.u_core.u_pipeline.serial_done);
            perf_dual_retire_cycles <= perf_dual_retire_cycles +
                (alkaid_soc_top_0.u_core.retire_valid0 &&
                 alkaid_soc_top_0.u_core.retire_valid1);
            perf_serial_insts <= perf_serial_insts +
                alkaid_soc_top_0.u_core.u_pipeline.serial_done;
            if (alkaid_soc_top_0.u_core.u_pipeline.serial_done) begin
                case (alkaid_soc_top_0.u_core.u_pipeline.serial_done_inst[6:0])
                    7'b0000011: perf_serial_loads <= perf_serial_loads + 1;
                    7'b0100011: perf_serial_stores <= perf_serial_stores + 1;
                    7'b1100111: perf_serial_jalr <= perf_serial_jalr + 1;
                    7'b1110011: perf_serial_system <= perf_serial_system + 1;
                    7'b0110011: begin
                        if ((alkaid_soc_top_0.u_core.u_pipeline.serial_done_inst[31:25] ==
                             7'b0000001) &&
                            alkaid_soc_top_0.u_core.u_pipeline.serial_done_inst[14])
                            perf_serial_div <= perf_serial_div + 1;
                        else
                            perf_serial_other <= perf_serial_other + 1;
                    end
                    default: perf_serial_other <= perf_serial_other + 1;
                endcase
            end
            perf_redirects <= perf_redirects +
                alkaid_soc_top_0.u_core.pipeline_redirect;
            perf_full_forward_loads <= perf_full_forward_loads +
                (alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.req_fire &&
                 alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.req_fully_forwarded);
            perf_partial_forward_loads <= perf_partial_forward_loads +
                (alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.req_fire &&
                 (alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.req_forward_mask_i != 0) &&
                 !alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.req_fully_forwarded);
            perf_load_store_overlap_cycles <= perf_load_store_overlap_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.u_backend.load_busy &&
                 alkaid_soc_top_0.u_core.u_pipeline.u_backend.store_busy);
            if (alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.resp_count >
                perf_max_outstanding_writes)
                perf_max_outstanding_writes <=
                    alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.resp_count;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt <= 6'b0;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end
    assign lfextclk = cnt[5];

`ifdef ENABLE_PC_WRITE_TOHOST
    wire retire_tohost0 = alkaid_soc_top_0.u_core.retire_valid0 &&
                          (alkaid_soc_top_0.u_core.retire_pc0 ==
                           `PC_WRITE_TOHOST);
    wire retire_tohost1 = alkaid_soc_top_0.u_core.retire_valid1 &&
                          (alkaid_soc_top_0.u_core.retire_pc1 ==
                           `PC_WRITE_TOHOST);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_write_to_host_cnt <= 32'b0;
            pc_write_to_host_flag <= 1'b0;
            pc_write_to_host_cycle <= 32'b0;
        end else if (retire_tohost0 || retire_tohost1) begin
            pc_write_to_host_cnt <= pc_write_to_host_cnt +
                                    retire_tohost0 + retire_tohost1;
            if (pc_write_to_host_flag == 1'b0) begin
                pc_write_to_host_cycle <= current_cycle;
                pc_write_to_host_flag  <= 1'b1;
            end
        end
    end
`endif

    always @(posedge clk) begin
        if (!rst_n) begin
            // Reset state handled in initial block.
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

    reg [31:0] pc_last;
    reg [7:0]  pc_stuck_cnt;
    reg bus_debug_enabled;

    initial bus_debug_enabled = $test$plusargs("bus_debug");

    always @(posedge clk) begin
        if (rst_n && bus_debug_enabled &&
            ((alkaid_soc_top_0.M1_AXI_ARVALID &&
              alkaid_soc_top_0.M1_AXI_ARREADY) ||
             (alkaid_soc_top_0.M1_AXI_RVALID &&
              alkaid_soc_top_0.M1_AXI_RREADY) ||
             alkaid_soc_top_0.u_core.u_pipeline.pipeline_flush)) begin
            $display("BUSDBG pc=%08x flush=%b serial=%b ar=%b/%b addr=%08x r=%b/%b entries=%0d send=%0d out=%0d discard=%0d active=%b sel=%b",
                     pc,
                     alkaid_soc_top_0.u_core.u_pipeline.pipeline_flush,
                     alkaid_soc_top_0.u_core.u_pipeline.serial_busy,
                     alkaid_soc_top_0.M1_AXI_ARVALID,
                     alkaid_soc_top_0.M1_AXI_ARREADY,
                     alkaid_soc_top_0.M1_AXI_ARADDR,
                     alkaid_soc_top_0.M1_AXI_RVALID,
                     alkaid_soc_top_0.M1_AXI_RREADY,
                     alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.entry_count,
                     alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.to_send_count,
                     alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.outstanding_beats,
                     alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.discard_beats,
                     alkaid_soc_top_0.u_axi_interconnect.m1_active_r,
                     alkaid_soc_top_0.u_axi_interconnect.m1_slave_sel_r);
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            pc_last      <= 32'b0;
            pc_stuck_cnt <= 8'b0;
        end else begin
            if (pc == pc_last) begin
                pc_stuck_cnt <= pc_stuck_cnt + 1'b1;
            end else begin
                pc_stuck_cnt <= 8'b0;
                pc_last      <= pc;
            end
            if (pc_stuck_cnt >= 8'd100) begin
                $display("PC stuck detection: PC has not changed for 100 cycles,");
                $display("simulation terminated!");
                $display("PC value when stuck: 0x%08x", pc_last);
                $display("queue: count=%0d head_pc=0x%08x head_inst=0x%08x",
                         alkaid_soc_top_0.u_core.u_pipeline.queue_count,
                         alkaid_soc_top_0.u_core.u_pipeline.queue_pc0,
                         alkaid_soc_top_0.u_core.u_pipeline.queue_inst0);
                $display("pipeline: backend_empty=%b pending_sync=%b serial_state=%0d",
                         alkaid_soc_top_0.u_core.u_pipeline.backend_empty_o,
                         alkaid_soc_top_0.u_core.u_pipeline.pending_sync_valid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_serial_exec.state);
                $display("loadq: entries=%0d to_send=%0d outstanding=%0d discard=%0d ar=%b/%b r=%b/%b",
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.entry_count,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.to_send_count,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.outstanding_beats,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_load_unit.discard_beats,
                         alkaid_soc_top_0.u_core.u_pipeline.backend_arvalid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.M_AXI_ARREADY,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.M_AXI_RVALID,
                         alkaid_soc_top_0.u_core.u_pipeline.backend_rready);
                $display("storeq: valid=%b ready=%b issued=%b responded=%b state=%0d active_tag=%0d responses=%0d head=%b/%0d",
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.valid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.ready,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.issued,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.responded,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.state,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.active_tag,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.resp_count,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.store_head_valid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.store_head_tag);
                $display("interconnect read: active=%b sel=%b imem=%0d dmem=%0d dm=%0d apb=%0d clint=%0d plic=%0d",
                         alkaid_soc_top_0.u_axi_interconnect.m1_active_r,
                         alkaid_soc_top_0.u_axi_interconnect.m1_slave_sel_r,
                         alkaid_soc_top_0.u_axi_interconnect.m1_imem_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_dm_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_apb_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_clint_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_plic_r_outstanding_cnt);
                $display("M1 AXI: aw=%b/%b addr=0x%08x w=%b/%b b=%b/%b ar=%b/%b r=%b/%b",
                         alkaid_soc_top_0.M1_AXI_AWVALID,
                         alkaid_soc_top_0.M1_AXI_AWREADY,
                         alkaid_soc_top_0.M1_AXI_AWADDR,
                         alkaid_soc_top_0.M1_AXI_WVALID,
                         alkaid_soc_top_0.M1_AXI_WREADY,
                         alkaid_soc_top_0.M1_AXI_BVALID,
                         alkaid_soc_top_0.M1_AXI_BREADY,
                         alkaid_soc_top_0.M1_AXI_ARVALID,
                         alkaid_soc_top_0.M1_AXI_ARREADY,
                         alkaid_soc_top_0.M1_AXI_RVALID,
                         alkaid_soc_top_0.M1_AXI_RREADY);
                $display("GPR: gp=0x%08x t5=0x%08x",
                         alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[3],
                         alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[30]);
                $finish;
            end
        end
    end

    initial begin
        clk = 0;
        rst_n = 0;
        tck_i = 0;
        tms_i = 0;
        tdi_i = 0;
        uart0_rxd_i = 1'b1;
        gpio0_in_i = 32'b0;
        gpio1_in_i = 32'b0;
        cnt = 6'b0;

`ifdef ENABLE_PC_WRITE_TOHOST
        pc_write_to_host_cnt  = 32'b0;
        pc_write_to_host_flag = 1'b0;
        pc_write_to_host_cycle = 32'b0;
`endif

        if ($value$plusargs("dumpwave=%d", dumpwave) && dumpwave != 0) begin
            $dumpfile("tb_top.vcd");
            $dumpvars(0, tb_top);
            $display("Dump waveform to VCD file enabled");
        end

        $display("!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!");
        if ($value$plusargs("itcm_init=%s", testcase)) begin
            $display("TB_TOP: itcm_init=%s", testcase);
            display_testcase_name();
            $display("");
        end else begin
            $display("No itcm_init defined!");
            $finish;
        end

        $display("TB_TOP: clearing temp buffers");
        for (i = 0; i < ItcmByteSize; i = i + 1) begin
            itcm_prog_mem[i] = 8'h00;
        end
        for (i = 0; i < DtcmByteSize; i = i + 1) begin
            dtcm_prog_mem[i] = 8'h00;
        end

        $display("TB_TOP: loading ITCM image");
        load_split_byte_file({testcase, "_itcm.verilog"}, 1);
        $display("TB_TOP: loading DTCM image");
        load_split_byte_file({testcase, "_dtcm.verilog"}, 0);

        $display("TB_TOP: copying into RAMs");
        #100;

        for (i = 0; i < ItcmDepth; i = i + 1) begin
            `ITCM.mem_r[i] = {
                itcm_prog_mem[i*4+3],
                itcm_prog_mem[i*4+2],
                itcm_prog_mem[i*4+1],
                itcm_prog_mem[i*4+0]
            };
        end

        for (i = 0; i < DtcmDepth; i = i + 1) begin
            `DTCM.mem_r[i] = {
                dtcm_prog_mem[i*4+3],
                dtcm_prog_mem[i*4+2],
                dtcm_prog_mem[i*4+1],
                dtcm_prog_mem[i*4+0]
            };
        end

        $display("Successfully loaded instructions to ITCM and data to DTCM");
        $display("ITCM 0x00: %h", `ITCM.mem_r[0]);
        $display("ITCM 0x01: %h", `ITCM.mem_r[1]);
        $display("ITCM 0x02: %h", `ITCM.mem_r[2]);
        $display("ITCM 0x03: %h", `ITCM.mem_r[3]);
        $display("ITCM 0x04: %h", `ITCM.mem_r[4]);
        $display("DTCM 0x00: %h", `DTCM.mem_r[0]);
        $display("DTCM 0x01: %h", `DTCM.mem_r[1]);

        #100;
        rst_n = 1;
    end

`ifdef ENABLE_PC_WRITE_TOHOST
    always @(pc_write_to_host_cnt) begin
        if (pc_write_to_host_cnt == 32'd2) begin
            ipc = (current_instructions > 0 && current_cycle > 0) ?
                  (current_instructions * 1.0) / current_cycle : 0.0;

            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~ Test Result Summary ~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $write("~TESTCASE: ");
            display_testcase_name();
            $display("~");
            $display("~~~~~~~~~~~~~~Total cycle_count value: %d ~~~~~~~~~~~~~", current_cycle);
            $display("~~~~~The test ending reached at cycle: %d ~~~~~~~~~~~~~",
                     pc_write_to_host_cycle);
            $display("~~~~~~~~~~Total instructions executed: %d ~~~~~~~~~~~~~",
                     current_instructions);
            $display("~~~~~~~~~~~~~~~~~~ IPC value: %.4f ~~~~~~~~~~~~~~~~~~", ipc);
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
                for (r = 0; r < 32; r = r + 1) begin
                    $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[r]);
                end
            end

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
            end

            // 处于打印模式且有有效字符时输出
            if (printing && ch >= 8'h20) begin
                $write("%c", ch);
            end
        end
    endtask

    task automatic load_split_byte_file;
        input reg [8*300:1] file_name;
        input integer        load_itcm;
        integer              fd;
        reg     [8*300:1]    line;
        integer              line_len;
        integer              current_addr;
        integer              next_addr;
        integer              byte_value;

        begin
            fd = $fopen(file_name, "r");
            if (fd == 0) begin
                $display("TB_TOP: failed to open %s", file_name);
                $finish;
            end

            current_addr = 0;
            while (!$feof(fd)) begin
                line = {8*300{1'b0}};
                line_len = $fgets(line, fd);

                if ($sscanf(line, "@%h", next_addr) == 1) begin
                    current_addr = next_addr;
                end else if ($sscanf(line, "%h", byte_value) == 1) begin
                    if (load_itcm != 0) begin
                        if (current_addr < ItcmByteSize) begin
                            itcm_prog_mem[current_addr] = byte_value[7:0];
                        end
                    end else begin
                        if (current_addr < DtcmByteSize) begin
                            dtcm_prog_mem[current_addr] = byte_value[7:0];
                        end
                    end
                    current_addr = current_addr + 1;
                end
            end

            $fclose(fd);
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

    // 实例化顶层模块
    alioth_soc_top alkaid_soc_top_0 (
        .clk            (clk),
        .rst_n          (rst_n),
        .uart0_rxd_i    (uart0_rxd_i),
        .uart0_txd_o    (uart0_txd_o),
        .gpio0_in_i     (gpio0_in_i),
        .gpio0_out_o    (gpio0_out_o),
        .gpio0_dir_o    (gpio0_dir_o),
        .gpio1_in_i     (gpio1_in_i),
        .gpio1_out_o    (gpio1_out_o),
        .gpio1_dir_o    (gpio1_dir_o),
        .low_speed_clk_i(lfextclk)
    );

    // 添加可选的寄存器调试输出功能
`ifdef DEBUG_DISPLAY_REGS
    // 监控GPR寄存器写入
    wire        write_gpr_reg = alkaid_soc_top_0.u_core.retire_valid0 &&
                                alkaid_soc_top_0.u_core.retire_we0;
    wire [ 4:0] write_gpr_addr = alkaid_soc_top_0.u_core.retire_arch0;

    // 监控CSR寄存器写入
    wire        write_csr_reg = alkaid_soc_top_0.u_core.u_csr.we_i;
    wire [31:0] write_csr_addr = alkaid_soc_top_0.u_core.u_csr.waddr_i;

    always @(posedge clk) begin
        if (write_gpr_reg && (write_gpr_addr == 5'd31)) begin
            $display("\n");
            $display("GPR Register Status:");
            for (r = 0; r < 32; r = r + 1)
            $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[r]);
        end else if (write_csr_reg && (write_csr_addr[11:0] == 12'hc00)) begin
            $display("\n");
            $display("CSR Register Status:");
            $display("cycle = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[31:0]);
            $display("cycleh = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycleh[31:0]);
            $display("mtvec = 0x%x", alkaid_soc_top_0.u_core.u_csr.mtvec);
            $display("mstatus = 0x%x", alkaid_soc_top_0.u_core.u_csr.mstatus);
            $display("mepc = 0x%x", alkaid_soc_top_0.u_core.u_csr.mepc);
            $display("mie = 0x%x", alkaid_soc_top_0.u_core.u_csr.mie);
            $display("mcause = 0x%x", alkaid_soc_top_0.u_core.u_csr.mcause);
            $display("mscratch = 0x%x", alkaid_soc_top_0.u_core.u_csr.mscratch);
        end
    end
`endif

endmodule : tb_top
