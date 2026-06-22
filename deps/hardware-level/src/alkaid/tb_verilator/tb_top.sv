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
    wire exu_req_bjp = alkaid_soc_top_0.u_core.u_exu.req_bjp_i;
    wire exu_bjp_jal = alkaid_soc_top_0.u_core.u_exu.bjp_op_jal_i;
    wire exu_bjp_jalr = alkaid_soc_top_0.u_core.u_exu.bjp_op_jalr_i;
    wire exu_bjp_beq = alkaid_soc_top_0.u_core.u_exu.bjp_op_beq_i;
    wire exu_bjp_bne = alkaid_soc_top_0.u_core.u_exu.bjp_op_bne_i;
    wire exu_bjp_blt = alkaid_soc_top_0.u_core.u_exu.bjp_op_blt_i;
    wire exu_bjp_bltu = alkaid_soc_top_0.u_core.u_exu.bjp_op_bltu_i;
    wire exu_bjp_bge = alkaid_soc_top_0.u_core.u_exu.bjp_op_bge_i;
    wire exu_bjp_bgeu = alkaid_soc_top_0.u_core.u_exu.bjp_op_bgeu_i;
    wire exu_bjp_pred = alkaid_soc_top_0.u_core.u_exu.is_pred_branch_i;
    wire exu_bjp_taken = alkaid_soc_top_0.u_core.u_exu.u_bru.branch_cond;
    wire exu_bjp_rollback = alkaid_soc_top_0.u_core.u_exu.u_bru.pred_rollback;
    wire exu_bjp_cond = exu_req_bjp && !exu_bjp_jal && !exu_bjp_jalr;
    wire exu_bjp_backward =
        alkaid_soc_top_0.u_core.u_exu.bjp_adder_result_i <
        alkaid_soc_top_0.u_core.u_exu.bjp_next_pc_i;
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
    wire    [31:0] current_instructions = csr_instret[31:0];
    localparam [`INST_ADDR_WIDTH-1:0] PROGRAM_DONE_PC = `INST_ADDR_WIDTH'h8000_004c;
    real ipc;
    real coremark_score;
    reg [31:0] perf_bjp_total;
    reg [31:0] perf_bjp_cond;
    reg [31:0] perf_bjp_taken;
    reg [31:0] perf_bjp_pred;
    reg [31:0] perf_bjp_rollback;
    reg [31:0] perf_bjp_false_pos;
    reg [31:0] perf_bjp_false_neg;
    reg [31:0] perf_bjp_fwd_false_pos;
    reg [31:0] perf_bjp_fwd_false_neg;
    reg [31:0] perf_bjp_back_false_pos;
    reg [31:0] perf_bjp_back_false_neg;
    reg [31:0] perf_beq_false_pos;
    reg [31:0] perf_beq_false_neg;
    reg [31:0] perf_bne_false_pos;
    reg [31:0] perf_bne_false_neg;
    reg [31:0] perf_blt_false_pos;
    reg [31:0] perf_blt_false_neg;
    reg [31:0] perf_bltu_false_pos;
    reg [31:0] perf_bltu_false_neg;
    reg [31:0] perf_bge_false_pos;
    reg [31:0] perf_bge_false_neg;
    reg [31:0] perf_bgeu_false_pos;
    reg [31:0] perf_bgeu_false_neg;
    reg [31:0] perf_bjp_jal;
    reg [31:0] perf_bjp_jalr;
    reg [31:0] perf_bjp_fwd;
    reg [31:0] perf_bjp_fwd_taken;
    reg [31:0] perf_bjp_back;
    reg [31:0] perf_bjp_back_taken;
    reg [31:0] perf_beq_taken;
    reg [31:0] perf_bne_taken;
    reg [31:0] perf_blt_taken;
    reg [31:0] perf_bltu_taken;
    reg [31:0] perf_bge_taken;
    reg [31:0] perf_bgeu_taken;
    reg [31:0] perf_fwd_beq;
    reg [31:0] perf_fwd_beq_taken;
    reg [31:0] perf_fwd_bne;
    reg [31:0] perf_fwd_bne_taken;
    reg [31:0] perf_fwd_blt;
    reg [31:0] perf_fwd_blt_taken;
    reg [31:0] perf_fwd_bltu;
    reg [31:0] perf_fwd_bltu_taken;
    reg [31:0] perf_fwd_bge;
    reg [31:0] perf_fwd_bge_taken;
    reg [31:0] perf_fwd_bgeu;
    reg [31:0] perf_fwd_bgeu_taken;
    reg [31:0] perf_ifu_ar_fire;
    reg [31:0] perf_ifu_r_fire;
    reg [31:0] perf_ifu_inst_valid;
    reg [31:0] perf_ifu_jump_flush;
    reg [31:0] perf_ifu_pc_stall;
    reg [31:0] perf_ifu_addr_full;
    reg [31:0] perf_ifu_req_full;
    reg [31:0] perf_ifu_inst_buffered;
    reg [31:0] perf_lsu_ar_fire;
    reg [31:0] perf_lsu_r_fire;
    reg [31:0] perf_lsu_aw_fire;
    reg [31:0] perf_lsu_w_fire;
    reg [31:0] perf_lsu_input_full;
    reg [31:0] perf_lsu_read_full;
    reg [31:0] perf_lsu_write_full;
    localparam [`INST_ADDR_WIDTH-1:0] COREMARK_TIMED_START_PC = `INST_ADDR_WIDTH'h8000_01bc;
    localparam [`INST_ADDR_WIDTH-1:0] COREMARK_TIMED_STOP_PC  = `INST_ADDR_WIDTH'h8000_0394;
    reg timed_region_seen_start;
    reg timed_region_seen_stop;
    reg [31:0] timed_cycle_start;
    reg [31:0] timed_cycle_stop;
    reg [31:0] timed_dispatch_issue_cur_start;
    reg [31:0] timed_dispatch_issue_wait_start;
    reg [31:0] timed_dispatch_capture_start;
    reg [31:0] timed_dispatch_qstall_start;
    reg [31:0] timed_dispatch_raw_start;
    reg [31:0] timed_dispatch_waw_start;
    reg [31:0] timed_dispatch_barrier_start;
    reg [31:0] timed_dispatch_bywait_start;
    reg [31:0] timed_dispatch_wait_not_ready_start;
    reg [31:0] timed_qstall_raw_start;
    reg [31:0] timed_qstall_waw_start;
    reg [31:0] timed_qstall_barrier_start;
    reg [31:0] timed_qstall_bywait_start;
    reg [31:0] timed_qstall_nonqueue_start;
    reg [31:0] timed_qstall_waitfull_start;
    reg [31:0] timed_load_qstall_alu_start;
    reg [31:0] timed_load_qstall_mem_start;
    reg [31:0] timed_load_qstall_bjp_start;
    reg [31:0] timed_load_capture_alu_start;
    reg [31:0] timed_load_capture_mem_start;
    reg [31:0] timed_lsu_bypass_alu_start;
    reg [31:0] timed_lsu_bypass_bjp_start;
    reg [31:0] timed_lsu_bypass_store_start;
    reg [31:0] timed_lsu_block_store_start;
    reg [31:0] timed_lsu_block_store_same_start;
    reg [31:0] timed_lsu_block_store_diff_start;
    reg [31:0] timed_lsu_latency_1_start;
    reg [31:0] timed_lsu_latency_2_start;
    reg [31:0] timed_lsu_latency_3_start;
    reg [31:0] timed_lsu_latency_4_start;
    reg [31:0] timed_lsu_latency_5p_start;
    reg [31:0] timed_pending_load_bjp_wait_start;
    reg [31:0] timed_pending_load_bjp_cur_alu_start;
    reg [31:0] timed_pending_load_bjp_alu_safe_start;
    reg [31:0] timed_pending_load_bjp_alu_regwe_start;
    reg [31:0] timed_pending_load_bjp_alu_order_only_start;
    reg [31:0] timed_pending_load_bjp_alu_raw_start;
    reg [31:0] timed_pending_load_bjp_alu_waw_start;
    reg [31:0] timed_pending_load_bjp_alu_depwait_start;
    reg [31:0] timed_pending_load_bjp_alu_struct_start;
    reg [31:0] timed_bjp_total_start;
    reg [31:0] timed_bjp_cond_start;
    reg [31:0] timed_bjp_pred_start;
    reg [31:0] timed_bjp_rollback_start;
    reg [31:0] timed_dispatch_issue_cur_stop;
    reg [31:0] timed_dispatch_issue_wait_stop;
    reg [31:0] timed_dispatch_capture_stop;
    reg [31:0] timed_dispatch_qstall_stop;
    reg [31:0] timed_dispatch_raw_stop;
    reg [31:0] timed_dispatch_waw_stop;
    reg [31:0] timed_dispatch_barrier_stop;
    reg [31:0] timed_dispatch_bywait_stop;
    reg [31:0] timed_dispatch_wait_not_ready_stop;
    reg [31:0] timed_qstall_raw_stop;
    reg [31:0] timed_qstall_waw_stop;
    reg [31:0] timed_qstall_barrier_stop;
    reg [31:0] timed_qstall_bywait_stop;
    reg [31:0] timed_qstall_nonqueue_stop;
    reg [31:0] timed_qstall_waitfull_stop;
    reg [31:0] timed_load_qstall_alu_stop;
    reg [31:0] timed_load_qstall_mem_stop;
    reg [31:0] timed_load_qstall_bjp_stop;
    reg [31:0] timed_load_capture_alu_stop;
    reg [31:0] timed_load_capture_mem_stop;
    reg [31:0] timed_lsu_bypass_alu_stop;
    reg [31:0] timed_lsu_bypass_bjp_stop;
    reg [31:0] timed_lsu_bypass_store_stop;
    reg [31:0] timed_lsu_block_store_stop;
    reg [31:0] timed_lsu_block_store_same_stop;
    reg [31:0] timed_lsu_block_store_diff_stop;
    reg [31:0] timed_lsu_latency_1_stop;
    reg [31:0] timed_lsu_latency_2_stop;
    reg [31:0] timed_lsu_latency_3_stop;
    reg [31:0] timed_lsu_latency_4_stop;
    reg [31:0] timed_lsu_latency_5p_stop;
    reg [31:0] timed_pending_load_bjp_wait_stop;
    reg [31:0] timed_pending_load_bjp_cur_alu_stop;
    reg [31:0] timed_pending_load_bjp_alu_safe_stop;
    reg [31:0] timed_pending_load_bjp_alu_regwe_stop;
    reg [31:0] timed_pending_load_bjp_alu_order_only_stop;
    reg [31:0] timed_pending_load_bjp_alu_raw_stop;
    reg [31:0] timed_pending_load_bjp_alu_waw_stop;
    reg [31:0] timed_pending_load_bjp_alu_depwait_stop;
    reg [31:0] timed_pending_load_bjp_alu_struct_stop;
    reg [31:0] timed_bjp_total_stop;
    reg [31:0] timed_bjp_cond_stop;
    reg [31:0] timed_bjp_pred_stop;
    reg [31:0] timed_bjp_rollback_stop;

    task automatic capture_timed_region_start;
        begin
            timed_cycle_start <= current_cycle;
            timed_dispatch_issue_cur_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_issue_current;
            timed_dispatch_issue_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_issue_wait;
            timed_dispatch_capture_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_current;
            timed_dispatch_qstall_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_queue_stall;
            timed_dispatch_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_raw_blocked;
            timed_dispatch_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_waw_blocked;
            timed_dispatch_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_blocked;
            timed_dispatch_bywait_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_blocked_by_wait;
            timed_dispatch_wait_not_ready_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_wait_not_ready;
            timed_qstall_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw;
            timed_qstall_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_waw;
            timed_qstall_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_barrier;
            timed_qstall_bywait_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_bywait;
            timed_qstall_nonqueue_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_nonqueueable;
            timed_qstall_waitfull_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_wait_full;
            timed_load_qstall_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_alu;
            timed_load_qstall_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mem;
            timed_load_qstall_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bjp;
            timed_load_capture_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_alu;
            timed_load_capture_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mem;
            timed_lsu_bypass_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_alu;
            timed_lsu_bypass_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_bjp;
            timed_lsu_bypass_store_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_store;
            timed_lsu_block_store_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_block_store;
            timed_lsu_block_store_same_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_same_word;
            timed_lsu_block_store_diff_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_diff_word;
            timed_lsu_latency_1_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_1;
            timed_lsu_latency_2_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_2;
            timed_lsu_latency_3_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_3;
            timed_lsu_latency_4_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_4;
            timed_lsu_latency_5p_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_5p;
            timed_pending_load_bjp_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_wait;
            timed_pending_load_bjp_cur_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_alu;
            timed_pending_load_bjp_alu_safe_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_safe;
            timed_pending_load_bjp_alu_regwe_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_regwe;
            timed_pending_load_bjp_alu_order_only_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_order_only;
            timed_pending_load_bjp_alu_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_raw;
            timed_pending_load_bjp_alu_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_waw;
            timed_pending_load_bjp_alu_depwait_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_depwait;
            timed_pending_load_bjp_alu_struct_start <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_struct;
            timed_bjp_total_start <= perf_bjp_total;
            timed_bjp_cond_start <= perf_bjp_cond;
            timed_bjp_pred_start <= perf_bjp_pred;
            timed_bjp_rollback_start <= perf_bjp_rollback;
        end
    endtask

    task automatic capture_timed_region_stop;
        begin
            timed_cycle_stop <= current_cycle;
            timed_dispatch_issue_cur_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_issue_current;
            timed_dispatch_issue_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_issue_wait;
            timed_dispatch_capture_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_current;
            timed_dispatch_qstall_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_queue_stall;
            timed_dispatch_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_raw_blocked;
            timed_dispatch_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_waw_blocked;
            timed_dispatch_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_blocked;
            timed_dispatch_bywait_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_blocked_by_wait;
            timed_dispatch_wait_not_ready_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_wait_not_ready;
            timed_qstall_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw;
            timed_qstall_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_waw;
            timed_qstall_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_barrier;
            timed_qstall_bywait_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_bywait;
            timed_qstall_nonqueue_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_nonqueueable;
            timed_qstall_waitfull_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_wait_full;
            timed_load_qstall_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_alu;
            timed_load_qstall_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mem;
            timed_load_qstall_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bjp;
            timed_load_capture_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_alu;
            timed_load_capture_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mem;
            timed_lsu_bypass_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_alu;
            timed_lsu_bypass_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_bjp;
            timed_lsu_bypass_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_store;
            timed_lsu_block_store_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_block_store;
            timed_lsu_block_store_same_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_same_word;
            timed_lsu_block_store_diff_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_diff_word;
            timed_lsu_latency_1_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_1;
            timed_lsu_latency_2_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_2;
            timed_lsu_latency_3_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_3;
            timed_lsu_latency_4_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_4;
            timed_lsu_latency_5p_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_5p;
            timed_pending_load_bjp_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_wait;
            timed_pending_load_bjp_cur_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_alu;
            timed_pending_load_bjp_alu_safe_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_safe;
            timed_pending_load_bjp_alu_regwe_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_regwe;
            timed_pending_load_bjp_alu_order_only_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_order_only;
            timed_pending_load_bjp_alu_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_raw;
            timed_pending_load_bjp_alu_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_waw;
            timed_pending_load_bjp_alu_depwait_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_depwait;
            timed_pending_load_bjp_alu_struct_stop <= alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_struct;
            timed_bjp_total_stop <= perf_bjp_total;
            timed_bjp_cond_stop <= perf_bjp_cond;
            timed_bjp_pred_stop <= perf_bjp_pred;
            timed_bjp_rollback_stop <= perf_bjp_rollback;
        end
    endtask

    task automatic print_timed_region_metrics;
        begin
            if (timed_region_seen_start && timed_region_seen_stop) begin
                $display("TIMED_REGION_METRIC: cycles=%0d issue_cur=%0d issue_wait=%0d capture=%0d qstall=%0d raw=%0d waw=%0d barrier=%0d bywait=%0d wait_not_ready=%0d",
                         timed_cycle_stop - timed_cycle_start,
                         timed_dispatch_issue_cur_stop - timed_dispatch_issue_cur_start,
                         timed_dispatch_issue_wait_stop - timed_dispatch_issue_wait_start,
                         timed_dispatch_capture_stop - timed_dispatch_capture_start,
                         timed_dispatch_qstall_stop - timed_dispatch_qstall_start,
                         timed_dispatch_raw_stop - timed_dispatch_raw_start,
                         timed_dispatch_waw_stop - timed_dispatch_waw_start,
                         timed_dispatch_barrier_stop - timed_dispatch_barrier_start,
                         timed_dispatch_bywait_stop - timed_dispatch_bywait_start,
                         timed_dispatch_wait_not_ready_stop - timed_dispatch_wait_not_ready_start);
                $display("TIMED_QSTALL_METRIC: raw=%0d waw=%0d barrier=%0d bywait=%0d nonqueue=%0d waitfull=%0d",
                         timed_qstall_raw_stop - timed_qstall_raw_start,
                         timed_qstall_waw_stop - timed_qstall_waw_start,
                         timed_qstall_barrier_stop - timed_qstall_barrier_start,
                         timed_qstall_bywait_stop - timed_qstall_bywait_start,
                         timed_qstall_nonqueue_stop - timed_qstall_nonqueue_start,
                         timed_qstall_waitfull_stop - timed_qstall_waitfull_start);
                $display("TIMED_LOAD_RAW: q_alu=%0d q_mem=%0d q_bjp=%0d cap_alu=%0d cap_mem=%0d lsu_byp_alu=%0d lsu_byp_bjp=%0d lsu_byp_store=%0d",
                         timed_load_qstall_alu_stop - timed_load_qstall_alu_start,
                         timed_load_qstall_mem_stop - timed_load_qstall_mem_start,
                         timed_load_qstall_bjp_stop - timed_load_qstall_bjp_start,
                         timed_load_capture_alu_stop - timed_load_capture_alu_start,
                         timed_load_capture_mem_stop - timed_load_capture_mem_start,
                         timed_lsu_bypass_alu_stop - timed_lsu_bypass_alu_start,
                         timed_lsu_bypass_bjp_stop - timed_lsu_bypass_bjp_start,
                         timed_lsu_bypass_store_stop - timed_lsu_bypass_store_start);
                $display("TIMED_LSU_DETAIL: block_store=%0d same_word=%0d diff_word=%0d lat1=%0d lat2=%0d lat3=%0d lat4=%0d lat5p=%0d",
                         timed_lsu_block_store_stop - timed_lsu_block_store_start,
                         timed_lsu_block_store_same_stop - timed_lsu_block_store_same_start,
                         timed_lsu_block_store_diff_stop - timed_lsu_block_store_diff_start,
                         timed_lsu_latency_1_stop - timed_lsu_latency_1_start,
                         timed_lsu_latency_2_stop - timed_lsu_latency_2_start,
                         timed_lsu_latency_3_stop - timed_lsu_latency_3_start,
                         timed_lsu_latency_4_stop - timed_lsu_latency_4_start,
                         timed_lsu_latency_5p_stop - timed_lsu_latency_5p_start);
                $display("TIMED_PENDING_LOAD_BJP: wait=%0d cur_alu=%0d alu_safe=%0d alu_regwe=%0d order_only=%0d alu_raw=%0d alu_waw=%0d alu_depwait=%0d alu_struct=%0d",
                         timed_pending_load_bjp_wait_stop - timed_pending_load_bjp_wait_start,
                         timed_pending_load_bjp_cur_alu_stop - timed_pending_load_bjp_cur_alu_start,
                         timed_pending_load_bjp_alu_safe_stop - timed_pending_load_bjp_alu_safe_start,
                         timed_pending_load_bjp_alu_regwe_stop - timed_pending_load_bjp_alu_regwe_start,
                         timed_pending_load_bjp_alu_order_only_stop - timed_pending_load_bjp_alu_order_only_start,
                         timed_pending_load_bjp_alu_raw_stop - timed_pending_load_bjp_alu_raw_start,
                         timed_pending_load_bjp_alu_waw_stop - timed_pending_load_bjp_alu_waw_start,
                         timed_pending_load_bjp_alu_depwait_stop - timed_pending_load_bjp_alu_depwait_start,
                         timed_pending_load_bjp_alu_struct_stop - timed_pending_load_bjp_alu_struct_start);
                $display("TIMED_BRANCH_METRIC: total=%0d cond=%0d pred=%0d rollback=%0d",
                         timed_bjp_total_stop - timed_bjp_total_start,
                         timed_bjp_cond_stop - timed_bjp_cond_start,
                         timed_bjp_pred_stop - timed_bjp_pred_start,
                         timed_bjp_rollback_stop - timed_bjp_rollback_start);
            end else begin
                $display("TIMED_REGION_METRIC: unavailable start=%0d stop=%0d",
                         timed_region_seen_start, timed_region_seen_stop);
            end
        end
    endtask

    wire timed_commit_valid = `inst_commit_valid;
    wire [`INST_ADDR_WIDTH-1:0] timed_commit_pc = `inst_fifo[`inst_commit_id].inst_addr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timed_region_seen_start <= 1'b0;
            timed_region_seen_stop <= 1'b0;
        end else begin
            if (timed_commit_valid && !timed_region_seen_start &&
                (timed_commit_pc == COREMARK_TIMED_START_PC)) begin
                timed_region_seen_start <= 1'b1;
                capture_timed_region_start();
            end
            if (timed_commit_valid && timed_region_seen_start &&
                !timed_region_seen_stop && (timed_commit_pc == COREMARK_TIMED_STOP_PC)) begin
                timed_region_seen_stop <= 1'b1;
                capture_timed_region_stop();
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_ifu_ar_fire <= 32'd0;
            perf_ifu_r_fire <= 32'd0;
            perf_ifu_inst_valid <= 32'd0;
            perf_ifu_jump_flush <= 32'd0;
            perf_ifu_pc_stall <= 32'd0;
            perf_ifu_addr_full <= 32'd0;
            perf_ifu_req_full <= 32'd0;
            perf_ifu_inst_buffered <= 32'd0;
            perf_lsu_ar_fire <= 32'd0;
            perf_lsu_r_fire <= 32'd0;
            perf_lsu_aw_fire <= 32'd0;
            perf_lsu_w_fire <= 32'd0;
            perf_lsu_input_full <= 32'd0;
            perf_lsu_read_full <= 32'd0;
            perf_lsu_write_full <= 32'd0;
        end else begin
            if (if_arvalid && if_arready) perf_ifu_ar_fire <= perf_ifu_ar_fire + 32'd1;
            if (if_rvalid && if_rready) perf_ifu_r_fire <= perf_ifu_r_fire + 32'd1;
            if (if_inst_valid) perf_ifu_inst_valid <= perf_ifu_inst_valid + 32'd1;
            if (if_jump_flag) perf_ifu_jump_flush <= perf_ifu_jump_flush + 32'd1;
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.pc_stall_o) begin
                perf_ifu_pc_stall <= perf_ifu_pc_stall + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.addr_fifo_full) begin
                perf_ifu_addr_full <= perf_ifu_addr_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.req_id_fifo_full) begin
                perf_ifu_req_full <= perf_ifu_req_full + 32'd1;
            end
            if (!alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.inst_fifo_empty) begin
                perf_ifu_inst_buffered <= perf_ifu_inst_buffered + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_ARVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_ARREADY) begin
                perf_lsu_ar_fire <= perf_lsu_ar_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_RVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_RREADY) begin
                perf_lsu_r_fire <= perf_lsu_r_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_AWVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_AWREADY) begin
                perf_lsu_aw_fire <= perf_lsu_aw_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_WVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_WREADY) begin
                perf_lsu_w_fire <= perf_lsu_w_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.input_fifo_full) begin
                perf_lsu_input_full <= perf_lsu_input_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_full) begin
                perf_lsu_read_full <= perf_lsu_read_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.write_fifo_full) begin
                perf_lsu_write_full <= perf_lsu_write_full + 32'd1;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_bjp_total <= 32'd0;
            perf_bjp_cond <= 32'd0;
            perf_bjp_taken <= 32'd0;
            perf_bjp_pred <= 32'd0;
            perf_bjp_rollback <= 32'd0;
            perf_bjp_false_pos <= 32'd0;
            perf_bjp_false_neg <= 32'd0;
            perf_bjp_fwd_false_pos <= 32'd0;
            perf_bjp_fwd_false_neg <= 32'd0;
            perf_bjp_back_false_pos <= 32'd0;
            perf_bjp_back_false_neg <= 32'd0;
            perf_beq_false_pos <= 32'd0;
            perf_beq_false_neg <= 32'd0;
            perf_bne_false_pos <= 32'd0;
            perf_bne_false_neg <= 32'd0;
            perf_blt_false_pos <= 32'd0;
            perf_blt_false_neg <= 32'd0;
            perf_bltu_false_pos <= 32'd0;
            perf_bltu_false_neg <= 32'd0;
            perf_bge_false_pos <= 32'd0;
            perf_bge_false_neg <= 32'd0;
            perf_bgeu_false_pos <= 32'd0;
            perf_bgeu_false_neg <= 32'd0;
            perf_bjp_jal <= 32'd0;
            perf_bjp_jalr <= 32'd0;
            perf_bjp_fwd <= 32'd0;
            perf_bjp_fwd_taken <= 32'd0;
            perf_bjp_back <= 32'd0;
            perf_bjp_back_taken <= 32'd0;
            perf_beq_taken <= 32'd0;
            perf_bne_taken <= 32'd0;
            perf_blt_taken <= 32'd0;
            perf_bltu_taken <= 32'd0;
            perf_bge_taken <= 32'd0;
            perf_bgeu_taken <= 32'd0;
            perf_fwd_beq <= 32'd0;
            perf_fwd_beq_taken <= 32'd0;
            perf_fwd_bne <= 32'd0;
            perf_fwd_bne_taken <= 32'd0;
            perf_fwd_blt <= 32'd0;
            perf_fwd_blt_taken <= 32'd0;
            perf_fwd_bltu <= 32'd0;
            perf_fwd_bltu_taken <= 32'd0;
            perf_fwd_bge <= 32'd0;
            perf_fwd_bge_taken <= 32'd0;
            perf_fwd_bgeu <= 32'd0;
            perf_fwd_bgeu_taken <= 32'd0;
        end else if (exu_req_bjp) begin
            perf_bjp_total <= perf_bjp_total + 32'd1;
            if (!exu_bjp_jal && !exu_bjp_jalr) perf_bjp_cond <= perf_bjp_cond + 32'd1;
            if (exu_bjp_taken) perf_bjp_taken <= perf_bjp_taken + 32'd1;
            if (exu_bjp_pred) perf_bjp_pred <= perf_bjp_pred + 32'd1;
            if (exu_bjp_rollback) perf_bjp_rollback <= perf_bjp_rollback + 32'd1;
            if (exu_bjp_cond && exu_bjp_pred && !exu_bjp_taken) begin
                perf_bjp_false_pos <= perf_bjp_false_pos + 32'd1;
                if (exu_bjp_backward) begin
                    perf_bjp_back_false_pos <= perf_bjp_back_false_pos + 32'd1;
                end else begin
                    perf_bjp_fwd_false_pos <= perf_bjp_fwd_false_pos + 32'd1;
                end
                if (exu_bjp_beq) perf_beq_false_pos <= perf_beq_false_pos + 32'd1;
                if (exu_bjp_bne) perf_bne_false_pos <= perf_bne_false_pos + 32'd1;
                if (exu_bjp_blt) perf_blt_false_pos <= perf_blt_false_pos + 32'd1;
                if (exu_bjp_bltu) perf_bltu_false_pos <= perf_bltu_false_pos + 32'd1;
                if (exu_bjp_bge) perf_bge_false_pos <= perf_bge_false_pos + 32'd1;
                if (exu_bjp_bgeu) perf_bgeu_false_pos <= perf_bgeu_false_pos + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_pred && exu_bjp_taken) begin
                perf_bjp_false_neg <= perf_bjp_false_neg + 32'd1;
                if (exu_bjp_backward) begin
                    perf_bjp_back_false_neg <= perf_bjp_back_false_neg + 32'd1;
                end else begin
                    perf_bjp_fwd_false_neg <= perf_bjp_fwd_false_neg + 32'd1;
                end
                if (exu_bjp_beq) perf_beq_false_neg <= perf_beq_false_neg + 32'd1;
                if (exu_bjp_bne) perf_bne_false_neg <= perf_bne_false_neg + 32'd1;
                if (exu_bjp_blt) perf_blt_false_neg <= perf_blt_false_neg + 32'd1;
                if (exu_bjp_bltu) perf_bltu_false_neg <= perf_bltu_false_neg + 32'd1;
                if (exu_bjp_bge) perf_bge_false_neg <= perf_bge_false_neg + 32'd1;
                if (exu_bjp_bgeu) perf_bgeu_false_neg <= perf_bgeu_false_neg + 32'd1;
            end
            if (exu_bjp_jal) perf_bjp_jal <= perf_bjp_jal + 32'd1;
            if (exu_bjp_jalr) perf_bjp_jalr <= perf_bjp_jalr + 32'd1;
            if (exu_bjp_cond && exu_bjp_backward) perf_bjp_back <= perf_bjp_back + 32'd1;
            if (exu_bjp_cond && !exu_bjp_backward) perf_bjp_fwd <= perf_bjp_fwd + 32'd1;
            if (exu_bjp_cond && exu_bjp_backward && exu_bjp_taken) begin
                perf_bjp_back_taken <= perf_bjp_back_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_taken) begin
                perf_bjp_fwd_taken <= perf_bjp_fwd_taken + 32'd1;
            end
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_beq) perf_beq_taken <= perf_beq_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bne) perf_bne_taken <= perf_bne_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_blt) perf_blt_taken <= perf_blt_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bltu) perf_bltu_taken <= perf_bltu_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bge) perf_bge_taken <= perf_bge_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bgeu) perf_bgeu_taken <= perf_bgeu_taken + 32'd1;
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_beq) begin
                perf_fwd_beq <= perf_fwd_beq + 32'd1;
                if (exu_bjp_taken) perf_fwd_beq_taken <= perf_fwd_beq_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bne) begin
                perf_fwd_bne <= perf_fwd_bne + 32'd1;
                if (exu_bjp_taken) perf_fwd_bne_taken <= perf_fwd_bne_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_blt) begin
                perf_fwd_blt <= perf_fwd_blt + 32'd1;
                if (exu_bjp_taken) perf_fwd_blt_taken <= perf_fwd_blt_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bltu) begin
                perf_fwd_bltu <= perf_fwd_bltu + 32'd1;
                if (exu_bjp_taken) perf_fwd_bltu_taken <= perf_fwd_bltu_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bge) begin
                perf_fwd_bge <= perf_fwd_bge + 32'd1;
                if (exu_bjp_taken) perf_fwd_bge_taken <= perf_fwd_bge_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bgeu) begin
                perf_fwd_bgeu <= perf_fwd_bgeu + 32'd1;
                if (exu_bjp_taken) perf_fwd_bgeu_taken <= perf_fwd_bgeu_taken + 32'd1;
            end
        end
    end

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

    reg commit_dbg;
    initial commit_dbg = $test$plusargs("commit_dbg");

    always @(posedge clk) begin
        if (commit_dbg && `inst_commit_valid) begin
            $display("COMMIT_DBG cyc=%0d cid=%0d pc=0x%08x inst=0x%08x rd=x%0d data=0x%08x",
                     current_cycle, `inst_commit_id,
                     `inst_fifo[`inst_commit_id].inst_addr,
                     `inst_fifo[`inst_commit_id].inst,
                     `inst_wb_waddr, `inst_wb_data);
        end
    end

`ifdef DEBUG_DISPLAY_REGS
    always @(posedge clk) begin
        if (`inst_commit_valid) begin
            $display("Cycle: %d, PC: 0x%08x, Inst: 0x%08x, Reg: x%02d, Data: 0x%08x",
                     current_cycle, `inst_fifo[`inst_commit_id].inst_addr,
                     `inst_fifo[`inst_commit_id].inst,
                     `inst_wb_waddr, `inst_wb_data);
        end
    end
`endif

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
    // 周期计数器 - 同步更新last_pc和tohost监控状态，避免pc异步触发额外delta收敛
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            last_pc <= {`INST_ADDR_WIDTH{1'b0}};
            pc_write_to_host_cnt <= 32'b0;
            pc_write_to_host_flag <= 1'b0;
            pc_write_to_host_cycle <= 32'b0;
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
                print_timed_region_metrics();
                $finish;
            end
`endif
`endif
        end
    end

    // PC卡死检测相关变量
    reg [`INST_ADDR_WIDTH-1:0] pc_last;
    localparam int unsigned PC_STUCK_LIMIT = `IS_RV64 ? 1024 : 100;
    reg [15:0] pc_stuck_cnt;
`ifdef ENABLE_PC_WRITE_TOHOST
    wire program_done_loop = 1'b0;
`else
    wire program_done_loop = (pc_last == PROGRAM_DONE_PC);
`endif

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_last      <= {`INST_ADDR_WIDTH{1'b0}};
            pc_stuck_cnt <= 16'b0;
        end else begin
            // PC stuck detection: allow long RV64 divide/rem chains to retire.
            if (pc == pc_last) begin
                pc_stuck_cnt <= pc_stuck_cnt + 1'b1;
            end else begin
                pc_stuck_cnt <= 16'b0;
                pc_last      <= pc;
            end
            if (pc_stuck_cnt >= PC_STUCK_LIMIT[15:0]) begin
                if (program_done_loop) begin
                    ipc = (current_instructions > 0 && current_cycle > 0) ?
                          (current_instructions * 1.0) / current_cycle : 0.0;
                    coremark_score = (current_cycle > 0) ?
                                     (100000000.0 / current_cycle) : 0.0;
                    $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                    $display("~~~~~~~~~~~~~ Program Done Loop Reached ~~~~~~~~~~~~~~~~");
                    $display("~~~~~~~~~~~~~~Total cycle_count value: %d ~~~~~~~~~~~~~",
                             current_cycle);
                    $display("~~~~~~~~~~Total instructions executed: %d ~~~~~~~~~~~~~",
                             current_instructions);
                    $display("~~~~~~~~~~~~~~~~~~ IPC value: %.4f ~~~~~~~~~~~~~~~~~~", ipc);
                    $display("PERF_METRIC: CYCLES=%-d INSTS=%-d IPC=%.4f", current_cycle,
                             current_instructions, ipc);
	                    $display("DISPATCH_METRIC: issue_cur=%0d issue_wait=%0d capture=%0d qstall=%0d raw=%0d waw=%0d barrier=%0d struct=%0d bywait=%0d wait_not_ready=%0d hdu_busy=%0d nonalu=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_current,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_wait,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_current,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_queue_stall,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_waw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_struct_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_blocked_by_wait,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_not_ready,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_hdu_busy,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_hdu_non_alu_busy);
	                    $display("DISPATCH_OOO_METRIC: window=%0d issue=%0d order=%0d dep=%0d waw=%0d barrier=%0d raw=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_window,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_current_ooo,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_block_order,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_block_dep,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_block_waw,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_block_barrier,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_ooo_block_raw);
	                    $display("DISPATCH_WAIT_METRIC: rs1=%0d rs2=%0d barrier=%0d dep_alu=%0d dep_mul=%0d dep_div=%0d dep_load=%0d dep_csr=%0d dep_other=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_rs1_not_ready,
	                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_rs2_not_ready,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_wait_dep_other);
                    $display("DISPATCH_QSTALL_METRIC: raw=%0d waw=%0d barrier=%0d bywait=%0d nonqueue=%0d waitfull=%0d struct=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_waw,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_bywait,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_nonqueueable,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_wait_full,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_struct);
                    $display("DISPATCH_BYWAIT_METRIC: order=%0d cur_barrier=%0d dep=%0d waw=%0d barrier_bjp=%0d barrier_full=%0d barrier_non_bjp=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_order,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_dep,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_waw,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_full,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp);
                    $display("BYWAIT_CURRENT_TYPE: bjp=%0d store=%0d csr=%0d sys=%0d illegal=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_store,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_sys,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bywait_current_illegal);
                    $display("BJP_BYWAIT_WAIT_GRP: alu=%0d mem_load=%0d mem_store=%0d mul=%0d div=%0d bjp=%0d csr=%0d sys=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mem_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mem_store,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_sys,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_other);
                    $display("BJP_BYWAIT_WAIT_DEP: alu=%0d mul=%0d div=%0d load=%0d csr=%0d other=%0d barrier=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_barrier);
                    $display("BARRIER_BUSY_TYPE: nonbjp_div=%0d nonbjp_load=%0d nonbjp_csr=%0d nonbjp_bjp=%0d nonbjp_other=%0d bjp_csr=%0d bjp_bjp=%0d bjp_other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_other);
                    $display("BYPASS_HOLD_METRIC: rs1=%0d rs2=%0d alu=%0d mul=%0d load=%0d csr=%0d other=%0d lsu_direct_rs1=%0d lsu_direct_rs2=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_rs1,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_rs2,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_bypass_hold_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_direct_rs1,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_direct_rs2);
                    $display("RAW_RELAY_CONSUMER_METRIC: alu=%0d bjp=%0d mul=%0d div=%0d csr=%0d mem_store=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_raw_relay_consumer_mem_store);
                    $display("LSU_BYPASS_CONSUMER: alu=%0d bjp=%0d store=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_store,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_other);
                    $display("ALU_RAW_METRIC: blocked=%0d qstall=%0d exu_bypass=%0d direct=%0d hold=%0d to_alu_blocked=%0d to_alu_qstall=%0d to_alu_bypass=%0d blocked_mem=%0d blocked_mul=%0d blocked_bjp=%0d blocked_other=%0d hold_miss=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_qstall,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_exu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_direct_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_bypass_hold,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_qstall,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_hold_miss);
                    $display("CURRENT_RAW_BY_TYPE: block_alu=%0d block_mul=%0d block_div=%0d block_load=%0d block_csr=%0d block_other=%0d qstall_alu=%0d qstall_mul=%0d qstall_div=%0d qstall_load=%0d qstall_csr=%0d qstall_other=%0d capture_alu=%0d capture_mul=%0d capture_div=%0d capture_load=%0d capture_csr=%0d capture_other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_other);
                    $display("LOAD_RAW_QSTALL: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d nonqueue=%0d waitfull=%0d bywait=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_nonqueue,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_waitfull,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bywait);
                    $display("LOAD_RAW_CAPTURE: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_other);
                    $display("PENDING_LOAD_BJP_METRIC: wait=%0d cur_valid=%0d cur_alu=%0d cur_mem=%0d cur_bjp=%0d cur_other=%0d alu_safe=%0d alu_regwe=%0d order_only=%0d alu_raw=%0d alu_waw=%0d alu_depwait=%0d alu_struct=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_valid,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_cur_other,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_safe,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_regwe,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_order_only,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_raw,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_waw,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_depwait,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_pending_load_bjp_alu_struct);
                    $display("MUL_METRIC: req=%0d accept=%0d b2b=%0d result=%0d wb_stall=%0d buffer=%0d",
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_req_mul,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_accept,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_back_to_back_accept,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_result_valid,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_wb_stall,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.perf_buffer_write);
                    $display("MUL_DEP_METRIC: alu_bypass=%0d capture_alu_bypass=%0d direct_bypass=%0d wait_bypass=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_mul_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_capture_mul_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_mul_direct_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.perf_issue_mul_wait_bypass);
                    $display("WBU_METRIC: mul_alu_conflict=%0d mul_lsu_conflict=%0d mul_fifo=%0d alu_fifo=%0d commit2=%0d mul_write=%0d alu_write=%0d",
                             alkaid_soc_top_0.u_core.u_wbu.perf_mul_alu_conflict,
                             alkaid_soc_top_0.u_core.u_wbu.perf_mul_lsu_conflict,
                             alkaid_soc_top_0.u_core.u_wbu.perf_mul_fifo_push,
                             alkaid_soc_top_0.u_core.u_wbu.perf_alu_fifo_push,
                             alkaid_soc_top_0.u_core.u_wbu.perf_commit2,
                             alkaid_soc_top_0.u_core.u_wbu.perf_mul_write,
                             alkaid_soc_top_0.u_core.u_wbu.perf_alu_write);
                    $display("IFU_METRIC: ar=%0d r=%0d inst_valid=%0d jump=%0d pcstall=%0d addr_full=%0d req_full=%0d inst_buf=%0d",
                             perf_ifu_ar_fire, perf_ifu_r_fire, perf_ifu_inst_valid,
                             perf_ifu_jump_flush, perf_ifu_pc_stall, perf_ifu_addr_full,
                             perf_ifu_req_full, perf_ifu_inst_buffered);
                    $display("LSU_METRIC: ar=%0d r=%0d aw=%0d w=%0d input_full=%0d read_full=%0d write_full=%0d",
                             perf_lsu_ar_fire, perf_lsu_r_fire, perf_lsu_aw_fire,
                             perf_lsu_w_fire, perf_lsu_input_full, perf_lsu_read_full,
                             perf_lsu_write_full);
                    $display("LSU_DETAIL_METRIC: read_req=%0d block_store=%0d block_read_full=%0d wait_ready=%0d same_word=%0d diff_word=%0d lat1=%0d lat2=%0d lat3=%0d lat4=%0d lat5p=%0d wr_resp_cyc=%0d wr_fifo_cyc=%0d store_ovf=%0d",
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_block_store,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_block_read_full,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_req_wait_ready,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_same_word,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_block_store_diff_word,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_1,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_2,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_3,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_4,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_read_latency_5p,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_write_resp_pending_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_write_fifo_nonempty_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.perf_store_pending_overflow);
                    $display("BRANCH_METRIC: total=%0d cond=%0d taken=%0d pred=%0d rollback=%0d jal=%0d jalr=%0d",
                             perf_bjp_total, perf_bjp_cond, perf_bjp_taken, perf_bjp_pred,
                             perf_bjp_rollback, perf_bjp_jal, perf_bjp_jalr);
                    $display("BRANCH_MISPRED_METRIC: false_pos=%0d false_neg=%0d fwd_fp=%0d fwd_fn=%0d back_fp=%0d back_fn=%0d",
                             perf_bjp_false_pos, perf_bjp_false_neg,
                             perf_bjp_fwd_false_pos, perf_bjp_fwd_false_neg,
                             perf_bjp_back_false_pos, perf_bjp_back_false_neg);
                    $display("BRANCH_MISPRED_BY_TYPE: beq=%0d/%0d bne=%0d/%0d blt=%0d/%0d bltu=%0d/%0d bge=%0d/%0d bgeu=%0d/%0d",
                             perf_beq_false_pos, perf_beq_false_neg,
                             perf_bne_false_pos, perf_bne_false_neg,
                             perf_blt_false_pos, perf_blt_false_neg,
                             perf_bltu_false_pos, perf_bltu_false_neg,
                             perf_bge_false_pos, perf_bge_false_neg,
                             perf_bgeu_false_pos, perf_bgeu_false_neg);
                    $display("BRANCH_PROFILE: fwd=%0d fwd_taken=%0d back=%0d back_taken=%0d beq_taken=%0d bne_taken=%0d blt_taken=%0d bltu_taken=%0d bge_taken=%0d bgeu_taken=%0d",
                             perf_bjp_fwd, perf_bjp_fwd_taken, perf_bjp_back,
                             perf_bjp_back_taken, perf_beq_taken, perf_bne_taken,
                             perf_blt_taken, perf_bltu_taken, perf_bge_taken,
                             perf_bgeu_taken);
                    $display("BRANCH_FWD_PROFILE: beq=%0d/%0d bne=%0d/%0d blt=%0d/%0d bltu=%0d/%0d bge=%0d/%0d bgeu=%0d/%0d",
                             perf_fwd_beq_taken, perf_fwd_beq,
                             perf_fwd_bne_taken, perf_fwd_bne,
                             perf_fwd_blt_taken, perf_fwd_blt,
                             perf_fwd_bltu_taken, perf_fwd_bltu,
                             perf_fwd_bge_taken, perf_fwd_bge,
                             perf_fwd_bgeu_taken, perf_fwd_bgeu);
                    $display("COREMARK_CYCLE_ESTIMATE: ITERATIONS_PER_SEC_AT_100MHZ=%.4f",
                             coremark_score);
                    print_timed_region_metrics();
                    $finish;
                end else begin
                    $display(
                        "PC stuck detection: PC has not changed for %0d cycles, simulation terminated!",
                        PC_STUCK_LIMIT);
                    $display("Dispatch PC value when stuck: 0x%0h", pc_last);
                    $display("IF PC: 0x%0h, IF inst_valid=%b, IF inst_addr=0x%0h, IF inst=0x%08x",
                             if_pc, if_inst_valid, if_inst_addr, if_inst);
                    $display("IF AXI: ARVALID=%b ARREADY=%b RVALID=%b RREADY=%b",
                             if_arvalid, if_arready, if_rvalid, if_rready);
                    $display("LSU AXI: ARVALID=%b ARREADY=%b ARADDR=0x%08x RVALID=%b RREADY=%b RDATA=0x%08x",
                             alkaid_soc_top_0.u_core.M1_AXI_ARVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_ARREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_ARADDR,
                             alkaid_soc_top_0.u_core.M1_AXI_RVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_RREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_RDATA);
                    $display("LSU AXI W: AWVALID=%b AWREADY=%b AWADDR=0x%08x WVALID=%b WREADY=%b WDATA=0x%08x WSTRB=%b BVALID=%b BREADY=%b",
                             alkaid_soc_top_0.u_core.M1_AXI_AWVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_AWREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_AWADDR,
                             alkaid_soc_top_0.u_core.M1_AXI_WVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_WREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_WDATA,
                             alkaid_soc_top_0.u_core.M1_AXI_WSTRB,
                             alkaid_soc_top_0.u_core.M1_AXI_BVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_BREADY);
                    $display("LSU FIFO: in_count=%0d read_count=%0d wr=%b rd=%b same=0 rd_ptr=%0d wr_ptr=%0d",
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.input_fifo_count,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_count,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_en,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_en,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_ptr,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_ptr);
                    $display("BUS DMEM R: sel=%b cnt=%0d cnt_nxt=%0d RVALID=%b RREADY=%b trans=%b ARVALID=%b ARREADY=%b",
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_dmem_r,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt_nxt,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_RVALID,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_RREADY,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_trans,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_ARVALID,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_ARREADY);
                    $display("BUS APB W: is_apb=%b has_req=%b grant=%b sel_w=%b sel_b=%b aw_cnt=%0d w_cnt=%0d b_cnt=%0d OM_AWV=%b OM_AWR=%b OM_WV=%b OM_WR=%b OM_BV=%b OM_BR=%b",
                             alkaid_soc_top_0.u_axi_interconnect.is_m1_apb_w,
                             alkaid_soc_top_0.u_axi_interconnect.m1_has_apb_aw_req,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_aw_grant,
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_apb_w,
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_apb_b,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_w_outstanding_cnt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_w_outstanding_cnt_nxt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_b_outstanding_cnt,
                             alkaid_soc_top_0.S_AXI_AWVALID,
                             alkaid_soc_top_0.S_AXI_AWREADY,
                             alkaid_soc_top_0.S_AXI_WVALID,
                             alkaid_soc_top_0.S_AXI_WREADY,
                             alkaid_soc_top_0.S_AXI_BVALID,
                             alkaid_soc_top_0.S_AXI_BREADY);
                    $display("AXI2APB: wstate=%0d rstate=%0d apb_state=%0d awr=%b wr=%b bv=%b awaddr=0x%05x psel=%b pen=%b pwrite=%b paddr=0x%05x pready=%b devw=%b startw=%b donew=%b",
                             alkaid_soc_top_0.u_axi2apb.write_state,
                             alkaid_soc_top_0.u_axi2apb.read_state,
                             alkaid_soc_top_0.u_axi2apb.apb_state,
                             alkaid_soc_top_0.u_axi2apb.awready_reg,
                             alkaid_soc_top_0.u_axi2apb.wready_reg,
                             alkaid_soc_top_0.u_axi2apb.bvalid_reg,
                             alkaid_soc_top_0.u_axi2apb.awaddr_reg,
                             alkaid_soc_top_0.PSEL,
                             alkaid_soc_top_0.PENABLE,
                             alkaid_soc_top_0.PWRITE,
                             alkaid_soc_top_0.PADDR,
                             alkaid_soc_top_0.PREADY,
                             alkaid_soc_top_0.u_axi2apb.dev_sel_write,
                             alkaid_soc_top_0.u_axi2apb.apb_start_write,
                             alkaid_soc_top_0.u_axi2apb.apb_write_done);
                    $display("IF jump: jump=%b jump_addr=0x%0h branch_taken=%b branch_addr=0x%0h",
                             if_jump_flag, if_jump_addr, if_branch_taken, if_branch_addr);
                    $display("CTRL jump: jump=%b jump_addr=0x%0h", ctrl_jump_flag, ctrl_jump_addr);
                    for (h = 0; h < 16; h = h + 1) begin
                        $display("Commit hist[%0d]: PC=0x%0h INST=0x%08x",
                                 h, commit_pc_hist[(commit_hist_ptr + h) & 4'hf],
                                 commit_inst_hist[(commit_hist_ptr + h) & 4'hf]);
                    end
                    print_timed_region_metrics();
                    $finish;
                end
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
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_summary_printed <= 1'b0;
        end else if (!test_summary_printed && pc_write_to_host_cnt == 32'd2) begin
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
                $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_gpr.regs[r]);
            end
            // 输出性能指标，方便脚本提取
            $display("PERF_METRIC: CYCLES=%-d INSTS=%-d IPC=%.4f", current_cycle,
                     current_instructions, ipc);
            $display("MUL_METRIC: req=%0d accept=%0d b2b=%0d result=%0d wb_stall=%0d buffer=%0d",
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_req_mul,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_accept,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_back_to_back_accept,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_result_valid,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_wb_stall,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.perf_buffer_write);
            $display("ALU_RAW_METRIC: blocked=%0d qstall=%0d exu_bypass=%0d direct=%0d hold=%0d to_alu_blocked=%0d to_alu_qstall=%0d to_alu_bypass=%0d blocked_mem=%0d blocked_mul=%0d blocked_bjp=%0d blocked_other=%0d hold_miss=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_qstall,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_exu_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_direct_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_bypass_hold,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_qstall,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_to_alu_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_alu_raw_blocked_hold_miss);
            $display("CURRENT_RAW_BY_TYPE: block_alu=%0d block_mul=%0d block_div=%0d block_load=%0d block_csr=%0d block_other=%0d qstall_alu=%0d qstall_mul=%0d qstall_div=%0d qstall_load=%0d qstall_csr=%0d qstall_other=%0d capture_alu=%0d capture_mul=%0d capture_div=%0d capture_load=%0d capture_csr=%0d capture_other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_current_raw_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_qstall_raw_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_raw_other);
            $display("LOAD_RAW_QSTALL: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d nonqueue=%0d waitfull=%0d bywait=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_nonqueue,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_waitfull,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_load_raw_qstall_bywait);
            $display("LOAD_RAW_CAPTURE: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_capture_load_other);
            $display("BARRIER_BUSY_TYPE: nonbjp_div=%0d nonbjp_load=%0d nonbjp_csr=%0d nonbjp_bjp=%0d nonbjp_other=%0d bjp_csr=%0d bjp_bjp=%0d bjp_other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_non_bjp_busy_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_barrier_bjp_busy_other);
            $display("BJP_BYWAIT_WAIT_GRP: alu=%0d mem_load=%0d mem_store=%0d mul=%0d div=%0d bjp=%0d csr=%0d sys=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mem_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mem_store,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_sys,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_other);
            $display("BJP_BYWAIT_WAIT_DEP: alu=%0d mul=%0d div=%0d load=%0d csr=%0d other=%0d barrier=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_div,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_load,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_dep_other,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_bjp_bywait_wait_barrier);
            $display("LSU_BYPASS_CONSUMER: alu=%0d bjp=%0d store=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_store,
                     alkaid_soc_top_0.u_core.u_dispatch.perf_lsu_bypass_consumer_other);
            $display("WBU_METRIC: mul_alu_conflict=%0d mul_lsu_conflict=%0d mul_fifo=%0d alu_fifo=%0d commit2=%0d mul_write=%0d alu_write=%0d",
                     alkaid_soc_top_0.u_core.u_wbu.perf_mul_alu_conflict,
                     alkaid_soc_top_0.u_core.u_wbu.perf_mul_lsu_conflict,
                     alkaid_soc_top_0.u_core.u_wbu.perf_mul_fifo_push,
                     alkaid_soc_top_0.u_core.u_wbu.perf_alu_fifo_push,
                     alkaid_soc_top_0.u_core.u_wbu.perf_commit2,
                     alkaid_soc_top_0.u_core.u_wbu.perf_mul_write,
                     alkaid_soc_top_0.u_core.u_wbu.perf_alu_write);
            print_timed_region_metrics();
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
