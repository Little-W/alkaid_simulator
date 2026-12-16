`default_nettype none
`include "defines.svh"

// ============================================================================
// Module: p8_soc_wrapper
// Description: SoC integration wrapper for the standalone Alkaid P8 core
//              (PIPELINE_STAGES == 8). Adapts p8_core_top + mmu_top (Sv39 for
//              XLEN=64, Sv32 for XLEN=32) to the exact core boundary ports
//              expected by alkaid_soc_top without touching or sharing any
//              P5-and-below core RTL.
//              - Parameterizable on XLEN (64 default, 32 supported) and
//                P_AXI_DATA_W (default `BUS_DATA_WIDTH, decoupled from XLEN).
//              - Supports ENABLE_MMU_SV39 (XLEN=64) and ENABLE_MMU_SV32 /
//                ALKAID_ENABLE_MMU_SV32 (XLEN=32).
//              - Uses boot_sel_i to select BootROM (0x0001_0000) vs ITCM
//                (0x0800_0000) reset PC.
//              - Routes CLINT mtime/mtip/msip and PLIC meip/seip into
//                p8_core_top's internal CSR/trap subsystem.
//              - Instantiates mmu_top with REGISTER_DTLB_RESP=0 for P8's
//                same-cycle MEM1 D-TLB lookup when MMU is enabled.
//              - Cleanly ties off legacy P5 CLINT trap, direct ITCM/DTCM,
//                and JTAG-DM ports.
// ============================================================================
module p8_soc_wrapper #(
    parameter int XLEN                  = 64,
    parameter int P_AXI_DATA_W          = `BUS_DATA_WIDTH,
    parameter bit ENABLE_MMU_SV39       = 1'b1,
`ifdef ALKAID_ENABLE_MMU_SV32
    parameter bit ENABLE_MMU_SV32       = 1'b1,
`else
    parameter bit ENABLE_MMU_SV32       = 1'b0,
`endif
    parameter int ENABLE_TLB_COALESCING = 1,
    parameter int MMU_L1_ITLB_ENTRIES   = 16,
    parameter int MMU_L1_DTLB_ENTRIES   = 16,
    parameter int MMU_L2_STLB_SETS      = 64,
    parameter int MMU_L2_STLB_WAYS      = 4,
    parameter int MMU_L2_SUPER_ENTRIES  = 8,
    parameter int P_NUM_ALU             = p8_pkg::p_num_alu_def,
    parameter int P_ENABLE_ZBA          = p8_pkg::p_enable_zba,
    parameter int P_ENABLE_ZBB          = p8_pkg::p_enable_zbb,
    parameter int P_ENABLE_ZBS          = p8_pkg::p_enable_zbs,
    parameter int P_ENABLE_ZBC          = p8_pkg::p_enable_zbc,
    parameter int P_ENABLE_ZICOND       = p8_pkg::p_enable_zicond
) (
    input  wire logic                            clk,
    input  wire logic                            rst_n,
    input  wire logic                            boot_sel_i,

    // Legacy P5 CLINT trap/CSR sideband ports (P8 handles traps internally)
    input  wire logic [`INST_ADDR_WIDTH-1:0]     clint_int_addr_i,
    input  wire logic                            clint_int_jump_i,
    input  wire logic                            clint_int_assert_i,
    output logic [`INST_ADDR_WIDTH-1:0]     clint_inst_addr_o,
    output logic [`INST_DATA_WIDTH-1:0]     clint_inst_data_o,
    output logic                            clint_inst_valid_o,
    output logic                            clint_inst_len_2_o,
    output logic                            clint_jump_flag_o,
    output logic [`INST_ADDR_WIDTH-1:0]     clint_jump_addr_o,
    output logic [`CU_BUS_WIDTH-1:0]        clint_stall_flag_o,
    output logic                            clint_atom_opt_busy_o,
    output logic                            clint_sys_op_ecall_o,
    output logic                            clint_sys_op_ebreak_o,
    output logic                            clint_sys_op_mret_o,
    output logic                            clint_illegal_inst_o,
    output logic                            clint_misaligned_load_o,
    output logic                            clint_misaligned_store_o,
    output logic                            clint_misaligned_fetch_o,
    output logic                            clint_exu_stall_o,
    output logic                            clint_csr_irq_hold_o,
    input  wire logic                            clint_we_i,
    input  wire logic [`BUS_ADDR_WIDTH-1:0]      clint_waddr_i,
    input  wire logic [`BUS_ADDR_WIDTH-1:0]      clint_raddr_i,
    input  wire logic [`REG_DATA_WIDTH-1:0]      clint_data_i,
    output logic [`REG_DATA_WIDTH-1:0]      clint_data_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mtvec_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mepc_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mstatus_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mie_o,
    input  wire logic [7:0]                      irq_sources,

    // Supervisor, Timer, Interrupt & MMU status ports
    input  wire logic                            clint_priv_we_i,
    input  wire logic [1:0]                      clint_priv_next_i,
    input  wire logic [63:0]                     mtime_i,
    input  wire logic                            meip_i,
    input  wire logic                            mtip_i,
    input  wire logic                            msip_i,
    input  wire logic                            seip_i,
    output logic                            clint_sys_op_sret_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_stvec_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_sepc_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_medeleg_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mideleg_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_csr_mip_o,
    output logic [1:0]                      cur_priv_o,
    output logic [`REG_DATA_WIDTH-1:0]      csr_satp_o,
    output logic                            csr_mstatus_mprv_o,
    output logic [1:0]                      csr_mstatus_mpp_o,
    output logic                            csr_mstatus_sum_o,
    output logic                            csr_mstatus_mxr_o,
    output logic                            sfence_vma_valid_o,
    output logic [`REG_DATA_WIDTH-1:0]      sfence_vma_vaddr_o,
    output logic                            sfence_vma_vaddr_valid_o,
    output logic [15:0]                     sfence_vma_asid_o,
    output logic                            sfence_vma_asid_valid_o,
    output logic                            clint_inst_access_fault_o,
    output logic                            clint_load_access_fault_o,
    output logic                            clint_store_access_fault_o,
    output logic                            clint_inst_page_fault_o,
    output logic                            clint_load_page_fault_o,
    output logic                            clint_store_page_fault_o,
    output logic [`REG_DATA_WIDTH-1:0]      clint_fault_addr_o,
    output logic                            perf_itlb_hit_o,
    output logic                            perf_itlb_miss_o,
    output logic                            perf_dtlb_hit_o,
    output logic                            perf_dtlb_miss_o,
    output logic                            perf_stlb_hit_o,
    output logic                            perf_stlb_miss_o,
    output logic                            perf_ptw_req_o,
    output logic                            perf_coalesced_fills_o,

    // M0 AXI4-Full Read-Only Instruction Master (data width decoupled from XLEN)
    output logic [`BUS_ID_WIDTH-1:0]        M0_AXI_ARID,
    output logic [`INST_ADDR_WIDTH-1:0]     M0_AXI_ARADDR,
    output logic [7:0]                      M0_AXI_ARLEN,
    output logic [2:0]                      M0_AXI_ARSIZE,
    output logic [1:0]                      M0_AXI_ARBURST,
    output logic                            M0_AXI_ARLOCK,
    output logic [3:0]                      M0_AXI_ARCACHE,
    output logic [2:0]                      M0_AXI_ARPROT,
    output logic [3:0]                      M0_AXI_ARQOS,
    output logic                            M0_AXI_ARVALID,
    input  wire logic                            M0_AXI_ARREADY,
    input  wire logic [`BUS_ID_WIDTH-1:0]        M0_AXI_RID,
    input  wire logic [P_AXI_DATA_W-1:0]         M0_AXI_RDATA,
    input  wire logic [1:0]                      M0_AXI_RRESP,
    input  wire logic                            M0_AXI_RLAST,
    input  wire logic                            M0_AXI_RVALID,
    output logic                            M0_AXI_RREADY,

    // M1 AXI4-Full Read/Write Data Master (data width decoupled from XLEN)
    output logic [`BUS_ID_WIDTH-1:0]        M1_AXI_AWID,
    output logic [`BUS_ADDR_WIDTH-1:0]      M1_AXI_AWADDR,
    output logic [7:0]                      M1_AXI_AWLEN,
    output logic [2:0]                      M1_AXI_AWSIZE,
    output logic [1:0]                      M1_AXI_AWBURST,
    output logic                            M1_AXI_AWLOCK,
    output logic [3:0]                      M1_AXI_AWCACHE,
    output logic [2:0]                      M1_AXI_AWPROT,
    output logic [3:0]                      M1_AXI_AWQOS,
    output logic                            M1_AXI_AWVALID,
    input  wire logic                            M1_AXI_AWREADY,
    output logic [P_AXI_DATA_W-1:0]         M1_AXI_WDATA,
    output logic [(P_AXI_DATA_W/8)-1:0]     M1_AXI_WSTRB,
    output logic                            M1_AXI_WLAST,
    output logic                            M1_AXI_WVALID,
    input  wire logic                            M1_AXI_WREADY,
    input  wire logic [`BUS_ID_WIDTH-1:0]        M1_AXI_BID,
    input  wire logic [1:0]                      M1_AXI_BRESP,
    input  wire logic                            M1_AXI_BVALID,
    output logic                            M1_AXI_BREADY,
    output logic [`BUS_ID_WIDTH-1:0]        M1_AXI_ARID,
    output logic [`BUS_ADDR_WIDTH-1:0]      M1_AXI_ARADDR,
    output logic [7:0]                      M1_AXI_ARLEN,
    output logic [2:0]                      M1_AXI_ARSIZE,
    output logic [1:0]                      M1_AXI_ARBURST,
    output logic                            M1_AXI_ARLOCK,
    output logic [3:0]                      M1_AXI_ARCACHE,
    output logic [2:0]                      M1_AXI_ARPROT,
    output logic [3:0]                      M1_AXI_ARQOS,
    output logic                            M1_AXI_ARVALID,
    input  wire logic                            M1_AXI_ARREADY,
    input  wire logic [`BUS_ID_WIDTH-1:0]        M1_AXI_RID,
    input  wire logic [P_AXI_DATA_W-1:0]         M1_AXI_RDATA,
    input  wire logic [1:0]                      M1_AXI_RRESP,
    input  wire logic                            M1_AXI_RLAST,
    input  wire logic                            M1_AXI_RVALID,
    output logic                            M1_AXI_RREADY,

    // Direct ITCM / DTCM Ports (tied off; P8 L1I/L1D use M0/M1 AXI4)
    output logic                            itcm_req_o,
    output logic [`ITCM_ADDR_WIDTH-1:0]     itcm_addr_o,
    input  wire logic                            itcm_gnt_i,
    input  wire logic [P_AXI_DATA_W-1:0]         itcm_rdata_i,
    input  wire logic                            itcm_rvalid_i,
    output logic                            dtcm_re_o,
    output logic [`DTCM_ADDR_WIDTH-1:0]     dtcm_raddr_o,
    input  wire logic [P_AXI_DATA_W-1:0]         dtcm_rdata_i,
    input  wire logic                            dtcm_rvalid_i,
    output logic                            dtcm_we_o,
    output logic [(P_AXI_DATA_W/8)-1:0]     dtcm_wstrb_o,
    output logic [`DTCM_ADDR_WIDTH-1:0]     dtcm_waddr_o,
    output logic [P_AXI_DATA_W-1:0]         dtcm_wdata_o,
    input  wire logic                            dtcm_gnt_i,
    input  wire logic                            dtcm_axi_rd_busy_i,

    // JTAG Debug Module Ports (tied off for P8 standalone SoC)
    input  wire logic                            dbg_halt_req_i,
    input  wire logic                            dbg_resume_req_i,
    input  wire logic                            dbg_resethaltreq_i,
    output logic                            dbg_halted_o,
    output logic                            dbg_resume_ack_o,
    input  wire logic                            dbg_gpr_we_i,
    input  wire logic [4:0]                      dbg_gpr_addr_i,
    input  wire logic [31:0]                     dbg_gpr_wdata_i,
    output logic [31:0]                     dbg_gpr_rdata_o,
    input  wire logic                            dbg_csr_we_i,
    input  wire logic [11:0]                     dbg_csr_addr_i,
    input  wire logic [31:0]                     dbg_csr_wdata_i,
    output logic [31:0]                     dbg_csr_rdata_o,
    input  wire logic                            dbg_progbuf_run_i,
    output logic                            dbg_progbuf_done_o,
    input  wire logic [31:0]                     dbg_progbuf0_i,
    input  wire logic [31:0]                     dbg_progbuf1_i,
    input  wire logic [31:0]                     dbg_progbuf2_i,
    input  wire logic [31:0]                     dbg_progbuf3_i
);

    // ========================================================================
    // Local Parameters
    // ========================================================================
    localparam int              p_core_axi_id_w   = 4;
    localparam int p_core_axi_data_w = P_AXI_DATA_W; // p8_core_top internal AXI data port width
    localparam bit              p_mmu_en          = (XLEN == 64) ? ENABLE_MMU_SV39 : ENABLE_MMU_SV32;
    localparam int              p_pa_w            = (XLEN == 64) ? p8_pkg::p_pa_w : 34;
    localparam logic [XLEN-1:0] p_bootrom_pc      = XLEN'(32'h0001_0000);
    localparam logic [XLEN-1:0] p_itcm_pc         = XLEN'(32'h0800_0000);

    // ========================================================================
    // Instance-Boundary Signals: p8_core_top (u_p8_core)
    // ========================================================================
    logic [XLEN-1:0]                p8_i_reset_pc;
    logic [63:0]                    p8_i_mtime;
    logic                           p8_i_irq_mtip;
    logic                           p8_i_irq_msip;
    logic                           p8_i_irq_meip;
    logic                           p8_i_irq_seip;

    logic [p_core_axi_id_w-1:0]     p8_o_m0_axi_arid;
    logic [XLEN-1:0]                p8_o_m0_axi_araddr;
    logic [7:0]                     p8_o_m0_axi_arlen;
    logic [2:0]                     p8_o_m0_axi_arsize;
    logic [1:0]                     p8_o_m0_axi_arburst;
    logic                           p8_o_m0_axi_arlock;
    logic [3:0]                     p8_o_m0_axi_arcache;
    logic [2:0]                     p8_o_m0_axi_arprot;
    logic [3:0]                     p8_o_m0_axi_arqos;
    logic                           p8_o_m0_axi_arvalid;
    logic                           p8_i_m0_axi_arready;
    logic [p_core_axi_id_w-1:0]     p8_i_m0_axi_rid;
    logic [p_core_axi_data_w-1:0]   p8_i_m0_axi_rdata;
    logic [1:0]                     p8_i_m0_axi_rresp;
    logic                           p8_i_m0_axi_rlast;
    logic                           p8_i_m0_axi_rvalid;
    logic                           p8_o_m0_axi_rready;

    logic [p_core_axi_id_w-1:0]     p8_o_m1_axi_awid;
    logic [XLEN-1:0]                p8_o_m1_axi_awaddr;
    logic [7:0]                     p8_o_m1_axi_awlen;
    logic [2:0]                     p8_o_m1_axi_awsize;
    logic [1:0]                     p8_o_m1_axi_awburst;
    logic                           p8_o_m1_axi_awlock;
    logic [3:0]                     p8_o_m1_axi_awcache;
    logic [2:0]                     p8_o_m1_axi_awprot;
    logic [3:0]                     p8_o_m1_axi_awqos;
    logic                           p8_o_m1_axi_awvalid;
    logic                           p8_i_m1_axi_awready;
    logic [p_core_axi_data_w-1:0]   p8_o_m1_axi_wdata;
    logic [(p_core_axi_data_w/8)-1:0] p8_o_m1_axi_wstrb;
    logic                           p8_o_m1_axi_wlast;
    logic                           p8_o_m1_axi_wvalid;
    logic                           p8_i_m1_axi_wready;
    logic [p_core_axi_id_w-1:0]     p8_i_m1_axi_bid;
    logic [1:0]                     p8_i_m1_axi_bresp;
    logic                           p8_i_m1_axi_bvalid;
    logic                           p8_o_m1_axi_bready;
    logic [p_core_axi_id_w-1:0]     p8_o_m1_axi_arid;
    logic [XLEN-1:0]                p8_o_m1_axi_araddr;
    logic [7:0]                     p8_o_m1_axi_arlen;
    logic [2:0]                     p8_o_m1_axi_arsize;
    logic [1:0]                     p8_o_m1_axi_arburst;
    logic                           p8_o_m1_axi_arlock;
    logic [3:0]                     p8_o_m1_axi_arcache;
    logic [2:0]                     p8_o_m1_axi_arprot;
    logic [3:0]                     p8_o_m1_axi_arqos;
    logic                           p8_o_m1_axi_arvalid;
    logic                           p8_i_m1_axi_arready;
    logic [p_core_axi_id_w-1:0]     p8_i_m1_axi_rid;
    logic [p_core_axi_data_w-1:0]   p8_i_m1_axi_rdata;
    logic [1:0]                     p8_i_m1_axi_rresp;
    logic                           p8_i_m1_axi_rlast;
    logic                           p8_i_m1_axi_rvalid;
    logic                           p8_o_m1_axi_rready;

    logic [63:0]                    p8_o_cycle_count;
    logic [63:0]                    p8_o_instret_count;
    logic [1:0]                     p8_o_commit_count;
    logic [2:0]                     p8_o_commit_valid;
    logic [XLEN-1:0]                p8_o_commit_pc0;
    logic [XLEN-1:0]                p8_o_commit_pc1;
    logic [XLEN-1:0]                p8_o_commit_pc2;

    logic [1:0]                     p8_o_cur_priv;
    logic [XLEN-1:0]                p8_o_satp;
    logic                           p8_o_mstatus_mprv;
    logic [1:0]                     p8_o_mstatus_mpp;
    logic                           p8_o_mstatus_sum;
    logic                           p8_o_mstatus_mxr;
    logic                           p8_o_sfence_vma_valid;
    logic [XLEN-1:0]                p8_o_sfence_vma_vaddr;
    logic                           p8_o_sfence_vma_vaddr_valid;
    logic [15:0]                    p8_o_sfence_vma_asid;
    logic                           p8_o_sfence_vma_asid_valid;
    logic                           p8_i_mmu_sfence_busy;

    logic                           p8_o_mmu_ifu_req_valid;
    logic [63:0]                    p8_o_mmu_ifu_req_va;
    logic                           p8_i_mmu_ifu_resp_valid;
    logic [63:0]                    p8_i_mmu_ifu_resp_pa;
    logic                           p8_i_mmu_ifu_resp_fault;
    logic [3:0]                     p8_i_mmu_ifu_resp_fault_cause;
    logic                           p8_i_mmu_ifu_stall;

    logic                           p8_o_mmu_lsu_req_valid;
    logic [63:0]                    p8_o_mmu_lsu_req_va;
    logic [1:0]                     p8_o_mmu_lsu_req_acc_type;
    logic                           p8_o_mmu_lsu_ex_hold;
    logic                           p8_i_mmu_lsu_resp_valid;
    logic [63:0]                    p8_i_mmu_lsu_resp_pa;
    logic                           p8_i_mmu_lsu_resp_fault;
    logic [3:0]                     p8_i_mmu_lsu_resp_fault_cause;
    logic                           p8_i_mmu_lsu_stall;

    logic [p_core_axi_id_w-1:0]     p8_i_ptw_axi_arid;
    logic [XLEN-1:0]                p8_i_ptw_axi_araddr;
    logic [7:0]                     p8_i_ptw_axi_arlen;
    logic [2:0]                     p8_i_ptw_axi_arsize;
    logic [1:0]                     p8_i_ptw_axi_arburst;
    logic                           p8_i_ptw_axi_arlock;
    logic [3:0]                     p8_i_ptw_axi_arcache;
    logic [2:0]                     p8_i_ptw_axi_arprot;
    logic                           p8_i_ptw_axi_arvalid;
    logic                           p8_o_ptw_axi_arready;
    logic [p_core_axi_id_w-1:0]     p8_o_ptw_axi_rid;
    logic [p_core_axi_data_w-1:0]   p8_o_ptw_axi_rdata;
    logic [1:0]                     p8_o_ptw_axi_rresp;
    logic                           p8_o_ptw_axi_rlast;
    logic                           p8_o_ptw_axi_rvalid;
    logic                           p8_i_ptw_axi_rready;

    logic                           p8_o_dbg_trap_valid;
    logic [XLEN-1:0]                p8_o_dbg_mcause;
    logic [XLEN-1:0]                p8_o_dbg_mepc;
    logic [XLEN-1:0]                p8_o_dbg_mtval;
    logic [XLEN-1:0]                p8_o_dbg_scause;
    logic [XLEN-1:0]                p8_o_dbg_sepc;
    logic [XLEN-1:0]                p8_o_dbg_stval;

    // ========================================================================
    // Instance-Boundary Signals: mmu_top (g_mmu_sv39.u_mmu_top)
    // ========================================================================
    logic [1:0]                     mmu_i_cur_priv;
    localparam int p_mmu_asid_w     = (XLEN == 32) ? 9 : 8;
    logic [XLEN-1:0]                mmu_i_satp;
    logic                           mmu_i_mstatus_mprv;
    logic [1:0]                     mmu_i_mstatus_mpp;
    logic                           mmu_i_mstatus_sum;
    logic                           mmu_i_mstatus_mxr;
    logic                           mmu_i_sfence_valid;
    logic                           mmu_i_sfence_va_valid;
    logic [XLEN-1:0]                mmu_i_sfence_va;
    logic                           mmu_i_sfence_asid_valid;
    logic [p_mmu_asid_w-1:0]        mmu_i_sfence_asid;
    logic                           mmu_o_sfence_busy;

    logic                           mmu_i_ifu_req_valid;
    logic [XLEN-1:0]                mmu_i_ifu_req_va;
    logic                           mmu_o_ifu_resp_valid;
    logic [63:0]                    mmu_o_ifu_resp_pa;
    logic                           mmu_o_ifu_resp_fault;
    logic [3:0]                     mmu_o_ifu_resp_fault_cause;
    logic                           mmu_o_ifu_stall;

    logic                           mmu_i_lsu_req_valid;
    logic [XLEN-1:0]                mmu_i_lsu_req_va;
    logic [1:0]                     mmu_i_lsu_req_acc_type;
    logic                           mmu_i_lsu_ex_hold;
    logic                           mmu_o_lsu_resp_valid;
    logic [63:0]                    mmu_o_lsu_resp_pa;
    logic                           mmu_o_lsu_resp_fault;
    logic [3:0]                     mmu_o_lsu_resp_fault_cause;
    logic                           mmu_o_lsu_stall;

    logic [p_core_axi_id_w-1:0]     mmu_o_ptw_axi_arid;
    logic [XLEN-1:0]                mmu_o_ptw_axi_araddr;
    logic [7:0]                     mmu_o_ptw_axi_arlen;
    logic [2:0]                     mmu_o_ptw_axi_arsize;
    logic [1:0]                     mmu_o_ptw_axi_arburst;
    logic                           mmu_o_ptw_axi_arlock;
    logic [3:0]                     mmu_o_ptw_axi_arcache;
    logic [2:0]                     mmu_o_ptw_axi_arprot;
    logic                           mmu_o_ptw_axi_arvalid;
    logic                           mmu_i_ptw_axi_arready;
    logic [p_core_axi_id_w-1:0]     mmu_i_ptw_axi_rid;
    logic [P_AXI_DATA_W-1:0]        mmu_i_ptw_axi_rdata;
    logic [1:0]                     mmu_i_ptw_axi_rresp;
    logic                           mmu_i_ptw_axi_rlast;
    logic                           mmu_i_ptw_axi_rvalid;
    logic                           mmu_o_ptw_axi_rready;

    logic                           mmu_o_perf_itlb_hit;
    logic                           mmu_o_perf_itlb_miss;
    logic                           mmu_o_perf_dtlb_hit;
    logic                           mmu_o_perf_dtlb_miss;
    logic                           mmu_o_perf_stlb_hit;
    logic                           mmu_o_perf_stlb_miss;
    logic                           mmu_o_perf_ptw_req;
    logic                           mmu_o_perf_coalesced_fills;

    // ========================================================================
    // Observability Mirrors for Linux SoC Testbench (--trace-pc / --trace-traps)
    // ========================================================================
    logic [XLEN-1:0]                dbg_commit_pc0;
    logic                           dbg_commit_valid0;
    logic                           dbg_trap_valid;
    logic [XLEN-1:0]                dbg_mcause;
    logic [XLEN-1:0]                dbg_mepc;
    logic [XLEN-1:0]                dbg_mtval;
    logic [XLEN-1:0]                dbg_scause;
    logic [XLEN-1:0]                dbg_sepc;
    logic [XLEN-1:0]                dbg_stval;

    assign dbg_commit_pc0    = p8_o_commit_pc0;
    assign dbg_commit_valid0 = p8_o_commit_valid[0];
    assign dbg_trap_valid    = p8_o_dbg_trap_valid;
    assign dbg_mcause        = p8_o_dbg_mcause;
    assign dbg_mepc          = p8_o_dbg_mepc;
    assign dbg_mtval         = p8_o_dbg_mtval;
    assign dbg_scause        = p8_o_dbg_scause;
    assign dbg_sepc          = p8_o_dbg_sepc;
    assign dbg_stval         = p8_o_dbg_stval;

    // ========================================================================
    // Helper Functions: AXI ID & Width Adaptation
    // ========================================================================
    function automatic logic [`BUS_ID_WIDTH-1:0] core_to_soc_id(
        input logic [p_core_axi_id_w-1:0] cid
    );
        logic [`BUS_ID_WIDTH-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < `BUS_ID_WIDTH; b = b + 1) begin
                if (b < p_core_axi_id_w) begin
                    res[b] = cid[b];
                end
            end
            core_to_soc_id = res;
        end
    endfunction

    function automatic logic [p_core_axi_id_w-1:0] soc_to_core_id(
        input logic [`BUS_ID_WIDTH-1:0] sid
    );
        logic [p_core_axi_id_w-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < p_core_axi_id_w; b = b + 1) begin
                if (b < `BUS_ID_WIDTH) begin
                    res[b] = sid[b];
                end
            end
            soc_to_core_id = res;
        end
    endfunction

    function automatic logic [`INST_ADDR_WIDTH-1:0] xlen_to_inst_addr(
        input logic [XLEN-1:0] addr
    );
        logic [`INST_ADDR_WIDTH-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < `INST_ADDR_WIDTH; b = b + 1) begin
                if (b < XLEN) begin
                    res[b] = addr[b];
                end
            end
            xlen_to_inst_addr = res;
        end
    endfunction

    function automatic logic [`BUS_ADDR_WIDTH-1:0] xlen_to_bus_addr(
        input logic [XLEN-1:0] addr
    );
        logic [`BUS_ADDR_WIDTH-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < `BUS_ADDR_WIDTH; b = b + 1) begin
                if (b < XLEN) begin
                    res[b] = addr[b];
                end
            end
            xlen_to_bus_addr = res;
        end
    endfunction

    function automatic logic [`REG_DATA_WIDTH-1:0] xlen_to_reg_data(
        input logic [XLEN-1:0] val
    );
        logic [`REG_DATA_WIDTH-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < `REG_DATA_WIDTH; b = b + 1) begin
                if (b < XLEN) begin
                    res[b] = val[b];
                end
            end
            xlen_to_reg_data = res;
        end
    endfunction

    function automatic logic [63:0] xlen_to_u64(
        input logic [XLEN-1:0] val
    );
        logic [63:0] res;
        begin
            res = 64'd0;
            for (int b = 0; b < 64; b = b + 1) begin
                if (b < XLEN) begin
                    res[b] = val[b];
                end
            end
            xlen_to_u64 = res;
        end
    endfunction

    function automatic logic [p_core_axi_data_w-1:0] bus_to_core_data(
        input logic [P_AXI_DATA_W-1:0] data
    );
        logic [p_core_axi_data_w-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < p_core_axi_data_w; b = b + 1) begin
                if (b < P_AXI_DATA_W) begin
                    res[b] = data[b];
                end
            end
            bus_to_core_data = res;
        end
    endfunction

    function automatic logic [P_AXI_DATA_W-1:0] core_to_bus_data(
        input logic [p_core_axi_data_w-1:0] data
    );
        logic [P_AXI_DATA_W-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < P_AXI_DATA_W; b = b + 1) begin
                if (b < p_core_axi_data_w) begin
                    res[b] = data[b];
                end
            end
            core_to_bus_data = res;
        end
    endfunction

    function automatic logic [(P_AXI_DATA_W/8)-1:0] core_to_bus_strb(
        input logic [(p_core_axi_data_w/8)-1:0] strb
    );
        logic [(P_AXI_DATA_W/8)-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < (P_AXI_DATA_W / 8); b = b + 1) begin
                if (b < (p_core_axi_data_w / 8)) begin
                    res[b] = strb[b];
                end
            end
            core_to_bus_strb = res;
        end
    endfunction

    // ========================================================================
    // Unused Legacy Inputs & Non-Forwarded Observability Tie-Off
    // ========================================================================
    logic unused_signals;
    assign unused_signals = (^clint_int_addr_i)
                          ^ clint_int_jump_i
                          ^ clint_int_assert_i
                          ^ clint_we_i
                          ^ (^clint_waddr_i)
                          ^ (^clint_raddr_i)
                          ^ (^clint_data_i)
                          ^ (^irq_sources)
                          ^ clint_priv_we_i
                          ^ (^clint_priv_next_i)
                          ^ itcm_gnt_i
                          ^ (^itcm_rdata_i)
                          ^ itcm_rvalid_i
                          ^ (^dtcm_rdata_i)
                          ^ dtcm_rvalid_i
                          ^ dtcm_gnt_i
                          ^ dtcm_axi_rd_busy_i
                          ^ dbg_halt_req_i
                          ^ dbg_resume_req_i
                          ^ dbg_resethaltreq_i
                          ^ dbg_gpr_we_i
                          ^ (^dbg_gpr_addr_i)
                          ^ (^dbg_gpr_wdata_i)
                          ^ dbg_csr_we_i
                          ^ (^dbg_csr_addr_i)
                          ^ (^dbg_csr_wdata_i)
                          ^ dbg_progbuf_run_i
                          ^ (^dbg_progbuf0_i)
                          ^ (^dbg_progbuf1_i)
                          ^ (^dbg_progbuf2_i)
                          ^ (^dbg_progbuf3_i)
                          ^ (^p8_o_m0_axi_arid)
                          ^ (^p8_o_m1_axi_awid)
                          ^ (^p8_o_m1_axi_arid)
                          ^ (^p8_o_cycle_count)
                          ^ (^p8_o_instret_count)
                          ^ (^p8_o_commit_count)
                          ^ (^p8_o_commit_valid)
                          ^ (^p8_o_commit_pc1)
                          ^ (^p8_o_commit_pc2)
                          ^ (^p8_o_sfence_vma_asid[15:p_mmu_asid_w])
                          ^ (^dbg_commit_pc0)
                          ^ dbg_commit_valid0
                          ^ dbg_trap_valid
                          ^ (^dbg_mcause)
                          ^ (^dbg_mepc)
                          ^ (^dbg_mtval)
                          ^ (^dbg_scause)
                          ^ (^dbg_sepc)
                          ^ (^dbg_stval);

    // ========================================================================
    // Legacy Output Tie-Offs (P8 handles traps/caches/debug internally)
    // ========================================================================
    assign clint_inst_addr_o          = '0;
    assign clint_inst_data_o          = '0;
    assign clint_inst_valid_o         = 1'b0;
    assign clint_inst_len_2_o         = 1'b0;
    assign clint_jump_flag_o          = 1'b0;
    assign clint_jump_addr_o          = '0;
    assign clint_stall_flag_o         = '0;
    assign clint_atom_opt_busy_o      = 1'b0;
    assign clint_sys_op_ecall_o       = 1'b0;
    assign clint_sys_op_ebreak_o      = 1'b0;
    assign clint_sys_op_mret_o        = 1'b0;
    assign clint_illegal_inst_o       = 1'b0;
    assign clint_misaligned_load_o    = 1'b0;
    assign clint_misaligned_store_o   = 1'b0;
    assign clint_misaligned_fetch_o   = 1'b0;
    assign clint_exu_stall_o          = 1'b0;
    assign clint_csr_irq_hold_o       = 1'b0;
    assign clint_data_o               = '0;
    assign clint_csr_mtvec_o          = '0;
    assign clint_csr_mepc_o           = '0;
    assign clint_csr_mstatus_o        = '0;
    assign clint_csr_mie_o            = '0;
    assign clint_sys_op_sret_o        = 1'b0;
    assign clint_csr_stvec_o          = '0;
    assign clint_csr_sepc_o           = '0;
    assign clint_csr_medeleg_o        = '0;
    assign clint_csr_mideleg_o        = '0;
    assign clint_csr_mip_o            = '0;
    assign clint_inst_access_fault_o  = 1'b0;
    assign clint_load_access_fault_o  = 1'b0;
    assign clint_store_access_fault_o = 1'b0;
    assign clint_inst_page_fault_o    = 1'b0;
    assign clint_load_page_fault_o    = 1'b0;
    assign clint_store_page_fault_o   = 1'b0;
    assign clint_fault_addr_o         = '0;

    assign itcm_req_o                 = 1'b0;
    assign itcm_addr_o                = '0;
    assign dtcm_re_o                  = 1'b0;
    assign dtcm_raddr_o               = '0;
    assign dtcm_we_o                  = 1'b0;
    assign dtcm_wstrb_o               = '0;
    assign dtcm_waddr_o               = '0;
    assign dtcm_wdata_o               = '0;

    assign dbg_halted_o               = 1'b0;
    assign dbg_resume_ack_o           = 1'b0;
    assign dbg_gpr_rdata_o            = 32'd0;
    assign dbg_csr_rdata_o            = 32'd0;
    assign dbg_progbuf_done_o         = 1'b0;

    // ========================================================================
    // Boundary Connectivity: Wrapper <-> p8_core_top
    // ========================================================================
    assign p8_i_reset_pc              = boot_sel_i ? p_bootrom_pc : p_itcm_pc;
    assign p8_i_mtime                 = mtime_i;
    assign p8_i_irq_mtip              = mtip_i;
    assign p8_i_irq_msip              = msip_i;
    assign p8_i_irq_meip              = meip_i;
    assign p8_i_irq_seip              = seip_i;

    assign cur_priv_o                 = p8_o_cur_priv;
    assign csr_satp_o                 = xlen_to_reg_data(p8_o_satp);
    assign csr_mstatus_mprv_o         = p8_o_mstatus_mprv;
    assign csr_mstatus_mpp_o          = p8_o_mstatus_mpp;
    assign csr_mstatus_sum_o          = p8_o_mstatus_sum;
    assign csr_mstatus_mxr_o          = p8_o_mstatus_mxr;
    assign sfence_vma_valid_o         = p8_o_sfence_vma_valid;
    assign sfence_vma_vaddr_o         = xlen_to_reg_data(p8_o_sfence_vma_vaddr);
    assign sfence_vma_vaddr_valid_o   = p8_o_sfence_vma_vaddr_valid;
    assign sfence_vma_asid_o          = p8_o_sfence_vma_asid;
    assign sfence_vma_asid_valid_o    = p8_o_sfence_vma_asid_valid;

    // M0 AXI4-Full Instruction Master (P_AXI_DATA_W decoupled from XLEN)
    assign M0_AXI_ARID                = core_to_soc_id(p8_o_m0_axi_arid);
    assign M0_AXI_ARADDR              = xlen_to_inst_addr(p8_o_m0_axi_araddr);
    assign M0_AXI_ARLEN               = p8_o_m0_axi_arlen;
    assign M0_AXI_ARSIZE              = p8_o_m0_axi_arsize;
    assign M0_AXI_ARBURST             = p8_o_m0_axi_arburst;
    assign M0_AXI_ARLOCK              = p8_o_m0_axi_arlock;
    assign M0_AXI_ARCACHE             = p8_o_m0_axi_arcache;
    assign M0_AXI_ARPROT              = p8_o_m0_axi_arprot;
    assign M0_AXI_ARQOS               = p8_o_m0_axi_arqos;
    assign M0_AXI_ARVALID             = p8_o_m0_axi_arvalid;
    assign p8_i_m0_axi_arready        = M0_AXI_ARREADY;
    assign p8_i_m0_axi_rid            = soc_to_core_id(M0_AXI_RID);
    assign p8_i_m0_axi_rdata          = bus_to_core_data(M0_AXI_RDATA);
    assign p8_i_m0_axi_rresp          = M0_AXI_RRESP;
    assign p8_i_m0_axi_rlast          = M0_AXI_RLAST;
    assign p8_i_m0_axi_rvalid         = M0_AXI_RVALID;
    assign M0_AXI_RREADY              = p8_o_m0_axi_rready;

    // M1 AXI4-Full Data Master (P_AXI_DATA_W decoupled from XLEN)
    assign M1_AXI_AWID                = core_to_soc_id(p8_o_m1_axi_awid);
    assign M1_AXI_AWADDR              = xlen_to_bus_addr(p8_o_m1_axi_awaddr);
    assign M1_AXI_AWLEN               = p8_o_m1_axi_awlen;
    assign M1_AXI_AWSIZE              = p8_o_m1_axi_awsize;
    assign M1_AXI_AWBURST             = p8_o_m1_axi_awburst;
    assign M1_AXI_AWLOCK              = p8_o_m1_axi_awlock;
    assign M1_AXI_AWCACHE             = p8_o_m1_axi_awcache;
    assign M1_AXI_AWPROT              = p8_o_m1_axi_awprot;
    assign M1_AXI_AWQOS               = p8_o_m1_axi_awqos;
    assign M1_AXI_AWVALID             = p8_o_m1_axi_awvalid;
    assign p8_i_m1_axi_awready        = M1_AXI_AWREADY;
    assign M1_AXI_WDATA               = core_to_bus_data(p8_o_m1_axi_wdata);
    assign M1_AXI_WSTRB               = core_to_bus_strb(p8_o_m1_axi_wstrb);
    assign M1_AXI_WLAST               = p8_o_m1_axi_wlast;
    assign M1_AXI_WVALID              = p8_o_m1_axi_wvalid;
    assign p8_i_m1_axi_wready         = M1_AXI_WREADY;
    assign p8_i_m1_axi_bid            = soc_to_core_id(M1_AXI_BID);
    assign p8_i_m1_axi_bresp          = M1_AXI_BRESP;
    assign p8_i_m1_axi_bvalid         = M1_AXI_BVALID;
    assign M1_AXI_BREADY              = p8_o_m1_axi_bready;
    assign M1_AXI_ARID                = core_to_soc_id(p8_o_m1_axi_arid);
    assign M1_AXI_ARADDR              = xlen_to_bus_addr(p8_o_m1_axi_araddr);
    assign M1_AXI_ARLEN               = p8_o_m1_axi_arlen;
    assign M1_AXI_ARSIZE              = p8_o_m1_axi_arsize;
    assign M1_AXI_ARBURST             = p8_o_m1_axi_arburst;
    assign M1_AXI_ARLOCK              = p8_o_m1_axi_arlock;
    assign M1_AXI_ARCACHE             = p8_o_m1_axi_arcache;
    assign M1_AXI_ARPROT              = p8_o_m1_axi_arprot;
    assign M1_AXI_ARQOS               = p8_o_m1_axi_arqos;
    assign M1_AXI_ARVALID             = p8_o_m1_axi_arvalid;
    assign p8_i_m1_axi_arready        = M1_AXI_ARREADY;
    assign p8_i_m1_axi_rid            = soc_to_core_id(M1_AXI_RID);
    assign p8_i_m1_axi_rdata          = bus_to_core_data(M1_AXI_RDATA);
    assign p8_i_m1_axi_rresp          = M1_AXI_RRESP;
    assign p8_i_m1_axi_rlast          = M1_AXI_RLAST;
    assign p8_i_m1_axi_rvalid         = M1_AXI_RVALID;
    assign M1_AXI_RREADY              = p8_o_m1_axi_rready;

    // ========================================================================
    // Instance-to-Instance Connectivity: p8_core_top <-> mmu_top
    // ========================================================================
    assign mmu_i_cur_priv             = p8_o_cur_priv;
    assign mmu_i_satp                 = p8_o_satp;
    assign mmu_i_mstatus_mprv         = p8_o_mstatus_mprv;
    assign mmu_i_mstatus_mpp          = p8_o_mstatus_mpp;
    assign mmu_i_mstatus_sum          = p8_o_mstatus_sum;
    assign mmu_i_mstatus_mxr          = p8_o_mstatus_mxr;
    assign mmu_i_sfence_valid         = p8_o_sfence_vma_valid;
    assign mmu_i_sfence_va_valid      = p8_o_sfence_vma_vaddr_valid;
    assign mmu_i_sfence_va            = p8_o_sfence_vma_vaddr;
    assign mmu_i_sfence_asid_valid    = p8_o_sfence_vma_asid_valid;
    assign mmu_i_sfence_asid          = p8_o_sfence_vma_asid[p_mmu_asid_w-1:0];
    assign p8_i_mmu_sfence_busy       = mmu_o_sfence_busy;

    assign mmu_i_ifu_req_valid        = p8_o_mmu_ifu_req_valid;
    assign mmu_i_ifu_req_va           = p8_o_mmu_ifu_req_va[XLEN-1:0];
    assign p8_i_mmu_ifu_resp_valid    = mmu_o_ifu_resp_valid;
    assign p8_i_mmu_ifu_resp_pa       = mmu_o_ifu_resp_pa;
    assign p8_i_mmu_ifu_resp_fault    = mmu_o_ifu_resp_fault;
    assign p8_i_mmu_ifu_resp_fault_cause = mmu_o_ifu_resp_fault_cause;
    assign p8_i_mmu_ifu_stall         = mmu_o_ifu_stall;

    assign mmu_i_lsu_req_valid        = p8_o_mmu_lsu_req_valid;
    assign mmu_i_lsu_req_va           = p8_o_mmu_lsu_req_va[XLEN-1:0];
    assign mmu_i_lsu_req_acc_type     = p8_o_mmu_lsu_req_acc_type;
    assign mmu_i_lsu_ex_hold          = p8_o_mmu_lsu_ex_hold;
    assign p8_i_mmu_lsu_resp_valid    = mmu_o_lsu_resp_valid;
    assign p8_i_mmu_lsu_resp_pa       = mmu_o_lsu_resp_pa;
    assign p8_i_mmu_lsu_resp_fault    = mmu_o_lsu_resp_fault;
    assign p8_i_mmu_lsu_resp_fault_cause = mmu_o_lsu_resp_fault_cause;
    assign p8_i_mmu_lsu_stall         = mmu_o_lsu_stall;

    assign p8_i_ptw_axi_arid          = mmu_o_ptw_axi_arid;
    assign p8_i_ptw_axi_araddr        = mmu_o_ptw_axi_araddr;
    assign p8_i_ptw_axi_arlen         = mmu_o_ptw_axi_arlen;
    assign p8_i_ptw_axi_arsize        = mmu_o_ptw_axi_arsize;
    assign p8_i_ptw_axi_arburst       = mmu_o_ptw_axi_arburst;
    assign p8_i_ptw_axi_arlock        = mmu_o_ptw_axi_arlock;
    assign p8_i_ptw_axi_arcache       = mmu_o_ptw_axi_arcache;
    assign p8_i_ptw_axi_arprot        = mmu_o_ptw_axi_arprot;
    assign p8_i_ptw_axi_arvalid       = mmu_o_ptw_axi_arvalid;
    assign mmu_i_ptw_axi_arready      = p8_o_ptw_axi_arready;
    assign mmu_i_ptw_axi_rid          = p8_o_ptw_axi_rid;
    assign mmu_i_ptw_axi_rdata        = core_to_bus_data(p8_o_ptw_axi_rdata);
    assign mmu_i_ptw_axi_rresp        = p8_o_ptw_axi_rresp;
    assign mmu_i_ptw_axi_rlast        = p8_o_ptw_axi_rlast;
    assign mmu_i_ptw_axi_rvalid       = p8_o_ptw_axi_rvalid;
    assign p8_i_ptw_axi_rready        = mmu_o_ptw_axi_rready;

    assign perf_itlb_hit_o            = mmu_o_perf_itlb_hit;
    assign perf_itlb_miss_o           = mmu_o_perf_itlb_miss;
    assign perf_dtlb_hit_o            = mmu_o_perf_dtlb_hit;
    assign perf_dtlb_miss_o           = mmu_o_perf_dtlb_miss;
    assign perf_stlb_hit_o            = mmu_o_perf_stlb_hit;
    assign perf_stlb_miss_o           = mmu_o_perf_stlb_miss;
    assign perf_ptw_req_o             = mmu_o_perf_ptw_req;
    assign perf_coalesced_fills_o     = mmu_o_perf_coalesced_fills;

    // ========================================================================
    // Submodule Instances
    // ========================================================================
    p8_core_top #(
        .P_NUM_ALU         (P_NUM_ALU),
        .P_XLEN            (XLEN),
        .P_ENABLE_MMU_SV39 (p_mmu_en),
        .P_PA_W            (p_pa_w),
        .P_ENABLE_ZBA      (P_ENABLE_ZBA),
        .P_ENABLE_ZBB      (P_ENABLE_ZBB),
        .P_ENABLE_ZBS      (P_ENABLE_ZBS),
        .P_ENABLE_ZBC      (P_ENABLE_ZBC),
        .P_ENABLE_ZICOND   (P_ENABLE_ZICOND),
        .P_AXI_ID_W        (p_core_axi_id_w),
        .P_AXI_DATA_W      (P_AXI_DATA_W),
        .P_RESET_PC        (p_bootrom_pc)
    ) u_p8_core (
        .clk                        (clk),
        .rst_n                      (rst_n),
        .i_reset_pc                 (p8_i_reset_pc),
        .i_irq_mtip                 (p8_i_irq_mtip),
        .i_irq_msip                 (p8_i_irq_msip),
        .i_irq_meip                 (p8_i_irq_meip),
        .i_irq_seip                 (p8_i_irq_seip),
        .o_m0_axi_arid              (p8_o_m0_axi_arid),
        .o_m0_axi_araddr            (p8_o_m0_axi_araddr),
        .o_m0_axi_arlen             (p8_o_m0_axi_arlen),
        .o_m0_axi_arsize            (p8_o_m0_axi_arsize),
        .o_m0_axi_arburst           (p8_o_m0_axi_arburst),
        .o_m0_axi_arlock            (p8_o_m0_axi_arlock),
        .o_m0_axi_arcache           (p8_o_m0_axi_arcache),
        .o_m0_axi_arprot            (p8_o_m0_axi_arprot),
        .o_m0_axi_arqos             (p8_o_m0_axi_arqos),
        .o_m0_axi_arvalid           (p8_o_m0_axi_arvalid),
        .i_m0_axi_arready           (p8_i_m0_axi_arready),
        .i_m0_axi_rid               (p8_i_m0_axi_rid),
        .i_m0_axi_rdata             (p8_i_m0_axi_rdata),
        .i_m0_axi_rresp             (p8_i_m0_axi_rresp),
        .i_m0_axi_rlast             (p8_i_m0_axi_rlast),
        .i_m0_axi_rvalid            (p8_i_m0_axi_rvalid),
        .o_m0_axi_rready            (p8_o_m0_axi_rready),
        .o_m1_axi_awid              (p8_o_m1_axi_awid),
        .o_m1_axi_awaddr            (p8_o_m1_axi_awaddr),
        .o_m1_axi_awlen             (p8_o_m1_axi_awlen),
        .o_m1_axi_awsize            (p8_o_m1_axi_awsize),
        .o_m1_axi_awburst           (p8_o_m1_axi_awburst),
        .o_m1_axi_awlock            (p8_o_m1_axi_awlock),
        .o_m1_axi_awcache           (p8_o_m1_axi_awcache),
        .o_m1_axi_awprot            (p8_o_m1_axi_awprot),
        .o_m1_axi_awqos             (p8_o_m1_axi_awqos),
        .o_m1_axi_awvalid           (p8_o_m1_axi_awvalid),
        .i_m1_axi_awready           (p8_i_m1_axi_awready),
        .o_m1_axi_wdata             (p8_o_m1_axi_wdata),
        .o_m1_axi_wstrb             (p8_o_m1_axi_wstrb),
        .o_m1_axi_wlast             (p8_o_m1_axi_wlast),
        .o_m1_axi_wvalid            (p8_o_m1_axi_wvalid),
        .i_m1_axi_wready            (p8_i_m1_axi_wready),
        .i_m1_axi_bid               (p8_i_m1_axi_bid),
        .i_m1_axi_bresp             (p8_i_m1_axi_bresp),
        .i_m1_axi_bvalid            (p8_i_m1_axi_bvalid),
        .o_m1_axi_bready            (p8_o_m1_axi_bready),
        .o_m1_axi_arid              (p8_o_m1_axi_arid),
        .o_m1_axi_araddr            (p8_o_m1_axi_araddr),
        .o_m1_axi_arlen             (p8_o_m1_axi_arlen),
        .o_m1_axi_arsize            (p8_o_m1_axi_arsize),
        .o_m1_axi_arburst           (p8_o_m1_axi_arburst),
        .o_m1_axi_arlock            (p8_o_m1_axi_arlock),
        .o_m1_axi_arcache           (p8_o_m1_axi_arcache),
        .o_m1_axi_arprot            (p8_o_m1_axi_arprot),
        .o_m1_axi_arqos             (p8_o_m1_axi_arqos),
        .o_m1_axi_arvalid           (p8_o_m1_axi_arvalid),
        .i_m1_axi_arready           (p8_i_m1_axi_arready),
        .i_m1_axi_rid               (p8_i_m1_axi_rid),
        .i_m1_axi_rdata             (p8_i_m1_axi_rdata),
        .i_m1_axi_rresp             (p8_i_m1_axi_rresp),
        .i_m1_axi_rlast             (p8_i_m1_axi_rlast),
        .i_m1_axi_rvalid            (p8_i_m1_axi_rvalid),
        .o_m1_axi_rready            (p8_o_m1_axi_rready),
        .o_cycle_count              (p8_o_cycle_count),
        .o_instret_count            (p8_o_instret_count),
        .o_commit_count             (p8_o_commit_count),
        .o_commit_valid             (p8_o_commit_valid),
        .o_commit_pc0               (p8_o_commit_pc0),
        .o_commit_pc1               (p8_o_commit_pc1),
        .o_commit_pc2               (p8_o_commit_pc2),
        .i_mtime                    (p8_i_mtime),
        .o_cur_priv                 (p8_o_cur_priv),
        .o_satp                     (p8_o_satp),
        .o_mstatus_mprv             (p8_o_mstatus_mprv),
        .o_mstatus_mpp              (p8_o_mstatus_mpp),
        .o_mstatus_sum              (p8_o_mstatus_sum),
        .o_mstatus_mxr              (p8_o_mstatus_mxr),
        .o_sfence_vma_valid         (p8_o_sfence_vma_valid),
        .o_sfence_vma_vaddr         (p8_o_sfence_vma_vaddr),
        .o_sfence_vma_vaddr_valid   (p8_o_sfence_vma_vaddr_valid),
        .o_sfence_vma_asid          (p8_o_sfence_vma_asid),
        .o_sfence_vma_asid_valid    (p8_o_sfence_vma_asid_valid),
        .i_mmu_sfence_busy          (p8_i_mmu_sfence_busy),
        .o_mmu_ifu_req_valid        (p8_o_mmu_ifu_req_valid),
        .o_mmu_ifu_req_va           (p8_o_mmu_ifu_req_va),
        .i_mmu_ifu_resp_valid       (p8_i_mmu_ifu_resp_valid),
        .i_mmu_ifu_resp_pa          (p8_i_mmu_ifu_resp_pa),
        .i_mmu_ifu_resp_fault       (p8_i_mmu_ifu_resp_fault),
        .i_mmu_ifu_resp_fault_cause (p8_i_mmu_ifu_resp_fault_cause),
        .i_mmu_ifu_stall            (p8_i_mmu_ifu_stall),
        .o_mmu_lsu_req_valid        (p8_o_mmu_lsu_req_valid),
        .o_mmu_lsu_req_va           (p8_o_mmu_lsu_req_va),
        .o_mmu_lsu_req_acc_type     (p8_o_mmu_lsu_req_acc_type),
        .o_mmu_lsu_ex_hold          (p8_o_mmu_lsu_ex_hold),
        .i_mmu_lsu_resp_valid       (p8_i_mmu_lsu_resp_valid),
        .i_mmu_lsu_resp_pa          (p8_i_mmu_lsu_resp_pa),
        .i_mmu_lsu_resp_fault       (p8_i_mmu_lsu_resp_fault),
        .i_mmu_lsu_resp_fault_cause (p8_i_mmu_lsu_resp_fault_cause),
        .i_mmu_lsu_stall            (p8_i_mmu_lsu_stall),
        .i_ptw_axi_arid             (p8_i_ptw_axi_arid),
        .i_ptw_axi_araddr           (p8_i_ptw_axi_araddr),
        .i_ptw_axi_arlen            (p8_i_ptw_axi_arlen),
        .i_ptw_axi_arsize           (p8_i_ptw_axi_arsize),
        .i_ptw_axi_arburst          (p8_i_ptw_axi_arburst),
        .i_ptw_axi_arlock           (p8_i_ptw_axi_arlock),
        .i_ptw_axi_arcache          (p8_i_ptw_axi_arcache),
        .i_ptw_axi_arprot           (p8_i_ptw_axi_arprot),
        .i_ptw_axi_arvalid          (p8_i_ptw_axi_arvalid),
        .o_ptw_axi_arready          (p8_o_ptw_axi_arready),
        .o_ptw_axi_rid              (p8_o_ptw_axi_rid),
        .o_ptw_axi_rdata            (p8_o_ptw_axi_rdata),
        .o_ptw_axi_rresp            (p8_o_ptw_axi_rresp),
        .o_ptw_axi_rlast            (p8_o_ptw_axi_rlast),
        .o_ptw_axi_rvalid           (p8_o_ptw_axi_rvalid),
        .i_ptw_axi_rready           (p8_i_ptw_axi_rready),
        .o_dbg_trap_valid           (p8_o_dbg_trap_valid),
        .o_dbg_mcause               (p8_o_dbg_mcause),
        .o_dbg_mepc                 (p8_o_dbg_mepc),
        .o_dbg_mtval                (p8_o_dbg_mtval),
        .o_dbg_scause               (p8_o_dbg_scause),
        .o_dbg_sepc                 (p8_o_dbg_sepc),
        .o_dbg_stval                (p8_o_dbg_stval)
    );

    generate
        if (p_mmu_en) begin : g_mmu_sv39
            mmu_top #(
                .ENABLE_TLB_COALESCING (ENABLE_TLB_COALESCING),
                .L1_ITLB_ENTRIES       (MMU_L1_ITLB_ENTRIES),
                .L1_DTLB_ENTRIES       (MMU_L1_DTLB_ENTRIES),
                .L2_STLB_SETS          (MMU_L2_STLB_SETS),
                .L2_STLB_WAYS          (MMU_L2_STLB_WAYS),
                .L2_SUPER_ENTRIES      (MMU_L2_SUPER_ENTRIES),
                .AXI_ID_WIDTH          (p_core_axi_id_w),
                .AXI_ADDR_WIDTH        (XLEN),
                .AXI_DATA_WIDTH        (P_AXI_DATA_W),
                .REGISTER_DTLB_RESP    (1'b0)
            ) u_mmu_top (
                .clk                    (clk),
                .rst_n                  (rst_n),
                .cur_priv_i             (mmu_i_cur_priv),
                .satp_i                 (mmu_i_satp),
                .mstatus_mprv_i         (mmu_i_mstatus_mprv),
                .mstatus_mpp_i          (mmu_i_mstatus_mpp),
                .mstatus_sum_i          (mmu_i_mstatus_sum),
                .mstatus_mxr_i          (mmu_i_mstatus_mxr),
                .sfence_valid_i         (mmu_i_sfence_valid),
                .sfence_va_valid_i      (mmu_i_sfence_va_valid),
                .sfence_va_i            (mmu_i_sfence_va),
                .sfence_asid_valid_i    (mmu_i_sfence_asid_valid),
                .sfence_asid_i          (mmu_i_sfence_asid),
                .sfence_busy_o          (mmu_o_sfence_busy),
                .ifu_req_valid_i        (mmu_i_ifu_req_valid),
                .ifu_req_va_i           (mmu_i_ifu_req_va),
                .ifu_resp_valid_o       (mmu_o_ifu_resp_valid),
                .ifu_resp_pa_o          (mmu_o_ifu_resp_pa),
                .ifu_resp_fault_o       (mmu_o_ifu_resp_fault),
                .ifu_resp_fault_cause_o (mmu_o_ifu_resp_fault_cause),
                .ifu_stall_o            (mmu_o_ifu_stall),
                .lsu_req_valid_i        (mmu_i_lsu_req_valid),
                .lsu_req_va_i           (mmu_i_lsu_req_va),
                .lsu_req_acc_type_i     (mmu_i_lsu_req_acc_type),
                .lsu_ex_hold_i          (mmu_i_lsu_ex_hold),
                .lsu_resp_valid_o       (mmu_o_lsu_resp_valid),
                .lsu_resp_pa_o          (mmu_o_lsu_resp_pa),
                .lsu_resp_fault_o       (mmu_o_lsu_resp_fault),
                .lsu_resp_fault_cause_o (mmu_o_lsu_resp_fault_cause),
                .lsu_stall_o            (mmu_o_lsu_stall),
                .m_axi_arid_o           (mmu_o_ptw_axi_arid),
                .m_axi_araddr_o         (mmu_o_ptw_axi_araddr),
                .m_axi_arlen_o          (mmu_o_ptw_axi_arlen),
                .m_axi_arsize_o         (mmu_o_ptw_axi_arsize),
                .m_axi_arburst_o        (mmu_o_ptw_axi_arburst),
                .m_axi_arlock_o         (mmu_o_ptw_axi_arlock),
                .m_axi_arcache_o        (mmu_o_ptw_axi_arcache),
                .m_axi_arprot_o         (mmu_o_ptw_axi_arprot),
                .m_axi_arvalid_o        (mmu_o_ptw_axi_arvalid),
                .m_axi_arready_i        (mmu_i_ptw_axi_arready),
                .m_axi_rid_i            (mmu_i_ptw_axi_rid),
                .m_axi_rdata_i          (mmu_i_ptw_axi_rdata),
                .m_axi_rresp_i          (mmu_i_ptw_axi_rresp),
                .m_axi_rlast_i          (mmu_i_ptw_axi_rlast),
                .m_axi_rvalid_i         (mmu_i_ptw_axi_rvalid),
                .m_axi_rready_o         (mmu_o_ptw_axi_rready),
                .perf_itlb_hit_o        (mmu_o_perf_itlb_hit),
                .perf_itlb_miss_o       (mmu_o_perf_itlb_miss),
                .perf_dtlb_hit_o        (mmu_o_perf_dtlb_hit),
                .perf_dtlb_miss_o       (mmu_o_perf_dtlb_miss),
                .perf_stlb_hit_o        (mmu_o_perf_stlb_hit),
                .perf_stlb_miss_o       (mmu_o_perf_stlb_miss),
                .perf_ptw_req_o         (mmu_o_perf_ptw_req),
                .perf_coalesced_fills_o (mmu_o_perf_coalesced_fills)
            );
        end
        else begin : g_no_mmu_sv39
            logic unused_mmu_inputs;
            assign unused_mmu_inputs = (^mmu_i_cur_priv)
                                     ^ (^mmu_i_satp)
                                     ^ mmu_i_mstatus_mprv
                                     ^ (^mmu_i_mstatus_mpp)
                                     ^ mmu_i_mstatus_sum
                                     ^ mmu_i_mstatus_mxr
                                     ^ mmu_i_sfence_valid
                                     ^ mmu_i_sfence_va_valid
                                     ^ (^mmu_i_sfence_va)
                                     ^ mmu_i_sfence_asid_valid
                                     ^ (^mmu_i_sfence_asid)
                                     ^ mmu_i_ifu_req_valid
                                     ^ (^mmu_i_ifu_req_va)
                                     ^ mmu_i_lsu_req_valid
                                     ^ (^mmu_i_lsu_req_va)
                                     ^ (^mmu_i_lsu_req_acc_type)
                                     ^ mmu_i_lsu_ex_hold
                                     ^ mmu_i_ptw_axi_arready
                                     ^ (^mmu_i_ptw_axi_rid)
                                     ^ (^mmu_i_ptw_axi_rdata)
                                     ^ (^mmu_i_ptw_axi_rresp)
                                     ^ mmu_i_ptw_axi_rlast
                                     ^ mmu_i_ptw_axi_rvalid;

            assign mmu_o_sfence_busy          = 1'b0;
            assign mmu_o_ifu_resp_valid       = 1'b0;
            assign mmu_o_ifu_resp_pa          = 64'd0;
            assign mmu_o_ifu_resp_fault       = 1'b0;
            assign mmu_o_ifu_resp_fault_cause = 4'd0;
            assign mmu_o_ifu_stall            = 1'b0;
            assign mmu_o_lsu_resp_valid       = 1'b0;
            assign mmu_o_lsu_resp_pa          = 64'd0;
            assign mmu_o_lsu_resp_fault       = 1'b0;
            assign mmu_o_lsu_resp_fault_cause = 4'd0;
            assign mmu_o_lsu_stall            = 1'b0;
            assign mmu_o_ptw_axi_arid         = '0;
            assign mmu_o_ptw_axi_araddr       = {XLEN{1'b0}};
            assign mmu_o_ptw_axi_arlen        = 8'd0;
            assign mmu_o_ptw_axi_arsize       = 3'd0;
            assign mmu_o_ptw_axi_arburst      = 2'd0;
            assign mmu_o_ptw_axi_arlock       = 1'b0;
            assign mmu_o_ptw_axi_arcache      = 4'd0;
            assign mmu_o_ptw_axi_arprot       = 3'd0;
            assign mmu_o_ptw_axi_arvalid      = 1'b0;
            assign mmu_o_ptw_axi_rready       = 1'b1;
            assign mmu_o_perf_itlb_hit        = 1'b0;
            assign mmu_o_perf_itlb_miss       = 1'b0;
            assign mmu_o_perf_dtlb_hit        = 1'b0;
            assign mmu_o_perf_dtlb_miss       = 1'b0;
            assign mmu_o_perf_stlb_hit        = 1'b0;
            assign mmu_o_perf_stlb_miss       = 1'b0;
            assign mmu_o_perf_ptw_req         = 1'b0;
            assign mmu_o_perf_coalesced_fills = 1'b0;
        end
    endgenerate

endmodule

`default_nettype wire
