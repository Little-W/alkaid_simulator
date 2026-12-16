`default_nettype none

// ============================================================================
// Module: p8_csr_sys_unit
// Description: Serialized CSR & SYS execution unit for the Alkaid P8
//              (8-stage, 3-wide superscalar RV64IMAC / RV32IMAC) core.
//
// Features:
//   - Accepts serialized CSR/SYS/exception micro-ops from p8_icq_issue
//     (slot 0, backend drained) via i_valid / o_ready handshake.
//   - Two-phase execution (ST_EXEC read/check -> ST_DONE write/complete) so
//     CSR file read (o_csr_raddr/o_csr_rsel -> i_csr_rdata) and write
//     (o_csr_we/o_csr_waddr/o_csr_wdata) occur on distinct cycles, avoiding
//     same-cycle write-to-read forwarding loops (SCC = 0) and returning the
//     exact architectural old CSR value to p8_commit_wb.
//   - Parameterizable on P_XLEN (64 default, 32 supported), independent of
//     AXI bus data width.
//   - Supports CSRRW, CSRRS, CSRRC, CSRRWI, CSRRSI, CSRRCI with RV64/RV32
//     privilege, read-only CSR write, mstatus.TVM, mcounteren/scounteren
//     (including RV32 high-word counters), and mip.SEIP RMW semantics.
//   - Generates o_csr_irq_hold while a CSR operation is in flight.
//   - Supports ECALL, EBREAK, MRET, SRET, FENCE, FENCE.I, SFENCE.VMA, WFI,
//     and pre-decoded IF/ID exceptions; produces 1-cycle control pulses
//     (o_fence, o_fence_i, o_sfence_vma_*, o_sys_ecall/ebreak/mret/sret,
//     o_satp_flush) and wb_pkt_t completion compatible with p8_commit_wb.
// ============================================================================
module p8_csr_sys_unit #(
    parameter int P_XLEN              = p8_pkg::p_xlen,
    parameter int P_TAG_W             = p8_pkg::p_tag_w,
    parameter bit P_ENABLE_SUPERVISOR = 1'b1
) (
    input  wire logic                      clk,
    input  wire logic                      rst_n,

    // ------------------------------------------------------------------------
    // Pipeline Control
    // ------------------------------------------------------------------------
    input  wire logic                      i_flush,
    output logic                      o_ready,
    output logic                      o_busy,

    // ------------------------------------------------------------------------
    // Serialized Issue Interface (from p8_icq_issue slot 0)
    // ------------------------------------------------------------------------
    input  wire logic                      i_valid,
    input  wire p8_pkg::dec_uop_t          i_uop,
    input  wire logic [P_TAG_W-1:0]        i_tag,
    input  wire logic [P_XLEN-1:0]         i_rs1_data,
    input  wire logic [P_XLEN-1:0]         i_rs2_data,

    // ------------------------------------------------------------------------
    // CSR File Interface (connects to p8_csr_file)
    // ------------------------------------------------------------------------
    output logic [11:0]               o_csr_raddr,
    output logic [5:0]                o_csr_rsel,
    input  wire logic [P_XLEN-1:0]         i_csr_rdata,

    output logic                      o_csr_we,
    output logic [11:0]               o_csr_waddr,
    output logic [P_XLEN-1:0]         o_csr_wdata,

    // Privilege & CSR Gating Inputs (from p8_csr_file)
    input  wire logic [1:0]                i_cur_priv,
    input  wire logic                      i_mstatus_tvm,
    input  wire logic                      i_mstatus_tw,
    input  wire logic                      i_mstatus_tsr,
    input  wire logic [2:0]                i_mcounteren,
    input  wire logic [2:0]                i_scounteren,
    input  wire logic                      i_csr_seip_sw,

    // ------------------------------------------------------------------------
    // SYS / Fence / CLINT Side-Effect Outputs (matching core_top.sv)
    // ------------------------------------------------------------------------
    output logic                      o_csr_irq_hold,
    output logic                      o_fence,
    output logic                      o_fence_i,
    output logic                      o_satp_flush,

    output logic                      o_sfence_vma_valid,
    output logic [P_XLEN-1:0]         o_sfence_vma_vaddr,
    output logic                      o_sfence_vma_vaddr_valid,
    output logic [15:0]               o_sfence_vma_asid,
    output logic                      o_sfence_vma_asid_valid,

    output logic                      o_sys_ecall,
    output logic                      o_sys_ebreak,
    output logic                      o_sys_mret,
    output logic                      o_sys_sret,
    output logic [P_XLEN-1:0]         o_sys_pc,
    output logic                      o_sys_is_rvc,

    // ------------------------------------------------------------------------
    // Completion Interface (to p8_commit_wb slow port)
    // ------------------------------------------------------------------------
    output p8_pkg::wb_pkt_t           o_wb,
    input  wire logic                      i_wb_ready
);

    // ========================================================================
    // Local Parameters
    // ========================================================================
    localparam int p_xlen_slices16 = P_XLEN / 16;

    // Privilege encodings (matching defines.svh)
    localparam logic [1:0] p_priv_u = 2'b00;
    localparam logic [1:0] p_priv_s = 2'b01;
    localparam logic [1:0] p_priv_m = 2'b11;

    // RISC-V synchronous exception causes
    localparam logic [3:0] p_exc_illegal_inst = 4'd2;
    localparam logic [3:0] p_exc_breakpoint   = 4'd3;
    localparam logic [3:0] p_exc_ecall_u      = 4'd8;
    localparam logic [3:0] p_exc_ecall_s      = 4'd9;
    localparam logic [3:0] p_exc_ecall_m      = 4'd11;

    // CSR operation encodings (from p8_pkg::dec_uop_t.csr_op)
    localparam logic [1:0] p_csr_op_rw = 2'b01;
    localparam logic [1:0] p_csr_op_rs = 2'b10;
    localparam logic [1:0] p_csr_op_rc = 2'b11;

    // Standard CSR addresses (matching defines.svh)
    localparam logic [11:0] p_csr_sstatus       = 12'h100;
    localparam logic [11:0] p_csr_sie           = 12'h104;
    localparam logic [11:0] p_csr_stvec         = 12'h105;
    localparam logic [11:0] p_csr_scounteren    = 12'h106;
    localparam logic [11:0] p_csr_senvcfg       = 12'h10A;
    localparam logic [11:0] p_csr_sscratch      = 12'h140;
    localparam logic [11:0] p_csr_sepc          = 12'h141;
    localparam logic [11:0] p_csr_scause        = 12'h142;
    localparam logic [11:0] p_csr_stval         = 12'h143;
    localparam logic [11:0] p_csr_sip           = 12'h144;
    localparam logic [11:0] p_csr_satp          = 12'h180;
    localparam logic [11:0] p_csr_mstatus       = 12'h300;
    localparam logic [11:0] p_csr_misa          = 12'h301;
    localparam logic [11:0] p_csr_medeleg       = 12'h302;
    localparam logic [11:0] p_csr_mideleg       = 12'h303;
    localparam logic [11:0] p_csr_mie           = 12'h304;
    localparam logic [11:0] p_csr_mtvec         = 12'h305;
    localparam logic [11:0] p_csr_mcounteren    = 12'h306;
    localparam logic [11:0] p_csr_menvcfg       = 12'h30A;
    localparam logic [11:0] p_csr_mstatush      = 12'h310;
    localparam logic [11:0] p_csr_mcountinhibit = 12'h320;
    localparam logic [11:0] p_csr_mscratch      = 12'h340;
    localparam logic [11:0] p_csr_mepc          = 12'h341;
    localparam logic [11:0] p_csr_mcause        = 12'h342;
    localparam logic [11:0] p_csr_mtval         = 12'h343;
    localparam logic [11:0] p_csr_mip           = 12'h344;
    localparam logic [11:0] p_csr_pmpcfg0       = 12'h3A0;
    localparam logic [11:0] p_csr_pmpaddr0      = 12'h3B0;
    localparam logic [11:0] p_csr_pmpaddr1      = 12'h3B1;
    localparam logic [11:0] p_csr_pmpaddr2      = 12'h3B2;
    localparam logic [11:0] p_csr_pmpaddr3      = 12'h3B3;
    localparam logic [11:0] p_csr_mcycle        = 12'hB00;
    localparam logic [11:0] p_csr_minstret      = 12'hB02;
    localparam logic [11:0] p_csr_mcycleh       = 12'hB80;
    localparam logic [11:0] p_csr_minstreth     = 12'hB82;
    localparam logic [11:0] p_csr_cycle         = 12'hC00;
    localparam logic [11:0] p_csr_time          = 12'hC01;
    localparam logic [11:0] p_csr_instret       = 12'hC02;
    localparam logic [11:0] p_csr_cycleh        = 12'hC80;
    localparam logic [11:0] p_csr_timeh         = 12'hC81;
    localparam logic [11:0] p_csr_instreth      = 12'hC82;
    localparam logic [11:0] p_csr_mvendorid     = 12'hF11;
    localparam logic [11:0] p_csr_marchid       = 12'hF12;
    localparam logic [11:0] p_csr_mimpid        = 12'hF13;
    localparam logic [11:0] p_csr_mhartid       = 12'hF14;

    // Predecoded CSR read-select codes (matching defines.svh)
    localparam logic [5:0] p_rsel_none          = 6'd0;
    localparam logic [5:0] p_rsel_mcycle        = 6'd1;
    localparam logic [5:0] p_rsel_mcycleh       = 6'd2;
    localparam logic [5:0] p_rsel_cycle         = 6'd3;
    localparam logic [5:0] p_rsel_cycleh        = 6'd4;
    localparam logic [5:0] p_rsel_minstret      = 6'd5;
    localparam logic [5:0] p_rsel_minstreth     = 6'd6;
    localparam logic [5:0] p_rsel_mtvec         = 6'd7;
    localparam logic [5:0] p_rsel_mcause        = 6'd8;
    localparam logic [5:0] p_rsel_mepc          = 6'd9;
    localparam logic [5:0] p_rsel_mie           = 6'd10;
    localparam logic [5:0] p_rsel_mstatus       = 6'd11;
    localparam logic [5:0] p_rsel_mscratch      = 6'd12;
    localparam logic [5:0] p_rsel_mvendorid     = 6'd13;
    localparam logic [5:0] p_rsel_marchid       = 6'd14;
    localparam logic [5:0] p_rsel_mimpid        = 6'd15;
    localparam logic [5:0] p_rsel_mhartid       = 6'd16;
    localparam logic [5:0] p_rsel_misa          = 6'd17;
    localparam logic [5:0] p_rsel_medeleg       = 6'd18;
    localparam logic [5:0] p_rsel_mideleg       = 6'd19;
    localparam logic [5:0] p_rsel_mip           = 6'd20;
    localparam logic [5:0] p_rsel_mtval         = 6'd21;
    localparam logic [5:0] p_rsel_mcounteren    = 6'd22;
    localparam logic [5:0] p_rsel_mcountinhibit = 6'd23;
    localparam logic [5:0] p_rsel_time          = 6'd24;
    localparam logic [5:0] p_rsel_timeh         = 6'd25;
    localparam logic [5:0] p_rsel_instret       = 6'd26;
    localparam logic [5:0] p_rsel_instreth      = 6'd27;
    localparam logic [5:0] p_rsel_sstatus       = 6'd28;
    localparam logic [5:0] p_rsel_sie           = 6'd29;
    localparam logic [5:0] p_rsel_stvec         = 6'd30;
    localparam logic [5:0] p_rsel_scounteren    = 6'd31;
    localparam logic [5:0] p_rsel_senvcfg       = 6'd32;
    localparam logic [5:0] p_rsel_sscratch      = 6'd33;
    localparam logic [5:0] p_rsel_sepc          = 6'd34;
    localparam logic [5:0] p_rsel_scause        = 6'd35;
    localparam logic [5:0] p_rsel_stval         = 6'd36;
    localparam logic [5:0] p_rsel_sip           = 6'd37;
    localparam logic [5:0] p_rsel_satp          = 6'd38;
    localparam logic [5:0] p_rsel_menvcfg       = 6'd39;
    localparam logic [5:0] p_rsel_pmpcfg0       = 6'd40;
    localparam logic [5:0] p_rsel_pmpaddr0      = 6'd41;
    localparam logic [5:0] p_rsel_pmpaddr1      = 6'd42;
    localparam logic [5:0] p_rsel_pmpaddr2      = 6'd43;
    localparam logic [5:0] p_rsel_pmpaddr3      = 6'd44;

    // ========================================================================
    // FSM State Definition
    // ========================================================================
    typedef enum logic [1:0] {
        ST_IDLE = 2'd0,
        ST_EXEC = 2'd1,
        ST_DONE = 2'd2
    } state_t;

    state_t state_q;
    state_t state_nxt;

    // Fanout-balanced replicated state/control registers (16-32b load per copy)
    localparam int p_rep_banks = (P_XLEN == 64) ? 8 : 5;
    logic [p_rep_banks-1:0]     state_idle_rep_q;
    logic [p_rep_banks-1:0]     state_exec_rep_q;
    logic [p_xlen_slices16-1:0] csr_use_imm_rep_q;
    logic [1:0]                 csr_op_rep_q [0:p_xlen_slices16-1];

    // ========================================================================
    // Latched Instruction & Operand Registers (*_q)
    // ========================================================================
    logic [P_TAG_W-1:0] tag_q;
    logic [P_XLEN-1:0]  pc_q;
    logic [31:0]        raw_inst_q;
    logic               is_rvc_q;
    p8_pkg::fu_type_t   fu_q;
    logic [1:0]         csr_op_q;
    logic [11:0]        csr_addr_q;
    p8_pkg::sys_op_t    sys_op_q;
    logic [4:0]         rs1_q;
    logic [4:0]         rs2_q;
    logic [4:0]         rd_q;
    logic               rd_we_q;
    logic               in_exc_valid_q;
    logic [3:0]         in_exc_cause_q;
    logic [P_XLEN-1:0]  rs1_data_q;
    logic [P_XLEN-1:0]  rs2_data_q;

    // ========================================================================
    // Output & Pulse Registers (*_q)
    // ========================================================================
    logic               csr_we_q;
    logic [11:0]        csr_waddr_q;
    logic [P_XLEN-1:0]  csr_wdata_q;

    logic               fence_q;
    logic               fence_i_q;
    logic               satp_flush_q;
    logic               sfence_vma_valid_q;
    logic [P_XLEN-1:0]  sfence_vma_vaddr_q;
    logic               sfence_vma_vaddr_valid_q;
    logic [15:0]        sfence_vma_asid_q;
    logic               sfence_vma_asid_valid_q;

    logic               sys_ecall_q;
    logic               sys_ebreak_q;
    logic               sys_mret_q;
    logic               sys_sret_q;

    logic               wb_valid_q;
    logic [P_TAG_W-1:0] wb_tag_q;
    logic [4:0]         wb_rd_q;
    logic               wb_rd_we_q;
    logic [P_XLEN-1:0]  wb_data_q;
    logic               wb_exc_valid_q;
    logic [3:0]         wb_exc_cause_q;
    logic [P_XLEN-1:0]  wb_tval_q;

    // ========================================================================
    // Local Combinational Signals
    // ========================================================================
    logic               exec_fire;
    logic               done_fire;

    logic               is_csr_op;
    logic               is_sys_op;
    logic               csr_is_rw;
    logic               csr_is_rs;
    logic               csr_is_rc;
    logic               csr_write_req;
    logic [P_XLEN-1:0]  csr_rmw_rdata;
    logic [P_XLEN-1:0]  csr_new_val;
    logic [5:0]         csr_rsel_c;

    // Privilege and legality check signals
    logic               csr_ro_viol;
    logic               csr_priv_viol;
    logic               csr_tvm_viol;
    logic               csr_is_cy;
    logic               csr_is_tm;
    logic               csr_is_ir;
    logic               csr_cnt_viol;
    logic               csr_illegal;

    logic               sys_is_ecall;
    logic               sys_is_ebreak;
    logic               sys_is_mret;
    logic               sys_is_sret;
    logic               sys_is_fence;
    logic               sys_is_fence_i;
    logic               sys_is_sfence_vma;
    logic               sys_is_wfi;

    logic               mret_illegal;
    logic               sret_illegal;
    logic               sfence_illegal;
    logic               wfi_illegal;
    logic               sys_illegal;

    logic [3:0]         ecall_cause;

    logic [P_XLEN-1:0]  raw_inst_xlen;
    logic [15:0]        sfence_asid_src;

    // Resolved execution outcomes
    logic               res_exc_valid;
    logic [3:0]         res_exc_cause;
    logic [P_XLEN-1:0]  res_tval;
    logic               res_csr_we;
    logic               res_rd_we;
    logic [P_XLEN-1:0]  res_wb_data;
    logic               res_fence;
    logic               res_fence_i;
    logic               res_satp_flush;
    logic               res_sfence_valid;
    logic               res_sfence_va_valid;
    logic [P_XLEN-1:0]  res_sfence_va;
    logic               res_sfence_asid_valid;
    logic [15:0]        res_sfence_asid;
    logic               res_ecall;
    logic               res_ebreak;
    logic               res_mret;
    logic               res_sret;

    // Width-adapted helpers for raw_inst tval and sfence.vma ASID
    generate
        if (P_XLEN > 32) begin : g_raw_inst_ext
            assign raw_inst_xlen = {{(P_XLEN - 32){1'b0}}, raw_inst_q};
        end
        else begin : g_raw_inst_direct
            assign raw_inst_xlen = raw_inst_q[P_XLEN-1:0];
        end

        if (P_XLEN == 64) begin : g_asid_rv64
            // Sv39 supports up to 16-bit ASID
            assign sfence_asid_src = rs2_data_q[15:0];
        end
        else begin : g_asid_rv32
            // Sv32 supports 9-bit ASID (rs2[8:0])
            assign sfence_asid_src = {7'd0, rs2_data_q[8:0]};
        end
    endgenerate

    // Explicitly absorb unused dec_uop_t fields and upper rs2_data / pc bits
    logic unused_pc_hi;
    logic unused_rs2_hi;
    generate
        if (p8_pkg::p_xlen > P_XLEN) begin : g_unused_pc_hi
            assign unused_pc_hi = ^i_uop.pc[p8_pkg::p_xlen-1:P_XLEN];
        end
        else begin : g_no_unused_pc_hi
            assign unused_pc_hi = 1'b0;
        end

        if (P_XLEN == 64) begin : g_unused_rs2_rv64
            assign unused_rs2_hi = ^rs2_data_q[P_XLEN-1:16];
        end
        else begin : g_unused_rs2_rv32
            assign unused_rs2_hi = ^rs2_data_q[P_XLEN-1:9];
        end
    endgenerate

    logic unused_inputs;
    assign unused_inputs =
           i_uop.valid
        ^ (^i_uop.alu_op)
        ^ (^i_uop.bru_op)
        ^ i_uop.is_word_op
        ^ i_uop.is_load
        ^ i_uop.is_store
        ^ i_uop.is_amo
        ^ i_uop.mem_unsigned
        ^ (^i_uop.mem_size)
        ^ i_uop.is_serial
        ^ i_uop.rs1_re
        ^ i_uop.rs2_re
        ^ i_uop.use_imm
        ^ (^i_uop.imm)
        ^ i_uop.pred_taken
        ^ (^i_uop.pred_target)
        ^ unused_pc_hi
        ^ unused_rs2_hi
        ^ i_mstatus_tvm
        ^ i_mstatus_tw
        ^ i_mstatus_tsr
        ^ (^i_mcounteren)
        ^ (^i_scounteren)
        ^ i_csr_seip_sw
        ^ (^i_cur_priv);

    // ========================================================================
    // FSM Handshake & State Transitions (Three-Part FSM)
    // ========================================================================
    assign exec_fire   = (state_q == ST_EXEC) && (!i_flush);
    assign done_fire   = (state_q == ST_DONE) && i_wb_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q          <= ST_IDLE;
            state_idle_rep_q <= {p_rep_banks{1'b1}};
            state_exec_rep_q <= {p_rep_banks{1'b0}};
        end
        else begin
            state_q          <= state_nxt;
            state_idle_rep_q <= {p_rep_banks{(state_nxt == ST_IDLE)}};
            state_exec_rep_q <= {p_rep_banks{(state_nxt == ST_EXEC)}};
        end
    end

    always_comb begin
        state_nxt = state_q;

        if (i_flush) begin
            state_nxt = ST_IDLE;
        end
        else begin
            case (state_q)
                ST_IDLE: begin
                    if (i_valid) begin
                        state_nxt = ST_EXEC;
                    end
                end

                ST_EXEC: begin
                    state_nxt = ST_DONE;
                end

                ST_DONE: begin
                    if (i_wb_ready) begin
                        state_nxt = ST_IDLE;
                    end
                end

                default: begin
                    state_nxt = ST_IDLE;
                end
            endcase
        end
    end

    // ========================================================================
    // CSR Predecode (csr_addr_q -> o_csr_rsel)
    // ========================================================================
    always_comb begin
        csr_rsel_c = p_rsel_none;

        case (csr_addr_q)
            p_csr_mcycle:        csr_rsel_c = p_rsel_mcycle;
            p_csr_mcycleh:       csr_rsel_c = p_rsel_mcycleh;
            p_csr_cycle:         csr_rsel_c = p_rsel_cycle;
            p_csr_cycleh:        csr_rsel_c = p_rsel_cycleh;
            p_csr_minstret:      csr_rsel_c = p_rsel_minstret;
            p_csr_minstreth:     csr_rsel_c = p_rsel_minstreth;
            p_csr_mtvec:         csr_rsel_c = p_rsel_mtvec;
            p_csr_mcause:        csr_rsel_c = p_rsel_mcause;
            p_csr_mepc:          csr_rsel_c = p_rsel_mepc;
            p_csr_mie:           csr_rsel_c = p_rsel_mie;
            p_csr_mstatus:       csr_rsel_c = p_rsel_mstatus;
            p_csr_mstatush:      csr_rsel_c = p_rsel_none;
            p_csr_mscratch:      csr_rsel_c = p_rsel_mscratch;
            p_csr_mvendorid:     csr_rsel_c = p_rsel_mvendorid;
            p_csr_marchid:       csr_rsel_c = p_rsel_marchid;
            p_csr_mimpid:        csr_rsel_c = p_rsel_mimpid;
            p_csr_mhartid:       csr_rsel_c = p_rsel_mhartid;
            p_csr_misa:          csr_rsel_c = p_rsel_misa;
            p_csr_medeleg:       csr_rsel_c = p_rsel_medeleg;
            p_csr_mideleg:       csr_rsel_c = p_rsel_mideleg;
            p_csr_mip:           csr_rsel_c = p_rsel_mip;
            p_csr_mtval:         csr_rsel_c = p_rsel_mtval;
            p_csr_mcounteren:    csr_rsel_c = p_rsel_mcounteren;
            p_csr_mcountinhibit: csr_rsel_c = p_rsel_mcountinhibit;
            p_csr_time:          csr_rsel_c = p_rsel_time;
            p_csr_timeh:         csr_rsel_c = p_rsel_timeh;
            p_csr_instret:       csr_rsel_c = p_rsel_instret;
            p_csr_instreth:      csr_rsel_c = p_rsel_instreth;
            p_csr_sstatus:       csr_rsel_c = p_rsel_sstatus;
            p_csr_sie:           csr_rsel_c = p_rsel_sie;
            p_csr_stvec:         csr_rsel_c = p_rsel_stvec;
            p_csr_scounteren:    csr_rsel_c = p_rsel_scounteren;
            p_csr_senvcfg:       csr_rsel_c = p_rsel_senvcfg;
            p_csr_sscratch:      csr_rsel_c = p_rsel_sscratch;
            p_csr_sepc:          csr_rsel_c = p_rsel_sepc;
            p_csr_scause:        csr_rsel_c = p_rsel_scause;
            p_csr_stval:         csr_rsel_c = p_rsel_stval;
            p_csr_sip:           csr_rsel_c = p_rsel_sip;
            p_csr_satp:          csr_rsel_c = p_rsel_satp;
            p_csr_menvcfg:       csr_rsel_c = p_rsel_menvcfg;
            p_csr_pmpcfg0:       csr_rsel_c = p_rsel_pmpcfg0;
            p_csr_pmpaddr0:      csr_rsel_c = p_rsel_pmpaddr0;
            p_csr_pmpaddr1:      csr_rsel_c = p_rsel_pmpaddr1;
            p_csr_pmpaddr2:      csr_rsel_c = p_rsel_pmpaddr2;
            p_csr_pmpaddr3:      csr_rsel_c = p_rsel_pmpaddr3;
            default:             csr_rsel_c = p_rsel_none;
        endcase
    end

    // ========================================================================
    // CSR & SYS Decode, Privilege Checks, and Value Computation (ST_EXEC)
    // ========================================================================
    assign is_csr_op = (!in_exc_valid_q) && (fu_q == p8_pkg::FU_CSR);
    assign is_sys_op = (!in_exc_valid_q) && (fu_q == p8_pkg::FU_SYS);

    assign csr_is_rw = (csr_op_q == p_csr_op_rw);
    assign csr_is_rs = (csr_op_q == p_csr_op_rs);
    assign csr_is_rc = (csr_op_q == p_csr_op_rc);

    // CSRRW/CSRRWI always write; CSRRS/CSRRC/I write only when rs1/uimm != 0
    assign csr_write_req = is_csr_op && (csr_is_rw || ((csr_is_rs || csr_is_rc) && (rs1_q != 5'd0)));

    // RISC-V Priv Spec 3.1.9: mip RMW uses software-writable seip_sw for bit 9
    always_comb begin
        csr_rmw_rdata = i_csr_rdata;
        if (P_ENABLE_SUPERVISOR && (csr_addr_q == p_csr_mip)) begin
            csr_rmw_rdata[9] = i_csr_seip_sw;
        end
    end

    genvar g_cs;
    generate
        for (g_cs = 0; g_cs < p_xlen_slices16; g_cs = g_cs + 1) begin : g_csr_slice
            logic [15:0] slice_src;
            logic        slice_is_rw;
            logic        slice_is_rs;
            logic        slice_is_rc;
            logic [15:0] slice_rmw;
            logic [15:0] slice_raw;

            if (g_cs == 0) begin : g_lo
                assign slice_src = csr_use_imm_rep_q[0] ? {11'd0, rs1_q} : rs1_data_q[15:0];
            end
            else begin : g_hi
                assign slice_src = csr_use_imm_rep_q[g_cs] ? 16'd0 : rs1_data_q[g_cs*16 +: 16];
            end

            assign slice_is_rw = (csr_op_rep_q[g_cs] == p_csr_op_rw);
            assign slice_is_rs = (csr_op_rep_q[g_cs] == p_csr_op_rs);
            assign slice_is_rc = (csr_op_rep_q[g_cs] == p_csr_op_rc);
            assign slice_rmw   = csr_rmw_rdata[g_cs*16 +: 16];
            assign slice_raw   = i_csr_rdata[g_cs*16 +: 16];

            assign csr_new_val[g_cs*16 +: 16] =
                slice_is_rw ? slice_src :
                slice_is_rs ? (slice_rmw | slice_src) :
                slice_is_rc ? (slice_rmw & (~slice_src)) :
                              slice_raw;
        end
    endgenerate

    // CSR privilege, read-only, TVM, and counter-enable checks
    assign csr_ro_viol   = csr_write_req && (csr_addr_q[11:10] == 2'b11);
    assign csr_priv_viol = P_ENABLE_SUPERVISOR && (i_cur_priv < csr_addr_q[9:8]);
    assign csr_tvm_viol  = P_ENABLE_SUPERVISOR && (i_cur_priv == p_priv_s)
                        && i_mstatus_tvm && (csr_addr_q == p_csr_satp);

    assign csr_is_cy = (csr_addr_q == p_csr_cycle)   || ((P_XLEN == 32) && (csr_addr_q == p_csr_cycleh));
    assign csr_is_tm = (csr_addr_q == p_csr_time)    || ((P_XLEN == 32) && (csr_addr_q == p_csr_timeh));
    assign csr_is_ir = (csr_addr_q == p_csr_instret) || ((P_XLEN == 32) && (csr_addr_q == p_csr_instreth));

    assign csr_cnt_viol = P_ENABLE_SUPERVISOR && (
        ((i_cur_priv == p_priv_s) && (
               (csr_is_cy && (!i_mcounteren[0]))
            || (csr_is_tm && (!i_mcounteren[1]))
            || (csr_is_ir && (!i_mcounteren[2]))
        )) ||
        ((i_cur_priv == p_priv_u) && (
               (csr_is_cy && (!(i_mcounteren[0] && i_scounteren[0])))
            || (csr_is_tm && (!(i_mcounteren[1] && i_scounteren[1])))
            || (csr_is_ir && (!(i_mcounteren[2] && i_scounteren[2])))
        ))
    );

    assign csr_illegal = is_csr_op && (csr_ro_viol || csr_priv_viol || csr_tvm_viol || csr_cnt_viol);

    // SYS sub-operation predicates
    assign sys_is_ecall      = is_sys_op && (sys_op_q == p8_pkg::SYS_ECALL);
    assign sys_is_ebreak     = is_sys_op && (sys_op_q == p8_pkg::SYS_EBREAK);
    assign sys_is_mret       = is_sys_op && (sys_op_q == p8_pkg::SYS_MRET);
    assign sys_is_sret       = is_sys_op && (sys_op_q == p8_pkg::SYS_SRET);
    assign sys_is_fence      = is_sys_op && (sys_op_q == p8_pkg::SYS_FENCE);
    assign sys_is_fence_i    = is_sys_op && (sys_op_q == p8_pkg::SYS_FENCE_I);
    assign sys_is_sfence_vma = is_sys_op && (sys_op_q == p8_pkg::SYS_SFENCE_VMA);
    assign sys_is_wfi        = is_sys_op && (sys_op_q == p8_pkg::SYS_NONE);

    // SYS privilege checks (matching exu.sv)
    assign mret_illegal   = P_ENABLE_SUPERVISOR && sys_is_mret && (i_cur_priv != p_priv_m);
    assign sret_illegal   = sys_is_sret && (
                                (!P_ENABLE_SUPERVISOR)
                             || (i_cur_priv == p_priv_u)
                             || ((i_cur_priv == p_priv_s) && i_mstatus_tsr)
                            );
    assign sfence_illegal = P_ENABLE_SUPERVISOR && sys_is_sfence_vma && (
                                (i_cur_priv == p_priv_u)
                             || ((i_cur_priv == p_priv_s) && i_mstatus_tvm)
                            );
    assign wfi_illegal    = P_ENABLE_SUPERVISOR && sys_is_wfi
                         && i_mstatus_tw && (i_cur_priv != p_priv_m);
    assign sys_illegal    = mret_illegal || sret_illegal || sfence_illegal || wfi_illegal;

    assign ecall_cause =
        (i_cur_priv == p_priv_u) ? p_exc_ecall_u :
        (i_cur_priv == p_priv_s) ? p_exc_ecall_s :
                                   p_exc_ecall_m;

    // ========================================================================
    // Resolved Execution Outcome
    // ========================================================================
    always_comb begin
        res_exc_valid         = 1'b0;
        res_exc_cause         = 4'd0;
        res_tval              = {P_XLEN{1'b0}};
        res_csr_we            = 1'b0;
        res_rd_we             = 1'b0;
        res_wb_data           = {P_XLEN{1'b0}};
        res_fence             = 1'b0;
        res_fence_i           = 1'b0;
        res_satp_flush        = 1'b0;
        res_sfence_valid      = 1'b0;
        res_sfence_va_valid   = 1'b0;
        res_sfence_va         = {P_XLEN{1'b0}};
        res_sfence_asid_valid = 1'b0;
        res_sfence_asid       = 16'd0;
        res_ecall             = 1'b0;
        res_ebreak            = 1'b0;
        res_mret              = 1'b0;
        res_sret              = 1'b0;

        if (in_exc_valid_q) begin
            res_exc_valid = 1'b1;
            res_exc_cause = in_exc_cause_q;
            res_tval      = (in_exc_cause_q == p_exc_illegal_inst) ? raw_inst_xlen : pc_q;
        end
        else if (csr_illegal || sys_illegal) begin
            res_exc_valid = 1'b1;
            res_exc_cause = p_exc_illegal_inst;
            res_tval      = raw_inst_xlen;
        end
        else if (is_csr_op) begin
            res_csr_we     = csr_write_req;
            res_rd_we      = rd_we_q && (rd_q != 5'd0);
            res_wb_data    = i_csr_rdata;
            res_satp_flush = P_ENABLE_SUPERVISOR && csr_write_req && (csr_addr_q == p_csr_satp);
        end
        else if (sys_is_ecall) begin
            res_exc_valid = 1'b1;
            res_exc_cause = ecall_cause;
            res_tval      = {P_XLEN{1'b0}};
            res_ecall     = 1'b1;
        end
        else if (sys_is_ebreak) begin
            res_exc_valid = 1'b1;
            res_exc_cause = p_exc_breakpoint;
            res_tval      = pc_q;
            res_ebreak    = 1'b1;
        end
        else if (sys_is_mret) begin
            res_mret = 1'b1;
        end
        else if (sys_is_sret) begin
            res_sret = 1'b1;
        end
        else if (sys_is_fence) begin
            res_fence = 1'b1;
        end
        else if (sys_is_fence_i) begin
            res_fence_i = 1'b1;
        end
        else if (sys_is_sfence_vma) begin
            res_sfence_valid      = 1'b1;
            res_sfence_va_valid   = (rs1_q != 5'd0);
            res_sfence_va         = (rs1_q != 5'd0) ? rs1_data_q : {P_XLEN{1'b0}};
            res_sfence_asid_valid = (rs2_q != 5'd0);
            res_sfence_asid       = (rs2_q != 5'd0) ? sfence_asid_src : 16'd0;
        end
    end

    // ========================================================================
    // Sequential Storage: Control Registers (Reset to 0)
    // ========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            csr_we_q                 <= 1'b0;
            fence_q                  <= 1'b0;
            fence_i_q                <= 1'b0;
            satp_flush_q             <= 1'b0;
            sfence_vma_valid_q       <= 1'b0;
            sfence_vma_vaddr_valid_q <= 1'b0;
            sfence_vma_asid_valid_q  <= 1'b0;
            sys_ecall_q              <= 1'b0;
            sys_ebreak_q             <= 1'b0;
            sys_mret_q               <= 1'b0;
            sys_sret_q               <= 1'b0;
            wb_valid_q               <= 1'b0;
            wb_rd_we_q               <= 1'b0;
            wb_exc_valid_q           <= 1'b0;
        end
        else if (i_flush) begin
            csr_we_q                 <= 1'b0;
            fence_q                  <= 1'b0;
            fence_i_q                <= 1'b0;
            satp_flush_q             <= 1'b0;
            sfence_vma_valid_q       <= 1'b0;
            sfence_vma_vaddr_valid_q <= 1'b0;
            sfence_vma_asid_valid_q  <= 1'b0;
            sys_ecall_q              <= 1'b0;
            sys_ebreak_q             <= 1'b0;
            sys_mret_q               <= 1'b0;
            sys_sret_q               <= 1'b0;
            wb_valid_q               <= 1'b0;
            wb_rd_we_q               <= 1'b0;
            wb_exc_valid_q           <= 1'b0;
        end
        else begin
            // Default: 1-cycle side-effect pulses auto-clear after ST_DONE entry
            csr_we_q                 <= 1'b0;
            fence_q                  <= 1'b0;
            fence_i_q                <= 1'b0;
            satp_flush_q             <= 1'b0;
            sfence_vma_valid_q       <= 1'b0;
            sfence_vma_vaddr_valid_q <= 1'b0;
            sfence_vma_asid_valid_q  <= 1'b0;
            sys_ecall_q              <= 1'b0;
            sys_ebreak_q             <= 1'b0;
            sys_mret_q               <= 1'b0;
            sys_sret_q               <= 1'b0;

            if (exec_fire) begin
                csr_we_q                 <= res_csr_we;
                fence_q                  <= res_fence;
                fence_i_q                <= res_fence_i;
                satp_flush_q             <= res_satp_flush;
                sfence_vma_valid_q       <= res_sfence_valid;
                sfence_vma_vaddr_valid_q <= res_sfence_va_valid;
                sfence_vma_asid_valid_q  <= res_sfence_asid_valid;
                sys_ecall_q              <= res_ecall;
                sys_ebreak_q             <= res_ebreak;
                sys_mret_q               <= res_mret;
                sys_sret_q               <= res_sret;
                wb_valid_q               <= 1'b1;
                wb_rd_we_q               <= res_rd_we;
                wb_exc_valid_q           <= res_exc_valid;
            end
            else if (done_fire) begin
                wb_valid_q               <= 1'b0;
                wb_rd_we_q               <= 1'b0;
                wb_exc_valid_q           <= 1'b0;
            end
        end
    end

    // ========================================================================
    // Sequential Storage: Datapath Payload Registers (Architecture-Driven)
    // ========================================================================
    logic [p_rep_banks-1:0] accept_fire_b;
    logic [p_rep_banks-1:0] exec_fire_b;

    genvar g_b;
    generate
        for (g_b = 0; g_b < p_rep_banks; g_b = g_b + 1) begin : g_fire_bank
            assign accept_fire_b[g_b] = state_idle_rep_q[g_b] && i_valid && (!i_flush);
            assign exec_fire_b[g_b]   = state_exec_rep_q[g_b] && (!i_flush);
        end
    endgenerate

    generate
        if (P_XLEN == 64) begin : g_dp_rv64
            always_ff @(posedge clk) begin
                // Accept-stage datapath (fanout <= 36 per bank)
                if (accept_fire_b[0]) begin
                    tag_q          <= i_tag;
                    raw_inst_q     <= i_uop.raw_inst;
                    is_rvc_q       <= i_uop.is_rvc;
                end
                if (accept_fire_b[1]) begin
                    fu_q           <= i_uop.fu;
                    csr_op_q       <= i_uop.csr_op;
                    csr_addr_q     <= i_uop.csr_addr;
                    sys_op_q       <= i_uop.sys_op;
                    rs1_q          <= i_uop.rs1;
                    rs2_q          <= i_uop.rs2;
                    rd_q           <= i_uop.rd;
                    rd_we_q        <= i_uop.rd_we;
                    in_exc_valid_q <= i_uop.exc_valid;
                    in_exc_cause_q <= i_uop.exc_cause;
                    for (int k = 0; k < p_xlen_slices16; k = k + 1) begin
                        csr_use_imm_rep_q[k] <= i_uop.csr_use_imm;
                        csr_op_rep_q[k]      <= i_uop.csr_op;
                    end
                end
                if (accept_fire_b[2]) begin
                    pc_q[31:0]     <= i_uop.pc[31:0];
                end
                if (accept_fire_b[3]) begin
                    pc_q[63:32]    <= i_uop.pc[63:32];
                end
                if (accept_fire_b[4]) begin
                    rs1_data_q[31:0]  <= i_rs1_data[31:0];
                end
                if (accept_fire_b[5]) begin
                    rs1_data_q[63:32] <= i_rs1_data[63:32];
                end
                if (accept_fire_b[6]) begin
                    rs2_data_q[31:0]  <= i_rs2_data[31:0];
                end
                if (accept_fire_b[7]) begin
                    rs2_data_q[63:32] <= i_rs2_data[63:32];
                end

                // Exec-stage datapath (fanout <= 38 per bank)
                if (exec_fire_b[0]) begin
                    csr_waddr_q       <= csr_addr_q;
                    sfence_vma_asid_q <= res_sfence_asid;
                    wb_tag_q          <= tag_q;
                    wb_rd_q           <= rd_q;
                    wb_exc_cause_q    <= res_exc_cause;
                end
                if (exec_fire_b[1]) begin
                    csr_wdata_q[31:0]  <= csr_new_val[31:0];
                end
                if (exec_fire_b[2]) begin
                    csr_wdata_q[63:32] <= csr_new_val[63:32];
                end
                if (exec_fire_b[3]) begin
                    sfence_vma_vaddr_q[31:0]  <= res_sfence_va[31:0];
                end
                if (exec_fire_b[4]) begin
                    sfence_vma_vaddr_q[63:32] <= res_sfence_va[63:32];
                end
                if (exec_fire_b[5]) begin
                    wb_data_q[31:0]  <= res_wb_data[31:0];
                end
                if (exec_fire_b[6]) begin
                    wb_data_q[63:32] <= res_wb_data[63:32];
                end
                if (exec_fire_b[7]) begin
                    wb_tval_q        <= res_tval;
                end
            end
        end
        else begin : g_dp_rv32
            always_ff @(posedge clk) begin
                // Accept-stage datapath (fanout <= 36 per bank)
                if (accept_fire_b[0]) begin
                    tag_q          <= i_tag;
                    raw_inst_q     <= i_uop.raw_inst;
                    is_rvc_q       <= i_uop.is_rvc;
                end
                if (accept_fire_b[1]) begin
                    fu_q           <= i_uop.fu;
                    csr_op_q       <= i_uop.csr_op;
                    csr_addr_q     <= i_uop.csr_addr;
                    sys_op_q       <= i_uop.sys_op;
                    rs1_q          <= i_uop.rs1;
                    rs2_q          <= i_uop.rs2;
                    rd_q           <= i_uop.rd;
                    rd_we_q        <= i_uop.rd_we;
                    in_exc_valid_q <= i_uop.exc_valid;
                    in_exc_cause_q <= i_uop.exc_cause;
                    for (int k = 0; k < p_xlen_slices16; k = k + 1) begin
                        csr_use_imm_rep_q[k] <= i_uop.csr_use_imm;
                        csr_op_rep_q[k]      <= i_uop.csr_op;
                    end
                end
                if (accept_fire_b[2]) begin
                    pc_q           <= i_uop.pc[P_XLEN-1:0];
                end
                if (accept_fire_b[3]) begin
                    rs1_data_q     <= i_rs1_data;
                end
                if (accept_fire_b[4]) begin
                    rs2_data_q     <= i_rs2_data;
                end

                // Exec-stage datapath (fanout <= 38 per bank)
                if (exec_fire_b[0]) begin
                    csr_waddr_q       <= csr_addr_q;
                    sfence_vma_asid_q <= res_sfence_asid;
                    wb_tag_q          <= tag_q;
                    wb_rd_q           <= rd_q;
                    wb_exc_cause_q    <= res_exc_cause;
                end
                if (exec_fire_b[1]) begin
                    csr_wdata_q       <= csr_new_val;
                end
                if (exec_fire_b[2]) begin
                    sfence_vma_vaddr_q <= res_sfence_va;
                end
                if (exec_fire_b[3]) begin
                    wb_data_q         <= res_wb_data;
                end
                if (exec_fire_b[4]) begin
                    wb_tval_q         <= res_tval;
                end
            end
        end
    endgenerate

    // ========================================================================
    // Output Assignments
    // ========================================================================
    assign o_ready = (state_q == ST_IDLE);
    assign o_busy  = (state_q != ST_IDLE);

    // CSR read port (active during ST_EXEC)
    assign o_csr_raddr = csr_addr_q;
    assign o_csr_rsel  = csr_rsel_c;

    // CSR write port (1-cycle registered pulse in ST_DONE, gated by !i_flush)
    assign o_csr_we    = csr_we_q && (!i_flush);
    assign o_csr_waddr = csr_waddr_q;
    assign o_csr_wdata = csr_wdata_q;

    // Hold asynchronous CLINT interrupts while any CSR op is in flight
    assign o_csr_irq_hold = ((state_q != ST_IDLE) && is_csr_op) || csr_we_q;

    // SYS / Fence / CLINT side-effect pulses (1-cycle, gated by !i_flush)
    assign o_fence                  = fence_q && (!i_flush);
    assign o_fence_i                = fence_i_q && (!i_flush);
    assign o_satp_flush             = satp_flush_q && (!i_flush);
    assign o_sfence_vma_valid       = sfence_vma_valid_q && (!i_flush);
    assign o_sfence_vma_vaddr       = sfence_vma_vaddr_q;
    assign o_sfence_vma_vaddr_valid = sfence_vma_vaddr_valid_q && (!i_flush);
    assign o_sfence_vma_asid        = sfence_vma_asid_q;
    assign o_sfence_vma_asid_valid  = sfence_vma_asid_valid_q && (!i_flush);

    assign o_sys_ecall              = sys_ecall_q && (!i_flush);
    assign o_sys_ebreak             = sys_ebreak_q && (!i_flush);
    assign o_sys_mret               = sys_mret_q && (!i_flush);
    assign o_sys_sret               = sys_sret_q && (!i_flush);
    assign o_sys_pc                 = pc_q;
    assign o_sys_is_rvc             = is_rvc_q;

    // WB completion packet (compatible with p8_commit_wb slow port)
    assign o_wb.valid     = wb_valid_q && (!i_flush);
    assign o_wb.tag       = wb_tag_q;
    assign o_wb.rd        = wb_rd_q;
    assign o_wb.rd_we     = wb_rd_we_q;
    assign o_wb.exc_valid = wb_exc_valid_q;
    assign o_wb.exc_cause = wb_exc_cause_q;

    generate
        if (p8_pkg::p_xlen == P_XLEN) begin : g_wb_same_w
            assign o_wb.data = wb_data_q;
            assign o_wb.tval = wb_tval_q;
        end
        else if (p8_pkg::p_xlen > P_XLEN) begin : g_wb_zext
            assign o_wb.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, wb_data_q};
            assign o_wb.tval = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, wb_tval_q};
        end
        else begin : g_wb_trunc
            assign o_wb.data = wb_data_q[p8_pkg::p_xlen-1:0];
            assign o_wb.tval = wb_tval_q[p8_pkg::p_xlen-1:0];
        end
    endgenerate

endmodule

`default_nettype wire
