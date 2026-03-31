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
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        pc_valid_i,

    output wire                       branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                       is_pred_branch_o,
    output wire [`GHR_WIDTH-1:0]      pred_ghr_o,

    // -------- EXU -> predictor 回写接口 --------
    input wire                        update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,
    input wire [  `BP_KIND_WIDTH-1:0] update_kind_i,
    input wire                        real_taken_i,
    input wire [`GHR_WIDTH-1:0]       update_ghr_i
);

    // ------------------------------------------------------------------------
    // 2-bit 饱和计数器定义
    // ------------------------------------------------------------------------
    typedef enum logic [`BHT_CNT_WIDTH-1:0] {
        STRONG_NOT_TAKEN = 2'b00,
        WEAK_NOT_TAKEN   = 2'b01,
        WEAK_TAKEN       = 2'b10,
        STRONG_TAKEN     = 2'b11
    } bht_cnt_t;

`ifndef DISABLE_BP_TAGE
    localparam logic [`TAGE_CTR_WIDTH-1:0] TAGE_STRONG_NOT_TAKEN = {`TAGE_CTR_WIDTH{1'b0}};
    localparam logic [`TAGE_CTR_WIDTH-1:0] TAGE_WEAK_NOT_TAKEN   = {{(`TAGE_CTR_WIDTH-1){1'b0}}, 1'b1};
    localparam logic [`TAGE_CTR_WIDTH-1:0] TAGE_WEAK_TAKEN       = {{(`TAGE_CTR_WIDTH-2){1'b0}}, 2'b10};
    localparam logic [`TAGE_CTR_WIDTH-1:0] TAGE_STRONG_TAKEN     = {`TAGE_CTR_WIDTH{1'b1}};
`endif

    // ------------------------------------------------------------------------
    // BTB: 2 路组相联目标缓存
    // ------------------------------------------------------------------------
    logic                         btb_valid  [`BTB_WAYS][`BTB_SETS];
    logic [`BTB_TAG_WIDTH-1:0]    btb_tag    [`BTB_WAYS][`BTB_SETS];
    logic [  `BP_KIND_WIDTH-1:0]  btb_kind   [`BTB_WAYS][`BTB_SETS];
    logic [`INST_ADDR_WIDTH-1:0]  btb_target [`BTB_WAYS][`BTB_SETS];
    logic                         btb_lru    [`BTB_SETS];

    // ------------------------------------------------------------------------
    // GShare: BHT + GHR
    // ------------------------------------------------------------------------
    logic [`BHT_CNT_WIDTH-1:0]    bht [`BHT_ENTRIES];
    logic [`GHR_WIDTH-1:0]        ghr;

`ifndef DISABLE_BP_TAGE
    // ------------------------------------------------------------------------
    // TAGE: 4 张不同历史长度的 tagged predictor 表
    // table0: TAGE_HIST0
    // table1: TAGE_HIST1
    // table2: TAGE_HIST2
    // table3: TAGE_HIST3
    // ------------------------------------------------------------------------
    logic                          tage_valid  [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag    [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_CTR_WIDTH-1:0]    tage_ctr    [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_USEFUL_WIDTH-1:0] tage_useful [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];

    logic [`TAGE_IDX_WIDTH-1:0]    pc_tage_idx_base;
    logic [`TAGE_TAG_WIDTH-1:0]    pc_tage_tag_base;

    logic [`TAGE_IDX_WIDTH-1:0]    tage_idx0;
    logic [`TAGE_IDX_WIDTH-1:0]    tage_idx1;
    logic [`TAGE_IDX_WIDTH-1:0]    tage_idx2;
    logic [`TAGE_IDX_WIDTH-1:0]    tage_idx3;

    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag0;
    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag1;
    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag2;
    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag3;

    logic                          tage_hit0;
    logic                          tage_hit1;
    logic                          tage_hit2;
    logic                          tage_hit3;
    logic                          tage_hit_any;

    logic [1:0]                    tage_provider_sel;
    logic                          tage_provider_hit;
    logic                          tage_provider_pred;
    logic                          tage_provider_weak;
    logic                          tage_provider_useful_zero;
    logic                          tage_alt_pred;
    logic                          tage_pred_taken;
`endif

    // ------------------------------------------------------------------------
    // RAS
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_RAS
    logic [`INST_ADDR_WIDTH-1:0]  ras_stack [`RAS_DEPTH];
    logic [`RAS_PTR_WIDTH:0]      ras_count;
`endif

    // ------------------------------------------------------------------------
    // 预测路径信号
    // ------------------------------------------------------------------------
    logic [`BTB_IDX_WIDTH-1:0]    btb_ridx;
    logic [`BTB_TAG_WIDTH-1:0]    btb_rtag;
    logic                         btb_hit_way0;
    logic                         btb_hit_way1;
    logic                         btb_hit;
    logic                         btb_pred_way;

    logic [`BHT_IDX_WIDTH-1:0]    pc_bht_idx;
    logic [`BHT_IDX_WIDTH-1:0]    ghr_ext;
    logic [`BHT_IDX_WIDTH-1:0]    bht_ridx;
    logic [`BHT_CNT_WIDTH-1:0]    bht_rval;

`ifndef DISABLE_BP_RAS
    logic [`INST_ADDR_WIDTH-1:0]  ras_top;
`endif

    logic                         predict_taken_r;
    logic [`INST_ADDR_WIDTH-1:0]  predict_addr_r;

    // ------------------------------------------------------------------------
    // 更新路径信号
    // ------------------------------------------------------------------------
    logic                         update_valid_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_pc_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_target_q;
    logic [  `BP_KIND_WIDTH-1:0]  update_kind_q;
    logic                         real_taken_q;
    logic [`GHR_WIDTH-1:0]        update_ghr_q;

    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx_q;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag_q;
    logic [`BHT_IDX_WIDTH-1:0]    update_pc_idx_q;

    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag;
    logic [`BHT_IDX_WIDTH-1:0]    update_pc_idx;
    logic [`BHT_IDX_WIDTH-1:0]    update_bht_idx;

    logic                         update_hit_way0;
    logic                         update_hit_way1;
    logic                         update_way;

    logic [`BHT_CNT_WIDTH-1:0]    bht_wval;
    logic [`GHR_WIDTH-1:0]        ghr_next;

`ifndef DISABLE_BP_TAGE
    logic [`TAGE_IDX_WIDTH-1:0]    update_tage_idx_base;
    logic [`TAGE_TAG_WIDTH-1:0]    update_tage_tag_base;

    logic [`TAGE_IDX_WIDTH-1:0]    update_tage_idx0;
    logic [`TAGE_IDX_WIDTH-1:0]    update_tage_idx1;
    logic [`TAGE_IDX_WIDTH-1:0]    update_tage_idx2;
    logic [`TAGE_IDX_WIDTH-1:0]    update_tage_idx3;

    logic [`TAGE_TAG_WIDTH-1:0]    update_tage_tag0;
    logic [`TAGE_TAG_WIDTH-1:0]    update_tage_tag1;
    logic [`TAGE_TAG_WIDTH-1:0]    update_tage_tag2;
    logic [`TAGE_TAG_WIDTH-1:0]    update_tage_tag3;

    logic                          update_tage_hit0;
    logic                          update_tage_hit1;
    logic                          update_tage_hit2;
    logic                          update_tage_hit3;
    logic                          update_tage_hit_any;

    logic [1:0]                    update_tage_provider_sel;
    logic                          update_tage_provider_hit;
    logic                          update_tage_provider_pred;
    logic                          update_tage_provider_weak;
    logic                          update_tage_provider_useful_zero;
    logic                          update_tage_alt_pred;
    logic                          update_tage_pred_taken;

    logic                          update_tage_allow0;
    logic                          update_tage_allow1;
    logic                          update_tage_allow2;
    logic                          update_tage_allow3;

    logic                          tage_update_en;
    logic                          tage_mispred;

    logic                          tage_alloc0;
    logic                          tage_alloc1;
    logic                          tage_alloc2;
    logic                          tage_alloc3;
    logic                          tage_alloc_any;

    logic                          tage_decay0;
    logic                          tage_decay1;
    logic                          tage_decay2;
    logic                          tage_decay3;
`endif

    // ------------------------------------------------------------------------
    // TAGE 辅助函数
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_TAGE
    function automatic logic [`TAGE_IDX_WIDTH-1:0] fold_hist_idx;
        input logic [`GHR_WIDTH-1:0] hist;
        input int unsigned hist_len;
        integer k;
        begin
            fold_hist_idx = {`TAGE_IDX_WIDTH{1'b0}};
            for (k = 0; k < `GHR_WIDTH; k = k + 1) begin
                if (k < hist_len) begin
                    fold_hist_idx[k % `TAGE_IDX_WIDTH] =
                        fold_hist_idx[k % `TAGE_IDX_WIDTH] ^ hist[k];
                end
            end
        end
    endfunction

    function automatic logic [`TAGE_TAG_WIDTH-1:0] fold_hist_tag;
        input logic [`GHR_WIDTH-1:0] hist;
        input int unsigned hist_len;
        integer k;
        begin
            fold_hist_tag = {`TAGE_TAG_WIDTH{1'b0}};
            for (k = 0; k < `GHR_WIDTH; k = k + 1) begin
                if (k < hist_len) begin
                    fold_hist_tag[k % `TAGE_TAG_WIDTH] =
                        fold_hist_tag[k % `TAGE_TAG_WIDTH] ^ hist[k];
                end
            end
        end
    endfunction

    function automatic logic [`TAGE_CTR_WIDTH-1:0] tage_ctr_inc;
        input logic [`TAGE_CTR_WIDTH-1:0] val;
        begin
            if (val == TAGE_STRONG_TAKEN) begin
                tage_ctr_inc = val;
            end else begin
                tage_ctr_inc = val + 1'b1;
            end
        end
    endfunction

    function automatic logic [`TAGE_CTR_WIDTH-1:0] tage_ctr_dec;
        input logic [`TAGE_CTR_WIDTH-1:0] val;
        begin
            if (val == TAGE_STRONG_NOT_TAKEN) begin
                tage_ctr_dec = val;
            end else begin
                tage_ctr_dec = val - 1'b1;
            end
        end
    endfunction

    function automatic logic [`TAGE_USEFUL_WIDTH-1:0] tage_useful_inc;
        input logic [`TAGE_USEFUL_WIDTH-1:0] val;
        begin
            if (val == {`TAGE_USEFUL_WIDTH{1'b1}}) begin
                tage_useful_inc = val;
            end else begin
                tage_useful_inc = val + 1'b1;
            end
        end
    endfunction

    function automatic logic [`TAGE_USEFUL_WIDTH-1:0] tage_useful_dec;
        input logic [`TAGE_USEFUL_WIDTH-1:0] val;
        begin
            if (val == {`TAGE_USEFUL_WIDTH{1'b0}}) begin
                tage_useful_dec = val;
            end else begin
                tage_useful_dec = val - 1'b1;
            end
        end
    endfunction
`endif

    // ------------------------------------------------------------------------
    // 预测路径：BTB
    // ------------------------------------------------------------------------
    assign btb_ridx     = pc_i[`BTB_IDX_WIDTH+1:2];
    assign btb_rtag     = pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];

    assign btb_hit_way0 = btb_valid[0][btb_ridx] &&
                          (btb_tag[0][btb_ridx] == btb_rtag);
    assign btb_hit_way1 = btb_valid[1][btb_ridx] &&
                          (btb_tag[1][btb_ridx] == btb_rtag);

    assign btb_hit      = btb_hit_way0 || btb_hit_way1;
    assign btb_pred_way = btb_hit_way0 ? 1'b0 : 1'b1;

    // ------------------------------------------------------------------------
    // 预测路径：GShare
    // ------------------------------------------------------------------------
    assign pc_bht_idx = pc_i[`BHT_IDX_WIDTH+1:2];
    assign ghr_ext    = ghr[`BHT_IDX_WIDTH-1:0];
    assign bht_ridx   = pc_bht_idx ^ ghr_ext;
    assign bht_rval   = bht[bht_ridx];

    // ------------------------------------------------------------------------
    // 预测路径：TAGE
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_TAGE
    assign pc_tage_idx_base = pc_i[`TAGE_IDX_WIDTH+1:2];
    assign pc_tage_tag_base = pc_i[`TAGE_IDX_WIDTH + `TAGE_TAG_WIDTH + 1 :
                                   `TAGE_IDX_WIDTH + 2];

    assign tage_idx0 = pc_tage_idx_base ^ fold_hist_idx(ghr, `TAGE_HIST0);
    assign tage_idx1 = pc_tage_idx_base ^ fold_hist_idx(ghr, `TAGE_HIST1);
    assign tage_idx2 = pc_tage_idx_base ^ fold_hist_idx(ghr, `TAGE_HIST2);
    assign tage_idx3 = pc_tage_idx_base ^ fold_hist_idx(ghr, `TAGE_HIST3);

    assign tage_tag0 = pc_tage_tag_base ^ fold_hist_tag(ghr, `TAGE_HIST0);
    assign tage_tag1 = pc_tage_tag_base ^ fold_hist_tag(ghr, `TAGE_HIST1);
    assign tage_tag2 = pc_tage_tag_base ^ fold_hist_tag(ghr, `TAGE_HIST2);
    assign tage_tag3 = pc_tage_tag_base ^ fold_hist_tag(ghr, `TAGE_HIST3);

    assign tage_hit0 = tage_valid[0][tage_idx0] &&
                       (tage_tag[0][tage_idx0] == tage_tag0);
    assign tage_hit1 = tage_valid[1][tage_idx1] &&
                       (tage_tag[1][tage_idx1] == tage_tag1);
    assign tage_hit2 = tage_valid[2][tage_idx2] &&
                       (tage_tag[2][tage_idx2] == tage_tag2);
    assign tage_hit3 = tage_valid[3][tage_idx3] &&
                       (tage_tag[3][tage_idx3] == tage_tag3);

    assign tage_hit_any      = tage_hit0 | tage_hit1 | tage_hit2 | tage_hit3;
    assign tage_provider_hit = tage_hit_any;

    // 选择最长历史命中的 provider
    assign tage_provider_sel = tage_hit3 ? 2'd3 :
                               tage_hit2 ? 2'd2 :
                               tage_hit1 ? 2'd1 :
                                           2'd0;

    assign tage_provider_pred =
        tage_hit3 ? tage_ctr[3][tage_idx3][`TAGE_CTR_WIDTH-1] :
        tage_hit2 ? tage_ctr[2][tage_idx2][`TAGE_CTR_WIDTH-1] :
        tage_hit1 ? tage_ctr[1][tage_idx1][`TAGE_CTR_WIDTH-1] :
                    tage_ctr[0][tage_idx0][`TAGE_CTR_WIDTH-1];

    assign tage_provider_weak =
        tage_hit3 ? ((tage_ctr[3][tage_idx3] == TAGE_WEAK_TAKEN) ||
                     (tage_ctr[3][tage_idx3] == TAGE_WEAK_NOT_TAKEN)) :
        tage_hit2 ? ((tage_ctr[2][tage_idx2] == TAGE_WEAK_TAKEN) ||
                     (tage_ctr[2][tage_idx2] == TAGE_WEAK_NOT_TAKEN)) :
        tage_hit1 ? ((tage_ctr[1][tage_idx1] == TAGE_WEAK_TAKEN) ||
                     (tage_ctr[1][tage_idx1] == TAGE_WEAK_NOT_TAKEN)) :
                    ((tage_ctr[0][tage_idx0] == TAGE_WEAK_TAKEN) ||
                     (tage_ctr[0][tage_idx0] == TAGE_WEAK_NOT_TAKEN));

    assign tage_provider_useful_zero =
        tage_hit3 ? (tage_useful[3][tage_idx3] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
        tage_hit2 ? (tage_useful[2][tage_idx2] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
        tage_hit1 ? (tage_useful[1][tage_idx1] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
                    (tage_useful[0][tage_idx0] == {`TAGE_USEFUL_WIDTH{1'b0}});

    // alternate predictor：provider 的下一级命中表，否则回退到 GShare
    assign tage_alt_pred =
        tage_hit3 ?
            (tage_hit2 ? tage_ctr[2][tage_idx2][`TAGE_CTR_WIDTH-1] :
             tage_hit1 ? tage_ctr[1][tage_idx1][`TAGE_CTR_WIDTH-1] :
             tage_hit0 ? tage_ctr[0][tage_idx0][`TAGE_CTR_WIDTH-1] :
                         bht_rval[`BHT_CNT_WIDTH-1]) :
        tage_hit2 ?
            (tage_hit1 ? tage_ctr[1][tage_idx1][`TAGE_CTR_WIDTH-1] :
             tage_hit0 ? tage_ctr[0][tage_idx0][`TAGE_CTR_WIDTH-1] :
                         bht_rval[`BHT_CNT_WIDTH-1]) :
        tage_hit1 ?
            (tage_hit0 ? tage_ctr[0][tage_idx0][`TAGE_CTR_WIDTH-1] :
                         bht_rval[`BHT_CNT_WIDTH-1]) :
        bht_rval[`BHT_CNT_WIDTH-1];

    assign tage_pred_taken = tage_provider_hit
        ? ((tage_provider_weak && tage_provider_useful_zero)
            ? tage_alt_pred
            : tage_provider_pred)
        : bht_rval[`BHT_CNT_WIDTH-1];
`endif

    // ------------------------------------------------------------------------
    // 预测路径：RAS
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_RAS
    assign ras_top = (ras_count == 0)
        ? (pc_i + 32'd4)
        : ras_stack[ras_count - 1'b1];
`endif

    // ------------------------------------------------------------------------
    // 最终预测输出
    // ------------------------------------------------------------------------
    always_comb begin
        predict_taken_r = 1'b0;
        predict_addr_r  = pc_i + 32'd4;

        if (btb_hit) begin
            case (btb_kind[btb_pred_way][btb_ridx])
                BPKIND_BRANCH: begin
`ifdef DISABLE_BP_TAGE
                    predict_taken_r = bht_rval[`BHT_CNT_WIDTH-1];
`else
                    predict_taken_r = tage_pred_taken;
`endif
                    if (predict_taken_r) begin
                        predict_addr_r = btb_target[btb_pred_way][btb_ridx];
                    end
                end

                BPKIND_JAL,
                BPKIND_CALL,
                BPKIND_INDIRECT: begin
                    predict_taken_r = 1'b1;
                    predict_addr_r  = btb_target[btb_pred_way][btb_ridx];
                end

                BPKIND_RET: begin
                    predict_taken_r = 1'b1;
`ifdef DISABLE_BP_RAS
                    predict_addr_r  = btb_target[btb_pred_way][btb_ridx];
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
    // 更新路径：BTB / BHT / GHR 组合逻辑
    // ------------------------------------------------------------------------
    assign update_btb_idx = update_btb_idx_q;
    assign update_btb_tag = update_btb_tag_q;
    assign update_pc_idx  = update_pc_idx_q;

    assign update_bht_idx = update_pc_idx ^ update_ghr_q[`BHT_IDX_WIDTH-1:0];

    assign update_hit_way0 = btb_valid[0][update_btb_idx] &&
                             (btb_tag[0][update_btb_idx] == update_btb_tag);
    assign update_hit_way1 = btb_valid[1][update_btb_idx] &&
                             (btb_tag[1][update_btb_idx] == update_btb_tag);

    assign update_way = update_hit_way0 ? 1'b0 :
                        update_hit_way1 ? 1'b1 :
                        btb_lru[update_btb_idx];

    assign bht_wval = (update_valid_q && (update_kind_q == BPKIND_BRANCH))
        ? (real_taken_q
            ? ((bht[update_bht_idx] == STRONG_TAKEN)
                ? bht[update_bht_idx]
                : (bht[update_bht_idx] + 1'b1))
            : ((bht[update_bht_idx] == STRONG_NOT_TAKEN)
                ? bht[update_bht_idx]
                : (bht[update_bht_idx] - 1'b1)))
        : bht[update_bht_idx];

    assign ghr_next = (update_valid_q && (update_kind_q != BPKIND_INVALID))
        ? {ghr[`GHR_WIDTH-2:0], real_taken_q}
        : ghr;

    // ------------------------------------------------------------------------
    // 更新路径：TAGE 组合逻辑
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_TAGE
    assign update_tage_idx_base = update_pc_q[`TAGE_IDX_WIDTH+1:2];
    assign update_tage_tag_base = update_pc_q[`TAGE_IDX_WIDTH + `TAGE_TAG_WIDTH + 1 :
                                              `TAGE_IDX_WIDTH + 2];

    assign update_tage_idx0 = update_tage_idx_base ^
                              fold_hist_idx(update_ghr_q, `TAGE_HIST0);
    assign update_tage_idx1 = update_tage_idx_base ^
                              fold_hist_idx(update_ghr_q, `TAGE_HIST1);
    assign update_tage_idx2 = update_tage_idx_base ^
                              fold_hist_idx(update_ghr_q, `TAGE_HIST2);
    assign update_tage_idx3 = update_tage_idx_base ^
                              fold_hist_idx(update_ghr_q, `TAGE_HIST3);

    assign update_tage_tag0 = update_tage_tag_base ^
                              fold_hist_tag(update_ghr_q, `TAGE_HIST0);
    assign update_tage_tag1 = update_tage_tag_base ^
                              fold_hist_tag(update_ghr_q, `TAGE_HIST1);
    assign update_tage_tag2 = update_tage_tag_base ^
                              fold_hist_tag(update_ghr_q, `TAGE_HIST2);
    assign update_tage_tag3 = update_tage_tag_base ^
                              fold_hist_tag(update_ghr_q, `TAGE_HIST3);

    assign update_tage_hit0 = tage_valid[0][update_tage_idx0] &&
                              (tage_tag[0][update_tage_idx0] == update_tage_tag0);
    assign update_tage_hit1 = tage_valid[1][update_tage_idx1] &&
                              (tage_tag[1][update_tage_idx1] == update_tage_tag1);
    assign update_tage_hit2 = tage_valid[2][update_tage_idx2] &&
                              (tage_tag[2][update_tage_idx2] == update_tage_tag2);
    assign update_tage_hit3 = tage_valid[3][update_tage_idx3] &&
                              (tage_tag[3][update_tage_idx3] == update_tage_tag3);

    assign update_tage_hit_any      = update_tage_hit0 | update_tage_hit1 |
                                      update_tage_hit2 | update_tage_hit3;
    assign update_tage_provider_hit = update_tage_hit_any;

    assign update_tage_provider_sel = update_tage_hit3 ? 2'd3 :
                                      update_tage_hit2 ? 2'd2 :
                                      update_tage_hit1 ? 2'd1 :
                                                         2'd0;

    assign update_tage_provider_pred =
        update_tage_hit3 ? tage_ctr[3][update_tage_idx3][`TAGE_CTR_WIDTH-1] :
        update_tage_hit2 ? tage_ctr[2][update_tage_idx2][`TAGE_CTR_WIDTH-1] :
        update_tage_hit1 ? tage_ctr[1][update_tage_idx1][`TAGE_CTR_WIDTH-1] :
                           tage_ctr[0][update_tage_idx0][`TAGE_CTR_WIDTH-1];

    assign update_tage_provider_weak =
        update_tage_hit3 ? ((tage_ctr[3][update_tage_idx3] == TAGE_WEAK_TAKEN) ||
                            (tage_ctr[3][update_tage_idx3] == TAGE_WEAK_NOT_TAKEN)) :
        update_tage_hit2 ? ((tage_ctr[2][update_tage_idx2] == TAGE_WEAK_TAKEN) ||
                            (tage_ctr[2][update_tage_idx2] == TAGE_WEAK_NOT_TAKEN)) :
        update_tage_hit1 ? ((tage_ctr[1][update_tage_idx1] == TAGE_WEAK_TAKEN) ||
                            (tage_ctr[1][update_tage_idx1] == TAGE_WEAK_NOT_TAKEN)) :
                           ((tage_ctr[0][update_tage_idx0] == TAGE_WEAK_TAKEN) ||
                            (tage_ctr[0][update_tage_idx0] == TAGE_WEAK_NOT_TAKEN));

    assign update_tage_provider_useful_zero =
        update_tage_hit3 ? (tage_useful[3][update_tage_idx3] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
        update_tage_hit2 ? (tage_useful[2][update_tage_idx2] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
        update_tage_hit1 ? (tage_useful[1][update_tage_idx1] == {`TAGE_USEFUL_WIDTH{1'b0}}) :
                           (tage_useful[0][update_tage_idx0] == {`TAGE_USEFUL_WIDTH{1'b0}});

    assign update_tage_alt_pred =
        update_tage_hit3 ?
            (update_tage_hit2 ? tage_ctr[2][update_tage_idx2][`TAGE_CTR_WIDTH-1] :
             update_tage_hit1 ? tage_ctr[1][update_tage_idx1][`TAGE_CTR_WIDTH-1] :
             update_tage_hit0 ? tage_ctr[0][update_tage_idx0][`TAGE_CTR_WIDTH-1] :
                                bht[update_bht_idx][`BHT_CNT_WIDTH-1]) :
        update_tage_hit2 ?
            (update_tage_hit1 ? tage_ctr[1][update_tage_idx1][`TAGE_CTR_WIDTH-1] :
             update_tage_hit0 ? tage_ctr[0][update_tage_idx0][`TAGE_CTR_WIDTH-1] :
                                bht[update_bht_idx][`BHT_CNT_WIDTH-1]) :
        update_tage_hit1 ?
            (update_tage_hit0 ? tage_ctr[0][update_tage_idx0][`TAGE_CTR_WIDTH-1] :
                                bht[update_bht_idx][`BHT_CNT_WIDTH-1]) :
        bht[update_bht_idx][`BHT_CNT_WIDTH-1];

    assign update_tage_pred_taken = update_tage_provider_hit
        ? ((update_tage_provider_weak && update_tage_provider_useful_zero)
            ? update_tage_alt_pred
            : update_tage_provider_pred)
        : bht[update_bht_idx][`BHT_CNT_WIDTH-1];

    // 预测失败时，只允许在比当前 provider 更长历史的表中分配
    assign update_tage_allow3 = (!update_tage_provider_hit) ||
                                (update_tage_provider_sel < 2'd3);
    assign update_tage_allow2 = (!update_tage_provider_hit) ||
                                (update_tage_provider_sel < 2'd2);
    assign update_tage_allow1 = (!update_tage_provider_hit) ||
                                (update_tage_provider_sel < 2'd1);
    assign update_tage_allow0 = !update_tage_provider_hit;

    assign tage_update_en = update_valid_q && (update_kind_q == BPKIND_BRANCH);
    assign tage_mispred   = tage_update_en && (update_tage_pred_taken != real_taken_q);

    // 分配优先级：更长历史优先
    assign tage_alloc3 = tage_mispred &&
                         update_tage_allow3 &&
                         !update_tage_hit3 &&
                         (!tage_valid[3][update_tage_idx3] ||
                          (tage_useful[3][update_tage_idx3] == {`TAGE_USEFUL_WIDTH{1'b0}}));

    assign tage_alloc2 = tage_mispred &&
                         !tage_alloc3 &&
                         update_tage_allow2 &&
                         !update_tage_hit2 &&
                         (!tage_valid[2][update_tage_idx2] ||
                          (tage_useful[2][update_tage_idx2] == {`TAGE_USEFUL_WIDTH{1'b0}}));

    assign tage_alloc1 = tage_mispred &&
                         !tage_alloc3 &&
                         !tage_alloc2 &&
                         update_tage_allow1 &&
                         !update_tage_hit1 &&
                         (!tage_valid[1][update_tage_idx1] ||
                          (tage_useful[1][update_tage_idx1] == {`TAGE_USEFUL_WIDTH{1'b0}}));

    assign tage_alloc0 = tage_mispred &&
                         !tage_alloc3 &&
                         !tage_alloc2 &&
                         !tage_alloc1 &&
                         update_tage_allow0 &&
                         !update_tage_hit0 &&
                         (!tage_valid[0][update_tage_idx0] ||
                          (tage_useful[0][update_tage_idx0] == {`TAGE_USEFUL_WIDTH{1'b0}}));

    assign tage_alloc_any = tage_alloc0 | tage_alloc1 | tage_alloc2 | tage_alloc3;

    assign tage_decay3 = tage_mispred &&
                         !tage_alloc_any &&
                         update_tage_allow3 &&
                         !update_tage_hit3 &&
                         (tage_useful[3][update_tage_idx3] != {`TAGE_USEFUL_WIDTH{1'b0}});

    assign tage_decay2 = tage_mispred &&
                         !tage_alloc_any &&
                         update_tage_allow2 &&
                         !update_tage_hit2 &&
                         (tage_useful[2][update_tage_idx2] != {`TAGE_USEFUL_WIDTH{1'b0}});

    assign tage_decay1 = tage_mispred &&
                         !tage_alloc_any &&
                         update_tage_allow1 &&
                         !update_tage_hit1 &&
                         (tage_useful[1][update_tage_idx1] != {`TAGE_USEFUL_WIDTH{1'b0}});

    assign tage_decay0 = tage_mispred &&
                         !tage_alloc_any &&
                         update_tage_allow0 &&
                         !update_tage_hit0 &&
                         (tage_useful[0][update_tage_idx0] != {`TAGE_USEFUL_WIDTH{1'b0}});
`endif

    // ------------------------------------------------------------------------
    // BHT
    // ------------------------------------------------------------------------
    genvar g_bht;
    generate
        for (g_bht = 0; g_bht < `BHT_ENTRIES; g_bht = g_bht + 1) begin : GEN_BHT
            localparam logic [`BHT_IDX_WIDTH-1:0] BHT_IDX = g_bht;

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
    // BTB entries
    // ------------------------------------------------------------------------
    genvar g_way;
    genvar g_set;
    generate
        for (g_way = 0; g_way < `BTB_WAYS; g_way = g_way + 1) begin : GEN_BTB_WAY
            for (g_set = 0; g_set < `BTB_SETS; g_set = g_set + 1) begin : GEN_BTB_SET
                localparam logic [`BTB_IDX_WIDTH-1:0] BTB_SET_IDX = g_set;
                localparam logic                      BTB_WAY_IDX = (g_way != 0);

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
            localparam logic [`BTB_IDX_WIDTH-1:0] BTB_LRU_IDX = g_lru;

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

`ifndef DISABLE_BP_TAGE
    // ------------------------------------------------------------------------
    // TAGE table 0：短历史表
    // ------------------------------------------------------------------------
    genvar g_tage0;
    generate
        for (g_tage0 = 0; g_tage0 < `TAGE_TABLE_ENTRIES; g_tage0 = g_tage0 + 1) begin : GEN_TAGE0
            localparam logic [`TAGE_IDX_WIDTH-1:0] TAGE_IDX = g_tage0;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_valid[0][g_tage0]  <= 1'b0;
                    tage_tag[0][g_tage0]    <= {`TAGE_TAG_WIDTH{1'b0}};
                    tage_ctr[0][g_tage0]    <= TAGE_WEAK_NOT_TAKEN;
                    tage_useful[0][g_tage0] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                end else if (tage_update_en) begin
                    if (update_tage_provider_hit &&
                        (update_tage_provider_sel == 2'd0) &&
                        (update_tage_idx0 == TAGE_IDX)) begin

                        tage_ctr[0][g_tage0] <= real_taken_q
                            ? tage_ctr_inc(tage_ctr[0][g_tage0])
                            : tage_ctr_dec(tage_ctr[0][g_tage0]);

                        if (update_tage_provider_pred != update_tage_alt_pred) begin
                            tage_useful[0][g_tage0] <=
                                (update_tage_provider_pred == real_taken_q)
                                ? tage_useful_inc(tage_useful[0][g_tage0])
                                : tage_useful_dec(tage_useful[0][g_tage0]);
                        end
                    end

                    if (tage_alloc0 && (update_tage_idx0 == TAGE_IDX)) begin
                        tage_valid[0][g_tage0]  <= 1'b1;
                        tage_tag[0][g_tage0]    <= update_tage_tag0;
                        tage_ctr[0][g_tage0]    <= real_taken_q ? TAGE_WEAK_TAKEN : TAGE_WEAK_NOT_TAKEN;
                        tage_useful[0][g_tage0] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                    end else if (tage_decay0 && (update_tage_idx0 == TAGE_IDX)) begin
                        tage_useful[0][g_tage0] <= tage_useful_dec(tage_useful[0][g_tage0]);
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // TAGE table 1
    // ------------------------------------------------------------------------
    genvar g_tage1;
    generate
        for (g_tage1 = 0; g_tage1 < `TAGE_TABLE_ENTRIES; g_tage1 = g_tage1 + 1) begin : GEN_TAGE1
            localparam logic [`TAGE_IDX_WIDTH-1:0] TAGE_IDX = g_tage1;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_valid[1][g_tage1]  <= 1'b0;
                    tage_tag[1][g_tage1]    <= {`TAGE_TAG_WIDTH{1'b0}};
                    tage_ctr[1][g_tage1]    <= TAGE_WEAK_NOT_TAKEN;
                    tage_useful[1][g_tage1] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                end else if (tage_update_en) begin
                    if (update_tage_provider_hit &&
                        (update_tage_provider_sel == 2'd1) &&
                        (update_tage_idx1 == TAGE_IDX)) begin

                        tage_ctr[1][g_tage1] <= real_taken_q
                            ? tage_ctr_inc(tage_ctr[1][g_tage1])
                            : tage_ctr_dec(tage_ctr[1][g_tage1]);

                        if (update_tage_provider_pred != update_tage_alt_pred) begin
                            tage_useful[1][g_tage1] <=
                                (update_tage_provider_pred == real_taken_q)
                                ? tage_useful_inc(tage_useful[1][g_tage1])
                                : tage_useful_dec(tage_useful[1][g_tage1]);
                        end
                    end

                    if (tage_alloc1 && (update_tage_idx1 == TAGE_IDX)) begin
                        tage_valid[1][g_tage1]  <= 1'b1;
                        tage_tag[1][g_tage1]    <= update_tage_tag1;
                        tage_ctr[1][g_tage1]    <= real_taken_q ? TAGE_WEAK_TAKEN : TAGE_WEAK_NOT_TAKEN;
                        tage_useful[1][g_tage1] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                    end else if (tage_decay1 && (update_tage_idx1 == TAGE_IDX)) begin
                        tage_useful[1][g_tage1] <= tage_useful_dec(tage_useful[1][g_tage1]);
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // TAGE table 2
    // ------------------------------------------------------------------------
    genvar g_tage2;
    generate
        for (g_tage2 = 0; g_tage2 < `TAGE_TABLE_ENTRIES; g_tage2 = g_tage2 + 1) begin : GEN_TAGE2
            localparam logic [`TAGE_IDX_WIDTH-1:0] TAGE_IDX = g_tage2;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_valid[2][g_tage2]  <= 1'b0;
                    tage_tag[2][g_tage2]    <= {`TAGE_TAG_WIDTH{1'b0}};
                    tage_ctr[2][g_tage2]    <= TAGE_WEAK_NOT_TAKEN;
                    tage_useful[2][g_tage2] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                end else if (tage_update_en) begin
                    if (update_tage_provider_hit &&
                        (update_tage_provider_sel == 2'd2) &&
                        (update_tage_idx2 == TAGE_IDX)) begin

                        tage_ctr[2][g_tage2] <= real_taken_q
                            ? tage_ctr_inc(tage_ctr[2][g_tage2])
                            : tage_ctr_dec(tage_ctr[2][g_tage2]);

                        if (update_tage_provider_pred != update_tage_alt_pred) begin
                            tage_useful[2][g_tage2] <=
                                (update_tage_provider_pred == real_taken_q)
                                ? tage_useful_inc(tage_useful[2][g_tage2])
                                : tage_useful_dec(tage_useful[2][g_tage2]);
                        end
                    end

                    if (tage_alloc2 && (update_tage_idx2 == TAGE_IDX)) begin
                        tage_valid[2][g_tage2]  <= 1'b1;
                        tage_tag[2][g_tage2]    <= update_tage_tag2;
                        tage_ctr[2][g_tage2]    <= real_taken_q ? TAGE_WEAK_TAKEN : TAGE_WEAK_NOT_TAKEN;
                        tage_useful[2][g_tage2] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                    end else if (tage_decay2 && (update_tage_idx2 == TAGE_IDX)) begin
                        tage_useful[2][g_tage2] <= tage_useful_dec(tage_useful[2][g_tage2]);
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // TAGE table 3：最长历史表
    // ------------------------------------------------------------------------
    genvar g_tage3;
    generate
        for (g_tage3 = 0; g_tage3 < `TAGE_TABLE_ENTRIES; g_tage3 = g_tage3 + 1) begin : GEN_TAGE3
            localparam logic [`TAGE_IDX_WIDTH-1:0] TAGE_IDX = g_tage3;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_valid[3][g_tage3]  <= 1'b0;
                    tage_tag[3][g_tage3]    <= {`TAGE_TAG_WIDTH{1'b0}};
                    tage_ctr[3][g_tage3]    <= TAGE_WEAK_NOT_TAKEN;
                    tage_useful[3][g_tage3] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                end else if (tage_update_en) begin
                    if (update_tage_provider_hit &&
                        (update_tage_provider_sel == 2'd3) &&
                        (update_tage_idx3 == TAGE_IDX)) begin

                        tage_ctr[3][g_tage3] <= real_taken_q
                            ? tage_ctr_inc(tage_ctr[3][g_tage3])
                            : tage_ctr_dec(tage_ctr[3][g_tage3]);

                        if (update_tage_provider_pred != update_tage_alt_pred) begin
                            tage_useful[3][g_tage3] <=
                                (update_tage_provider_pred == real_taken_q)
                                ? tage_useful_inc(tage_useful[3][g_tage3])
                                : tage_useful_dec(tage_useful[3][g_tage3]);
                        end
                    end

                    if (tage_alloc3 && (update_tage_idx3 == TAGE_IDX)) begin
                        tage_valid[3][g_tage3]  <= 1'b1;
                        tage_tag[3][g_tage3]    <= update_tage_tag3;
                        tage_ctr[3][g_tage3]    <= real_taken_q ? TAGE_WEAK_TAKEN : TAGE_WEAK_NOT_TAKEN;
                        tage_useful[3][g_tage3] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                    end else if (tage_decay3 && (update_tage_idx3 == TAGE_IDX)) begin
                        tage_useful[3][g_tage3] <= tage_useful_dec(tage_useful[3][g_tage3]);
                    end
                end
            end
        end
    endgenerate
`endif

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
            localparam logic [`RAS_PTR_WIDTH:0] RAS_IDX = g_ras;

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