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

// 动态分支预测模块
// BTB + GShare BHT + BTFN 弱状态回退 + RAS
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // 当前 PC
    input wire                        pc_valid_i,    // 当前 PC 是否有效

    output wire                        branch_taken_o,   // 预测是否跳
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,    // 预测目标
    output wire                        is_pred_branch_o, // 本条是否为预测分支
    output wire [`GHR_WIDTH-1:0]       pred_ghr_o,       // 预测时的 GHR 快照

    // -------- EXU -> predictor 回写接口 --------
    input wire                        update_valid_i,   // 需更新?
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,      // 被更新 PC
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,  // 实际目标
    input wire [  `BP_KIND_WIDTH-1:0] update_kind_i,    // 实际类型
    input wire                        real_taken_i,     // 实际结果
    input wire [`GHR_WIDTH-1:0]       update_ghr_i      // 预测时 GHR 快照
);

    typedef enum logic [`BHT_CNT_WIDTH-1:0] {
        STRONG_NOT_TAKEN = 2'b00,
        WEAK_NOT_TAKEN   = 2'b01,
        WEAK_TAKEN       = 2'b10,
        STRONG_TAKEN     = 2'b11
    } bht_cnt_t;

    // ------------------------------------------------------------------------
    // BTB: 记录分支/跳转的历史目标，采用 2 路组相联降低冲突替换
    // ------------------------------------------------------------------------
    logic                         btb_valid  [`BTB_WAYS][`BTB_SETS];
    logic [`BTB_TAG_WIDTH-1:0]    btb_tag    [`BTB_WAYS][`BTB_SETS];
    logic [  `BP_KIND_WIDTH-1:0]  btb_kind   [`BTB_WAYS][`BTB_SETS];
    logic [`INST_ADDR_WIDTH-1:0]  btb_target [`BTB_WAYS][`BTB_SETS];
    logic                         btb_lru    [`BTB_SETS];

    // ------------------------------------------------------------------------
    // GShare BHT + GHR
    // ------------------------------------------------------------------------
    logic [`BHT_CNT_WIDTH-1:0]    bht [`BHT_ENTRIES];
    logic [`GHR_WIDTH-1:0]        ghr;

    logic [`BHT_IDX_WIDTH-1:0]    pc_bht_idx;
    logic [`BHT_IDX_WIDTH-1:0]    ghr_ext;
    logic [`BHT_IDX_WIDTH-1:0]    bht_ridx;
    logic [`BHT_CNT_WIDTH-1:0]    bht_rval;

    logic                         bht_pred_taken;
    logic                         bht_is_weak_state;
    logic                         btfn_pred_taken;
    logic                         branch_dir_pred;

    // ------------------------------------------------------------------------
    // RAS: 只服务于函数返回，CALL 入栈、RET 出栈，减少 return 目标误判
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_RAS
    logic [`INST_ADDR_WIDTH-1:0]  ras_stack [`RAS_DEPTH];
    logic [`RAS_PTR_WIDTH:0]      ras_count;
    logic [`INST_ADDR_WIDTH-1:0]  ras_top;
`endif

    // ------------------------------------------------------------------------
    // BTB read side
    // ------------------------------------------------------------------------
    logic [`BTB_IDX_WIDTH-1:0]    btb_ridx;
    logic [`BTB_TAG_WIDTH-1:0]    btb_rtag;
    logic                         btb_hit_way0;
    logic                         btb_hit_way1;
    logic                         btb_hit;
    logic                         btb_pred_way;

    // 简单时序优化：提前选出预测命中的 kind / target
    logic [  `BP_KIND_WIDTH-1:0]  btb_pred_kind;
    logic [`INST_ADDR_WIDTH-1:0]  btb_pred_target;

    logic                         predict_taken_r;
    logic [`INST_ADDR_WIDTH-1:0]  predict_addr_r;

    // ------------------------------------------------------------------------
    // Update side
    // ------------------------------------------------------------------------
    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag;
    logic                         update_hit_way0;
    logic                         update_hit_way1;
    logic                         update_way;

    logic [`BHT_IDX_WIDTH-1:0]    update_pc_idx;
    logic [`BHT_IDX_WIDTH-1:0]    update_bht_idx;

    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx_q;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag_q;
    logic [`BHT_IDX_WIDTH-1:0]    update_pc_idx_q;

    logic [`BHT_CNT_WIDTH-1:0]    bht_wval;
    logic [`GHR_WIDTH-1:0]        ghr_next;

    logic                         update_valid_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_pc_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_target_q;
    logic [  `BP_KIND_WIDTH-1:0]  update_kind_q;
    logic                         real_taken_q;
    logic [`GHR_WIDTH-1:0]        update_ghr_q;

    // ------------------------------------------------------------------------
    // BHT 饱和更新函数
    // ------------------------------------------------------------------------
    function automatic logic [`BHT_CNT_WIDTH-1:0] bht_sat_update;
        input logic [`BHT_CNT_WIDTH-1:0] old_cnt;
        input logic                      taken;
        begin
            if (taken) begin
                if (old_cnt == STRONG_TAKEN) begin
                    bht_sat_update = old_cnt;
                end else begin
                    bht_sat_update = old_cnt + 1'b1;
                end
            end else begin
                if (old_cnt == STRONG_NOT_TAKEN) begin
                    bht_sat_update = old_cnt;
                end else begin
                    bht_sat_update = old_cnt - 1'b1;
                end
            end
        end
    endfunction

    // ------------------------------------------------------------------------
    // BTB 预测路径
    // ------------------------------------------------------------------------
    assign btb_ridx     = pc_i[`BTB_IDX_WIDTH+1:2];
    assign btb_rtag     = pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];

    assign btb_hit_way0 = btb_valid[0][btb_ridx] &&
                          (btb_tag[0][btb_ridx] == btb_rtag);

    assign btb_hit_way1 = btb_valid[1][btb_ridx] &&
                          (btb_tag[1][btb_ridx] == btb_rtag);

    assign btb_hit      = btb_hit_way0 || btb_hit_way1;
    assign btb_pred_way = btb_hit_way0 ? 1'b0 : 1'b1;

    // 提前选择 BTB kind / target，缩短最终 case 逻辑中的数组动态索引路径
    assign btb_pred_kind = btb_hit_way0
        ? btb_kind[0][btb_ridx]
        : btb_kind[1][btb_ridx];

    assign btb_pred_target = btb_hit_way0
        ? btb_target[0][btb_ridx]
        : btb_target[1][btb_ridx];

    // ------------------------------------------------------------------------
    // GShare 方向预测
    // index = PC index XOR GHR
    // ------------------------------------------------------------------------
    assign pc_bht_idx = pc_i[`BHT_IDX_WIDTH+1:2];
    assign ghr_ext    = ghr[`BHT_IDX_WIDTH-1:0];
    assign bht_ridx   = pc_bht_idx ^ ghr_ext;
    assign bht_rval   = bht[bht_ridx];

    assign bht_pred_taken = bht_rval[`BHT_CNT_WIDTH-1];

    // BTFN: backward taken, forward not taken
    assign btfn_pred_taken = (btb_pred_target < pc_i);

    // BHT 弱状态检测
    assign bht_is_weak_state =
        (bht_rval == WEAK_NOT_TAKEN) ||
        (bht_rval == WEAK_TAKEN);

    // 简单优化：
    // BHT 强状态时使用 GShare 预测；
    // BHT 弱状态时使用 BTFN 回退，改善冷启动和弱状态抖动。
    assign branch_dir_pred = bht_is_weak_state
        ? btfn_pred_taken
        : bht_pred_taken;

    // ------------------------------------------------------------------------
    // RAS 顶部
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_RAS
    assign ras_top = (ras_count == 0)
        ? (pc_i + 32'd4)
        : ras_stack[ras_count - 1'b1];
`endif

    // ------------------------------------------------------------------------
    // 最终预测结果
    // ------------------------------------------------------------------------
    always_comb begin
        predict_taken_r = 1'b0;
        predict_addr_r  = pc_i + 32'd4;

        if (btb_hit) begin
            case (btb_pred_kind)
                BPKIND_BRANCH: begin
                    predict_taken_r = branch_dir_pred;
                    predict_addr_r  = branch_dir_pred ? btb_pred_target : (pc_i + 32'd4);
                end

                BPKIND_JAL,
                BPKIND_CALL,
                BPKIND_INDIRECT: begin
                    predict_taken_r = 1'b1;
                    predict_addr_r  = btb_pred_target;
                end

                BPKIND_RET: begin
                    predict_taken_r = 1'b1;
`ifdef DISABLE_BP_RAS
                    predict_addr_r  = btb_pred_target;
`else
                    predict_addr_r  = ras_top;
`endif
                end

                default: begin
                    predict_taken_r = 1'b0;
                    predict_addr_r  = pc_i + 32'd4;
                end
            endcase
        end
    end

    assign branch_taken_o   = predict_taken_r & pc_valid_i;
    assign branch_addr_o    = predict_addr_r;
    assign is_pred_branch_o = branch_taken_o;
    assign pred_ghr_o       = ghr;

    // ------------------------------------------------------------------------
    // 更新路径
    // ------------------------------------------------------------------------
    assign update_btb_idx = update_btb_idx_q;
    assign update_btb_tag = update_btb_tag_q;
    assign update_pc_idx  = update_pc_idx_q;

    // 回写阶段必须使用“预测时快照 GHR”，否则在流水线并发下 BHT 索引会漂移
    assign update_bht_idx = update_pc_idx ^ update_ghr_q;

    assign update_hit_way0 = btb_valid[0][update_btb_idx] &&
                             (btb_tag[0][update_btb_idx] == update_btb_tag);

    assign update_hit_way1 = btb_valid[1][update_btb_idx] &&
                             (btb_tag[1][update_btb_idx] == update_btb_tag);

    assign update_way = update_hit_way0 ? 1'b0 :
                        update_hit_way1 ? 1'b1 :
                        btb_lru[update_btb_idx];

    assign bht_wval = (update_valid_q && (update_kind_q == BPKIND_BRANCH))
        ? bht_sat_update(bht[update_bht_idx], real_taken_q)
        : bht[update_bht_idx];

    assign ghr_next = (update_valid_q && (update_kind_q != BPKIND_INVALID))
        ? {ghr[`GHR_WIDTH-2:0], real_taken_q}
        : ghr;

    // ------------------------------------------------------------------------
    // 更新信息打一拍
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            update_valid_q   <= 1'b0;
            update_pc_q      <= {`INST_ADDR_WIDTH{1'b0}};
            update_target_q  <= {`INST_ADDR_WIDTH{1'b0}};
            update_kind_q    <= BPKIND_INVALID;
            real_taken_q     <= 1'b0;
            update_ghr_q     <= {`GHR_WIDTH{1'b0}};
            update_btb_idx_q <= {`BTB_IDX_WIDTH{1'b0}};
            update_btb_tag_q <= {`BTB_TAG_WIDTH{1'b0}};
            update_pc_idx_q  <= {`BHT_IDX_WIDTH{1'b0}};
        end else begin
            update_valid_q   <= update_valid_i;
            update_pc_q      <= update_pc_i;
            update_target_q  <= update_target_i;
            update_kind_q    <= update_kind_i;
            real_taken_q     <= real_taken_i;
            update_ghr_q     <= update_ghr_i;
            update_btb_idx_q <= update_pc_i[`BTB_IDX_WIDTH+1:2];
            update_btb_tag_q <= update_pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
            update_pc_idx_q  <= update_pc_i[`BHT_IDX_WIDTH+1:2];
        end
    end

    // ------------------------------------------------------------------------
    // BHT
    // 使用 generate 逐项生成寄存器，避免 Verilator BLKLOOPINIT
    // ------------------------------------------------------------------------
    genvar g_bht;
    generate
        for (g_bht = 0; g_bht < `BHT_ENTRIES; g_bht = g_bht + 1) begin : GEN_BHT
            localparam logic [`BHT_IDX_WIDTH-1:0] BHT_IDX = g_bht[`BHT_IDX_WIDTH-1:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    bht[g_bht] <= WEAK_NOT_TAKEN;
                end else if (update_valid_q &&
                             (update_kind_q == BPKIND_BRANCH) &&
                             (update_bht_idx == BHT_IDX)) begin
                    bht[g_bht] <= bht_wval;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // BTB entry array
    // ------------------------------------------------------------------------
    genvar g_way;
    genvar g_set;
    generate
        for (g_way = 0; g_way < `BTB_WAYS; g_way = g_way + 1) begin : GEN_BTB_WAY
            for (g_set = 0; g_set < `BTB_SETS; g_set = g_set + 1) begin : GEN_BTB_SET
                localparam logic [`BTB_IDX_WIDTH-1:0] BTB_SET_IDX = g_set[`BTB_IDX_WIDTH-1:0];
                localparam logic                      BTB_WAY_IDX = g_way[0];

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        btb_valid[g_way][g_set]  <= 1'b0;
                        btb_tag[g_way][g_set]    <= {`BTB_TAG_WIDTH{1'b0}};
                        btb_kind[g_way][g_set]   <= BPKIND_BRANCH;
                        btb_target[g_way][g_set] <= {`INST_ADDR_WIDTH{1'b0}};
                    end else if (update_valid_q &&
                                 (update_btb_idx == BTB_SET_IDX) &&
                                 (update_way == BTB_WAY_IDX)) begin
                        if (update_kind_q == BPKIND_INVALID) begin
                            btb_valid[g_way][g_set] <= 1'b0;
                        end else begin
                            btb_valid[g_way][g_set]  <= 1'b1;
                            btb_tag[g_way][g_set]    <= update_btb_tag;
                            btb_kind[g_way][g_set]   <= update_kind_q;
                            btb_target[g_way][g_set] <= update_target_q;
                        end
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // BTB LRU
    // ------------------------------------------------------------------------
    genvar g_lru;
    generate
        for (g_lru = 0; g_lru < `BTB_SETS; g_lru = g_lru + 1) begin : GEN_BTB_LRU
            localparam logic [`BTB_IDX_WIDTH-1:0] BTB_LRU_IDX = g_lru[`BTB_IDX_WIDTH-1:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    btb_lru[g_lru] <= 1'b0;
                end else if (update_valid_q &&
                             (update_kind_q != BPKIND_INVALID) &&
                             (update_btb_idx == BTB_LRU_IDX)) begin
                    btb_lru[g_lru] <= ~update_way;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // GHR
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ghr <= {`GHR_WIDTH{1'b0}};
        end else if (update_valid_q) begin
            ghr <= ghr_next;
        end
    end

`ifndef DISABLE_BP_RAS
    // ------------------------------------------------------------------------
    // RAS stack
    // ------------------------------------------------------------------------
    genvar g_ras;
    generate
        for (g_ras = 0; g_ras < `RAS_DEPTH; g_ras = g_ras + 1) begin : GEN_RAS_STACK
            localparam logic [`RAS_PTR_WIDTH:0] RAS_IDX = g_ras[`RAS_PTR_WIDTH:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    ras_stack[g_ras] <= {`INST_ADDR_WIDTH{1'b0}};
                end else if (update_valid_q &&
                             (update_kind_q == BPKIND_CALL) &&
                             (ras_count < `RAS_DEPTH) &&
                             (ras_count == RAS_IDX)) begin
                    ras_stack[g_ras] <= update_pc_q + 32'd4;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // RAS count
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ras_count <= {(`RAS_PTR_WIDTH+1){1'b0}};
        end else if (update_valid_q) begin
            if (update_kind_q == BPKIND_CALL) begin
                if (ras_count < `RAS_DEPTH) begin
                    ras_count <= ras_count + 1'b1;
                end
            end else if (update_kind_q == BPKIND_RET) begin
                if (ras_count != 0) begin
                    ras_count <= ras_count - 1'b1;
                end
            end
        end
    end
`endif

endmodule