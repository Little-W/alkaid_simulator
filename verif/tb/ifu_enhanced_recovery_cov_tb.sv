`timescale 1ns/1ps

`include "defines.svh"

// 固定宽度增强 BPU 的地址重定向集成检查。
//
// 当 BRU 发现预测错误或中断要求改变取指地址时，IFU 在请求产生的时钟沿写入
// “预测错误时回滚的地址”或中断入口，并在下一周期输出一拍恢复标记。BPU 收到
// 该已寄存标记后，以已寄存 IFU PC 计算 qPC=PC+4，并关闭该地址的预测和预测
// 元数据。AXI 读地址握手只负责释放背压保持状态，不直接选择 qPC。本测试使用
// 小表项，但实例化完整 P5 IFU、AXI 地址 FIFO 和预测元数据路径。
module ifu_enhanced_recovery_cov_tb;
    localparam logic [`INST_ADDR_WIDTH-1:0] OLD_QUERY_PC = 32'h8000_0000;
    localparam logic [`INST_ADDR_WIDTH-1:0] BAD_TARGET   = 32'h9000_0100;
    localparam logic [`INST_ADDR_WIDTH-1:0] RECOVERY_PC  = 32'h8000_1040;
    localparam logic [`INST_ADDR_WIDTH-1:0] COND_PC      = 32'h8000_2080;
    localparam logic [`INST_ADDR_WIDTH-1:0] INTERRUPT_PC = 32'h8000_30c0;

    logic clk = 1'b0;
    logic rst_n;
    logic jump_flag_i;
    logic [`INST_ADDR_WIDTH-1:0] jump_addr_i;
    logic resolved_jump_flag_i;
    logic bru_pc_redirect_i;
    logic [`INST_ADDR_WIDTH-1:0] resolved_jump_addr_i;
    logic cond_taken_redirect_i;
    logic cond_rollback_redirect_i;
    logic interrupt_jump_flag_i;
    logic [`INST_ADDR_WIDTH-1:0] interrupt_jump_addr_i;
    logic [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_i;
    logic cond_recovery_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] cond_recovery_pc_i;
    logic [1:0] cond_recovery_ghr_i;
    logic [`CU_BUS_WIDTH-1:0] stall_flag_i;
    logic bp_update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_update_pc_i;
    logic bp_update_taken_i;
    logic bp_update_static_taken_i;
    logic bp_update_backward_i;
    logic bp_enh_update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_i;
    logic [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_i;
    logic [`BP_KIND_WIDTH-1:0] bp_enh_update_kind_i;
    logic bp_enh_update_taken_i;
    logic [1:0] bp_enh_update_ghr_i;
    logic jalr_update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i;
    logic [`INST_ADDR_WIDTH-1:0] jalr_update_target_i;

    wire [`INST_DATA_WIDTH-1:0] inst_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_len_2_o;
    wire read_resp_error_o;
    wire pred_taken_o;
    wire [1:0] pred_ghr_o;
    wire is_pred_branch_o;
    wire is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_o;
    wire inst_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR;
    wire [2:0] M_AXI_ARPROT;
    wire M_AXI_ARVALID;
    logic M_AXI_ARREADY;
    logic [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA;
    logic [1:0] M_AXI_RRESP;
    logic M_AXI_RVALID;
    wire M_AXI_RREADY;
    logic captured_meta_ptr;

    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    ifu #(
        .PIPELINE_STAGES(5),
        .ENABLE_RV64(1'b0),
        .ENABLE_C(1'b0),
        .ENABLE_BPU_LEGACY(1'b0),
        .ENABLE_BPU_ENHANCED(1'b1),
        .ENABLE_BPU_TAGE(1'b0),
        .BPU_BTB_SETS(2),
        .BPU_GSHARE_ENTRIES(2),
        .BPU_GHR_BITS(2),
        .ENABLE_BPU_LOOP_PRED(1'b0),
        .BPU_LOOP_ENTRIES(2),
        .BPU_LOOP_TAG_WIDTH(2),
        .BPU_LOOP_COUNT_WIDTH(2),
        .BPU_ENH_RAS_DEPTH(2),
        .BPU_TAGE_TABLES(2),
        .BPU_TAGE_ENTRIES(2),
        .BPU_TAGE_TAG_WIDTH(2),
        .BPU_TAGE_HIST0(1),
        .BPU_TAGE_HIST1(2),
        .BPU_TAGE_HIST2(3),
        .BPU_TAGE_HIST3(4)
    ) dut (
        .clk,
        .rst_n,
        .jump_flag_i,
        .jump_addr_i,
        .resolved_jump_flag_i,
        .bru_pc_redirect_i,
        .resolved_jump_addr_i,
        .cond_taken_redirect_i,
        .cond_rollback_redirect_i,
        .interrupt_jump_flag_i,
        .interrupt_jump_addr_i,
        .jump_sequential_addr_i,
        .cond_recovery_valid_i,
        .cond_recovery_pc_i,
        .cond_recovery_ghr_i,
        .stall_flag_i,
        .bp_update_valid_i,
        .bp_update_pc_i,
        .bp_update_taken_i,
        .bp_update_static_taken_i,
        .bp_update_backward_i,
        .bp_enh_update_valid_i,
        .bp_enh_update_pc_i,
        .bp_enh_update_target_i,
        .bp_enh_update_next_i,
        .bp_enh_update_kind_i,
        .bp_enh_update_taken_i,
        .bp_enh_update_ghr_i,
        .jalr_update_valid_i,
        .jalr_update_pc_i,
        .jalr_update_target_i,
        .inst_o,
        .inst_addr_o,
        .inst_len_2_o,
        .read_resp_error_o,
        .pred_taken_o,
        .pred_ghr_o,
        .is_pred_branch_o,
        .is_pred_jalr_o,
        .pred_target_o,
        .inst_valid_o,
        .M_AXI_ARADDR,
        .M_AXI_ARPROT,
        .M_AXI_ARVALID,
        .M_AXI_ARREADY,
        .M_AXI_RDATA,
        .M_AXI_RRESP,
        .M_AXI_RVALID,
        .M_AXI_RREADY
    );

    task automatic clear_controls;
        begin
            jump_flag_i = 1'b0;
            jump_addr_i = '0;
            resolved_jump_flag_i = 1'b0;
            bru_pc_redirect_i = 1'b0;
            resolved_jump_addr_i = '0;
            cond_taken_redirect_i = 1'b0;
            cond_rollback_redirect_i = 1'b0;
            interrupt_jump_flag_i = 1'b0;
            interrupt_jump_addr_i = '0;
            jump_sequential_addr_i = '0;
            cond_recovery_valid_i = 1'b0;
            cond_recovery_pc_i = '0;
            cond_recovery_ghr_i = '0;
            stall_flag_i = '0;
            bp_update_valid_i = 1'b0;
            bp_update_pc_i = '0;
            bp_update_taken_i = 1'b0;
            bp_update_static_taken_i = 1'b0;
            bp_update_backward_i = 1'b0;
            bp_enh_update_valid_i = 1'b0;
            bp_enh_update_pc_i = '0;
            bp_enh_update_target_i = '0;
            bp_enh_update_next_i = '0;
            bp_enh_update_kind_i = `BPKIND_INVALID;
            bp_enh_update_taken_i = 1'b0;
            bp_enh_update_ghr_i = '0;
            jalr_update_valid_i = 1'b0;
            jalr_update_pc_i = '0;
            jalr_update_target_i = '0;
            M_AXI_RDATA = 32'h0000_0013;
            M_AXI_RRESP = 2'b00;
            M_AXI_RVALID = 1'b0;
            M_AXI_ARREADY = 1'b0;
        end
    endtask

    task automatic reset_dut;
        begin
            clear_controls();
            rst_n = 1'b0;
            repeat (3) @(posedge clk);
            @(negedge clk);
            rst_n = 1'b1;
            // Two-entry BTB/BHT initialization is complete after two
            // enabled clock edges.  Keep AXI stalled so qPC remains reset.
            repeat (4) @(posedge clk);
            #1;
            check32("reset PC", OLD_QUERY_PC, dut.pc);
            check32("reset query PC", OLD_QUERY_PC,
                    dut.gen_enhanced_bpu.u_enhanced_bpu
                    .gen_no_c_predictor_state.query_pc_q);
        end
    endtask

    task automatic train_old_query_jal;
        begin
            @(negedge clk);
            bp_enh_update_valid_i = 1'b1;
            bp_enh_update_pc_i = OLD_QUERY_PC;
            bp_enh_update_target_i = BAD_TARGET;
            bp_enh_update_next_i = OLD_QUERY_PC + 32'd4;
            bp_enh_update_kind_i = `BPKIND_JAL;
            bp_enh_update_taken_i = 1'b1;
            bp_enh_update_ghr_i = 2'b00;
            bp_update_backward_i = 1'b0;
            @(posedge clk);
            #1;
            @(negedge clk);
            bp_enh_update_valid_i = 1'b0;
            bp_enh_update_kind_i = `BPKIND_INVALID;
            #1;
            check_bit("old qPC has trained JAL", 1'b1,
                      dut.gen_enhanced_bpu.u_enhanced_bpu
                      .published_pred_taken);
            check32("old qPC JAL target", BAD_TARGET,
                    dut.gen_enhanced_bpu.u_enhanced_bpu
                    .published_pred_target);
        end
    endtask

    task automatic check_neutral_fetch_metadata(
        input logic meta_ptr,
        input string case_name
    );
        begin
            check_bit($sformatf("%s metadata clears taken", case_name), 1'b0,
                      dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                      .fetch_addr_meta[meta_ptr][36]);
            check_bit($sformatf("%s metadata clears branch", case_name), 1'b0,
                      dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                      .fetch_addr_meta[meta_ptr][35]);
            check_bit($sformatf("%s metadata clears jalr", case_name), 1'b0,
                      dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                      .fetch_addr_meta[meta_ptr][34]);
            check32($sformatf("%s metadata clears prediction target", case_name),
                    32'h0000_0000,
                    dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                    .fetch_addr_meta[meta_ptr][33:2]);
        end
    endtask

    task automatic run_suspend_recovery_case(
        input logic is_interrupt_case,
        input logic hold_arready_low,
        input string case_name
    );
        logic [`INST_ADDR_WIDTH-1:0] redirect_pc;
        logic old_meta_ptr;
        begin
            redirect_pc = is_interrupt_case ? INTERRUPT_PC : RECOVERY_PC;
            reset_dut();
            train_old_query_jal();

            // T0：BRU 或中断使 IFU 写入新的架构取指 PC。BPU 还未看到 IFU
            // 寄存的一拍恢复标记，因此 qPC 仍按地址改写前保存的查询结果前进，
            // 不会直接写入回滚地址或中断入口。
            @(negedge clk);
            M_AXI_ARREADY = 1'b1;
            if (is_interrupt_case) begin
                interrupt_jump_flag_i = 1'b1;
                interrupt_jump_addr_i = redirect_pc;
            end else begin
                jump_flag_i = 1'b1;
                jump_addr_i = redirect_pc;
                resolved_jump_flag_i = 1'b1;
                bru_pc_redirect_i = 1'b1;
                resolved_jump_addr_i = redirect_pc;
            end
            #1;
            old_meta_ptr = dut.fetch_meta_addr_push_ptr;
            check_bit($sformatf("%s old-path request still handshakes", case_name),
                      1'b1, dut.fetch_meta_addr_push);
            @(posedge clk);
            #1;
            check32($sformatf("%s writes IFU redirect PC", case_name),
                    redirect_pc, dut.pc);
            check32($sformatf("%s keeps qPC off redirect address", case_name),
                    BAD_TARGET,
                    dut.gen_enhanced_bpu.u_enhanced_bpu
                    .gen_no_c_predictor_state.query_pc_q);
            check_bit($sformatf("%s exposes registered BPU suspend token", case_name),
                      1'b1,
                      dut.bpu_suspend_after_jump_token);
            check_bit($sformatf("%s suppresses prediction after redirect", case_name),
                      1'b0, dut.ifetch_generic_predict);
            check_bit($sformatf("%s marks AXI cleanup", case_name), 1'b1,
                      dut.u_ifu_axi_master.fifo_cleanup_pending_q);
            // 这个物理槽属于跳转前的 AXI 请求批次。它保留原始预测，随后会被
            // AXI 批次清理丢弃；这样当前跳转控制不必进入 metadata RAM 数据输入。
            check_bit($sformatf("%s stale slot retains original taken bit", case_name),
                      1'b1,
                      dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                      .fetch_addr_meta[old_meta_ptr][36]);
            check32($sformatf("%s stale slot retains original target", case_name),
                    BAD_TARGET,
                    dut.gen_enhanced_bpu.u_enhanced_bpu.gen_fetch_meta_fifo
                    .fetch_addr_meta[old_meta_ptr][33:2]);

            // T1：请求已经延后一拍。首个“预测错误时回滚的地址”或中断入口
            // AXI 读地址请求必须使用中性预测元数据；此时 qPC 会被预置为 PC+4。
            @(negedge clk);
            jump_flag_i = 1'b0;
            jump_addr_i = '0;
            resolved_jump_flag_i = 1'b0;
            bru_pc_redirect_i = 1'b0;
            resolved_jump_addr_i = '0;
            interrupt_jump_flag_i = 1'b0;
            interrupt_jump_addr_i = '0;
            M_AXI_ARREADY = hold_arready_low ? 1'b0 : 1'b1;
            #1;
            check_bit($sformatf("%s redirect request is valid", case_name),
                      1'b1, M_AXI_ARVALID);
            check32($sformatf("%s redirect request address", case_name),
                    redirect_pc, M_AXI_ARADDR);
            check_bit($sformatf("%s closes prediction for redirect request", case_name),
                      1'b0, dut.ifetch_generic_predict);

            if (!hold_arready_low) begin
                captured_meta_ptr = dut.fetch_meta_addr_push_ptr;
                check_bit($sformatf("%s redirect request pushes metadata", case_name),
                          1'b1, dut.fetch_meta_addr_push);
                @(posedge clk);
                #1;
                check32($sformatf("%s handshake advances IFU PC", case_name),
                        redirect_pc + 32'd4, dut.pc);
                check32($sformatf("%s handshake keeps qPC at PC plus 4", case_name),
                        redirect_pc + 32'd4,
                        dut.gen_enhanced_bpu.u_enhanced_bpu
                        .gen_no_c_predictor_state.query_pc_q);
                check_bit($sformatf("%s handshake releases suspend", case_name),
                          1'b0,
                          dut.gen_enhanced_bpu.u_enhanced_bpu
                          .gen_no_c_predictor_state.suspend_after_jump_hold_q);
                check_bit($sformatf("%s resumes prediction after PC catches qPC", case_name),
                          1'b0,
                          dut.gen_enhanced_bpu.u_enhanced_bpu.prediction_suspended);
                check_neutral_fetch_metadata(captured_meta_ptr, case_name);
            end else begin
                check_bit($sformatf("%s backpressure does not push metadata", case_name),
                          1'b0, dut.fetch_meta_addr_push);
                @(posedge clk);
                #1;
                check32($sformatf("%s backpressure holds IFU redirect PC", case_name),
                        redirect_pc, dut.pc);
                check32($sformatf("%s backpressure preloads qPC to PC plus 4", case_name),
                        redirect_pc + 32'd4,
                        dut.gen_enhanced_bpu.u_enhanced_bpu
                        .gen_no_c_predictor_state.query_pc_q);
                check_bit($sformatf("%s backpressure keeps suspend active", case_name),
                          1'b1,
                          dut.gen_enhanced_bpu.u_enhanced_bpu
                          .gen_no_c_predictor_state.suspend_after_jump_hold_q);
                check_bit($sformatf("%s backpressure keeps prediction closed", case_name),
                          1'b0, dut.ifetch_generic_predict);

                // 再保持一个无握手周期，确认 qPC 不会因 AXI 背压而继续前进。
                @(negedge clk);
                M_AXI_ARREADY = 1'b0;
                @(posedge clk);
                #1;
                check32($sformatf("%s repeated backpressure holds qPC", case_name),
                        redirect_pc + 32'd4,
                        dut.gen_enhanced_bpu.u_enhanced_bpu
                        .gen_no_c_predictor_state.query_pc_q);
                check_bit($sformatf("%s repeated backpressure keeps prediction closed",
                                    case_name),
                          1'b0, dut.ifetch_generic_predict);

                // AXI 读地址握手恢复后，IFU PC 和 qPC 在同一时钟沿进入 R+4。
                // 该握手只释放 suspend 状态，不把 AXI 信号接入 qPC 数据选择器。
                @(negedge clk);
                M_AXI_ARREADY = 1'b1;
                #1;
                check_bit($sformatf("%s released redirect request is valid", case_name),
                          1'b1, M_AXI_ARVALID);
                check32($sformatf("%s released redirect request address", case_name),
                        redirect_pc, M_AXI_ARADDR);
                check_bit($sformatf("%s released request stays prediction-neutral",
                                    case_name),
                          1'b0, dut.ifetch_generic_predict);
                captured_meta_ptr = dut.fetch_meta_addr_push_ptr;
                check_bit($sformatf("%s released request pushes metadata", case_name),
                          1'b1, dut.fetch_meta_addr_push);
                @(posedge clk);
                #1;
                check32($sformatf("%s released handshake advances IFU PC", case_name),
                        redirect_pc + 32'd4, dut.pc);
                check32($sformatf("%s released handshake keeps qPC at PC plus 4",
                                  case_name),
                        redirect_pc + 32'd4,
                        dut.gen_enhanced_bpu.u_enhanced_bpu
                        .gen_no_c_predictor_state.query_pc_q);
                check_bit($sformatf("%s released handshake clears suspend", case_name),
                          1'b0,
                          dut.gen_enhanced_bpu.u_enhanced_bpu
                          .gen_no_c_predictor_state.suspend_after_jump_hold_q);
                check_bit($sformatf("%s resumes prediction after PC catches qPC", case_name),
                          1'b0,
                          dut.gen_enhanced_bpu.u_enhanced_bpu.prediction_suspended);
                check_neutral_fetch_metadata(captured_meta_ptr, case_name);
            end
        end
    endtask

    task automatic run_interrupt_stale_response_cleanup_case;
        begin
            reset_dut();
            train_old_query_jal();

            // 先完成重定向前旧路径的一次 AXI 读地址握手，使其响应在中断入口
            // 建立之后才返回。这样可验证 AXI 清理不会把过期指令发布给流水线。
            @(negedge clk);
            M_AXI_ARREADY = 1'b1;
            #1;
            check_bit("interrupt cleanup old request is valid", 1'b1,
                      M_AXI_ARVALID);
            check32("interrupt cleanup old request address", OLD_QUERY_PC,
                    M_AXI_ARADDR);
            @(posedge clk);
            #1;
            check32("interrupt cleanup records old request", 32'd1,
                    {{30{1'b0}}, dut.u_ifu_axi_master.req_id_fifo_count});

            // 中断入口写入已寄存 IFU PC 后，旧请求所属的 AXI 批次必须被清理。
            // 保持 ARREADY 低，避免中断入口的首个地址请求掩盖该过期响应检查。
            @(negedge clk);
            M_AXI_ARREADY = 1'b0;
            interrupt_jump_flag_i = 1'b1;
            interrupt_jump_addr_i = INTERRUPT_PC;
            @(posedge clk);
            #1;
            check32("interrupt cleanup writes entry PC", INTERRUPT_PC, dut.pc);
            check_bit("interrupt cleanup marks stale AXI batch", 1'b1,
                      dut.u_ifu_axi_master.fifo_cleanup_pending_q);
            check32("interrupt cleanup hides old address FIFO", 32'd0,
                    {{30{1'b0}}, dut.u_ifu_axi_master.addr_fifo_count_live});

            // 过期读响应仍可在 AXI 数据通道完成握手，但不能成为有效取指数据。
            @(negedge clk);
            interrupt_jump_flag_i = 1'b0;
            interrupt_jump_addr_i = '0;
            M_AXI_RVALID = 1'b1;
            M_AXI_RDATA = 32'h0000_0013;
            #1;
            check_bit("interrupt cleanup accepts obsolete response", 1'b1,
                      M_AXI_RREADY);
            @(posedge clk);
            #1;
            check_bit("interrupt cleanup rejects obsolete response", 1'b0,
                      dut.u_ifu_axi_master.valid_resp);
            check_bit("interrupt cleanup does not publish obsolete instruction", 1'b0,
                      dut.inst_valid);
            @(negedge clk);
            M_AXI_RVALID = 1'b0;
        end
    endtask

    task automatic run_direct_conditional_case;
        begin
            reset_dut();

            // 条件分支方向预测错误拥有独立恢复路径：发射级已保存的实际下一条
            // 地址和 GHR 直接更新 qPC/qGHR，不进入“预测错误时回滚的地址”或
            // 中断入口使用的 suspend 流程，也不依赖 AXI 读地址握手。
            @(negedge clk);
            jump_flag_i = 1'b1;
            resolved_jump_addr_i = COND_PC;
            cond_taken_redirect_i = 1'b1;
            cond_recovery_valid_i = 1'b1;
            cond_recovery_pc_i = COND_PC;
            cond_recovery_ghr_i = 2'b10;
            @(posedge clk);
            #1;
            check32("conditional recovery writes IFU PC", COND_PC, dut.pc);
            check32("conditional recovery writes qPC directly", COND_PC,
                    dut.gen_enhanced_bpu.u_enhanced_bpu
                    .gen_no_c_predictor_state.query_pc_q);
            check_bit("conditional recovery writes qGHR bit one", 1'b1,
                      dut.gen_enhanced_bpu.u_enhanced_bpu
                      .gen_no_c_predictor_state.query_ghr_q[1]);
            check_bit("conditional recovery writes qGHR bit zero", 1'b0,
                      dut.gen_enhanced_bpu.u_enhanced_bpu
                      .gen_no_c_predictor_state.query_ghr_q[0]);
            check_bit("conditional recovery does not enter suspend", 1'b0,
                      dut.gen_enhanced_bpu.u_enhanced_bpu.prediction_suspended);
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 1'b0;
        captured_meta_ptr = 1'b0;
        clear_controls();

        run_suspend_recovery_case(1'b0, 1'b0, "generic BRU ARREADY high");
        run_suspend_recovery_case(1'b0, 1'b1, "generic BRU ARREADY low");
        run_suspend_recovery_case(1'b1, 1'b0, "interrupt ARREADY high");
        run_suspend_recovery_case(1'b1, 1'b1, "interrupt ARREADY low");
        run_interrupt_stale_response_cleanup_case();
        run_direct_conditional_case();
        finish_case("ifu_enhanced_recovery");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=ifu_enhanced_recovery");
    end
endmodule
