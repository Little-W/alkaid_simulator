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
`define PC_WRITE_TOHOST 32'h80000040
`endif

`define ITCM alkaid_soc_top_0.u_imem.ram_inst
`define DTCM alkaid_soc_top_0.u_dmem.ram_inst

`define inst_commit_valid alkaid_soc_top_0.u_core.retire_valid0
`define inst_commit_id 0
`define inst_wb_data alkaid_soc_top_0.u_core.retire_data0
`define inst_wb_waddr alkaid_soc_top_0.u_core.retire_arch0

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
    wire [31:0] x3 = alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[3];
    // 添加通用寄存器监控 - 用于结果判断
    wire [31:0] pc = alkaid_soc_top_0.u_core.debug_commit_pc;
    wire [31:0] csr_cyclel = alkaid_soc_top_0.u_core.u_csr.cycle[31:0];
    wire [31:0] csr_cycleh = alkaid_soc_top_0.u_core.u_csr.cycleh[31:0];
    wire [31:0] csr_instret = alkaid_soc_top_0.u_core.u_csr.minstret[31:0];
    wire swi = alkaid_soc_top_0.u_clint.soft_irq;
    wire timer_irq = alkaid_soc_top_0.u_clint.timer_irq;
    wire [10:0] irq_sources = alkaid_soc_top_0.u_plic.irq_sources;  // 修改为11位
    wire irq_valid = alkaid_soc_top_0.u_plic.irq_valid;


    integer r;
    reg [8*300:1] testcase;
    integer dumpwave;

    // 计算ITCM和DTCM的深度和字节大小
    localparam ITCM_DEPTH = (1 << (`ITCM_ADDR_WIDTH - 2));  // ITCM中的字数
    localparam ITCM_BYTE_SIZE = ITCM_DEPTH * 4;  // 总字节数
    localparam DTCM_DEPTH = (1 << (`DTCM_ADDR_WIDTH - 2));  // DTCM中的字数
    localparam DTCM_BYTE_SIZE = DTCM_DEPTH * 4;  // 总字节数

    // 创建与ITCM和DTCM容量相同的临时字节数组
    reg     [ 7:0] itcm_prog_mem                                             [0:ITCM_BYTE_SIZE-1];
    reg     [ 7:0] dtcm_prog_mem                                             [0:DTCM_BYTE_SIZE-1];
    integer        i;

    wire    [63:0] cycle = {csr_cycleh, csr_cyclel};  // 合并cycle高低位
    wire    [31:0] current_cycle = csr_cyclel[31:0];
    wire    [31:0] current_cycleh = csr_cycleh[31:0];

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
    reg [63:0] perf_frontend_empty_cycles;
    reg [63:0] perf_serial_block_cycles;
    reg [63:0] perf_backend_block_cycles;
    reg [63:0] perf_rename_block_cycles;
    reg [63:0] perf_iq_block_cycles;
    reg [63:0] perf_rob_block_cycles;
    reg [63:0] perf_rob_empty_no_retire_cycles;
    reg [63:0] perf_rob_wait_no_retire_cycles;
    reg [63:0] perf_store_head_wait_cycles;
    reg [63:0] perf_issue_empty_cycles;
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
            perf_frontend_empty_cycles <= 0;
            perf_serial_block_cycles <= 0;
            perf_backend_block_cycles <= 0;
            perf_rename_block_cycles <= 0;
            perf_iq_block_cycles <= 0;
            perf_rob_block_cycles <= 0;
            perf_rob_empty_no_retire_cycles <= 0;
            perf_rob_wait_no_retire_cycles <= 0;
            perf_store_head_wait_cycles <= 0;
            perf_issue_empty_cycles <= 0;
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
            perf_frontend_empty_cycles <= 0;
            perf_serial_block_cycles <= 0;
            perf_backend_block_cycles <= 0;
            perf_rename_block_cycles <= 0;
            perf_iq_block_cycles <= 0;
            perf_rob_block_cycles <= 0;
            perf_rob_empty_no_retire_cycles <= 0;
            perf_rob_wait_no_retire_cycles <= 0;
            perf_store_head_wait_cycles <= 0;
            perf_issue_empty_cycles <= 0;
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
            $display("OOO_DISPATCH_STALL frontend_empty=%0d serial_block=%0d backend_block=%0d rename_block=%0d iq_block=%0d rob_block=%0d",
                     perf_frontend_empty_cycles, perf_serial_block_cycles,
                     perf_backend_block_cycles, perf_rename_block_cycles,
                     perf_iq_block_cycles, perf_rob_block_cycles);
            $display("OOO_RETIRE_STALL rob_empty=%0d rob_wait=%0d store_head_wait=%0d issue_empty=%0d",
                     perf_rob_empty_no_retire_cycles,
                     perf_rob_wait_no_retire_cycles,
                     perf_store_head_wait_cycles, perf_issue_empty_cycles);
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
            perf_frontend_empty_cycles <= perf_frontend_empty_cycles +
                !alkaid_soc_top_0.u_core.u_pipeline.queue_valid0;
            perf_serial_block_cycles <= perf_serial_block_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.queue_valid0 &&
                 (alkaid_soc_top_0.u_core.u_pipeline.unsupported0 ||
                  alkaid_soc_top_0.u_core.u_pipeline.serial_busy ||
                  alkaid_soc_top_0.u_core.u_pipeline.pending_sync_valid));
            perf_backend_block_cycles <= perf_backend_block_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_dispatch_valid0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.backend_ready);
            perf_rename_block_cycles <= perf_rename_block_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_dispatch_valid0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.u_backend.rename_ready);
            perf_iq_block_cycles <= perf_iq_block_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_dispatch_valid0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.u_backend.iq_ready);
            perf_rob_block_cycles <= perf_rob_block_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_dispatch_valid0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.u_backend.rob_ready);
            perf_rob_empty_no_retire_cycles <=
                perf_rob_empty_no_retire_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_rob_count == 0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.serial_done);
            perf_rob_wait_no_retire_cycles <= perf_rob_wait_no_retire_cycles +
                (alkaid_soc_top_0.u_core.u_pipeline.backend_rob_count != 0 &&
                 !alkaid_soc_top_0.u_core.retire_valid0 &&
                 !alkaid_soc_top_0.u_core.u_pipeline.serial_done);
            perf_store_head_wait_cycles <= perf_store_head_wait_cycles +
                alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_rob.store_head_valid_o;
            perf_issue_empty_cycles <= perf_issue_empty_cycles +
                !alkaid_soc_top_0.u_core.u_pipeline.u_backend.issue_valid0;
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
    reg         test_summary_printed;
    real        ipc;

    // 不再自己维护周期和指令计数，直接从CSR获取
    wire [31:0] current_instructions = csr_instret[31:0];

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
            test_summary_printed <= 1'b0;
        end else begin
            if (retire_tohost0 || retire_tohost1) begin
                pc_write_to_host_cnt <= pc_write_to_host_cnt +
                                        retire_tohost0 + retire_tohost1;
                if (pc_write_to_host_flag == 1'b0) begin
                    pc_write_to_host_cycle <= current_cycle;
                    pc_write_to_host_flag  <= 1'b1;
                end
            end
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
    reg [31:0] pc_last;
    reg [ 7:0] pc_stuck_cnt;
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

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_last      <= 32'b0;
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
                $display("storeq: valid=%b ready=%b issued=%b responded=%b state=%0d active_tag=%0d responses=%0d head=%b/%0d query=%b tag=%0d addr=0x%08x safe=%b fmask=%b fdata=%08x",
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.valid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.ready,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.issued,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.responded,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.state,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.active_tag,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.resp_count,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.store_head_valid,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.store_head_tag,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_valid_i,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_rob_tag_i,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_addr_i,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_safe_o,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_forward_mask_o,
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.load_query_forward_data_o);
                $display("storeq tags=%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d addrs=%08x,%08x,%08x,%08x,%08x,%08x,%08x,%08x",
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[0],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[1],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[2],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[3],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[4],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[5],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[6],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.stored_tag[7],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[0],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[1],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[2],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[3],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[4],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[5],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[6],
                         alkaid_soc_top_0.u_core.u_pipeline.u_backend.u_store_unit.addr[7]);
                $display("interconnect read: active=%b sel=%b imem=%0d dmem=%0d dm=%0d apb=%0d clint=%0d plic=%0d",
                         alkaid_soc_top_0.u_axi_interconnect.m1_active_r,
                         alkaid_soc_top_0.u_axi_interconnect.m1_slave_sel_r,
                         alkaid_soc_top_0.u_axi_interconnect.m1_imem_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_dm_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_apb_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_clint_r_outstanding_cnt,
                         alkaid_soc_top_0.u_axi_interconnect.m1_plic_r_outstanding_cnt);
                $display("M1 AXI: aw=%b/%b addr=0x%08x w=%b/%b b=%b/%b ar=%b/%b addr=0x%08x r=%b/%b",
                         alkaid_soc_top_0.M1_AXI_AWVALID,
                         alkaid_soc_top_0.M1_AXI_AWREADY,
                         alkaid_soc_top_0.M1_AXI_AWADDR,
                         alkaid_soc_top_0.M1_AXI_WVALID,
                         alkaid_soc_top_0.M1_AXI_WREADY,
                         alkaid_soc_top_0.M1_AXI_BVALID,
                         alkaid_soc_top_0.M1_AXI_BREADY,
                         alkaid_soc_top_0.M1_AXI_ARVALID,
                         alkaid_soc_top_0.M1_AXI_ARREADY,
                         alkaid_soc_top_0.M1_AXI_ARADDR,
                         alkaid_soc_top_0.M1_AXI_RVALID,
                         alkaid_soc_top_0.M1_AXI_RREADY);
                $display("GPR: gp=0x%08x t5=0x%08x",
                         alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[3],
                         alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[30]);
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
        for (i = 0; i < ITCM_DEPTH; i = i + 1) begin  // 遍历ITCM的每个字
            `ITCM.mem_r[i] = {
                itcm_prog_mem[i*4+3],
                itcm_prog_mem[i*4+2],
                itcm_prog_mem[i*4+1],
                itcm_prog_mem[i*4+0]
            };
        end

        // 处理小端序格式并更新到DTCM
        for (i = 0; i < DTCM_DEPTH; i = i + 1) begin  // 遍历DTCM的每个字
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
    end

`ifdef ENABLE_PC_WRITE_TOHOST
    // 对pc_write_to_host_cnt的变化进行监控
    always @(posedge clk) begin
        if (rst_n && !test_summary_printed && pc_write_to_host_cnt == 32'd2) begin
            test_summary_printed <= 1'b1;
            // 计算IPC - 使用CSR计数器
            ipc = (current_instructions > 0 && current_cycle > 0) ? 
                (current_instructions * 1.0) / current_cycle : 0.0;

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
                $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_pipeline.u_gpr.regs[r]);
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
