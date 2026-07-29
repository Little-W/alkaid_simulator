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

// 写回单元 - 负责寄存器写回逻辑和仲裁优先级
module wbu #(
    parameter int PIPELINE_STAGES = 5
) (
    input wire clk,
    input wire rst_n,

    // 发射侧分配信息，用于写回侧WAW最新值过滤
    input wire                        alloc_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0] alloc_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] alloc_commit_id_i,

    // 来自EXU的ALU数据
    input  wire [ `REG_DATA_WIDTH-1:0] alu_reg_wdata_i,
    input  wire                        alu_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id_i,  // ALU指令ID
    output wire                        alu_ready_o,      // ALU握手信号

    // 来自EXU的乘法数据
    input  wire [ `REG_DATA_WIDTH-1:0] mul_reg_wdata_i,
    input  wire                        mul_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] mul_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_i,  // 乘法指令ID
    output wire                        mul_ready_o,      // MUL握手信号

    // 来自EXU的除法数据
    input  wire [ `REG_DATA_WIDTH-1:0] div_reg_wdata_i,
    input  wire                        div_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] div_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_i,  // 除法指令ID
    output wire                        div_ready_o,      // DIV握手信号

    // 来自EXU的CSR数据
    input  wire [ `REG_DATA_WIDTH-1:0] csr_wdata_i,
    input  wire                        csr_we_i,
    input  wire [ `BUS_ADDR_WIDTH-1:0] csr_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] csr_commit_id_i,  // CSR指令ID
    output wire                        csr_ready_o,      // CSR握手信号

    // CSR寄存器写数据输入
    input wire [`REG_DATA_WIDTH-1:0] csr_reg_wdata_i,
    input wire [`REG_ADDR_WIDTH-1:0] csr_reg_waddr_i,  // 保留寄存器写地址输入
    input wire                       csr_reg_we_i,     // csr写回使能输入

    // 来自EXU的lsu/LSU数据
    input wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata_i,
    input wire                        lsu_reg_we_i,
    input wire                        lsu_reg_hot_we_i,
    input wire [ `REG_ADDR_WIDTH-1:0] lsu_pending_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_pending_commit_id_i,
    input wire [ `REG_ADDR_WIDTH-1:0] lsu_hot_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_hot_commit_id_i,

    // 长指令完成信号（对接hazard_detection）
    output wire                        commit_valid_o,  // 指令完成有效信号
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,     // 完成指令ID

    // 寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    // Registered writeback source and its already-registered data banks.
    // Dispatch evaluates hot-cache tokens for every bank in parallel, then
    // uses this selector only after the address/tag lookups are complete.
    output wire [2:0]                 reg_wdata_src_sel_o,
    output wire [7:0][`REG_DATA_WIDTH-1:0] reg_wdata_candidates_o,

    // CSR寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o
);

    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage_wbu
            wire lsu_active = lsu_reg_we_i;
            wire mul_active = mul_reg_we_i;
            wire div_active = div_reg_we_i;
            wire csr_reg_active = csr_reg_we_i;
            wire alu_active = alu_reg_we_i;

            // The direct execute path can produce an ALU result in the same
            // cycle that an older LSU/MUL result returns.  Stalling execute in
            // every such cycle serializes otherwise-independent arithmetic.
            // Retain a two-entry ALU skid queue so those results can drain
            // behind the long producer without feeding writeback pressure back
            // into fetch/decode.
            wire [`REG_DATA_WIDTH-1:0] alu_fifo_wdata;
            wire [ `REG_ADDR_WIDTH-1:0] alu_fifo_waddr;
            wire [`COMMIT_ID_WIDTH-1:0] alu_fifo_commit_id;
            wire alu_fifo_full;
            wire alu_fifo_empty;
            wire alu_fifo_push;
            wire alu_fifo_pop;

            reg_wb_fifo #(
                .FIFO_DEPTH(2)
            ) stage3_alu_fifo (
                .clk        (clk),
                .rst_n      (rst_n),
                .wdata_i    (alu_reg_wdata_i),
                .waddr_i    (alu_reg_waddr_i),
                .commit_id_i(alu_commit_id_i),
                .push       (alu_fifo_push),
                .pop        (alu_fifo_pop),
                .wdata_o    (alu_fifo_wdata),
                .waddr_o    (alu_fifo_waddr),
                .commit_id_o(alu_fifo_commit_id),
                .full       (alu_fifo_full),
                .empty      (alu_fifo_empty),
                .count      ()
            );

            wire non_alu_active =
                lsu_active || mul_active || div_active || csr_reg_active;
            assign alu_fifo_pop = !non_alu_active && !alu_fifo_empty;
            wire alu_direct_select =
                alu_active && !non_alu_active && alu_fifo_empty;
            assign alu_fifo_push =
                alu_active && !alu_direct_select &&
                (!alu_fifo_full || alu_fifo_pop);

            // A simultaneous pop frees a full queue on the same edge, allowing
            // one independent ALU result to be accepted every cycle.
            assign mul_ready_o = !lsu_active;
            assign div_ready_o = !lsu_active && !mul_active;
            assign csr_ready_o =
                !lsu_active && !mul_active && !div_active;
            assign alu_ready_o = !alu_fifo_full || alu_fifo_pop;

            // Filter stale WAW completions with one tiny inverse owner map.
            // This lets a buffered old ALU result retire its scoreboard token
            // without overwriting a younger value for the same architectural
            // register.
            localparam int STAGE3_WB_REG_COUNT = (1 << `REG_ADDR_WIDTH);
            (* ram_style = "distributed" *)
            reg [`COMMIT_ID_WIDTH-1:0]
                stage3_wb_owner [0:STAGE3_WB_REG_COUNT-1];

            logic [`REG_DATA_WIDTH-1:0] selected_wdata;
            logic [`REG_ADDR_WIDTH-1:0] selected_waddr;
            logic [`COMMIT_ID_WIDTH-1:0] selected_commit_id;
            logic selected_valid;

            always_comb begin
                selected_wdata = `ZeroWord;
                selected_waddr = `ZeroReg;
                selected_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
                selected_valid = 1'b0;

                if (lsu_active) begin
                    selected_wdata = lsu_reg_wdata_i;
                    selected_waddr = lsu_reg_hot_we_i ?
                        lsu_hot_reg_waddr_i : lsu_pending_reg_waddr_i;
                    selected_commit_id = lsu_reg_hot_we_i ?
                        lsu_hot_commit_id_i : lsu_pending_commit_id_i;
                    selected_valid = 1'b1;
                end else if (mul_active) begin
                    selected_wdata = mul_reg_wdata_i;
                    selected_waddr = mul_reg_waddr_i;
                    selected_commit_id = mul_commit_id_i;
                    selected_valid = 1'b1;
                end else if (div_active) begin
                    selected_wdata = div_reg_wdata_i;
                    selected_waddr = div_reg_waddr_i;
                    selected_commit_id = div_commit_id_i;
                    selected_valid = 1'b1;
                end else if (csr_reg_active) begin
                    selected_wdata = csr_reg_wdata_i;
                    selected_waddr = csr_reg_waddr_i;
                    selected_commit_id = csr_commit_id_i;
                    selected_valid = 1'b1;
                end else if (!alu_fifo_empty) begin
                    selected_wdata = alu_fifo_wdata;
                    selected_waddr = alu_fifo_waddr;
                    selected_commit_id = alu_fifo_commit_id;
                    selected_valid = 1'b1;
                end else if (alu_active) begin
                    selected_wdata = alu_reg_wdata_i;
                    selected_waddr = alu_reg_waddr_i;
                    selected_commit_id = alu_commit_id_i;
                    selected_valid = 1'b1;
                end
            end

            wire selected_owner_forward =
                alloc_valid_i && (alloc_waddr_i == selected_waddr);
            wire selected_owner_match =
                selected_valid && (selected_waddr != `ZeroReg) &&
                (selected_owner_forward ?
                    (alloc_commit_id_i == selected_commit_id) :
                    (stage3_wb_owner[selected_waddr] ==
                     selected_commit_id));

            always_ff @(posedge clk) begin
                if (alloc_valid_i) begin
                    stage3_wb_owner[alloc_waddr_i] <= alloc_commit_id_i;
                end
            end

            logic [`REG_DATA_WIDTH-1:0] reg_wdata_q;
            logic [`REG_ADDR_WIDTH-1:0] reg_waddr_q;
            logic [`COMMIT_ID_WIDTH-1:0] commit_id_q;
            logic reg_we_q;
            logic commit_valid_q;
            logic csr_we_q;
            logic [`REG_DATA_WIDTH-1:0] csr_wdata_q;
            logic [`BUS_ADDR_WIDTH-1:0] csr_waddr_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    reg_we_q <= 1'b0;
                    commit_valid_q <= 1'b0;
                    csr_we_q <= 1'b0;
                end else begin
                    reg_we_q <= selected_owner_match;
                    // The three-stage dispatch scoreboard does not allocate
                    // architectural x0.  Suppress the matching completion as
                    // well so a jump's delayed x0 result cannot clear a slot
                    // that has already been recycled for the redirect target.
                    commit_valid_q <=
                        selected_valid && (selected_waddr != `ZeroReg);
                    // CSR state has its own architectural write port and can
                    // update in parallel with a completing long instruction.
                    csr_we_q <= csr_we_i;
                end
            end

            always_ff @(posedge clk) begin
                reg_wdata_q <= selected_wdata;
                reg_waddr_q <= selected_waddr;
                commit_id_q <= selected_commit_id;
                csr_wdata_q <= csr_wdata_i;
                csr_waddr_q <= csr_waddr_i;
            end

            assign reg_wdata_o = reg_wdata_q;
            assign reg_we_o = reg_we_q;
            assign reg_waddr_o = reg_waddr_q;
            assign commit_valid_o = commit_valid_q;
            assign commit_id_o = commit_id_q;
            assign reg_wdata_src_sel_o = 3'd1;
            assign reg_wdata_candidates_o[0] = `ZeroWord;
            assign reg_wdata_candidates_o[1] = reg_wdata_q;
            assign reg_wdata_candidates_o[2] = `ZeroWord;
            assign reg_wdata_candidates_o[3] = `ZeroWord;
            assign reg_wdata_candidates_o[4] = `ZeroWord;
            assign reg_wdata_candidates_o[5] = `ZeroWord;
            assign reg_wdata_candidates_o[6] = `ZeroWord;
            assign reg_wdata_candidates_o[7] = `ZeroWord;
            assign csr_wdata_o = csr_wdata_q;
            assign csr_we_o = csr_we_q;
            assign csr_waddr_o = csr_waddr_q;

        end else begin : gen_registered_wbu

    // === 使用FIFO模块实例化各种缓冲区 ===
    localparam int unsigned MUL_FIFO_DEPTH = 1;
    localparam int unsigned ALU_FIFO_DEPTH = 2;
    localparam int unsigned WB_REG_COUNT = (1 << `REG_ADDR_WIDTH);

    // MUL FIFO
    wire [`REG_DATA_WIDTH-1:0] mul_fifo_wdata;
    wire [`REG_ADDR_WIDTH-1:0] mul_fifo_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] mul_fifo_commit_id;
    wire mul_fifo_push, mul_fifo_pop;
    wire mul_fifo_full, mul_fifo_empty;

    reg_wb_fifo #(.FIFO_DEPTH(MUL_FIFO_DEPTH)) mul_fifo_inst (
        .clk(clk),
        .rst_n(rst_n),
        .wdata_i(mul_reg_wdata_i),
        .waddr_i(mul_reg_waddr_i),
        .commit_id_i(mul_commit_id_i),
        .push(mul_fifo_push),
        .pop(mul_fifo_pop),
        .wdata_o(mul_fifo_wdata),
        .waddr_o(mul_fifo_waddr),
        .commit_id_o(mul_fifo_commit_id),
        .full(mul_fifo_full),
        .empty(mul_fifo_empty),
        .count()
    );

    // ALU FIFO
    wire [`REG_DATA_WIDTH-1:0] alu_fifo_wdata;
    wire [`REG_ADDR_WIDTH-1:0] alu_fifo_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] alu_fifo_commit_id;
    wire alu_fifo_push, alu_fifo_pop;
    wire alu_fifo_full, alu_fifo_empty;

    reg_wb_fifo #(.FIFO_DEPTH(ALU_FIFO_DEPTH)) alu_fifo_inst (
        .clk(clk),
        .rst_n(rst_n),
        .wdata_i(alu_reg_wdata_i),
        .waddr_i(alu_reg_waddr_i),
        .commit_id_i(alu_commit_id_i),
        .push(alu_fifo_push),
        .pop(alu_fifo_pop),
        .wdata_o(alu_fifo_wdata),
        .waddr_o(alu_fifo_waddr),
        .commit_id_o(alu_fifo_commit_id),
        .full(alu_fifo_full),
        .empty(alu_fifo_empty),
        .count()
    );

    // === 冲突判断 ===
    // 优先级: LSU > MUL FIFO > ALU FIFO > ALU > MUL > DIV > CSR
    wire lsu_active = lsu_reg_we_i;
    wire mul_active = mul_reg_we_i;
    wire div_active = div_reg_we_i;
    wire csr_reg_active = csr_reg_we_i;
    wire alu_active = alu_reg_we_i;

    wire any_fifo_valid = !mul_fifo_empty || !alu_fifo_empty;

    // The old WAW filter mirrored the four outstanding scoreboard slots and
    // compared every saved destination on each allocation.  Besides storing
    // redundant state, that made the late dispatch issue decision drive the
    // CE of every slot-valid/latest flop.
    //
    // Keep the inverse mapping instead: every architectural register records
    // the commit ID of its youngest allocated writer.  A completing result is
    // architecturally live exactly when its ID still owns its destination.
    // Commit IDs are not reused while outstanding, so stale entries need no
    // explicit clear/valid bit.  No reset lets this infer as a small
    // 32xCOMMIT_ID_WIDTH distributed RAM instead of a global-CE flop bank.
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner [0:WB_REG_COUNT-1];

    // AXI RVALID is deliberately kept out of the addresses of both LSU owner
    // lookups.  A normal/AMO completion uses registered pending metadata that
    // is available before the response, while a zero-latency hot completion
    // has its own current-payload metadata.  Look both up continuously, then
    // let the late result valid/classification select only between the two
    // one-bit matches.  Physically separate tiny tables prevent RAM-port
    // sharing from recreating RVALID -> metadata mux -> LUTRAM -> compare.
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner_lsu_pending [0:WB_REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner_lsu_hot [0:WB_REG_COUNT-1];

    // Allocation acceptance is a late dispatch decision.  Terminate it at a
    // narrow WBU-local token instead of driving the WE pins of three owner
    // LUTRAM copies across the core.  The tables consume the token one cycle
    // later.  Until that write edge, the same token is the youngest-owner
    // forwarding entry for its address, so completion filtering changes on
    // exactly the same clock edge as before:
    //
    //   * an old-owner completion coincident with allocation still sees the
    //     pre-edge owner;
    //   * from the following cycle onward, the new owner wins, even before
    //     its deferred LUTRAM write has occurred.
    //
    // Consecutive allocations are safe because this token always represents
    // the most recently sampled allocation while the RAM contains all older
    // allocations.
    reg                        wb_alloc_valid_q;
    reg [ `REG_ADDR_WIDTH-1:0] wb_alloc_waddr_q;
    reg [`COMMIT_ID_WIDTH-1:0] wb_alloc_commit_id_q;

    wire lsu_pending_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == lsu_pending_reg_waddr_i);
    wire lsu_pending_owner_forward =
        wb_alloc_valid_q &&
        (wb_alloc_waddr_q == lsu_pending_reg_waddr_i);
    wire lsu_pending_owner_match =
        (lsu_pending_reg_waddr_i != `ZeroReg) &&
        (lsu_pending_owner_forward_now ?
            (alloc_commit_id_i == lsu_pending_commit_id_i) :
         lsu_pending_owner_forward ?
            (wb_alloc_commit_id_q == lsu_pending_commit_id_i) :
            (wb_reg_owner_lsu_pending[lsu_pending_reg_waddr_i] ==
             lsu_pending_commit_id_i));
    wire lsu_hot_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == lsu_hot_reg_waddr_i);
    wire lsu_hot_owner_forward =
        wb_alloc_valid_q &&
        (wb_alloc_waddr_q == lsu_hot_reg_waddr_i);
    wire lsu_hot_owner_match =
        (lsu_hot_reg_waddr_i != `ZeroReg) &&
        (lsu_hot_owner_forward_now ?
            (alloc_commit_id_i == lsu_hot_commit_id_i) :
         lsu_hot_owner_forward ?
            (wb_alloc_commit_id_q == lsu_hot_commit_id_i) :
            (wb_reg_owner_lsu_hot[lsu_hot_reg_waddr_i] ==
             lsu_hot_commit_id_i));
    wire lsu_owner_match =
        lsu_reg_hot_we_i ? lsu_hot_owner_match : lsu_pending_owner_match;

    // === ready信号修改为FIFO未满 ===
    assign mul_ready_o = !mul_fifo_full;
    assign alu_ready_o = !alu_fifo_full;

    // Form the complete non-LSU arbitration candidate without looking at the
    // late LSU valid.  The actual accepts/pops below still honor LSU priority,
    // but the candidate metadata and its owner lookup settle in parallel with
    // the LSU path.  This avoids replacing the old LSU-address RAM mux with an
    // equally long RVALID -> non-LSU-select -> shared-owner-RAM path.
    wire non_lsu_mul_fifo_sel = !mul_fifo_empty;
    wire non_lsu_alu_fifo_sel = mul_fifo_empty && !alu_fifo_empty;
    wire non_lsu_alu_sel = !any_fifo_valid && alu_active;
    wire non_lsu_mul_sel = !any_fifo_valid && !alu_active && mul_active;
    wire non_lsu_div_sel = !any_fifo_valid && !alu_active && !mul_active &&
                           div_active;
    wire non_lsu_csr_sel = !any_fifo_valid && !alu_active && !mul_active &&
                           !div_active && csr_reg_active;

    // LSU remains the final arbiter priority.  These qualified enables retain
    // the existing FIFO pop and producer-ready behavior exactly.
    wire mul_fifo_en = non_lsu_mul_fifo_sel && !lsu_active;
    wire alu_fifo_en = non_lsu_alu_fifo_sel && !lsu_active;
    wire alu_en = non_lsu_alu_sel && !lsu_active;
    wire mul_en = non_lsu_mul_sel && !lsu_active;
    wire div_en = non_lsu_div_sel && !lsu_active;
    wire csr_en = non_lsu_csr_sel && !lsu_active;

    assign div_ready_o = !div_active || div_en;
    assign csr_ready_o = !csr_reg_active || csr_en;

    // FIFO操作控制
    assign mul_fifo_push = mul_active && mul_ready_o && (lsu_active || alu_active || any_fifo_valid);
    assign mul_fifo_pop = mul_fifo_en;

    assign alu_fifo_push = alu_active && alu_ready_o && (lsu_active || any_fifo_valid);
    assign alu_fifo_pop = alu_fifo_en;

    localparam logic [2:0] WB_SRC_NONE     = 3'd0;
    localparam logic [2:0] WB_SRC_LSU      = 3'd1;
    localparam logic [2:0] WB_SRC_MUL_FIFO = 3'd2;
    localparam logic [2:0] WB_SRC_ALU_FIFO = 3'd3;
    localparam logic [2:0] WB_SRC_MUL      = 3'd4;
    localparam logic [2:0] WB_SRC_DIV      = 3'd5;
    localparam logic [2:0] WB_SRC_ALU      = 3'd6;
    localparam logic [2:0] WB_SRC_CSR      = 3'd7;

    // === 写地址/提交号/来源选择 ===
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_r;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_r;
    logic reg_we_r;
    logic commit_valid_sel;
    logic [2:0] wb_src_sel_r;
    logic [`REG_ADDR_WIDTH-1:0] non_lsu_reg_waddr;
    logic [`COMMIT_ID_WIDTH-1:0] non_lsu_commit_id;
    logic non_lsu_valid;
    logic [2:0] non_lsu_src_sel;
    wire commit_valid_r;

    always_comb begin
        non_lsu_reg_waddr = {`REG_ADDR_WIDTH{1'b0}};
        non_lsu_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
        non_lsu_valid = 1'b0;
        non_lsu_src_sel = WB_SRC_NONE;

        if (non_lsu_mul_fifo_sel) begin
            non_lsu_reg_waddr = mul_fifo_waddr;
            non_lsu_commit_id = mul_fifo_commit_id;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_MUL_FIFO;
        end else if (non_lsu_alu_fifo_sel) begin
            non_lsu_reg_waddr = alu_fifo_waddr;
            non_lsu_commit_id = alu_fifo_commit_id;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_ALU_FIFO;
        end else if (non_lsu_alu_sel) begin
            non_lsu_reg_waddr = alu_reg_waddr_i;
            non_lsu_commit_id = alu_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_ALU;
        end else if (non_lsu_mul_sel) begin
            non_lsu_reg_waddr = mul_reg_waddr_i;
            non_lsu_commit_id = mul_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_MUL;
        end else if (non_lsu_div_sel) begin
            non_lsu_reg_waddr = div_reg_waddr_i;
            non_lsu_commit_id = div_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_DIV;
        end else if (non_lsu_csr_sel) begin
            non_lsu_reg_waddr = csr_reg_waddr_i;
            non_lsu_commit_id = csr_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_CSR;
        end
    end

    wire non_lsu_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == non_lsu_reg_waddr);
    wire non_lsu_owner_forward =
        wb_alloc_valid_q && (wb_alloc_waddr_q == non_lsu_reg_waddr);
    wire non_lsu_owner_match =
        non_lsu_valid && (non_lsu_reg_waddr != `ZeroReg) &&
        (non_lsu_owner_forward_now ?
            (alloc_commit_id_i == non_lsu_commit_id) :
         non_lsu_owner_forward ?
            (wb_alloc_commit_id_q == non_lsu_commit_id) :
            (wb_reg_owner[non_lsu_reg_waddr] == non_lsu_commit_id));

    always_comb begin
        // This is intentionally the only LSU-vs-non-LSU control point.  Both
        // owner RAM reads and compares are complete on either side of it.
        reg_waddr_r = non_lsu_reg_waddr;
        commit_id_r = non_lsu_commit_id;
        reg_we_r = non_lsu_owner_match;
        commit_valid_sel = non_lsu_valid;
        wb_src_sel_r = non_lsu_src_sel;

        if (lsu_active) begin
            reg_waddr_r = lsu_reg_hot_we_i ?
                          lsu_hot_reg_waddr_i : lsu_pending_reg_waddr_i;
            commit_id_r = lsu_reg_hot_we_i ?
                          lsu_hot_commit_id_i : lsu_pending_commit_id_i;
            reg_we_r = lsu_owner_match;
            commit_valid_sel = 1'b1;
            wb_src_sel_r = WB_SRC_LSU;
        end
    end

    assign commit_valid_r = commit_valid_sel;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_alloc_valid_q <= 1'b0;
        end else begin
            // Capture the raw token and payload.  In particular, do not put
            // the x0 compare on this timing boundary: owner[0] is architecturally
            // unobservable because every completion match is already gated by
            // a nonzero destination.
            wb_alloc_valid_q <= alloc_valid_i;
            wb_alloc_waddr_q <= alloc_waddr_i;
            wb_alloc_commit_id_q <= alloc_commit_id_i;
        end
    end

    always_ff @(posedge clk) begin
        if (wb_alloc_valid_q) begin
            wb_reg_owner[wb_alloc_waddr_q] <= wb_alloc_commit_id_q;
            wb_reg_owner_lsu_pending[wb_alloc_waddr_q] <=
                wb_alloc_commit_id_q;
            wb_reg_owner_lsu_hot[wb_alloc_waddr_q] <=
                wb_alloc_commit_id_q;
        end
    end


    // === 写回输出一级流水寄存器 ===
    reg [2:0] wb_src_sel_ff;
    reg [`REG_DATA_WIDTH-1:0] lsu_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] mul_fifo_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] alu_fifo_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] mul_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] div_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] alu_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] csr_reg_wdata_ff;
    reg [`REG_ADDR_WIDTH-1:0] reg_waddr_ff;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_ff;
    reg reg_we_ff;
    reg commit_valid_ff;
    // The selected write value is ultimately consumed by the two distributed
    // GPR copies.  A conventional eight-way mux costs two LUTs and one MUXF7
    // per data bit.  Use one LUT for sources 0..3, then let the slice carry
    // mux choose among sources 4..7.  This keeps the same registered selector
    // boundary while freeing one LUT per architectural data bit.
    logic [`REG_DATA_WIDTH-1:0] reg_wdata_low_mux;
    wire  [`REG_DATA_WIDTH-1:0] reg_wdata_mux;
    reg [3:0] wb_high_propagate_ff;

    // csr输出打一拍
    reg csr_we_ff;
    reg [`REG_DATA_WIDTH-1:0] csr_wdata_ff;
    reg [`BUS_ADDR_WIDTH-1:0] csr_waddr_ff;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reg_we_ff       <= 1'b0;
            commit_valid_ff <= 1'b0;
            csr_we_ff       <= 1'b0;
            wb_src_sel_ff   <= WB_SRC_NONE;
            wb_high_propagate_ff <= 4'b1111;
        end else begin
            reg_we_ff       <= reg_we_r;
            commit_valid_ff <= commit_valid_r;
            csr_we_ff       <= csr_reg_active ? (csr_en && csr_we_i) : csr_we_i;
            wb_src_sel_ff   <= wb_src_sel_r;
            // CARRY4 CO propagates CI when S is one and selects DI when S is
            // zero.  Exactly one high-bank stage is therefore non-propagating
            // for sources 4..7; all stages propagate for sources 0..3.
            unique case (wb_src_sel_r)
                WB_SRC_MUL: wb_high_propagate_ff <= 4'b1110;
                WB_SRC_DIV: wb_high_propagate_ff <= 4'b1101;
                WB_SRC_ALU: wb_high_propagate_ff <= 4'b1011;
                WB_SRC_CSR: wb_high_propagate_ff <= 4'b0111;
                default:    wb_high_propagate_ff <= 4'b1111;
            endcase
        end
    end

    // The P5 OOC critical path terminates on the inferred FDSE set pin of
    // this payload bank.  Give that profile an architectural reset so Vivado
    // must keep the LSU value on ordinary D pins.  The bank is observable only
    // with a valid LSU writeback selector, so the reset value adds no latency
    // or visible state.
    if (PIPELINE_STAGES == 5) begin : gen_p5_lsu_wdata_dinput
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                lsu_wdata_ff <= {`REG_DATA_WIDTH{1'b0}};
            end else begin
                lsu_wdata_ff <= lsu_reg_wdata_i;
            end
        end
    end else begin : gen_standard_lsu_wdata
        always_ff @(posedge clk) begin
            lsu_wdata_ff <= lsu_reg_wdata_i;
        end
    end

    always_ff @(posedge clk) begin
        mul_fifo_wdata_ff <= mul_fifo_wdata;
        alu_fifo_wdata_ff <= alu_fifo_wdata;
        mul_wdata_ff      <= mul_reg_wdata_i;
        div_wdata_ff      <= div_reg_wdata_i;
        alu_wdata_ff      <= alu_reg_wdata_i;
        csr_reg_wdata_ff  <= csr_reg_wdata_i;
        reg_waddr_ff      <= reg_waddr_r;
        commit_id_ff      <= commit_id_r;
        csr_wdata_ff      <= csr_wdata_i;
        csr_waddr_ff      <= csr_waddr_i;
    end

    always_comb begin
        unique case (wb_src_sel_ff[1:0])
            2'd1:    reg_wdata_low_mux = lsu_wdata_ff;
            2'd2:    reg_wdata_low_mux = mul_fifo_wdata_ff;
            2'd3:    reg_wdata_low_mux = alu_fifo_wdata_ff;
            default: reg_wdata_low_mux = `ZeroWord;
        endcase
    end

    for (genvar wb_data_bit = 0; wb_data_bit < `REG_DATA_WIDTH;
         wb_data_bit = wb_data_bit + 1) begin : gen_wb_data_carry_mux
        wire [3:0] carry_co;

        wbu_data_carry4 wb_data_carry (
            .CI     (reg_wdata_low_mux[wb_data_bit]),
            .CYINIT (1'b0),
            .DI     ({csr_reg_wdata_ff[wb_data_bit],
                      alu_wdata_ff[wb_data_bit],
                      div_wdata_ff[wb_data_bit],
                      mul_wdata_ff[wb_data_bit]}),
            .S      (wb_high_propagate_ff),
            .CO     (carry_co),
            .O      ()
        );

        assign reg_wdata_mux[wb_data_bit] = carry_co[3];
    end

    // 输出到寄存器文件的信号（改为流水寄存器输出）
    assign reg_we_o      = reg_we_ff;
    assign reg_wdata_o   = reg_wdata_mux;
    assign reg_waddr_o   = reg_waddr_ff;
    assign reg_wdata_src_sel_o = wb_src_sel_ff;
    assign reg_wdata_candidates_o[WB_SRC_NONE] = `ZeroWord;
    assign reg_wdata_candidates_o[WB_SRC_LSU] = lsu_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_MUL_FIFO] = mul_fifo_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_ALU_FIFO] = alu_fifo_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_MUL] = mul_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_DIV] = div_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_ALU] = alu_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_CSR] = csr_reg_wdata_ff;

    // CSR寄存器写回信号打一拍输出
    assign csr_we_o      = csr_we_ff;
    assign csr_wdata_o   = csr_wdata_ff;
    assign csr_waddr_o   = csr_waddr_ff;

    // 长指令完成信号（改为流水寄存器输出）
    assign commit_valid_o = commit_valid_ff;
    assign commit_id_o    = commit_id_ff;

        end
    endgenerate

endmodule

// Keep the FPGA primitive behind a small wrapper so ordinary RTL simulators
// remain vendor-library independent.  Vivado defines SYNTHESIS while building
// the IP and therefore retains the physical CARRY4 implementation.
module wbu_data_carry4 (
    output wire [3:0] CO,
    output wire [3:0] O,
    input  wire       CI,
    input  wire       CYINIT,
    input  wire [3:0] DI,
    input  wire [3:0] S
);
`ifdef SYNTHESIS
    CARRY4 carry_primitive (
        .CO     (CO),
        .O      (O),
        .CI     (CI),
        .CYINIT (CYINIT),
        .DI     (DI),
        .S      (S)
    );
`else
    wire [3:0] carry_in = {CO[2:0], CI | CYINIT};
    assign O  = S ^ carry_in;
    assign CO = (S & carry_in) | (~S & DI);
`endif
endmodule
