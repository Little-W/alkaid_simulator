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

// core local interruptor module
module clint #(
    parameter int PIPELINE_STAGES = 5
) (

    input wire clk,
    input wire rst_n,

    // from id
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,
    input wire [ `REG_DATA_WIDTH-1:0] inst_data_i,  // 非法指令内容
    input wire                        inst_valid_i, // 指令有效标志

    // from ex
    input wire                        jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,
    input wire                        atom_opt_busy_i, // 原子操作忙标志

    // 添加系统操作输入端口
    input wire sys_op_ecall_i,
    input wire sys_op_ebreak_i,
    input wire sys_op_mret_i,
    input wire illegal_inst_i,     // 非法指令
    input wire misaligned_load_i,  // Misaligned Load异常输入端口
    input wire misaligned_store_i, // Misaligned Store异常输入端口

    // 非对齐取指异常相关端口
    input wire misaligned_fetch_i,  // 非对齐取指异常输入端口

    // === 外部中断输入 ===
    input wire ext_int_req_i,

    // from ctrl
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i,

    // from csr_reg
    input wire [`REG_DATA_WIDTH-1:0] data_i,
    input wire [`REG_DATA_WIDTH-1:0] csr_mtvec,
    input wire [`REG_DATA_WIDTH-1:0] csr_mepc,
    input wire [`REG_DATA_WIDTH-1:0] csr_mstatus,
    input wire [`REG_DATA_WIDTH-1:0] csr_mie,

    // EXU暂停信号输入
    input wire exu_stall_i,

    // to csr_reg
    output reg                       we_o,
    output reg [`BUS_ADDR_WIDTH-1:0] waddr_o,
    output reg [`BUS_ADDR_WIDTH-1:0] raddr_o,
    output reg [`REG_DATA_WIDTH-1:0] data_o,

    // to ex
    output reg  [`INST_ADDR_WIDTH-1:0] int_addr_o,
    output reg                         int_jump_o,
    output wire                        int_assert_o, // 中断断言输出信号

    // === AXI4-Lite slave interface for clint_swi ===
    input  wire                                 S_AXI_ACLK,
    input  wire                                 S_AXI_ARESETN,
    input  wire [  `CLINT_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
    input  wire [                          2:0] S_AXI_AWPROT,
    input  wire                                 S_AXI_AWVALID,
    output wire                                 S_AXI_AWREADY,
    input  wire [  `CLINT_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
    input  wire [(`CLINT_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                                 S_AXI_WVALID,
    output wire                                 S_AXI_WREADY,
    output wire [                          1:0] S_AXI_BRESP,
    output wire                                 S_AXI_BVALID,
    input  wire                                 S_AXI_BREADY,
    input  wire [  `CLINT_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
    input  wire [                          2:0] S_AXI_ARPROT,
    input  wire                                 S_AXI_ARVALID,
    output wire                                 S_AXI_ARREADY,
    output wire [  `CLINT_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
    output wire [                          1:0] S_AXI_RRESP,
    output wire                                 S_AXI_RVALID,
    input  wire                                 S_AXI_RREADY
);

    // 合并后的中断状态机类型定义
    typedef enum logic [6:0] {
        S_INT_IDLE         = 7'b0000001,
        S_INT_MEPC         = 7'b0001000,
        S_INT_MSTATUS      = 7'b0010000,
        S_INT_MTVAL        = 7'b0100000,
        S_INT_MCAUSE       = 7'b1000000,
        S_INT_MSTATUS_MRET = 7'b0000011
    } int_state_e;

    int_state_e                        int_state;  // 合并后的状态机

    // Capture the three possible resume-PC payloads while the interrupt state
    // machine is idle.  The late exception/branch decision is retained only
    // as registered metadata (cause/jump_flag_r); it must not drive the CE or
    // D input of one wide saved-PC register on the event edge.
    reg         [`INST_ADDR_WIDTH-1:0] saved_inst_pc;
    reg         [`INST_ADDR_WIDTH-1:0] saved_next_pc;
    reg         [`INST_ADDR_WIDTH-1:0] saved_jump_pc;
    // Sample each raw cause class at the IDLE boundary.  The late exception
    // sources now terminate independently at one local bit; priority encoding
    // and architectural cause expansion happen entirely after this register
    // boundary.  The sampled values are speculative while IDLE and become
    // observable only after a real trap advances the state machine.
    reg cause_ecall_r;
    reg cause_ebreak_r;
    reg cause_misaligned_load_r;
    reg cause_misaligned_store_r;
    reg cause_illegal_inst_r;
    reg cause_ext_irq_r;
    reg cause_timer_irq_r;
    reg cause_soft_irq_r;

    // The resolved branch/fetch-misalignment cone is the latest trap input.
    // Terminate it at one local token instead of feeding the shared pending
    // register, the MRET token, MTVAL-valid and all 32 MTVAL data bits.  The
    // token also retains the architectural cause until the CSR sequence ends.
    reg misaligned_fetch_pending_q;
    reg other_trap_pending_q;
    reg mret_pending_q;

    wire cause_misaligned_fetch_r = misaligned_fetch_pending_q;

    wire cause_exception_r = cause_ecall_r || cause_ebreak_r ||
                             cause_misaligned_fetch_r ||
                             cause_misaligned_load_r ||
                             cause_misaligned_store_r ||
                             cause_illegal_inst_r;
    wire cause_interrupt_r = !cause_exception_r &&
                             (cause_ext_irq_r || cause_timer_irq_r ||
                              cause_soft_irq_r);
    wire [3:0] cause_code_r =
        cause_ecall_r            ? 4'd11 :
        cause_ebreak_r           ? 4'd3  :
        cause_misaligned_fetch_r ? 4'd0  :
        cause_misaligned_load_r  ? 4'd4  :
        cause_misaligned_store_r ? 4'd6  :
        cause_illegal_inst_r     ? 4'd2  :
        cause_ext_irq_r          ? 4'd11 :
        cause_timer_irq_r        ? 4'd7  :
        cause_soft_irq_r         ? 4'd3  :
                                   4'd0;
    wire        [`REG_DATA_WIDTH-1:0] cause = {
        cause_interrupt_r,
        {(`REG_DATA_WIDTH-5){1'b0}},
        cause_code_r
    };

    reg jump_flag_r;
    reg [`REG_DATA_WIDTH-1:0] mtval_reg;
    wire mtval_valid_r = cause_illegal_inst_r ||
                         cause_misaligned_fetch_r ||
                         cause_misaligned_load_r ||
                         cause_misaligned_store_r;

    wire global_int_en = (csr_mstatus[3] == 1'b1);  // 全局中断使能标志

    // === 定义MEIE、MTIE、MSIE ===
    wire MEIE = csr_mie[11];  // Machine External Interrupt Enable
    wire MTIE = csr_mie[7];  // Machine Timer Interrupt Enable
    wire MSIE = csr_mie[3];  // Machine Software Interrupt Enable

    // === 定时器中断和软件中断信号 ===
    wire timer_irq;
    wire soft_irq;

    // === 中断请求检测（受csr_mie控制）===
    wire ext_irq_en = ext_int_req_i & MEIE;
    wire timer_irq_en = timer_irq & MTIE;
    wire soft_irq_en = soft_irq & MSIE;

    // === exception_req/int_req/jump_flag_i/inst_valid_i/inst_addr_i/inst_data_i打一拍 ===
    wire other_exception_req = sys_op_ecall_i || sys_op_ebreak_i ||
                               illegal_inst_i || misaligned_load_i ||
                               misaligned_store_i;

    wire int_env_valid = (atom_opt_busy_i == 1'b0);

    wire int_req = (ext_irq_en | timer_irq_en | soft_irq_en) & global_int_en;

    // Boolean-equivalent decomposition of the former exception_valid:
    //   ((other_exception_req || misaligned_fetch_i) && !exu_stall_i &&
    //    (inst_valid_i || misaligned_fetch_i))
    // A fetch-misalignment validates independently of inst_valid_i, while all
    // remaining synchronous exceptions still require a valid instruction.
    wire misaligned_fetch_valid = misaligned_fetch_i && !exu_stall_i;
    wire other_exception_valid = other_exception_req && !exu_stall_i &&
                                 inst_valid_i;
    // Async interrupts are precise only when the dependency scoreboard and
    // outstanding store path are idle.  Asserting the pending token before that
    // point asserts int_assert_o for multiple cycles and can flush/rollback a
    // dispatch allocation that does not belong to the interrupted instruction.
    wire int_valid = int_req && int_env_valid && !exu_stall_i && inst_valid_i;
    wire [`INST_ADDR_WIDTH-1:0] saved_pc =
        cause[`REG_DATA_WIDTH-1] ?
            (jump_flag_r ? saved_jump_pc : saved_next_pc) :
            saved_inst_pc;

    wire trap_pending_q = misaligned_fetch_pending_q || other_trap_pending_q;
    wire pending_any_q = trap_pending_q || mret_pending_q;
    wire clint_state_idle = (int_state == S_INT_IDLE);
    wire clint_idle = clint_state_idle && !pending_any_q;
    wire pending_release = clint_state_idle && pending_any_q && int_env_valid;

    assign int_assert_o = clint_state_idle && pending_any_q;

    // All payload enables depend only on local state.  On the event edge the
    // old state is still IDLE, so these banks capture the same current-cycle
    // values as the former saved_pc assignment.  The cause MSB distinguishes
    // interrupts from synchronous exceptions, and jump_flag_r records which
    // interrupt resume candidate to select several cycles later at MEPC write.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            saved_inst_pc <= `ZeroWord;
            saved_next_pc <= `ZeroWord;
            saved_jump_pc <= `ZeroWord;
        end else if (clint_idle) begin
            saved_inst_pc <= inst_addr_i;
            saved_next_pc <= inst_addr_i + `INST_ADDR_WIDTH'd4;
            saved_jump_pc <= jump_addr_i;
        end
    end

    // Keep the late branch decision on a data input, not on the event/FSM
    // enable cone.  While IDLE this metadata is speculative and unobservable;
    // on an exception/interrupt edge it captures the same jump_flag_i value
    // as the former event-qualified assignment.  It then holds throughout the
    // pending/CSR-write sequence, where saved_pc consumes it.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            jump_flag_r <= 1'b0;
        end else if (clint_idle) begin
            jump_flag_r <= jump_flag_i;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            misaligned_fetch_pending_q <= 1'b0;
            other_trap_pending_q       <= 1'b0;
        end else if (clint_idle) begin
            misaligned_fetch_pending_q <= misaligned_fetch_valid;
            other_trap_pending_q       <= other_exception_valid || int_valid;
        end else if ((int_state == S_INT_MCAUSE) ||
                     (int_state == S_INT_MSTATUS_MRET)) begin
            misaligned_fetch_pending_q <= 1'b0;
            other_trap_pending_q       <= 1'b0;
        end
    end

    // Capture MRET independently.  A registered trap token wins when both
    // arrive together, exactly matching the former event-qualified MRET bit.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            mret_pending_q <= 1'b0;
        end else if (clint_idle) begin
            mret_pending_q <= sys_op_mret_i;
        end else if (pending_release) begin
            mret_pending_q <= 1'b0;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            int_state <= S_INT_IDLE;
        end else begin
            case (int_state)
                S_INT_IDLE: begin
                    if (pending_release) begin
                        if (trap_pending_q) int_state <= S_INT_MEPC;
                        else int_state <= S_INT_MSTATUS_MRET;
                    end else begin
                        int_state <= S_INT_IDLE;
                    end
                end
                S_INT_MEPC: begin
                    int_state <= S_INT_MSTATUS;
                end
                S_INT_MSTATUS: begin
                    if (mtval_valid_r) int_state <= S_INT_MTVAL;
                    else int_state <= S_INT_MCAUSE;
                end
                S_INT_MTVAL: begin
                    int_state <= S_INT_MCAUSE;
                end
                S_INT_MCAUSE: begin
                    int_state <= S_INT_IDLE;
                end
                // S_INT_MRET: begin
                //     int_state <= S_INT_MSTATUS_MRET;
                // end
                S_INT_MSTATUS_MRET: begin
                    int_state <= S_INT_IDLE;
                end
                default: int_state <= S_INT_IDLE;
            endcase
        end
    end

    // Cause-class sampling.  The enable depends only on the local state, and
    // there is no priority encoder before these one-bit registers.  On a real
    // trap-entry edge the old state is IDLE, so the registered classes feed
    // the cause consumed after the pending phase and all later CSR writes.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            cause_ecall_r            <= 1'b0;
            cause_ebreak_r           <= 1'b0;
            cause_misaligned_load_r  <= 1'b0;
            cause_misaligned_store_r <= 1'b0;
            cause_illegal_inst_r     <= 1'b0;
            cause_ext_irq_r          <= 1'b0;
            cause_timer_irq_r        <= 1'b0;
            cause_soft_irq_r         <= 1'b0;
        end else if (clint_idle) begin
            cause_ecall_r            <= sys_op_ecall_i;
            cause_ebreak_r           <= sys_op_ebreak_i;
            cause_misaligned_load_r  <= misaligned_load_i;
            cause_misaligned_store_r <= misaligned_store_i;
            cause_illegal_inst_r     <= illegal_inst_i;
            cause_ext_irq_r          <= ext_irq_en && global_int_en;
            cause_timer_irq_r        <= timer_irq_en && global_int_en;
            cause_soft_irq_r         <= soft_irq_en && global_int_en;
        end
    end

    // 保存异常内容
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            mtval_reg     <= `ZeroWord;
        end else if (clint_idle) begin
            // Speculative IDLE sampling is unobservable until a registered
            // trap token advances the state machine.  This also preserves the
            // illegal+misaligned-fetch overlap where inst_data_i owns MTVAL.
            if (illegal_inst_i) begin
                mtval_reg <= inst_data_i;
            end else begin
                mtval_reg <= `ZeroWord;
            end
        end
    end

    // CSR写使能、写地址和写数据逻辑
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            we_o    <= `WriteDisable;
            waddr_o <= `ZeroWord;
            data_o  <= `ZeroWord;
        end else begin
            case (int_state)
                S_INT_MEPC: begin
                    we_o    <= `WriteEnable;
                    waddr_o <= {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MEPC};
                    data_o  <= saved_pc;
                end
                S_INT_MSTATUS: begin
                    we_o <= `WriteEnable;
                    waddr_o <= {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MSTATUS};
                    data_o <= {
                        csr_mstatus[`REG_DATA_WIDTH-1:8], csr_mstatus[3], csr_mstatus[6:4], 1'b0, csr_mstatus[2:0]
                    };
                end
                S_INT_MTVAL: begin
                    we_o    <= `WriteEnable;
                    waddr_o <= {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MTVAL};
                    data_o  <= mtval_reg;
                end
                S_INT_MCAUSE: begin
                    we_o    <= `WriteEnable;
                    waddr_o <= {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MCAUSE};
                    data_o  <= cause;
                end
                S_INT_MSTATUS_MRET: begin
                    we_o <= `WriteEnable;
                    waddr_o <= {{(`BUS_ADDR_WIDTH-12){1'b0}}, `CSR_MSTATUS};
                    data_o <= {
                        csr_mstatus[`REG_DATA_WIDTH-1:8], 1'b1, csr_mstatus[6:4], csr_mstatus[7], csr_mstatus[2:0]
                    };
                end
                default: begin
                    we_o <= `WriteDisable;
                end
            endcase
        end
    end

    // 中断跳转信号和中断地址逻辑
    //
    // A four-stage core reaches the first handler CSR instruction one cycle
    // sooner than the registered MCAUSE write becomes visible. Launching the
    // redirect at pending_release therefore lets CSRRS read the previous trap
    // and write that stale value back over the new cause. Retain the target
    // here and launch the short-pipeline redirect one cycle later. Delaying
    // until the final CSR state would leave the frontend running for several
    // cycles after the initial flush and can re-observe the trapped ecall.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            int_jump_o <= `INT_DEASSERT;
            int_addr_o <= `ZeroWord;
        end else begin
            if ((PIPELINE_STAGES == 4) && pending_release) begin
                if (trap_pending_q) begin
                    int_jump_o <= 1'b0;
                    if (int_req && csr_mtvec[0]) begin
                        int_addr_o <= {csr_mtvec[`INST_ADDR_WIDTH-1:2], 2'b00} + ((cause[3:0]) << 2);
                    end else begin
                        int_addr_o <= csr_mtvec;
                    end
                end else begin
                    int_jump_o <= 1'b0;
                    int_addr_o <= csr_mepc;
                end
            end else if ((PIPELINE_STAGES == 4) &&
                         ((int_state == S_INT_MEPC) ||
                          (int_state == S_INT_MSTATUS_MRET))) begin
                int_jump_o <= 1'b1;
            end else if (clint_idle) begin
                int_jump_o <= 1'b0;
                int_addr_o <= `ZeroWord;
            end else if (pending_release) begin
                if (trap_pending_q) begin
                    int_jump_o <= 1'b1;
                    if (int_req && csr_mtvec[0]) begin
                        int_addr_o <= {csr_mtvec[`INST_ADDR_WIDTH-1:2], 2'b00} + ((cause[3:0]) << 2);
                    end else begin
                        int_addr_o <= csr_mtvec;
                    end
                end else begin
                    int_jump_o <= 1'b1;
                    int_addr_o <= csr_mepc;
                end
            end else if (PIPELINE_STAGES == 4) begin
                int_jump_o <= `INT_DEASSERT;
            end else begin
                int_jump_o <= `INT_DEASSERT;
                int_addr_o <= `ZeroWord;
            end
        end
    end

    // 读地址寄存器更新逻辑
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            raddr_o <= `ZeroWord;
        end else begin
            raddr_o <= `ZeroWord;
        end
    end


    // === clint_swi实例化 ===
    clint_swi #(
        .C_S_AXI_DATA_WIDTH(`CLINT_AXI_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`CLINT_AXI_ADDR_WIDTH)
    ) u_clint_swi (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR (S_AXI_AWADDR),
        .S_AXI_AWPROT (S_AXI_AWPROT),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),
        .S_AXI_WDATA  (S_AXI_WDATA),
        .S_AXI_WSTRB  (S_AXI_WSTRB),
        .S_AXI_WVALID (S_AXI_WVALID),
        .S_AXI_WREADY (S_AXI_WREADY),
        .S_AXI_BRESP  (S_AXI_BRESP),
        .S_AXI_BVALID (S_AXI_BVALID),
        .S_AXI_BREADY (S_AXI_BREADY),
        .S_AXI_ARADDR (S_AXI_ARADDR),
        .S_AXI_ARPROT (S_AXI_ARPROT),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),
        .S_AXI_RDATA  (S_AXI_RDATA),
        .S_AXI_RRESP  (S_AXI_RRESP),
        .S_AXI_RVALID (S_AXI_RVALID),
        .S_AXI_RREADY (S_AXI_RREADY),
        .timer_irq    (timer_irq),
        .soft_irq     (soft_irq)
    );

endmodule
