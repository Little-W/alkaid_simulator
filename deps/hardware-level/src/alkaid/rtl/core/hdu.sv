/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 冒险检测单元 - 乱序发射记分牌
module hdu #(
    parameter int PIPELINE_STAGES = 5
) (
    input wire clk,
    input wire rst_n,

    // 查询指令信息
    input wire                          rd_we_valid,  // 实际发射/分配有效
    // The next decoded addresses are sampled only when the ID payload advances.
    // Current-cycle hazards consume the registered dependency identities below.
    input wire                          id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    // If ID is held while the older wait instruction allocates, these aligned
    // equality bits transfer ownership to that newly allocated commit ID.
    input wire                          held_rs1_alloc_match_i,
    input wire                          held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire                          rd_we,
    input wire                          rs1_re,
    input wire                          rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire                          inst_valid_i,
    input wire                          is_mem_inst_i,
    input wire                          is_mem_store_i,
    input wire                          bjp_cond_compare_i,
    input wire                          full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire                          lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   lsu_load_bypass_id_i,
    input wire                          mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   mul_bypass_id_i,

    // 实际发射/分配指令信息
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire                          alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,

    // 长指令完成信号
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 控制信号
    input wire flush_pop_i,

    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,

    // 乱序发射队列使用的显式相关信息
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,

    // P3 transport-tag architectural liveness for WBU.  Registered profiles
    // retain their current behavior.
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    // P3 writeback asks for the destination stored against the selected
    // transport tag.  This is deliberately a P3-only metadata interface:
    // registered profiles retain their producer-carried write addresses.
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);

    localparam int FIFO_DEPTH = 4;
    localparam int REG_COUNT = (1 << `REG_ADDR_WIDTH);

    reg [FIFO_DEPTH-1:0] fifo_valid;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr [0:FIFO_DEPTH-1];
    // Only three class predicates survive after allocation.  Store those
    // predicates directly instead of retaining the three-bit EXU encoding
    // and decoding it independently on the RAW, WAW and ordered-busy cones.
    reg [FIFO_DEPTH-1:0] fifo_is_alu;
    reg [FIFO_DEPTH-1:0] fifo_waw_block;
    reg [FIFO_DEPTH-1:0] fifo_ordered;

    // The old scoreboard found the newest producer with a four-entry CAM and
    // updated one "latest" bit in every slot on each allocation.  Besides the
    // duplicated compare logic, that made the current hazard decision drive
    // the CE pins of state spread throughout the HDU.  Keep the same mapping
    // directly: one tiny asynchronous LUTRAM copy per query port.  A map entry
    // never needs to be cleared.  fifo_valid plus the address check below make
    // a stale owner harmless after completion or rollback.
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs1 [0:REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs2 [0:REG_COUNT-1];

    // The accepted allocation decision is late because it includes the
    // current instruction's RAW/WAW checks.  Terminate that decision at one
    // narrow local token instead of driving the write-enable pins of all
    // three owner LUTRAM copies.  During the one cycle before the deferred RAM
    // write, the token is the youngest-owner forwarding entry for every read
    // port.  This preserves the original edge semantics and also permits a
    // new allocation on every cycle.
    reg                        owner_alloc_valid_q;
    reg [ `REG_ADDR_WIDTH-1:0] owner_alloc_addr_q;
    reg [`COMMIT_ID_WIDTH-1:0] owner_alloc_id_q;

    // Dependency identity sidecar aligned with the visible ID payload.  Keep
    // the encoded producer identity separate from its liveness.  Retirement
    // only clears the one-bit live state, while the identity changes solely
    // when ID advances or a held operand matches the accepted allocation.
    // This keeps commit/rollback repair off the four identity D-inputs.
    reg [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_q;
    reg [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_q;
    reg                        rs1_dep_live_q;
    reg                        rs2_dep_live_q;

    reg       prev_fifo_push_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id;

    reg                          alu_alloc_bank;
    reg [FIFO_DEPTH-1:0]         alu_bank_owner_oh [0:1];
    reg [FIFO_DEPTH-1:0]         lsu_bank_owner_oh;
    reg [FIFO_DEPTH-1:0]         mul_bank_owner_oh;

    reg [FIFO_DEPTH-1:0] fifo_valid_n;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr_n [0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] fifo_is_alu_n;
    reg [FIFO_DEPTH-1:0] fifo_waw_block_n;
    reg [FIFO_DEPTH-1:0] fifo_ordered_n;
    reg prev_fifo_push_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id_n;
    reg alu_alloc_bank_n;
    reg [FIFO_DEPTH-1:0] alu_bank_owner_oh_n [0:1];
    reg [FIFO_DEPTH-1:0] lsu_bank_owner_oh_n;
    reg [FIFO_DEPTH-1:0] mul_bank_owner_oh_n;

    integer owner_init_i;

    function automatic [FIFO_DEPTH-1:0] id_to_onehot(
        input [`COMMIT_ID_WIDTH-1:0] id
    );
        begin
            id_to_onehot = {{(FIFO_DEPTH-1){1'b0}}, 1'b1} << id;
        end
    endfunction

    function automatic [`COMMIT_ID_WIDTH-1:0] onehot_to_id(
        input [FIFO_DEPTH-1:0] value
    );
        begin
            // rs*_dep_oh_q is reset to zero and every update is either a
            // one-hot allocation or a bit clear.  Encode that invariant with
            // two ORs instead of preserving priority behavior for unreachable
            // multi-hot values.  The zero value is always qualified away by
            // rs*_raw_base and public dependency IDs explicitly return zero.
            onehot_to_id = {value[2] | value[3],
                            value[1] | value[3]};
        end
    endfunction
    initial begin
        for (owner_init_i = 0; owner_init_i < REG_COUNT;
             owner_init_i = owner_init_i + 1) begin
            latest_owner_rs1[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
            latest_owner_rs2[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
        end
    end

    wire rollback_last_push = flush_pop_i && prev_fifo_push_valid;

    wire [FIFO_DEPTH-1:0] slot_free;
    genvar slot_i;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : free_slot_gen
            assign slot_free[slot_i] = !fifo_valid[slot_i];
        end
    endgenerate

    wire fifo_full_now = ~(|slot_free);
    // fifo_valid is installed on the same edge on which the former
    // fifo_full_r captured &fifo_valid_n, so that register was an exact copy
    // of this four-bit reduction after every edge.  Use the local occupancy
    // state directly and keep the late current-instruction hazard decision
    // away from another sequential endpoint.
    assign fifo_full_o = fifo_full_now;
    assign commit_id_o =
        slot_free[0] ? `COMMIT_ID_WIDTH'd0 :
        slot_free[1] ? `COMMIT_ID_WIDTH'd1 :
        slot_free[2] ? `COMMIT_ID_WIDTH'd2 :
        slot_free[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0;

    wire is_alu_inst = (ex_info_bus == `EX_INFO_ALU);
    wire is_mul_inst = (ex_info_bus == `EX_INFO_MUL);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);

    // owner_alloc_q is the one-cycle forwarding entry for an accepted owner
    // that has not reached the three persistent LUTRAM copies yet.  Reuse it
    // on the look-ahead sidecar load; no current-address owner-match shadow is
    // added.  The allocation accepted on this edge is overlaid separately so
    // it is already visible to the next ID payload.
    // A redirect removes the youngest allocation on this edge.  Do not let
    // the one-cycle owner-forward token resurrect that killed producer in a
    // following dependency query.
    wire owner_alloc_rollback_match =
        rollback_last_push && (prev_fifo_push_id == owner_alloc_id_q);
    wire owner_alloc_live_q =
        owner_alloc_valid_q && !owner_alloc_rollback_match;
    wire next_rs1_owner_forward = owner_alloc_live_q &&
        (owner_alloc_addr_q == next_rs1_addr_i);
    wire next_rs2_owner_forward = owner_alloc_live_q &&
        (owner_alloc_addr_q == next_rs2_addr_i);
    wire [`COMMIT_ID_WIDTH-1:0] next_rs1_base_id =
        next_rs1_owner_forward ? owner_alloc_id_q :
        latest_owner_rs1[next_rs1_addr_i];
    wire [`COMMIT_ID_WIDTH-1:0] next_rs2_base_id =
        next_rs2_owner_forward ? owner_alloc_id_q :
        latest_owner_rs2[next_rs2_addr_i];

    wire next_rs1_base_live = fifo_valid[next_rs1_base_id] &&
        !(commit_valid_i && (commit_id_i == next_rs1_base_id)) &&
        !(rollback_last_push && (prev_fifo_push_id == next_rs1_base_id)) &&
        (fifo_rd_addr[next_rs1_base_id] == next_rs1_addr_i);
    wire next_rs2_base_live = fifo_valid[next_rs2_base_id] &&
        !(commit_valid_i && (commit_id_i == next_rs2_base_id)) &&
        !(rollback_last_push && (prev_fifo_push_id == next_rs2_base_id)) &&
        (fifo_rd_addr[next_rs2_base_id] == next_rs2_addr_i);

    wire sidecar_alloc_valid = rd_we_valid && alloc_rd_we_i;
    wire [FIFO_DEPTH-1:0] alloc_slot_oh = id_to_onehot(commit_id_o);
    wire next_rs1_alloc_match = sidecar_alloc_valid &&
        (alloc_rd_addr_i == next_rs1_addr_i);
    wire next_rs2_alloc_match = sidecar_alloc_valid &&
        (alloc_rd_addr_i == next_rs2_addr_i);
    wire [`COMMIT_ID_WIDTH-1:0] next_rs1_dep_id =
        next_rs1_alloc_match ? commit_id_o : next_rs1_base_id;
    wire [`COMMIT_ID_WIDTH-1:0] next_rs2_dep_id =
        next_rs2_alloc_match ? commit_id_o : next_rs2_base_id;
    wire next_rs1_dep_live = next_rs1_alloc_match || next_rs1_base_live;
    wire next_rs2_dep_live = next_rs2_alloc_match || next_rs2_base_live;

    wire [FIFO_DEPTH-1:0] commit_oh = commit_valid_i ?
        id_to_onehot(commit_id_i) : {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] rollback_oh = rollback_last_push ?
        id_to_onehot(prev_fifo_push_id) : {FIFO_DEPTH{1'b0}};
    // A delayed LSU result is captured in an EXU-local bypass bank and then
    // committed through WBU in the same cycle.  Keep its dependency visible
    // for that edge so dispatch can capture the real completion value instead
    // of the stale register-file read.
    wire lsu_bypass_commit_same =
        lsu_load_bypass_i && commit_valid_i &&
        (lsu_load_bypass_id_i == commit_id_i);
    wire [FIFO_DEPTH-1:0] held_commit_kill_oh =
        lsu_bypass_commit_same ? {FIFO_DEPTH{1'b0}} : commit_oh;
    // With the decoded ID payload register removed, next_rs*_addr_i is the
    // live instruction's address rather than a one-cycle look-ahead. Query
    // the owner map directly in that profile; owner_alloc_q supplies the
    // producer accepted on the preceding edge while deliberately avoiding
    // the current instruction's allocation (which would be a self-hazard).
    wire [FIFO_DEPTH-1:0] direct_rs1_dep_oh =
        next_rs1_base_live ? id_to_onehot(next_rs1_base_id) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] direct_rs2_dep_oh =
        next_rs2_base_live ? id_to_onehot(next_rs2_base_id) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] registered_rs1_dep_oh =
        rs1_dep_live_q ? id_to_onehot(rs1_dep_id_q) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] registered_rs2_dep_oh =
        rs2_dep_live_q ? id_to_onehot(rs2_dep_id_q) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] rs1_query_oh =
        (PIPELINE_STAGES == 4) ? direct_rs1_dep_oh :
        registered_rs1_dep_oh;
    wire [FIFO_DEPTH-1:0] rs2_query_oh =
        (PIPELINE_STAGES == 4) ? direct_rs2_dep_oh :
        registered_rs2_dep_oh;
    wire [FIFO_DEPTH-1:0] rs1_live_oh =
        rs1_query_oh & ~held_commit_kill_oh;
    wire [FIFO_DEPTH-1:0] rs2_live_oh =
        rs2_query_oh & ~held_commit_kill_oh;
    // Registered profiles already retain the encoded identity.  Use it
    // directly for LSU/MUL comparisons and payload selection instead of
    // decoding the reconstructed one-hot query back into the same two bits.
    // The direct P4 profile keeps its original one-hot encoder.
    wire [`COMMIT_ID_WIDTH-1:0] rs1_latest_id =
        (PIPELINE_STAGES == 4) ? onehot_to_id(direct_rs1_dep_oh) :
        rs1_dep_id_q;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_latest_id =
        (PIPELINE_STAGES == 4) ? onehot_to_id(direct_rs2_dep_oh) :
        rs2_dep_id_q;
    // Same-cycle commit remains immediately visible, exactly as in the old
    // asynchronous query.  Rollback state changes only at the edge and is
    // reflected by the sidecar update below.
    wire rs1_latest_live = |rs1_live_oh;
    wire rs2_latest_live = |rs2_live_oh;

    // Decode guarantees that read/write enables are low for x0.  Avoid
    // rebuilding the same five-bit nonzero comparisons on the hazard cone.
    wire rs1_raw_base = rs1_re && rs1_latest_live;
    wire rs2_raw_base = rs2_re && rs2_latest_live;

    wire [FIFO_DEPTH-1:0] alu_owner_oh =
        alu_bank_owner_oh[0] | alu_bank_owner_oh[1];
    wire rs1_alu_bank_bypass = rs1_raw_base &&
                               (|(rs1_live_oh & alu_owner_oh));
    wire rs2_alu_bank_bypass = rs2_raw_base &&
                               (|(rs2_live_oh & alu_owner_oh));
    // The dependency IDs are already encoded for the public sidecar outputs
    // and FIFO payload selection.  Reuse them for the two transient external
    // bypass IDs instead of decoding each external ID to four bits and then
    // rebuilding two four-way intersections.  Keep one-hot state for the
    // persistent bank owners, where it removes repeated owner-ID compares.
    wire rs1_lsu_live_bypass = rs1_raw_base && lsu_load_bypass_i &&
                               (rs1_latest_id == lsu_load_bypass_id_i);
    wire rs2_lsu_live_bypass = rs2_raw_base && lsu_load_bypass_i &&
                               (rs2_latest_id == lsu_load_bypass_id_i);
    wire rs1_lsu_bank_bypass = rs1_lsu_live_bypass ||
                               (rs1_raw_base &&
                                (|(rs1_live_oh & lsu_bank_owner_oh)));
    wire rs2_lsu_bank_bypass = rs2_lsu_live_bypass ||
                               (rs2_raw_base &&
                                (|(rs2_live_oh & lsu_bank_owner_oh)));
    wire rs1_mul_live_bypass = rs1_raw_base && mul_bypass_i &&
                               (rs1_latest_id == mul_bypass_id_i);
    wire rs2_mul_live_bypass = rs2_raw_base && mul_bypass_i &&
                               (rs2_latest_id == mul_bypass_id_i);
    wire rs1_mul_bank_bypass = rs1_mul_live_bypass ||
                               (rs1_raw_base &&
                                (|(rs1_live_oh & mul_bank_owner_oh)));
    wire rs2_mul_bank_bypass = rs2_mul_live_bypass ||
                               (rs2_raw_base &&
                                (|(rs2_live_oh & mul_bank_owner_oh)));
    // Keep current-cycle AGU release for fixed-latency ALU producers only.
    // LSU address chains use the wait-slot registered AGU forward path.
    // The producer class and dependency id are stable before its forwarded
    // address becomes valid.  Export that early selection separately so
    // dispatch can speculatively select the matching parallel hot-cache
    // lookup; actual issue readiness remains qualified by the valid bit.
    wire rs1_agu_forward_candidate =
        is_mem_inst_i && rs1_re && rs1_raw_base &&
        fifo_is_alu[rs1_latest_id];
    wire rs1_agu_forward = rs1_agu_forward_candidate &&
                           agu_forward_valid_i[rs1_latest_id];

    assign rs1_dep_valid_o = rs1_raw_base;
    assign rs2_dep_valid_o = rs2_raw_base;
    assign rs1_dep_id_o    = rs1_raw_base ? rs1_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};
    assign rs2_dep_id_o    = rs2_raw_base ? rs2_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};

    // Dispatch disables BJP early ALU bypass, so this legacy scan is not behaviorally consumed.
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;

    // WAW only blocks a destination behind DIV/CSR or BJP.  Such an owner
    // cannot be superseded while live: the same predicate blocks every later
    // writer before it can allocate.  Therefore a four-slot parallel scan is
    // equivalent to the latest-owner lookup for all reachable states.  Keep
    // RAW on its registered sidecars, but avoid a third owner LUTRAM and the
    // rd dependency sidecar solely for this sparse WAW query.
    wire [FIFO_DEPTH-1:0] rd_waw_block_vec;
    genvar waw_i;
    generate
        for (waw_i = 0; waw_i < FIFO_DEPTH; waw_i = waw_i + 1) begin : waw_scan_gen
            assign rd_waw_block_vec[waw_i] =
                rd_we &&
                fifo_valid[waw_i] &&
                !(commit_valid_i && (commit_id_i == waw_i)) &&
                (fifo_rd_addr[waw_i] == rd_addr) &&
                fifo_waw_block[waw_i];
        end
    endgenerate
    assign waw_hazard_o = |rd_waw_block_vec;

    // JALR target feeds the fetch address path, so keep its RAW dependency out
    // of the EXU bypass path. Conditional branches still use ALU compare bypass.
    wire alu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_alu_bank_bypass;
    wire alu_src_op2 = (is_alu_inst || is_mul_inst ||
                        bjp_cond_compare_i || is_mem_store_i) &&
                       rs2_alu_bank_bypass;
    wire lsu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_lsu_bank_bypass;
    wire lsu_src_op2 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mul_inst || is_mem_store_i) &&
                       rs2_lsu_bank_bypass;
    // MUL-to-branch is low value for CoreMark and puts MUL bank data on the
    // branch redirect control path; keep MUL bypass local to ALU/MUL/store.
    wire mul_src_op1 = (is_alu_inst || is_mul_inst) && rs1_mul_bank_bypass;
    wire mul_src_op2 = (is_alu_inst || is_mul_inst || is_mem_store_i) &&
                       rs2_mul_bank_bypass;

    wire rs1_exu_bypass_ready = alu_src_op1 || lsu_src_op1 || mul_src_op1;
    wire rs2_exu_bypass_ready = alu_src_op2 || lsu_src_op2 || mul_src_op2;
    // PIPELINE_STAGES=3 selects hdu_stage3_compact in hdu_select, so this
    // registered-profile implementation serves only profiles 4 and above.
    wire rs1_dep_ready = rs1_exu_bypass_ready || rs1_agu_forward;
    wire rs2_dep_ready = rs2_exu_bypass_ready;

    assign rs1_dep_blocked_o = rs1_raw_base && !rs1_dep_ready;
    assign rs2_dep_blocked_o = rs2_raw_base && !rs2_dep_ready;
    assign raw_hazard_o = inst_valid_i && (rs1_dep_blocked_o ||
                                           rs2_dep_blocked_o);
    assign agu_forward_op1_o = rs1_agu_forward;
    assign agu_forward_candidate_op1_o = rs1_agu_forward_candidate;

    wire alu_bank_op1 = rs1_alu_bank_bypass &&
                        (|(rs1_live_oh & alu_bank_owner_oh[1]));
    wire alu_bank_op2 = rs2_alu_bank_bypass &&
                        (|(rs2_live_oh & alu_bank_owner_oh[1]));
    assign bypass_src_op1_o = {
        lsu_src_op1 || mul_src_op1,
        !lsu_src_op1 && (mul_src_op1 || alu_src_op1)
    };
    assign bypass_src_op2_o = {
        lsu_src_op2 || mul_src_op2,
        !lsu_src_op2 && (mul_src_op2 || alu_src_op2)
    };
    assign bypass_bank_op1_o =
        (lsu_src_op1 || mul_src_op1) ? 1'b0 :
        alu_bank_op1;
    assign bypass_bank_op2_o =
        (lsu_src_op2 || mul_src_op2) ? 1'b0 :
        alu_bank_op2;
    assign alu_result_bank_o = alu_alloc_bank;

    wire [FIFO_DEPTH-1:0] ordered_busy_vec;
    wire [FIFO_DEPTH-1:0] busy_valid_vec;
    genvar busy_i;
    generate
        for (busy_i = 0; busy_i < FIFO_DEPTH; busy_i = busy_i + 1) begin : busy_vec_gen
            assign busy_valid_vec[busy_i] =
                fifo_valid[busy_i] &&
                !(commit_valid_i && (commit_id_i == busy_i));
            assign ordered_busy_vec[busy_i] =
                busy_valid_vec[busy_i] && fifo_ordered[busy_i];
        end
    endgenerate

    wire alloc_is_alu = (alloc_ex_info_bus_i == `EX_INFO_ALU);
    wire alloc_waw_block = alloc_ex_info_bus_i[1] ||
                           (alloc_ex_info_bus_i == `EX_INFO_BJP);
    wire alloc_ordered =
        (alloc_ex_info_bus_i[2] && !alloc_ex_info_bus_i[0]) ||
        (!alloc_ex_info_bus_i[2] && alloc_ex_info_bus_i[1] &&
         alloc_ex_info_bus_i[0]);

    wire alloc_alu_raw = rd_we_valid &&
                         !fifo_full_now &&
                         ((alloc_ex_info_bus_i == `EX_INFO_ALU) ||
                         (alloc_ex_info_bus_i == `EX_INFO_BJP)) &&
                         alloc_rd_we_i;

    integer state_i;
    integer seq_i;

    always_comb begin
        fifo_valid_n = fifo_valid;
        fifo_is_alu_n = fifo_is_alu;
        fifo_waw_block_n = fifo_waw_block;
        fifo_ordered_n = fifo_ordered;
        prev_fifo_push_valid_n = prev_fifo_push_valid;
        prev_fifo_push_id_n = prev_fifo_push_id;
        alu_alloc_bank_n = alu_alloc_bank;
        alu_bank_owner_oh_n[0] = alu_bank_owner_oh[0];
        alu_bank_owner_oh_n[1] = alu_bank_owner_oh[1];
        lsu_bank_owner_oh_n = lsu_bank_owner_oh;
        mul_bank_owner_oh_n = mul_bank_owner_oh;

        for (state_i = 0; state_i < FIFO_DEPTH; state_i = state_i + 1) begin
            fifo_rd_addr_n[state_i] = fifo_rd_addr[state_i];
        end

        if (commit_valid_i) begin
            fifo_valid_n[commit_id_i] = 1'b0;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~commit_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~commit_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~commit_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~commit_oh;
            if (prev_fifo_push_valid && (prev_fifo_push_id == commit_id_i)) begin
                prev_fifo_push_valid_n = 1'b0;
            end
        end

        if (rollback_last_push) begin
            fifo_valid_n[prev_fifo_push_id] = 1'b0;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~rollback_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~rollback_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~rollback_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~rollback_oh;
            prev_fifo_push_valid_n = 1'b0;
        end

        // Keep payload writes off the late current-instruction acceptance
        // cone. commit_id_o names a free slot whenever the FIFO is not full,
        // so prewriting it is safe: an accepted allocation exposes these bits
        // through fifo_valid, otherwise they remain invisible.
        if (!fifo_full_now) begin
            // Store the raw destination unconditionally.  Non-writing and x0
            // allocations never update latest_owner, while every dependency
            // query is independently qualified against x0, so canonicalizing
            // this otherwise invisible payload only adds late write-enable and
            // flush selection in front of all FIFO address bits.
            fifo_rd_addr_n[commit_id_o] = alloc_rd_addr_i;
            fifo_is_alu_n[commit_id_o] = alloc_is_alu;
            // WAW is the sole consumer of the old fifo_rd_we sidecar.  Fold
            // writer qualification into its stored class bit so the four
            // writer FFs and one scan input disappear without touching the
            // RAW owner/address semantics.
            fifo_waw_block_n[commit_id_o] =
                alloc_rd_we_i && alloc_waw_block;
            fifo_ordered_n[commit_id_o] = alloc_ordered;
        end

        if (rd_we_valid) begin
            fifo_valid_n[commit_id_o] = 1'b1;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~alloc_slot_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~alloc_slot_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~alloc_slot_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~alloc_slot_oh;
            prev_fifo_push_valid_n = 1'b1;
            prev_fifo_push_id_n = commit_id_o;
        end

        if (alloc_alu_raw) begin
            alu_bank_owner_oh_n[alu_alloc_bank] = alloc_slot_oh;
            alu_alloc_bank_n = ~alu_alloc_bank;
        end

        if (lsu_load_bypass_i &&
            !(commit_valid_i && (commit_id_i == lsu_load_bypass_id_i))) begin
            lsu_bank_owner_oh_n = id_to_onehot(lsu_load_bypass_id_i);
        end

        if (mul_bypass_i &&
            !(commit_valid_i && (commit_id_i == mul_bypass_id_i))) begin
            mul_bank_owner_oh_n = id_to_onehot(mul_bypass_id_i);
        end

    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            alu_bank_owner_oh[0] <= {FIFO_DEPTH{1'b0}};
            alu_bank_owner_oh[1] <= {FIFO_DEPTH{1'b0}};
            lsu_bank_owner_oh <= {FIFO_DEPTH{1'b0}};
            mul_bank_owner_oh <= {FIFO_DEPTH{1'b0}};
            alu_alloc_bank <= 1'b0;
        end else begin
            fifo_valid <= fifo_valid_n;
            prev_fifo_push_valid <= prev_fifo_push_valid_n;
            alu_bank_owner_oh[0] <= alu_bank_owner_oh_n[0];
            alu_bank_owner_oh[1] <= alu_bank_owner_oh_n[1];
            lsu_bank_owner_oh <= lsu_bank_owner_oh_n;
            mul_bank_owner_oh <= mul_bank_owner_oh_n;
            alu_alloc_bank <= alu_alloc_bank_n;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            owner_alloc_valid_q <= 1'b0;
        end else begin
            // x0 writes are architecturally invisible because all dependency
            // checks qualify their query address against ZeroReg.  Capturing
            // raw valid here keeps the address-zero comparator off this
            // timing endpoint; an eventual owner[0] write is harmless.
            owner_alloc_valid_q <= rd_we_valid && alloc_rd_we_i;
            owner_alloc_addr_q <= alloc_rd_addr_i;
            owner_alloc_id_q <= commit_id_o;
        end
    end

    // Invariant: when live, each encoded sidecar names the unique youngest
    // allocated producer older than the visible ID instruction.  An advance
    // reloads both fields.  While ID is held, retirement only clears liveness;
    // a matching allocation installs a new identity and has priority over a
    // simultaneous clear, matching the former one-hot sidecar semantics.
    wire rs1_dep_retire =
        (commit_valid_i && (commit_id_i == rs1_dep_id_q)) ||
        (rollback_last_push && (prev_fifo_push_id == rs1_dep_id_q));
    wire rs2_dep_retire =
        (commit_valid_i && (commit_id_i == rs2_dep_id_q)) ||
        (rollback_last_push && (prev_fifo_push_id == rs2_dep_id_q));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rs1_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
            rs2_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
            rs1_dep_live_q <= 1'b0;
            rs2_dep_live_q <= 1'b0;
        end else if (id_payload_advance_i) begin
            rs1_dep_id_q <= next_rs1_dep_id;
            rs2_dep_id_q <= next_rs2_dep_id;
            rs1_dep_live_q <= next_rs1_dep_live;
            rs2_dep_live_q <= next_rs2_dep_live;
        end else begin
            if (rs1_dep_retire) begin
                rs1_dep_live_q <= 1'b0;
            end
            if (rs2_dep_retire) begin
                rs2_dep_live_q <= 1'b0;
            end

            // An accepted current instruction always releases ID.  Therefore
            // an allocation while ID remains held can only be the older wait
            // instruction, whose registered equality bits arrive here.
            if (sidecar_alloc_valid && held_rs1_alloc_match_i) begin
                rs1_dep_id_q <= commit_id_o;
                rs1_dep_live_q <= 1'b1;
            end
            if (sidecar_alloc_valid && held_rs2_alloc_match_i) begin
                rs2_dep_id_q <= commit_id_o;
                rs2_dep_live_q <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        prev_fifo_push_id <= prev_fifo_push_id_n;
        fifo_is_alu <= fifo_is_alu_n;
        fifo_waw_block <= fifo_waw_block_n;
        fifo_ordered <= fifo_ordered_n;
        for (seq_i = 0; seq_i < FIFO_DEPTH; seq_i = seq_i + 1) begin
            fifo_rd_addr[seq_i] <= fifo_rd_addr_n[seq_i];
        end
    end

    // Use a plain sequential block because the distributed owner memories
    // also have simulation-time initialization above.  always_ff forbids that
    // second procedural writer even though the initial block only establishes
    // power-up contents.
    always @(posedge clk) begin
        if (owner_alloc_live_q) begin
            latest_owner_rs1[owner_alloc_addr_q] <= owner_alloc_id_q;
            latest_owner_rs2[owner_alloc_addr_q] <= owner_alloc_id_q;
        end
    end

    wire scoreboard_busy = |fifo_valid;
    wire ordered_busy = |ordered_busy_vec;

    assign long_inst_atom_lock_o = scoreboard_busy;
    assign non_alu_busy_o = ordered_busy;
    assign waw_blocked_o = inst_valid_i && waw_hazard_o;
    assign struct_hazard_o = inst_valid_i && rd_we && fifo_full_o;
    assign barrier_hazard_o =
        inst_valid_i &&
        ((is_bjp_inst && ordered_busy) ||
         (full_barrier_i && scoreboard_busy) ||
         (is_mem_store_i && ordered_busy) ||
         (is_csr_inst && ordered_busy));
    assign hazard_blocked_o = raw_hazard_o || waw_blocked_o ||
                              struct_hazard_o || barrier_hazard_o;
    assign stage3_arch_live_o = {(1 << `COMMIT_ID_WIDTH){1'b0}};
    assign stage3_tag_valid_o = 1'b0;
    assign stage3_tag_waddr_o = `ZeroReg;

endmodule

// Profile selector kept in this source file so packaged-IP file lists do not
// need another RTL member.  Registered profiles retain the full bypass-aware
// scoreboard above; the direct three-stage profile uses the compact owner
// scoreboard below.
module hdu_select #(
    parameter int PIPELINE_STAGES = 5
) (
    input wire clk,
    input wire rst_n,
    input wire rd_we_valid,
    input wire id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    input wire held_rs1_alloc_match_i,
    input wire held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire rd_we,
    input wire rs1_re,
    input wire rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire inst_valid_i,
    input wire is_mem_inst_i,
    input wire is_mem_store_i,
    input wire bjp_cond_compare_i,
    input wire full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i,
    input wire mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i,
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire flush_pop_i,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);
    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage
            hdu_stage3_compact u_hdu (.*);
        end else begin : gen_registered
            hdu #(
                .PIPELINE_STAGES(PIPELINE_STAGES)
            ) u_hdu (.*);
        end
    endgenerate
endmodule

// Four transport tags for the direct IF/EX/WB profile.  A tag stays occupied
// until WBU reports its response; architectural liveness is separate so a
// flushed response can drain safely without updating the GPR file.  P3 has no
// general bypass network: RAW and WAW use a four-entry destination CAM
// instead of owner RAMs.
module hdu_stage3_compact (
    input wire clk,
    input wire rst_n,
    input wire rd_we_valid,
    input wire id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    input wire held_rs1_alloc_match_i,
    input wire held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire rd_we,
    input wire rs1_re,
    input wire rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire inst_valid_i,
    input wire is_mem_inst_i,
    input wire is_mem_store_i,
    input wire bjp_cond_compare_i,
    input wire full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i,
    input wire mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i,
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire flush_pop_i,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);
    localparam int FIFO_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [FIFO_DEPTH-1:0] slot_valid;
    reg [`REG_ADDR_WIDTH-1:0] slot_rd_addr [0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] slot_ordered;
    reg [FIFO_DEPTH-1:0] arch_live;

    wire [FIFO_DEPTH-1:0] free_slots = ~slot_valid;
    assign fifo_full_o = ~(|free_slots);
    assign commit_id_o =
        free_slots[0] ? `COMMIT_ID_WIDTH'd0 :
        free_slots[1] ? `COMMIT_ID_WIDTH'd1 :
        free_slots[2] ? `COMMIT_ID_WIDTH'd2 :
        free_slots[3] ? `COMMIT_ID_WIDTH'd3 :
                        `COMMIT_ID_WIDTH'd0;

    // A transport ID cannot be recycled until this completion clears its
    // slot.  WBU obtains its architectural destination from the same tag map,
    // so comparing a second producer-carried address here is redundant and
    // keeps all five address bits on the completion cone.  A killed tag still
    // remains valid until this match drains it; architectural liveness stays
    // separate below.
    wire commit_slot_match =
        commit_valid_i && slot_valid[commit_id_i];
    wire [FIFO_DEPTH-1:0] commit_slot_oh = commit_slot_match ?
        ({{(FIFO_DEPTH-1){1'b0}}, 1'b1} << commit_id_i) :
        {FIFO_DEPTH{1'b0}};

    // A completion is visible to the GPR read ports in this cycle, so remove
    // only that completed tag from RAW/WAW queries.  Do not use this masked
    // value for the WBU liveness output below: WBU must still write the
    // completing live result on this edge.
    wire [FIFO_DEPTH-1:0] query_live_slots =
        arch_live & ~commit_slot_oh & {FIFO_DEPTH{!flush_pop_i}};
    wire [FIFO_DEPTH-1:0] rs1_cam_match;
    wire [FIFO_DEPTH-1:0] rs2_cam_match;
    wire [FIFO_DEPTH-1:0] rd_cam_match;
    genvar cam_slot;
    generate
        for (cam_slot = 0; cam_slot < FIFO_DEPTH;
             cam_slot = cam_slot + 1) begin : gen_destination_cam
            assign rs1_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rs1_re &&
                (rs1_addr_i != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rs1_addr_i);
            assign rs2_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rs2_re &&
                (rs2_addr_i != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rs2_addr_i);
            assign rd_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rd_we &&
                (rd_addr != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rd_addr);
        end
    endgenerate

    wire rs1_raw = |rs1_cam_match;
    wire rs2_raw = |rs2_cam_match;

    assign rs1_dep_valid_o = rs1_raw;
    assign rs2_dep_valid_o = rs2_raw;
    // Full WAW blocking makes every live destination unique; retain a static
    // priority encoder as a defensive canonicalization of the CAM result.
    assign rs1_dep_id_o = !rs1_raw ? {`COMMIT_ID_WIDTH{1'b0}} :
                          rs1_cam_match[0] ? `COMMIT_ID_WIDTH'd0 :
                          rs1_cam_match[1] ? `COMMIT_ID_WIDTH'd1 :
                          rs1_cam_match[2] ? `COMMIT_ID_WIDTH'd2 :
                          rs1_cam_match[3] ? `COMMIT_ID_WIDTH'd3 :
                                              {`COMMIT_ID_WIDTH{1'b0}};
    assign rs2_dep_id_o = !rs2_raw ? {`COMMIT_ID_WIDTH{1'b0}} :
                          rs2_cam_match[0] ? `COMMIT_ID_WIDTH'd0 :
                          rs2_cam_match[1] ? `COMMIT_ID_WIDTH'd1 :
                          rs2_cam_match[2] ? `COMMIT_ID_WIDTH'd2 :
                          rs2_cam_match[3] ? `COMMIT_ID_WIDTH'd3 :
                                              {`COMMIT_ID_WIDTH{1'b0}};
    assign rs1_dep_blocked_o = rs1_raw;
    assign rs2_dep_blocked_o = rs2_raw;
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;
    assign raw_hazard_o =
        inst_valid_i && (rs1_dep_blocked_o || rs2_dep_blocked_o);

    // Stage 3 does not feed a current dependency directly back into EXU.  The
    // wait slot wakes from registered writeback or the producer's explicit
    // bypass pulse, so all current EXU bypass selectors are constants.
    assign bypass_src_op1_o = {`BYPASS_SRC_WIDTH{1'b0}};
    assign bypass_src_op2_o = {`BYPASS_SRC_WIDTH{1'b0}};
    assign bypass_bank_op1_o = 1'b0;
    assign bypass_bank_op2_o = 1'b0;

    assign agu_forward_candidate_op1_o = 1'b0;
    assign agu_forward_op1_o = 1'b0;

    assign waw_hazard_o = |rd_cam_match;
    assign waw_blocked_o = inst_valid_i && waw_hazard_o;

    wire [FIFO_DEPTH-1:0] ordered_live_slots = query_live_slots;
    wire scoreboard_busy = |slot_valid;
    wire ordered_busy = |(ordered_live_slots & slot_ordered);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);

    assign long_inst_atom_lock_o = scoreboard_busy;
    assign non_alu_busy_o = ordered_busy;
    assign struct_hazard_o = inst_valid_i && rd_we && fifo_full_o;
    assign barrier_hazard_o =
        inst_valid_i &&
        ((is_bjp_inst && ordered_busy) ||
         (full_barrier_i && scoreboard_busy) ||
         (is_mem_store_i && ordered_busy) ||
         (is_csr_inst && ordered_busy));
    assign hazard_blocked_o =
        raw_hazard_o || waw_blocked_o ||
        struct_hazard_o || barrier_hazard_o;

    wire alloc_ordered =
        (alloc_ex_info_bus_i[2] && !alloc_ex_info_bus_i[0]) ||
        (!alloc_ex_info_bus_i[2] && alloc_ex_info_bus_i[1] &&
         alloc_ex_info_bus_i[0]);
    wire alloc_fire = rd_we_valid && alloc_rd_we_i &&
        (alloc_rd_addr_i != `ZeroReg) && !fifo_full_o;

    // P3 waits for WBU rather than selecting a bypass result bank.
    assign alu_result_bank_o = 1'b0;
    // The map is a transport lookup, not an architectural-liveness lookup:
    // flush clears arch_live but deliberately leaves slot_valid set until the
    // killed response is observed and drains the tag.  Qualifying the read
    // protects the uninitialized payload bits of never-allocated slots.
    wire stage3_tag_lookup_hit =
        stage3_tag_query_valid_i && slot_valid[stage3_tag_query_id_i];
    assign stage3_tag_valid_o = stage3_tag_lookup_hit;
    assign stage3_tag_waddr_o = stage3_tag_lookup_hit ?
        slot_rd_addr[stage3_tag_query_id_i] : `ZeroReg;
    // Do not mask a same-cycle completion here.  WBU observes this vector to
    // decide whether that completed result is architecturally writable.
    assign stage3_arch_live_o =
        arch_live & {FIFO_DEPTH{!flush_pop_i}};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slot_valid <= {FIFO_DEPTH{1'b0}};
            arch_live <= {FIFO_DEPTH{1'b0}};
            slot_ordered <= {FIFO_DEPTH{1'b0}};
        end else begin
            if (commit_slot_match) begin
                slot_valid[commit_id_i] <= 1'b0;
                arch_live[commit_id_i] <= 1'b0;
                slot_ordered[commit_id_i] <= 1'b0;
            end

            if (alloc_fire) begin
                slot_valid[commit_id_o] <= 1'b1;
                arch_live[commit_id_o] <= 1'b1;
                slot_rd_addr[commit_id_o] <= alloc_rd_addr_i;
                slot_ordered[commit_id_o] <= alloc_ordered;
            end

            // A flush never frees a transport ID: its response still reaches
            // WBU and must retire the retained tag.  Only architectural
            // liveness disappears, suppressing RAW/WAW and the GPR write.
            if (flush_pop_i)
                arch_live <= {FIFO_DEPTH{1'b0}};
        end
    end

endmodule
