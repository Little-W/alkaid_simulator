`default_nettype none

// ============================================================================
// Module: p8_csr_file
// Description: Standalone RISC-V RV64IMAC (Sv39) / RV32IMAC (Sv32) M/S-mode
//              CSR register file for the Alkaid P8 (8-stage, 3-wide
//              superscalar) core (pure RTL, 0 pragmas).
//              - Zero dependency on P5-and-below core RTL files.
//              - Parameterizable on P_XLEN (64 default, 32 supported).
//              - Optional PMP CSRs via P_ENABLE_PMP (default 0).
//              - Matches p8_csr_sys_unit CSR read/write/gating ports and
//                p8_commit_wb trap/retire/interrupt ports.
//              - Uses 8-bit carry-skip segmented trap vector adder and split
//                32b/32b 64-bit counters.
// ============================================================================
module p8_csr_file #(
    parameter int                  P_XLEN              = p8_pkg::p_xlen,
    parameter bit                  P_ENABLE_SUPERVISOR = 1'b1,
    parameter bit                  P_ENABLE_MMU_SV39   = 1'b0,
    parameter logic [P_XLEN-1:0]   P_HART_ID           = '0,
    parameter logic [P_XLEN-1:0]   P_VENDOR_ID         = '0,
    parameter logic [P_XLEN-1:0]   P_ARCH_ID           = '0,
    parameter logic [P_XLEN-1:0]   P_IMP_ID            = '0,
    parameter bit                  P_ENABLE_MMU_SV32   = 1'b0,
    parameter bit                  P_ENABLE_PMP        = 1'b0
) (
    input  wire logic              clk,
    input  wire logic              rst_n,

    // ------------------------------------------------------------------------
    // CSR Read / Write Interface (from p8_csr_sys_unit)
    // ------------------------------------------------------------------------
    input  wire logic [11:0]       i_csr_raddr,
    input  wire logic [5:0]        i_csr_rsel,
    output logic [P_XLEN-1:0]      o_csr_rdata,

    input  wire logic              i_csr_we,
    input  wire logic [11:0]       i_csr_waddr,
    input  wire logic [P_XLEN-1:0] i_csr_wdata,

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
    input  wire logic              i_irq_mtip,
    input  wire logic              i_irq_msip,
    input  wire logic              i_irq_meip,
    input  wire logic              i_irq_seip,

    output logic                   o_irq_valid,
    output logic [3:0]             o_irq_cause,

    // ------------------------------------------------------------------------
    // Trap Entry & MRET/SRET Return Interface (p8_commit_wb & p8_csr_sys_unit)
    // ------------------------------------------------------------------------
    input  wire logic              i_trap_valid,
    input  wire logic [P_XLEN-1:0] i_trap_pc,
    input  wire logic [P_XLEN-1:0] i_trap_cause,
    input  wire logic [P_XLEN-1:0] i_trap_tval,
    output logic [P_XLEN-1:0]      o_trap_pc,

    input  wire logic              i_sys_mret,
    input  wire logic              i_sys_sret,
    output logic [P_XLEN-1:0]      o_mret_pc,
    output logic [P_XLEN-1:0]      o_sret_pc,

    // ------------------------------------------------------------------------
    // Retirement & Performance Counter Interface
    // ------------------------------------------------------------------------
    input  wire logic [1:0]        i_commit_count,
    output logic [63:0]            o_cycle_count,
    output logic [63:0]            o_instret_count,

    // ------------------------------------------------------------------------
    // Optional External mtime Input & Debug Observability Outputs
    // ------------------------------------------------------------------------
    input  wire logic [63:0]       i_mtime,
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
    // Architectural CSR State Registers (_q)
    // ========================================================================
    logic [1:0]         cur_priv_q;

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
    logic [2:0]         mcounteren_q;
    logic [2:0]         mcountinhibit_q;
    logic [P_XLEN-1:0]  mepc_q;
    logic               mcause_irq_q;
    logic [3:0]         mcause_code_q;
    logic [P_XLEN-1:0]  mtval_q;

    // S-mode CSRs
    logic [2:0]         scounteren_q;
    logic [P_XLEN-1:0]  sepc_q;
    logic               scause_irq_q;
    logic [3:0]         scause_code_q;
    logic [P_XLEN-1:0]  stval_q;
    logic [P_XLEN-1:0]  satp_q;

    // 8xXLEN 1W+2R distributed RAM bank (RAM32M): 0=mtvec,1=stvec,2=mscratch,3=sscratch,4=mepc,5=sepc
    logic [P_XLEN-1:0]  tvec_scr_ram [0:7];
    logic [P_XLEN-1:0]  tval_ram     [0:1];
`ifndef SYNTHESIS
    initial begin
        for (int i = 0; i < 8; i = i + 1) tvec_scr_ram[i] = '0;
        for (int i = 0; i < 2; i = i + 1) tval_ram[i]     = '0;
    end
`endif
    logic [P_XLEN-1:0]  tvec_scr_rdata;
    logic [P_XLEN-1:0]  epc_csr_rdata;
    logic [P_XLEN-1:0]  tval_csr_rdata;

    // Software-writable interrupt pending bits in mip/sip
    logic               mip_ssip_q;
    logic               mip_stip_q;
    logic               mip_seip_sw_q;

    // Registered interrupt outputs (1-cycle pipeline cut from cur_priv_q / mstatus)
    logic               irq_valid_q;
    logic [3:0]         irq_cause_q;

    // 64-bit hardware performance counters
    logic [63:0]        mcycle_q;
    logic [63:0]        minstret_q;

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

    // Trap delegation, write enable & target calculation
    logic               trap_is_irq;
    logic [3:0]         trap_code;
    logic               trap_deleg_s;
    logic               csr_wr_en;

    // 64-bit counter write strobes
    logic               csr_wr_mcycle;
    logic               csr_wr_minstret;
    logic               csr_wr_mcycleh;
    logic               csr_wr_minstreth;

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
    // Trap Delegation & Parallel 8-Bit Carry-Skip Target PC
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

    assign trap_deleg_s = P_ENABLE_SUPERVISOR && (cur_priv_q != p_priv_m) && trap_deleg_mask_hit;
    assign csr_wr_en    = (!i_trap_valid) && (!i_sys_mret)
                       && (!(P_ENABLE_SUPERVISOR && i_sys_sret)) && i_csr_we;

    // Single shared native CARRY4 trap target adder reading tvec_scr_ram
    logic [P_XLEN-1:0] tvec_sel;
    logic [3:0]        tvec_off;

    assign tvec_sel  = tvec_scr_ram[{2'b00, trap_deleg_s}];
    assign tvec_off  = (trap_is_irq && (tvec_sel[1:0] == 2'b01)) ? trap_code : 4'd0;
    assign o_trap_pc = {tvec_sel[P_XLEN-1:2], 2'b00} + {{(P_XLEN - 6){1'b0}}, tvec_off, 2'b00};

    // ========================================================================
    // Native 64-Bit Counters (CARRY4 incrementer + FDRE clock-enable)
    // ========================================================================
    assign csr_wr_mcycle    = csr_wr_en && (i_csr_waddr == p_csr_mcycle);
    assign csr_wr_minstret  = csr_wr_en && (i_csr_waddr == p_csr_minstret);
    assign csr_wr_mcycleh   = (P_XLEN == 32) && csr_wr_en && (i_csr_waddr == p_csr_mcycleh);
    assign csr_wr_minstreth = (P_XLEN == 32) && csr_wr_en && (i_csr_waddr == p_csr_minstreth);

    // ========================================================================
    // Optional WARL PMP CSRs (pmpcfg0 + pmpaddr0..3), gated by P_ENABLE_PMP
    // ========================================================================
    logic [P_XLEN-1:0] csr_pmpcfg0_val;
    logic [P_XLEN-1:0] csr_pmp0_val;
    logic [P_XLEN-1:0] csr_pmp1_val;
    logic [P_XLEN-1:0] csr_pmp2_val;
    logic [P_XLEN-1:0] csr_pmp3_val;

    generate
        if (P_ENABLE_PMP) begin : g_pmp_on
            logic [P_XLEN-1:0]      pmpcfg0_q;
            logic [p_pmpaddr_w-1:0] pmpaddr0_q;
            logic [p_pmpaddr_w-1:0] pmpaddr1_q;
            logic [p_pmpaddr_w-1:0] pmpaddr2_q;
            logic [p_pmpaddr_w-1:0] pmpaddr3_q;

            for (genvar g_ps = 0; g_ps < p_xlen_slices16; g_ps = g_ps + 1) begin : g_pmp_wr
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        pmpcfg0_q[g_ps*16 +: 16] <= 16'd0;
                    end
                    else if (csr_wr_en && (i_csr_waddr == p_csr_pmpcfg0)) begin
                        pmpcfg0_q[g_ps*16 +: 16] <= i_csr_wdata[g_ps*16 +: 16] & 16'h9F9F;
                    end
                end

                if (g_ps < 3) begin : g_pmp_lo
                    always_ff @(posedge clk or negedge rst_n) begin
                        if (!rst_n) begin
                            pmpaddr0_q[g_ps*16 +: 16] <= 16'd0;
                            pmpaddr1_q[g_ps*16 +: 16] <= 16'd0;
                            pmpaddr2_q[g_ps*16 +: 16] <= 16'd0;
                            pmpaddr3_q[g_ps*16 +: 16] <= 16'd0;
                        end
                        else if (csr_wr_en) begin
                            if (i_csr_waddr == p_csr_pmpaddr0) pmpaddr0_q[g_ps*16 +: 16] <= i_csr_wdata[g_ps*16 +: 16];
                            if (i_csr_waddr == p_csr_pmpaddr1) pmpaddr1_q[g_ps*16 +: 16] <= i_csr_wdata[g_ps*16 +: 16];
                            if (i_csr_waddr == p_csr_pmpaddr2) pmpaddr2_q[g_ps*16 +: 16] <= i_csr_wdata[g_ps*16 +: 16];
                            if (i_csr_waddr == p_csr_pmpaddr3) pmpaddr3_q[g_ps*16 +: 16] <= i_csr_wdata[g_ps*16 +: 16];
                        end
                    end
                end
                else begin : g_pmp_hi
                    // Only elaborated when P_XLEN == 64 (g_ps == 3): upper 6 bits [53:48]
                    always_ff @(posedge clk or negedge rst_n) begin
                        if (!rst_n) begin
                            pmpaddr0_q[53:48] <= 6'd0;
                            pmpaddr1_q[53:48] <= 6'd0;
                            pmpaddr2_q[53:48] <= 6'd0;
                            pmpaddr3_q[53:48] <= 6'd0;
                        end
                        else if (csr_wr_en) begin
                            if (i_csr_waddr == p_csr_pmpaddr0) pmpaddr0_q[53:48] <= i_csr_wdata[53:48];
                            if (i_csr_waddr == p_csr_pmpaddr1) pmpaddr1_q[53:48] <= i_csr_wdata[53:48];
                            if (i_csr_waddr == p_csr_pmpaddr2) pmpaddr2_q[53:48] <= i_csr_wdata[53:48];
                            if (i_csr_waddr == p_csr_pmpaddr3) pmpaddr3_q[53:48] <= i_csr_wdata[53:48];
                        end
                    end
                end
            end

            assign csr_pmpcfg0_val = pmpcfg0_q;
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
        end
        else begin : g_pmp_off
            assign csr_pmpcfg0_val = {P_XLEN{1'b0}};
            assign csr_pmp0_val    = {P_XLEN{1'b0}};
            assign csr_pmp1_val    = {P_XLEN{1'b0}};
            assign csr_pmp2_val    = {P_XLEN{1'b0}};
            assign csr_pmp3_val    = {P_XLEN{1'b0}};
        end
    endgenerate

    // ========================================================================
    // CSR Read Mux (p_xlen_slices16 x 16-Bit 2-Level Trees)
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
        if (P_XLEN == 64) begin : g_rdata_rv64
            logic [P_XLEN-1:0] narrow_val;
            logic [P_XLEN-1:0] pmp_val;
            logic [3:0]        wide_sel;
            logic [P_XLEN-1:0] wide_tbl [0:7];

            always_comb begin
                narrow_val = {P_XLEN{1'b0}};
                case (i_csr_rsel)
                    6'd8:    narrow_val = csr_mcause_val;
                    6'd10:   narrow_val = csr_mie_val;
                    6'd11:   narrow_val = mstatus_val;
                    6'd13:   narrow_val = P_VENDOR_ID;
                    6'd14:   narrow_val = P_ARCH_ID;
                    6'd15:   narrow_val = P_IMP_ID;
                    6'd16:   narrow_val = P_HART_ID;
                    6'd17:   narrow_val = p_misa_val;
                    6'd18:   narrow_val = csr_medeleg_val;
                    6'd19:   narrow_val = csr_mideleg_val;
                    6'd20:   narrow_val = csr_mip_val;
                    6'd22:   narrow_val = csr_mcounteren_val;
                    6'd23:   narrow_val = csr_mcountinhibit_val;
                    6'd28:   narrow_val = P_ENABLE_SUPERVISOR ? sstatus_val : {P_XLEN{1'b0}};
                    6'd29:   narrow_val = csr_sie_val;
                    6'd31:   narrow_val = csr_scounteren_val;
                    6'd35:   narrow_val = csr_scause_val;
                    6'd37:   narrow_val = csr_sip_val;
                    default: narrow_val = {P_XLEN{1'b0}};
                endcase
            end

            always_comb begin
                pmp_val = {P_XLEN{1'b0}};
                case (i_csr_rsel)
                    6'd40:   pmp_val = csr_pmpcfg0_val;
                    6'd41:   pmp_val = csr_pmp0_val;
                    6'd42:   pmp_val = csr_pmp1_val;
                    6'd43:   pmp_val = csr_pmp2_val;
                    6'd44:   pmp_val = csr_pmp3_val;
                    default: pmp_val = {P_XLEN{1'b0}};
                endcase
            end

            if (!p_enable_mmu && !P_ENABLE_PMP) begin : g_wide_compact
                // 4-way RAM32M-backed wide mux + mtime/narrow (cuts 64b 8:1 mux in half)
                logic [P_XLEN-1:0] wide_g0;
                logic [P_XLEN-1:0] wide_g1;
                logic              unused_wide_misc;

                assign unused_wide_misc = wide_sel[3] ^ (^pmp_val) ^ (^epc_csr_rdata) ^ (^csr_satp_val);

                always_comb begin
                    case (i_csr_rsel)
                        6'd1, 6'd3:                            wide_sel = 4'd0;
                        6'd5, 6'd26:                           wide_sel = 4'd1;
                        6'd7, 6'd12, 6'd30, 6'd33, 6'd9, 6'd34: wide_sel = 4'd2;
                        6'd21, 6'd36:                          wide_sel = 4'd3;
                        6'd24:                                 wide_sel = 4'd4;
                        default:                               wide_sel = 4'd5;
                    endcase
                end

                assign wide_tbl[0] = mcycle_q;
                assign wide_tbl[1] = minstret_q;
                assign wide_tbl[2] = tvec_scr_rdata;
                assign wide_tbl[3] = tval_csr_rdata;
                assign wide_tbl[4] = i_mtime;
                assign wide_tbl[5] = narrow_val;
                assign wide_tbl[6] = {P_XLEN{1'b0}};
                assign wide_tbl[7] = {P_XLEN{1'b0}};

                always_comb begin
                    case (wide_sel[1:0])
                        2'd0:    wide_g0 = wide_tbl[0];
                        2'd1:    wide_g0 = wide_tbl[1];
                        2'd2:    wide_g0 = wide_tbl[2];
                        default: wide_g0 = wide_tbl[3];
                    endcase
                    wide_g1     = wide_sel[0] ? wide_tbl[5] : wide_tbl[4];
                    o_csr_rdata = wide_sel[2] ? wide_g1 : wide_g0;
                end
            end
            else begin : g_wide_full
                always_comb begin
                    case (i_csr_rsel)
                        6'd1, 6'd3:                        wide_sel = 4'd0;
                        6'd5, 6'd26:                       wide_sel = 4'd1;
                        6'd7, 6'd12, 6'd30, 6'd33:         wide_sel = 4'd2;
                        6'd9, 6'd34:                       wide_sel = 4'd3;
                        6'd21, 6'd36:                      wide_sel = 4'd4;
                        6'd24:                             wide_sel = 4'd5;
                        6'd38:                             wide_sel = (P_ENABLE_SUPERVISOR && p_enable_mmu) ? 4'd6 : 4'd7;
                        6'd40, 6'd41, 6'd42, 6'd43, 6'd44: wide_sel = P_ENABLE_PMP ? 4'd6 : 4'd7;
                        default:                           wide_sel = 4'd7;
                    endcase
                end

                assign wide_tbl[0]  = mcycle_q;
                assign wide_tbl[1]  = minstret_q;
                assign wide_tbl[2]  = tvec_scr_rdata;
                assign wide_tbl[3]  = epc_csr_rdata;
                assign wide_tbl[4]  = tval_csr_rdata;
                assign wide_tbl[5]  = i_mtime;
                assign wide_tbl[6]  = P_ENABLE_PMP ? ((i_csr_rsel == 6'd38) ? csr_satp_val : pmp_val) : csr_satp_val;
                assign wide_tbl[7]  = narrow_val;

                logic [P_XLEN-1:0] wide_g0;
                logic [P_XLEN-1:0] wide_g1;
                logic              unused_wide_sel_hi;
                assign unused_wide_sel_hi = wide_sel[3];

                always_comb begin
                    case (wide_sel[1:0])
                        2'd0:    wide_g0 = wide_tbl[0];
                        2'd1:    wide_g0 = wide_tbl[1];
                        2'd2:    wide_g0 = wide_tbl[2];
                        default: wide_g0 = wide_tbl[3];
                    endcase
                    case (wide_sel[1:0])
                        2'd0:    wide_g1 = wide_tbl[4];
                        2'd1:    wide_g1 = wide_tbl[5];
                        2'd2:    wide_g1 = wide_tbl[6];
                        default: wide_g1 = wide_tbl[7];
                    endcase
                    o_csr_rdata = wide_sel[2] ? wide_g1 : wide_g0;
                end
            end
        end
        else begin : g_rdata_rv32
            always_comb begin
                o_csr_rdata = {P_XLEN{1'b0}};
                case (i_csr_rsel)
                    6'd1:    o_csr_rdata = mcycle_q[31:0];
                    6'd2:    o_csr_rdata = mcycle_q[63:32];
                    6'd3:    o_csr_rdata = mcycle_q[31:0];
                    6'd4:    o_csr_rdata = mcycle_q[63:32];
                    6'd5:    o_csr_rdata = minstret_q[31:0];
                    6'd6:    o_csr_rdata = minstret_q[63:32];
                    6'd7:    o_csr_rdata = tvec_scr_rdata;
                    6'd8:    o_csr_rdata = csr_mcause_val;
                    6'd9:    o_csr_rdata = mepc_q;
                    6'd10:   o_csr_rdata = csr_mie_val;
                    6'd11:   o_csr_rdata = mstatus_val;
                    6'd12:   o_csr_rdata = tvec_scr_rdata;
                    6'd13:   o_csr_rdata = P_VENDOR_ID;
                    6'd14:   o_csr_rdata = P_ARCH_ID;
                    6'd15:   o_csr_rdata = P_IMP_ID;
                    6'd16:   o_csr_rdata = P_HART_ID;
                    6'd17:   o_csr_rdata = p_misa_val;
                    6'd18:   o_csr_rdata = csr_medeleg_val;
                    6'd19:   o_csr_rdata = csr_mideleg_val;
                    6'd20:   o_csr_rdata = csr_mip_val;
                    6'd21:   o_csr_rdata = mtval_q;
                    6'd22:   o_csr_rdata = csr_mcounteren_val;
                    6'd23:   o_csr_rdata = csr_mcountinhibit_val;
                    6'd24:   o_csr_rdata = i_mtime[31:0];
                    6'd25:   o_csr_rdata = i_mtime[63:32];
                    6'd26:   o_csr_rdata = minstret_q[31:0];
                    6'd27:   o_csr_rdata = minstret_q[63:32];
                    6'd28:   o_csr_rdata = P_ENABLE_SUPERVISOR ? sstatus_val : {P_XLEN{1'b0}};
                    6'd29:   o_csr_rdata = csr_sie_val;
                    6'd30:   o_csr_rdata = tvec_scr_rdata;
                    6'd31:   o_csr_rdata = csr_scounteren_val;
                    6'd33:   o_csr_rdata = tvec_scr_rdata;
                    6'd34:   o_csr_rdata = P_ENABLE_SUPERVISOR ? sepc_q : {P_XLEN{1'b0}};
                    6'd35:   o_csr_rdata = csr_scause_val;
                    6'd36:   o_csr_rdata = P_ENABLE_SUPERVISOR ? stval_q : {P_XLEN{1'b0}};
                    6'd37:   o_csr_rdata = csr_sip_val;
                    6'd38:   o_csr_rdata = csr_satp_val;
                    6'd40:   o_csr_rdata = csr_pmpcfg0_val;
                    6'd41:   o_csr_rdata = csr_pmp0_val;
                    6'd42:   o_csr_rdata = csr_pmp1_val;
                    6'd43:   o_csr_rdata = csr_pmp2_val;
                    6'd44:   o_csr_rdata = csr_pmp3_val;
                    default: o_csr_rdata = {P_XLEN{1'b0}};
                endcase
            end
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
            cur_priv_q      <= p_priv_m;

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
            minstret_q          <= 64'd0;
        end
        else begin
            // Hardware performance counters (native 64-bit with FDRE CE)
            if (P_XLEN == 64) begin
                if (csr_wr_mcycle) begin
                    mcycle_q <= i_csr_wdata[63:0];
                end
                else if (!mcountinhibit_q[0]) begin
                    mcycle_q <= mcycle_q + 64'd1;
                end

                if (csr_wr_minstret) begin
                    minstret_q <= i_csr_wdata[63:0];
                end
                else if ((!mcountinhibit_q[2]) && (i_commit_count != 2'd0)) begin
                    minstret_q <= minstret_q + {62'd0, i_commit_count};
                end
            end
            else begin
                if (csr_wr_mcycle) begin
                    mcycle_q[31:0] <= i_csr_wdata[31:0];
                end
                else if (csr_wr_mcycleh) begin
                    mcycle_q[63:32] <= i_csr_wdata[31:0];
                end
                else if (!mcountinhibit_q[0]) begin
                    mcycle_q <= mcycle_q + 64'd1;
                end

                if (csr_wr_minstret) begin
                    minstret_q[31:0] <= i_csr_wdata[31:0];
                end
                else if (csr_wr_minstreth) begin
                    minstret_q[63:32] <= i_csr_wdata[31:0];
                end
                else if ((!mcountinhibit_q[2]) && (i_commit_count != 2'd0)) begin
                    minstret_q <= minstret_q + {62'd0, i_commit_count};
                end
            end

            // Suppress irq_valid_q for 1 cycle on trap/ret/CSR-write to avoid stale requests
            if (i_trap_valid || i_sys_mret || i_sys_sret || i_csr_we) begin
                irq_valid_q <= 1'b0;
                irq_cause_q <= 4'd0;
            end
            else begin
                irq_valid_q <= irq_valid_c;
                irq_cause_q <= irq_cause_c;
            end

            // Control-bank trap/ret/CSR-write updates
            if (i_trap_valid) begin
                if (trap_deleg_s) begin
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
            else if (csr_wr_en) begin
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
    // Sequential State Updates: Pre-Decoded Wide CSRs & Trap PC/TVAL Banks
    // ========================================================================
    logic wr_mtvec;
    logic wr_stvec;
    logic wr_mscratch;
    logic wr_sscratch;
    logic wr_satp;
    logic wr_mepc;
    logic wr_sepc;
    logic wr_mtval;
    logic wr_stval;

    assign wr_mtvec    = csr_wr_en && (i_csr_waddr == p_csr_mtvec);
    assign wr_stvec    = csr_wr_en && P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_stvec);
    assign wr_mscratch = csr_wr_en && (i_csr_waddr == p_csr_mscratch);
    assign wr_sscratch = csr_wr_en && P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_sscratch);
    assign wr_satp     = csr_wr_en && P_ENABLE_SUPERVISOR && p_enable_mmu && (i_csr_waddr == p_csr_satp) && satp_mode_legal;
    assign wr_mepc     = csr_wr_en && (i_csr_waddr == p_csr_mepc);
    assign wr_sepc     = csr_wr_en && P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_sepc);
    assign wr_mtval    = csr_wr_en && (i_csr_waddr == p_csr_mtval);
    assign wr_stval    = csr_wr_en && P_ENABLE_SUPERVISOR && (i_csr_waddr == p_csr_stval);

    logic [P_XLEN-1:0] epc_wdata;
    logic [P_XLEN-1:0] tval_wdata;
    assign epc_wdata  = i_trap_valid ? {i_trap_pc[P_XLEN-1:1], 1'b0} : {i_csr_wdata[P_XLEN-1:1], 1'b0};
    assign tval_wdata = i_trap_valid ? i_trap_tval : i_csr_wdata;

    logic upd_mepc;
    logic upd_sepc;
    logic upd_mtval;
    logic upd_stval;

    assign upd_mepc  = (i_trap_valid && (!trap_deleg_s)) || wr_mepc;
    assign upd_sepc  = (i_trap_valid && trap_deleg_s)    || wr_sepc;
    assign upd_mtval = (i_trap_valid && (!trap_deleg_s)) || wr_mtval;
    assign upd_stval = (i_trap_valid && trap_deleg_s)    || wr_stval;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            satp_q          <= '0;
            mepc_q          <= '0;
            sepc_q          <= '0;
            mtval_q         <= '0;
            stval_q <= '0;
        end
        else begin
            if (wr_satp)   satp_q  <= i_csr_wdata;
            if (upd_mepc)  mepc_q  <= epc_wdata;
            if (upd_sepc)  sepc_q  <= epc_wdata;
            if (upd_mtval) mtval_q <= tval_wdata;
            if (upd_stval) stval_q <= tval_wdata;
        end
    end

    assign epc_csr_rdata  = i_csr_rsel[5] ? (P_ENABLE_SUPERVISOR ? sepc_q  : {P_XLEN{1'b0}}) : mepc_q;

    logic              tval_ram_we;
    logic              tval_ram_waddr;
    logic              tval_ram_raddr;
    assign tval_ram_we    = upd_mtval || upd_stval;
    assign tval_ram_waddr = upd_stval;
    assign tval_ram_raddr = i_csr_rsel[5];
    assign tval_csr_rdata = (tval_ram_raddr && (!P_ENABLE_SUPERVISOR))
                          ? {P_XLEN{1'b0}}
                          : tval_ram[tval_ram_raddr];

    logic              tvec_scr_we;
    logic [2:0]        tvec_scr_waddr;
    logic [P_XLEN-1:0] tvec_scr_wdata;
    logic [2:0]        tvec_scr_raddr;

    always_comb begin
        case (i_csr_rsel)
            6'd7:    tvec_scr_raddr = 3'd0;
            6'd30:   tvec_scr_raddr = 3'd1;
            6'd12:   tvec_scr_raddr = 3'd2;
            6'd33:   tvec_scr_raddr = 3'd3;
            6'd9:    tvec_scr_raddr = 3'd4;
            default: tvec_scr_raddr = 3'd5;
        endcase
    end
    assign tvec_scr_rdata = (tvec_scr_raddr[0] && (!P_ENABLE_SUPERVISOR))
                          ? {P_XLEN{1'b0}}
                          : tvec_scr_ram[tvec_scr_raddr];

    assign tvec_scr_we    = wr_mtvec || wr_stvec || wr_mscratch || wr_sscratch || upd_mepc || upd_sepc;
    assign tvec_scr_waddr = upd_sepc    ? 3'd5 :
                            upd_mepc    ? 3'd4 :
                            wr_sscratch ? 3'd3 :
                            wr_mscratch ? 3'd2 :
                            wr_stvec    ? 3'd1 :
                                          3'd0;
    // Note: epc_wdata[XLEN-1:1] == i_csr_wdata[XLEN-1:1] whenever i_trap_valid==0 (zero extra 63b mux!)
    assign tvec_scr_wdata = {
        epc_wdata[P_XLEN-1:2],
        (wr_mtvec || wr_stvec) ? 1'b0 : epc_wdata[1],
        (upd_mepc || upd_sepc) ? 1'b0 : i_csr_wdata[0]
    };

    always_ff @(posedge clk) begin
        if (tvec_scr_we) begin
            tvec_scr_ram[tvec_scr_waddr] <= tvec_scr_wdata;
        end
        if (tval_ram_we) begin
            tval_ram[tval_ram_waddr] <= tval_wdata;
        end
    end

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
