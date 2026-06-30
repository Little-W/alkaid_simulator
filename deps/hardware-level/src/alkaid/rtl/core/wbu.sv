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
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (
    input wire clk,
    input wire rst_n,

    // 发射侧分配信息，用于写回侧WAW最新值过滤
    input wire                        alloc_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0] alloc_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] alloc_commit_id_i,
    input wire                        alloc2_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0] alloc2_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] alloc2_commit_id_i,
    input wire                        flush_id_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id_i,
    input wire                        flush_id2_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id2_i,
    input wire                        flush_id3_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id3_i,
    input wire                        flush_id4_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id4_i,
    input wire                        flush_id5_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id5_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] flush_mask_i,

    // 来自EXU的ALU数据
    input  wire [ `REG_DATA_WIDTH-1:0] alu_reg_wdata_i,
    input  wire                        alu_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id_i,  // ALU指令ID
    output wire                        alu_ready_o,      // ALU握手信号

    // 来自第二ALU lane的数据
    input  wire [ `REG_DATA_WIDTH-1:0] alu1_reg_wdata_i,
    input  wire                        alu1_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] alu1_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] alu1_commit_id_i,
    output wire                        alu1_ready_o,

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
    input wire [ `REG_ADDR_WIDTH-1:0] lsu_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id_i,  // LSU指令ID

    // 长指令完成信号（对接hazard_detection）
    output wire                        commit_valid_o,  // 指令完成有效信号
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,     // 完成指令ID
    output wire                        commit2_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit2_id_o,

    // 寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire [`REG_DATA_WIDTH-1:0] reg2_wdata_o,
    output wire                       reg2_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg2_waddr_o,

    // CSR寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o
);

    // === 使用FIFO模块实例化各种缓冲区 ===
    localparam int unsigned MUL_FIFO_DEPTH = 1;
    localparam int unsigned ALU_FIFO_DEPTH = 2;
    localparam int unsigned ALU1_FIFO_DEPTH = 2;
    localparam int unsigned WB_SLOT_COUNT = (1 << `COMMIT_ID_WIDTH);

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

    wire [`REG_DATA_WIDTH-1:0] alu1_fifo_wdata;
    wire [`REG_ADDR_WIDTH-1:0] alu1_fifo_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] alu1_fifo_commit_id;
    wire alu1_fifo_push, alu1_fifo_pop;
    wire alu1_fifo_full, alu1_fifo_empty;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_alu1_fifo
            reg_wb_fifo #(.FIFO_DEPTH(ALU1_FIFO_DEPTH)) alu1_fifo_inst (
                .clk(clk),
                .rst_n(rst_n),
                .wdata_i(alu1_reg_wdata_i),
                .waddr_i(alu1_reg_waddr_i),
                .commit_id_i(alu1_commit_id_i),
                .push(alu1_fifo_push),
                .pop(alu1_fifo_pop),
                .wdata_o(alu1_fifo_wdata),
                .waddr_o(alu1_fifo_waddr),
                .commit_id_o(alu1_fifo_commit_id),
                .full(alu1_fifo_full),
                .empty(alu1_fifo_empty),
                .count()
            );
        end else begin : gen_no_alu1_fifo
            assign alu1_fifo_wdata = {`REG_DATA_WIDTH{1'b0}};
            assign alu1_fifo_waddr = {`REG_ADDR_WIDTH{1'b0}};
            assign alu1_fifo_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
            assign alu1_fifo_full = 1'b0;
            assign alu1_fifo_empty = 1'b1;
        end
    endgenerate

    // === 冲突判断 ===
    // 优先级: lsu > FIFO输出(mul > alu > alu1) > 普通输入(alu > alu1 > mul > div > csr)
    wire lsu_active = lsu_reg_we_i;
    wire mul_active = mul_reg_we_i;
    wire div_active = div_reg_we_i;
    wire csr_reg_active = csr_reg_we_i;
    wire alu_active = alu_reg_we_i;
    wire alu1_active = ENABLE_SUPERSCALAR && alu1_reg_we_i;

    reg [WB_SLOT_COUNT-1:0] wb_slot_valid;
    reg [WB_SLOT_COUNT-1:0] wb_slot_latest;
    reg [`REG_ADDR_WIDTH-1:0] wb_slot_waddr [0:WB_SLOT_COUNT-1];

    // === ready信号修改为FIFO未满 ===
    assign mul_ready_o = !mul_fifo_full;
    assign alu_ready_o = !alu_fifo_full;
    assign alu1_ready_o = !alu1_fifo_full;

    // === 两路固定优先级写回仲裁 ===
    wire lsu_sel0 = lsu_active;
    wire mul_fifo_sel0 = !lsu_sel0 && !mul_fifo_empty;
    wire alu_fifo_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_empty;
    wire alu1_fifo_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                          !alu1_fifo_empty;
    wire alu_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                    !alu1_fifo_sel0 && alu_active;
    wire alu1_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                     !alu1_fifo_sel0 && !alu_sel0 && alu1_active;
    wire mul_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                    !alu1_fifo_sel0 && !alu_sel0 && !alu1_sel0 && mul_active;
    wire div_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                    !alu1_fifo_sel0 && !alu_sel0 && !alu1_sel0 &&
                    !mul_sel0 && div_active;
    wire csr_sel0 = !lsu_sel0 && !mul_fifo_sel0 && !alu_fifo_sel0 &&
                    !alu1_fifo_sel0 && !alu_sel0 && !alu1_sel0 &&
                    !mul_sel0 && !div_sel0 && csr_reg_active;

    wire lane0_valid = lsu_sel0 || mul_fifo_sel0 || alu_fifo_sel0 ||
                       alu1_fifo_sel0 || alu_sel0 || alu1_sel0 ||
                       mul_sel0 || div_sel0 || csr_sel0;

    wire mul_fifo_sel1 = lane0_valid && !mul_fifo_sel0 && !mul_fifo_empty;
    wire alu_fifo_sel1 = lane0_valid && !alu_fifo_sel0 && !mul_fifo_sel1 &&
                         !alu_fifo_empty;
    wire alu1_fifo_sel1 = lane0_valid && !alu1_fifo_sel0 && !mul_fifo_sel1 &&
                          !alu_fifo_sel1 && !alu1_fifo_empty;
    wire alu_sel1 = lane0_valid && !alu_sel0 && !mul_fifo_sel1 &&
                    !alu_fifo_sel1 && !alu1_fifo_sel1 && alu_active;
    wire alu1_sel1 = lane0_valid && !alu1_sel0 && !mul_fifo_sel1 &&
                     !alu_fifo_sel1 && !alu1_fifo_sel1 && !alu_sel1 &&
                     alu1_active;
    wire mul_sel1 = lane0_valid && !mul_sel0 && !mul_fifo_sel1 &&
                    !alu_fifo_sel1 && !alu1_fifo_sel1 && !alu_sel1 &&
                    !alu1_sel1 && mul_active;
    wire div_sel1 = lane0_valid && !div_sel0 && !mul_fifo_sel1 &&
                    !alu_fifo_sel1 && !alu1_fifo_sel1 && !alu_sel1 &&
                    !alu1_sel1 && !mul_sel1 && div_active;
    wire csr_sel1 = lane0_valid && !csr_sel0 && !mul_fifo_sel1 &&
                    !alu_fifo_sel1 && !alu1_fifo_sel1 && !alu_sel1 &&
                    !alu1_sel1 && !mul_sel1 && !div_sel1 && csr_reg_active;

    wire lane1_valid = mul_fifo_sel1 || alu_fifo_sel1 || alu1_fifo_sel1 ||
                       alu_sel1 || alu1_sel1 || mul_sel1 || div_sel1 ||
                       csr_sel1;

    wire mul_fifo_en = mul_fifo_sel0 || mul_fifo_sel1;
    wire alu_fifo_en = alu_fifo_sel0 || alu_fifo_sel1;
    wire alu1_fifo_en = alu1_fifo_sel0 || alu1_fifo_sel1;
    wire alu_en = alu_sel0 || alu_sel1;
    wire alu1_en = alu1_sel0 || alu1_sel1;
    wire mul_en = mul_sel0 || mul_sel1;
    wire div_en = div_sel0 || div_sel1;
    wire csr_en = csr_sel0 || csr_sel1;

    assign div_ready_o = !div_active || div_en;
    assign csr_ready_o = !csr_reg_active || csr_en;

    // FIFO操作控制
    assign mul_fifo_push = mul_active && mul_ready_o && !mul_en;
    assign mul_fifo_pop = mul_fifo_en;

    assign alu_fifo_push = alu_active && alu_ready_o && !alu_en;
    assign alu_fifo_pop = alu_fifo_en;

    assign alu1_fifo_push = alu1_active && alu1_ready_o && !alu1_en;
    assign alu1_fifo_pop = alu1_fifo_en;

    // === 写数据和地址多路选择器，全部与或逻辑 ===
    logic [`REG_DATA_WIDTH-1:0] reg_wdata_r;
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_r;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_r;
    logic reg_we_r;
    logic commit_valid_sel;
    wire commit_valid_r;
    logic [`REG_DATA_WIDTH-1:0] reg2_wdata_r;
    logic [`REG_ADDR_WIDTH-1:0] reg2_waddr_r;
    logic [`COMMIT_ID_WIDTH-1:0] commit2_id_r;
    logic reg2_we_r;
    logic commit2_valid_sel;
    wire commit2_valid_r;

    always_comb begin
        reg_wdata_r = `ZeroWord;
        reg_waddr_r = {`REG_ADDR_WIDTH{1'b0}};
        commit_id_r = {`COMMIT_ID_WIDTH{1'b0}};
        reg_we_r = 1'b0;
        commit_valid_sel = 1'b0;

        if (lsu_sel0) begin
            reg_wdata_r = lsu_reg_wdata_i;
            reg_waddr_r = lsu_reg_waddr_i;
            commit_id_r = lsu_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[lsu_commit_id_i];
        end else if (mul_fifo_sel0) begin
            reg_wdata_r = mul_fifo_wdata;
            reg_waddr_r = mul_fifo_waddr;
            commit_id_r = mul_fifo_commit_id;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[mul_fifo_commit_id];
        end else if (alu_fifo_sel0) begin
            reg_wdata_r = alu_fifo_wdata;
            reg_waddr_r = alu_fifo_waddr;
            commit_id_r = alu_fifo_commit_id;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[alu_fifo_commit_id];
        end else if (alu1_fifo_sel0) begin
            reg_wdata_r = alu1_fifo_wdata;
            reg_waddr_r = alu1_fifo_waddr;
            commit_id_r = alu1_fifo_commit_id;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[alu1_fifo_commit_id];
        end else if (alu_sel0) begin
            reg_wdata_r = alu_reg_wdata_i;
            reg_waddr_r = alu_reg_waddr_i;
            commit_id_r = alu_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[alu_commit_id_i];
        end else if (alu1_sel0) begin
            reg_wdata_r = alu1_reg_wdata_i;
            reg_waddr_r = alu1_reg_waddr_i;
            commit_id_r = alu1_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[alu1_commit_id_i];
        end else if (mul_sel0) begin
            reg_wdata_r = mul_reg_wdata_i;
            reg_waddr_r = mul_reg_waddr_i;
            commit_id_r = mul_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[mul_commit_id_i];
        end else if (div_sel0) begin
            reg_wdata_r = div_reg_wdata_i;
            reg_waddr_r = div_reg_waddr_i;
            commit_id_r = div_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[div_commit_id_i];
        end else if (csr_sel0) begin
            reg_wdata_r = csr_reg_wdata_i;
            reg_waddr_r = csr_reg_waddr_i;
            commit_id_r = csr_commit_id_i;
            commit_valid_sel = 1'b1;
            reg_we_r = wb_slot_latest[csr_commit_id_i];
        end
    end

    always_comb begin
        reg2_wdata_r = `ZeroWord;
        reg2_waddr_r = {`REG_ADDR_WIDTH{1'b0}};
        commit2_id_r = {`COMMIT_ID_WIDTH{1'b0}};
        reg2_we_r = 1'b0;
        commit2_valid_sel = 1'b0;

        if (mul_fifo_sel1) begin
            reg2_wdata_r = mul_fifo_wdata;
            reg2_waddr_r = mul_fifo_waddr;
            commit2_id_r = mul_fifo_commit_id;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[mul_fifo_commit_id];
        end else if (alu_fifo_sel1) begin
            reg2_wdata_r = alu_fifo_wdata;
            reg2_waddr_r = alu_fifo_waddr;
            commit2_id_r = alu_fifo_commit_id;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[alu_fifo_commit_id];
        end else if (alu1_fifo_sel1) begin
            reg2_wdata_r = alu1_fifo_wdata;
            reg2_waddr_r = alu1_fifo_waddr;
            commit2_id_r = alu1_fifo_commit_id;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[alu1_fifo_commit_id];
        end else if (alu_sel1) begin
            reg2_wdata_r = alu_reg_wdata_i;
            reg2_waddr_r = alu_reg_waddr_i;
            commit2_id_r = alu_commit_id_i;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[alu_commit_id_i];
        end else if (alu1_sel1) begin
            reg2_wdata_r = alu1_reg_wdata_i;
            reg2_waddr_r = alu1_reg_waddr_i;
            commit2_id_r = alu1_commit_id_i;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[alu1_commit_id_i];
        end else if (mul_sel1) begin
            reg2_wdata_r = mul_reg_wdata_i;
            reg2_waddr_r = mul_reg_waddr_i;
            commit2_id_r = mul_commit_id_i;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[mul_commit_id_i];
        end else if (div_sel1) begin
            reg2_wdata_r = div_reg_wdata_i;
            reg2_waddr_r = div_reg_waddr_i;
            commit2_id_r = div_commit_id_i;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[div_commit_id_i];
        end else if (csr_sel1) begin
            reg2_wdata_r = csr_reg_wdata_i;
            reg2_waddr_r = csr_reg_waddr_i;
            commit2_id_r = csr_commit_id_i;
            commit2_valid_sel = 1'b1;
            reg2_we_r = wb_slot_latest[csr_commit_id_i];
        end
    end

    wire commit_flush_hit =
        flush_mask_i[commit_id_r] ||
        (flush_id_valid_i && (commit_id_r == flush_id_i)) ||
        (flush_id2_valid_i && (commit_id_r == flush_id2_i)) ||
        (flush_id3_valid_i && (commit_id_r == flush_id3_i)) ||
        (flush_id4_valid_i && (commit_id_r == flush_id4_i)) ||
        (flush_id5_valid_i && (commit_id_r == flush_id5_i));
    wire commit2_flush_hit =
        flush_mask_i[commit2_id_r] ||
        (flush_id_valid_i && (commit2_id_r == flush_id_i)) ||
        (flush_id2_valid_i && (commit2_id_r == flush_id2_i)) ||
        (flush_id3_valid_i && (commit2_id_r == flush_id3_i)) ||
        (flush_id4_valid_i && (commit2_id_r == flush_id4_i)) ||
        (flush_id5_valid_i && (commit2_id_r == flush_id5_i));

    assign commit_valid_r = commit_valid_sel && !commit_flush_hit;
    assign commit2_valid_r = commit2_valid_sel && !commit2_flush_hit;

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if ($test$plusargs("dual_dbg") &&
            (lsu_active || div_active ||
             (commit_valid_sel &&
              ((commit_id_r == lsu_commit_id_i) ||
               (commit_id_r == div_commit_id_i))) ||
             (commit2_valid_sel &&
              ((commit2_id_r == lsu_commit_id_i) ||
               (commit2_id_r == div_commit_id_i))))) begin
            $display("WBU_LD_DIV t=%0t lsu=%0b lcid=%0d lrd=%0d ldata=0x%08h div=%0b dcid=%0d drd=%0d ddata=0x%08h sel0_l/d=%0b/%0b sel1_l/d=%0b/%0b c0=%0b/%0d fl0=%0b c1=%0b/%0d fl1=%0b latest_l=%0b latest_d=%0b",
                     $time, lsu_active, lsu_commit_id_i, lsu_reg_waddr_i,
                     lsu_reg_wdata_i, div_active, div_commit_id_i,
                     div_reg_waddr_i, div_reg_wdata_i, lsu_sel0, div_sel0,
                     1'b0, div_sel1, commit_valid_sel, commit_id_r,
                     commit_flush_hit, commit2_valid_sel, commit2_id_r,
                     commit2_flush_hit, wb_slot_latest[lsu_commit_id_i],
                     wb_slot_latest[div_commit_id_i]);
        end
        if ($test$plusargs("dual_dbg") &&
            (alu1_active || alu1_fifo_push || alu1_fifo_en ||
             (commit_valid_sel && (commit_id_r == alu1_commit_id_i)) ||
             (commit2_valid_sel && (commit2_id_r == alu1_commit_id_i)))) begin
            $display("WBU_ALU1 t=%0t active=%0b cid_in=%0d rd_in=%0d data_in=0x%08h en=%0b fifo_push=%0b fifo_en=%0b sel0=%0b sel1=%0b c0=%0b/%0d fl0=%0b c1=%0b/%0d fl1=%0b latest=%0b",
                     $time, alu1_active, alu1_commit_id_i, alu1_reg_waddr_i,
                     alu1_reg_wdata_i, alu1_en, alu1_fifo_push, alu1_fifo_en,
                     alu1_sel0 || alu1_fifo_sel0, alu1_sel1 || alu1_fifo_sel1,
                     commit_valid_sel, commit_id_r, commit_flush_hit,
                     commit2_valid_sel, commit2_id_r, commit2_flush_hit,
                     wb_slot_latest[alu1_commit_id_i]);
        end
    end
`endif

    integer wb_slot_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_slot_valid <= {WB_SLOT_COUNT{1'b0}};
            wb_slot_latest <= {WB_SLOT_COUNT{1'b0}};
        end else begin
            if (commit_valid_r) begin
                wb_slot_valid[commit_id_r] <= 1'b0;
                wb_slot_latest[commit_id_r] <= 1'b0;
            end
            if (commit2_valid_r) begin
                wb_slot_valid[commit2_id_r] <= 1'b0;
                wb_slot_latest[commit2_id_r] <= 1'b0;
            end
            if (flush_id_valid_i) begin
                wb_slot_valid[flush_id_i] <= 1'b0;
                wb_slot_latest[flush_id_i] <= 1'b0;
            end
            if (flush_id2_valid_i) begin
                wb_slot_valid[flush_id2_i] <= 1'b0;
                wb_slot_latest[flush_id2_i] <= 1'b0;
            end
            if (flush_id3_valid_i) begin
                wb_slot_valid[flush_id3_i] <= 1'b0;
                wb_slot_latest[flush_id3_i] <= 1'b0;
            end
            if (flush_id4_valid_i) begin
                wb_slot_valid[flush_id4_i] <= 1'b0;
                wb_slot_latest[flush_id4_i] <= 1'b0;
            end
            if (flush_id5_valid_i) begin
                wb_slot_valid[flush_id5_i] <= 1'b0;
                wb_slot_latest[flush_id5_i] <= 1'b0;
            end
            for (wb_slot_i = 0; wb_slot_i < WB_SLOT_COUNT;
                 wb_slot_i = wb_slot_i + 1) begin
                if (flush_mask_i[wb_slot_i]) begin
                    wb_slot_valid[wb_slot_i] <= 1'b0;
                    wb_slot_latest[wb_slot_i] <= 1'b0;
                end
            end

            if (alloc_valid_i && (alloc_waddr_i != `ZeroReg)) begin
                for (wb_slot_i = 0; wb_slot_i < WB_SLOT_COUNT; wb_slot_i = wb_slot_i + 1) begin
                    if (wb_slot_valid[wb_slot_i] &&
                        (wb_slot_waddr[wb_slot_i] == alloc_waddr_i)) begin
                        wb_slot_latest[wb_slot_i] <= 1'b0;
                    end
                end
                wb_slot_valid[alloc_commit_id_i] <= 1'b1;
                wb_slot_latest[alloc_commit_id_i] <= 1'b1;
            end

            if (alloc2_valid_i && (alloc2_waddr_i != `ZeroReg)) begin
                for (wb_slot_i = 0; wb_slot_i < WB_SLOT_COUNT; wb_slot_i = wb_slot_i + 1) begin
                    if (wb_slot_valid[wb_slot_i] &&
                        (wb_slot_waddr[wb_slot_i] == alloc2_waddr_i)) begin
                        wb_slot_latest[wb_slot_i] <= 1'b0;
                    end
                end
                wb_slot_valid[alloc2_commit_id_i] <= 1'b1;
                wb_slot_latest[alloc2_commit_id_i] <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (alloc_valid_i && (alloc_waddr_i != `ZeroReg)) begin
            wb_slot_waddr[alloc_commit_id_i] <= alloc_waddr_i;
        end
        if (alloc2_valid_i && (alloc2_waddr_i != `ZeroReg)) begin
            wb_slot_waddr[alloc2_commit_id_i] <= alloc2_waddr_i;
        end
    end

    // === 写回输出一级流水寄存器 ===
    reg [`REG_DATA_WIDTH-1:0] reg_wdata_ff;
    reg [`REG_ADDR_WIDTH-1:0] reg_waddr_ff;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_ff;
    reg reg_we_ff;
    reg commit_valid_ff;
    reg [`REG_DATA_WIDTH-1:0] reg2_wdata_ff;
    reg [`REG_ADDR_WIDTH-1:0] reg2_waddr_ff;
    reg [`COMMIT_ID_WIDTH-1:0] commit2_id_ff;
    reg reg2_we_ff;
    reg commit2_valid_ff;

    // csr输出打一拍
    reg csr_we_ff;
    reg [`REG_DATA_WIDTH-1:0] csr_wdata_ff;
    reg [`BUS_ADDR_WIDTH-1:0] csr_waddr_ff;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reg_we_ff       <= 1'b0;
            commit_valid_ff <= 1'b0;
            reg2_we_ff       <= 1'b0;
            commit2_valid_ff <= 1'b0;
            csr_we_ff       <= 1'b0;
        end else begin
            reg_we_ff       <= reg_we_r && !commit_flush_hit;
            commit_valid_ff <= commit_valid_r;
            reg2_we_ff       <= reg2_we_r && !commit2_flush_hit;
            commit2_valid_ff <= commit2_valid_r;
            csr_we_ff       <= csr_reg_active ? (csr_en && csr_we_i) : csr_we_i;
        end
    end

    always_ff @(posedge clk) begin
        reg_wdata_ff <= reg_wdata_r;
        reg_waddr_ff <= reg_waddr_r;
        commit_id_ff <= commit_id_r;
        reg2_wdata_ff <= reg2_wdata_r;
        reg2_waddr_ff <= reg2_waddr_r;
        commit2_id_ff <= commit2_id_r;
        csr_wdata_ff <= csr_wdata_i;
        csr_waddr_ff <= csr_waddr_i;
    end

    // 输出到寄存器文件的信号（改为流水寄存器输出）
    assign reg_we_o      = reg_we_ff;
    assign reg_wdata_o   = reg_wdata_ff;
    assign reg_waddr_o   = reg_waddr_ff;
    assign reg2_we_o     = reg2_we_ff;
    assign reg2_wdata_o  = reg2_wdata_ff;
    assign reg2_waddr_o  = reg2_waddr_ff;

    // CSR寄存器写回信号打一拍输出
    assign csr_we_o      = csr_we_ff;
    assign csr_wdata_o   = csr_wdata_ff;
    assign csr_waddr_o   = csr_waddr_ff;

    // 长指令完成信号（改为流水寄存器输出）
    assign commit_valid_o = commit_valid_ff;
    assign commit_id_o    = commit_id_ff;
    assign commit2_valid_o = commit2_valid_ff;
    assign commit2_id_o    = commit2_id_ff;

endmodule
