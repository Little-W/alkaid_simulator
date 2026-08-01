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

// 保留栈FIFO模块 - 用于暂存idu输入信号
module inst_reserve_stack #(
    parameter FIFO_DEPTH = 4,
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2
) (
    input wire clk,
    input wire rst_n,

    // FIFO控制信号
    input  wire push_req_i,
    input  wire fifo_stall_i,
    input  wire fifo_flush_i,
    output wire fifo_full_o,

    // from if_id
    input wire [`INST_DATA_WIDTH-1:0] inst_i,            // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,       // 指令地址
    input wire                        inst_len_2_i,
    input wire                        pred_taken_i,
    input wire                        is_pred_branch_i,  // 预测分支指令标志
    input wire                        is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]     pred_ghr_i,
    input wire                        inst_valid_i,      // 指令有效

    // 输出信号组
    output wire [`INST_DATA_WIDTH-1:0] inst_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire                        inst_len_2_o,
    output wire                        pred_taken_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,
    output wire                        inst_valid_o
);

    generate
        // P3 keeps a local fall-through boundary.  A single elastic skid
        // entry captures the first IFU token once dispatch blocks, then
        // asserts local backpressure.  Unlike the direct-ID experiment this
        // does not let a late ID stall become a wide IFU payload enable.
        // The depth-2 and depth-3 implementations remain unchanged for
        // profiles that select them.
        if (FIFO_DEPTH == 1) begin : gen_depth1_skid
            reg                         skid_valid_q;
            reg [`INST_DATA_WIDTH-1:0]  skid_inst_q;
            reg [`INST_ADDR_WIDTH-1:0]  skid_inst_addr_q;
            reg                         skid_inst_len_2_q;
            reg                         skid_pred_taken_q;
            reg                         skid_is_pred_branch_q;
            reg                         skid_is_pred_jalr_q;
            reg [`INST_ADDR_WIDTH-1:0]  skid_pred_target_q;
            reg [BPU_GHR_BITS-1:0]      skid_pred_ghr_q;

            wire skid_can_drain = !fifo_stall_i;
            wire skid_capture_i = inst_valid_i &&
                                  (skid_valid_q ? skid_can_drain :
                                                  !skid_can_drain);

            assign fifo_full_o = skid_valid_q && !skid_can_drain;
            assign inst_o = skid_valid_q ? skid_inst_q : inst_i;
            assign inst_addr_o = skid_valid_q ? skid_inst_addr_q : inst_addr_i;
            assign is_pred_branch_o = skid_valid_q ? skid_is_pred_branch_q :
                                                      is_pred_branch_i;
            assign is_pred_jalr_o = skid_valid_q ? skid_is_pred_jalr_q :
                                                    is_pred_jalr_i;
            assign pred_target_o = skid_valid_q ? skid_pred_target_q :
                                                  pred_target_i;
            assign inst_valid_o = skid_valid_q ? 1'b1 : inst_valid_i;

            if (ENABLE_C) begin : gen_depth1_c_meta
                assign inst_len_2_o = skid_valid_q ? skid_inst_len_2_q :
                                                     inst_len_2_i;
            end else begin : gen_depth1_no_c_meta
                assign inst_len_2_o = 1'b0;
            end

            if (ENABLE_BPU_ENHANCED) begin : gen_depth1_enhanced_meta
                assign pred_taken_o = skid_valid_q ? skid_pred_taken_q :
                                                      pred_taken_i;
                assign pred_ghr_o = skid_valid_q ? skid_pred_ghr_q :
                                                    pred_ghr_i;
            end else begin : gen_depth1_no_enhanced_meta
                assign pred_taken_o = 1'b0;
                assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
            end

            // Only the validity state is reset or flushed.  The saved token
            // is written solely when the local buffer accepts a token.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    skid_valid_q <= 1'b0;
                end else if (fifo_flush_i) begin
                    skid_valid_q <= 1'b0;
                end else if (skid_capture_i) begin
                    skid_valid_q           <= 1'b1;
                    skid_inst_q            <= inst_i;
                    skid_inst_addr_q       <= inst_addr_i;
                    skid_inst_len_2_q      <= inst_len_2_i;
                    skid_pred_taken_q      <= pred_taken_i;
                    skid_is_pred_branch_q  <= is_pred_branch_i;
                    skid_is_pred_jalr_q    <= is_pred_jalr_i;
                    skid_pred_target_q     <= pred_target_i;
                    skid_pred_ghr_q        <= pred_ghr_i;
                end else if (skid_valid_q && skid_can_drain) begin
                    skid_valid_q <= 1'b0;
                end
            end
        end else if (FIFO_DEPTH == 2) begin : gen_depth2
            typedef struct packed {
                logic [`INST_DATA_WIDTH-1:0] inst;
                logic [`INST_ADDR_WIDTH-1:0] inst_addr;
                logic                        inst_len_2;
                logic                        is_pred_branch;
                logic                        is_pred_jalr;
                logic [`INST_ADDR_WIDTH-1:0] pred_target;
            } fifo_data_t;

            localparam int FIFO_DATA_WIDTH = $bits(fifo_data_t);

            reg [1:0] fifo_count;
            reg       wr_ptr;
            reg       rd_ptr;
            reg       fifo_full_r;
            (* ram_style = "distributed" *) reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];

            wire fifo_empty = (fifo_count == 2'd0);
            wire fifo_full = (fifo_count == 2'd2);
            wire push_en = inst_valid_i && (push_req_i || !fifo_empty);
            wire pop_en = !fifo_empty && !fifo_stall_i;
            wire push_do = push_en && !fifo_full;
            wire [1:0] fifo_op = {push_do, pop_en};

            fifo_data_t input_data;
            assign input_data.inst           = inst_i;
            assign input_data.inst_addr      = inst_addr_i;
            assign input_data.is_pred_branch = is_pred_branch_i;
            assign input_data.is_pred_jalr   = is_pred_jalr_i;
            assign input_data.pred_target    = pred_target_i;

            fifo_data_t output_data;
            assign output_data = fifo_empty ? input_data : fifo_data_t'(fifo_mem[rd_ptr]);

            assign inst_o           = output_data.inst;
            assign inst_addr_o      = output_data.inst_addr;
            assign is_pred_branch_o = output_data.is_pred_branch;
            assign is_pred_jalr_o   = output_data.is_pred_jalr;
            assign pred_target_o    = output_data.pred_target;
            assign inst_valid_o     = fifo_empty ? inst_valid_i : 1'b1;
            assign fifo_full_o      = fifo_full_r;

            if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta
                reg meta_pred_taken [0:1];
                reg [BPU_GHR_BITS-1:0] meta_pred_ghr [0:1];

                always_ff @(posedge clk) begin
                    if (push_do) begin
                        meta_pred_taken[wr_ptr] <= pred_taken_i;
                        meta_pred_ghr[wr_ptr] <= pred_ghr_i;
                    end
                end

                assign pred_taken_o =
                    fifo_empty ? pred_taken_i : meta_pred_taken[rd_ptr];
                assign pred_ghr_o =
                    fifo_empty ? pred_ghr_i : meta_pred_ghr[rd_ptr];
            end else begin : gen_no_enhanced_meta
                assign pred_taken_o = 1'b0;
                assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
            end

            if (ENABLE_C) begin : gen_c_len
                assign input_data.inst_len_2 = inst_len_2_i;
                assign inst_len_2_o = output_data.inst_len_2;
            end else begin : gen_no_c_len
                assign input_data.inst_len_2 = 1'b0;
                assign inst_len_2_o = 1'b0;
            end

            always_ff @(posedge clk) begin
                if (push_do) begin
                    fifo_mem[wr_ptr] <= input_data;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo_count <= 2'd0;
                    wr_ptr <= 1'b0;
                    rd_ptr <= 1'b0;
                    fifo_full_r <= 1'b0;
                end else if (fifo_flush_i) begin
                    fifo_count <= 2'd0;
                    wr_ptr <= 1'b0;
                    rd_ptr <= 1'b0;
                    fifo_full_r <= 1'b0;
                end else begin
                    case (fifo_op)
                        2'b10: begin
                            wr_ptr <= ~wr_ptr;
                            fifo_count <= fifo_count + 2'd1;
                            fifo_full_r <= ((fifo_count + 2'd1) == 2'd2);
                        end
                        2'b01: begin
                            rd_ptr <= ~rd_ptr;
                            fifo_count <= fifo_count - 2'd1;
                            fifo_full_r <= 1'b0;
                        end
                        2'b11: begin
                            wr_ptr <= ~wr_ptr;
                            rd_ptr <= ~rd_ptr;
                            fifo_full_r <= fifo_full;
                        end
                        default: begin
                            fifo_full_r <= fifo_full;
                        end
                    endcase
                end
            end
        end else if (FIFO_DEPTH == 3) begin : gen_depth3_ring
            // The decoder and ID sideband use independent asynchronous read
            // pointers.  Keeping both reads on one packed memory duplicates
            // every stored bit in distributed RAM.  Split the instruction
            // and sideband so each bit has only the read port it needs.
            localparam int SIDEBAND_BASE_WIDTH =
                `INST_ADDR_WIDTH + 2 + `INST_ADDR_WIDTH;
            localparam int SIDEBAND_LEN_WIDTH = ENABLE_C ? 1 : 0;
            localparam int SIDEBAND_ENH_WIDTH =
                ENABLE_BPU_ENHANCED ? (1 + BPU_GHR_BITS) : 0;
            localparam int SIDEBAND_WIDTH =
                SIDEBAND_BASE_WIDTH + SIDEBAND_LEN_WIDTH +
                SIDEBAND_ENH_WIDTH;
            localparam int SIDEBAND_PRED_TARGET_LSB = 0;
            localparam int SIDEBAND_IS_PRED_JALR_BIT = `INST_ADDR_WIDTH;
            localparam int SIDEBAND_IS_PRED_BRANCH_BIT =
                SIDEBAND_IS_PRED_JALR_BIT + 1;
            localparam int SIDEBAND_INST_ADDR_LSB =
                SIDEBAND_IS_PRED_BRANCH_BIT + 1;
            localparam int SIDEBAND_INST_LEN_2_BIT = SIDEBAND_BASE_WIDTH;
            localparam int SIDEBAND_ENH_LSB =
                SIDEBAND_BASE_WIDTH + SIDEBAND_LEN_WIDTH;
            // The hazard decision arrives late.  Force the four local ring
            // state registers to use D-input hold muxes, rather than making
            // that decision a shared dedicated-CE endpoint.
            reg [1:0] fifo_count;
            reg [1:0] wr_ptr;
            reg [1:0] rd_ptr;
            // A raw redirect is late in the cycle.  Terminate it at this
            // narrow token and make the stored ring state unobservable for
            // the following cycle.  The token cycle then materializes the
            // same state that an empty ring would produce from that cycle's
            // push/pop traffic, keeping redirect off count and pointer cones.
            reg flush_pending_q;
            // The instruction read fans out through a full decoder, while the
            // remaining prediction/address payload feeds independent ID-pipe
            // lanes.  Give the instruction LUTRAM bits their own local read
            // pointer copy so one two-bit address does not drive every bit of
            // the wide FIFO.  This copy needs no reset: an empty ring ignores
            // its RAM output and the first retained push re-bases it to wr_ptr.
            reg [1:0] inst_rd_ptr;
            (* ram_style = "distributed" *)
            reg [`INST_DATA_WIDTH-1:0] fifo_inst_mem [0:2];
            (* ram_style = "distributed" *)
            reg [SIDEBAND_WIDTH-1:0] fifo_sideband_mem [0:2];

            function automatic [1:0] ptr_inc3;
                input [1:0] ptr;
                begin
                    ptr_inc3 = (ptr == 2'd2) ? 2'd0 : (ptr + 2'd1);
                end
            endfunction

            wire fifo_empty = flush_pending_q || (fifo_count == 2'd0);
            wire fifo_full = !flush_pending_q && (fifo_count == 2'd3);
            wire push_en = inst_valid_i && (push_req_i || !fifo_empty);
            wire pop_en = !fifo_empty && !fifo_stall_i;
            wire push_do = push_en && !fifo_full;
            // While the ring is empty, the input is already available through
            // the pass-through mux.  Writing that same input speculatively is
            // harmless: occupancy and pointers remain unchanged, and the first
            // retained push overwrites this slot before it can be read.  This
            // keeps the physical RAM WE off the late push_req_i/fifo_empty cone.
            wire fifo_mem_wr_en = inst_valid_i && !fifo_full;
            wire [1:0] fifo_op = {push_do, pop_en};

            wire [SIDEBAND_WIDTH-1:0] input_sideband;
            assign input_sideband[
                SIDEBAND_PRED_TARGET_LSB +: `INST_ADDR_WIDTH] = pred_target_i;
            assign input_sideband[SIDEBAND_IS_PRED_JALR_BIT] = is_pred_jalr_i;
            assign input_sideband[SIDEBAND_IS_PRED_BRANCH_BIT] =
                is_pred_branch_i;
            assign input_sideband[
                SIDEBAND_INST_ADDR_LSB +: `INST_ADDR_WIDTH] = inst_addr_i;

            wire [SIDEBAND_WIDTH-1:0] fifo_sideband_data =
                fifo_sideband_mem[rd_ptr];

            assign inst_o = fifo_empty ? inst_i : fifo_inst_mem[inst_rd_ptr];
            assign inst_addr_o = fifo_empty ? inst_addr_i :
                fifo_sideband_data[
                    SIDEBAND_INST_ADDR_LSB +: `INST_ADDR_WIDTH];
            assign is_pred_branch_o = fifo_empty ? is_pred_branch_i :
                fifo_sideband_data[SIDEBAND_IS_PRED_BRANCH_BIT];
            assign is_pred_jalr_o = fifo_empty ? is_pred_jalr_i :
                fifo_sideband_data[SIDEBAND_IS_PRED_JALR_BIT];
            assign pred_target_o = fifo_empty ? pred_target_i :
                fifo_sideband_data[
                    SIDEBAND_PRED_TARGET_LSB +: `INST_ADDR_WIDTH];

            if (ENABLE_C) begin : gen_depth3_c_meta
                assign input_sideband[SIDEBAND_INST_LEN_2_BIT] = inst_len_2_i;
                assign inst_len_2_o = fifo_empty ? inst_len_2_i :
                    fifo_sideband_data[SIDEBAND_INST_LEN_2_BIT];
            end else begin : gen_depth3_no_c_meta
                assign inst_len_2_o = 1'b0;
            end

            if (ENABLE_BPU_ENHANCED) begin : gen_depth3_enhanced_meta
                assign input_sideband[SIDEBAND_ENH_LSB] = pred_taken_i;
                assign input_sideband[
                    SIDEBAND_ENH_LSB + 1 +: BPU_GHR_BITS] = pred_ghr_i;
                assign pred_taken_o = fifo_empty ? pred_taken_i :
                    fifo_sideband_data[SIDEBAND_ENH_LSB];
                assign pred_ghr_o = fifo_empty ? pred_ghr_i :
                    fifo_sideband_data[
                        SIDEBAND_ENH_LSB + 1 +: BPU_GHR_BITS];
            end else begin : gen_depth3_no_enhanced_meta
                assign pred_taken_o = 1'b0;
                assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
            end
            assign inst_valid_o     = fifo_empty ? inst_valid_i : 1'b1;
            assign fifo_full_o      = fifo_full;

            always_ff @(posedge clk) begin
                if (fifo_mem_wr_en) begin
                    fifo_inst_mem[wr_ptr] <= inst_i;
                    fifo_sideband_mem[wr_ptr] <= input_sideband;
                end
            end


            // flush_pending_q makes the ring logically empty.  Ring pointers
            // are don't-care in that state, so a retained push re-bases both
            // read pointers onto the current write slot before exposing the
            // newly materialized entry.  No pointer consumes the raw flush.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wr_ptr <= 2'd0;
                    rd_ptr <= 2'd0;
                end else begin
                    unique case (fifo_op)
                        2'b10: begin
                            if (fifo_empty) begin
                                rd_ptr <= wr_ptr;
                            end
                            wr_ptr <= ptr_inc3(wr_ptr);
                        end
                        2'b01: begin
                            rd_ptr <= ptr_inc3(rd_ptr);
                        end
                        2'b11: begin
                            wr_ptr <= ptr_inc3(wr_ptr);
                            rd_ptr <= ptr_inc3(rd_ptr);
                        end
                        default: begin end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                unique case (fifo_op)
                    2'b10: begin
                        if (fifo_empty) begin
                            inst_rd_ptr <= wr_ptr;
                        end
                    end
                    2'b01, 2'b11: begin
                        inst_rd_ptr <= ptr_inc3(inst_rd_ptr);
                    end
                    default: begin end
                endcase
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    flush_pending_q <= 1'b0;
                end else begin
                    flush_pending_q <= fifo_flush_i;
                end
            end


            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo_count <= 2'd0;
                end else begin
                    // During the token cycle fifo_empty is true, so pop_do is
                    // impossible.  Materialize occupancy from an empty base:
                    // a stalled valid input becomes the sole queued entry;
                    // an unstalled input remains the existing pass-through.
                    // Consecutive raw flushes keep this state masked until the
                    // final token cycle performs the same repair again.
                    unique case (fifo_op)
                        2'b10: fifo_count <= flush_pending_q ? 2'd1 :
                                                             fifo_count + 2'd1;
                        2'b01: fifo_count <= fifo_count - 2'd1;
                        default: fifo_count <= flush_pending_q ? 2'd0 :
                                                               fifo_count;
                    endcase
                end
            end
        end else begin : gen_generic
            // FIFO状态信号
            localparam PTR_WIDTH = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH);
            localparam COUNT_WIDTH = $clog2(FIFO_DEPTH) + 1;

            reg  [       COUNT_WIDTH-1:0] fifo_count;
            reg  [         PTR_WIDTH-1:0] wr_ptr;
            reg  [         PTR_WIDTH-1:0] rd_ptr;
            reg                           fifo_full_r;

            // FIFO满和空状态
            wire                          fifo_empty = (fifo_count == 0);
            wire                          fifo_full = (fifo_count == FIFO_DEPTH);

            // 推入和弹出条件
            wire                          push_en = inst_valid_i && (push_req_i || !fifo_empty);
            wire                          pop_en = !fifo_empty && !fifo_stall_i;
            wire                          push_do = push_en && !fifo_full;
            // FIFO操作控制
            wire [                   1:0] fifo_op = {push_do, pop_en};

            // 打包输入数据结构
            typedef struct packed {
                logic [`INST_DATA_WIDTH-1:0] inst;
                logic [`INST_ADDR_WIDTH-1:0] inst_addr;
                logic                        inst_len_2;
                logic                        is_pred_branch;
                logic                        is_pred_jalr;
                logic [`INST_ADDR_WIDTH-1:0] pred_target;
            } fifo_data_t;

            // FIFO存储器
            localparam int FIFO_DATA_WIDTH = $bits(fifo_data_t);
            fifo_data_t fifo_mem [0:FIFO_DEPTH-1];

            function automatic [PTR_WIDTH-1:0] ptr_inc;
                input [PTR_WIDTH-1:0] ptr;
                begin
                    if (FIFO_DEPTH <= 1) begin
                        ptr_inc = {PTR_WIDTH{1'b0}};
                    end else if ((FIFO_DEPTH & (FIFO_DEPTH - 1)) == 0) begin
                        ptr_inc = ptr + 1'd1;
                    end else begin
                        ptr_inc = (ptr == FIFO_DEPTH - 1) ? {PTR_WIDTH{1'b0}} : (ptr + 1'd1);
                    end
                end
            endfunction

            // 输入数据打包
            fifo_data_t input_data;
            assign input_data.inst           = inst_i;
            assign input_data.inst_addr      = inst_addr_i;
            assign input_data.is_pred_branch = is_pred_branch_i;
            assign input_data.is_pred_jalr   = is_pred_jalr_i;
            assign input_data.pred_target    = pred_target_i;

            // FIFO输出数据
            fifo_data_t output_data;

            // 输出逻辑：FIFO为空时直连输入，否则输出FIFO数据
            assign output_data      = fifo_empty ? input_data : fifo_data_t'(fifo_mem[rd_ptr]);

            // 解包输出数据
            assign inst_o           = output_data.inst;
            assign inst_addr_o      = output_data.inst_addr;
            assign is_pred_branch_o = output_data.is_pred_branch;
            assign is_pred_jalr_o   = output_data.is_pred_jalr;
            assign pred_target_o    = output_data.pred_target;
            assign inst_valid_o     = fifo_empty ? inst_valid_i : 1'b1;

            if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta
                reg meta_pred_taken [0:FIFO_DEPTH-1];
                reg [BPU_GHR_BITS-1:0] meta_pred_ghr [0:FIFO_DEPTH-1];

                always_ff @(posedge clk) begin
                    if (fifo_op[1]) begin
                        meta_pred_taken[wr_ptr] <= pred_taken_i;
                        meta_pred_ghr[wr_ptr] <= pred_ghr_i;
                    end
                end

                assign pred_taken_o =
                    fifo_empty ? pred_taken_i : meta_pred_taken[rd_ptr];
                assign pred_ghr_o =
                    fifo_empty ? pred_ghr_i : meta_pred_ghr[rd_ptr];
            end else begin : gen_no_enhanced_meta
                assign pred_taken_o = 1'b0;
                assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
            end

            if (ENABLE_C) begin : gen_c_len
                assign input_data.inst_len_2 = inst_len_2_i;
                assign inst_len_2_o = output_data.inst_len_2;
            end else begin : gen_no_c_len
                assign input_data.inst_len_2 = 1'b0;
                assign inst_len_2_o = 1'b0;
            end

            // FIFO满状态输出
            assign fifo_full_o      = fifo_full_r;

            genvar fifo_mem_i;
            for (fifo_mem_i = 0; fifo_mem_i < FIFO_DEPTH; fifo_mem_i = fifo_mem_i + 1) begin : gen_fifo_mem_regs
                localparam logic [PTR_WIDTH-1:0] FIFO_MEM_IDX = fifo_mem_i;

                always_ff @(posedge clk) begin
                    if (fifo_op[1] && (wr_ptr == FIFO_MEM_IDX)) begin
                        fifo_mem[fifo_mem_i] <= input_data;
                    end
                end
            end

            // FIFO控制逻辑
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo_count <= 0;
                    wr_ptr     <= 0;
                    rd_ptr     <= 0;
                    fifo_full_r <= 1'b0;
                end else if (fifo_flush_i) begin
                    fifo_count <= 0;
                    wr_ptr     <= 0;
                    rd_ptr     <= 0;
                    fifo_full_r <= 1'b0;
                end else begin
                    // 处理FIFO推入和弹出
                    case (fifo_op)
                        2'b10: begin  // 只推入
                            wr_ptr           <= ptr_inc(wr_ptr);
                            fifo_count <= fifo_count + 1'd1;
                            fifo_full_r <= ((fifo_count + 1'd1) == FIFO_DEPTH);
                        end
                        2'b01: begin  // 只弹出
                            rd_ptr <= ptr_inc(rd_ptr);
                            fifo_count <= fifo_count - 1'd1;
                            fifo_full_r <= 1'b0;
                        end
                        2'b11: begin  // 同时推入和弹出
                            wr_ptr           <= ptr_inc(wr_ptr);
                            rd_ptr           <= ptr_inc(rd_ptr);
                            // fifo_count保持不变
                            fifo_full_r <= fifo_full;
                        end
                        default: begin  // 2'b00: 无操作
                            // 保持当前状态
                            fifo_full_r <= fifo_full;
                        end
                    endcase
                end
            end
        end
    endgenerate

endmodule
