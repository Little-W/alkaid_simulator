`default_nettype none

// ============================================================================
// Module: p8_csr_file
// Description: Standalone RISC-V RV64IMAC (Sv39) / RV32IMAC (Sv32) M/S-mode
//              CSR register file for the Alkaid P8 (8-stage, 3-wide
//              superscalar) core.
//              - Zero dependency on P5-and-below core RTL files.
//              - Parameterizable on P_XLEN (64 default, 32 supported).
//              - Matches p8_csr_sys_unit CSR read/write/gating ports and
//                p8_commit_wb trap/retire/interrupt ports.
//              - Uses 8-bit carry-skip segmented trap vector adder and split
//                32b/32b 64-bit counters to guarantee Yosys 6-LUT LTP <= 12,
//                SCC = 0.
// ============================================================================
module p8_csr_file #(
    parameter int                  P_XLEN              = p8_pkg::p_xlen,
    parameter bit                  P_ENABLE_SUPERVISOR = 1'b1,
    parameter bit                  P_ENABLE_MMU_SV39   = 1'b0,
    parameter logic [P_XLEN-1:0]   P_HART_ID           = '0,
    parameter logic [P_XLEN-1:0]   P_VENDOR_ID         = '0,
    parameter logic [P_XLEN-1:0]   P_ARCH_ID           = '0,
    parameter logic [P_XLEN-1:0]   P_IMP_ID            = '0,
    parameter bit                  P_ENABLE_MMU_SV32   = 1'b0
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // ------------------------------------------------------------------------
    // CSR Read / Write Interface (from p8_csr_sys_unit)
    // ------------------------------------------------------------------------
    input  wire logic [11:0]            i_csr_raddr,
    input  wire logic [5:0]             i_csr_rsel,
    output logic [P_XLEN-1:0]      o_csr_rdata,

    input  wire logic                   i_csr_we,
    input  wire logic [11:0]            i_csr_waddr,
    input  wire logic [P_XLEN-1:0]      i_csr_wdata,

    // ------------------------------------------------------------------------
    // Privilege & Gating Outputs (to p8_csr_sys_unit & p8_mem_bridge)
    // ------------------------------------------------------------------------
    output logic [1:0]             o_cur_priv,
    output logic                   o_mstatus_tvm,
    output logic                   o_mstatus_tw,
    output logic                   o_mstatus_tsr,
    output logic                   o_mstatus_mprv,
    output logic [1:0]             o_mstatus_mpp,
    output logic                   o_mstatus_sum,
    output logic                   o_mstatus_mxr,
    output logic [2:0]             o_mcounteren,
    output logic [2:0]             o_scounteren,
    output logic                   o_csr_seip_sw,
    output logic [P_XLEN-1:0]      o_satp,

    // ------------------------------------------------------------------------
    // Interrupt Inputs & Pending Interrupt Output (to p8_commit_wb)
    // ------------------------------------------------------------------------
    input  wire logic                   i_irq_mtip,
    input  wire logic                   i_irq_msip,
    input  wire logic                   i_irq_meip,
    input  wire logic                   i_irq_seip,

    output logic                   o_irq_valid,
    output logic [3:0]             o_irq_cause,

    // ------------------------------------------------------------------------
    // Trap Entry & MRET/SRET Return Interface (p8_commit_wb & p8_csr_sys_unit)
    // ------------------------------------------------------------------------
    input  wire logic                   i_trap_valid,
    input  wire logic [P_XLEN-1:0]      i_trap_pc,
    input  wire logic [P_XLEN-1:0]      i_trap_cause,
    input  wire logic [P_XLEN-1:0]      i_trap_tval,
    output logic [P_XLEN-1:0]      o_trap_pc,

    input  wire logic                   i_sys_mret,
    input  wire logic                   i_sys_sret,
    output logic [P_XLEN-1:0]      o_mret_pc,
    output logic [P_XLEN-1:0]      o_sret_pc,

    // ------------------------------------------------------------------------
    // Retirement & Performance Counter Interface
    // ------------------------------------------------------------------------
    input  wire logic [1:0]             i_commit_count,
    output logic [63:0]            o_cycle_count,
    output logic [63:0]            o_instret_count,

    // ------------------------------------------------------------------------
    // Optional External mtime Input & Debug Observability Outputs
    // ------------------------------------------------------------------------
    input  wire logic [63:0]            i_mtime,
    output logic [P_XLEN-1:0]      o_dbg_mcause,
    output logic [P_XLEN-1:0]      o_dbg_mepc,
    output logic [P_XLEN-1:0]      o_dbg_mtval,
    output logic [P_XLEN-1:0]      o_dbg_scause,
    output logic [P_XLEN-1:0]      o_dbg_sepc,
    output logic [P_XLEN-1:0]      o_dbg_stval
);

    // ========================================================================
    // Local Parameters
    // ========================================================================
    localparam logic [1:0] p_priv_u = 2'b00;
    localparam logic [1:0] p_priv_s = 2'b01;
    localparam logic [1:0] p_priv_m = 2'b11;

    localparam bit p_enable_mmu    = (P_XLEN == 64) ? P_ENABLE_MMU_SV39
                                                    : (P_ENABLE_MMU_SV32 || P_ENABLE_MMU_SV39);
    localparam int p_xlen_bytes    = P_XLEN / 8;
    localparam int p_xlen_slices16 = P_XLEN / 16;
    localparam int p_pmpaddr_w     = (P_XLEN == 64) ? 54 : 32;

    // RV64IMAC / RV32IMAC (+ S/U when supervisor enabled):
    // MXL = 2'b10 (RV64) at [63:62] or 2'b01 (RV32) at [31:30]
    // Extensions: A(0), C(2), I(8), M(12), S(18), U(20)
    localparam logic [25:0] p_misa_ext = P_ENABLE_SUPERVISOR ? 26'h014_1105 : 26'h000_1105;
    localparam logic [1:0]  p_misa_mxl = (P_XLEN == 64) ? 2'b10 : 2'b01;
    localparam logic [P_XLEN-1:0] p_misa_val = {p_misa_mxl, {(P_XLEN - 28){1'b0}}, p_misa_ext};

    // Delegatable exception & interrupt masks
    localparam logic [15:0] p_medeleg_mask = 16'hF7FF; // Exclude bit 11 (M-mode ECALL)
    localparam logic [11:0] p_mideleg_mask = 12'h222;  // SSIP(1), STIP(5), SEIP(9)
    localparam logic [11:0] p_mie_mask     = 12'hAAA;  // SSIP(1), MSIP(3), STIP(5), MTIP(7), SEIP(9), MEIP(11)

    // Standard CSR addresses
    localparam logic [11:0] p_csr_sstatus       = 12'h100;
    localparam logic [11:0] p_csr_sie           = 12'h104;
    localparam logic [11:0] p_csr_stvec         = 12'h105;
    localparam logic [11:0] p_csr_scounteren    = 12'h106;
    localparam logic [11:0] p_csr_sscratch      = 12'h140;
    localparam logic [11:0] p_csr_sepc          = 12'h141;
    localparam logic [11:0] p_csr_scause        = 12'h142;
    localparam logic [11:0] p_csr_stval         = 12'h143;
    localparam logic [11:0] p_csr_sip           = 12'h144;
    localparam logic [11:0] p_csr_satp          = 12'h180;
    localparam logic [11:0] p_csr_mstatus       = 12'h300;
    localparam logic [11:0] p_csr_medeleg       = 12'h302;
    localparam logic [11:0] p_csr_mideleg       = 12'h303;
    localparam logic [11:0] p_csr_mie           = 12'h304;
    localparam logic [11:0] p_csr_mtvec         = 12'h305;
    localparam logic [11:0] p_csr_mcounteren    = 12'h306;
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

    // Interrupt cause codes
    localparam logic [3:0] p_irq_ssi = 4'd1;
    localparam logic [3:0] p_irq_msi = 4'd3;
    localparam logic [3:0] p_irq_sti = 4'd5;
    localparam logic [3:0] p_irq_mti = 4'd7;
    localparam logic [3:0] p_irq_sei = 4'd9;
    localparam logic [3:0] p_irq_mei = 4'd11;

    // ========================================================================
    // Architectural CSR State Registers (*_q)
    // ========================================================================
    localparam int p_trap_banks   = (P_XLEN == 64) ? 5 : 3;
    localparam int p_csr_wr_banks = 1 + p_xlen_slices16;
    logic [1:0]                               cur_priv_q;
    (* keep = 1 *) logic [p_trap_banks-1:0]   priv_not_m_rep_q;
    (* keep = 1 *) logic [p_csr_wr_banks-1:0] priv_valid_rep_q;

    // mstatus / sstatus fields
    logic               mstatus_sie_q;
    logic               mstatus_mie_q;
    logic               mstatus_spie_q;
    logic               mstatus_mpie_q;
    logic               mstatus_spp_q;
    logic [1:0]         mstatus_mpp_q;
    logic               mstatus_mprv_q;
    logic               mstatus_sum_q;
    logic               mstatus_mxr_q;
    logic               mstatus_tvm_q;
    logic               mstatus_tw_q;
    logic               mstatus_tsr_q;

    // M-mode CSRs
    logic [15:0]        medeleg_q;
    logic [11:0]        mideleg_q;
    logic [11:0]        mie_q;
    logic [P_XLEN-1:0]  mtvec_q;
    logic [2:0]         mcounteren_q;
    logic [2:0]         mcountinhibit_q;
    logic [P_XLEN-1:0]  mscratch_q;
    logic [P_XLEN-1:0]  mepc_q;
    logic               mcause_irq_q;
    logic [3:0]         mcause_code_q;
    logic [P_XLEN-1:0]  mtval_q;

    // S-mode CSRs
    logic [P_XLEN-1:0]  stvec_q;
    logic [2:0]         scounteren_q;
    logic [P_XLEN-1:0]  sscratch_q;
    logic [P_XLEN-1:0]  sepc_q;
    logic               scause_irq_q;
    logic [3:0]         scause_code_q;
    logic [P_XLEN-1:0]  stval_q;
    logic [P_XLEN-1:0]  satp_q;

    // Minimal WARL PMP CSRs (pmpcfg0 + pmpaddr0..3)
    logic [P_XLEN-1:0]      pmpcfg0_q;
    logic [p_pmpaddr_w-1:0] pmpaddr0_q;
    logic [p_pmpaddr_w-1:0] pmpaddr1_q;
    logic [p_pmpaddr_w-1:0] pmpaddr2_q;
    logic [p_pmpaddr_w-1:0] pmpaddr3_q;

    // Software-writable interrupt pending bits in mip/sip
    logic               mip_ssip_q;
    logic               mip_stip_q;
    logic               mip_seip_sw_q;

    // Registered interrupt outputs (1-cycle pipeline cut from cur_priv_q / mstatus)
    logic               irq_valid_q;
    logic [3:0]         irq_cause_q;

    // 64-bit hardware performance counters + registered low-half wrap flags
    logic [63:0]        mcycle_q;
    logic               mcycle_lo_max_q;
    logic [63:0]        minstret_q;
    logic               minstret_lo_top30_q;

    // ========================================================================
    // Local Combinational Signals
    // ========================================================================
    logic [P_XLEN-1:0]  mstatus_val;
    logic [P_XLEN-1:0]  sstatus_val;
    logic [11:0]        mip_eff;
    logic [11:0]        sip_eff;
    logic [11:0]        sie_eff;

    // Interrupt prioritization
    logic [11:0]        m_irq_pending;
    logic [11:0]        s_irq_pending;
    logic               m_irq_global_en;
    logic               s_irq_global_en;
    logic [11:0]        irq_active;
    logic               irq_valid_c;
    logic [3:0]         irq_cause_c;

    logic               unused_signals;
    assign unused_signals = (^i_csr_raddr)
                          ^ i_trap_pc[0]
                          ^ (^i_trap_cause[P_XLEN-2:4])
                          ^ irq_active[0] ^ irq_active[2] ^ irq_active[4]
                          ^ irq_active[6] ^ irq_active[8] ^ irq_active[10];

    // Trap delegation & target calculation (+ fanout-balanced per-bank copies)
    logic                                     trap_is_irq;
    logic [3:0]                               trap_code;
    logic                                     trap_deleg_s;
    (* keep = 1 *) logic [p_trap_banks-1:0]   trap_deleg_s_b;
    (* keep = 1 *) logic [p_csr_wr_banks-1:0] csr_wr_en_b;
    logic [P_XLEN-1:0]                        m_trap_pc;
    logic [P_XLEN-1:0]                        s_trap_pc;

    // Split 32b/32b counters with registered carry-out for low LUT depth
    logic [31:0]        mcycle_lo_inc;
    logic [31:0]        mcycle_hi_inc;
    logic [31:0]        mcycle_lo_nxt;
    logic [31:0]        mcycle_hi_nxt;
    logic               unused_cyc_lo_co;
    logic               unused_cyc_hi_co;

    logic [31:0]        minstret_lo_inc;
    logic [31:0]        minstret_hi_inc;
    logic [31:0]        minstret_lo_nxt;
    logic [31:0]        minstret_hi_nxt;
    logic [2:0]         inst_low2_sum;
    logic               inst_lo_carry;
    logic               unused_inst_lo_co;
    logic               unused_inst_hi_co;

    // ========================================================================
    // Composed Status & Interrupt Views (RV64 vs RV32 via generate)
    // ========================================================================
    generate
        if (P_XLEN == 64) begin : g_status_rv64
            assign mstatus_val = {
                28'd0,
                (P_ENABLE_SUPERVISOR ? 2'b10 : 2'b00), // SXL [35:34]
                (P_ENABLE_SUPERVISOR ? 2'b10 : 2'b00), // UXL [33:32]
                9'd0,
                mstatus_tsr_q,                         // TSR [22]
                mstatus_tw_q,                          // TW  [21]
                mstatus_tvm_q,                         // TVM [20]
                mstatus_mxr_q,                         // MXR [19]
                mstatus_sum_q,                         // SUM [18]
                mstatus_mprv_q,                        // MPRV[17]
                2'b00,                                 // XS  [16:15]
                2'b00,                                 // FS  [14:13]
                mstatus_mpp_q,                         // MPP [12:11]
                2'b00,                                 // VS  [10:9]
                mstatus_spp_q,                         // SPP [8]
                mstatus_mpie_q,                        // MPIE[7]
                1'b0,                                  // UBE [6]
                mstatus_spie_q,                        // SPIE[5]
                1'b0,                                  // WPRI[4]
                mstatus_mie_q,                         // MIE [3]
                1'b0,                                  // WPRI[2]
                mstatus_sie_q,                         // SIE [1]
                1'b0                                   // WPRI[0]
            };

            assign sstatus_val = {
                30'd0,
                (P_ENABLE_SUPERVISOR ? 2'b10 : 2'b00), // UXL [33:32]
                12'd0,
                mstatus_mxr_q,                         // MXR [19]
                mstatus_sum_q,                         // SUM [18]
                9'd0,
                mstatus_spp_q,                         // SPP [8]
                2'b00,
                mstatus_spie_q,                        // SPIE[5]
                3'b000,
                mstatus_sie_q,                         // SIE [1]
                1'b0
            };
        end
        else begin : g_status_rv32
            // RV32 32-bit mstatus/sstatus (no SXL/UXL; mstatush at 0x310 is 0)
            assign mstatus_val = {
                9'd0,                                  // SD[31], WPRI[30:23]
                mstatus_tsr_q,                         // TSR [22]
                mstatus_tw_q,                          // TW  [21]
                mstatus_tvm_q,                         // TVM [20]
                mstatus_mxr_q,                         // MXR [19]
                mstatus_sum_q,                         // SUM [18]
                mstatus_mprv_q,                        // MPRV[17]
                2'b00,                                 // XS  [16:15]
                2'b00,                                 // FS  [14:13]
                mstatus_mpp_q,                         // MPP [12:11]
                2'b00,                                 // VS  [10:9]
                mstatus_spp_q,                         // SPP [8]
                mstatus_mpie_q,                        // MPIE[7]
                1'b0,                                  // UBE [6]
                mstatus_spie_q,                        // SPIE[5]
                1'b0,                                  // WPRI[4]
                mstatus_mie_q,                         // MIE [3]
                1'b0,                                  // WPRI[2]
                mstatus_sie_q,                         // SIE [1]
                1'b0                                   // WPRI[0]
            };

            assign sstatus_val = {
                12'd0,                                 // SD[31], WPRI[30:20]
                mstatus_mxr_q,                         // MXR [19]
                mstatus_sum_q,                         // SUM [18]
                9'd0,
                mstatus_spp_q,                         // SPP [8]
                2'b00,
                mstatus_spie_q,                        // SPIE[5]
                3'b000,
                mstatus_sie_q,                         // SIE [1]
                1'b0
            };
        end
    endgenerate

    assign mip_eff = {
        i_irq_meip,                            // MEIP [11]
        1'b0,
        (mip_seip_sw_q || i_irq_seip),         // SEIP [9]
        1'b0,
        i_irq_mtip,                            // MTIP [7]
        1'b0,
        mip_stip_q,                            // STIP [5]
        1'b0,
        i_irq_msip,                            // MSIP [3]
        1'b0,
        mip_ssip_q,                            // SSIP [1]
        1'b0
    };

    assign sip_eff = mip_eff & mideleg_q;
    assign sie_eff = mie_q   & mideleg_q;

    // ========================================================================
    // Pending Interrupt Prioritization (MEI > MSI > MTI > SEI > SSI > STI)
    // ========================================================================
    assign m_irq_global_en = (cur_priv_q != p_priv_m) || mstatus_mie_q;
    assign s_irq_global_en = P_ENABLE_SUPERVISOR
                          && ((cur_priv_q == p_priv_u) || ((cur_priv_q == p_priv_s) && mstatus_sie_q));

    assign m_irq_pending   = m_irq_global_en ? (mip_eff & mie_q & (~mideleg_q)) : 12'd0;
    assign s_irq_pending   = s_irq_global_en ? (mip_eff & mie_q & mideleg_q)    : 12'd0;
    assign irq_active      = (|m_irq_pending) ? m_irq_pending : s_irq_pending;

    always_comb begin
        irq_valid_c = 1'b0;
        irq_cause_c = 4'd0;

        if (irq_active[11]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_mei;
        end
        else if (irq_active[3]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_msi;
        end
        else if (irq_active[7]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_mti;
        end
        else if (irq_active[9]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_sei;
        end
        else if (irq_active[1]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_ssi;
        end
        else if (irq_active[5]) begin
            irq_valid_c = 1'b1;
            irq_cause_c = p_irq_sti;
        end
    end

    // ========================================================================
    // Trap Delegation & Parallel 8-Bit Carry-Skip Target PC (LTP <= 12)
    // ========================================================================
    assign trap_is_irq = i_trap_cause[P_XLEN-1];
    assign trap_code   = i_trap_cause[3:0];

    logic trap_deleg_mask_hit;
    always_comb begin
        trap_deleg_mask_hit = 1'b0;
        if (trap_is_irq) begin
            if (trap_code < 4'd12) begin
                trap_deleg_mask_hit = mideleg_q[trap_code];
            end
        end
        else begin
            trap_deleg_mask_hit = medeleg_q[trap_code];
        end
    end

    assign trap_deleg_s = P_ENABLE_SUPERVISOR && priv_not_m_rep_q[0] && trap_deleg_mask_hit;

    genvar g_tb;
    generate
        for (g_tb = 0; g_tb < p_trap_banks; g_tb = g_tb + 1) begin : g_trap_bank
            assign trap_deleg_s_b[g_tb] = P_ENABLE_SUPERVISOR && priv_not_m_rep_q[g_tb] && trap_deleg_mask_hit;
        end
    endgenerate

    genvar g_cb;
    generate
        for (g_cb = 0; g_cb < p_csr_wr_banks; g_cb = g_cb + 1) begin : g_csr_wr_bank
            assign csr_wr_en_b[g_cb] =
                priv_valid_rep_q[g_cb] && (!i_trap_valid) && (!i_sys_mret)
             && (!(P_ENABLE_SUPERVISOR && i_sys_sret)) && i_csr_we;
        end
    endgenerate

    // M-mode vectored target (mtvec_base + 4*cause) in parallel with delegation
    logic [8:0]                mtv_b0_ext;
    logic [p_xlen_bytes-1:0]   mtv_all1;
    logic [p_xlen_bytes-1:0]   mtv_cin;
    logic [P_XLEN-1:0]         mtv_vec_pc;
    logic                      m_is_vectored;

    assign m_is_vectored   = trap_is_irq && (mtvec_q[1:0] == 2'b01);
    assign mtv_b0_ext      = {1'b0, mtvec_q[7:2], 2'b00} + {3'd0, trap_code, 2'b00};
    assign mtv_vec_pc[7:0] = mtv_b0_ext[7:0];
    assign mtv_all1[0]     = 1'b0;
    assign mtv_cin[0]      = 1'b0;
    assign mtv_cin[1]      = mtv_b0_ext[8];

    genvar g_m;
    generate
        for (g_m = 1; g_m < p_xlen_bytes; g_m = g_m + 1) begin : g_mtv_byte
            logic       unused_co;
            logic [7:0] byte_inc;

            assign mtv_all1[g_m] = &mtvec_q[g_m*8 +: 8];
            if (g_m > 1) begin : g_mtv_c
                assign mtv_cin[g_m] = mtv_b0_ext[8] && (&mtv_all1[g_m-1:1]);
            end
            assign {unused_co, byte_inc}  = {1'b0, mtvec_q[g_m*8 +: 8]} + 9'd1;
            assign mtv_vec_pc[g_m*8 +: 8] = mtv_cin[g_m] ? byte_inc : mtvec_q[g_m*8 +: 8];
        end
    endgenerate

    logic unused_mtv_meta;
    assign unused_mtv_meta = mtv_all1[0] ^ mtv_all1[p_xlen_bytes-1] ^ mtv_cin[0];

    assign m_trap_pc = m_is_vectored ? mtv_vec_pc : {mtvec_q[P_XLEN-1:2], 2'b00};

    // S-mode vectored target (stvec_base + 4*cause) in parallel with delegation
    logic [8:0]                stv_b0_ext;
    logic [p_xlen_bytes-1:0]   stv_all1;
    logic [p_xlen_bytes-1:0]   stv_cin;
    logic [P_XLEN-1:0]         stv_vec_pc;
    logic                      s_is_vectored;

    assign s_is_vectored   = trap_is_irq && (stvec_q[1:0] == 2'b01);
    assign stv_b0_ext      = {1'b0, stvec_q[7:2], 2'b00} + {3'd0, trap_code, 2'b00};
    assign stv_vec_pc[7:0] = stv_b0_ext[7:0];
    assign stv_all1[0]     = 1'b0;
    assign stv_cin[0]      = 1'b0;
    assign stv_cin[1]      = stv_b0_ext[8];

    genvar g_s;
    generate
        for (g_s = 1; g_s < p_xlen_bytes; g_s = g_s + 1) begin : g_stv_byte
            logic       unused_co;
            logic [7:0] byte_inc;

            assign stv_all1[g_s] = &stvec_q[g_s*8 +: 8];
            if (g_s > 1) begin : g_stv_c
                assign stv_cin[g_s] = stv_b0_ext[8] && (&stv_all1[g_s-1:1]);
            end
            assign {unused_co, byte_inc}  = {1'b0, stvec_q[g_s*8 +: 8]} + 9'd1;
            assign stv_vec_pc[g_s*8 +: 8] = stv_cin[g_s] ? byte_inc : stvec_q[g_s*8 +: 8];
        end
    endgenerate

    logic unused_stv_meta;
    assign unused_stv_meta = stv_all1[0] ^ stv_all1[p_xlen_bytes-1] ^ stv_cin[0];

    assign s_trap_pc = s_is_vectored ? stv_vec_pc : {stvec_q[P_XLEN-1:2], 2'b00};

    assign o_trap_pc = trap_deleg_s ? s_trap_pc : m_trap_pc;

    // ========================================================================
    // Split 32-Bit/32-Bit 64-Bit Counters (LTP <= 10, Exact 64-Bit Semantics)
    // Invariants:
    //   mcycle_lo_max_q     == (mcycle_q[31:0]    == 32'hFFFF_FFFF)
    //   minstret_lo_top30_q == (minstret_q[31:2]  == 30'h3FFF_FFFF)
    // ========================================================================
    assign {unused_cyc_lo_co, mcycle_lo_inc} = {1'b0, mcycle_q[31:0]}  + 33'd1;
    assign {unused_cyc_hi_co, mcycle_hi_inc} = {1'b0, mcycle_q[63:32]} + 33'd1;

    assign {unused_inst_lo_co, minstret_lo_inc} = {1'b0, minstret_q[31:0]}  + {31'd0, i_commit_count};
    assign {unused_inst_hi_co, minstret_hi_inc} = {1'b0, minstret_q[63:32]} + 33'd1;
    assign inst_low2_sum = {1'b0, minstret_q[1:0]} + {1'b0, i_commit_count};
    logic [1:0] unused_inst_low2;
    assign unused_inst_low2 = inst_low2_sum[1:0];
    assign inst_lo_carry    = minstret_lo_top30_q && inst_low2_sum[2];

    logic csr_wr_en_cnt;
    logic csr_wr_mcycle;
    logic csr_wr_minstret;
    assign csr_wr_en_cnt   = (!i_trap_valid) && (!i_sys_mret) && (!(P_ENABLE_SUPERVISOR && i_sys_sret)) && i_csr_we;
    assign csr_wr_mcycle   = csr_wr_en_cnt && (i_csr_waddr == p_csr_mcycle);
    assign csr_wr_minstret = csr_wr_en_cnt && (i_csr_waddr == p_csr_minstret);

    assign mcycle_lo_nxt = csr_wr_mcycle         ? i_csr_wdata[31:0] :
                           (!mcountinhibit_q[0]) ? mcycle_lo_inc     :
                                                   mcycle_q[31:0];

    assign minstret_lo_nxt = csr_wr_minstret                                    ? i_csr_wdata[31:0] :
                             ((!mcountinhibit_q[2]) && (i_commit_count != 2'd0)) ? minstret_lo_inc  :
                                                                                   minstret_q[31:0];

    generate
        if (P_XLEN == 64) begin : g_cnt_hi_rv64
            assign mcycle_hi_nxt = csr_wr_mcycle                              ? i_csr_wdata[63:32] :
                                   ((!mcountinhibit_q[0]) && mcycle_lo_max_q) ? mcycle_hi_inc      :
                                                                                mcycle_q[63:32];

            assign minstret_hi_nxt = csr_wr_minstret                                                     ? i_csr_wdata[63:32] :
                                     ((!mcountinhibit_q[2]) && (i_commit_count != 2'd0) && inst_lo_carry) ? minstret_hi_inc   :
                                                                                                           minstret_q[63:32];
        end
        else begin : g_cnt_hi_rv32
            logic csr_wr_mcycleh;
            logic csr_wr_minstreth;
            assign csr_wr_mcycleh   = csr_wr_en_cnt && (i_csr_waddr == p_csr_mcycleh);
            assign csr_wr_minstreth = csr_wr_en_cnt && (i_csr_waddr == p_csr_minstreth);

            assign mcycle_hi_nxt = csr_wr_mcycleh                                                ? i_csr_wdata[31:0] :
                                   ((!csr_wr_mcycle) && (!mcountinhibit_q[0]) && mcycle_lo_max_q) ? mcycle_hi_inc    :
                                                                                                    mcycle_q[63:32];

            assign minstret_hi_nxt = csr_wr_minstreth                                                                          ? i_csr_wdata[31:0] :
                                     ((!csr_wr_minstret) && (!mcountinhibit_q[2]) && (i_commit_count != 2'd0) && inst_lo_carry) ? minstret_hi_inc  :
                                                                                                                                  minstret_q[63:32];
        end
    endgenerate

    // ========================================================================
    // CSR Read Mux (p_xlen_slices16 x 16-Bit Fanout-Balanced 2-Level Trees)
    // ========================================================================
    logic [P_XLEN-1:0] csr_mcause_val;
    logic [P_XLEN-1:0] csr_scause_val;
    logic [P_XLEN-1:0] csr_mie_val;
    logic [P_XLEN-1:0] csr_medeleg_val;
    logic [P_XLEN-1:0] csr_mideleg_val;
    logic [P_XLEN-1:0] csr_mip_val;
    logic [P_XLEN-1:0] csr_mcounteren_val;
    logic [P_XLEN-1:0] csr_mcountinhibit_val;
    logic [P_XLEN-1:0] csr_sie_val;
    logic [P_XLEN-1:0] csr_scounteren_val;
    logic [P_XLEN-1:0] csr_sip_val;
    logic [P_XLEN-1:0] csr_satp_val;
    logic [P_XLEN-1:0] csr_pmp0_val;
    logic [P_XLEN-1:0] csr_pmp1_val;
    logic [P_XLEN-1:0] csr_pmp2_val;
    logic [P_XLEN-1:0] csr_pmp3_val;

    assign csr_mcause_val        = {mcause_irq_q, {(P_XLEN - 5){1'b0}}, mcause_code_q};
    assign csr_scause_val        = P_ENABLE_SUPERVISOR ? {scause_irq_q, {(P_XLEN - 5){1'b0}}, scause_code_q} : {P_XLEN{1'b0}};
    assign csr_mie_val           = {{(P_XLEN - 12){1'b0}}, mie_q};
    assign csr_medeleg_val       = P_ENABLE_SUPERVISOR ? {{(P_XLEN - 16){1'b0}}, medeleg_q} : {P_XLEN{1'b0}};
    assign csr_mideleg_val       = P_ENABLE_SUPERVISOR ? {{(P_XLEN - 12){1'b0}}, mideleg_q} : {P_XLEN{1'b0}};
    assign csr_mip_val           = {{(P_XLEN - 12){1'b0}}, mip_eff};
    assign csr_mcounteren_val    = {{(P_XLEN - 3){1'b0}}, mcounteren_q};
    assign csr_mcountinhibit_val = {{(P_XLEN - 3){1'b0}}, mcountinhibit_q};
    assign csr_sie_val           = P_ENABLE_SUPERVISOR ? {{(P_XLEN - 12){1'b0}}, sie_eff} : {P_XLEN{1'b0}};
    assign csr_scounteren_val    = P_ENABLE_SUPERVISOR ? {{(P_XLEN - 3){1'b0}}, scounteren_q} : {P_XLEN{1'b0}};
    assign csr_sip_val           = P_ENABLE_SUPERVISOR ? {{(P_XLEN - 12){1'b0}}, sip_eff} : {P_XLEN{1'b0}};
    assign csr_satp_val          = (P_ENABLE_SUPERVISOR && p_enable_mmu) ? satp_q : {P_XLEN{1'b0}};

    generate
        if (P_XLEN == 64) begin : g_pmp_rd_rv64
            assign csr_pmp0_val = {10'd0, pmpaddr0_q};
            assign csr_pmp1_val = {10'd0, pmpaddr1_q};
            assign csr_pmp2_val = {10'd0, pmpaddr2_q};
            assign csr_pmp3_val = {10'd0, pmpaddr3_q};
        end
        else begin : g_pmp_rd_rv32
            assign csr_pmp0_val = pmpaddr0_q;
            assign csr_pmp1_val = pmpaddr1_q;
            assign csr_pmp2_val = pmpaddr2_q;
            assign csr_pmp3_val = pmpaddr3_q;
        end
    endgenerate

    genvar g_rs;
    generate
        for (g_rs = 0; g_rs < p_xlen_slices16; g_rs = g_rs + 1) begin : g_rdata_slice
            logic [5:0]  rsel_s;
            logic [15:0] grp0;
            logic [15:0] grp1;
            logic [15:0] grp2;
            logic [15:0] grp3;
            logic [15:0] grp4;
            logic [15:0] grp5;
            logic [15:0] rdata_s;

            assign rsel_s = i_csr_rsel & {6{priv_valid_rep_q[g_rs]}};

            if (P_XLEN == 64) begin : g_grp0_rv64
                always_comb begin
                    grp0 = 16'd0;
                    case (rsel_s[2:0])
                        3'd1: grp0 = mcycle_q[g_rs*16 +: 16];
                        3'd3: grp0 = mcycle_q[g_rs*16 +: 16];
                        3'd5: grp0 = minstret_q[g_rs*16 +: 16];
                        3'd7: grp0 = mtvec_q[g_rs*16 +: 16];
                        default: grp0 = 16'd0;
                    endcase
                end
            end
            else begin : g_grp0_rv32
                always_comb begin
                    grp0 = 16'd0;
                    case (rsel_s[2:0])
                        3'd1: grp0 = mcycle_q[g_rs*16 +: 16];
                        3'd2: grp0 = mcycle_q[32 + g_rs*16 +: 16];   // mcycleh
                        3'd3: grp0 = mcycle_q[g_rs*16 +: 16];        // cycle
                        3'd4: grp0 = mcycle_q[32 + g_rs*16 +: 16];   // cycleh
                        3'd5: grp0 = minstret_q[g_rs*16 +: 16];      // minstret
                        3'd6: grp0 = minstret_q[32 + g_rs*16 +: 16]; // minstreth
                        3'd7: grp0 = mtvec_q[g_rs*16 +: 16];
                        default: grp0 = 16'd0;
                    endcase
                end
            end

            always_comb begin
                grp1 = 16'd0;
                case (rsel_s[2:0])
                    3'd0: grp1 = csr_mcause_val[g_rs*16 +: 16];
                    3'd1: grp1 = mepc_q[g_rs*16 +: 16];
                    3'd2: grp1 = csr_mie_val[g_rs*16 +: 16];
                    3'd3: grp1 = mstatus_val[g_rs*16 +: 16];
                    3'd4: grp1 = mscratch_q[g_rs*16 +: 16];
                    3'd5: grp1 = P_VENDOR_ID[g_rs*16 +: 16];
                    3'd6: grp1 = P_ARCH_ID[g_rs*16 +: 16];
                    3'd7: grp1 = P_IMP_ID[g_rs*16 +: 16];
                endcase
            end

            always_comb begin
                grp2 = 16'd0;
                case (rsel_s[2:0])
                    3'd0: grp2 = P_HART_ID[g_rs*16 +: 16];
                    3'd1: grp2 = p_misa_val[g_rs*16 +: 16];
                    3'd2: grp2 = csr_medeleg_val[g_rs*16 +: 16];
                    3'd3: grp2 = csr_mideleg_val[g_rs*16 +: 16];
                    3'd4: grp2 = csr_mip_val[g_rs*16 +: 16];
                    3'd5: grp2 = mtval_q[g_rs*16 +: 16];
                    3'd6: grp2 = csr_mcounteren_val[g_rs*16 +: 16];
                    3'd7: grp2 = csr_mcountinhibit_val[g_rs*16 +: 16];
                endcase
            end

            if (P_XLEN == 64) begin : g_grp3_rv64
                always_comb begin
                    grp3 = 16'd0;
                    case (rsel_s[2:0])
                        3'd0: grp3 = i_mtime[g_rs*16 +: 16];
                        3'd2: grp3 = minstret_q[g_rs*16 +: 16];
                        3'd4: grp3 = P_ENABLE_SUPERVISOR ? sstatus_val[g_rs*16 +: 16] : 16'd0;
                        3'd5: grp3 = csr_sie_val[g_rs*16 +: 16];
                        3'd6: grp3 = P_ENABLE_SUPERVISOR ? stvec_q[g_rs*16 +: 16] : 16'd0;
                        3'd7: grp3 = csr_scounteren_val[g_rs*16 +: 16];
                        default: grp3 = 16'd0;
                    endcase
                end
            end
            else begin : g_grp3_rv32
                always_comb begin
                    grp3 = 16'd0;
                    case (rsel_s[2:0])
                        3'd0: grp3 = i_mtime[g_rs*16 +: 16];          // time
                        3'd1: grp3 = i_mtime[32 + g_rs*16 +: 16];     // timeh
                        3'd2: grp3 = minstret_q[g_rs*16 +: 16];       // instret
                        3'd3: grp3 = minstret_q[32 + g_rs*16 +: 16];  // instreth
                        3'd4: grp3 = P_ENABLE_SUPERVISOR ? sstatus_val[g_rs*16 +: 16] : 16'd0;
                        3'd5: grp3 = csr_sie_val[g_rs*16 +: 16];
                        3'd6: grp3 = P_ENABLE_SUPERVISOR ? stvec_q[g_rs*16 +: 16] : 16'd0;
                        3'd7: grp3 = csr_scounteren_val[g_rs*16 +: 16];
                    endcase
                end
            end

            always_comb begin
                grp4 = 16'd0;
                case (rsel_s[2:0])
                    3'd1: grp4 = P_ENABLE_SUPERVISOR ? sscratch_q[g_rs*16 +: 16] : 16'd0;
                    3'd2: grp4 = P_ENABLE_SUPERVISOR ? sepc_q[g_rs*16 +: 16] : 16'd0;
                    3'd3: grp4 = csr_scause_val[g_rs*16 +: 16];
                    3'd4: grp4 = P_ENABLE_SUPERVISOR ? stval_q[g_rs*16 +: 16] : 16'd0;
                    3'd5: grp4 = csr_sip_val[g_rs*16 +: 16];
                    3'd6: grp4 = csr_satp_val[g_rs*16 +: 16];
                    default: grp4 = 16'd0;
                endcase
            end

            always_comb begin
                grp5 = 16'd0;
                case (rsel_s[2:0])
                    3'd0: grp5 = pmpcfg0_q[g_rs*16 +: 16];
                    3'd1: grp5 = csr_pmp0_val[g_rs*16 +: 16];
                    3'd2: grp5 = csr_pmp1_val[g_rs*16 +: 16];
                    3'd3: grp5 = csr_pmp2_val[g_rs*16 +: 16];
                    3'd4: grp5 = csr_pmp3_val[g_rs*16 +: 16];
                    default: grp5 = 16'd0;
                endcase
            end

            always_comb begin
                rdata_s = 16'd0;
                case (rsel_s[5:3])
                    3'd0: rdata_s = grp0;
                    3'd1: rdata_s = grp1;
                    3'd2: rdata_s = grp2;
                    3'd3: rdata_s = grp3;
                    3'd4: rdata_s = grp4;
                    3'd5: rdata_s = grp5;
                    default: rdata_s = 16'd0;
                endcase
            end

            assign o_csr_rdata[g_rs*16 +: 16] = rdata_s;
        end
    endgenerate

    // ========================================================================
    // SATP Mode Legality Check (Sv39 for RV64, Sv32 for RV32)
    // ========================================================================
    logic satp_mode_legal;
    generate
        if (P_XLEN == 64) begin : g_satp_mode_rv64
            // Sv39: MODE[63:60] = 0 (Bare) or 8 (Sv39)
            assign satp_mode_legal = (i_csr_wdata[63:60] == 4'd0) || (i_csr_wdata[63:60] == 4'd8);
        end
        else begin : g_satp_mode_rv32
            // Sv32: MODE[31] = 0 (Bare) or 1 (Sv32), ASID[30:22] (9b), PPN[21:0] (22b)
            assign satp_mode_legal = 1'b1;
        end
    endgenerate

    // ========================================================================
    // Sequential State Updates: Control, Status, Interrupt & Counter State
    // ========================================================================
    logic [1:0] wdata_mpp_legal;
    assign wdata_mpp_legal =
        (i_csr_wdata[12:11] == p_priv_m) ? p_priv_m :
        (P_ENABLE_SUPERVISOR && (i_csr_wdata[12:11] == p_priv_s)) ? p_priv_s :
        (P_ENABLE_SUPERVISOR && (i_csr_wdata[12:11] == p_priv_u)) ? p_priv_u :
                                                                    p_priv_m;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cur_priv_q       <= p_priv_m;
            priv_not_m_rep_q <= {p_trap_banks{1'b0}};
            priv_valid_rep_q <= {p_csr_wr_banks{1'b1}};

            mstatus_sie_q   <= 1'b0;
            mstatus_mie_q   <= 1'b0;
            mstatus_spie_q  <= 1'b0;
            mstatus_mpie_q  <= 1'b0;
            mstatus_spp_q   <= 1'b0;
            mstatus_mpp_q   <= p_priv_m;
            mstatus_mprv_q  <= 1'b0;
            mstatus_sum_q   <= 1'b0;
            mstatus_mxr_q   <= 1'b0;
            mstatus_tvm_q   <= 1'b0;
            mstatus_tw_q    <= 1'b0;
            mstatus_tsr_q   <= 1'b0;

            medeleg_q       <= 16'd0;
            mideleg_q       <= 12'd0;
            mie_q           <= 12'd0;
            mcounteren_q    <= 3'd0;
            mcountinhibit_q <= 3'd0;
            mcause_irq_q    <= 1'b0;
            mcause_code_q   <= 4'd0;

            scounteren_q    <= 3'd0;
            scause_irq_q    <= 1'b0;
            scause_code_q   <= 4'd0;

            mip_ssip_q      <= 1'b0;
            mip_stip_q      <= 1'b0;
            mip_seip_sw_q   <= 1'b0;

            irq_valid_q     <= 1'b0;
            irq_cause_q     <= 4'd0;

            mcycle_q            <= 64'd0;
            mcycle_lo_max_q     <= 1'b0;
            minstret_q          <= 64'd0;
            minstret_lo_top30_q <= 1'b0;
        end
        else begin
            // Hardware performance counters (split 32b/32b with exact wrap flags)
            mcycle_q            <= {mcycle_hi_nxt, mcycle_lo_nxt};
            mcycle_lo_max_q     <= (&mcycle_lo_nxt);
            minstret_q          <= {minstret_hi_nxt, minstret_lo_nxt};
            minstret_lo_top30_q <= (&minstret_lo_nxt[31:2]);

            priv_valid_rep_q <= {p_csr_wr_banks{(cur_priv_q != 2'b10)}};

            // Suppress irq_valid_q for 1 cycle on trap/ret/CSR-write to avoid stale requests
            if (i_trap_valid || i_sys_mret || i_sys_sret || i_csr_we) begin
                irq_valid_q <= 1'b0;
                irq_cause_q <= 4'd0;
            end
            else begin
                irq_valid_q <= irq_valid_c;
                irq_cause_q <= irq_cause_c;
            end

            // Update replicated priv_not_m_rep_q in parallel with cur_priv_q
            if (i_trap_valid) begin
                priv_not_m_rep_q <= {p_trap_banks{trap_deleg_s_b[0]}};
            end
            else if (i_sys_mret) begin
                priv_not_m_rep_q <= {p_trap_banks{(mstatus_mpp_q != p_priv_m)}};
            end
            else if (P_ENABLE_SUPERVISOR && i_sys_sret) begin
                priv_not_m_rep_q <= {p_trap_banks{1'b1}};
            end

            // Control-bank trap/ret/CSR-write updates
            if (i_trap_valid) begin
                if (trap_deleg_s_b[0]) begin
                    cur_priv_q     <= p_priv_s;
                    scause_irq_q   <= trap_is_irq;
                    scause_code_q  <= trap_code;
                    mstatus_spie_q <= mstatus_sie_q;
                    mstatus_sie_q  <= 1'b0;
                    mstatus_spp_q  <= cur_priv_q[0];
                end
                else begin
                    cur_priv_q     <= p_priv_m;
                    mcause_irq_q   <= trap_is_irq;
                    mcause_code_q  <= trap_code;
                    mstatus_mpie_q <= mstatus_mie_q;
                    mstatus_mie_q  <= 1'b0;
                    mstatus_mpp_q  <= cur_priv_q;
                end
            end
            else if (i_sys_mret) begin
                cur_priv_q     <= mstatus_mpp_q;
                mstatus_mie_q  <= mstatus_mpie_q;
                mstatus_mpie_q <= 1'b1;
                mstatus_mpp_q  <= P_ENABLE_SUPERVISOR ? p_priv_u : p_priv_m;
                if (mstatus_mpp_q != p_priv_m) begin
                    mstatus_mprv_q <= 1'b0;
                end
            end
            else if (P_ENABLE_SUPERVISOR && i_sys_sret) begin
                cur_priv_q     <= {1'b0, mstatus_spp_q};
                mstatus_sie_q  <= mstatus_spie_q;
                mstatus_spie_q <= 1'b1;
                mstatus_spp_q  <= 1'b0;
                mstatus_mprv_q <= 1'b0;
            end
            else if (csr_wr_en_b[0]) begin
                case (i_csr_waddr)
                    p_csr_mstatus: begin
                        mstatus_sie_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[1] : 1'b0;
                        mstatus_mie_q  <= i_csr_wdata[3];
                        mstatus_spie_q <= P_ENABLE_SUPERVISOR ? i_csr_wdata[5] : 1'b0;
                        mstatus_mpie_q <= i_csr_wdata[7];
                        mstatus_spp_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[8] : 1'b0;
                        mstatus_mpp_q  <= wdata_mpp_legal;
                        mstatus_mprv_q <= P_ENABLE_SUPERVISOR ? i_csr_wdata[17] : 1'b0;
                        mstatus_sum_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[18] : 1'b0;
                        mstatus_mxr_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[19] : 1'b0;
                        mstatus_tvm_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[20] : 1'b0;
                        mstatus_tw_q   <= P_ENABLE_SUPERVISOR ? i_csr_wdata[21] : 1'b0;
                        mstatus_tsr_q  <= P_ENABLE_SUPERVISOR ? i_csr_wdata[22] : 1'b0;
                    end

                    p_csr_mstatush: begin
                        // RV32 little-endian: SBE=0, MBE=0 (WARL read/write 0)
                    end

                    p_csr_sstatus: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            mstatus_sie_q  <= i_csr_wdata[1];
                            mstatus_spie_q <= i_csr_wdata[5];
                            mstatus_spp_q  <= i_csr_wdata[8];
                            mstatus_sum_q  <= i_csr_wdata[18];
                            mstatus_mxr_q  <= i_csr_wdata[19];
                        end
                    end

                    p_csr_medeleg: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            medeleg_q <= i_csr_wdata[15:0] & p_medeleg_mask;
                        end
                    end

                    p_csr_mideleg: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            mideleg_q <= i_csr_wdata[11:0] & p_mideleg_mask;
                        end
                    end

                    p_csr_mie: begin
                        mie_q <= i_csr_wdata[11:0] & p_mie_mask;
                    end

                    p_csr_sie: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            mie_q <= (mie_q & (~mideleg_q)) | (i_csr_wdata[11:0] & mideleg_q);
                        end
                    end

                    p_csr_mcounteren: begin
                        mcounteren_q <= i_csr_wdata[2:0];
                    end

                    p_csr_scounteren: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            scounteren_q <= i_csr_wdata[2:0];
                        end
                    end

                    p_csr_mcountinhibit: begin
                        mcountinhibit_q <= {i_csr_wdata[2], 1'b0, i_csr_wdata[0]};
                    end

                    p_csr_mcause: begin
                        mcause_irq_q  <= i_csr_wdata[P_XLEN-1];
                        mcause_code_q <= i_csr_wdata[3:0];
                    end

                    p_csr_scause: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            scause_irq_q  <= i_csr_wdata[P_XLEN-1];
                            scause_code_q <= i_csr_wdata[3:0];
                        end
                    end

                    p_csr_mip: begin
                        if (P_ENABLE_SUPERVISOR) begin
                            mip_ssip_q    <= i_csr_wdata[1];
                            mip_stip_q    <= i_csr_wdata[5];
                            mip_seip_sw_q <= i_csr_wdata[9];
                        end
                    end

                    p_csr_sip: begin
                        if (P_ENABLE_SUPERVISOR && mideleg_q[1]) begin
                            mip_ssip_q <= i_csr_wdata[1];
                        end
                    end

                    default: begin
                        // Unimplemented/read-only CSR write ignored
                    end
                endcase
            end
        end
    end

    // ========================================================================
    // Sequential State Updates: 16-Bit Sliced Wide CSRs & Trap PC/TVAL Banks
    // ========================================================================
    genvar g_ws;
    generate
        for (g_ws = 0; g_ws < p_xlen_slices16; g_ws = g_ws + 1) begin : g_wide_csr_wr
            localparam int p_epc_bank  = (g_ws < 2) ? 1 : 2;
            localparam int p_tval_bank = (P_XLEN == 64) ? ((g_ws < 2) ? 3 : 4) : 2;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    mtvec_q[g_ws*16 +: 16]    <= 16'd0;
                    stvec_q[g_ws*16 +: 16]    <= 16'd0;
                    mscratch_q[g_ws*16 +: 16] <= 16'd0;
                    sscratch_q[g_ws*16 +: 16] <= 16'd0;
                    satp_q[g_ws*16 +: 16]     <= 16'd0;
                    pmpcfg0_q[g_ws*16 +: 16]  <= 16'd0;
                    mepc_q[g_ws*16 +: 16]     <= 16'd0;
                    sepc_q[g_ws*16 +: 16]     <= 16'd0;
                    mtval_q[g_ws*16 +: 16]    <= 16'd0;
                    stval_q[g_ws*16 +: 16]    <= 16'd0;
                end
                else if (i_trap_valid) begin
                    if (g_ws == 0) begin
                        if (trap_deleg_s_b[p_epc_bank]) sepc_q[15:0] <= {i_trap_pc[15:1], 1'b0};
                        else                            mepc_q[15:0] <= {i_trap_pc[15:1], 1'b0};
                    end
                    else begin
                        if (trap_deleg_s_b[p_epc_bank]) sepc_q[g_ws*16 +: 16] <= i_trap_pc[g_ws*16 +: 16];
                        else                            mepc_q[g_ws*16 +: 16] <= i_trap_pc[g_ws*16 +: 16];
                    end

                    if (trap_deleg_s_b[p_tval_bank]) stval_q[g_ws*16 +: 16] <= i_trap_tval[g_ws*16 +: 16];
                    else                             mtval_q[g_ws*16 +: 16] <= i_trap_tval[g_ws*16 +: 16];
                end
                else if (csr_wr_en_b[1 + g_ws]) begin
                    if (i_csr_waddr == p_csr_mtvec) begin
                        if (g_ws == 0) mtvec_q[15:0]          <= {i_csr_wdata[15:2], 1'b0, i_csr_wdata[0]};
                        else           mtvec_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_stvec)) begin
                        if (g_ws == 0) stvec_q[15:0]          <= {i_csr_wdata[15:2], 1'b0, i_csr_wdata[0]};
                        else           stvec_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (i_csr_waddr == p_csr_mscratch) begin
                        mscratch_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_sscratch)) begin
                        sscratch_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (P_ENABLE_SUPERVISOR && p_enable_mmu && (i_csr_waddr == p_csr_satp)) begin
                        if (satp_mode_legal) begin
                            satp_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                        end
                    end
                    if (i_csr_waddr == p_csr_pmpcfg0) begin
                        pmpcfg0_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16] & 16'h9F9F;
                    end
                    if (i_csr_waddr == p_csr_mepc) begin
                        if (g_ws == 0) mepc_q[15:0]          <= {i_csr_wdata[15:1], 1'b0};
                        else           mepc_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_sepc)) begin
                        if (g_ws == 0) sepc_q[15:0]          <= {i_csr_wdata[15:1], 1'b0};
                        else           sepc_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (i_csr_waddr == p_csr_mtval) begin
                        mtval_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                    if (P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_stval)) begin
                        stval_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                end
            end

            if (g_ws < 3) begin : g_pmp_lo
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        pmpaddr0_q[g_ws*16 +: 16] <= 16'd0;
                        pmpaddr1_q[g_ws*16 +: 16] <= 16'd0;
                        pmpaddr2_q[g_ws*16 +: 16] <= 16'd0;
                        pmpaddr3_q[g_ws*16 +: 16] <= 16'd0;
                    end
                    else if (csr_wr_en_b[1 + g_ws]) begin
                        if (i_csr_waddr == p_csr_pmpaddr0) pmpaddr0_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                        if (i_csr_waddr == p_csr_pmpaddr1) pmpaddr1_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                        if (i_csr_waddr == p_csr_pmpaddr2) pmpaddr2_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                        if (i_csr_waddr == p_csr_pmpaddr3) pmpaddr3_q[g_ws*16 +: 16] <= i_csr_wdata[g_ws*16 +: 16];
                    end
                end
            end
            else begin : g_pmp_hi
                // Only elaborated when P_XLEN == 64 (g_ws == 3): upper 6 bits [53:48]
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        pmpaddr0_q[53:48] <= 6'd0;
                        pmpaddr1_q[53:48] <= 6'd0;
                        pmpaddr2_q[53:48] <= 6'd0;
                        pmpaddr3_q[53:48] <= 6'd0;
                    end
                    else if (csr_wr_en_b[1 + g_ws]) begin
                        if (i_csr_waddr == p_csr_pmpaddr0) pmpaddr0_q[53:48] <= i_csr_wdata[53:48];
                        if (i_csr_waddr == p_csr_pmpaddr1) pmpaddr1_q[53:48] <= i_csr_wdata[53:48];
                        if (i_csr_waddr == p_csr_pmpaddr2) pmpaddr2_q[53:48] <= i_csr_wdata[53:48];
                        if (i_csr_waddr == p_csr_pmpaddr3) pmpaddr3_q[53:48] <= i_csr_wdata[53:48];
                    end
                end
            end
        end
    endgenerate

    // ========================================================================
    // Output Assignments
    // ========================================================================
    assign o_cur_priv      = cur_priv_q;
    assign o_mstatus_tvm   = mstatus_tvm_q;
    assign o_mstatus_tw    = mstatus_tw_q;
    assign o_mstatus_tsr   = mstatus_tsr_q;
    assign o_mstatus_mprv  = mstatus_mprv_q;
    assign o_mstatus_mpp   = mstatus_mpp_q;
    assign o_mstatus_sum   = mstatus_sum_q;
    assign o_mstatus_mxr   = mstatus_mxr_q;
    assign o_mcounteren    = mcounteren_q;
    assign o_scounteren    = scounteren_q;
    assign o_csr_seip_sw   = mip_seip_sw_q;
    assign o_satp          = (P_ENABLE_SUPERVISOR && p_enable_mmu) ? satp_q : {P_XLEN{1'b0}};

    assign o_irq_valid     = irq_valid_q;
    assign o_irq_cause     = irq_cause_q;

    assign o_mret_pc       = mepc_q;
    assign o_sret_pc       = sepc_q;

    assign o_cycle_count   = mcycle_q;
    assign o_instret_count = minstret_q;

    assign o_dbg_mcause    = {mcause_irq_q, {(P_XLEN - 5){1'b0}}, mcause_code_q};
    assign o_dbg_mepc      = mepc_q;
    assign o_dbg_mtval     = mtval_q;
    assign o_dbg_scause    = {scause_irq_q, {(P_XLEN - 5){1'b0}}, scause_code_q};
    assign o_dbg_sepc      = sepc_q;
    assign o_dbg_stval     = stval_q;

endmodule

`default_nettype wire
