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

module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire                        inst_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        any_stall_i,

    input wire                        update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,
    input wire [`BP_KIND_WIDTH-1:0]   update_kind_i,
    input wire                        real_taken_i,
    input wire [`BP_GHR_WIDTH-1:0]    update_ghr_i,

    output wire                       branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                       pred_taken_o,
    output wire [`BP_GHR_WIDTH-1:0]   pred_ghr_o,
    output wire                       is_pred_branch_o
);
    wire [6:0]  opcode = inst_i[6:0];
    wire [2:0]  funct3 = inst_i[14:12];
    wire [4:0]  rd     = inst_i[11:7];
    wire [4:0]  rs1    = inst_i[19:15];
    wire [11:0] imm12  = inst_i[31:20];

    wire inst_type_branch = (opcode == `INST_TYPE_B);
    wire inst_jal         = (opcode == `INST_JAL);
    wire inst_jalr        = (opcode == `INST_JALR);

    wire [`INST_ADDR_WIDTH-1:0] inst_b_type_imm = {
        {(`INST_ADDR_WIDTH-12){inst_i[31]}},
        inst_i[7], inst_i[30:25], inst_i[11:8], 1'b0
    };
    wire [`INST_ADDR_WIDTH-1:0] inst_j_type_imm = {
        {(`INST_ADDR_WIDTH-20){inst_i[31]}},
        inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0
    };

    wire rd_is_link  = (rd == 5'd1) || (rd == 5'd5);
    wire rs1_is_link = (rs1 == 5'd1) || (rs1 == 5'd5);
    wire inst_ret    = inst_jalr && (funct3 == 3'b000) && (rd == `ZeroReg) &&
                       rs1_is_link && (imm12 == 12'b0);

`ifdef ALKAID_DYNAMIC_BP
    localparam int BTB_WAYS = `BP_BTB_WAYS;
    localparam int BTB_SETS = `BP_BTB_SETS;
    localparam int BHT_ENTRIES = `BP_BHT_ENTRIES;
    localparam int GHR_WIDTH = `BP_GHR_WIDTH;
    localparam int RAS_DEPTH = `BP_RAS_DEPTH;
    localparam int RAS_ENABLE = `BP_RAS_ENABLE;
    localparam int BTB_IDX_W = $clog2(BTB_SETS);
    localparam int BTB_TAG_W = (`INST_ADDR_WIDTH - BTB_IDX_W - 2);
    localparam int BTB_WAY_W = (BTB_WAYS <= 1) ? 1 : $clog2(BTB_WAYS);
    localparam int BHT_IDX_W = $clog2(BHT_ENTRIES);
    localparam int RAS_COUNT_W = $clog2(RAS_DEPTH + 1);

    logic                        btb_valid [0:BTB_WAYS-1][0:BTB_SETS-1];
    logic [BTB_TAG_W-1:0]        btb_tag   [0:BTB_WAYS-1][0:BTB_SETS-1];
    logic [`BP_KIND_WIDTH-1:0]   btb_kind  [0:BTB_WAYS-1][0:BTB_SETS-1];
    logic [`INST_ADDR_WIDTH-1:0] btb_target[0:BTB_WAYS-1][0:BTB_SETS-1];
    logic [BTB_WAY_W-1:0]        btb_replace_way[0:BTB_SETS-1];

    logic [1:0]                  bht_counter[0:BHT_ENTRIES-1];
    logic [GHR_WIDTH-1:0]        ghr;

    logic [`INST_ADDR_WIDTH-1:0] ras_stack[0:RAS_DEPTH-1];
    logic [RAS_COUNT_W-1:0]      ras_count;

    wire [BTB_IDX_W-1:0] pc_btb_idx = pc_i[BTB_IDX_W+1:2];
    wire [BTB_TAG_W-1:0] pc_btb_tag = pc_i[`INST_ADDR_WIDTH-1:BTB_IDX_W+2];
    logic                btb_hit;
    logic [BTB_WAY_W-1:0] btb_hit_way;

    wire [BHT_IDX_W-1:0] pc_bht_idx = pc_i[BHT_IDX_W+1:2];
    logic [BHT_IDX_W-1:0] ghr_fold;
    wire [BHT_IDX_W-1:0] bht_idx = pc_bht_idx ^ ghr_fold;

    wire [BTB_IDX_W-1:0] update_btb_idx = update_pc_i[BTB_IDX_W+1:2];
    wire [BTB_TAG_W-1:0] update_btb_tag = update_pc_i[`INST_ADDR_WIDTH-1:BTB_IDX_W+2];
    wire [BHT_IDX_W-1:0] update_pc_bht_idx = update_pc_i[BHT_IDX_W+1:2];
    logic [BHT_IDX_W-1:0] update_ghr_fold;
    wire [BHT_IDX_W-1:0] update_bht_idx = update_pc_bht_idx ^ update_ghr_fold;
    logic                update_btb_hit;
    logic [BTB_WAY_W-1:0] update_way;

    wire ras_empty = (ras_count == {RAS_COUNT_W{1'b0}});
    wire [RAS_COUNT_W-1:0] ras_top_idx = ras_empty ? {RAS_COUNT_W{1'b0}} :
                                         (ras_count - {{(RAS_COUNT_W-1){1'b0}}, 1'b1});
    wire [`INST_ADDR_WIDTH-1:0] ras_top_addr = ras_stack[ras_top_idx];

    logic                       dynamic_pred_taken;
    logic [`INST_ADDR_WIDTH-1:0] dynamic_pred_addr;
    logic                       dynamic_is_pred_branch;

    function automatic [1:0] bht_next_value(input [1:0] old_value, input taken);
        begin
            if (taken) begin
                bht_next_value = (old_value == 2'b11) ? old_value : (old_value + 2'b01);
            end else begin
                bht_next_value = (old_value == 2'b00) ? old_value : (old_value - 2'b01);
            end
        end
    endfunction

    function automatic [GHR_WIDTH-1:0] ghr_next_value(
        input [GHR_WIDTH-1:0] old_value,
        input                 taken
    );
        begin
            if (GHR_WIDTH == 1) begin
                ghr_next_value = {taken};
            end else begin
                ghr_next_value = {old_value[GHR_WIDTH-2:0], taken};
            end
        end
    endfunction

    function automatic [BTB_WAY_W-1:0] next_replace_way(input [BTB_WAY_W-1:0] old_way);
        begin
            if (old_way == BTB_WAY_W'(BTB_WAYS - 1)) begin
                next_replace_way = {BTB_WAY_W{1'b0}};
            end else begin
                next_replace_way = old_way + {{(BTB_WAY_W-1){1'b0}}, 1'b1};
            end
        end
    endfunction

    integer scan_way;
    integer hist_bit;
    always_comb begin
        btb_hit = 1'b0;
        btb_hit_way = {BTB_WAY_W{1'b0}};
        for (scan_way = 0; scan_way < BTB_WAYS; scan_way = scan_way + 1) begin
            if (btb_valid[scan_way][pc_btb_idx] && (btb_tag[scan_way][pc_btb_idx] == pc_btb_tag)) begin
                btb_hit = 1'b1;
                btb_hit_way = BTB_WAY_W'(scan_way);
            end
        end

        ghr_fold = {BHT_IDX_W{1'b0}};
        for (hist_bit = 0; hist_bit < GHR_WIDTH; hist_bit = hist_bit + 1) begin
            ghr_fold[hist_bit % BHT_IDX_W] = ghr_fold[hist_bit % BHT_IDX_W] ^ ghr[hist_bit];
        end

        update_ghr_fold = {BHT_IDX_W{1'b0}};
        for (hist_bit = 0; hist_bit < GHR_WIDTH; hist_bit = hist_bit + 1) begin
            update_ghr_fold[hist_bit % BHT_IDX_W] =
                update_ghr_fold[hist_bit % BHT_IDX_W] ^ update_ghr_i[hist_bit];
        end

        update_btb_hit = 1'b0;
        update_way = btb_replace_way[update_btb_idx];
        for (scan_way = 0; scan_way < BTB_WAYS; scan_way = scan_way + 1) begin
            if (btb_valid[scan_way][update_btb_idx] &&
                (btb_tag[scan_way][update_btb_idx] == update_btb_tag)) begin
                update_btb_hit = 1'b1;
                update_way = BTB_WAY_W'(scan_way);
            end
        end
    end

    always_comb begin
        dynamic_pred_taken    = 1'b0;
        dynamic_pred_addr     = pc_i + `INST_ADDR_WIDTH'(4);
        dynamic_is_pred_branch = 1'b0;

        if (inst_valid_i) begin
            if (inst_type_branch) begin
                dynamic_pred_taken = bht_counter[bht_idx][1];
                dynamic_is_pred_branch = dynamic_pred_taken;
                if (dynamic_pred_taken) begin
                    dynamic_pred_addr = btb_hit ? btb_target[btb_hit_way][pc_btb_idx] :
                                        (pc_i + inst_b_type_imm);
                end
            end else if (inst_jal) begin
                dynamic_pred_taken = 1'b1;
                dynamic_pred_addr  = pc_i + inst_j_type_imm;
            end else if (inst_ret) begin
                if ((RAS_ENABLE != 0) && !ras_empty) begin
                    dynamic_pred_taken = 1'b1;
                    dynamic_pred_addr  = ras_top_addr;
                end else if (btb_hit) begin
                    dynamic_pred_taken = 1'b1;
                    dynamic_pred_addr  = btb_target[btb_hit_way][pc_btb_idx];
                end
                dynamic_is_pred_branch = dynamic_pred_taken;
            end else if (inst_jalr && btb_hit) begin
                dynamic_pred_taken = 1'b1;
                dynamic_pred_addr  = btb_target[btb_hit_way][pc_btb_idx];
                dynamic_is_pred_branch = 1'b1;
            end
        end
    end

    integer i;
    integer j;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < BHT_ENTRIES; i = i + 1) begin
                bht_counter[i] <= 2'b01;
            end
            for (i = 0; i < BTB_SETS; i = i + 1) begin
                btb_replace_way[i] <= {BTB_WAY_W{1'b0}};
                for (j = 0; j < BTB_WAYS; j = j + 1) begin
                    btb_valid[j][i]  <= 1'b0;
                    btb_tag[j][i]    <= {BTB_TAG_W{1'b0}};
                    btb_kind[j][i]   <= BPKIND_INVALID;
                    btb_target[j][i] <= {`INST_ADDR_WIDTH{1'b0}};
                end
            end
            for (i = 0; i < RAS_DEPTH; i = i + 1) begin
                ras_stack[i] <= {`INST_ADDR_WIDTH{1'b0}};
            end
            ras_count <= {RAS_COUNT_W{1'b0}};
            ghr <= {GHR_WIDTH{1'b0}};
        end else if (update_valid_i) begin
            if (update_kind_i == BPKIND_BRANCH) begin
                bht_counter[update_bht_idx] <= bht_next_value(bht_counter[update_bht_idx], real_taken_i);
                ghr <= ghr_next_value(ghr, real_taken_i);
            end

            if (update_kind_i != BPKIND_INVALID) begin
                btb_valid[update_way][update_btb_idx]  <= 1'b1;
                btb_tag[update_way][update_btb_idx]    <= update_btb_tag;
                btb_kind[update_way][update_btb_idx]   <= update_kind_i;
                btb_target[update_way][update_btb_idx] <= update_target_i;
                if (!update_btb_hit) begin
                    btb_replace_way[update_btb_idx] <= next_replace_way(update_way);
                end
            end

            if (RAS_ENABLE != 0) begin
                if (update_kind_i == BPKIND_CALL) begin
                    if (ras_count < RAS_COUNT_W'(RAS_DEPTH)) begin
                        ras_stack[ras_count] <= update_pc_i + `INST_ADDR_WIDTH'(4);
                        ras_count <= ras_count + {{(RAS_COUNT_W-1){1'b0}}, 1'b1};
                    end else begin
                        ras_stack[RAS_DEPTH-1] <= update_pc_i + `INST_ADDR_WIDTH'(4);
                    end
                end else if (update_kind_i == BPKIND_RET) begin
                    if (!ras_empty) begin
                        ras_count <= ras_count - {{(RAS_COUNT_W-1){1'b0}}, 1'b1};
                    end
                end
            end
        end
    end

    assign pred_taken_o     = dynamic_pred_taken;
    assign branch_taken_o   = dynamic_pred_taken & ~any_stall_i;
    assign branch_addr_o    = dynamic_pred_addr;
    assign pred_ghr_o       = ghr;
    assign is_pred_branch_o = dynamic_is_pred_branch;
`else
    wire static_branch_backward = inst_b_type_imm[`INST_ADDR_WIDTH-1];
    wire static_pred_branch = inst_valid_i & inst_type_branch &
                              ((funct3 == `INST_BNE) |
                               ((funct3 != `INST_BEQ) & static_branch_backward));
    wire static_pred_jal = inst_valid_i & inst_jal;
    wire static_pred_taken = static_pred_branch | static_pred_jal;
    wire [`INST_ADDR_WIDTH-1:0] static_pred_addr =
        static_pred_branch ? (pc_i + inst_b_type_imm) :
        static_pred_jal    ? (pc_i + inst_j_type_imm) :
                             (pc_i + `INST_ADDR_WIDTH'(4));

    assign pred_taken_o     = static_pred_taken;
    assign branch_taken_o   = static_pred_taken & ~any_stall_i;
    assign branch_addr_o    = static_pred_addr;
    assign pred_ghr_o       = {`BP_GHR_WIDTH{1'b0}};
    assign is_pred_branch_o = static_pred_branch;
`endif

endmodule
