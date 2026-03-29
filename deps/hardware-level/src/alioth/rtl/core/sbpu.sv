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

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // 当前 PC
    input wire                        pc_valid_i,     // 当前PC是否有效

    output wire                        branch_taken_o,   // 预测是否跳
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,    // 预测目标
    output wire                        is_pred_branch_o, // 本条是否为预测分支

    // -------- EXU -> predictor 回写接口 --------
    input wire                        update_valid_i,   // 需更新?
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,      // 被更新 PC
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,  // 实际目标
    input wire [  `BP_KIND_WIDTH-1:0] update_kind_i,    // 实际类型
    input wire                        real_taken_i      // 实际结果
);

    typedef enum logic [`BHT_CNT_WIDTH-1:0] {
        STRONG_NOT_TAKEN = 2'b00,
        WEAK_NOT_TAKEN   = 2'b01,
        WEAK_TAKEN       = 2'b10,
        STRONG_TAKEN     = 2'b11
    } bht_cnt_t;

    logic                         btb_valid [`BTB_ENTRIES];
    logic [`BTB_TAG_WIDTH-1:0]    btb_tag   [`BTB_ENTRIES];
    logic [  `BP_KIND_WIDTH-1:0]  btb_kind  [`BTB_ENTRIES];
    logic [`INST_ADDR_WIDTH-1:0]  btb_target [`BTB_ENTRIES];

    logic [`BHT_CNT_WIDTH-1:0]    bht [`BHT_ENTRIES];
    logic [`GHR_WIDTH-1:0]        ghr;

    logic [`INST_ADDR_WIDTH-1:0]  ras_stack [`RAS_DEPTH];
    logic [`RAS_PTR_WIDTH:0]      ras_count;

    logic [`BTB_IDX_WIDTH-1:0] btb_ridx;
    logic [`BTB_TAG_WIDTH-1:0] btb_rtag;
    logic                      btb_hit;
    logic [`BHT_IDX_WIDTH-1:0] pc_bht_idx;
    logic [`BHT_IDX_WIDTH-1:0] ghr_ext;
    logic [`BHT_IDX_WIDTH-1:0] bht_ridx;
    logic [`BHT_CNT_WIDTH-1:0] bht_rval;
    logic [`INST_ADDR_WIDTH-1:0] ras_top;

    logic predict_taken_r;
    logic [`INST_ADDR_WIDTH-1:0] predict_addr_r;

    logic [`BTB_IDX_WIDTH-1:0] update_btb_idx;
    logic [`BTB_TAG_WIDTH-1:0] update_btb_tag;
    logic [`BHT_IDX_WIDTH-1:0] update_pc_idx;
    logic [`BHT_IDX_WIDTH-1:0] update_ghr_ext;
    logic [`BHT_IDX_WIDTH-1:0] update_bht_idx;

    logic [`BHT_CNT_WIDTH-1:0] bht_wval;
    logic [`GHR_WIDTH-1:0] ghr_next;
    logic ras_push;
    logic ras_pop;

    assign btb_ridx = pc_i[`BTB_IDX_WIDTH+1:2];
    assign btb_rtag = pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
    assign btb_hit  = btb_valid[btb_ridx] && (btb_tag[btb_ridx] == btb_rtag);

    assign pc_bht_idx = pc_i[`BHT_IDX_WIDTH+1:2];
    assign ghr_ext    = ghr;
    assign bht_ridx   = pc_bht_idx ^ ghr_ext;
    assign bht_rval   = bht[bht_ridx];
    assign ras_top    = (ras_count == 0)
        ? (pc_i + 32'd4)
        : ras_stack[ras_count - 1'b1];

    always_comb begin
        predict_taken_r = 1'b0;
        predict_addr_r  = pc_i + 32'd4;

        if (btb_hit) begin
            case (btb_kind[btb_ridx])
                BPKIND_BRANCH: begin
                    predict_taken_r = bht_rval[`BHT_CNT_WIDTH-1];
                    if (predict_taken_r) begin
                        predict_addr_r = btb_target[btb_ridx];
                    end
                end
                BPKIND_JAL,
                BPKIND_CALL,
                BPKIND_INDIRECT: begin
                    predict_taken_r = 1'b1;
                    predict_addr_r  = btb_target[btb_ridx];
                end
                BPKIND_RET: begin
                    predict_taken_r = 1'b1;
                    predict_addr_r  = ras_top;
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

    assign update_btb_idx = update_pc_i[`BTB_IDX_WIDTH+1:2];
    assign update_btb_tag = update_pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
    assign update_pc_idx  = update_pc_i[`BHT_IDX_WIDTH+1:2];
    assign update_ghr_ext  = ghr;
    assign update_bht_idx  = update_pc_idx ^ update_ghr_ext;

    always_comb begin
        bht_wval = bht[update_bht_idx];
        ghr_next = ghr;
        ras_push = 1'b0;
        ras_pop  = 1'b0;

        if (update_valid_i) begin
            if (update_kind_i != BPKIND_INVALID) begin
                ghr_next = {ghr[`GHR_WIDTH-2:0], real_taken_i};

                case (update_kind_i)
                    BPKIND_BRANCH: begin
                        if (real_taken_i) begin
                            case (bht[update_bht_idx])
                                STRONG_NOT_TAKEN: bht_wval = WEAK_NOT_TAKEN;
                                WEAK_NOT_TAKEN:   bht_wval = WEAK_TAKEN;
                                WEAK_TAKEN:       bht_wval = STRONG_TAKEN;
                                default:          bht_wval = STRONG_TAKEN;
                            endcase
                        end else begin
                            case (bht[update_bht_idx])
                                STRONG_TAKEN:    bht_wval = WEAK_TAKEN;
                                WEAK_TAKEN:      bht_wval = WEAK_NOT_TAKEN;
                                WEAK_NOT_TAKEN:   bht_wval = STRONG_NOT_TAKEN;
                                default:         bht_wval = STRONG_NOT_TAKEN;
                            endcase
                        end
                    end
                    BPKIND_CALL: begin
                        ras_push = 1'b1;
                    end
                    BPKIND_RET: begin
                        ras_pop = 1'b1;
                    end
                    default: begin
                        // JAL / INDIRECT only update BTB and GHR
                    end
                endcase
            end
        end
    end

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < `BHT_ENTRIES; i = i + 1) begin
                bht[i] = WEAK_NOT_TAKEN;
            end
            for (i = 0; i < `BTB_ENTRIES; i = i + 1) begin
                btb_valid[i]  = 1'b0;
                btb_tag[i]    = {`BTB_TAG_WIDTH{1'b0}};
                btb_kind[i]   = BPKIND_BRANCH;
                btb_target[i] = {`INST_ADDR_WIDTH{1'b0}};
            end
            for (i = 0; i < `RAS_DEPTH; i = i + 1) begin
                ras_stack[i] = {`INST_ADDR_WIDTH{1'b0}};
            end
            ghr      <= {`GHR_WIDTH{1'b0}};
            ras_count <= {(`RAS_PTR_WIDTH+1){1'b0}};
        end else if (update_valid_i) begin
            if (update_kind_i == BPKIND_INVALID) begin
                btb_valid[update_btb_idx] <= 1'b0;
            end else begin
                btb_valid[update_btb_idx]  <= 1'b1;
                btb_tag[update_btb_idx]    <= update_btb_tag;
                btb_kind[update_btb_idx]   <= update_kind_i;
                btb_target[update_btb_idx] <= update_target_i;

                if (update_kind_i == BPKIND_BRANCH) begin
                    bht[update_bht_idx] <= bht_wval;
                end

                ghr <= ghr_next;

                if (ras_push && (ras_count < `RAS_DEPTH)) begin
                    ras_stack[ras_count] <= update_pc_i + 32'd4;
                    ras_count <= ras_count + 1'b1;
                end else if (ras_pop && (ras_count != 0)) begin
                    ras_count <= ras_count - 1'b1;
                end
            end
        end
    end

endmodule
