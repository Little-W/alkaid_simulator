`timescale 1ns/1ps

`include "defines.svh"

// Parameter-sweep stimulus for the optional enhanced predictor.  Two small
// instances retain both compressed/non-compressed and TAGE/non-TAGE generated
// implementations in the coverage database while keeping initialization fast.
module enhanced_bpu_cov_tb;
    logic clk = 1'b0;
    logic rst_n;
    logic [`INST_ADDR_WIDTH-1:0] pc_i;
    logic [`INST_ADDR_WIDTH-1:0] pc_next_i;
    logic pc_valid_i;
    logic lookup_advance_i;
    logic lookup_recovery_valid_i;
    logic lookahead_alt_valid_i;
    logic [`INST_ADDR_WIDTH-1:0] lookahead_alt_pc_i;
    logic [1:0] lookahead_alt_ghr_i;
    logic lookahead_alt_select_i;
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

    wire no_tage_branch_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_branch_addr_o;
    wire no_tage_lookahead_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_lookahead_target_o;
    wire [`INST_ADDR_WIDTH-1:0] no_tage_lookahead_sequential_o;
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
    wire tage_lookahead_taken_o;
    wire [`INST_ADDR_WIDTH-1:0] tage_lookahead_target_o;
    wire [`INST_ADDR_WIDTH-1:0] tage_lookahead_sequential_o;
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
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i), .pc_next_i(pc_next_i),
        .pc_valid_i(pc_valid_i), .pc_select_enable_i(pc_valid_i), .lookup_advance_i(lookup_advance_i),
        .lookup_recovery_valid_i(lookup_recovery_valid_i),
        .lookup_recovery_sequential_i(pc_next_i),
        .lookahead_alt_valid_i(lookahead_alt_valid_i),
        .lookahead_alt_pc_i(lookahead_alt_pc_i),
        .lookahead_alt_ghr_i(lookahead_alt_ghr_i),
        .lookahead_alt_select_i(lookahead_alt_select_i),
        .branch_taken_o(no_tage_branch_taken_o),
        .branch_addr_o(no_tage_branch_addr_o),
        .lookahead_taken_o(no_tage_lookahead_taken_o),
        .lookahead_target_o(no_tage_lookahead_target_o),
        .lookahead_sequential_o(no_tage_lookahead_sequential_o),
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
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i), .pc_next_i(pc_next_i),
        .pc_valid_i(pc_valid_i), .pc_select_enable_i(pc_valid_i), .lookup_advance_i(lookup_advance_i),
        .lookup_recovery_valid_i(lookup_recovery_valid_i),
        .lookup_recovery_sequential_i(pc_next_i),
        .lookahead_alt_valid_i(lookahead_alt_valid_i),
        .lookahead_alt_pc_i(lookahead_alt_pc_i),
        .lookahead_alt_ghr_i(lookahead_alt_ghr_i),
        .lookahead_alt_select_i(lookahead_alt_select_i),
        .branch_taken_o(tage_branch_taken_o), .branch_addr_o(tage_branch_addr_o),
        .lookahead_taken_o(tage_lookahead_taken_o),
        .lookahead_target_o(tage_lookahead_target_o),
        .lookahead_sequential_o(tage_lookahead_sequential_o),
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

    // This specialization reaches the non-compressed 128-entry index-fold
    // implementation.  It deliberately shares the directed traffic above.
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
        .ENABLE_BPU_TAGE(1'b0),
        .BPU_TAGE_TABLES(2),
        .BPU_TAGE_ENTRIES(2),
        .BPU_TAGE_TAG_WIDTH(2),
        .BPU_TAGE_HIST0(1),
        .BPU_TAGE_HIST1(2),
        .BPU_TAGE_HIST2(3),
        .BPU_TAGE_HIST3(4)
    ) u_index_fold (
        .clk(clk), .rst_n(rst_n), .pc_i(pc_i), .pc_next_i(pc_next_i),
        .pc_valid_i(pc_valid_i), .pc_select_enable_i(pc_valid_i), .lookup_advance_i(lookup_advance_i),
        .lookup_recovery_valid_i(lookup_recovery_valid_i),
        .lookup_recovery_sequential_i(pc_next_i),
        .lookahead_alt_valid_i(lookahead_alt_valid_i),
        .lookahead_alt_pc_i(lookahead_alt_pc_i),
        .lookahead_alt_ghr_i(lookahead_alt_ghr_i),
        .lookahead_alt_select_i(lookahead_alt_select_i),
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
            pc_next_i = pc_i + (($urandom_range(0, 1) == 0) ? 32'd2 : 32'd4);
            pc_valid_i = $urandom_range(0, 1);
            lookup_advance_i = $urandom_range(0, 1);
            lookup_recovery_valid_i = $urandom_range(0, 1);
            lookahead_alt_valid_i = $urandom_range(0, 1);
            lookahead_alt_pc_i = {$urandom, 1'b0};
            lookahead_alt_ghr_i = $urandom;
            lookahead_alt_select_i = $urandom_range(0, 1);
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
            pc_next_i = pc + 32'd4;
            pc_valid_i = 1'b1;
            lookup_advance_i = 1'b1;
            lookup_recovery_valid_i = 1'b0;
            lookahead_alt_valid_i = 1'b1;
            lookahead_alt_pc_i = pc;
            lookahead_alt_ghr_i = update_ghr_i;
            lookahead_alt_select_i = 1'b1;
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
            lookahead_alt_select_i = 1'b0;
        end
    endtask

    task automatic select_alternate_lookup(
        input logic [`INST_ADDR_WIDTH-1:0] pc
    );
        begin
            @(negedge clk);
            pc_i = pc;
            pc_next_i = pc + 32'd4;
            pc_valid_i = 1'b1;
            lookup_advance_i = 1'b1;
            lookup_recovery_valid_i = 1'b0;
            lookahead_alt_valid_i = 1'b1;
            lookahead_alt_pc_i = pc;
            lookahead_alt_ghr_i = 2'b00;
            lookahead_alt_select_i = 1'b1;
            update_valid_i = 1'b0;
            @(posedge clk);
            #1;
        end
    endtask

    integer cycle;
    initial begin
        rst_n = 1'b0;
        pc_i = '0;
        pc_next_i = '0;
        pc_valid_i = 1'b0;
        lookup_advance_i = 1'b0;
        lookup_recovery_valid_i = 1'b0;
        lookahead_alt_valid_i = 1'b0;
        lookahead_alt_pc_i = '0;
        lookahead_alt_ghr_i = '0;
        lookahead_alt_select_i = 1'b0;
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

        // A stale RET tag must not select a return prediction even though the
        // alternate successor data captures the RAS address by BTB kind.  The
        // high address bit exercises the narrow final tag-compare group in
        // the non-compressed, two-entry instance.
        train_and_lookup(`BPKIND_RET, 32'h0000_0100, 32'h0000_0200,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_CALL, 32'h0000_0104, 32'h0000_0200,
                         1'b1, 1'b0);
        select_alternate_lookup(32'h8000_0100);
        check_bit("non-c stale ret tag miss not taken", 1'b0,
                  no_tage_lookahead_taken_o);
        check_bit("non-c stale ret tag miss not jalr", 1'b0,
                  no_tage_is_pred_jalr_o);
        check32("non-c stale ret candidate uses ras",
                32'h0000_0108,
                u_no_tage.gen_sequential_lookahead.alt_successor_lookup_pc_r);

        // After replacing the entry with the queried tag and restoring the
        // RAS state, a RET must remain a tag-qualified jalr prediction and
        // use the call return address rather than its stored BTB target.
        train_and_lookup(`BPKIND_RET, 32'h8000_0100, 32'h0000_0300,
                         1'b1, 1'b0);
        train_and_lookup(`BPKIND_CALL, 32'h0000_0104, 32'h0000_0200,
                         1'b1, 1'b0);
        select_alternate_lookup(32'h8000_0100);
        check_bit("non-c ret tag hit taken", 1'b1,
                  no_tage_lookahead_taken_o);
        check_bit("non-c ret tag hit jalr", 1'b1,
                  no_tage_is_pred_jalr_o);
        check32("non-c ret tag hit ras target", 32'h0000_0108,
                no_tage_lookahead_target_o);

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
        check_bit("no_tage sequence known", 1'b0,
                  (^no_tage_lookahead_sequential_o === 1'bx));
        check_bit("tage sequence known", 1'b0,
                  (^tage_lookahead_sequential_o === 1'bx));
        finish_case("enhanced_bpu");
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=enhanced_bpu");
    end
endmodule
