`include "defines.svh"

// 检查dispatch对普通LSU完成标志和提交编号的延迟寄存功能。
module dispatch_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic exu_lsu_bypass_valid_i;
    logic exu_lsu_bypass_hot_valid_i;
    logic exu_lsu_dtcm_bypass_lookahead_valid_i;
    logic [`COMMIT_ID_WIDTH-1:0] exu_lsu_dtcm_bypass_lookahead_commit_id_i;
    logic [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_i;
    logic [`BUS_ADDR_WIDTH-1:0] exu_lsu_bypass_data_i;

    // 用静态暂存量驱动 dispatch 内部的 current/wait 选择。静态量使 VCS 的
    // force RHS 不依赖 automatic task 生命周期，也让 X/Z 选择检查保持四态。
    logic [`DECINFO_WIDTH-1:0] selector_current_info;
    logic [`DECINFO_WIDTH-1:0] selector_wait_info;
    logic [8:0] selector_wait_class;
    logic selector_from_wait;

    dispatch #(
        .PIPELINE_STAGES      (`PIPELINE_STAGES),
        .ENABLE_BPU_ENHANCED  (`ENABLE_BPU_ENHANCED)
    ) dut (
        .clk,
        .rst_n,
        .exu_lsu_bypass_valid_i,
        .exu_lsu_bypass_hot_valid_i,
        .exu_lsu_dtcm_bypass_lookahead_valid_i,
        .exu_lsu_dtcm_bypass_lookahead_commit_id_i,
        .exu_lsu_bypass_commit_id_i,
        .exu_lsu_bypass_data_i
    );

    task automatic check_parallel_result_sel_lsb(input string name);
        begin
            #1;
            check_bit(name, dut.logic_alu_result_sel_lsb,
                      dut.issue_alu_result_sel_lsb);
        end
    endtask

    task automatic drive_parallel_result_sel_lsb(
        input logic from_wait,
        input [`DECINFO_WIDTH-1:0] current_info,
        input [`DECINFO_WIDTH-1:0] wait_info,
        input logic [8:0] wait_class
    );
        begin
            selector_from_wait = from_wait;
            selector_current_info = current_info;
            selector_wait_info = wait_info;
            selector_wait_class = wait_class;
            force dut.issue_from_wait = selector_from_wait;
            force dut.dec_info_bus_i = selector_current_info;
            force dut.wait_dec_info_bus = selector_wait_info;
            force dut.wait_class_ctrl_q = selector_wait_class;
        end
    endtask

    task automatic release_parallel_result_sel_lsb;
        begin
            release dut.issue_from_wait;
            release dut.dec_info_bus_i;
            release dut.wait_dec_info_bus;
            release dut.wait_class_ctrl_q;
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        exu_lsu_bypass_valid_i = 0;
        exu_lsu_bypass_hot_valid_i = 0;
        exu_lsu_dtcm_bypass_lookahead_valid_i = 0;
        exu_lsu_dtcm_bypass_lookahead_commit_id_i = 0;
        exu_lsu_bypass_commit_id_i = 0;
        exu_lsu_bypass_data_i = 0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1;

        // P5 增强预测配置把 CLINT 原始事件和下一拍的流水清除分开处理。
        // 两个周期都可能存在本可接收的写回指令，但异常处理期间不得留下
        // HDU 占用状态，也不得向 WBU 报告新的写回分配。
        if ((`PIPELINE_STAGES == 5) && (`ENABLE_BPU_ENHANCED != 0)) begin
            force dut.stall_flag_i = '0;
            force dut.commit_valid_i = 1'b0;
            force dut.retire_issue_hold_i = 1'b1;
            force dut.retire_raw_event_i = 1'b1;
            force dut.int_assert_i = 1'b0;
            force dut.issue_hdu_accept_pre_retire = 1'b1;
            force dut.issue_scoreboard_we = 1'b1;
            force dut.stage3_allocation_killed = 1'b0;
            force dut.issue_reg_we_raw = 1'b1;
            force dut.issue_reg_waddr = 5'd7;
            force dut.issue_ex_info_bus = `EX_INFO_ALU;
            #1;
            check_bit("dispatch P5 CLINT raw blocks accept", 1'b0,
                      dut.issue_hdu_accept);
            check_bit("dispatch P5 CLINT raw has pre-retire request", 1'b1,
                      dut.issue_hdu_accept_pre_retire);
            check_bit("dispatch P5 CLINT raw blocks HDU allocation", 1'b0,
                      dut.hdu_alloc_accept);
            check_bit("dispatch P5 CLINT raw hides WBU allocation", 1'b0,
                      dut.wb_alloc_valid_o);
            @(posedge clk);
            #1;
            check_bit("dispatch P5 CLINT raw leaves HDU empty", 1'b0,
                      dut.long_inst_atom_lock_o);

            // 原始事件在上一个时钟沿登记；当前周期由已登记的清除请求
            // 驱动 int_assert_i。此时原始事件已撤销，但发射保持仍有效。
            @(negedge clk);
            force dut.retire_raw_event_i = 1'b0;
            force dut.int_assert_i = 1'b1;
            #1;
            check_bit("dispatch P5 CLINT deferred blocks accept", 1'b0,
                      dut.issue_hdu_accept);
            check_bit("dispatch P5 CLINT deferred has pre-retire request", 1'b1,
                      dut.issue_hdu_accept_pre_retire);
            check_bit("dispatch P5 CLINT deferred blocks HDU allocation", 1'b0,
                      dut.hdu_alloc_accept);
            check_bit("dispatch P5 CLINT deferred hides WBU allocation", 1'b0,
                      dut.wb_alloc_valid_o);
            @(posedge clk);
            #1;
            check_bit("dispatch P5 CLINT deferred leaves HDU empty", 1'b0,
                      dut.long_inst_atom_lock_o);
            @(negedge clk);
            release dut.stall_flag_i;
            release dut.commit_valid_i;
            release dut.retire_issue_hold_i;
            release dut.retire_raw_event_i;
            release dut.int_assert_i;
            release dut.issue_hdu_accept_pre_retire;
            release dut.issue_scoreboard_we;
            release dut.stage3_allocation_killed;
            release dut.issue_reg_we_raw;
            release dut.issue_reg_waddr;
            release dut.issue_ex_info_bus;
        end

        // 聚焦调度用例不连接宽数据端口。
        // 此处只强制需要检查的释放条件，在不建立第二套完整调度平台的情况下检查 AGU 和旁路寄存状态。
        if (`PIPELINE_STAGES != 3) begin
            // 非三级流水线将发射分配事件保存到下一拍。该拍必须清除
            // 对应编号的 AGU 转发有效位，避免旧结果被下一条指令读取。
            @(negedge clk);
            force dut.hdu_alloc_event_q = 1'b1;
            force dut.hdu_alloc_commit_id_q = 'd3;
            @(posedge clk);
            #1;
            check_bit("dispatch allocated AGU forwarding clears", 1'b0,
                      dut.agu_forward_valid[3]);
            release dut.hdu_alloc_event_q;
            release dut.hdu_alloc_commit_id_q;
        end
        force dut.commit_valid_i = 1'b0;
        force dut.retire_issue_hold_i = 1'b0;
        force dut.retire_raw_event_i = 1'b0;
        force dut.exu_alu_agu_forward_valid_i = 1'b1;
        force dut.exu_alu_bypass_commit_id_i = 'd3;
        force dut.exu_alu_agu_forward_data_i = 32'h1122_3344;
        exu_lsu_dtcm_bypass_lookahead_valid_i = 1'b1;
        exu_lsu_dtcm_bypass_lookahead_commit_id_i = 'd1;
        exu_lsu_bypass_valid_i = 1;
        exu_lsu_bypass_commit_id_i = 'd2;
        exu_lsu_bypass_data_i = 32'hcafe_babe;
        @(posedge clk);
        #1;
        exu_lsu_bypass_valid_i = 0;
        check_bit("dispatch delayed LSU valid", 1'b1,
                  dut.exu_lsu_normal_bypass_valid_q);
        check32("dispatch delayed LSU commit ID", 32'd2,
                dut.exu_lsu_normal_bypass_commit_id_q);
        // 普通读取响应与 DTCM 提前完成同时出现时，普通响应优先保存。
        // DTCM 编号寄存器在有效位为零时没有定义值，不能读取该值作为检查条件。
        check_bit("dispatch colliding DTCM prediction deferred", 1'b0,
                  dut.exu_lsu_dtcm_bypass_valid_q);
        check32("dispatch colliding LSU selected commit ID", 32'd2,
                dut.exu_lsu_bypass_commit_id_timing);
        check_bit("dispatch ALU AGU forward valid", 1'b1,
                  dut.agu_forward_valid[3]);
        check_bit("dispatch LSU AGU forward valid", 1'b1,
                  dut.agu_forward_valid[2]);
        check32("dispatch ALU AGU forward data", 32'h1122_3344,
                dut.agu_forward_data[3]);
        check32("dispatch LSU AGU forward data", 32'hcafe_babe,
                dut.agu_forward_data[2]);

        // 普通响应撤销后，DTCM 提前完成可独立保存其提交编号。
        @(posedge clk);
        #1;
        exu_lsu_dtcm_bypass_lookahead_valid_i = 1'b0;
        check_bit("dispatch delayed DTCM valid", 1'b1,
                  dut.exu_lsu_dtcm_bypass_valid_q);
        check32("dispatch delayed DTCM bypass commit ID", 32'd1,
                dut.exu_lsu_dtcm_bypass_commit_id_q);
        check32("dispatch delayed DTCM selected commit ID", 32'd1,
                dut.exu_lsu_bypass_commit_id_timing);

        // P5 把 alu_result_sel[0] 改为 current/wait 并行译码后再选择。覆盖
        // 基础 ALU、条件分支、Zbb 位以及 X 选择回退到原完整控制字编码的情况。
        // 参考值是原始 `logic_alu_op_info -> encode` 的最低位；因此同时检查
        // 当前指令和等待指令分别检查零、一选择值及四态默认处理。
        selector_current_info = '0;
        selector_wait_info = '0;
        selector_wait_class = '0;
        selector_current_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_ALU;
        selector_current_info[`DECINFO_ALU_ADD] = 1'b1;
        drive_parallel_result_sel_lsb(1'b0, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 current ADD result selector LSB");

        selector_current_info = '0;
        selector_current_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_BJP;
        selector_current_info[`DECINFO_BJP_BEQ] = 1'b1;
        drive_parallel_result_sel_lsb(1'b0, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 current BEQ result selector LSB");

        selector_current_info = '0;
        selector_current_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_BJP;
        selector_current_info[`DECINFO_BJP_BLTU] = 1'b1;
        drive_parallel_result_sel_lsb(1'b0, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 current BLTU result selector LSB");

        selector_current_info = '0;
        selector_current_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_ALU;
        selector_current_info[`DECINFO_ALU_XNOR] = 1'b1;
        drive_parallel_result_sel_lsb(1'b0, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 current XNOR result selector LSB");

        selector_current_info = '0;
        selector_wait_info = '0;
        selector_wait_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_ALU;
        selector_wait_info[`DECINFO_ALU_SRA] = 1'b1;
        selector_wait_class = '0;
        selector_wait_class[0] = 1'b1;
        drive_parallel_result_sel_lsb(1'b1, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 wait SRA result selector LSB");

        selector_wait_info = '0;
        selector_wait_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_BJP;
        selector_wait_info[`DECINFO_BJP_BGE] = 1'b1;
        selector_wait_class = '0;
        selector_wait_class[1] = 1'b1;
        drive_parallel_result_sel_lsb(1'b1, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 wait BGE result selector LSB");

        // selector 为 X 时 plain case 必须使用旧的完整编码，而不能用布尔
        // 与或网络合并 current/wait 两个结果。
        selector_current_info = '0;
        selector_current_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_ALU;
        selector_current_info[`DECINFO_ALU_ADD] = 1'b1;
        selector_wait_info = '0;
        selector_wait_info[`DECINFO_GRP_BUS] = `DECINFO_GRP_ALU;
        selector_wait_info[`DECINFO_ALU_SLL] = 1'b1;
        selector_wait_class = '0;
        selector_wait_class[0] = 1'b1;
        drive_parallel_result_sel_lsb(1'bx, selector_current_info,
                                     selector_wait_info, selector_wait_class);
        check_parallel_result_sel_lsb("dispatch P5 X wait selection preserves legacy LSB");
        release_parallel_result_sel_lsb();

        // 通过内部交接信号检查等待项唤醒和就绪状态更新。
        // 该小型平台没有连接这些端口，因此 force 只驱动寄存事件条件，并保留正常调度数据激励。
        // 先设置未复位的等待项字段，再释放强制值，使 RTL 就绪寄存器成为唯一过程驱动。
        force dut.wait_rs1_ready = 1'b0;
        force dut.wait_rs2_ready = 1'b0;
        force dut.wait_rs1_dep_id = 'd1;
        force dut.wait_rs2_dep_id = 'd1;
        release dut.wait_rs1_ready;
        release dut.wait_rs2_ready;
        release dut.wait_rs1_dep_id;
        release dut.wait_rs2_dep_id;
        force dut.wait_valid_live = 1'b1;
        force dut.commit_wait_wakeup = 1'b1;
        force dut.wait_capture_update = 1'b1;
        force dut.wait_payload_local_update = 1'b0;
        force dut.commit_id_i = 'd1;
        force dut.commit_reg_wdata_i = 32'h1234_5678;
`ifdef PIPELINE_STAGES_NON3
        force dut.u_hdu.gen_registered.u_hdu.rd_we_valid = 1'b1;
        force dut.u_hdu.gen_registered.u_hdu.alloc_rd_we_i = 1'b1;
        force dut.u_hdu.gen_registered.u_hdu.held_rs1_alloc_match_i = 1'b1;
        force dut.u_hdu.gen_registered.u_hdu.held_rs2_alloc_match_i = 1'b1;
        force dut.u_hdu.gen_registered.u_hdu.commit_id_o = 'd1;
`endif
        @(posedge clk);
        #1;
        check32("dispatch wait RS1 wakeup data", 32'h1234_5678,
                dut.wait_rs1_rdata);
        check32("dispatch wait RS2 wakeup data", 32'h1234_5678,
                dut.wait_rs2_rdata);
        check_bit("dispatch wait RS1 ready", 1'b1, dut.wait_rs1_ready);
        check_bit("dispatch wait RS2 ready", 1'b1, dut.wait_rs2_ready);
`ifdef PIPELINE_STAGES_NON3
        check32("dispatch HDU sidecar RS1 ID", 32'd1,
                dut.u_hdu.gen_registered.u_hdu.rs1_dep_id_q);
        check32("dispatch HDU sidecar RS2 ID", 32'd1,
                dut.u_hdu.gen_registered.u_hdu.rs2_dep_id_q);
`endif

        finish_case("dispatch");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=dispatch");
    end
endmodule
