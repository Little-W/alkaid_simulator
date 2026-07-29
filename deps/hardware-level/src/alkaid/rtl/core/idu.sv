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

// 指令解码单元顶层模块
// 整合id和id_ex模块
module idu #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_RV64 = 1'b0,
    parameter bit ENABLE_ZBA  = 1'b0,
    parameter bit ENABLE_ZBB  = 1'b0,
    parameter bit ENABLE_ZBS  = 1'b0,
    parameter bit ENABLE_C    = 1'b0,
    parameter bit ENABLE_A    = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2
) (
    input wire clk,
    input wire rst_n,

    // from if_id
    input wire [`INST_DATA_WIDTH-1:0] inst_i,            // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,       // 指令地址
    input wire                        inst_len_2_i,
    input wire                        pred_taken_i,
    input wire                        is_pred_branch_i,  // 添加预测分支指令标志输入
    input wire                        is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]     pred_ghr_i,
    input wire                        inst_valid_i,      // 指令有效输入

    // from ctrl
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i,  // 流水线暂停标志

    // to ex
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,  // 指令地址
    output wire inst_len_2_o,
    output wire reg_we_o,  // 写通用寄存器标志
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,  // 写通用寄存器地址
    output wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_o,  // 读通用寄存器1地址(传给EX)
    output wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_o,  // 读通用寄存器2地址(传给EX)
    // Combinational decode addresses for the instruction that will enter the
    // ID payload on the next non-stalled edge.  These narrow look-ahead ports
    // feed only the registered HDU dependency sidecar.
    output wire [`REG_ADDR_WIDTH-1:0] next_reg_waddr_o,
    output wire [`REG_ADDR_WIDTH-1:0] next_reg1_raddr_o,
    output wire [`REG_ADDR_WIDTH-1:0] next_reg2_raddr_o,
    output wire csr_we_o,  // 写CSR寄存器标志
    output wire [`REG_DATA_WIDTH-1:0] dec_imm_o,  // 立即数
    output wire [`DECINFO_WIDTH-1:0] dec_info_bus_o,  // 译码信息总线
    output wire pred_taken_o,
    output wire is_pred_branch_o,  // 添加预测分支指令标志输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0] pred_ghr_o,
    output wire inst_valid_o,  // 指令有效输出
    output wire illegal_inst_o,  // 非法指令输出
    output wire [`INST_DATA_WIDTH-1:0] inst_o,  // 指令内容输出
    output wire rs1_re_o,  // rs1寄存器是否需要访问
    output wire rs2_re_o,  // rs2寄存器是否需要
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o,  // ex单元类型输出
    output wire irs_stall_flag_o  // 指令保留栈FIFO暂停信号输出
);

    // 内部连线，连接id和id_pipe
    wire [  `INST_ADDR_WIDTH-1:0] id_inst_addr;
    wire                          id_reg_we;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg_waddr;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg1_raddr;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg2_raddr;
    wire                          id_csr_we;
    wire [ `REG_DATA_WIDTH-1:0] id_dec_imm;
    wire [    `DECINFO_WIDTH-1:0] id_dec_info_bus;
    wire                          id_illegal_inst;  // 非法指令信号
    // rs1_re/rs2_re信号连线
    wire                          id_rs1_re;
    wire                          id_rs2_re;
    wire                          id_pipe_rs1_re;
    wire                          id_pipe_rs2_re;
    wire [`EX_INFO_BUS_WIDTH-1:0] id_ex_info_bus;  // 

    wire [`INST_ADDR_WIDTH-1:0] pipe_inst_addr;
    wire                        pipe_inst_len_2;
    wire                        pipe_reg_we;
    wire [`REG_ADDR_WIDTH-1:0]  pipe_reg_waddr;
    wire [`REG_ADDR_WIDTH-1:0]  pipe_reg1_raddr;
    wire [`REG_ADDR_WIDTH-1:0]  pipe_reg2_raddr;
    wire                        pipe_csr_we;
    wire [`REG_DATA_WIDTH-1:0]  pipe_dec_imm;
    wire [`DECINFO_WIDTH-1:0]   pipe_dec_info_bus;
    wire                        pipe_pred_taken;
    wire                        pipe_is_pred_branch;
    wire                        pipe_is_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] pipe_pred_target;
    wire [BPU_GHR_BITS-1:0]     pipe_pred_ghr;
    wire                        pipe_inst_valid;
    wire                        pipe_illegal_inst;
    wire [`INST_DATA_WIDTH-1:0] pipe_inst;
    wire [`EX_INFO_BUS_WIDTH-1:0] pipe_ex_info_bus;

    assign next_reg_waddr_o  = id_reg_waddr;
    assign next_reg1_raddr_o = id_reg1_raddr;
    assign next_reg2_raddr_o = id_reg2_raddr;

    // FIFO输出信号定义
    wire [  `INST_DATA_WIDTH-1:0] fifo_inst;
    wire [  `INST_ADDR_WIDTH-1:0] fifo_inst_addr;
    wire                          fifo_inst_len_2;
    wire                          fifo_pred_taken;
    wire                          fifo_is_pred_branch;
    wire                          fifo_is_pred_jalr;
    wire [  `INST_ADDR_WIDTH-1:0] fifo_pred_target;
    wire [BPU_GHR_BITS-1:0]       fifo_pred_ghr;
    wire                          fifo_inst_valid;
    wire                          fifo_full;

    wire                          stall_idu_req;

    // FIFO控制信号（可根据实际需求调整）
    wire                          push_req;
    wire                          fifo_stall;
    wire                          fifo_flush;

    // The three-stage core holds the registered IF payload directly while
    // execute is blocked.  It therefore needs no instruction reserve stack.
    assign irs_stall_flag_o = (PIPELINE_STAGES == 3) ? 1'b0 : fifo_full;
    assign stall_idu_req = stall_flag_i[`CU_STALL_ID];
    assign push_req = (PIPELINE_STAGES == 3) ? 1'b0 : stall_idu_req;
    assign fifo_stall = (PIPELINE_STAGES == 3) ? 1'b0 : stall_idu_req;
    assign fifo_flush = stall_flag_i[`CU_FLUSH];  // 当需要flush时，FIFO也需要flush

    wire [`INST_DATA_WIDTH-1:0] decode_inst =
        (PIPELINE_STAGES == 3) ? inst_i : fifo_inst;
    wire [`INST_ADDR_WIDTH-1:0] decode_inst_addr =
        (PIPELINE_STAGES == 3) ? inst_addr_i : fifo_inst_addr;
    wire decode_inst_valid =
        (PIPELINE_STAGES == 3) ? inst_valid_i : fifo_inst_valid;

    // 实例化inst_reserve_stack FIFO
    inst_reserve_stack #(
        .FIFO_DEPTH(3),
        .ENABLE_C  (ENABLE_C),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
        .BPU_GHR_BITS(BPU_GHR_BITS)
    ) u_inst_reserve_stack (
        .clk             (clk),
        .rst_n           (rst_n),
        .push_req_i      (push_req),
        .fifo_stall_i    (fifo_stall),
        .fifo_flush_i    (fifo_flush),
        .fifo_full_o     (fifo_full),
        .inst_i          (inst_i),
        .inst_addr_i     (inst_addr_i),
        .inst_len_2_i    (inst_len_2_i),
        .pred_taken_i    (pred_taken_i),
        .is_pred_branch_i(is_pred_branch_i),
        .is_pred_jalr_i  (is_pred_jalr_i),
        .pred_target_i   (pred_target_i),
        .pred_ghr_i      (pred_ghr_i),
        .inst_valid_i    (inst_valid_i),
        .inst_o          (fifo_inst),
        .inst_addr_o     (fifo_inst_addr),
        .inst_len_2_o    (fifo_inst_len_2),
        .pred_taken_o    (fifo_pred_taken),
        .is_pred_branch_o(fifo_is_pred_branch),
        .is_pred_jalr_o  (fifo_is_pred_jalr),
        .pred_target_o   (fifo_pred_target),
        .pred_ghr_o      (fifo_pred_ghr),
        .inst_valid_o    (fifo_inst_valid)
    );

    // 实例化id模块，输入改为FIFO输出
    idu_decode #(
        .ENABLE_RV64(ENABLE_RV64),
        .ENABLE_ZBA (ENABLE_ZBA),
        .ENABLE_ZBB (ENABLE_ZBB),
        .ENABLE_ZBS (ENABLE_ZBS),
        .ENABLE_A   (ENABLE_A)
    ) u_idu_decode (
        .rst_n(rst_n),

        // from if_id (改为fifo输出)
        .inst_i      (decode_inst),
        .inst_addr_i (decode_inst_addr),
        .inst_valid_i(decode_inst_valid),

        // to regs
        .reg1_raddr_o(id_reg1_raddr),
        .reg2_raddr_o(id_reg2_raddr),
        // 
        .rs1_re_o    (id_rs1_re),
        .rs2_re_o    (id_rs2_re),

        // to id_ex
        .dec_imm_o     (id_dec_imm),
        .dec_info_bus_o(id_dec_info_bus),
        .inst_addr_o   (id_inst_addr),
        .reg_we_o      (id_reg_we),
        .reg_waddr_o   (id_reg_waddr),
        .csr_we_o      (id_csr_we),
        .illegal_inst_o(id_illegal_inst),  // 输出非法指令信号
        .ex_info_bus_o (id_ex_info_bus)    // 
    );

    generate
        if (PIPELINE_STAGES != 4) begin : gen_registered_id_issue
    idu_id_pipe #(
        .PIPELINE_STAGES(PIPELINE_STAGES),
        .ENABLE_C(ENABLE_C),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
        .BPU_GHR_BITS(BPU_GHR_BITS)
    ) u_idu_id_pipe (
        .clk  (clk),
        .rst_n(rst_n),

        // from id
        .inst_i          (fifo_inst),            // 指令内容输入
        .inst_addr_i     (id_inst_addr),
        .inst_len_2_i    (fifo_inst_len_2),
        .reg_we_i        (id_reg_we),
        .reg_waddr_i     (id_reg_waddr),
        .reg1_raddr_i    (id_reg1_raddr),
        .reg2_raddr_i    (id_reg2_raddr),
        // 
        .rs1_re          (id_rs1_re),
        .rs2_re          (id_rs2_re),
        .csr_we_i        (id_csr_we),
        .dec_info_bus_i  (id_dec_info_bus),
        .dec_imm_i       (id_dec_imm),
        .pred_taken_i    (fifo_pred_taken),
        .is_pred_branch_i(fifo_is_pred_branch),  // 改为fifo输出
        .is_pred_jalr_i  (fifo_is_pred_jalr),
        .pred_target_i   (fifo_pred_target),
        .pred_ghr_i      (fifo_pred_ghr),
        .inst_valid_i    (fifo_inst_valid),      // 改为fifo输出
        .illegal_inst_i  (id_illegal_inst),      // 非法指令输入
        .ex_info_bus_i   (id_ex_info_bus),       // 

        // from ctrl
        .stall_flag_i(stall_flag_i),

        // to ex
        .inst_addr_o     (pipe_inst_addr),
        .inst_len_2_o    (pipe_inst_len_2),
        .reg_we_o        (pipe_reg_we),
        .reg_waddr_o     (pipe_reg_waddr),
        .reg1_raddr_o    (pipe_reg1_raddr),
        .reg2_raddr_o    (pipe_reg2_raddr),
        .csr_we_o        (pipe_csr_we),
        .dec_imm_o       (pipe_dec_imm),
        .dec_info_bus_o  (pipe_dec_info_bus),
        .pred_taken_o    (pipe_pred_taken),
        .is_pred_branch_o(pipe_is_pred_branch),
        .is_pred_jalr_o  (pipe_is_pred_jalr),
        .pred_target_o   (pipe_pred_target),
        .pred_ghr_o      (pipe_pred_ghr),
        .inst_valid_o    (pipe_inst_valid),
        .illegal_inst_o  (pipe_illegal_inst),
        .inst_o          (pipe_inst),
        .rs1_re_o        (id_pipe_rs1_re),    // rs1寄存器是否需要访问
        .rs2_re_o        (id_pipe_rs2_re),    // rs2寄存器是否需要访问
        .ex_info_bus_o   (pipe_ex_info_bus)
    );
        end
    endgenerate

    // PIPELINE_STAGES=3 merges decode/issue with execute.  The instruction
    // response remains the first architectural boundary and dispatch_pipe is
    // the second; bypassing IF/ID and ID/dispatch therefore produces the
    // intended fetch+decode / execute / writeback organization.  For all
    // other legal values this mux is a constant selection of the original
    // registered payload, preserving the default five-stage cycle behavior.
    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage_decode_issue
            assign inst_addr_o = id_inst_addr;
            assign inst_len_2_o = ENABLE_C ? inst_len_2_i : 1'b0;
            assign reg_we_o = id_reg_we;
            assign reg_waddr_o = id_reg_waddr;
            assign reg1_raddr_o = id_reg1_raddr;
            assign reg2_raddr_o = id_reg2_raddr;
            assign csr_we_o = id_csr_we;
            assign dec_imm_o = id_dec_imm;
            assign dec_info_bus_o = id_dec_info_bus;
            assign pred_taken_o = ENABLE_BPU_ENHANCED ?
                (inst_valid_i && pred_taken_i) : 1'b0;
            assign is_pred_branch_o =
                inst_valid_i && is_pred_branch_i;
            assign is_pred_jalr_o = inst_valid_i && is_pred_jalr_i;
            assign pred_target_o = pred_target_i;
            assign pred_ghr_o = ENABLE_BPU_ENHANCED ?
                pred_ghr_i : {BPU_GHR_BITS{1'b0}};
            assign inst_valid_o = inst_valid_i;
            assign illegal_inst_o = inst_valid_i && id_illegal_inst;
            assign inst_o = inst_i;
            assign rs1_re_o = inst_valid_i && id_rs1_re;
            assign rs2_re_o = inst_valid_i && id_rs2_re;
            assign ex_info_bus_o = id_ex_info_bus;
        end else if (PIPELINE_STAGES == 4) begin : gen_four_stage_decode_issue
            // The registered IFU response is the IF/ID boundary. Decode and
            // hazard selection feed the compact dispatch register directly,
            // while the reserve stack continues to own stalls and flushes.
            assign inst_addr_o = id_inst_addr;
            assign inst_len_2_o = fifo_inst_len_2;
            assign reg_we_o = fifo_inst_valid && id_reg_we;
            assign reg_waddr_o = id_reg_waddr;
            assign reg1_raddr_o = id_reg1_raddr;
            assign reg2_raddr_o = id_reg2_raddr;
            assign csr_we_o = fifo_inst_valid && id_csr_we;
            assign dec_imm_o = id_dec_imm;
            assign dec_info_bus_o = id_dec_info_bus;
            assign pred_taken_o = fifo_inst_valid && fifo_pred_taken;
            assign is_pred_branch_o =
                fifo_inst_valid && fifo_is_pred_branch;
            assign is_pred_jalr_o =
                fifo_inst_valid && fifo_is_pred_jalr;
            assign pred_target_o = fifo_pred_target;
            assign pred_ghr_o = fifo_pred_ghr;
            assign inst_valid_o = fifo_inst_valid;
            assign illegal_inst_o =
                fifo_inst_valid && id_illegal_inst;
            assign inst_o = fifo_inst;
            assign rs1_re_o = fifo_inst_valid && id_rs1_re;
            assign rs2_re_o = fifo_inst_valid && id_rs2_re;
            assign ex_info_bus_o = id_ex_info_bus;
        end else begin : gen_registered_decode_issue
            assign inst_addr_o = pipe_inst_addr;
            assign inst_len_2_o = pipe_inst_len_2;
            assign reg_we_o = pipe_reg_we;
            assign reg_waddr_o = pipe_reg_waddr;
            assign reg1_raddr_o = pipe_reg1_raddr;
            assign reg2_raddr_o = pipe_reg2_raddr;
            assign csr_we_o = pipe_csr_we;
            assign dec_imm_o = pipe_dec_imm;
            assign dec_info_bus_o = pipe_dec_info_bus;
            assign pred_taken_o = pipe_pred_taken;
            assign is_pred_branch_o = pipe_is_pred_branch;
            assign is_pred_jalr_o = pipe_is_pred_jalr;
            assign pred_target_o = pipe_pred_target;
            assign pred_ghr_o = pipe_pred_ghr;
            assign inst_valid_o = pipe_inst_valid;
            assign illegal_inst_o = pipe_illegal_inst;
            assign inst_o = pipe_inst;
            assign rs1_re_o = id_pipe_rs1_re;
            assign rs2_re_o = id_pipe_rs2_re;
            assign ex_info_bus_o = pipe_ex_info_bus;
        end
    endgenerate

endmodule
