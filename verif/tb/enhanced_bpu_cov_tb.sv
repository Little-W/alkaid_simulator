`timescale 1ns/1ps

`include "defines.svh"

// Parameter-sweep stimulus for the optional enhanced predictor.  Two small
// instances retain both compressed/non-compressed and TAGE/non-TAGE generated
// implementations in the coverage database while keeping initialization fast.
module enhanced_bpu_cov_tb;
    logic clk = 1'b0;
    logic rst_n;
    logic [`INST_ADDR_WIDTH-1:0] pc_i;
    logic pc_valid_i;
    logic lookup_advance_i;
    logic suspend_after_jump_token_i;
    logic [`INST_ADDR_WIDTH-1:0] cond_recovery_pc_i;
    logic [1:0] cond_recovery_ghr_i;
    logic cond_recovery_select_i;
    logic fetch_meta_addr_push_i;
    logic fetch_meta_addr_push_ptr_i;
    logic fetch_meta_addr_rd_ptr_i;
    logic fetch_meta_inst_push_i;
    logic fetch_meta_inst_wr_ptr_i;
    logic fetch_meta_inst_rd_ptr_i;
    logic fetch_meta_inst_empty_i;
    logic update_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] update_pc_i;
    logic [`INST_ADDR_WIDTH-1:0] update_target_i;
    logic [`INST_ADDR_WIDTH-1:0] update_next_i;
    logic [`BP_KIND_WIDTH-1:0] update_kind_i;
    logic real_taken_i;
    logic update_backward_i;
    logic [1:0] update_ghr_i;
    logic [6:0] p5_tage_force_idx;

    wire no_tage_branch_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_branch_addr_o;
    wire no_tage_pred_taken_o;
    wire no_tage_is_pred_branch_o;
    wire no_tage_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_pred_target_o;
    wire [1:0] no_tage_pred_ghr_o;
    wire no_tage_fetch_pred_taken_o;
    wire no_tage_fetch_is_pred_branch_o;
    wire no_tage_fetch_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_fetch_pred_target_o;
    wire [1:0] no_tage_fetch_pred_ghr_o;

    wire tage_branch_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] tage_branch_addr_o;
    wire tage_pred_taken_o;
    wire tage_is_pred_branch_o;
    wire tage_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] tage_pred_target_o;
    wire [1:0] tage_pred_ghr_o;
    wire tage_fetch_pred_taken_o;
    wire tage_fetch_is_pred_branch_o;
    wire tage_fetch_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] tage_fetch_pred_target_o;
    wire [1:0] tage_fetch_pred_ghr_o;

    always #5 clk = ~clk;

    `include "coverage_check_tasks.svh"

    enhanced_bpu #(
        .ENABLE_C(1'b0),
        .BPU_BTB_SETS(2),
        .BPU_GSHARE_ENTRIES(2),
        .BPU_GHR_BITS(2),
        .ENABLE_BPU_LOOP_PRED(1'b0),
        .BPU_LOOP_ENTRIES(2),
        .BPU_LOOP_TAG_WIDTH(2),
        .BPU_LOOP_COUNT_WIDTH(2),
        .BPU_ENH_RAS_DEPTH(2),
        .ENABLE_BPU_TAGE(1'b0),
        .BPU_TAGE_TABLES(2),
        .BPU_TAGE_ENTRIES(2),
        .BPU_TAGE_TAG_WIDTH(2),
        .BPU_TAGE_HIST0(1),
        .BPU_TAGE_HIST1(2),
        .BPU_TAGE_HIST2(3),
        .BPU_TAGE_HIST3(4)
    ) u_no_tage (
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i),
        .pc_valid_i(pc_valid_i),
        .lookup_advance_i(lookup_advance_i),
        .suspend_after_jump_token_i(suspend_after_jump_token_i),
        .cond_recovery_pc_i(cond_recovery_pc_i),
        .cond_recovery_ghr_i(cond_recovery_ghr_i),
        .cond_recovery_select_i(cond_recovery_select_i),
        .branch_taken_o(no_tage_branch_taken_o),
        .branch_addr_o(no_tage_branch_addr_o),
        .pred_taken_o(no_tage_pred_taken_o),
        .is_pred_branch_o(no_tage_is_pred_branch_o),
        .is_pred_jalr_o(no_tage_is_pred_jalr_o),
        .pred_target_o(no_tage_pred_target_o), .pred_ghr_o(no_tage_pred_ghr_o),
        .fetch_meta_addr_push_i(fetch_meta_addr_push_i),
        .fetch_meta_addr_push_ptr_i(fetch_meta_addr_push_ptr_i),
        .fetch_meta_addr_rd_ptr_i(fetch_meta_addr_rd_ptr_i),
        .fetch_meta_inst_push_i(fetch_meta_inst_push_i),
        .fetch_meta_inst_wr_ptr_i(fetch_meta_inst_wr_ptr_i),
        .fetch_meta_inst_rd_ptr_i(fetch_meta_inst_rd_ptr_i),
        .fetch_meta_inst_empty_i(fetch_meta_inst_empty_i),
        .fetch_pred_taken_o(no_tage_fetch_pred_taken_o),
        .fetch_is_pred_branch_o(no_tage_fetch_is_pred_branch_o),
        .fetch_is_pred_jalr_o(no_tage_fetch_is_pred_jalr_o),
        .fetch_pred_target_o(no_tage_fetch_pred_target_o),
        .fetch_pred_ghr_o(no_tage_fetch_pred_ghr_o),
        .update_valid_i(update_valid_i), .update_pc_i(update_pc_i),
        .update_target_i(update_target_i), .update_next_i(update_next_i),
        .update_kind_i(update_kind_i), .real_taken_i(real_taken_i),
        .update_backward_i(update_backward_i), .update_ghr_i(update_ghr_i)
    );

    enhanced_bpu #(
        .ENABLE_C(1'b1),
        .BPU_BTB_SETS(2),
        .BPU_GSHARE_ENTRIES(2),
        .BPU_GHR_BITS(2),
        .ENABLE_BPU_LOOP_PRED(1'b1),
        .BPU_LOOP_ENTRIES(2),
        .BPU_LOOP_TAG_WIDTH(2),
        .BPU_LOOP_COUNT_WIDTH(2),
        .BPU_ENH_RAS_DEPTH(2),
        .ENABLE_BPU_TAGE(1'b1),
        .BPU_TAGE_TABLES(4),
        .BPU_TAGE_ENTRIES(2),
        .BPU_TAGE_TAG_WIDTH(2),
        .BPU_TAGE_HIST0(1),
        .BPU_TAGE_HIST1(2),
        .BPU_TAGE_HIST2(3),
        .BPU_TAGE_HIST3(4)
    ) u_tage (
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i),
        .pc_valid_i(pc_valid_i),
        .lookup_advance_i(lookup_advance_i),
        .suspend_after_jump_token_i(suspend_after_jump_token_i),
        .cond_recovery_pc_i(cond_recovery_pc_i),
        .cond_recovery_ghr_i(cond_recovery_ghr_i),
        .cond_recovery_select_i(cond_recovery_select_i),
        .branch_taken_o(tage_branch_taken_o), .branch_addr_o(tage_branch_addr_o),
        .pred_taken_o(tage_pred_taken_o),
        .is_pred_branch_o(tage_is_pred_branch_o), .is_pred_jalr_o(tage_is_pred_jalr_o),
        .pred_target_o(tage_pred_target_o), .pred_ghr_o(tage_pred_ghr_o),
        .fetch_meta_addr_push_i(fetch_meta_addr_push_i),
        .fetch_meta_addr_push_ptr_i(fetch_meta_addr_push_ptr_i),
        .fetch_meta_addr_rd_ptr_i(fetch_meta_addr_rd_ptr_i),
        .fetch_meta_inst_push_i(fetch_meta_inst_push_i),
        .fetch_meta_inst_wr_ptr_i(fetch_meta_inst_wr_ptr_i),
        .fetch_meta_inst_rd_ptr_i(fetch_meta_inst_rd_ptr_i),
        .fetch_meta_inst_empty_i(fetch_meta_inst_empty_i),
        .fetch_pred_taken_o(tage_fetch_pred_taken_o),
        .fetch_is_pred_branch_o(tage_fetch_is_pred_branch_o),
        .fetch_is_pred_jalr_o(tage_fetch_is_pred_jalr_o),
        .fetch_pred_target_o(tage_fetch_pred_target_o),
        .fetch_pred_ghr_o(tage_fetch_pred_ghr_o),
        .update_valid_i(update_valid_i), .update_pc_i(update_pc_i),
        .update_target_i(update_target_i), .update_next_i(update_next_i),
        .update_kind_i(update_kind_i), .real_taken_i(real_taken_i),
        .update_backward_i(update_backward_i), .update_ghr_i(update_ghr_i)
    );

    // This specialization reaches the non-compressed P5-shaped 128-entry
    // TAGE implementation.  It deliberately shares the directed traffic
    // above so its physical RAM address permutation is exercised in normal
    // prediction, training, forwarding, and initialization traffic.
    enhanced_bpu #(
        .ENABLE_C(1'b0),
        .BPU_BTB_SETS(128),
        .BPU_GSHARE_ENTRIES(2),
        .BPU_GHR_BITS(2),
        .ENABLE_BPU_LOOP_PRED(1'b0),
        .BPU_LOOP_ENTRIES(2),
        .BPU_LOOP_TAG_WIDTH(2),
        .BPU_LOOP_COUNT_WIDTH(2),
        .BPU_ENH_RAS_DEPTH(0),
        .ENABLE_BPU_TAGE(1'b1),
        .BPU_TAGE_TABLES(4),
        .BPU_TAGE_ENTRIES(128),
        .BPU_TAGE_TAG_WIDTH(7),
        .BPU_TAGE_HIST0(4),
        .BPU_TAGE_HIST1(8),
        .BPU_TAGE_HIST2(12),
        .BPU_TAGE_HIST3(16)
    ) u_index_fold (
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i),
        .pc_valid_i(pc_valid_i),
        .lookup_advance_i(lookup_advance_i),
        .suspend_after_jump_token_i(suspend_after_jump_token_i),
        .cond_recovery_pc_i(cond_recovery_pc_i),
        .cond_recovery_ghr_i(cond_recovery_ghr_i),
        .cond_recovery_select_i(cond_recovery_select_i),
        .fetch_meta_addr_push_i(fetch_meta_addr_push_i),
        .fetch_meta_addr_push_ptr_i(fetch_meta_addr_push_ptr_i),
        .fetch_meta_addr_rd_ptr_i(fetch_meta_addr_rd_ptr_i),
        .fetch_meta_inst_push_i(fetch_meta_inst_push_i),
        .fetch_meta_inst_wr_ptr_i(fetch_meta_inst_wr_ptr_i),
        .fetch_meta_inst_rd_ptr_i(fetch_meta_inst_rd_ptr_i),
        .fetch_meta_inst_empty_i(fetch_meta_inst_empty_i),
        .update_valid_i(update_valid_i), .update_pc_i(update_pc_i),
        .update_target_i(update_target_i), .update_next_i(update_next_i),
        .update_kind_i(update_kind_i), .real_taken_i(real_taken_i),
        .update_backward_i(update_backward_i), .update_ghr_i(update_ghr_i)
    );

    task automatic drive_random;
        begin
            @(negedge clk);
            pc_i = {$urandom, 2'b00};
            pc_valid_i = $urandom_range(0, 1);
            lookup_advance_i = $urandom_range(0, 1);
            suspend_after_jump_token_i = $urandom_range(0, 1);
            cond_recovery_pc_i = {$urandom, 2'b00};
            cond_recovery_ghr_i = $urandom;
            cond_recovery_select_i = $urandom_range(0, 1);
            fetch_meta_addr_push_i = $urandom_range(0, 1);
            fetch_meta_addr_push_ptr_i = $urandom_range(0, 1);
            fetch_meta_addr_rd_ptr_i = $urandom_range(0, 1);
            fetch_meta_inst_push_i = $urandom_range(0, 1);
            fetch_meta_inst_wr_ptr_i = $urandom_range(0, 1);
            fetch_meta_inst_rd_ptr_i = $urandom_range(0, 1);
            fetch_meta_inst_empty_i = $urandom_range(0, 1);
            update_valid_i = $urandom_range(0, 1);
            update_pc_i = {$urandom, 2'b00};
            update_target_i = {$urandom, 2'b00};
            update_next_i = {$urandom, 2'b00};
            update_kind_i = $urandom_range(0, (1 << `BP_KIND_WIDTH) - 1);
            real_taken_i = $urandom_range(0, 1);
            update_backward_i = $urandom_range(0, 1);
            update_ghr_i = $urandom;
        end
    endtask

    task automatic train_and_lookup(
        input logic [`BP_KIND_WIDTH-1:0] kind,
        input logic [`INST_ADDR_WIDTH-1:0] pc,
        input logic [`INST_ADDR_WIDTH-1:0] target,
        input logic taken,
        input logic backward
    );
        begin
            @(negedge clk);
            pc_i = pc;
            pc_valid_i = 1'b1;
            lookup_advance_i = 1'b1;
            suspend_after_jump_token_i = 1'b0;
            cond_recovery_pc_i = pc;
            cond_recovery_ghr_i = update_ghr_i;
            cond_recovery_select_i = 1'b1;
            update_valid_i = 1'b1;
            update_pc_i = pc;
            update_target_i = target;
            update_next_i = pc + 32'd4;
            update_kind_i = kind;
            real_taken_i = taken;
            update_backward_i = backward;
            update_ghr_i = 2'b01;
            @(posedge clk);
            #1;
            @(negedge clk);
            update_valid_i = 1'b0;
            cond_recovery_select_i = 1'b0;
        end
    endtask

    // 两个相邻训练事件命中同一 TAGE 项。第一项分配为强跳转，第二项
    // 实际不跳转；第二项必须从待写入数据前递，得到弱跳转而不是重新分配。
    task automatic train_tage_same_index_back_to_back;
        begin
            @(negedge clk);
            pc_i = 32'h0000_0040;
            pc_valid_i = 1'b0;
            lookup_advance_i = 1'b0;
            suspend_after_jump_token_i = 1'b0;
            cond_recovery_select_i = 1'b0;
            fetch_meta_addr_push_i = 1'b0;
            fetch_meta_inst_push_i = 1'b0;
            update_valid_i = 1'b1;
            update_pc_i = 32'h0000_0040;
            update_target_i = 32'h0000_0030;
            update_next_i = 32'h0000_0042;
            update_kind_i = `BPKIND_BRANCH;
            real_taken_i = 1'b1;
            update_backward_i = 1'b0;
            update_ghr_i = 2'b00;
            @(posedge clk);
            #1;

            @(negedge clk);
            // 同一 PC 和 GHR 保证所有小表索引相同。
            update_valid_i = 1'b1;
            real_taken_i = 1'b0;
            @(posedge clk);
            #1;
            check_bit("TAGE same-index pending write", 1'b1,
                      u_tage.gen_tage.tage_wr_q[3]);
            check_bit("TAGE same-index pending valid", 1'b1,
                      u_tage.gen_tage.tage_wr_entry_q[3][6]);
            check_bit("TAGE same-index update forward", 1'b1,
                      u_tage.gen_tage.gen_tage_table[3].tage_update_forward);
            check_bit("TAGE same-index forwarded valid", 1'b1,
                      u_tage.gen_tage.tage_upd_valid[3]);
            check32("TAGE same-index forwarded strong taken", 32'd3,
                    {30'd0, u_tage.gen_tage.tage_upd_ctr[3]});

            @(negedge clk);
            update_valid_i = 1'b0;
            update_kind_i = `BPKIND_INVALID;
            @(posedge clk);
            #1;
            check_bit("TAGE same-index second pending write", 1'b1,
                      u_tage.gen_tage.tage_wr_q[3]);
            check_bit("TAGE same-index second pending valid", 1'b1,
                      u_tage.gen_tage.tage_wr_entry_q[3][6]);
            check32("TAGE same-index second payload weak taken", 32'd2,
                    {30'd0,
                     u_tage.gen_tage.tage_wr_entry_q[3][1:0]});

            @(posedge clk);
            #1;
            check_bit("TAGE same-index committed valid", 1'b1,
                      u_tage.gen_tage.tage_upd_valid[3]);
            check32("TAGE same-index committed weak taken", 32'd2,
                    {30'd0, u_tage.gen_tage.tage_upd_ctr[3]});
        end
    endtask

    function automatic logic p5_four_state(input integer value_index);
        case (value_index)
            0: p5_four_state = 1'b0;
            1: p5_four_state = 1'b1;
            2: p5_four_state = 1'bx;
            default: p5_four_state = 1'bz;
        endcase
    endfunction

    function automatic logic [6:0] p5_tage_physical_index(
        input integer table_index,
        input logic [6:0] logical_idx
    );
        if (table_index[0]) begin
            p5_tage_physical_index = {logical_idx[0], logical_idx[5:1],
                                      logical_idx[6]};
        end else begin
            p5_tage_physical_index = {logical_idx[1], logical_idx[5:2],
                                      logical_idx[6], logical_idx[0]};
        end
    endfunction

    task automatic check_p5_tage_ram_ports(
        input integer table_index,
        input logic [6:0] logical_idx,
        input logic [6:0] physical_idx
    );
        begin
            p5_tage_force_idx = logical_idx;
            case (table_index)
                0: begin
                    force u_index_fold.gen_tage.tage_idx[0] = p5_tage_force_idx;
                    force u_index_fold.gen_tage.gen_tage_table[0].tage_ram_write_idx =
                        p5_tage_force_idx;
                    #1;
                    check32("P5 TAGE table0 prediction address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[0].tage_ram_pred_addr});
                    check32("P5 TAGE table0 normal-write address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[0].tage_ram_write_addr});
                    release u_index_fold.gen_tage.tage_idx[0];
                    release u_index_fold.gen_tage.gen_tage_table[0].tage_ram_write_idx;
                end
                1: begin
                    force u_index_fold.gen_tage.tage_idx[1] = p5_tage_force_idx;
                    force u_index_fold.gen_tage.gen_tage_table[1].tage_ram_write_idx =
                        p5_tage_force_idx;
                    #1;
                    check32("P5 TAGE table1 prediction address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[1].tage_ram_pred_addr});
                    check32("P5 TAGE table1 normal-write address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[1].tage_ram_write_addr});
                    release u_index_fold.gen_tage.tage_idx[1];
                    release u_index_fold.gen_tage.gen_tage_table[1].tage_ram_write_idx;
                end
                2: begin
                    force u_index_fold.gen_tage.tage_idx[2] = p5_tage_force_idx;
                    force u_index_fold.gen_tage.gen_tage_table[2].tage_ram_write_idx =
                        p5_tage_force_idx;
                    #1;
                    check32("P5 TAGE table2 prediction address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[2].tage_ram_pred_addr});
                    check32("P5 TAGE table2 normal-write address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[2].tage_ram_write_addr});
                    release u_index_fold.gen_tage.tage_idx[2];
                    release u_index_fold.gen_tage.gen_tage_table[2].tage_ram_write_idx;
                end
                default: begin
                    force u_index_fold.gen_tage.tage_idx[3] = p5_tage_force_idx;
                    force u_index_fold.gen_tage.gen_tage_table[3].tage_ram_write_idx =
                        p5_tage_force_idx;
                    #1;
                    check32("P5 TAGE table3 prediction address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[3].tage_ram_pred_addr});
                    check32("P5 TAGE table3 normal-write address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[3].tage_ram_write_addr});
                    release u_index_fold.gen_tage.tage_idx[3];
                    release u_index_fold.gen_tage.gen_tage_table[3].tage_ram_write_idx;
                end
            endcase
        end
    endtask

    // The training-read port samples the table-local physical address at the
    // same edge as the logical update index.  Check all relevant four-state
    // values after that edge; forcing upd_idx itself would bypass this state
    // boundary and could not detect an accidental extra training cycle.
    task automatic check_p5_tage_update_read_address(
        input integer table_index,
        input logic [6:0] logical_idx,
        input logic [6:0] physical_idx
    );
        begin
            p5_tage_force_idx = logical_idx;
            case (table_index)
                0: force u_index_fold.gen_tage.upd_idx_capture[0] =
                    p5_tage_force_idx;
                1: force u_index_fold.gen_tage.upd_idx_capture[1] =
                    p5_tage_force_idx;
                2: force u_index_fold.gen_tage.upd_idx_capture[2] =
                    p5_tage_force_idx;
                default: force u_index_fold.gen_tage.upd_idx_capture[3] =
                    p5_tage_force_idx;
            endcase
            @(posedge clk);
            #1;
            case (table_index)
                0: begin
                    check32("P5 TAGE table0 training-read address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[0].tage_ram_update_addr});
                    release u_index_fold.gen_tage.upd_idx_capture[0];
                end
                1: begin
                    check32("P5 TAGE table1 training-read address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[1].tage_ram_update_addr});
                    release u_index_fold.gen_tage.upd_idx_capture[1];
                end
                2: begin
                    check32("P5 TAGE table2 training-read address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[2].tage_ram_update_addr});
                    release u_index_fold.gen_tage.upd_idx_capture[2];
                end
                default: begin
                    check32("P5 TAGE table3 training-read address permutation",
                            {25'b0, physical_idx}, {25'b0,
                            u_index_fold.gen_tage.gen_tage_table[3].tage_ram_update_addr});
                    release u_index_fold.gen_tage.upd_idx_capture[3];
                end
            endcase
        end
    endtask

    task automatic check_p5_tage_initialization_address(
        input integer table_index,
        input logic [6:0] physical_idx
    );
        begin
            #1;
            case (table_index)
                0: check32("P5 TAGE table0 initialization address permutation",
                           {25'b0, physical_idx}, {25'b0,
                           u_index_fold.gen_tage.gen_tage_table[0].tage_ram_write_addr});
                1: check32("P5 TAGE table1 initialization address permutation",
                           {25'b0, physical_idx}, {25'b0,
                           u_index_fold.gen_tage.gen_tage_table[1].tage_ram_write_addr});
                2: check32("P5 TAGE table2 initialization address permutation",
                           {25'b0, physical_idx}, {25'b0,
                           u_index_fold.gen_tage.gen_tage_table[2].tage_ram_write_addr});
                default: check32("P5 TAGE table3 initialization address permutation",
                                 {25'b0, physical_idx}, {25'b0,
                                 u_index_fold.gen_tage.gen_tage_table[3].tage_ram_write_addr});
            endcase
        end
    endtask

    task automatic check_p5_tage_ram_address_permutation;
        logic [6:0] logical_idx;
        logic [6:0] physical_idx;
        integer bit0_state;
        integer bit1_state;
        integer bit6_state;
        integer table_index;
        begin
            for (table_index = 0; table_index < 4;
                 table_index = table_index + 1) begin
                for (bit0_state = 0; bit0_state < 4;
                     bit0_state = bit0_state + 1) begin
                    for (bit1_state = 0; bit1_state < 4;
                         bit1_state = bit1_state + 1) begin
                        for (bit6_state = 0; bit6_state < 4;
                             bit6_state = bit6_state + 1) begin
                            logical_idx = 7'b0010100;
                            logical_idx[0] = p5_four_state(bit0_state);
                            logical_idx[1] = p5_four_state(bit1_state);
                            logical_idx[6] = p5_four_state(bit6_state);
                            physical_idx = p5_tage_physical_index(table_index,
                                                                   logical_idx);
                            check_p5_tage_ram_ports(table_index, logical_idx,
                                                    physical_idx);
                            check_p5_tage_update_read_address(table_index,
                                                              logical_idx,
                                                              physical_idx);
                        end
                    end
                end
            end

            force u_index_fold.gen_tage.tage_init_done = 1'b0;
            force u_index_fold.gen_tage.tage_init_idx = p5_tage_force_idx;
            for (table_index = 0; table_index < 4;
                 table_index = table_index + 1) begin
                for (bit0_state = 0; bit0_state < 4;
                     bit0_state = bit0_state + 1) begin
                    for (bit1_state = 0; bit1_state < 4;
                         bit1_state = bit1_state + 1) begin
                        for (bit6_state = 0; bit6_state < 4;
                             bit6_state = bit6_state + 1) begin
                            logical_idx = 7'b0010100;
                            logical_idx[0] = p5_four_state(bit0_state);
                            logical_idx[1] = p5_four_state(bit1_state);
                            logical_idx[6] = p5_four_state(bit6_state);
                            physical_idx = p5_tage_physical_index(table_index,
                                                                   logical_idx);
                            p5_tage_force_idx = logical_idx;
                            check_p5_tage_initialization_address(table_index,
                                                                physical_idx);
                        end
                    end
                end
            end
            release u_index_fold.gen_tage.tage_init_idx;
            release u_index_fold.gen_tage.tage_init_done;
        end
    endtask

    task automatic apply_cond_recovery(
        input logic [`INST_ADDR_WIDTH-1:0] pc,
        input logic [1:0] ghr
    );
        begin
            @(negedge clk);
            pc_i = pc;
            pc_valid_i = 1'b1;
            lookup_advance_i = 1'b1;
            suspend_after_jump_token_i = 1'b0;
            cond_recovery_pc_i = pc;
            cond_recovery_ghr_i = ghr;
            cond_recovery_select_i = 1'b1;
            update_valid_i = 1'b0;
            @(posedge clk);
            #1;
        end
    endtask

    // 元数据槽本来是异步读 memory：未知读指针必须得到 X，未知写指针必须
    // 保持两个槽不变。该检查固定两个不同的控制字段，防止实现被普通三元
    // 选择或 if(ptr) 偷换为与 memory 不同的四态语义。
    task automatic check_fetch_meta_unknown_ptr_semantics;
        begin
            @(negedge clk);
            pc_valid_i = 1'b0;
            lookup_advance_i = 1'b0;
            suspend_after_jump_token_i = 1'b0;
            cond_recovery_select_i = 1'b0;
            update_valid_i = 1'b0;
            fetch_meta_addr_push_i = 1'b1;
            fetch_meta_addr_push_ptr_i = 1'b0;
            fetch_meta_addr_rd_ptr_i = 1'b0;
            fetch_meta_inst_push_i = 1'b0;
            fetch_meta_inst_wr_ptr_i = 1'b0;
            fetch_meta_inst_rd_ptr_i = 1'b0;
            fetch_meta_inst_empty_i = 1'b1;
            force u_no_tage.fetch_meta_live_taken = 1'b0;
            force u_no_tage.fetch_meta_live_branch = 1'b0;
            force u_no_tage.fetch_meta_live_jalr = 1'b0;
            @(posedge clk);
            #1;

            @(negedge clk);
            fetch_meta_addr_push_ptr_i = 1'b1;
            force u_no_tage.fetch_meta_live_taken = 1'b1;
            force u_no_tage.fetch_meta_live_branch = 1'b1;
            force u_no_tage.fetch_meta_live_jalr = 1'b1;
            @(posedge clk);
            #1;
            check_bit("metadata X ptr slot0 taken initialized", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][36]);
            check_bit("metadata X ptr slot0 branch initialized", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][35]);
            check_bit("metadata X ptr slot0 jalr initialized", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][34]);
            check_bit("metadata X ptr slot1 taken initialized", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][36]);
            check_bit("metadata X ptr slot1 branch initialized", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][35]);
            check_bit("metadata X ptr slot1 jalr initialized", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][34]);

            // X/Z 写地址不能修改任何地址元数据槽。
            @(negedge clk);
            fetch_meta_addr_push_ptr_i = 1'bx;
            force u_no_tage.fetch_meta_live_taken = 1'b0;
            force u_no_tage.fetch_meta_live_branch = 1'b1;
            force u_no_tage.fetch_meta_live_jalr = 1'b0;
            @(posedge clk);
            #1;
            check_bit("metadata X write preserves slot0 taken", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][36]);
            check_bit("metadata X write preserves slot1 taken", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][36]);
            check_bit("metadata X write preserves slot0 branch", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][35]);
            check_bit("metadata X write preserves slot1 branch", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][35]);
            check_bit("metadata X write preserves slot0 jalr", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][34]);
            check_bit("metadata X write preserves slot1 jalr", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][34]);

            @(negedge clk);
            fetch_meta_addr_push_ptr_i = 1'bz;
            @(posedge clk);
            #1;
            check_bit("metadata Z write preserves slot0 taken", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][36]);
            check_bit("metadata Z write preserves slot1 taken", 1'b1,
                      u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[1][36]);

            // memory[1'bx/z] 的读值为 X，即使两个槽存在相同字段也不能合并。
            @(negedge clk);
            fetch_meta_addr_push_i = 1'b0;
            fetch_meta_addr_rd_ptr_i = 1'bx;
            fetch_meta_inst_empty_i = 1'b1;
            #1;
            check_bit("metadata X read makes taken unknown", 1'b1,
                      no_tage_fetch_pred_taken_o === 1'bx);
            check_bit("metadata X read makes branch unknown", 1'b1,
                      no_tage_fetch_is_pred_branch_o === 1'bx);
            check_bit("metadata X read makes jalr unknown", 1'b1,
                      no_tage_fetch_is_pred_jalr_o === 1'bx);
            fetch_meta_addr_rd_ptr_i = 1'bz;
            #1;
            check_bit("metadata Z read makes taken unknown", 1'b1,
                      no_tage_fetch_pred_taken_o === 1'bx);
            check_bit("metadata Z read makes branch unknown", 1'b1,
                      no_tage_fetch_is_pred_branch_o === 1'bx);
            check_bit("metadata Z read makes jalr unknown", 1'b1,
                      no_tage_fetch_is_pred_jalr_o === 1'bx);

            // 先向 inst slot1 复制已知 slot0；随后 X/Z 写地址必须保持该值。
            @(negedge clk);
            fetch_meta_addr_rd_ptr_i = 1'b0;
            fetch_meta_inst_push_i = 1'b1;
            fetch_meta_inst_wr_ptr_i = 1'b1;
            @(posedge clk);
            #1;
            check_bit("inst metadata slot1 initialized", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_inst_meta[1][36]);

            @(negedge clk);
            fetch_meta_addr_rd_ptr_i = 1'b1;
            fetch_meta_inst_wr_ptr_i = 1'bx;
            @(posedge clk);
            #1;
            check_bit("inst metadata X write preserves slot1", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_inst_meta[1][36]);
            @(negedge clk);
            fetch_meta_inst_wr_ptr_i = 1'bz;
            @(posedge clk);
            #1;
            check_bit("inst metadata Z write preserves slot1", 1'b0,
                      u_no_tage.gen_fetch_meta_fifo.fetch_inst_meta[1][36]);

            // 已知 inst 目的槽从未知 address 读指针复制时，控制字段也必须为 X。
            @(negedge clk);
            fetch_meta_addr_rd_ptr_i = 1'bx;
            fetch_meta_inst_wr_ptr_i = 1'b0;
            @(posedge clk);
            #1;
            fetch_meta_inst_push_i = 1'b0;
            fetch_meta_inst_empty_i = 1'b0;
            fetch_meta_inst_rd_ptr_i = 1'b0;
            #1;
            check_bit("metadata X source copy makes taken unknown", 1'b1,
                      no_tage_fetch_pred_taken_o === 1'bx);
            check_bit("metadata X source copy makes branch unknown", 1'b1,
                      no_tage_fetch_is_pred_branch_o === 1'bx);
            check_bit("metadata X source copy makes jalr unknown", 1'b1,
                      no_tage_fetch_is_pred_jalr_o === 1'bx);

            @(negedge clk);
            release u_no_tage.fetch_meta_live_taken;
            release u_no_tage.fetch_meta_live_branch;
            release u_no_tage.fetch_meta_live_jalr;
            fetch_meta_addr_push_i = 1'b0;
            fetch_meta_addr_push_ptr_i = 1'b0;
            fetch_meta_addr_rd_ptr_i = 1'b0;
            fetch_meta_inst_push_i = 1'b0;
            fetch_meta_inst_wr_ptr_i = 1'b0;
            fetch_meta_inst_rd_ptr_i = 1'b0;
            fetch_meta_inst_empty_i = 1'b1;
        end
    endtask

    integer cycle;
    initial begin
        rst_n = 1'b0;
        pc_i = '0;
        pc_valid_i = 1'b0;
        lookup_advance_i = 1'b0;
        suspend_after_jump_token_i = 1'b0;
        cond_recovery_pc_i = '0;
        cond_recovery_ghr_i = '0;
        cond_recovery_select_i = 1'b0;
        fetch_meta_addr_push_i = 1'b0;
        fetch_meta_addr_push_ptr_i = 1'b0;
        fetch_meta_addr_rd_ptr_i = 1'b0;
        fetch_meta_inst_push_i = 1'b0;
        fetch_meta_inst_wr_ptr_i = 1'b0;
        fetch_meta_inst_rd_ptr_i = 1'b0;
        fetch_meta_inst_empty_i = 1'b1;
        update_valid_i = 1'b0;
        update_pc_i = '0;
        update_target_i = '0;
        update_next_i = '0;
        update_kind_i = '0;
        real_taken_i = 1'b0;
        update_backward_i = 1'b0;
        update_ghr_i = '0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        // Let the 128-entry index-fold instance complete its deterministic
        // BTB initialization sweep before training directed entries.
        repeat (132) @(posedge clk);
        check_bit("P5 TAGE initialization completes", 1'b1,
                  u_index_fold.gen_tage.tage_init_done);
        check_p5_tage_ram_address_permutation();

        train_tage_same_index_back_to_back();

        // 不同高位地址命中同一 BTB 项时，标签不匹配的 RET 不能产生返回预测。
        train_and_lookup(`BPKIND_RET, 32'h0000_0100, 32'h0000_0200,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_CALL, 32'h0000_0104, 32'h0000_0200,
                         1'b1, 1'b0);
        apply_cond_recovery(32'h8000_0100, 2'b00);
        check_bit("non-c stale ret tag miss not taken", 1'b0,
                  no_tage_pred_taken_o);
        check_bit("non-c stale ret tag miss not jalr", 1'b0,
                  no_tage_is_pred_jalr_o);
        check_bit("non-c stale ret branch output not taken", 1'b0,
                  no_tage_branch_taken_o);

        // After replacing the entry with the queried tag and restoring the
        // RAS state, a RET must remain a tag-qualified jalr prediction and
        // use the call return address rather than its stored BTB target.
        train_and_lookup(`BPKIND_RET, 32'h8000_0100, 32'h0000_0300,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_CALL, 32'h0000_0104, 32'h0000_0200,
                         1'b1, 1'b0);
        apply_cond_recovery(32'h8000_0100, 2'b00);
        check_bit("non-c ret tag hit taken", 1'b1,
                  no_tage_pred_taken_o);
        check_bit("non-c ret tag hit jalr", 1'b1,
                  no_tage_is_pred_jalr_o);
        check32("non-c ret tag hit ras target", 32'h0000_0108,
                no_tage_pred_target_o);

        // 在恢复后的顺序地址放置一个 JAL。IFU 的架构 PC 追上 qPC 后，
        // 该项用于证明普通预测已重新打开。
        train_and_lookup(`BPKIND_JAL, 32'h8000_0204, 32'h8000_0280,
                         1'b1, 1'b0);

        // 将一个后向条件分支训练为预测跳转。跳转请求到达时，该分支会使普通
        // 查询历史暂时前进，随后必须由请求拍保存的 GHR 快照覆盖。
        train_and_lookup(`BPKIND_BRANCH, 32'h8000_0180, 32'h8000_0140,
                         1'b1, 1'b1);
        apply_cond_recovery(32'h8000_0180, 2'b10);
        check_bit("redirect-window branch predicts taken", 1'b1,
                  no_tage_pred_taken_o);
        check_bit("redirect-window initial GHR high bit", 1'b1,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[1]);
        check_bit("redirect-window initial GHR low bit", 1'b0,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[0]);

        // T0：IFU 尚未输出已寄存的恢复标记。普通查询可以继续前进，但 BPU
        // 同时保存更新前的 qGHR，供下一周期回滚地址的中性取指使用。
        check32("jump request initial query PC", 32'h8000_0180,
                u_no_tage.gen_no_c_predictor_state.query_pc_q);
        @(negedge clk);
        pc_i = 32'h8000_0180;
        pc_valid_i = 1'b1;
        lookup_advance_i = 1'b1;
        suspend_after_jump_token_i = 1'b0;
        cond_recovery_select_i = 1'b0;
        fetch_meta_addr_push_i = 1'b0;
        update_valid_i = 1'b0;
        @(posedge clk);
        #1;
        check32("pre-token normal query advances to predicted target", 32'h8000_0140,
                u_no_tage.gen_no_c_predictor_state.query_pc_q);
        check_bit("pre-token preserves previous GHR high bit", 1'b1,
                  u_no_tage.gen_no_c_predictor_state.previous_query_ghr_q[1]);
        check_bit("pre-token advances current GHR low bit", 1'b1,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[0]);
        check_bit("pre-token advances current GHR high bit", 1'b0,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[1]);

        // T1：IFU 已在上一拍把 PC 改为预测错误时回滚的地址，并输出一拍恢复标记。
        // BPU 将 qPC 预置为该地址的 PC+4，关闭预测并向 AXI 元数据写入中性类别。
        @(negedge clk);
        pc_i = 32'h8000_0200;
        pc_valid_i = 1'b1;
        lookup_advance_i = 1'b0;
        suspend_after_jump_token_i = 1'b1;
        fetch_meta_addr_push_i = 1'b1;
        fetch_meta_addr_push_ptr_i = 1'b0;
        @(posedge clk);
        #1;
        check32("suspend cycle writes rollback sequential query", 32'h8000_0204,
                u_no_tage.gen_no_c_predictor_state.query_pc_q);
        check_bit("suspend cycle holds while AXI address is not accepted", 1'b1,
                  u_no_tage.gen_no_c_predictor_state.suspend_after_jump_hold_q);
        check_bit("suspend cycle restores saved GHR high bit", 1'b1,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[1]);
        check_bit("suspend cycle restores saved GHR low bit", 1'b0,
                  u_no_tage.gen_no_c_predictor_state.query_ghr_q[0]);
        check_bit("suspend cycle closes branch prediction", 1'b0,
                  no_tage_pred_taken_o);
        check_bit("suspend cycle closes branch category", 1'b0,
                  no_tage_is_pred_branch_o);
        check_bit("suspend cycle closes jalr category", 1'b0,
                  no_tage_is_pred_jalr_o);
        check32("suspend cycle clears prediction target", 32'h0000_0000,
                no_tage_pred_target_o);
        check_bit("suspend metadata keeps saved GHR low bit", 1'b0,
                  u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][0]);
        check_bit("suspend metadata keeps saved GHR high bit", 1'b1,
                  u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][1]);
        check_bit("suspend metadata clears taken", 1'b0,
                  u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][36]);
        check_bit("suspend metadata clears branch", 1'b0,
                  u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][35]);
        check_bit("suspend metadata clears jalr", 1'b0,
                  u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][34]);
        check32("suspend metadata clears target", 32'h0000_0000,
                u_no_tage.gen_fetch_meta_fifo.fetch_addr_meta[0][33:2]);

        // AXI 读地址握手接受“预测错误时回滚的地址”后，IFU PC 在同一时钟沿
        // 更新为 R+4。该握手只释放 BPU 已寄存的背压保持状态；qPC 的数据始终
        // 来自已寄存 IFU PC 的 PC+4，不由 AXI 信号直接选择。
        @(negedge clk);
        pc_i = 32'h8000_0200;
        lookup_advance_i = 1'b1;
        suspend_after_jump_token_i = 1'b0;
        fetch_meta_addr_push_i = 1'b0;
        @(posedge clk);
        // 非阻塞赋值模拟 IFU 的 PC 寄存器随该次 AXI 读地址握手同步更新，
        // 保证 BPU 时钟沿仍看到握手前的回滚地址。
        pc_i <= 32'h8000_0204;
        lookup_advance_i <= 1'b0;
        #1;
        check32("sequential PC matches query register", 32'h8000_0204,
                u_no_tage.gen_no_c_predictor_state.query_pc_q);
        check_bit("sequential PC clears backpressure hold", 1'b0,
                  u_no_tage.gen_no_c_predictor_state.suspend_after_jump_hold_q);
        check_bit("sequential PC catches query PC", 1'b0,
                  u_no_tage.prediction_suspended);
        check_bit("prediction resumes after sequential PC catches qPC", 1'b1,
                  no_tage_pred_taken_o);
        check32("resumed prediction uses sequential address entry", 32'h8000_0280,
                no_tage_pred_target_o);

        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0600, 32'h0000_0580,
                         1'b1, 1'b1);
        train_and_lookup(`BPKIND_JAL, 32'h0000_0620, 32'h0000_0700,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_CALL, 32'h0000_0640, 32'h0000_0800,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_RET, 32'h0000_0660, 32'h0000_0000,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_INDIRECT, 32'h0000_0680, 32'h0000_0900,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_ICALL, 32'h0000_06a0, 32'h0000_0a00,
                         1'b1, 1'b0);
        // Kind 6 is architecturally reserved but intentionally stored to
        // execute the defensive prediction-case default.
        train_and_lookup(`BP_KIND_WIDTH'd6, 32'h0000_06c0, 32'h0000_0b00,
                         1'b1, 1'b0);

        // Repeat one backward branch to exercise loop allocation, iteration,
        // trip capture, confidence growth, and its end-of-loop reset.
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b1, 1'b1);
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b1, 1'b1);
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b0, 1'b1);
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b1, 1'b1);
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b1, 1'b1);
        train_and_lookup(`BPKIND_BRANCH, 32'h0000_0700, 32'h0000_06c0,
                         1'b0, 1'b1);

        check_fetch_meta_unknown_ptr_semantics();

        // The two-entry initialization sweeps finish quickly; run enough
        // varied traffic afterwards to cover BTB, BHT, loop, RAS, metadata,
        // and TAGE training behavior.
        for (cycle = 0; cycle < 1200; cycle = cycle + 1) begin
            drive_random();
            @(posedge clk);
        end
        #1;
        check_bit("no_tage prediction known", 1'b0,
                  (^no_tage_pred_taken_o === 1'bx));
        check_bit("tage prediction known", 1'b0,
                  (^tage_pred_taken_o === 1'bx));
        check_bit("no_tage target known", 1'b0,
                  (^no_tage_branch_addr_o === 1'bx));
        check_bit("tage target known", 1'b0,
                  (^tage_branch_addr_o === 1'bx));
        finish_case("enhanced_bpu");
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=enhanced_bpu");
    end
endmodule
