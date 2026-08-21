`include "defines.svh"

// 本测试平台检查写穿透热缓存查询。
// 查询必须使用指令的 I 型立即数，不能使用通用译码立即数。
module dispatch_hot_cache_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic [7:0][`REG_DATA_WIDTH-1:0] tb_commit_wdata_candidates;
    logic [2:0] tb_commit_wdata_src_sel;
    logic tb_snoop_valid;
    logic [`BUS_ADDR_WIDTH-1:0] tb_snoop_addr;

    dispatch #(
        .PIPELINE_STAGES(5),
        .ENABLE_ZBA(1'b1),
        .ENABLE_ZBB(1'b1),
        .ENABLE_ZBS(1'b1),
        .ENABLE_ZBC(1'b1),
        .ENABLE_MISALIGNED_DATA(1'b1),
        .ENABLE_LSU_HOT_CACHE(1'b1),
        .LSU_HOT_CACHE_DEPTH(64),
        .LSU_HOT_CACHE_WAYS(1),
        .ENABLE_BPU_ENHANCED(1'b1)
    ) dut (
        .clk,
        .rst_n,
        .commit_reg_wdata_candidates_i(tb_commit_wdata_candidates),
        .commit_reg_wdata_src_sel_i(tb_commit_wdata_src_sel),
        .lsu_hot_cache_snoop_valid_i(tb_snoop_valid),
        .lsu_hot_cache_snoop_addr_i(tb_snoop_addr)
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 1'b0;
        tb_commit_wdata_candidates = '0;
        tb_commit_wdata_src_sel = '0;
        tb_snoop_valid = 1'b0;
        tb_snoop_addr = '0;
        repeat (2) @(posedge clk);

        @(negedge clk);
        rst_n = 1'b1;

        // 热读只有在命中、LSU 可立即服务且未被中断取消时才可旁路。
        force dut.exu_lsu_dtcm_bypass_valid_q = 1'b0;
        force dut.exu_lsu_normal_bypass_valid_q = 1'b0;
        force dut.exu_lsu_bypass_hot_valid_i = 1'b1;
        force dut.commit_id_o = 2'd2;
        force dut.commit_valid_i = 1'b1;
        force dut.commit_id_i = 2'd1;
        force dut.pipe_reg_waddr_o = 5'd9;
        // 完成编号有效位与保存的目的寄存器属于同一条执行指令。
        force dut.pipe_stage3_ticket_valid_o = 1'b1;
        force dut.reg_waddr_i = `ZeroReg;
        force dut.lsu_hot_cache_hit_o = 1'b0;
        force dut.lsu_hot_cache_ready_i = 1'b0;
        force dut.int_assert_i = 1'b1;
        #1;
        check_bit("dispatch ignores incomplete hot read", 1'b0,
                  dut.lsu_hot_bypass_valid_local);
        check_bit("dispatch ignores incomplete hot read timing", 1'b0,
                  dut.exu_lsu_bypass_valid_timing);

        // 已寄存的 LSU 完成结果与新的热缓存结果同时出现时，前者的提交编号优先。
        force dut.exu_lsu_normal_bypass_valid_q = 1'b1;
        force dut.exu_lsu_normal_bypass_commit_id_q = 2'd1;
        #1;
        check32("dispatch normal LSU completion priority", 32'd1,
                dut.exu_lsu_bypass_commit_id_timing);
        check_bit("dispatch normal LSU completion is current WBU candidate", 1'b1,
                  dut.lsu_load_bypass_commit_now);
        force dut.exu_lsu_dtcm_bypass_valid_q = 1'b1;
        force dut.exu_lsu_dtcm_bypass_commit_id_q = 2'd3;
        #1;
        check32("dispatch DTCM completion priority", 32'd3,
                dut.exu_lsu_bypass_commit_id_timing);
        check_bit("dispatch DTCM completion is current WBU candidate", 1'b1,
                  dut.lsu_load_bypass_commit_now);

        force dut.exu_lsu_dtcm_bypass_valid_q = 1'b0;
        force dut.exu_lsu_normal_bypass_valid_q = 1'b0;
        force dut.exu_lsu_bypass_hot_valid_i = 1'b0;
        force dut.lsu_hot_cache_hit_o = 1'b1;
        force dut.lsu_hot_cache_ready_i = 1'b1;
        force dut.int_assert_i = 1'b0;
        #1;
        check_bit("dispatch rebuilds local hot completion", 1'b1,
                  dut.exu_lsu_bypass_valid_timing);
        check32("dispatch hot completion uses pipe commit id", 32'd2,
                dut.exu_lsu_bypass_commit_id_timing);
        check_bit("dispatch hot completion is not current WBU candidate", 1'b0,
                  dut.lsu_load_bypass_commit_now);

        // 热缓存结果对应 dispatch_pipe 已保存的指令，不对应当前 IDU 指令。
        // 当前目的寄存器为 x0 时，不能取消前一条非零目的寄存器 load 的结果。
        force dut.pipe_reg_waddr_o = 5'd9;
        force dut.reg_waddr_i = `ZeroReg;
        #1;
        check_bit("dispatch prior nonzero hot load survives current x0", 1'b1,
                  dut.lsu_hot_bypass_valid_local);

        // 前一条 x0 load 没有可发布的提交编号，即使当前 IDU 指令的目的寄存器非零也不能发布结果。
        force dut.pipe_reg_waddr_o = `ZeroReg;
        force dut.pipe_stage3_ticket_valid_o = 1'b0;
        force dut.reg_waddr_i = 5'd9;
        #1;
        check_bit("dispatch prior x0 hot load stays suppressed", 1'b0,
                  dut.lsu_hot_bypass_valid_local);
        check_bit("dispatch prior x0 hot load has no bypass timing", 1'b0,
                  dut.exu_lsu_bypass_valid_timing);

        // 普通读取响应与 DTCM 提前完成同时出现时，必须先保存已到达数据的完成编号。
        release dut.exu_lsu_dtcm_bypass_valid_q;
        release dut.exu_lsu_normal_bypass_valid_q;
        release dut.exu_lsu_normal_bypass_commit_id_q;
        release dut.exu_lsu_dtcm_bypass_commit_id_q;
        force dut.exu_lsu_bypass_valid_i = 1'b1;
        force dut.exu_lsu_bypass_hot_valid_i = 1'b0;
        force dut.exu_lsu_bypass_commit_id_i = 2'd1;
        force dut.exu_lsu_dtcm_bypass_lookahead_valid_i = 1'b1;
        force dut.exu_lsu_dtcm_bypass_lookahead_commit_id_i = 2'd3;
        @(posedge clk);
        #1;
        check_bit("dispatch retains current LSU response", 1'b1,
                  dut.exu_lsu_normal_bypass_valid_q);
        check_bit("dispatch defers colliding DTCM prediction", 1'b0,
                  dut.exu_lsu_dtcm_bypass_valid_q);
        check32("dispatch retains current LSU response id", 32'd1,
                dut.exu_lsu_bypass_commit_id_timing);
        release dut.exu_lsu_bypass_valid_i;
        release dut.exu_lsu_bypass_commit_id_i;
        release dut.exu_lsu_dtcm_bypass_lookahead_valid_i;
        release dut.exu_lsu_dtcm_bypass_lookahead_commit_id_i;

        release dut.exu_lsu_dtcm_bypass_valid_q;
        release dut.exu_lsu_normal_bypass_valid_q;
        release dut.exu_lsu_bypass_hot_valid_i;
        release dut.exu_lsu_normal_bypass_commit_id_q;
        release dut.exu_lsu_dtcm_bypass_commit_id_q;
        release dut.lsu_hot_cache_hit_o;
        release dut.lsu_hot_cache_ready_i;
        release dut.int_assert_i;
        release dut.commit_id_o;
        release dut.commit_valid_i;
        release dut.commit_id_i;
        release dut.pipe_reg_waddr_o;
        release dut.pipe_stage3_ticket_valid_o;
        release dut.reg_waddr_i;

        // 先填充实际六十四项目录，写入事件寄存一周期后更新数据、标签和有效位数组。
        force dut.lsu_hot_cache_meta_valid_i = 1'b0;
        force dut.lsu_hot_cache_meta_addr_i = '0;
        force dut.lsu_hot_cache_meta_way_i = 1'b0;
        force dut.lsu_hot_cache_meta_clear_i = 1'b0;
        force dut.lsu_hot_cache_meta_live_store_valid_i = 1'b1;
        force dut.lsu_hot_cache_meta_live_store_beat_i = 14'h0010;
        force dut.lsu_hot_cache_meta_queued_store_valid_i = 1'b0;
        force dut.lsu_hot_cache_meta_queued_store_beat_i = '0;
        force dut.lsu_hot_cache_meta_split_store_valid_i = 1'b0;
        force dut.lsu_hot_cache_meta_split_store_beat_i = '0;
        force dut.lsu_hot_cache_meta_fill_valid_i = 1'b0;
        force dut.lsu_hot_cache_meta_fill_beat_i = '0;
        @(posedge clk);
        @(negedge clk);
        force dut.lsu_hot_cache_meta_live_store_valid_i = 1'b0;
        @(posedge clk);
        #1;
        check_bit("dispatch hot directory valid", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.hot_valid0[6'h10]);
        check32("dispatch hot directory tag", 32'h0000_0000,
                dut.gen_dispatch_lsu_hot_cache.hot_tag0[6'h10]);

        // A peer write masks a same-cycle lookup and invalidates exactly the
        // matching private-L1 directory entry at the following edge.
        @(negedge clk);
        tb_snoop_valid = 1'b1;
        tb_snoop_addr = 32'h8010_0040;
        #1;
        check_bit("dispatch peer snoop is cacheable", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.snoop_hot_cacheable);
        check32("dispatch peer snoop index", 32'h0000_0010,
                dut.gen_dispatch_lsu_hot_cache.snoop_hot_idx);
        @(posedge clk);
        #1;
        check_bit("dispatch peer snoop invalidates matching L1 entry", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.hot_valid0[6'h10]);
        @(negedge clk);
        tb_snoop_valid = 1'b0;
        force dut.lsu_hot_cache_meta_live_store_valid_i = 1'b1;
        @(posedge clk);
        @(negedge clk);
        force dut.lsu_hot_cache_meta_live_store_valid_i = 1'b0;
        @(posedge clk);
        #1;
        check_bit("dispatch local refill restores private L1 entry", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.hot_valid0[6'h10]);

        // 使用 lw x0,-4(x1)，并将通用译码立即数设置为不同值。
        // WBU 提供 x1=0x80100044，因此 I 型查询地址必须为 0x0040，而不是 dec_imm_i 对应的 0x0048。
        @(negedge clk);
        force dut.inst_i = 32'hffc0_a003;
        force dut.dec_imm_i = 32'h0000_0004;
        force dut.current_is_load = 1'b1;
        force dut.dec_info_bus_i =
            ({`DECINFO_WIDTH{1'b0}} | ({{(`DECINFO_WIDTH-1){1'b0}}, 1'b1}
             << `DECINFO_MEM_LW));
        tb_commit_wdata_candidates[7] = 32'h8010_0044;
        tb_commit_wdata_src_sel = 3'd7;
        force dut.current_gpr_write_through = 1'b1;
        force dut.current_gpr_raw_selected = 1'b0;
        force dut.current_rs1_agu_forward_candidate = 1'b0;
        force dut.issue_from_wait = 1'b0;
        force dut.dispatch_pipe_stall_flag = '0;
        force dut.lsu_hot_cache_meta_live_store_valid_i = 1'b1;
        #1;

        check32("dispatch hot I immediate", 32'hffff_fffc,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_i_imm);
        check32("dispatch hot I immediate offset", 32'h0000_0040,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_offset);
        check_bit("dispatch hot I immediate no wrap", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_offset_wrap);
        check_bit("dispatch hot aligned load candidate", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.commit_src_hot_load_candidate[7]);
        check32("dispatch hot aligned index", 32'h0000_0010,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_idx);
        check32("dispatch hot aligned tag", 32'h0000_0000,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_tag);
        check_bit("dispatch hot aligned directory hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.commit_src_hot_hit_candidate[7]);
        check_bit("dispatch hot selected directory hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.commit_hot_load_hit_candidate);
        check_bit("dispatch hot aligned index collision", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.commit_src_hot_idx_match[0][7]);
        @(posedge clk);
        #1;
        check_bit("dispatch hot aligned pipe conflict", 1'b1,
                  dut.pipe_lsu_hot_cache_meta_conflict);

        // 相同数据来源执行未对齐字 load 时，即使索引相同也不能参与标签和有效位冲突清除。
        @(negedge clk);
        force dut.inst_i = 32'hffd0_a003;
        force dut.dec_imm_i = 32'hffff_fffd;
        #1;
        check32("dispatch hot unaligned I immediate", 32'hffff_fffd,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_i_imm);
        check32("dispatch hot unaligned offset", 32'h0000_0041,
                dut.gen_dispatch_lsu_hot_cache.gen_commit_hot_lookup[7]
                    .commit_hot_offset);
        check_bit("dispatch hot unaligned load rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.commit_src_hot_load_candidate[7]);
        check_bit("dispatch hot unaligned collision rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.commit_src_hot_idx_match[0][7]);
        @(posedge clk);
        #1;
        check_bit("dispatch hot unaligned pipe conflict rejected", 1'b0,
                  dut.pipe_lsu_hot_cache_meta_conflict);

        // 原始 GPR 查询使用当前指令的 I 型字段。
        // 通用译码立即数指向另一缓存项，命中结果用于确认热缓存查询使用独立立即数通路。
        @(negedge clk);
        force dut.inst_i = 32'hffc0_a003;
        force dut.dec_imm_i = 32'h0000_0004;
        force dut.current_is_load = 1'b1;
        force dut.dec_info_bus_i =
            ({`DECINFO_WIDTH{1'b0}} | ({{(`DECINFO_WIDTH-1){1'b0}}, 1'b1}
             << `DECINFO_MEM_LW));
        force dut.rs1_raw_rdata_i = 32'h8010_0044;
        force dut.current_gpr_write_through = 1'b0;
        force dut.current_gpr_raw_selected = 1'b1;
        force dut.current_rs1_agu_forward_candidate = 1'b0;
        force dut.issue_from_wait = 1'b0;
        #1;
        check32("dispatch hot current raw I immediate", 32'hffff_fffc,
                dut.gen_dispatch_lsu_hot_cache.current_hot_i_imm);
        check32("dispatch hot current raw I immediate offset", 32'h0000_0040,
                dut.gen_dispatch_lsu_hot_cache.current_hot_offset);
        check_bit("dispatch hot current raw hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.current_rf_hot_load_hit_candidate);
        check_bit("dispatch hot current raw collision", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.current_gpr_hot_idx_match[0]);

        // AGU 保存的结果来源使用独立查询副本。
        // 本地地址相加和标签读取必须使用当前指令字段，不能选择通用译码立即数。
        force dut.current_rs1_agu_forward_candidate = 1'b1;
        force dut.hdu_rs1_dep_id = 2'd2;
        force dut.agu_forward_data[2] = 32'h8010_0044;
        #1;
        check32("dispatch hot current AGU I immediate", 32'hffff_fffc,
                dut.gen_dispatch_lsu_hot_cache.gen_current_fwd_hot_lookup[2]
                    .current_fwd_hot_i_imm);
        check32("dispatch hot current AGU I immediate offset", 32'h0000_0040,
                dut.gen_dispatch_lsu_hot_cache.gen_current_fwd_hot_lookup[2]
                    .fwd_hot_offset);
        check_bit("dispatch hot current AGU hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.current_fwd_hot_hit_candidate[2]);
        check_bit("dispatch hot current AGU collision", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.current_fwd_hot_idx_match[0][2]);

        // 等待项保存自己的三十二位解压缩指令，其原始 GPR 查询必须独立于 wait_dec_imm。
        force dut.issue_from_wait = 1'b1;
        force dut.wait_inst = 32'hffc0_a003;
        force dut.wait_dec_imm = 32'h0000_0004;
        force dut.wait_dec_info_bus =
            ({`DECINFO_WIDTH{1'b0}} | ({{(`DECINFO_WIDTH-1){1'b0}}, 1'b1}
             << `DECINFO_MEM_LW));
        force dut.wait_is_load = 1'b1;
        force dut.wait_rs1_ready = 1'b1;
        force dut.wait_rs1_rdata = 32'h8010_0044;
        force dut.gen_dispatch_lsu_hot_cache.wait_hot_fwd_selected = 1'b0;
        #1;
        check32("dispatch hot wait raw I immediate", 32'hffff_fffc,
                dut.gen_dispatch_lsu_hot_cache.wait_hot_i_imm);
        check32("dispatch hot wait raw I immediate offset", 32'h0000_0040,
                dut.gen_dispatch_lsu_hot_cache.wait_hot_offset);
        check_bit("dispatch hot wait raw hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.wait_hot_hit_candidate);
        check_bit("dispatch hot wait raw collision", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.wait_hot_idx_match_selected[0]);

        // 等待项的 AGU 前递使用独立标签 RAM 读取，也必须从 wait_inst 取得 I 型立即数。
        force dut.gen_dispatch_lsu_hot_cache.wait_hot_fwd_selected = 1'b1;
        force dut.wait_rs1_dep_id = 2'd3;
        force dut.agu_forward_data[3] = 32'h8010_0044;
        #1;
        check32("dispatch hot wait AGU I immediate", 32'hffff_fffc,
                dut.gen_dispatch_lsu_hot_cache.gen_current_fwd_hot_lookup[3]
                    .wait_fwd_hot_i_imm);
        check32("dispatch hot wait AGU I immediate offset", 32'h0000_0040,
                dut.gen_dispatch_lsu_hot_cache.gen_current_fwd_hot_lookup[3]
                    .wait_fwd_hot_offset);
        check_bit("dispatch hot wait AGU hit", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.wait_fwd_hot_hit_candidate[3]);
        check_bit("dispatch hot wait AGU collision", 1'b1,
                  dut.gen_dispatch_lsu_hot_cache.wait_fwd_hot_idx_match[0][3]);

        // 四个查询副本在比较索引前都必须满足普通对齐 load 条件。
        // 未对齐字 load 即使与当前标签和有效位索引相同，也不能取消热缓存读取。
        force dut.inst_i = 32'hffd0_a003;
        force dut.wait_inst = 32'hffd0_a003;
        force dut.dec_imm_i = 32'h0000_0000;
        force dut.wait_dec_imm = 32'h0000_0000;
        force dut.current_rs1_agu_forward_candidate = 1'b0;
        force dut.current_gpr_write_through = 1'b0;
        force dut.current_gpr_raw_selected = 1'b1;
        force dut.gen_dispatch_lsu_hot_cache.wait_hot_fwd_selected = 1'b0;
        #1;
        check_bit("dispatch hot current raw unaligned collision rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.current_gpr_hot_idx_match[0]);
        check_bit("dispatch hot wait raw unaligned collision rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.wait_hot_idx_match_selected[0]);

        force dut.current_rs1_agu_forward_candidate = 1'b1;
        force dut.hdu_rs1_dep_id = 2'd2;
        force dut.gen_dispatch_lsu_hot_cache.wait_hot_fwd_selected = 1'b1;
        force dut.wait_rs1_dep_id = 2'd3;
        #1;
        check_bit("dispatch hot current AGU unaligned collision rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.current_fwd_hot_idx_match[0][2]);
        check_bit("dispatch hot wait AGU unaligned collision rejected", 1'b0,
                  dut.gen_dispatch_lsu_hot_cache.wait_fwd_hot_idx_match[0][3]);

        finish_case("dispatch_hot_cache");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=dispatch_hot_cache");
    end
endmodule
