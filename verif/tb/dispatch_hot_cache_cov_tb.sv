`include "defines.svh"

// Check the write-through hot-cache query.  The lookup must use the
// instruction's I-type immediate rather than the generic decode immediate.
module dispatch_hot_cache_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    logic rst_n;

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
        .rst_n
    );

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 1'b0;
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
        force dut.lsu_hot_cache_hit_o = 1'b0;
        force dut.lsu_hot_cache_ready_i = 1'b0;
        force dut.int_assert_i = 1'b1;
        #1;
        check_bit("dispatch ignores incomplete hot read", 1'b0,
                  dut.lsu_hot_bypass_valid_local);
        check_bit("dispatch ignores incomplete hot read timing", 1'b0,
                  dut.exu_lsu_bypass_valid_timing);

        // Registered LSU completions retain their prior commit-ID priority
        // when they coincide with a new hot completion.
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

        // Fill the actual 64-entry directory first.  The metadata event is
        // registered for one cycle before it updates the data/tag arrays.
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

        // lw x0, -4(x1), with a deliberately different generic immediate.
        // A WBU source supplies x1 = 0x80100044, so the I-type lookup offset
        // must be 0x0040 rather than the 0x0048 implied by dec_imm_i.
        @(negedge clk);
        force dut.inst_i = 32'hffc0_a003;
        force dut.dec_imm_i = 32'h0000_0004;
        force dut.current_is_load = 1'b1;
        force dut.dec_info_bus_i =
            ({`DECINFO_WIDTH{1'b0}} | ({{(`DECINFO_WIDTH-1){1'b0}}, 1'b1}
             << `DECINFO_MEM_LW));
        force dut.commit_reg_wdata_candidates_i[7] = 32'h8010_0044;
        force dut.commit_reg_wdata_src_sel_i = 3'd7;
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

        // The same source with an unaligned word load must not participate in
        // the metadata conflict clear path, even when its index is equal.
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

        // The raw GPR query uses the current instruction's I-type field.
        // The generic decode immediate deliberately points at a different
        // cache entry, so a hit proves that the hot lookup has its own local
        // immediate path.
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

        // An AGU-held producer has an independent query copy.  It must use
        // the same current instruction field without selecting the generic
        // decoded immediate before its local add and tag read.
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

        // The waiting payload keeps its own decompressed 32-bit instruction.
        // Its raw-GPR query must therefore be independent of wait_dec_imm.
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

        // The waiting AGU-forward path is a separate tag-RAM read and must
        // take the I-type immediate from wait_inst as well.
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

        // All four query copies retain their existing ordinary-aligned-load
        // qualification before producing an index collision.  The address
        // still shares the live metadata index, but an unaligned word load
        // must not invalidate a hot read.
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
