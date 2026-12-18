`default_nettype none

// ============================================================================
// Module: p8_core_top
// Description: Self-contained Alkaid P8 (8-stage, 3-wide superscalar in-order
//              issue / out-of-order completion RV64IMAC) processor core top.
//              - Strictly standalone inside rtl/core/p8/ with ZERO dependency
//                on P5-and-below core RTL files.
//              - Pipeline stages:
//                  IF1/IF2 (p8_if1_if2)
//               -> ID      (p8_decoder_3w + p8_gpr_6r3w + p8_scoreboard)
//               -> IS      (p8_icq_issue)
//               -> EX1     (p8_ex1_cluster)
//                + MULDIV  (p8_mul_div_unit)
//                + CSR/SYS (p8_csr_sys_unit + p8_csr_file)
//                + MEM1/2  (p8_mem1_mem2)
//               -> WB      (p8_commit_wb)
//               -> BRIDGE  (p8_mem_bridge -> M0/M1 64-bit AXI4-Full Masters)
// ============================================================================
module p8_core_top #(
    parameter int                  P_NUM_ALU         = p8_pkg::p_num_alu_def,
    parameter int                  P_XLEN            = p8_pkg::p_xlen,
    parameter bit                  P_ENABLE_MMU_SV39 = 1'b0,
    parameter int                  P_PA_W            = p8_pkg::p_pa_w,
    parameter int                  P_AXI_ID_W        = 4,
    parameter int                  P_AXI_DATA_W      = 64,
    parameter logic [P_XLEN-1:0]   P_RESET_PC        = P_XLEN'(64'h0000_0000_8000_0000),
    parameter int                  P_ENABLE_ZBA      = p8_pkg::p_enable_zba,
    parameter int                  P_ENABLE_ZBB      = p8_pkg::p_enable_zbb,
    parameter int                  P_ENABLE_ZBS      = p8_pkg::p_enable_zbs,
    parameter int                  P_ENABLE_ZBC      = p8_pkg::p_enable_zbc,
    parameter bit P_USE_BOOTH_MUL  = 1'b0,
    parameter int                  P_ENABLE_ZICOND   = p8_pkg::p_enable_zicond,
    parameter bit                  P_ENABLE_COMMIT_PC_OBS = 1'b0,
    parameter bit                  P_ENABLE_LATE_ALU = 1'b0,
    parameter bit                  P_ENABLE_ZMV      = 1'b0,
    parameter int unsigned         P_CORE_W          = 3,
    parameter int unsigned         P_NUM_MEM         = 1,
    parameter bit                  P_ENABLE_SLOW_WB  = 1'b0
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,
    input  wire logic [P_XLEN-1:0]      i_reset_pc,

    // ------------------------------------------------------------------------
    // Interrupt Inputs
    // ------------------------------------------------------------------------
    input  wire logic                   i_irq_mtip,
    input  wire logic                   i_irq_msip,
    input  wire logic                   i_irq_meip,
    input  wire logic                   i_irq_seip,

    // ------------------------------------------------------------------------
    // M0_AXI4-Full 64-Bit Read-Only Instruction Master
    // ------------------------------------------------------------------------
    output logic [P_AXI_ID_W-1:0]  o_m0_axi_arid,
    output logic [P_XLEN-1:0]      o_m0_axi_araddr,
    output logic [7:0]             o_m0_axi_arlen,
    output logic [2:0]             o_m0_axi_arsize,
    output logic [1:0]             o_m0_axi_arburst,
    output logic                   o_m0_axi_arlock,
    output logic [3:0]             o_m0_axi_arcache,
    output logic [2:0]             o_m0_axi_arprot,
    output logic [3:0]             o_m0_axi_arqos,
    output logic                   o_m0_axi_arvalid,
    input  wire logic                   i_m0_axi_arready,

    input  wire logic [P_AXI_ID_W-1:0]  i_m0_axi_rid,
    input  wire logic [P_AXI_DATA_W-1:0] i_m0_axi_rdata,
    input  wire logic [1:0]             i_m0_axi_rresp,
    input  wire logic                   i_m0_axi_rlast,
    input  wire logic                   i_m0_axi_rvalid,
    output logic                   o_m0_axi_rready,

    // ------------------------------------------------------------------------
    // M1_AXI4-Full 64-Bit Read/Write Data Master
    // ------------------------------------------------------------------------
    output logic [P_AXI_ID_W-1:0]  o_m1_axi_awid,
    output logic [P_XLEN-1:0]      o_m1_axi_awaddr,
    output logic [7:0]             o_m1_axi_awlen,
    output logic [2:0]             o_m1_axi_awsize,
    output logic [1:0]             o_m1_axi_awburst,
    output logic                   o_m1_axi_awlock,
    output logic [3:0]             o_m1_axi_awcache,
    output logic [2:0]             o_m1_axi_awprot,
    output logic [3:0]             o_m1_axi_awqos,
    output logic                   o_m1_axi_awvalid,
    input  wire logic                   i_m1_axi_awready,

    output logic [P_AXI_DATA_W-1:0] o_m1_axi_wdata,
    output logic [(P_AXI_DATA_W/8)-1:0] o_m1_axi_wstrb,
    output logic                   o_m1_axi_wlast,
    output logic                   o_m1_axi_wvalid,
    input  wire logic                   i_m1_axi_wready,

    input  wire logic [P_AXI_ID_W-1:0]  i_m1_axi_bid,
    input  wire logic [1:0]             i_m1_axi_bresp,
    input  wire logic                   i_m1_axi_bvalid,
    output logic                   o_m1_axi_bready,

    output logic [P_AXI_ID_W-1:0]  o_m1_axi_arid,
    output logic [P_XLEN-1:0]      o_m1_axi_araddr,
    output logic [7:0]             o_m1_axi_arlen,
    output logic [2:0]             o_m1_axi_arsize,
    output logic [1:0]             o_m1_axi_arburst,
    output logic                   o_m1_axi_arlock,
    output logic [3:0]             o_m1_axi_arcache,
    output logic [2:0]             o_m1_axi_arprot,
    output logic [3:0]             o_m1_axi_arqos,
    output logic                   o_m1_axi_arvalid,
    input  wire logic                   i_m1_axi_arready,

    input  wire logic [P_AXI_ID_W-1:0]  i_m1_axi_rid,
    input  wire logic [P_AXI_DATA_W-1:0] i_m1_axi_rdata,
    input  wire logic [1:0]             i_m1_axi_rresp,
    input  wire logic                   i_m1_axi_rlast,
    input  wire logic                   i_m1_axi_rvalid,
    output logic                   o_m1_axi_rready,

    // ------------------------------------------------------------------------
    // Observability & Performance Counter Outputs
    // ------------------------------------------------------------------------
    output logic [63:0]            o_cycle_count,
    output logic [63:0]            o_instret_count,
    output logic [1:0]             o_commit_count,
    output logic [2:0]             o_commit_valid,
    output logic [P_XLEN-1:0]      o_commit_pc0,
    output logic [P_XLEN-1:0]      o_commit_pc1,
    output logic [P_XLEN-1:0]      o_commit_pc2,

    // ------------------------------------------------------------------------
    // Optional External mtime, Sv39 MMU Hookup & Debug Observability Ports
    // (All new inputs carry safe default tie-offs so standalone p8_tb is unaffected)
    // ------------------------------------------------------------------------
    input  wire logic [63:0]            i_mtime,

    output logic [1:0]             o_cur_priv,
    output logic [P_XLEN-1:0]      o_satp,
    output logic                   o_mstatus_mprv,
    output logic [1:0]             o_mstatus_mpp,
    output logic                   o_mstatus_sum,
    output logic                   o_mstatus_mxr,
    output logic                   o_sfence_vma_valid,
    output logic [P_XLEN-1:0]      o_sfence_vma_vaddr,
    output logic                   o_sfence_vma_vaddr_valid,
    output logic [15:0]            o_sfence_vma_asid,
    output logic                   o_sfence_vma_asid_valid,
    input  wire logic                   i_mmu_sfence_busy,

    output logic                   o_mmu_ifu_req_valid,
    output logic [63:0]            o_mmu_ifu_req_va,
    input  wire logic                   i_mmu_ifu_resp_valid,
    input  wire logic [63:0]            i_mmu_ifu_resp_pa,
    input  wire logic                   i_mmu_ifu_resp_fault,
    input  wire logic [3:0]             i_mmu_ifu_resp_fault_cause,
    input  wire logic                   i_mmu_ifu_stall,

    output logic                   o_mmu_lsu_req_valid,
    output logic [63:0]            o_mmu_lsu_req_va,
    output logic [1:0]             o_mmu_lsu_req_acc_type,
    output logic                   o_mmu_lsu_ex_hold,
    input  wire logic                   i_mmu_lsu_resp_valid,
    input  wire logic [63:0]            i_mmu_lsu_resp_pa,
    input  wire logic                   i_mmu_lsu_resp_fault,
    input  wire logic [3:0]             i_mmu_lsu_resp_fault_cause,
    input  wire logic                   i_mmu_lsu_stall,

    input  wire logic [P_AXI_ID_W-1:0]  i_ptw_axi_arid,
    input  wire logic [P_XLEN-1:0]      i_ptw_axi_araddr,
    input  wire logic [7:0]             i_ptw_axi_arlen,
    input  wire logic [2:0]             i_ptw_axi_arsize,
    input  wire logic [1:0]             i_ptw_axi_arburst,
    input  wire logic                   i_ptw_axi_arlock,
    input  wire logic [3:0]             i_ptw_axi_arcache,
    input  wire logic [2:0]             i_ptw_axi_arprot,
    input  wire logic                   i_ptw_axi_arvalid,
    output logic                   o_ptw_axi_arready,
    output logic [P_AXI_ID_W-1:0]  o_ptw_axi_rid,
    output logic [P_AXI_DATA_W-1:0] o_ptw_axi_rdata,
    output logic [1:0]             o_ptw_axi_rresp,
    output logic                   o_ptw_axi_rlast,
    output logic                   o_ptw_axi_rvalid,
    input  wire logic                   i_ptw_axi_rready,

    output logic                   o_dbg_trap_valid,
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
    localparam int p_fetch_w     = p8_pkg::p_fetch_w;
    localparam int p_issue_w     = P_CORE_W;
    localparam int p_num_agu     = P_NUM_MEM;
    localparam int p_num_wakeup  = ((P_NUM_ALU >= 2) ? 2 : 1) + ((P_NUM_MEM >= 2) ? 2 : 1) + (P_ENABLE_SLOW_WB ? 1 : 0);
    localparam int p_rob_depth   = p8_pkg::p_rob_depth;
    localparam int p_tag_w       = p8_pkg::p_tag_w;
    localparam int p_pc_comp_w   = (P_XLEN == 64) ? 38 : (P_XLEN - 1);
    typedef struct packed {
        logic [p_pc_comp_w-1:0] pc_hi;        // 38b: pc[38:1] (Sv39 canonical sign-extended)
        logic [57:0]            pay;          // 58b FU-union payload:
                                              //   BRU:    {pred_target[38:1] (38b), (is_jalr ? imm[0] : imm[20]), imm[19:1] (19b)}
                                              //   SERIAL: {3'd0, raw_inst[31:0], csr_addr[11:0], csr_op[1:0], csr_use_imm, sys_op[2:0], exc_valid, exc_cause[3:0]}
                                              //   ALU:    {21'd0, z_op[4:0], imm[31:0]}
                                              //   AGU:    {38'd0, amo_op[4:0], amo_f3[2:0], imm[11:0]}
                                              //   MULDIV: {53'd0, clmul_op[1:0], funct3[2:0]}
        logic [3:0]             op_sub;       // 4b: BRU: bru_op; ALU/MD: alu_op; AGU: {1'b0, mem_unsigned, mem_size[1:0]}; SERIAL: {3'd0, is_csr}
        logic [4:0]             rs1;
        logic [4:0]             rs2;
        logic [4:0]             rd;
        logic                   rd_we;
        logic                   flag_a;       // BRU: pred_taken; ALU/MD: is_word_op
        logic                   flag_b;       // ALU: use_imm; BRU/SERIAL: is_rvc
        logic                   is_late_ok;   // [10]
        logic                   is_muldiv;    // [9]
        logic                   is_load;      // [8]
        logic                   is_amo;       // [7]
        logic                   is_store;     // [6]
        logic                   is_agu;       // [5]
        logic                   is_alu;       // [4]
        logic                   is_bru;       // [3]
        logic                   is_serial;    // [2]
        logic                   rs2_unused;   // [1]
        logic                   rs1_unused;   // [0]
    } icq_uop_t;

    localparam int p_uop_w       = $bits(icq_uop_t); // Compact 129b packed uop for u_icq_issue g_compact_uop
    localparam int p_icq_depth   = 16;

    function automatic icq_uop_t f_pack_icq_uop(input p8_pkg::dec_uop_t u);
        icq_uop_t c;
        logic     st_raw;
        logic     serial_v;
        logic     bru_v;
        logic     agu_v;
        logic     alu_v;
        logic     md_v;
        logic     late_v;
        logic [19:0] bru_imm20;
        st_raw   = u.is_store || u.is_amo;
        serial_v = u.exc_valid || u.is_serial || (u.fu == p8_pkg::FU_CSR) || (u.fu == p8_pkg::FU_SYS);
        bru_v    = (!serial_v) && (u.fu == p8_pkg::FU_BRU);
        alu_v    = (!serial_v) && ((u.fu == p8_pkg::FU_ALU) || (u.fu == p8_pkg::FU_NONE));
        agu_v    = (!serial_v) && (u.fu == p8_pkg::FU_LSU);
        md_v     = (!serial_v) && ((u.fu == p8_pkg::FU_MUL) || (u.fu == p8_pkg::FU_DIV));
        late_v   = P_ENABLE_LATE_ALU && (!serial_v) && (
            ((u.fu == p8_pkg::FU_ALU) && (
                (u.alu_op == p8_pkg::ALU_ADD)  || (u.alu_op == p8_pkg::ALU_SUB)  ||
                (u.alu_op == p8_pkg::ALU_SLT)  || (u.alu_op == p8_pkg::ALU_SLTU) ||
                (u.alu_op == p8_pkg::ALU_XOR)  || (u.alu_op == p8_pkg::ALU_OR)   ||
                (u.alu_op == p8_pkg::ALU_AND))) ||
            ((u.fu == p8_pkg::FU_BRU) && (
                (u.bru_op == p8_pkg::BR_BEQ)   || (u.bru_op == p8_pkg::BR_BNE)   ||
                (u.bru_op == p8_pkg::BR_BLT)   || (u.bru_op == p8_pkg::BR_BGE)   ||
                (u.bru_op == p8_pkg::BR_BLTU)  || (u.bru_op == p8_pkg::BR_BGEU)))
        );
        bru_imm20      = (u.bru_op == p8_pkg::BR_JALR) ? {u.imm[0], u.imm[19:1]} : u.imm[20:1];
        c.pc_hi        = u.pc[p_pc_comp_w:1];
        if (bru_v) begin
            c.pay      = {u.pred_target[p_pc_comp_w:1], bru_imm20};
        end
        else if (serial_v) begin
            c.pay      = {3'd0, u.raw_inst, u.csr_addr, u.csr_op, u.csr_use_imm, u.sys_op, u.exc_valid, u.exc_cause};
        end
        else if (agu_v) begin
            c.pay      = {38'd0, u.raw_inst[31:27], u.raw_inst[14:12], u.imm[11:0]};
        end
        else if (md_v) begin
            c.pay      = {53'd0, u.csr_addr[1:0], u.raw_inst[14:12]};
        end
        else begin
            c.pay      = {21'd0, u.csr_addr[4:0], u.imm[31:0]};
        end
        c.op_sub       = bru_v    ? u.bru_op :
                         agu_v    ? {1'b0, u.mem_unsigned, u.mem_size[1:0]} :
                         serial_v ? {3'd0, (u.fu == p8_pkg::FU_CSR)} :
                                    u.alu_op;
        c.rs1          = u.rs1;
        c.rs2          = u.rs2;
        c.rd           = u.rd;
        c.rd_we        = u.rd_we;
        c.flag_a       = bru_v ? u.pred_taken : u.is_word_op;
        c.flag_b       = alu_v ? u.use_imm    : u.is_rvc;
        c.is_late_ok   = late_v;
        c.is_muldiv    = md_v;
        c.is_load      = agu_v && (!st_raw);
        c.is_amo       = agu_v && u.is_amo;
        c.is_store     = agu_v && st_raw;
        c.is_agu       = agu_v;
        c.is_alu       = alu_v;
        c.is_bru       = bru_v;
        c.is_serial    = serial_v;
        c.rs2_unused   = (!u.rs2_re) || (u.rs2 == 5'd0);
        c.rs1_unused   = (!u.rs1_re) || (u.rs1 == 5'd0);
        return c;
    endfunction

    function automatic p8_pkg::dec_uop_t f_unpack_icq_uop(input icq_uop_t c);
        p8_pkg::dec_uop_t u;
        u              = '0;
        u.valid        = 1'b1;
        u.pc           = {{(P_XLEN - p_pc_comp_w - 1){c.pc_hi[p_pc_comp_w-1]}}, c.pc_hi, 1'b0};
        u.raw_inst     = c.pay[54:23];
        u.is_rvc       = c.flag_b;
        u.fu           = c.is_serial ? (c.op_sub[0] ? p8_pkg::FU_CSR : p8_pkg::FU_SYS) :
                         c.is_bru    ? p8_pkg::FU_BRU :
                         c.is_agu    ? p8_pkg::FU_LSU :
                         c.is_muldiv ? p8_pkg::FU_MUL : p8_pkg::FU_ALU;
        u.alu_op       = p8_pkg::alu_op_t'(c.op_sub);
        u.bru_op       = p8_pkg::bru_op_t'(c.op_sub);
        u.is_word_op   = c.flag_a;
        u.is_load      = c.is_load;
        u.is_store     = c.is_store && (!c.is_amo);
        u.is_amo       = c.is_amo;
        u.mem_unsigned = c.op_sub[2];
        u.mem_size     = p8_pkg::mem_size_t'({1'b0, c.op_sub[1:0]});
        u.csr_addr     = c.pay[22:11];
        u.csr_op       = c.pay[10:9];
        u.csr_use_imm  = c.pay[8];
        u.sys_op       = p8_pkg::sys_op_t'(c.pay[7:5]);
        u.is_serial    = c.is_serial;
        u.rs1          = c.rs1;
        u.rs2          = c.rs2;
        u.rd           = c.rd;
        u.rs1_re       = !c.rs1_unused;
        u.rs2_re       = !c.rs2_unused;
        u.rd_we        = c.rd_we;
        u.use_imm      = c.flag_b;
        u.imm          = P_XLEN'(signed'(c.pay[31:0]));
        u.pred_taken   = c.flag_a;
        u.pred_target  = {{(P_XLEN - p_pc_comp_w - 1){c.pay[57]}}, c.pay[57:20], 1'b0};
        u.exc_valid    = c.pay[4];
        u.exc_cause    = c.pay[3:0];
        return u;
    endfunction
    localparam int p_icq_cnt_w   = $clog2(p_icq_depth + 1);
    localparam int p_itcm_addr_w = 17;
    localparam int p_dtcm_addr_w = 16;

    localparam logic [p_tag_w-1:0] p_rob_depth_tag = p_tag_w'(p_rob_depth);
    localparam logic [p_tag_w-1:0] p_rob_last_tag  = p_rob_depth_tag - p_tag_w'(1);
    localparam logic [p_tag_w-1:0] p_rob_last2_tag = p_rob_depth_tag - p_tag_w'(2);

    // ========================================================================
    // Instance-Boundary Signals: IF1/IF2 (u_if1_if2)
    // ========================================================================
    logic                          if_i_redirect_valid;
    logic [P_XLEN-1:0]             if_i_redirect_pc;
    logic                          if_i_fence_i;

    logic                          if_i_btb_upd_valid;
    logic [P_XLEN-1:0]             if_i_btb_upd_pc;
    logic                          if_i_btb_upd_taken;
    logic                          if_i_btb_upd_is_uncond;
    logic [P_XLEN-1:0]             if_i_btb_upd_target;

    logic                          if_o_itlb_req_valid;
    logic [P_XLEN-1:0]             if_o_itlb_req_vaddr;
    logic                          if_i_itlb_req_ready;
    logic                          if_i_itlb_resp_valid;
    logic [P_PA_W-1:0]             if_i_itlb_resp_paddr;
    logic                          if_i_itlb_resp_exc_valid;
    logic [3:0]                    if_i_itlb_resp_exc_cause;

    logic [P_AXI_ID_W-1:0]         if_o_axi_arid;
    logic [P_PA_W-1:0]             if_o_axi_araddr;
    logic [7:0]                    if_o_axi_arlen;
    logic [2:0]                    if_o_axi_arsize;
    logic [1:0]                    if_o_axi_arburst;
    logic                          if_o_axi_arvalid;
    logic                          if_i_axi_arready;
    logic [P_AXI_ID_W-1:0]         if_i_axi_rid;
    logic [63:0]                   if_i_axi_rdata;
    logic [1:0]                    if_i_axi_rresp;
    logic                          if_i_axi_rlast;
    logic                          if_i_axi_rvalid;
    logic                          if_o_axi_rready;

    logic [p_fetch_w-1:0]          if_i_id_ready;
    logic [p_fetch_w-1:0]          if_o_fb_valid;
    logic [p_fetch_w*P_XLEN-1:0]   if_o_fb_pc;
    logic [p_fetch_w*32-1:0]       if_o_fb_inst;
    logic [p_fetch_w-1:0]          if_o_fb_is_rvc;
    logic [p_fetch_w-1:0]          if_o_fb_pred_taken;
    logic [p_fetch_w*P_XLEN-1:0]   if_o_fb_pred_target;
    logic [p_fetch_w-1:0]          if_o_fb_exc_valid;
    logic [p_fetch_w*4-1:0]        if_o_fb_exc_cause;
    logic [p_fetch_w*32-1:0]       if_o_fb_pred_ghr;
    logic [p_fetch_w*12-1:0]       if_o_fb_pred_tage_meta;
    logic [p_fetch_w*3-1:0]        if_o_fb_pred_ras_tos;
    logic                          if_i_btb_upd_is_cond;
    logic                          if_i_btb_upd_is_call;
    logic                          if_i_btb_upd_is_ret;
    logic                          if_i_btb_upd_is_rvc;
    logic                          if_i_btb_upd_mispred;
    logic [31:0]                   if_i_btb_upd_ghr;
    logic [11:0]                   if_i_btb_upd_tage_meta;
    logic [2:0]                    if_i_btb_upd_ras_tos;

    // ========================================================================
    // Instance-Boundary Signals: ID Decoder, GPR, Scoreboard
    // ========================================================================
    p8_pkg::fetch_slot_t           dec_i_slot0;
    p8_pkg::fetch_slot_t           dec_i_slot1;
    p8_pkg::fetch_slot_t           dec_i_slot2;
    p8_pkg::dec_uop_t              dec_o_uop0;
    p8_pkg::dec_uop_t              dec_o_uop1;
    p8_pkg::dec_uop_t              dec_o_uop2;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [2:0]                    dec_o_is_zero_mv;
    logic [2:0]                    dec_o_is_late_alu_ok;
    /* verilator lint_on UNUSEDSIGNAL */

    logic                          gpr_i_we0;
    logic [4:0]                    gpr_i_waddr0;
    logic [P_XLEN-1:0]             gpr_i_wdata0;
    logic                          gpr_i_we1;
    logic [4:0]                    gpr_i_waddr1;
    logic [P_XLEN-1:0]             gpr_i_wdata1;
    logic                          gpr_i_we2;
    logic [4:0]                    gpr_i_waddr2;
    logic [P_XLEN-1:0]             gpr_i_wdata2;
    logic [4:0]                    gpr_i_raddr0;
    logic [4:0]                    gpr_i_raddr1;
    logic [4:0]                    gpr_i_raddr2;
    logic [4:0]                    gpr_i_raddr3;
    logic [4:0]                    gpr_i_raddr4;
    logic [4:0]                    gpr_i_raddr5;
    logic [P_XLEN-1:0]             gpr_o_rdata0;
    logic [P_XLEN-1:0]             gpr_o_rdata1;
    logic [P_XLEN-1:0]             gpr_o_rdata2;
    logic [P_XLEN-1:0]             gpr_o_rdata3;
    logic [P_XLEN-1:0]             gpr_o_rdata4;
    logic [P_XLEN-1:0]             gpr_o_rdata5;

    logic                          sb_i_flush_all;
    logic                          sb_i_br_mispred;
    logic [p_rob_depth-1:0]        sb_i_kill_tag_mask;
    logic [31:1]                   sb_i_surv_busy;
    logic [32*p_tag_w-1:p_tag_w]   sb_i_surv_tag;
    logic [4:0]                    sb_i_rs1_0;
    logic [4:0]                    sb_i_rs2_0;
    logic [4:0]                    sb_i_rs1_1;
    logic [4:0]                    sb_i_rs2_1;
    logic [4:0]                    sb_i_rs1_2;
    logic [4:0]                    sb_i_rs2_2;
    logic                          sb_i_alloc_en;
    logic                          sb_i_alloc_valid0;
    logic                          sb_i_alloc_rd_we0;
    logic [4:0]                    sb_i_alloc_rd0;
    logic [p_tag_w-1:0]            sb_i_alloc_tag0;
    logic                          sb_i_alloc_valid1;
    logic                          sb_i_alloc_rd_we1;
    logic [4:0]                    sb_i_alloc_rd1;
    logic [p_tag_w-1:0]            sb_i_alloc_tag1;
    logic                          sb_i_alloc_valid2;
    logic                          sb_i_alloc_rd_we2;
    logic [4:0]                    sb_i_alloc_rd2;
    logic [p_tag_w-1:0]            sb_i_alloc_tag2;
    logic                          sb_i_wb_valid0;
    logic [4:0]                    sb_i_wb_rd0;
    logic [p_tag_w-1:0]            sb_i_wb_tag0;
    logic                          sb_i_wb_valid1;
    logic [4:0]                    sb_i_wb_rd1;
    logic [p_tag_w-1:0]            sb_i_wb_tag1;
    logic                          sb_i_wb_valid2;
    logic [4:0]                    sb_i_wb_rd2;
    logic [p_tag_w-1:0]            sb_i_wb_tag2;
    logic                          sb_o_rs1_busy0;
    logic [p_tag_w-1:0]            sb_o_rs1_tag0;
    logic                          sb_o_rs2_busy0;
    logic [p_tag_w-1:0]            sb_o_rs2_tag0;
    logic                          sb_o_rs1_busy1;
    logic [p_tag_w-1:0]            sb_o_rs1_tag1;
    logic                          sb_o_rs2_busy1;
    logic [p_tag_w-1:0]            sb_o_rs2_tag1;
    logic                          sb_o_rs1_busy2;
    logic [p_tag_w-1:0]            sb_o_rs1_tag2;
    logic                          sb_o_rs2_busy2;
    logic [p_tag_w-1:0]            sb_o_rs2_tag2;
    logic [2:0]                    sb_o_intra_waw;
    logic [2:0]                    sb_o_rs1_intra;
    logic [2:0]                    sb_o_rs2_intra;
    logic [31:0]                   sb_o_busy_bitmap;

    // ========================================================================
    // Instance-Boundary Signals: ICQ Issue (u_icq_issue)
    // ========================================================================
    logic                          icq_i_flush;
    logic                          icq_i_backend_empty;
    logic [p_issue_w-1:0]          icq_i_enq_valid;
    logic [p_issue_w*p_uop_w-1:0]  icq_i_enq_uop;
    logic [p_issue_w*p_tag_w-1:0]  icq_i_enq_tag;
    logic [p_issue_w-1:0]          icq_i_enq_rs1_rdy;
    logic [p_issue_w-1:0]          icq_i_enq_rs1_from_rob;
    logic [p_issue_w*p_tag_w-1:0]  icq_i_enq_rs1_tag;
    logic [p_issue_w-1:0]          icq_i_enq_rs2_rdy;
    logic [p_issue_w-1:0]          icq_i_enq_rs2_from_rob;
    logic [p_issue_w*p_tag_w-1:0]  icq_i_enq_rs2_tag;
    logic [p_issue_w-1:0]          icq_o_enq_ready;

    logic [p_num_wakeup-1:0]         icq_i_wk_valid;
    logic [p_num_wakeup*p_tag_w-1:0] icq_i_wk_tag;
    logic [2:0]                      icq_i_ret_valid;
    logic [3*p_tag_w-1:0]            icq_i_ret_tag;

    logic [P_NUM_ALU-1:0]          icq_i_alu_ready;
    logic                          icq_i_bru_ready;
    logic [p_num_agu-1:0]          icq_i_agu_ready;
    logic                          icq_i_sbuf_ready;
    logic                          icq_i_muldiv_ready;
    logic                          icq_i_csrsys_ready;

    logic [p_issue_w-1:0]          icq_o_iss_valid;
    logic [p_issue_w*p_uop_w-1:0]  icq_o_iss_uop;
    logic [p_issue_w*p_tag_w-1:0]  icq_o_iss_tag;
    logic [p_issue_w*p_tag_w-1:0]  icq_o_iss_rs1_tag;
    logic [p_issue_w*p_tag_w-1:0]  icq_o_iss_rs2_tag;
    logic [p_issue_w-1:0]          icq_o_iss_rs1_from_rob;
    logic [p_issue_w-1:0]          icq_o_iss_rs2_from_rob;
    logic                          icq_i_ex1_wk0_valid;
    logic [p_tag_w-1:0]            icq_i_ex1_wk0_tag;
    logic                          icq_i_ex1_wk1_valid;
    logic [p_tag_w-1:0]            icq_i_ex1_wk1_tag;
    logic                          icq_i_ex1_wk2_valid;
    logic [p_tag_w-1:0]            icq_i_ex1_wk2_tag;
    logic [p_tag_w-1:0]            icq_o_head_tag;
    logic [p_issue_w*3-1:0]        icq_o_iss_rs1_ex1_byp;
    logic [p_issue_w*3-1:0]        icq_o_iss_rs2_ex1_byp;
    logic [1:0]                    icq_o_iss_count;

    logic [P_NUM_ALU-1:0]          icq_o_alu_valid;
    logic [P_NUM_ALU*2-1:0]        icq_o_alu_slot;
    logic                          icq_o_bru_valid;
    logic [1:0]                    icq_o_bru_slot;
    logic [p_num_agu-1:0]          icq_o_agu_valid;
    logic [p_num_agu*2-1:0]        icq_o_agu_slot;
    logic                          icq_o_muldiv_valid;
    logic [1:0]                    icq_o_muldiv_slot;
    logic                          icq_o_csrsys_valid;

    logic                          icq_i_early_wk0_valid;
    logic [p_tag_w-1:0]            icq_i_early_wk0_tag;
    logic                          icq_i_early_wk1_valid;
    logic [p_tag_w-1:0]            icq_i_early_wk1_tag;
    logic                          icq_i_late_alu_ready;
    logic                          icq_i_late_bru_ready;
    logic                          icq_o_late_valid;
    logic [1:0]                    icq_o_late_slot;
    logic                          icq_o_late_use_ld0_a;
    logic                          icq_o_late_use_ld0_b;
    logic                          icq_o_late_use_ld1_a;
    logic                          icq_o_late_use_ld1_b;

    logic [p_icq_cnt_w-1:0]        icq_o_count;
    logic [p_icq_cnt_w-1:0]        icq_o_free_slots;
    logic                          icq_o_empty;
    logic                          icq_o_full;

    // ========================================================================
    // Instance-Boundary Signals: EX1 Cluster (u_ex1_cluster)
    // ========================================================================
    logic                          ex1_i_flush;

    logic                          ex1_i_alu0_valid;
    logic [p_tag_w-1:0]            ex1_i_alu0_tag;
    logic [4:0]                    ex1_i_alu0_rd;
    logic                          ex1_i_alu0_rd_we;
    logic [3:0]                    ex1_i_alu0_op;
    logic [4:0]                    ex1_i_alu0_z_op;
    logic                          ex1_i_alu0_is_word_op;
    logic [P_XLEN-1:0]             ex1_i_alu0_op_a;
    logic [P_XLEN-1:0]             ex1_i_alu0_op_b;

    logic                          ex1_i_bru_valid;
    logic [p_tag_w-1:0]            ex1_i_bru_tag;
    logic [4:0]                    ex1_i_bru_rd;
    logic                          ex1_i_bru_rd_we;
    logic [3:0]                    ex1_i_bru_op;
    logic                          ex1_i_bru_is_rvc;
    logic [P_XLEN-1:0]             ex1_i_bru_pc;
    logic [P_XLEN-1:0]             ex1_i_bru_rs1_data;
    logic [P_XLEN-1:0]             ex1_i_bru_rs2_data;
    logic [P_XLEN-1:0]             ex1_i_bru_imm;
    logic                          ex1_i_bru_pred_taken;
    logic [P_XLEN-1:0]             ex1_i_bru_pred_target;

    logic                          ex1_i_alu1_valid;
    logic [p_tag_w-1:0]            ex1_i_alu1_tag;
    logic [4:0]                    ex1_i_alu1_rd;
    logic                          ex1_i_alu1_rd_we;
    logic [3:0]                    ex1_i_alu1_op;
    logic [4:0]                    ex1_i_alu1_z_op;
    logic                          ex1_i_alu1_is_word_op;
    logic [P_XLEN-1:0]             ex1_i_alu1_op_a;
    logic [P_XLEN-1:0]             ex1_i_alu1_op_b;

    logic                          ex1_i_alu2_valid;
    logic [p_tag_w-1:0]            ex1_i_alu2_tag;
    logic [4:0]                    ex1_i_alu2_rd;
    logic                          ex1_i_alu2_rd_we;
    logic [3:0]                    ex1_i_alu2_op;
    logic [4:0]                    ex1_i_alu2_z_op;
    logic                          ex1_i_alu2_is_word_op;
    logic [P_XLEN-1:0]             ex1_i_alu2_op_a;
    logic [P_XLEN-1:0]             ex1_i_alu2_op_b;

    logic                          ex1_i_agu0_valid;
    logic [p_tag_w-1:0]            ex1_i_agu0_tag;
    logic                          ex1_i_agu0_is_store;
    logic [2:0]                    ex1_i_agu0_mem_size;
    logic [P_XLEN-1:0]             ex1_i_agu0_base;
    logic [P_XLEN-1:0]             ex1_i_agu0_imm;

    logic                          ex1_i_agu1_valid;
    logic [p_tag_w-1:0]            ex1_i_agu1_tag;
    logic                          ex1_i_agu1_is_store;
    logic [2:0]                    ex1_i_agu1_mem_size;
    logic [P_XLEN-1:0]             ex1_i_agu1_base;
    logic [P_XLEN-1:0]             ex1_i_agu1_imm;

    p8_pkg::wakeup_pkt_t           ex1_o_ex1_wakeup0;
    p8_pkg::wakeup_pkt_t           ex1_o_ex1_wakeup1;
    p8_pkg::wakeup_pkt_t           ex1_o_ex1_wakeup2;
    p8_pkg::wakeup_pkt_t           ex1_o_bru_wakeup;
    p8_pkg::wb_pkt_t               ex1_o_ex1_wb0;
    p8_pkg::wb_pkt_t               ex1_o_ex1_wb1;
    p8_pkg::wb_pkt_t               ex1_o_ex1_wb2;
    p8_pkg::wb_pkt_t               ex1_o_bru_wb;

    logic                          ex1_o_bru_taken;
    logic                          ex1_o_bru_mispred;
    logic [P_XLEN-1:0]             ex1_o_bru_redirect_pc;
    logic                          ex1_o_btb_upd_valid;
    logic [P_XLEN-1:0]             ex1_o_btb_upd_pc;
    logic                          ex1_o_btb_upd_taken;
    logic [P_XLEN-1:0]             ex1_o_btb_upd_target;
    logic                          ex1_o_btb_upd_is_cond;
    logic                          ex1_o_btb_upd_is_jal;
    logic                          ex1_o_btb_upd_is_jalr;
    logic                          ex1_o_btb_upd_mispred;

    logic                          ex1_o_agu0_valid;
    logic [p_tag_w-1:0]            ex1_o_agu0_tag;
    logic [P_XLEN-1:0]             ex1_o_agu0_va;
    logic                          ex1_o_agu0_exc_valid;
    logic [3:0]                    ex1_o_agu0_exc_cause;

    logic                          ex1_o_agu1_valid;
    logic [p_tag_w-1:0]            ex1_o_agu1_tag;
    logic [P_XLEN-1:0]             ex1_o_agu1_va;
    logic                          ex1_o_agu1_exc_valid;
    logic [3:0]                    ex1_o_agu1_exc_cause;
    logic                          ex1_o_agu1_bank_replay;

    // ========================================================================
    // Instance-Boundary Signals: Late-ALU / Late-BRU (u_ex2_late_alu)
    // ========================================================================
    logic                          late_alu_i_flush;
    logic                          late_alu_i_valid;
    logic                          late_alu_i_cancel;
    logic [p_tag_w-1:0]            late_alu_i_tag;
    logic [4:0]                    late_alu_i_rd;
    logic                          late_alu_i_rd_we;
    logic [3:0]                    late_alu_i_op;
    logic                          late_alu_i_is_word_op;
    logic [P_XLEN-1:0]             late_alu_i_op_a;
    logic [P_XLEN-1:0]             late_alu_i_op_b;
    logic                          late_alu_i_use_ld0_a;
    logic                          late_alu_i_use_ld0_b;
    logic                          late_alu_i_use_ld1_a;
    logic                          late_alu_i_use_ld1_b;
    logic [P_XLEN-1:0]             late_alu_i_ld0_data;
    logic [P_XLEN-1:0]             late_alu_i_ld1_data;
    logic                          late_alu_i_is_branch;
    logic [3:0]                    late_alu_i_bru_op;
    logic                          late_alu_i_pred_taken;
    p8_pkg::wb_pkt_t               late_alu_o_wb;
    p8_pkg::wakeup_pkt_t           late_alu_o_wakeup;
    logic                          late_alu_o_br_valid;
    logic                          late_alu_o_br_taken;
    logic                          late_alu_o_br_mispred;

    // ========================================================================
    // Instance-Boundary Signals: MUL/DIV (u_mul_div_unit)
    // ========================================================================
    logic                          muldiv_i_flush;
    logic                          muldiv_i_valid;
    logic [2:0]                    muldiv_i_funct3;
    logic                          muldiv_i_is_clmul;
    logic [1:0]                    muldiv_i_clmul_op;
    logic                          muldiv_i_is_word_op;
    logic [p_tag_w-1:0]            muldiv_i_tag;
    logic [4:0]                    muldiv_i_rd;
    logic                          muldiv_i_rd_we;
    logic [P_XLEN-1:0]             muldiv_i_rs1_data;
    logic [P_XLEN-1:0]             muldiv_i_rs2_data;
    logic                          muldiv_o_ready;
    logic                          iss_md_valid_q;
    logic [2:0]                    iss_md_funct3_q;
    logic                          iss_md_is_clmul_q;
    logic                          muldiv_o_busy;
    logic                          muldiv_i_wb_ready;
    p8_pkg::wb_pkt_t               muldiv_o_wb_pkt;
    logic                          muldiv_o_wk_valid;
    logic [p_tag_w-1:0]            muldiv_o_wk_tag;
    logic [P_XLEN-1:0]             muldiv_o_wk_data;

    // ========================================================================
    // Instance-Boundary Signals: CSR/SYS Unit & Standalone CSR File
    // ========================================================================
    logic                          csrsys_i_flush;
    logic                          csrsys_o_ready;
    logic                          csrsys_o_busy;
    logic                          csrsys_i_valid;
    p8_pkg::dec_uop_t              csrsys_i_uop;
    logic [p_tag_w-1:0]            csrsys_i_tag;
    logic [P_XLEN-1:0]             csrsys_i_rs1_data;
    logic [P_XLEN-1:0]             csrsys_i_rs2_data;
    logic [11:0]                   csrsys_o_csr_raddr;
    logic [5:0]                    csrsys_o_csr_rsel;
    logic [P_XLEN-1:0]             csrsys_i_csr_rdata;
    logic                          csrsys_o_csr_we;
    logic [11:0]                   csrsys_o_csr_waddr;
    logic [P_XLEN-1:0]             csrsys_o_csr_wdata;
    logic [1:0]                    csrsys_i_cur_priv;
    logic                          csrsys_i_mstatus_tvm;
    logic                          csrsys_i_mstatus_tw;
    logic                          csrsys_i_mstatus_tsr;
    logic [2:0]                    csrsys_i_mcounteren;
    logic [2:0]                    csrsys_i_scounteren;
    logic                          csrsys_i_csr_seip_sw;
    logic                          csrsys_o_csr_irq_hold;
    logic                          csrsys_o_fence;
    logic                          csrsys_o_fence_i;
    logic                          csrsys_o_satp_flush;
    logic                          csrsys_o_sfence_vma_valid;
    logic [P_XLEN-1:0]             csrsys_o_sfence_vma_vaddr;
    logic                          csrsys_o_sfence_vma_vaddr_valid;
    logic [15:0]                   csrsys_o_sfence_vma_asid;
    logic                          csrsys_o_sfence_vma_asid_valid;
    logic                          csrsys_o_sys_ecall;
    logic                          csrsys_o_sys_ebreak;
    logic                          csrsys_o_sys_mret;
    logic                          csrsys_o_sys_sret;
    logic [P_XLEN-1:0]             csrsys_o_sys_pc;
    logic                          csrsys_o_sys_is_rvc;
    p8_pkg::wb_pkt_t               csrsys_o_wb;
    logic                          csrsys_i_wb_ready;

    logic [11:0]                   csr_i_csr_raddr;
    logic [5:0]                    csr_i_csr_rsel;
    logic [P_XLEN-1:0]             csr_o_csr_rdata;
    logic                          csr_i_csr_we;
    logic [11:0]                   csr_i_csr_waddr;
    logic [P_XLEN-1:0]             csr_i_csr_wdata;
    logic [1:0]                    csr_o_cur_priv;
    logic                          csr_o_mstatus_tvm;
    logic                          csr_o_mstatus_tw;
    logic                          csr_o_mstatus_tsr;
    logic                          csr_o_mstatus_mprv;
    logic [1:0]                    csr_o_mstatus_mpp;
    logic                          csr_o_mstatus_sum;
    logic                          csr_o_mstatus_mxr;
    logic [63:0]                   csr_i_mtime;
    logic [P_XLEN-1:0]             csr_o_dbg_mcause;
    logic [P_XLEN-1:0]             csr_o_dbg_mepc;
    logic [P_XLEN-1:0]             csr_o_dbg_mtval;
    logic [P_XLEN-1:0]             csr_o_dbg_scause;
    logic [P_XLEN-1:0]             csr_o_dbg_sepc;
    logic [P_XLEN-1:0]             csr_o_dbg_stval;
    logic [2:0]                    csr_o_mcounteren;
    logic [2:0]                    csr_o_scounteren;
    logic                          csr_o_csr_seip_sw;
    logic [P_XLEN-1:0]             csr_o_satp;
    logic                          csr_i_irq_mtip;
    logic                          csr_i_irq_msip;
    logic                          csr_i_irq_meip;
    logic                          csr_i_irq_seip;
    logic                          csr_o_irq_valid;
    logic [3:0]                    csr_o_irq_cause;
    logic                          csr_i_trap_valid;
    logic [P_XLEN-1:0]             csr_i_trap_pc;
    logic [P_XLEN-1:0]             csr_i_trap_cause;
    logic [P_XLEN-1:0]             csr_i_trap_tval;
    logic [P_XLEN-1:0]             csr_o_trap_pc;
    logic                          csr_i_sys_mret;
    logic                          csr_i_sys_sret;
    logic [P_XLEN-1:0]             csr_o_mret_pc;
    logic [P_XLEN-1:0]             csr_o_sret_pc;
    logic [1:0]                    csr_i_commit_count;
    logic [63:0]                   csr_o_cycle_count;
    logic [63:0]                   csr_o_instret_count;

    // ========================================================================
    // Instance-Boundary Signals: MEM1/MEM2 (u_mem1_mem2)
    // ========================================================================
    logic                          mem_i_flush;
    logic                          mem_i_invalidate_all;
    logic                          mem_i_m1_p0_valid;
    logic                          mem_i_m1_p0_is_load;
    logic                          mem_i_m1_p0_is_store;
    logic [P_XLEN-1:0]             mem_i_m1_p0_va;
    logic [P_XLEN-1:0]             mem_i_m1_p0_st_data;
    logic [2:0]                    mem_i_m1_p0_mem_size;
    logic                          mem_i_m1_p0_mem_unsigned;
    logic [4:0]                    mem_i_m1_p0_rd;
    logic                          mem_i_m1_p0_rd_we;
    logic [p_tag_w-1:0]            mem_i_m1_p0_tag;

    logic                          mem_i_m1_p1_valid;
    logic                          mem_i_m1_p1_is_load;
    logic                          mem_i_m1_p1_is_store;
    logic [P_XLEN-1:0]             mem_i_m1_p1_va;
    logic [P_XLEN-1:0]             mem_i_m1_p1_st_data;
    logic [2:0]                    mem_i_m1_p1_mem_size;
    logic                          mem_i_m1_p1_mem_unsigned;
    logic [4:0]                    mem_i_m1_p1_rd;
    logic                          mem_i_m1_p1_rd_we;
    logic [p_tag_w-1:0]            mem_i_m1_p1_tag;

    logic                          mem_o_dtlb0_valid;
    logic [P_XLEN-1:0]             mem_o_dtlb0_va;
    logic                          mem_o_dtlb0_is_store;
    logic                          mem_i_dtlb0_hit;
    logic [P_PA_W-1:0]             mem_i_dtlb0_pa;
    logic                          mem_i_dtlb0_fault;
    logic [3:0]                    mem_i_dtlb0_exc_cause;

    logic                          mem_o_dtlb1_valid;
    logic [P_XLEN-1:0]             mem_o_dtlb1_va;
    logic                          mem_o_dtlb1_is_store;
    logic                          mem_i_dtlb1_hit;
    logic [P_PA_W-1:0]             mem_i_dtlb1_pa;
    logic                          mem_i_dtlb1_fault;
    logic [3:0]                    mem_i_dtlb1_exc_cause;

    logic                          mem_i_commit0_valid;
    logic [p_tag_w-1:0]            mem_i_commit0_id;
    logic                          mem_i_commit1_valid;
    logic [p_tag_w-1:0]            mem_i_commit1_id;
    logic                          mem_i_commit2_valid;
    logic [p_tag_w-1:0]            mem_i_commit2_id;

    logic                          mem_o_wakeup0_valid;
    logic [p_tag_w-1:0]            mem_o_wakeup0_tag;
    logic [4:0]                    mem_o_wakeup0_rd;
    logic [P_XLEN-1:0]             mem_o_wakeup0_data;
    logic                          mem_o_wb0_valid;
    logic [p_tag_w-1:0]            mem_o_wb0_tag;
    logic [4:0]                    mem_o_wb0_rd;
    logic                          mem_o_wb0_rd_we;
    logic [P_XLEN-1:0]             mem_o_wb0_data;
    logic                          mem_o_wb0_exc_valid;
    logic [3:0]                    mem_o_wb0_exc_cause;
    logic [P_XLEN-1:0]             mem_o_wb0_tval;
    logic                          mem_o_replay0_valid;
    logic [p_tag_w-1:0]            mem_o_replay0_tag;

    logic                          mem_o_wakeup1_valid;
    logic [p_tag_w-1:0]            mem_o_wakeup1_tag;
    logic [4:0]                    mem_o_wakeup1_rd;
    logic [P_XLEN-1:0]             mem_o_wakeup1_data;
    logic                          mem_o_wb1_valid;
    logic [p_tag_w-1:0]            mem_o_wb1_tag;
    logic [4:0]                    mem_o_wb1_rd;
    logic                          mem_o_wb1_rd_we;
    logic [P_XLEN-1:0]             mem_o_wb1_data;
    logic                          mem_o_wb1_exc_valid;
    logic [3:0]                    mem_o_wb1_exc_cause;
    logic [P_XLEN-1:0]             mem_o_wb1_tval;
    logic                          mem_o_replay1_valid;
    logic [p_tag_w-1:0]            mem_o_replay1_tag;

    logic                          mem_o_async_wakeup_valid;
    logic [p_tag_w-1:0]            mem_o_async_wakeup_tag;
    logic [4:0]                    mem_o_async_wakeup_rd;
    logic [P_XLEN-1:0]             mem_o_async_wakeup_data;
    logic                          mem_o_async_wb_valid;
    logic [p_tag_w-1:0]            mem_o_async_wb_tag;
    logic [4:0]                    mem_o_async_wb_rd;
    logic                          mem_o_async_wb_rd_we;
    logic [P_XLEN-1:0]             mem_o_async_wb_data;
    logic                          mem_o_async_wb_exc_valid;
    logic [3:0]                    mem_o_async_wb_exc_cause;

    logic                          mem_o_mshr_axi_arvalid;
    logic                          mem_i_mshr_axi_arready;
    logic [P_AXI_ID_W-1:0]         mem_o_mshr_axi_arid;
    logic [P_PA_W-1:0]             mem_o_mshr_axi_araddr;
    logic [7:0]                    mem_o_mshr_axi_arlen;
    logic [2:0]                    mem_o_mshr_axi_arsize;
    logic [1:0]                    mem_o_mshr_axi_arburst;
    logic                          mem_i_mshr_axi_rvalid;
    logic                          mem_o_mshr_axi_rready;
    logic [P_AXI_ID_W-1:0]         mem_i_mshr_axi_rid;
    logic [63:0]                   mem_i_mshr_axi_rdata;
    logic [1:0]                    mem_i_mshr_axi_rresp;
    logic                          mem_i_mshr_axi_rlast;

    logic                          mem_o_mmio_axi_arvalid;
    logic                          mem_i_mmio_axi_arready;
    logic [P_AXI_ID_W-1:0]         mem_o_mmio_axi_arid;
    logic [P_PA_W-1:0]             mem_o_mmio_axi_araddr;
    logic [7:0]                    mem_o_mmio_axi_arlen;
    logic [2:0]                    mem_o_mmio_axi_arsize;
    logic [1:0]                    mem_o_mmio_axi_arburst;
    logic                          mem_i_mmio_axi_rvalid;
    logic                          mem_o_mmio_axi_rready;
    logic [P_AXI_ID_W-1:0]         mem_i_mmio_axi_rid;
    logic [63:0]                   mem_i_mmio_axi_rdata;
    logic [1:0]                    mem_i_mmio_axi_rresp;
    logic                          mem_i_mmio_axi_rlast;

    logic                          mem_o_axi_awvalid;
    logic                          mem_i_axi_awready;
    logic [P_AXI_ID_W-1:0]         mem_o_axi_awid;
    logic [P_PA_W-1:0]             mem_o_axi_awaddr;
    logic [7:0]                    mem_o_axi_awlen;
    logic [2:0]                    mem_o_axi_awsize;
    logic [1:0]                    mem_o_axi_awburst;
    logic                          mem_o_axi_wvalid;
    logic                          mem_i_axi_wready;
    logic [63:0]                   mem_o_axi_wdata;
    logic [7:0]                    mem_o_axi_wstrb;
    logic                          mem_o_axi_wlast;
    logic                          mem_i_axi_bvalid;
    logic                          mem_o_axi_bready;
    logic [P_AXI_ID_W-1:0]         mem_i_axi_bid;
    logic [1:0]                    mem_i_axi_bresp;

    logic                          mem_o_sbuf_full;
    logic                          mem_o_sbuf_empty;
    logic                          mem_o_st_replay_pend;
    logic                          mem_o_mshr_full;
    logic                          mem_o_mshr_busy;
    logic                          mem_o_mmio_busy;
    logic                          unused_mem_early_wk0_v;
    logic [p_tag_w-1:0]            unused_mem_early_wk0_tag;
    logic [4:0]                    unused_mem_early_wk0_rd;
    logic                          unused_mem_early_wk1_v;
    logic [p_tag_w-1:0]            unused_mem_early_wk1_tag;
    logic [4:0]                    unused_mem_early_wk1_rd;
    logic                          mem_o_snoop_st_valid;
    logic [P_PA_W-1:0]             mem_o_snoop_st_paddr;

    // ========================================================================
    // Instance-Boundary Signals: Commit / WB Ring (u_commit_wb)
    // ========================================================================
    logic                          wb_i_alloc0_valid;
    logic [P_XLEN-1:0]             wb_i_alloc0_pc;
    logic                          wb_i_alloc0_is_rvc;
    logic [4:0]                    wb_i_alloc0_rd;
    logic                          wb_i_alloc0_rd_we;
    logic                          wb_i_alloc0_is_store;
    logic                          wb_i_alloc0_is_serial;
    logic                          wb_i_alloc0_exc_valid;
    logic [3:0]                    wb_i_alloc0_exc_cause;
    logic [P_XLEN-1:0]             wb_i_alloc0_tval;

    logic                          wb_i_alloc1_valid;
    logic [P_XLEN-1:0]             wb_i_alloc1_pc;
    logic                          wb_i_alloc1_is_rvc;
    logic [4:0]                    wb_i_alloc1_rd;
    logic                          wb_i_alloc1_rd_we;
    logic                          wb_i_alloc1_is_store;
    logic                          wb_i_alloc1_is_serial;
    logic                          wb_i_alloc1_exc_valid;
    logic [3:0]                    wb_i_alloc1_exc_cause;
    logic [P_XLEN-1:0]             wb_i_alloc1_tval;

    logic                          wb_i_alloc2_valid;
    logic [P_XLEN-1:0]             wb_i_alloc2_pc;
    logic                          wb_i_alloc2_is_rvc;
    logic [4:0]                    wb_i_alloc2_rd;
    logic                          wb_i_alloc2_rd_we;
    logic                          wb_i_alloc2_is_store;
    logic                          wb_i_alloc2_is_serial;
    logic                          wb_i_alloc2_exc_valid;
    logic [3:0]                    wb_i_alloc2_exc_cause;
    logic [P_XLEN-1:0]             wb_i_alloc2_tval;
    logic                          wb_i_alloc_done0;
    logic [P_XLEN-1:0]             wb_i_alloc_data0;
    logic                          wb_i_alloc_done1;
    logic [P_XLEN-1:0]             wb_i_alloc_data1;
    logic                          wb_i_alloc_done2;
    logic [P_XLEN-1:0]             wb_i_alloc_data2;

    logic                          wb_o_alloc0_ready;
    logic                          wb_o_alloc1_ready;
    logic                          wb_o_alloc2_ready;
    logic [p_tag_w-1:0]            wb_o_alloc0_id;
    logic [p_tag_w-1:0]            wb_o_alloc1_id;
    logic [p_tag_w-1:0]            wb_o_alloc2_id;

    logic                          wb_i_wb_alu0_valid;
    logic [p_tag_w-1:0]            wb_i_wb_alu0_tag;
    logic [4:0]                    wb_i_wb_alu0_rd;
    logic                          wb_i_wb_alu0_rd_we;
    logic [P_XLEN-1:0]             wb_i_wb_alu0_data;
    logic                          wb_i_wb_alu0_exc_valid;
    logic [3:0]                    wb_i_wb_alu0_exc_cause;
    logic [P_XLEN-1:0]             wb_i_wb_alu0_tval;
    logic                          wb_o_wb_alu0_ready;

    logic                          wb_i_wb_alu1_valid;
    logic [p_tag_w-1:0]            wb_i_wb_alu1_tag;
    logic [4:0]                    wb_i_wb_alu1_rd;
    logic                          wb_i_wb_alu1_rd_we;
    logic [P_XLEN-1:0]             wb_i_wb_alu1_data;
    logic                          wb_i_wb_alu1_exc_valid;
    logic [3:0]                    wb_i_wb_alu1_exc_cause;
    logic [P_XLEN-1:0]             wb_i_wb_alu1_tval;
    logic                          wb_o_wb_alu1_ready;

    logic                          wb_i_wb_mem0_valid;
    logic [p_tag_w-1:0]            wb_i_wb_mem0_tag;
    logic [4:0]                    wb_i_wb_mem0_rd;
    logic                          wb_i_wb_mem0_rd_we;
    logic [P_XLEN-1:0]             wb_i_wb_mem0_data;
    logic                          wb_i_wb_mem0_exc_valid;
    logic [3:0]                    wb_i_wb_mem0_exc_cause;
    logic [P_XLEN-1:0]             wb_i_wb_mem0_tval;
    logic                          wb_o_wb_mem0_ready;

    logic                          wb_i_wb_mem1_valid;
    logic [p_tag_w-1:0]            wb_i_wb_mem1_tag;
    logic [4:0]                    wb_i_wb_mem1_rd;
    logic                          wb_i_wb_mem1_rd_we;
    logic [P_XLEN-1:0]             wb_i_wb_mem1_data;
    logic                          wb_i_wb_mem1_exc_valid;
    logic [3:0]                    wb_i_wb_mem1_exc_cause;
    logic [P_XLEN-1:0]             wb_i_wb_mem1_tval;
    logic                          wb_o_wb_mem1_ready;

    logic                          wb_i_wb_slow_valid;
    logic [p_tag_w-1:0]            wb_i_wb_slow_tag;
    logic [4:0]                    wb_i_wb_slow_rd;
    logic                          wb_i_wb_slow_rd_we;
    logic [P_XLEN-1:0]             wb_i_wb_slow_data;
    logic                          wb_i_wb_slow_exc_valid;
    logic [3:0]                    wb_i_wb_slow_exc_cause;
    logic [P_XLEN-1:0]             wb_i_wb_slow_tval;
    logic                          wb_o_wb_slow_ready;
    logic                          wb_i_wb_bru_done_valid;
    logic [p_tag_w-1:0]            wb_i_wb_bru_done_tag;

    logic                          wb_i_br_mispred;
    logic [p_tag_w-1:0]            wb_i_br_tag;
    logic                          wb_i_irq_valid;
    logic [3:0]                    wb_i_irq_cause;
    logic                          wb_i_irq_hold;

    logic                          wb_o_gpr_we0;
    logic [4:0]                    wb_o_gpr_waddr0;
    logic [P_XLEN-1:0]             wb_o_gpr_wdata0;
    logic                          wb_o_gpr_we1;
    logic [4:0]                    wb_o_gpr_waddr1;
    logic [P_XLEN-1:0]             wb_o_gpr_wdata1;
    logic                          wb_o_gpr_we2;
    logic [4:0]                    wb_o_gpr_waddr2;
    logic [P_XLEN-1:0]             wb_o_gpr_wdata2;

    logic                          wb_o_sb_rel_valid0;
    logic [p_tag_w-1:0]            wb_o_sb_rel_tag0;
    logic [4:0]                    wb_o_sb_rel_rd0;
    logic                          wb_o_sb_rel_valid1;
    logic [p_tag_w-1:0]            wb_o_sb_rel_tag1;
    logic [4:0]                    wb_o_sb_rel_rd1;
    logic                          wb_o_sb_rel_valid2;
    logic [p_tag_w-1:0]            wb_o_sb_rel_tag2;
    logic [4:0]                    wb_o_sb_rel_rd2;

    logic                          wb_o_trap_valid;
    logic [P_XLEN-1:0]             wb_o_trap_pc;
    logic [P_XLEN-1:0]             wb_o_trap_cause;
    logic [P_XLEN-1:0]             wb_o_trap_tval;
    logic                          wb_o_trap_is_rvc;
    logic                          wb_o_full_flush;

    logic                          wb_o_sbuf_commit_valid;
    logic [p_tag_w-1:0]            wb_o_sbuf_commit_id;
    logic                          wb_o_sbuf_commit1_valid;
    logic [p_tag_w-1:0]            wb_o_sbuf_commit1_id;
    logic                          wb_o_sbuf_commit2_valid;
    logic [p_tag_w-1:0]            wb_o_sbuf_commit2_id;
    logic                          wb_o_sbuf_abort_all;
    logic                          wb_o_sbuf_abort_younger;
    logic [p_tag_w-1:0]            wb_o_sbuf_abort_tag;

    logic [1:0]                    wb_o_retire_cnt;
    logic [p_tag_w-1:0]            wb_o_rob_head_id;
    logic                          wb_o_rob_empty;
    logic                          wb_o_rob_full;

    logic [p_tag_w-1:0]            wb_i_rob_rtag0;
    logic [p_tag_w-1:0]            wb_i_rob_rtag1;
    logic [p_tag_w-1:0]            wb_i_rob_rtag2;
    logic [p_tag_w-1:0]            wb_i_rob_rtag3;
    logic [p_tag_w-1:0]            wb_i_rob_rtag4;
    logic [p_tag_w-1:0]            wb_i_rob_rtag5;
    logic                          wb_o_rob_rdone0;
    logic [P_XLEN-1:0]             wb_o_rob_rdata0;
    logic                          wb_o_rob_rdone1;
    logic [P_XLEN-1:0]             wb_o_rob_rdata1;
    logic                          wb_o_rob_rdone2;
    logic [P_XLEN-1:0]             wb_o_rob_rdata2;
    logic                          wb_o_rob_rdone3;
    logic [P_XLEN-1:0]             wb_o_rob_rdata3;
    logic                          wb_o_rob_rdone4;
    logic [P_XLEN-1:0]             wb_o_rob_rdata4;
    logic                          wb_o_rob_rdone5;
    logic [P_XLEN-1:0]             wb_o_rob_rdata5;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag0;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag1;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag2;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag3;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag4;
    logic [p_tag_w-1:0]            wb_i_rob_done_rtag5;
    logic                          wb_o_rob_id_rdone0;
    logic                          wb_o_rob_id_rdone1;
    logic                          wb_o_rob_id_rdone2;
    logic                          wb_o_rob_id_rdone3;
    logic                          wb_o_rob_id_rdone4;
    logic                          wb_o_rob_id_rdone5;
    logic [31:1]                   wb_o_surv_busy;
    logic [32*p_tag_w-1:p_tag_w]   wb_o_surv_tag;
    logic                          wb_o_br_recov_busy;
    logic                          wb_o_sb_recov_valid;
    logic [4:0]                    wb_o_sb_recov_rd;
    logic [p_tag_w-1:0]            wb_o_sb_recov_tag;
    logic                          wb_o_sb_recov_valid1;
    logic [4:0]                    wb_o_sb_recov_rd1;
    logic [p_tag_w-1:0]            wb_o_sb_recov_tag1;
    logic                          wb_o_sb_recov_valid2;
    logic [4:0]                    wb_o_sb_recov_rd2;
    logic [p_tag_w-1:0]            wb_o_sb_recov_tag2;

    // ========================================================================
    // Instance-Boundary Signals: Memory Bridge (u_mem_bridge)
    // ========================================================================
    logic                          brg_i_if_redirect_valid;
    logic                          brg_i_if_fb_busy;
    logic                          brg_o_itlb_miss_replay_valid;
    logic [P_XLEN-1:0]             brg_o_itlb_miss_replay_pc;
    logic                          brg_i_mem_flush;
    logic                          brg_i_lsu_write_busy;
    logic                          brg_o_wr_busy;
    logic [1:0]                    brg_i_cur_priv;
    logic [63:0]                   brg_i_satp;
    logic                          brg_i_mstatus_mprv;
    logic [1:0]                    brg_i_mstatus_mpp;
    logic                          brg_i_mmu_sfence_busy;

    logic                          brg_i_if_itlb_req_valid;
    logic [P_XLEN-1:0]             brg_i_if_itlb_req_vaddr;
    logic                          brg_o_if_itlb_req_ready;
    logic                          brg_o_if_itlb_resp_valid;
    logic [P_PA_W-1:0]             brg_o_if_itlb_resp_paddr;
    logic                          brg_o_if_itlb_resp_exc_valid;
    logic [3:0]                    brg_o_if_itlb_resp_exc_cause;

    logic [P_AXI_ID_W-1:0]         brg_i_if_axi_arid;
    logic [P_PA_W-1:0]             brg_i_if_axi_araddr;
    logic [7:0]                    brg_i_if_axi_arlen;
    logic [2:0]                    brg_i_if_axi_arsize;
    logic [1:0]                    brg_i_if_axi_arburst;
    logic                          brg_i_if_axi_arvalid;
    logic                          brg_o_if_axi_arready;
    logic [P_AXI_ID_W-1:0]         brg_o_if_axi_rid;
    logic [63:0]                   brg_o_if_axi_rdata;
    logic [1:0]                    brg_o_if_axi_rresp;
    logic                          brg_o_if_axi_rlast;
    logic                          brg_o_if_axi_rvalid;
    logic                          brg_i_if_axi_rready;

    logic                          brg_i_dtlb0_valid;
    logic [P_XLEN-1:0]             brg_i_dtlb0_va;
    logic                          brg_i_dtlb0_is_store;
    logic                          brg_o_dtlb0_hit;
    logic [P_PA_W-1:0]             brg_o_dtlb0_pa;
    logic                          brg_o_dtlb0_fault;
    logic [3:0]                    brg_o_dtlb0_exc_cause;

    logic                          brg_i_dtlb1_valid;
    logic [P_XLEN-1:0]             brg_i_dtlb1_va;
    logic                          brg_i_dtlb1_is_store;
    logic                          brg_o_dtlb1_hit;
    logic [P_PA_W-1:0]             brg_o_dtlb1_pa;
    logic                          brg_o_dtlb1_fault;
    logic [3:0]                    brg_o_dtlb1_exc_cause;

    logic                          brg_i_mshr_axi_arvalid;
    logic                          brg_o_mshr_axi_arready;
    logic [P_AXI_ID_W-1:0]         brg_i_mshr_axi_arid;
    logic [P_PA_W-1:0]             brg_i_mshr_axi_araddr;
    logic [7:0]                    brg_i_mshr_axi_arlen;
    logic [2:0]                    brg_i_mshr_axi_arsize;
    logic [1:0]                    brg_i_mshr_axi_arburst;
    logic                          brg_o_mshr_axi_rvalid;
    logic                          brg_i_mshr_axi_rready;
    logic [P_AXI_ID_W-1:0]         brg_o_mshr_axi_rid;
    logic [63:0]                   brg_o_mshr_axi_rdata;
    logic [1:0]                    brg_o_mshr_axi_rresp;
    logic                          brg_o_mshr_axi_rlast;

    logic                          brg_i_mmio_axi_arvalid;
    logic                          brg_o_mmio_axi_arready;
    logic [P_AXI_ID_W-1:0]         brg_i_mmio_axi_arid;
    logic [P_PA_W-1:0]             brg_i_mmio_axi_araddr;
    logic [7:0]                    brg_i_mmio_axi_arlen;
    logic [2:0]                    brg_i_mmio_axi_arsize;
    logic [1:0]                    brg_i_mmio_axi_arburst;
    logic                          brg_o_mmio_axi_rvalid;
    logic                          brg_i_mmio_axi_rready;
    logic [P_AXI_ID_W-1:0]         brg_o_mmio_axi_rid;
    logic [63:0]                   brg_o_mmio_axi_rdata;
    logic [1:0]                    brg_o_mmio_axi_rresp;
    logic                          brg_o_mmio_axi_rlast;

    logic                          brg_i_st_axi_awvalid;
    logic                          brg_o_st_axi_awready;
    logic [P_AXI_ID_W-1:0]         brg_i_st_axi_awid;
    logic [P_PA_W-1:0]             brg_i_st_axi_awaddr;
    logic [7:0]                    brg_i_st_axi_awlen;
    logic [2:0]                    brg_i_st_axi_awsize;
    logic [1:0]                    brg_i_st_axi_awburst;
    logic                          brg_i_st_axi_wvalid;
    logic                          brg_o_st_axi_wready;
    logic [63:0]                   brg_i_st_axi_wdata;
    logic [7:0]                    brg_i_st_axi_wstrb;
    logic                          brg_i_st_axi_wlast;
    logic                          brg_o_st_axi_bvalid;
    logic                          brg_i_st_axi_bready;
    logic [P_AXI_ID_W-1:0]         brg_o_st_axi_bid;
    logic [1:0]                    brg_o_st_axi_bresp;

    // Tied-off internal MMU & TCM ports (P_ENABLE_MMU_SV39 == 0)
    logic                          brg_o_mmu_ifu_req_valid;
    logic [63:0]                   brg_o_mmu_ifu_req_va;
    logic                          brg_o_mmu_lsu_req_valid;
    logic [63:0]                   brg_o_mmu_lsu_req_va;
    logic [1:0]                    brg_o_mmu_lsu_req_acc_type;
    logic                          brg_o_mmu_lsu_ex_hold;
    logic                          brg_o_ptw_axi_arready;
    logic [P_AXI_ID_W-1:0]         brg_o_ptw_axi_rid;
    logic [P_AXI_DATA_W-1:0]       brg_o_ptw_axi_rdata;
    logic [1:0]                    brg_o_ptw_axi_rresp;
    logic                          brg_o_ptw_axi_rlast;
    logic                          brg_o_ptw_axi_rvalid;
    logic                          brg_o_itcm_req;
    logic [p_itcm_addr_w-1:0]      brg_o_itcm_addr;
    logic                          brg_o_dtcm_re;
    logic [p_dtcm_addr_w-1:0]      brg_o_dtcm_raddr;
    logic                          brg_o_dtcm_we;
    logic [(P_AXI_DATA_W/8)-1:0]   brg_o_dtcm_wstrb;
    logic [p_dtcm_addr_w-1:0]      brg_o_dtcm_waddr;
    logic [P_AXI_DATA_W-1:0]       brg_o_dtcm_wdata;

    // ========================================================================
    // Instance-Boundary Signals: AMO Unit (u_amo_unit)
    // ========================================================================
    logic                          amo_i_flush;
    logic                          amo_i_trap_valid;
    logic                          amo_i_xret_valid;
    logic                          amo_i_snoop_st_valid;
    logic [P_PA_W-1:0]             amo_i_snoop_st_paddr;
    logic                          amo_i_valid;
    logic [2:0]                    amo_i_funct3;
    logic [4:0]                    amo_i_amo_op;
    logic [p_tag_w-1:0]            amo_i_tag;
    logic [4:0]                    amo_i_rd;
    logic                          amo_i_rd_we;
    logic [P_XLEN-1:0]             amo_i_vaddr;
    logic [P_PA_W-1:0]             amo_i_paddr;
    logic [P_XLEN-1:0]             amo_i_rs2_data;
    logic                          amo_o_ready;
    logic                          amo_o_busy;
    logic                          amo_o_res_valid;
    logic                          unused_amo_res_valid;
    logic                          amo_i_wb_ready;
    p8_pkg::wb_pkt_t               amo_o_wb_pkt;

    logic                          amo_o_axi_arvalid;
    logic                          amo_i_axi_arready;
    logic [P_AXI_ID_W-1:0]         amo_o_axi_arid;
    logic [P_PA_W-1:0]             amo_o_axi_araddr;
    logic [7:0]                    amo_o_axi_arlen;
    logic [2:0]                    amo_o_axi_arsize;
    logic [1:0]                    amo_o_axi_arburst;
    logic                          amo_i_axi_rvalid;
    logic                          amo_o_axi_rready;
    logic [P_AXI_ID_W-1:0]         amo_i_axi_rid;
    logic [63:0]                   amo_i_axi_rdata;
    logic [1:0]                    amo_i_axi_rresp;
    logic                          amo_i_axi_rlast;

    logic                          amo_o_axi_awvalid;
    logic                          amo_i_axi_awready;
    logic [P_AXI_ID_W-1:0]         amo_o_axi_awid;
    logic [P_PA_W-1:0]             amo_o_axi_awaddr;
    logic [7:0]                    amo_o_axi_awlen;
    logic [2:0]                    amo_o_axi_awsize;
    logic [1:0]                    amo_o_axi_awburst;
    logic                          amo_o_axi_wvalid;
    logic                          amo_i_axi_wready;
    logic [63:0]                   amo_o_axi_wdata;
    logic [7:0]                    amo_o_axi_wstrb;
    logic                          amo_o_axi_wlast;
    logic                          amo_i_axi_bvalid;
    logic                          amo_o_axi_bready;
    logic [P_AXI_ID_W-1:0]         amo_i_axi_bid;
    logic [1:0]                    amo_i_axi_bresp;

    assign unused_amo_res_valid = amo_o_res_valid;

    // ========================================================================
    // Local Glue State Registers (_q)
    // ========================================================================
    // 1-cycle dynamic boot redirect to i_reset_pc on reset release
    logic                          reset_boot_pending_q;

    // AGU0 / AGU1 1-cycle sideband registers (aligned with p8_ex1_cluster AGU_q)
    logic                          agu0_sb_is_load_q;
    logic                          agu0_sb_is_store_q;
    logic [P_XLEN-1:0]             agu0_sb_st_data_q;
    logic [2:0]                    agu0_sb_mem_size_q;
    logic                          agu0_sb_mem_unsigned_q;
    logic [4:0]                    agu0_sb_rd_q;
    logic                          agu0_sb_rd_we_q;
    logic                          agu0_sb_is_amo_q;
    logic [2:0]                    agu0_sb_amo_f3_q;
    logic [4:0]                    agu0_sb_amo_op_q;

    typedef enum logic [2:0] {
        AMO_CTRL_IDLE     = 3'd0,
        AMO_CTRL_WAIT_HDR = 3'd1,
        AMO_CTRL_TLB      = 3'd2,
        AMO_CTRL_FAULT_WB = 3'd3,
        AMO_CTRL_ISSUE    = 3'd4,
        AMO_CTRL_EXEC     = 3'd5
    } amo_ctrl_state_t;

    amo_ctrl_state_t               amo_ctrl_state_q;
    logic [p_tag_w-1:0]            amo_ctrl_tag_q;
    logic [P_XLEN-1:0]             amo_ctrl_va_q;
    logic [P_PA_W-1:0]             amo_ctrl_pa_q;
    logic [P_XLEN-1:0]             amo_ctrl_rs2_q;
    logic [2:0]                    amo_ctrl_f3_q;
    logic [4:0]                    amo_ctrl_op_q;
    logic [4:0]                    amo_ctrl_rd_q;
    logic                          amo_ctrl_rd_we_q;
    logic [3:0]                    amo_ctrl_fault_cause_q;
    logic                          amo_pipe_busy;
    logic                          amo_fault_wb_valid;
    logic                          amo_fault_wb_ready;
    logic                          amo_dcache_inv_pulse;

    logic                          agu1_sb_is_load_q;
    logic                          agu1_sb_is_store_q;
    logic [P_XLEN-1:0]             agu1_sb_st_data_q;
    logic [2:0]                    agu1_sb_mem_size_q;
    logic                          agu1_sb_mem_unsigned_q;
    logic [4:0]                    agu1_sb_rd_q;
    logic                          agu1_sb_rd_we_q;

    // 1-entry AGU1 bank-conflict replay buffer
    logic                          agu1_rpl_valid_q;
    logic [p_tag_w-1:0]            agu1_rpl_tag_q;
    logic [P_XLEN-1:0]             agu1_rpl_va_q;
    logic                          agu1_rpl_is_load_q;
    logic                          agu1_rpl_is_store_q;
    logic [P_XLEN-1:0]             agu1_rpl_st_data_q;
    logic [2:0]                    agu1_rpl_mem_size_q;
    logic                          agu1_rpl_mem_unsigned_q;
    logic [4:0]                    agu1_rpl_rd_q;
    logic                          agu1_rpl_rd_we_q;

    // 2-stage MEM1->MEM2 request tracker + 8-entry MEM2 Replay Queue
    typedef struct packed {
        logic [p_tag_w-1:0]  tag;
        logic [P_XLEN-1:0]   va;
        logic                is_load;
        logic                is_store;
        logic [P_XLEN-1:0]   st_data;
        logic [2:0]          mem_size;
        logic                mem_unsigned;
        logic [4:0]          rd;
        logic                rd_we;
    } mem_rpl_entry_t;

    localparam int p_rpl_depth = (P_NUM_MEM >= 2) ? 8 : 4;
    localparam int p_rpl_ptr_w = (P_NUM_MEM >= 2) ? 3 : 2;
    localparam int p_rpl_cnt_w = p_rpl_ptr_w + 1;

    typedef struct packed {
        logic [P_XLEN-1:0]   va;
        logic                is_load;
        logic [P_XLEN-1:0]   st_data;
        logic [1:0]          mem_size;
        logic                mem_unsigned;
        logic [4:0]          rd;
        logic                rd_we;
    } mem_rpl_payload_t;

    mem_rpl_entry_t                m1_trk_p0_s1_q;
    mem_rpl_entry_t                m1_trk_p0_s2_q;
    mem_rpl_entry_t                m1_trk_p1_s1_q;
    mem_rpl_entry_t                m1_trk_p1_s2_q;
    logic                          m1_trk_p0_s1_v_q;
    logic                          m1_trk_p1_s1_v_q;

    // Distributed RAM for replay payload + tag FF array for partial-rollback tag-kill check
    mem_rpl_payload_t              mem_rpl_ram_even [0:3];
    mem_rpl_payload_t              mem_rpl_ram_odd  [0:3];
    mem_rpl_payload_t              mem_rpl_ram_1b   [0:p_rpl_depth-1];
    logic [p_tag_w-1:0]            mem_rpl_tag_q    [0:p_rpl_depth-1];
    logic [p_rpl_ptr_w-1:0]        mem_rpl_head_q;
    logic [p_rpl_ptr_w-1:0]        mem_rpl_tail_q;
    logic [p_rpl_cnt_w-1:0]        mem_rpl_count_q;
    logic [1:0]                    mem_rpl_wait_q;
    logic                          mem_rpl_busy;
    logic                          mem_rpl_pop;

    // ========================================================================
    // Global Redirect & Flush Control
    // ========================================================================
    logic                          global_flush;
    logic                          fence_redirect_valid;
    logic [P_XLEN-1:0]             fence_redirect_pc;
    logic                          unused_fence_pc_co;
    logic                          br_mispred_fire;
    logic                          sys_redirect_fire;
    logic                          sys_flush_q;
    logic                          partial_rollback_fire;
    logic                          front_flush;

    // Late-BRU branch resolution & redirect signals (registered sideband aligned with u_ex2_late_alu)
    logic [P_XLEN-1:0]             late_ex2_br_pc_q;
    logic [P_XLEN-1:0]             late_ex2_br_taken_pc_q;
    logic [P_XLEN-1:0]             late_ex2_br_fall_pc_q;
    logic                          late_br_mispred;
    logic [P_XLEN-1:0]             late_br_redirect_pc;

    assign late_br_mispred      = late_alu_o_br_mispred;
    assign late_br_redirect_pc  = late_alu_o_br_taken ? late_ex2_br_taken_pc_q : late_ex2_br_fall_pc_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sys_flush_q <= 1'b0;
        end
        else begin
            sys_flush_q <= sys_redirect_fire;
        end
    end

    assign global_flush         = wb_o_full_flush || wb_o_trap_valid || sys_flush_q;
    assign br_mispred_fire      = (ex1_o_bru_mispred || late_br_mispred) && (!global_flush);
    assign sys_redirect_fire    = (csrsys_o_sys_mret || csrsys_o_sys_sret || fence_redirect_valid)
                               && (!global_flush);
    assign partial_rollback_fire = br_mispred_fire;
    assign fence_redirect_valid = csrsys_o_fence_i
                               || csrsys_o_satp_flush
                               || csrsys_o_sfence_vma_valid;
    assign {unused_fence_pc_co, fence_redirect_pc} =
        {1'b0, csrsys_o_sys_pc} + (csrsys_o_sys_is_rvc ? (P_XLEN + 1)'(2) : (P_XLEN + 1)'(4));

    assign front_flush = reset_boot_pending_q
                      || global_flush
                      || br_mispred_fire;

    logic [P_XLEN-1:0] br_redir_pc;
    assign br_redir_pc = (P_ENABLE_LATE_ALU && late_br_mispred) ? late_br_redirect_pc : ex1_o_bru_redirect_pc;

    logic              sys_redir_valid;
    logic [P_XLEN-1:0] sys_redir_pc;
    logic [P_XLEN-1:0] int_redir_pc;
    logic              itlb_redir_valid;

    assign sys_redir_valid  = wb_o_trap_valid || csrsys_o_sys_mret || csrsys_o_sys_sret;
    assign sys_redir_pc     = wb_o_trap_valid   ? csr_o_trap_pc :
                              csrsys_o_sys_mret ? csr_o_mret_pc :
                                                  csr_o_sret_pc;
    assign itlb_redir_valid = P_ENABLE_MMU_SV39 && brg_o_itlb_miss_replay_valid;
    assign int_redir_pc     = fence_redirect_valid ? fence_redirect_pc :
                              br_mispred_fire      ? br_redir_pc       :
                                                     (P_ENABLE_MMU_SV39 ? brg_o_itlb_miss_replay_pc : br_redir_pc);

    assign if_i_redirect_valid = reset_boot_pending_q || sys_redir_valid
                              || fence_redirect_valid || br_mispred_fire || itlb_redir_valid;
    assign if_i_redirect_pc    = reset_boot_pending_q ? i_reset_pc   :
                                 sys_redir_valid      ? sys_redir_pc :
                                                        int_redir_pc;

    assign if_i_fence_i          = csrsys_o_fence_i;

    localparam int p_br_meta_banks      = (P_CORE_W >= 3) ? 4 : 2;
    localparam int p_br_meta_bank_depth = p_rob_depth / p_br_meta_banks;
    localparam int p_br_meta_row_w      = (p_br_meta_bank_depth > 1) ? $clog2(p_br_meta_bank_depth) : 1;

    typedef struct packed {
        logic [23:0] ghr;
        logic [5:0]  tage;
        logic [2:0]  ras_tos;
        logic        is_call;
        logic        is_ret;
        logic        is_rvc;
    } br_meta_entry_t;

    br_meta_entry_t br_meta_rd_sel;

    function automatic logic f_is_call_uop(input p8_pkg::dec_uop_t u);
        logic is_j;
        is_j = (u.fu == p8_pkg::FU_BRU) &&
               ((u.bru_op == p8_pkg::BR_JAL) || (u.bru_op == p8_pkg::BR_JALR));
        f_is_call_uop = is_j && u.rd_we && ((u.rd == 5'd1) || (u.rd == 5'd5));
    endfunction

    function automatic logic f_is_ret_uop(input p8_pkg::dec_uop_t u);
        logic rs1_link;
        logic rd_link;
        rs1_link = (u.rs1 == 5'd1) || (u.rs1 == 5'd5);
        rd_link  = u.rd_we && ((u.rd == 5'd1) || (u.rd == 5'd5));
        f_is_ret_uop = (u.fu == p8_pkg::FU_BRU) && (u.bru_op == p8_pkg::BR_JALR) &&
                       rs1_link && (!rd_link || (u.rs1 != u.rd));
    endfunction



    logic               late_btb_upd_sel;
    logic [p_tag_w-1:0] btb_upd_tag;
    assign late_btb_upd_sel       = late_br_mispred || (late_alu_o_br_valid && (!ex1_o_bru_mispred));
    assign btb_upd_tag            = late_btb_upd_sel ? late_alu_o_wb.tag : ex1_o_bru_wb.tag;
    assign if_i_btb_upd_valid     = late_btb_upd_sel ? 1'b1                   : ex1_o_btb_upd_valid;
    assign if_i_btb_upd_pc        = late_btb_upd_sel ? late_ex2_br_pc_q       : ex1_o_btb_upd_pc;
    assign if_i_btb_upd_taken     = late_btb_upd_sel ? late_alu_o_br_taken    : ex1_o_btb_upd_taken;
    assign if_i_btb_upd_is_uncond = late_btb_upd_sel ? 1'b0                   : (ex1_o_btb_upd_is_jal || ex1_o_btb_upd_is_jalr);
    assign if_i_btb_upd_target    = late_btb_upd_sel ? late_ex2_br_taken_pc_q : ex1_o_btb_upd_target;
    assign if_i_btb_upd_is_cond   = late_btb_upd_sel ? 1'b1                   : ex1_o_btb_upd_is_cond;
    // br_meta_rd_sel driven directly by single-bank branch-only bm_ram below
    assign if_i_btb_upd_is_call   = br_meta_rd_sel.is_call;
    assign if_i_btb_upd_is_ret    = br_meta_rd_sel.is_ret;
    assign if_i_btb_upd_is_rvc    = br_meta_rd_sel.is_rvc;
    assign if_i_btb_upd_mispred   = late_btb_upd_sel ? late_br_mispred        : ex1_o_btb_upd_mispred;
    assign if_i_btb_upd_ghr       = {8'd0, br_meta_rd_sel.ghr};
    assign if_i_btb_upd_tage_meta = {6'd0, br_meta_rd_sel.tage};
    assign if_i_btb_upd_ras_tos   = br_meta_rd_sel.ras_tos;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reset_boot_pending_q <= 1'b1;
        end
        else begin
            reset_boot_pending_q <= 1'b0;
        end
    end

    // ========================================================================
    // IF2 -> ID Unpacking & 3-Wide Dispatch Handshake (ID -> ICQ + ROB + SB)
    // ========================================================================
    assign dec_i_slot0.valid       = if_o_fb_valid[0];
    assign dec_i_slot0.pc          = if_o_fb_pc[0*P_XLEN +: P_XLEN];
    assign dec_i_slot0.inst        = if_o_fb_inst[0*32 +: 32];
    assign dec_i_slot0.is_rvc      = if_o_fb_is_rvc[0];
    assign dec_i_slot0.pred_taken  = if_o_fb_pred_taken[0];
    assign dec_i_slot0.pred_target = if_o_fb_pred_target[0*P_XLEN +: P_XLEN];
    assign dec_i_slot0.exc_valid   = if_o_fb_exc_valid[0];
    assign dec_i_slot0.exc_cause   = if_o_fb_exc_cause[0*4 +: 4];

    assign dec_i_slot1.valid       = if_o_fb_valid[1];
    assign dec_i_slot1.pc          = if_o_fb_pc[1*P_XLEN +: P_XLEN];
    assign dec_i_slot1.inst        = if_o_fb_inst[1*32 +: 32];
    assign dec_i_slot1.is_rvc      = if_o_fb_is_rvc[1];
    assign dec_i_slot1.pred_taken  = if_o_fb_pred_taken[1];
    assign dec_i_slot1.pred_target = if_o_fb_pred_target[1*P_XLEN +: P_XLEN];
    assign dec_i_slot1.exc_valid   = if_o_fb_exc_valid[1];
    assign dec_i_slot1.exc_cause   = if_o_fb_exc_cause[1*4 +: 4];

    generate
        if (P_CORE_W >= 3) begin : g_dec_slot2
            assign dec_i_slot2.valid       = if_o_fb_valid[2];
            assign dec_i_slot2.pc          = if_o_fb_pc[2*P_XLEN +: P_XLEN];
            assign dec_i_slot2.inst        = if_o_fb_inst[2*32 +: 32];
            assign dec_i_slot2.is_rvc      = if_o_fb_is_rvc[2];
            assign dec_i_slot2.pred_taken  = if_o_fb_pred_taken[2];
            assign dec_i_slot2.pred_target = if_o_fb_pred_target[2*P_XLEN +: P_XLEN];
            assign dec_i_slot2.exc_valid   = if_o_fb_exc_valid[2];
            assign dec_i_slot2.exc_cause   = if_o_fb_exc_cause[2*4 +: 4];
        end
        else begin : g_no_dec_slot2
            assign dec_i_slot2 = '0;
            logic unused_fb_slot2;
            assign unused_fb_slot2 = if_o_fb_valid[2] ^ (^if_o_fb_pc[2*P_XLEN +: P_XLEN])
                                   ^ (^if_o_fb_inst[2*32 +: 32]) ^ if_o_fb_is_rvc[2]
                                   ^ if_o_fb_pred_taken[2] ^ (^if_o_fb_pred_target[2*P_XLEN +: P_XLEN])
                                   ^ if_o_fb_exc_valid[2] ^ (^if_o_fb_exc_cause[2*4 +: 4])
                                   ^ (^if_o_fb_pred_ghr[2*32 +: 32]) ^ (^if_o_fb_pred_tage_meta[2*12 +: 12])
                                   ^ (^if_o_fb_pred_ras_tos[2*3 +: 3]);
        end
    endgenerate

    // ========================================================================
    // ID -> RN Pipeline Register (3-Wide Shifting Decode Stage)
    // Severs IF2+RVC+Decode from Scoreboard+GPR+Zero-Cycle-MV+ICQ Enqueue
    // ========================================================================
    // Direct ID -> RN dispatch (pure RTL)

    // Pre-decode ZMV constant/LUI/ADDI predicates in ID stage (pure RTL, registered into RN)
    p8_pkg::dec_uop_t     id_dec_uop [0:2];
    logic [p_issue_w-1:0] id_zmv_base_ok;
    logic [p_issue_w-1:0] id_zmv_is_lui;
    logic [p_issue_w-1:0] id_zmv_is_addi;
    logic [p_issue_w-1:0] id_zmv_is_const;

    assign id_dec_uop[0] = dec_o_uop0;
    assign id_dec_uop[1] = dec_o_uop1;
    assign id_dec_uop[2] = dec_o_uop2;

    logic [4:0] id_raw_rs1 [0:p_issue_w-1];
    logic [4:0] id_raw_rs2 [0:p_issue_w-1];
    logic [4:0] id_raw_rd  [0:p_issue_w-1];

    genvar g_idz;
    generate
        if (P_ENABLE_ZMV) begin : g_id_zmv_en
            for (g_idz = 0; g_idz < p_issue_w; g_idz = g_idz + 1) begin : g_id_zmv_pre
                logic [31:0] raw_i;
                logic [6:0]  raw_opc;
                logic [2:0]  raw_f3;
                logic        raw_is_op_imm;
                logic        raw_is_op_imm32;
                assign raw_i           = if_o_fb_inst[g_idz*32 +: 32];
                assign raw_opc         = raw_i[6:0];
                assign raw_f3          = raw_i[14:12];
                assign id_raw_rs1[g_idz] = raw_i[19:15];
                assign id_raw_rs2[g_idz] = raw_i[24:20];
                assign id_raw_rd[g_idz]  = raw_i[11:7];
                assign raw_is_op_imm   = (raw_opc == 7'b0010011) && (raw_f3 == 3'b000);
                assign raw_is_op_imm32 = (P_XLEN == 64) && (raw_opc == 7'b0011011) && (raw_f3 == 3'b000);

                assign id_zmv_base_ok[g_idz] = if_o_fb_valid[g_idz] && (!if_o_fb_exc_valid[g_idz]);
                assign id_zmv_is_lui[g_idz]  = id_zmv_base_ok[g_idz] && (raw_opc == 7'b0110111);
                assign id_zmv_is_addi[g_idz] = id_zmv_base_ok[g_idz]
                    && (raw_is_op_imm || raw_is_op_imm32)
                    && (id_raw_rs1[g_idz] != 5'd0);
                assign id_zmv_is_const[g_idz] = id_zmv_is_lui[g_idz]
                    || (id_zmv_base_ok[g_idz] && raw_is_op_imm && (id_raw_rs1[g_idz] == 5'd0));
            end
        end
        else begin : g_id_zmv_dis
            assign id_zmv_base_ok  = '0;
            assign id_zmv_is_lui   = '0;
            assign id_zmv_is_addi  = '0;
            assign id_zmv_is_const = '0;
            for (g_idz = 0; g_idz < p_issue_w; g_idz = g_idz + 1) begin : g_id_raw_zero
                assign id_raw_rs1[g_idz] = 5'd0;
                assign id_raw_rs2[g_idz] = 5'd0;
                assign id_raw_rd[g_idz]  = 5'd0;
            end
        end
    endgenerate

    // Lockstep 3-wide dispatch prefix gating (ICQ + ROB + pre-gating intra-group WAW)
    logic id_we0;
    logic id_we1;
    logic id_we2;
    logic id_waw_1_0;
    logic id_waw_2_0;
    logic id_waw_2_1;
    logic disp_rdy0;
    logic disp_rdy1;
    logic disp_rdy2;
    logic disp_fire0;
    logic disp_fire1;
    logic disp_fire2;

    logic id_waw_sb0;
    logic id_waw_sb1;
    logic id_waw_sb2;

    assign disp_rdy0  = (!front_flush) && icq_o_enq_ready[0] && wb_o_alloc0_ready;
    assign disp_rdy1  = disp_rdy0 && icq_o_enq_ready[1] && wb_o_alloc1_ready;
    generate
        if (P_CORE_W >= 3) begin : g_disp_rdy2
            assign disp_rdy2  = disp_rdy1 && icq_o_enq_ready[2] && wb_o_alloc2_ready;
            assign disp_fire2 = disp_fire1 && id_dec_uop[2].valid && disp_rdy2;
        end
        else begin : g_no_disp_rdy2
            assign disp_rdy2  = 1'b0;
            assign disp_fire2 = 1'b0;
            logic unused_wb_alloc2;
            assign unused_wb_alloc2 = wb_o_alloc2_ready ^ (^wb_o_alloc2_id);
        end
    endgenerate

    assign disp_fire0 = id_dec_uop[0].valid && disp_rdy0;
    assign disp_fire1 = disp_fire0 && id_dec_uop[1].valid && disp_rdy1;

    assign if_i_id_ready = {disp_fire2, disp_fire1, disp_fire0};

    // Scoreboard queries (from ID stage; GPR read moved to IS stage for Tag-Only ICQ)
    assign sb_i_rs1_0   = id_dec_uop[0].rs1;
    assign sb_i_rs2_0   = id_dec_uop[0].rs2;
    assign sb_i_rs1_1   = id_dec_uop[1].rs1;
    assign sb_i_rs2_1   = id_dec_uop[1].rs2;
    assign sb_i_rs1_2   = (P_CORE_W >= 3) ? id_dec_uop[2].rs1 : 5'd0;
    assign sb_i_rs2_2   = (P_CORE_W >= 3) ? id_dec_uop[2].rs2 : 5'd0;

    assign id_we0     = id_dec_uop[0].valid && id_dec_uop[0].rd_we && (!id_dec_uop[0].exc_valid) && (id_dec_uop[0].rd != 5'd0);
    assign id_we1     = id_dec_uop[1].valid && id_dec_uop[1].rd_we && (!id_dec_uop[1].exc_valid) && (id_dec_uop[1].rd != 5'd0);
    assign id_we2     = id_dec_uop[2].valid && id_dec_uop[2].rd_we && (!id_dec_uop[2].exc_valid) && (id_dec_uop[2].rd != 5'd0);
    assign id_waw_1_0 = id_we0 && id_we1 && (id_dec_uop[1].rd == id_dec_uop[0].rd);
    assign id_waw_2_0 = id_we0 && id_we2 && (id_dec_uop[2].rd == id_dec_uop[0].rd);
    assign id_waw_2_1 = id_we1 && id_we2 && (id_dec_uop[2].rd == id_dec_uop[1].rd);
    assign id_waw_sb0 = id_we0 && sb_o_busy_bitmap[id_dec_uop[0].rd];
    assign id_waw_sb1 = id_we1 && sb_o_busy_bitmap[id_dec_uop[1].rd];
    assign id_waw_sb2 = id_we2 && sb_o_busy_bitmap[id_dec_uop[2].rd];

    logic unused_id_waw;
    assign unused_id_waw = id_waw_1_0 ^ id_waw_2_0 ^ id_waw_2_1 ^ id_waw_sb0 ^ id_waw_sb1 ^ id_waw_sb2;

    br_meta_entry_t br_meta_wdata [0:2];
    assign br_meta_wdata[0] = '{
        ghr:     if_o_fb_pred_ghr[0*32 +: 24],
        tage:    if_o_fb_pred_tage_meta[0*12 +: 6],
        ras_tos: if_o_fb_pred_ras_tos[0*3 +: 3],
        is_call: f_is_call_uop(id_dec_uop[0]),
        is_ret:  f_is_ret_uop(id_dec_uop[0]),
        is_rvc:  id_dec_uop[0].is_rvc
    };
    assign br_meta_wdata[1] = '{
        ghr:     if_o_fb_pred_ghr[1*32 +: 24],
        tage:    if_o_fb_pred_tage_meta[1*12 +: 6],
        ras_tos: if_o_fb_pred_ras_tos[1*3 +: 3],
        is_call: f_is_call_uop(id_dec_uop[1]),
        is_ret:  f_is_ret_uop(id_dec_uop[1]),
        is_rvc:  id_dec_uop[1].is_rvc
    };
    assign br_meta_wdata[2] = '{
        ghr:     if_o_fb_pred_ghr[2*32 +: 24],
        tage:    if_o_fb_pred_tage_meta[2*12 +: 6],
        ras_tos: if_o_fb_pred_ras_tos[2*3 +: 3],
        is_call: f_is_call_uop(id_dec_uop[2]),
        is_ret:  f_is_ret_uop(id_dec_uop[2]),
        is_rvc:  id_dec_uop[2].is_rvc
    };

    logic unused_fb_pred_hi;
    assign unused_fb_pred_hi = (^if_o_fb_pred_ghr[31:24]) ^ (^if_o_fb_pred_ghr[63:56])
                             ^ (^if_o_fb_pred_tage_meta[11:6]) ^ (^if_o_fb_pred_tage_meta[23:18]);

    // 2-bank even/odd branch-only metadata RAM (indexed by tag[4:1], selected by tag[0]).
    // Zero LVT FFs/comparators, 12 RAM32M (vs 18 in 3-bank LVT), handles adjacent dual branches.
    localparam int p_bm_bank_depth = p_rob_depth / 2;
    localparam int p_bm_row_w      = p_tag_w - 1;
    br_meta_entry_t      bm_ram_even [0:p_bm_bank_depth-1];
    br_meta_entry_t      bm_ram_odd  [0:p_bm_bank_depth-1];
    logic                bm_br0;
    logic                bm_br1;
    logic                bm_br2;
    logic                bm_e0, bm_e1, bm_e2, bm_we_even;
    logic                bm_o0, bm_o1, bm_o2, bm_we_odd;
    logic [p_bm_row_w-1:0] bm_wrow_even;
    logic [p_bm_row_w-1:0] bm_wrow_odd;
    br_meta_entry_t      bm_wdata_even;
    br_meta_entry_t      bm_wdata_odd;

    assign bm_br0 = disp_fire0 && (id_dec_uop[0].fu == p8_pkg::FU_BRU);
    assign bm_br1 = disp_fire1 && (id_dec_uop[1].fu == p8_pkg::FU_BRU);
    assign bm_br2 = (P_CORE_W >= 3) && disp_fire2 && (id_dec_uop[2].fu == p8_pkg::FU_BRU);

    assign bm_e0         = bm_br0 && (!wb_o_alloc0_id[0]);
    assign bm_e1         = bm_br1 && (!wb_o_alloc1_id[0]);
    assign bm_e2         = bm_br2 && (!wb_o_alloc2_id[0]);
    assign bm_we_even    = bm_e0 || bm_e1 || bm_e2;
    assign bm_wrow_even  = bm_e0 ? wb_o_alloc0_id[p_tag_w-1:1] : (bm_e1 ? wb_o_alloc1_id[p_tag_w-1:1] : wb_o_alloc2_id[p_tag_w-1:1]);
    assign bm_wdata_even = bm_e0 ? br_meta_wdata[0]            : (bm_e1 ? br_meta_wdata[1]            : br_meta_wdata[2]);

    assign bm_o0         = bm_br0 && wb_o_alloc0_id[0];
    assign bm_o1         = bm_br1 && wb_o_alloc1_id[0];
    assign bm_o2         = bm_br2 && wb_o_alloc2_id[0];
    assign bm_we_odd     = bm_o0 || bm_o1 || bm_o2;
    assign bm_wrow_odd   = bm_o0 ? wb_o_alloc0_id[p_tag_w-1:1] : (bm_o1 ? wb_o_alloc1_id[p_tag_w-1:1] : wb_o_alloc2_id[p_tag_w-1:1]);
    assign bm_wdata_odd  = bm_o0 ? br_meta_wdata[0]            : (bm_o1 ? br_meta_wdata[1]            : br_meta_wdata[2]);

    always_ff @(posedge clk) begin
        if (bm_we_even) begin
            bm_ram_even[bm_wrow_even] <= bm_wdata_even;
        end
        if (bm_we_odd) begin
            bm_ram_odd[bm_wrow_odd]   <= bm_wdata_odd;
        end
    end

    assign br_meta_rd_sel = btb_upd_tag[0]
                          ? bm_ram_odd[btb_upd_tag[p_tag_w-1:1]]
                          : bm_ram_even[btb_upd_tag[p_tag_w-1:1]];

    // Scoreboard branch-mispredict kill tag mask (entries younger than br_tag)
    logic [p_tag_w-1:0] br_age;

    genvar g_kill;
    generate
        if (p_rob_depth == (1 << p_tag_w)) begin : g_sb_kill_pow2
            logic [p_rob_depth-1:0] kill_gt_br;
            logic [p_rob_depth-1:0] kill_ge_head;
            logic                   kill_wrap;

            assign br_age       = {p_tag_w{1'b0}};
            assign kill_gt_br   = ({{(p_rob_depth-1){1'b1}}, 1'b0}) << wb_i_br_tag;
            assign kill_ge_head = ({p_rob_depth{1'b1}}) << wb_o_rob_head_id;
            assign kill_wrap    = (wb_i_br_tag < wb_o_rob_head_id);
            assign sb_i_kill_tag_mask = kill_wrap
                                      ? (kill_gt_br & (~kill_ge_head))
                                      : (kill_gt_br | (~kill_ge_head));
        end
        else begin : g_sb_kill_gen
            logic [p_tag_w:0] br_age_wrap;
            logic             unused_br_age_co;

            assign br_age_wrap      = {1'b0, wb_i_br_tag} + {1'b0, p_rob_depth_tag} - {1'b0, wb_o_rob_head_id};
            assign br_age           = (wb_i_br_tag >= wb_o_rob_head_id) ?
                                      (wb_i_br_tag - wb_o_rob_head_id) : br_age_wrap[p_tag_w-1:0];
            assign unused_br_age_co = br_age_wrap[p_tag_w];

            for (g_kill = 0; g_kill < p_rob_depth; g_kill = g_kill + 1) begin : g_sb_kill_mask
                localparam logic [p_tag_w-1:0] p_idx_tag = g_kill[p_tag_w-1:0];
                logic [p_tag_w-1:0] e_age;
                logic [p_tag_w:0]   e_age_wrap;
                logic               unused_e_co;

                assign e_age_wrap  = {1'b0, p_idx_tag} + {1'b0, p_rob_depth_tag} - {1'b0, wb_o_rob_head_id};
                if (g_kill == ((1 << p_tag_w) - 1)) begin : g_kill_max
                    assign e_age = p_idx_tag - wb_o_rob_head_id;
                end
                else begin : g_kill_norm
                    assign e_age = (p_idx_tag >= wb_o_rob_head_id) ?
                                   (p_idx_tag - wb_o_rob_head_id) : e_age_wrap[p_tag_w-1:0];
                end
                assign unused_e_co = e_age_wrap[p_tag_w];
                assign sb_i_kill_tag_mask[g_kill] = (e_age > br_age);
            end
        end
    endgenerate

    assign sb_i_flush_all    = global_flush;
    assign sb_i_br_mispred   = partial_rollback_fire;
    assign sb_i_surv_busy    = wb_o_surv_busy;
    assign sb_i_surv_tag     = wb_o_surv_tag;
    assign sb_i_alloc_en     = wb_o_br_recov_busy || disp_fire0;
    assign sb_i_alloc_valid0 = wb_o_br_recov_busy ? wb_o_sb_recov_valid  : disp_fire0;
    assign sb_i_alloc_rd_we0 = wb_o_br_recov_busy ? 1'b1                 : (id_dec_uop[0].rd_we && (!id_dec_uop[0].exc_valid));
    assign sb_i_alloc_rd0    = wb_o_br_recov_busy ? wb_o_sb_recov_rd     : id_dec_uop[0].rd;
    assign sb_i_alloc_tag0   = wb_o_br_recov_busy ? wb_o_sb_recov_tag    : wb_o_alloc0_id;

    assign sb_i_alloc_valid1 = wb_o_br_recov_busy ? wb_o_sb_recov_valid1 : disp_fire1;
    assign sb_i_alloc_rd_we1 = wb_o_br_recov_busy ? 1'b1                 : (id_dec_uop[1].rd_we && (!id_dec_uop[1].exc_valid));
    assign sb_i_alloc_rd1    = wb_o_br_recov_busy ? wb_o_sb_recov_rd1    : id_dec_uop[1].rd;
    assign sb_i_alloc_tag1   = wb_o_br_recov_busy ? wb_o_sb_recov_tag1   : wb_o_alloc1_id;

    assign sb_i_alloc_valid2 = (P_CORE_W >= 3) ? (wb_o_br_recov_busy ? wb_o_sb_recov_valid2 : disp_fire2)                                           : 1'b0;
    assign sb_i_alloc_rd_we2 = (P_CORE_W >= 3) ? (wb_o_br_recov_busy ? 1'b1                 : (id_dec_uop[2].rd_we && (!id_dec_uop[2].exc_valid)))  : 1'b0;
    assign sb_i_alloc_rd2    = (P_CORE_W >= 3) ? (wb_o_br_recov_busy ? wb_o_sb_recov_rd2    : id_dec_uop[2].rd)                                     : 5'd0;
    assign sb_i_alloc_tag2   = (P_CORE_W >= 3) ? (wb_o_br_recov_busy ? wb_o_sb_recov_tag2   : wb_o_alloc2_id)                                       : {p_tag_w{1'b0}};

    assign sb_i_wb_valid0    = wb_o_sb_rel_valid0;
    assign sb_i_wb_rd0       = wb_o_sb_rel_rd0;
    assign sb_i_wb_tag0      = wb_o_sb_rel_tag0;
    assign sb_i_wb_valid1    = wb_o_sb_rel_valid1;
    assign sb_i_wb_rd1       = wb_o_sb_rel_rd1;
    assign sb_i_wb_tag1      = wb_o_sb_rel_tag1;
    assign sb_i_wb_valid2    = (P_CORE_W >= 3) ? wb_o_sb_rel_valid2 : 1'b0;
    assign sb_i_wb_rd2       = (P_CORE_W >= 3) ? wb_o_sb_rel_rd2    : 5'd0;
    assign sb_i_wb_tag2      = (P_CORE_W >= 3) ? wb_o_sb_rel_tag2   : {p_tag_w{1'b0}};

    // BRU WB Skid FIFO (depth 2) & Late Skid (depth 2); ALU0/ALU1 WB ready is always 1'b1
    typedef struct packed {
        logic [p_tag_w-1:0]     tag;
        logic [4:0]             rd;
        logic [p_pc_comp_w-1:0] data_hi;
    } bru_skid_entry_t;

    bru_skid_entry_t bru_skid_q  [0:1];
    logic [1:0]      bru_skid_valid_q;
    logic            bru_skid_head_q;
    p8_pkg::wb_pkt_t late_skid_q [0:1];
    logic [1:0]      late_skid_cnt_q;

    // ========================================================================
    // 4-Port Unified WB-Aligned Wakeup / Bypass Bus (ALU0, MEM0, MEM1, SLOW-WB
    // [+ ALU1 when P_NUM_ALU >= 2]). Every wakeup fires on the exact cycle its
    // producer writes ROB data (wb_o_wb_*_ready == 1'b1), guaranteeing zero
    // stale-ROB reads on the next cycle while halving wakeup/bypass LUTs.
    // ========================================================================
    logic                    mem0_raw_valid;
    logic                    slow_arb_ready;
    logic                    slow_arb_valid;
    logic [p_tag_w-1:0]      slow_arb_tag;
    logic [4:0]              slow_arb_rd;
    logic                    slow_arb_rd_we;
    logic [P_XLEN-1:0]       slow_arb_data;
    logic                    slow_arb_exc_valid;
    logic [3:0]              slow_arb_exc_cause;
    logic [P_XLEN-1:0]       slow_arb_tval;
    logic                    async_fifo_nonempty;
    logic                    async_eff_valid;
    logic [p_tag_w-1:0]      async_eff_tag;
    logic [4:0]              async_eff_rd;
    logic                    async_eff_rd_we;
    logic [P_XLEN-1:0]       async_eff_data;
    logic                    async_eff_exc_valid;
    logic [3:0]              async_eff_exc_cause;

    logic [p_num_wakeup-1:0] wk_valid_bus;
    logic [p_tag_w-1:0]      wk_tag_bus  [0:p_num_wakeup-1];
    logic [P_XLEN-1:0]       wk_data_bus [0:p_num_wakeup-1];

    logic slow_steer_alu1;
    logic slow_steer_mem0;
    logic slow_steer_alu0;
    logic slow_wk_en;

    assign slow_wk_en = slow_arb_valid && (!slow_arb_exc_valid) && slow_arb_rd_we && (slow_arb_rd != 5'd0);

    generate
        if (P_ENABLE_SLOW_WB) begin : g_wk_slow_sep
            localparam int p_wk_slow_idx = (P_NUM_MEM >= 2) ? 3 : 2;
            assign slow_steer_alu1 = 1'b0;
            assign slow_steer_mem0 = 1'b0;
            assign slow_steer_alu0 = 1'b0;

            assign wk_valid_bus[0] = ex1_o_ex1_wakeup0.valid;
            assign wk_tag_bus[0]   = ex1_o_ex1_wakeup0.tag;
            assign wk_data_bus[0]  = ex1_o_ex1_wakeup0.data;

            assign wk_valid_bus[1] = mem_o_wakeup0_valid;
            assign wk_tag_bus[1]   = mem_o_wakeup0_tag;
            assign wk_data_bus[1]  = mem_o_wakeup0_data;

            assign wk_valid_bus[p_wk_slow_idx] = wb_i_wb_slow_valid && (!wb_i_wb_slow_exc_valid)
                                              && wb_i_wb_slow_rd_we && (wb_i_wb_slow_rd != 5'd0);
            assign wk_tag_bus[p_wk_slow_idx]   = wb_i_wb_slow_tag;
            assign wk_data_bus[p_wk_slow_idx]  = wb_i_wb_slow_data;

            if (P_NUM_ALU >= 2) begin : g_wk_alu1_sep
                assign wk_valid_bus[p_num_wakeup-1] = ex1_o_ex1_wakeup1.valid;
                assign wk_tag_bus[p_num_wakeup-1]   = ex1_o_ex1_wakeup1.tag;
                assign wk_data_bus[p_num_wakeup-1]  = ex1_o_ex1_wakeup1.data;
            end
        end
        else begin : g_wk_slow_merged
            // 2-port idle-slot steering priority: ALU1 > MEM0 (keeps ALU0 direct & exception-free)
            assign slow_steer_alu1 = (P_NUM_ALU >= 2) && (!ex1_o_ex1_wb1.valid);
            assign slow_steer_mem0 = (!slow_steer_alu1) && (!mem0_raw_valid);
            assign slow_steer_alu0 = 1'b0;

            assign wk_valid_bus[0] = ex1_o_ex1_wakeup0.valid;
            assign wk_tag_bus[0]   = ex1_o_ex1_wakeup0.tag;
            assign wk_data_bus[0]  = ex1_o_ex1_wakeup0.data;

            assign wk_valid_bus[1] = mem0_raw_valid ? mem_o_wakeup0_valid : (slow_steer_mem0 && slow_wk_en);
            assign wk_tag_bus[1]   = mem0_raw_valid ? mem_o_wakeup0_tag   : slow_arb_tag;
            assign wk_data_bus[1]  = mem0_raw_valid ? mem_o_wakeup0_data  : slow_arb_data;

            if (P_NUM_ALU >= 2) begin : g_wk_alu1_merged
                assign wk_valid_bus[p_num_wakeup-1] = ex1_o_ex1_wb1.valid ? ex1_o_ex1_wakeup1.valid : (slow_steer_alu1 && slow_wk_en);
                assign wk_tag_bus[p_num_wakeup-1]   = ex1_o_ex1_wb1.valid ? ex1_o_ex1_wakeup1.tag   : slow_arb_tag;
                assign wk_data_bus[p_num_wakeup-1]  = ex1_o_ex1_wb1.valid ? ex1_o_ex1_wakeup1.data  : slow_arb_data;
            end
        end
    endgenerate

    generate
        if (P_NUM_MEM >= 2) begin : g_wk_mem1
            assign wk_valid_bus[2] = mem_o_wakeup1_valid;
            assign wk_tag_bus[2]   = mem_o_wakeup1_tag;
            assign wk_data_bus[2]  = mem_o_wakeup1_data;
        end
        else begin : g_no_wk_mem1
            logic unused_mem1_wk;
            assign unused_mem1_wk = mem_o_wakeup1_valid ^ (^mem_o_wakeup1_tag)
                                  ^ (^mem_o_wakeup1_rd) ^ (^mem_o_wakeup1_data);
        end
    endgenerate

    genvar g_wk;
    generate
        for (g_wk = 0; g_wk < p_num_wakeup; g_wk = g_wk + 1) begin : g_pack_wk
            assign icq_i_wk_valid[g_wk]                  = wk_valid_bus[g_wk];
            assign icq_i_wk_tag[g_wk*p_tag_w +: p_tag_w] = wk_tag_bus[g_wk];
        end
    endgenerate

    assign icq_i_ret_valid = {wb_o_sb_rel_valid2, wb_o_sb_rel_valid1, wb_o_sb_rel_valid0};
    assign icq_i_ret_tag   = {wb_o_sb_rel_tag2, wb_o_sb_rel_tag1, wb_o_sb_rel_tag0};

    // ========================================================================
    // ID -> ICQ Tag-Only Readiness Resolution (Scoreboard + ROB-Done + Wakeup)
    // Operand data is read AFTER issue in IS stage (GPR + ROB + Wakeup).
    // ========================================================================
    logic [p_issue_w-1:0]  id_rs1_re;
    logic [p_issue_w-1:0]  id_rs2_re;
    logic [4:0]            id_rs1_idx      [0:p_issue_w-1];
    logic [4:0]            id_rs2_idx      [0:p_issue_w-1];
    logic [p_issue_w-1:0]  id_rs1_busy;
    logic [p_issue_w-1:0]  id_rs2_busy;
    logic [p_issue_w-1:0]  id_rs1_intra;
    logic [p_issue_w-1:0]  id_rs2_intra;
    logic [p_tag_w-1:0]    id_rs1_tag      [0:p_issue_w-1];
    logic [p_tag_w-1:0]    id_rs2_tag      [0:p_issue_w-1];
    logic [p_issue_w-1:0]  id_rs1_rob_done;
    logic [p_issue_w-1:0]  id_rs2_rob_done;
    logic [p_issue_w-1:0]  id_rs1_from_rob;
    logic [p_issue_w-1:0]  id_rs2_from_rob;

    assign id_rs1_intra         = sb_o_rs1_intra[p_issue_w-1:0];
    assign id_rs2_intra         = sb_o_rs2_intra[p_issue_w-1:0];
    assign wb_i_rob_done_rtag0  = id_rs1_tag[0];
    assign wb_i_rob_done_rtag1  = id_rs2_tag[0];
    assign wb_i_rob_done_rtag2  = id_rs1_tag[1];
    assign wb_i_rob_done_rtag3  = id_rs2_tag[1];
    assign id_rs1_rob_done[0]   = wb_o_rob_id_rdone0;
    assign id_rs2_rob_done[0]   = wb_o_rob_id_rdone1;
    assign id_rs1_rob_done[1]   = wb_o_rob_id_rdone2;
    assign id_rs2_rob_done[1]   = wb_o_rob_id_rdone3;

    assign id_rs1_re[0]   = id_dec_uop[0].rs1_re;
    assign id_rs2_re[0]   = id_dec_uop[0].rs2_re;
    assign id_rs1_idx[0]  = id_dec_uop[0].rs1;
    assign id_rs2_idx[0]  = id_dec_uop[0].rs2;
    assign id_rs1_busy[0] = sb_o_rs1_busy0;
    assign id_rs2_busy[0] = sb_o_rs2_busy0;
    assign id_rs1_tag[0]  = sb_o_rs1_tag0;
    assign id_rs2_tag[0]  = sb_o_rs2_tag0;

    assign id_rs1_re[1]   = id_dec_uop[1].rs1_re;
    assign id_rs2_re[1]   = id_dec_uop[1].rs2_re;
    assign id_rs1_idx[1]  = id_dec_uop[1].rs1;
    assign id_rs2_idx[1]  = id_dec_uop[1].rs2;
    assign id_rs1_busy[1] = sb_o_rs1_busy1;
    assign id_rs2_busy[1] = sb_o_rs2_busy1;
    assign id_rs1_tag[1]  = sb_o_rs1_tag1;
    assign id_rs2_tag[1]  = sb_o_rs2_tag1;

    p8_pkg::dec_uop_t      dec_uop   [0:p_issue_w-1];
    logic [p_tag_w-1:0]    alloc_tag [0:p_issue_w-1];
    logic [p_issue_w-1:0]  base_rs1_rdy;
    logic [p_issue_w-1:0]  base_rs2_rdy;

    assign dec_uop[0]   = id_dec_uop[0];
    assign dec_uop[1]   = id_dec_uop[1];
    assign alloc_tag[0] = wb_o_alloc0_id;
    assign alloc_tag[1] = wb_o_alloc1_id;

    generate
        if (P_CORE_W >= 3) begin : g_id_lane2
            assign wb_i_rob_done_rtag4 = id_rs1_tag[2];
            assign wb_i_rob_done_rtag5 = id_rs2_tag[2];
            assign id_rs1_rob_done[2]  = wb_o_rob_id_rdone4;
            assign id_rs2_rob_done[2]  = wb_o_rob_id_rdone5;
            assign id_rs1_re[2]        = id_dec_uop[2].rs1_re;
            assign id_rs2_re[2]        = id_dec_uop[2].rs2_re;
            assign id_rs1_idx[2]       = id_dec_uop[2].rs1;
            assign id_rs2_idx[2]       = id_dec_uop[2].rs2;
            assign id_rs1_busy[2]      = sb_o_rs1_busy2;
            assign id_rs2_busy[2]      = sb_o_rs2_busy2;
            assign id_rs1_tag[2]       = sb_o_rs1_tag2;
            assign id_rs2_tag[2]       = sb_o_rs2_tag2;
            assign dec_uop[2]          = id_dec_uop[2];
            assign alloc_tag[2]        = wb_o_alloc2_id;
        end
        else begin : g_no_id_lane2
            assign wb_i_rob_done_rtag4 = {p_tag_w{1'b0}};
            assign wb_i_rob_done_rtag5 = {p_tag_w{1'b0}};
            logic unused_id_lane2;
            assign unused_id_lane2 = wb_o_rob_id_rdone4 ^ wb_o_rob_id_rdone5
                                   ^ sb_o_rs1_busy2 ^ sb_o_rs2_busy2
                                   ^ (^sb_o_rs1_tag2) ^ (^sb_o_rs2_tag2)
                                   ^ sb_o_rs1_intra[2] ^ sb_o_rs2_intra[2];
        end
    endgenerate

    genvar g_l;
    generate
        for (g_l = 0; g_l < p_issue_w; g_l = g_l + 1) begin : g_id_op_res
            logic rs1_wk_hit;
            logic rs2_wk_hit;
            logic rs1_rob_hit;
            logic rs2_rob_hit;

            assign rs1_rob_hit = (!id_rs1_intra[g_l]) && id_rs1_busy[g_l] && id_rs1_rob_done[g_l];
            assign rs2_rob_hit = (!id_rs2_intra[g_l]) && id_rs2_busy[g_l] && id_rs2_rob_done[g_l];

            always_comb begin
                rs1_wk_hit = 1'b0;
                for (int w = 0; w < p_num_wakeup; w = w + 1) begin
                    if ((!id_rs1_intra[g_l]) && wk_valid_bus[w] && (wk_tag_bus[w] == id_rs1_tag[g_l])) begin
                        rs1_wk_hit = 1'b1;
                    end
                end
            end

            always_comb begin
                rs2_wk_hit = 1'b0;
                for (int w = 0; w < p_num_wakeup; w = w + 1) begin
                    if ((!id_rs2_intra[g_l]) && wk_valid_bus[w] && (wk_tag_bus[w] == id_rs2_tag[g_l])) begin
                        rs2_wk_hit = 1'b1;
                    end
                end
            end

            assign base_rs1_rdy[g_l] =
                (!id_rs1_re[g_l]) || (id_rs1_idx[g_l] == 5'd0) || (!id_rs1_busy[g_l]) || rs1_wk_hit || rs1_rob_hit;
            assign base_rs2_rdy[g_l] =
                (!id_rs2_re[g_l]) || (id_rs2_idx[g_l] == 5'd0) || (!id_rs2_busy[g_l]) || rs2_wk_hit || rs2_rob_hit;
            assign id_rs1_from_rob[g_l] = id_rs1_re[g_l] && (id_rs1_idx[g_l] != 5'd0) && id_rs1_busy[g_l];
            assign id_rs2_from_rob[g_l] = id_rs2_re[g_l] && (id_rs2_idx[g_l] != 5'd0) && id_rs2_busy[g_l];
        end
    endgenerate

    // Constant + AUIPC + Intra-Group LUI/AUIPC+ADDI Zero-Cycle Elimination (no GPR reads needed)
    logic                  zmv_elim0;
    logic                  zmv_elim1;
    logic                  zmv_elim2;
    logic [P_XLEN-1:0]     zmv_data0;
    logic [P_XLEN-1:0]     zmv_data1;
    logic [P_XLEN-1:0]     zmv_data2;

    logic [p_issue_w-1:0]  zmv_ok;
    logic [p_issue_w-1:0]  zmv_is_lui_d;
    logic [p_issue_w-1:0]  zmv_is_auipc_d;
    logic [p_issue_w-1:0]  zmv_is_li_d;
    logic [p_issue_w-1:0]  zmv_is_addi_d;
    logic [p_issue_w-1:0]  zmv_is_const_d;
    logic [P_XLEN-1:0]     zmv_auipc_val [0:p_issue_w-1];

    logic                  zmv_wr0;
    logic                  zmv_wr1;
    logic                  zmv_pair1_0;
    logic [P_XLEN-1:0]     zmv_pair1_sum;
    logic [P_XLEN-1:0]     zmv_pair1_data;
    logic                  zmv_pair2_1;
    logic                  zmv_pair2_0;
    logic [P_XLEN-1:0]     zmv_pair2_base;
    logic [P_XLEN-1:0]     zmv_pair2_sum;
    logic [P_XLEN-1:0]     zmv_pair2_data;

    generate
        if (P_ENABLE_ZMV) begin : g_zmv_all
            for (genvar g_z = 0; g_z < p_issue_w; g_z = g_z + 1) begin : g_zmv_dec
                assign zmv_ok[g_z]         = dec_uop[g_z].valid && (!dec_uop[g_z].exc_valid) && (!dec_uop[g_z].is_serial)
                                          && (dec_uop[g_z].fu == p8_pkg::FU_ALU);
                assign zmv_is_lui_d[g_z]   = zmv_ok[g_z] && (dec_uop[g_z].alu_op == p8_pkg::ALU_LUI);
                assign zmv_is_auipc_d[g_z] = zmv_ok[g_z] && (dec_uop[g_z].alu_op == p8_pkg::ALU_AUIPC);
                assign zmv_is_li_d[g_z]    = zmv_ok[g_z] && (dec_uop[g_z].alu_op == p8_pkg::ALU_ADD)
                                          && (!dec_uop[g_z].is_word_op) && dec_uop[g_z].use_imm && (dec_uop[g_z].rs1 == 5'd0);
                assign zmv_is_addi_d[g_z]  = zmv_ok[g_z] && (dec_uop[g_z].alu_op == p8_pkg::ALU_ADD)
                                          && dec_uop[g_z].use_imm && (dec_uop[g_z].rs1 != 5'd0);
                assign zmv_is_const_d[g_z] = zmv_is_lui_d[g_z] || zmv_is_auipc_d[g_z] || zmv_is_li_d[g_z];
                assign zmv_auipc_val[g_z]  = dec_uop[g_z].pc + dec_uop[g_z].imm;
            end

            assign zmv_elim0      = zmv_is_const_d[0];
            assign zmv_data0      = zmv_is_auipc_d[0] ? zmv_auipc_val[0] : dec_uop[0].imm;
            assign zmv_wr0        = disp_fire0 && dec_uop[0].rd_we && (!dec_uop[0].exc_valid) && (dec_uop[0].rd != 5'd0);

            assign zmv_pair1_0    = zmv_is_addi_d[1] && zmv_wr0 && zmv_elim0 && (dec_uop[1].rs1 == dec_uop[0].rd);
            assign zmv_pair1_sum  = zmv_data0 + dec_uop[1].imm;
            assign zmv_pair1_data = dec_uop[1].is_word_op ? {{(P_XLEN-32){zmv_pair1_sum[31]}}, zmv_pair1_sum[31:0]} : zmv_pair1_sum;
            assign zmv_elim1      = zmv_is_const_d[1] || zmv_pair1_0;
            assign zmv_data1      = zmv_is_auipc_d[1] ? zmv_auipc_val[1] :
                                    zmv_pair1_0       ? zmv_pair1_data   : dec_uop[1].imm;
            assign zmv_wr1        = disp_fire1 && dec_uop[1].rd_we && (!dec_uop[1].exc_valid) && (dec_uop[1].rd != 5'd0);

            if (P_CORE_W >= 3) begin : g_zmv_l2
                logic raw2_hit1;
                assign raw2_hit1      = zmv_wr1 && (dec_uop[2].rs1 == dec_uop[1].rd);
                assign zmv_pair2_1    = zmv_is_addi_d[2] && raw2_hit1 && zmv_elim1;
                assign zmv_pair2_0    = zmv_is_addi_d[2] && (!raw2_hit1) && zmv_wr0 && zmv_elim0 && (dec_uop[2].rs1 == dec_uop[0].rd);
                assign zmv_pair2_base = zmv_pair2_1 ? zmv_data1 : zmv_data0;
                assign zmv_pair2_sum  = zmv_pair2_base + dec_uop[2].imm;
                assign zmv_pair2_data = dec_uop[2].is_word_op ? {{(P_XLEN-32){zmv_pair2_sum[31]}}, zmv_pair2_sum[31:0]} : zmv_pair2_sum;
                assign zmv_elim2      = zmv_is_const_d[2] || zmv_pair2_1 || zmv_pair2_0;
                assign zmv_data2      = zmv_is_auipc_d[2]            ? zmv_auipc_val[2] :
                                        (zmv_pair2_1 || zmv_pair2_0) ? zmv_pair2_data   : dec_uop[2].imm;
            end
            else begin : g_no_zmv_l2
                assign zmv_pair2_1    = 1'b0;
                assign zmv_pair2_0    = 1'b0;
                assign zmv_pair2_base = {P_XLEN{1'b0}};
                assign zmv_pair2_sum  = {P_XLEN{1'b0}};
                assign zmv_pair2_data = {P_XLEN{1'b0}};
                assign zmv_elim2      = 1'b0;
                assign zmv_data2      = {P_XLEN{1'b0}};
            end
        end
        else begin : g_no_zmv_all
            assign zmv_ok         = '0;
            assign zmv_is_lui_d   = '0;
            assign zmv_is_auipc_d = '0;
            assign zmv_is_li_d    = '0;
            assign zmv_is_addi_d  = '0;
            assign zmv_is_const_d = '0;
            for (genvar g_z = 0; g_z < p_issue_w; g_z = g_z + 1) begin : g_zmv_zero
                assign zmv_auipc_val[g_z] = {P_XLEN{1'b0}};
            end
            assign zmv_wr0        = 1'b0;
            assign zmv_wr1        = 1'b0;
            assign zmv_pair1_0    = 1'b0;
            assign zmv_pair1_sum  = {P_XLEN{1'b0}};
            assign zmv_pair1_data = {P_XLEN{1'b0}};
            assign zmv_pair2_1    = 1'b0;
            assign zmv_pair2_0    = 1'b0;
            assign zmv_pair2_base = {P_XLEN{1'b0}};
            assign zmv_pair2_sum  = {P_XLEN{1'b0}};
            assign zmv_pair2_data = {P_XLEN{1'b0}};
            assign zmv_elim0      = 1'b0;
            assign zmv_data0      = {P_XLEN{1'b0}};
            assign zmv_elim1      = 1'b0;
            assign zmv_data1      = {P_XLEN{1'b0}};
            assign zmv_elim2      = 1'b0;
            assign zmv_data2      = {P_XLEN{1'b0}};
        end
    endgenerate

    // Intra-group RAW readiness boost when producer lane was ZMV-eliminated into ROB
    logic [p_issue_w-1:0] eff_rs1_rdy;
    logic [p_issue_w-1:0] eff_rs2_rdy;
    assign eff_rs1_rdy[0] = base_rs1_rdy[0];
    assign eff_rs2_rdy[0] = base_rs2_rdy[0];
    assign eff_rs1_rdy[1] = base_rs1_rdy[1] || (id_rs1_re[1] && zmv_wr0 && zmv_elim0 && (id_rs1_idx[1] == dec_uop[0].rd));
    assign eff_rs2_rdy[1] = base_rs2_rdy[1] || (id_rs2_re[1] && zmv_wr0 && zmv_elim0 && (id_rs2_idx[1] == dec_uop[0].rd));

    generate
        if (P_CORE_W >= 3) begin : g_eff_rdy_l2
            logic r2_s1_h1, r2_s1_h0, r2_s2_h1, r2_s2_h0;
            assign r2_s1_h1       = id_rs1_re[2] && zmv_wr1 && (id_rs1_idx[2] == dec_uop[1].rd);
            assign r2_s1_h0       = id_rs1_re[2] && zmv_wr0 && (id_rs1_idx[2] == dec_uop[0].rd);
            assign r2_s2_h1       = id_rs2_re[2] && zmv_wr1 && (id_rs2_idx[2] == dec_uop[1].rd);
            assign r2_s2_h0       = id_rs2_re[2] && zmv_wr0 && (id_rs2_idx[2] == dec_uop[0].rd);
            assign eff_rs1_rdy[2] = base_rs1_rdy[2] || (r2_s1_h1 && zmv_elim1) || ((!r2_s1_h1) && r2_s1_h0 && zmv_elim0);
            assign eff_rs2_rdy[2] = base_rs2_rdy[2] || (r2_s2_h1 && zmv_elim1) || ((!r2_s2_h1) && r2_s2_h0 && zmv_elim0);
        end
    endgenerate

    logic unused_zmv_pre;
    assign unused_zmv_pre = (^id_zmv_base_ok) ^ (^id_zmv_is_lui) ^ (^id_zmv_is_addi) ^ (^id_zmv_is_const)
                          ^ (^dec_o_is_zero_mv)
                          ^ (^id_raw_rs1[0]) ^ (^id_raw_rs1[1])
                          ^ (^id_raw_rs2[0]) ^ (^id_raw_rs2[1])
                          ^ (^id_raw_rd[0])  ^ (^id_raw_rd[1]);

    // Compact non-eliminated lanes into contiguous ICQ enqueue prefix
    // When P_ENABLE_ZMV == 0, disp_fire is already a contiguous prefix: direct pass-through (0 muxes!)
    generate
        if (!P_ENABLE_ZMV) begin : g_icq_enq_direct
            if (P_CORE_W >= 3) begin : g_icq_enq_dir_3w
                assign icq_i_enq_valid = {disp_fire2, disp_fire1, disp_fire0};
                for (genvar gd = 0; gd < 3; gd = gd + 1) begin : g_dir_lane
                    assign icq_i_enq_uop[gd*p_uop_w +: p_uop_w]     = f_pack_icq_uop(dec_uop[gd]);
                    assign icq_i_enq_tag[gd*p_tag_w +: p_tag_w]     = alloc_tag[gd];
                    assign icq_i_enq_rs1_tag[gd*p_tag_w +: p_tag_w] = id_rs1_tag[gd];
                    assign icq_i_enq_rs2_tag[gd*p_tag_w +: p_tag_w] = id_rs2_tag[gd];
                    assign icq_i_enq_rs1_rdy[gd]                    = eff_rs1_rdy[gd];
                    assign icq_i_enq_rs2_rdy[gd]                    = eff_rs2_rdy[gd];
                    assign icq_i_enq_rs1_from_rob[gd]               = id_rs1_from_rob[gd];
                    assign icq_i_enq_rs2_from_rob[gd]               = id_rs2_from_rob[gd];
                end
                logic unused_raw_2;
                assign unused_raw_2 = (^id_raw_rs1[2]) ^ (^id_raw_rs2[2]) ^ (^id_raw_rd[2]);
            end
            else begin : g_icq_enq_dir_2w
                assign icq_i_enq_valid = {disp_fire1, disp_fire0};
                for (genvar gd = 0; gd < 2; gd = gd + 1) begin : g_dir_lane
                    assign icq_i_enq_uop[gd*p_uop_w +: p_uop_w]     = f_pack_icq_uop(dec_uop[gd]);
                    assign icq_i_enq_tag[gd*p_tag_w +: p_tag_w]     = alloc_tag[gd];
                    assign icq_i_enq_rs1_tag[gd*p_tag_w +: p_tag_w] = id_rs1_tag[gd];
                    assign icq_i_enq_rs2_tag[gd*p_tag_w +: p_tag_w] = id_rs2_tag[gd];
                    assign icq_i_enq_rs1_rdy[gd]                    = eff_rs1_rdy[gd];
                    assign icq_i_enq_rs2_rdy[gd]                    = eff_rs2_rdy[gd];
                    assign icq_i_enq_rs1_from_rob[gd]               = id_rs1_from_rob[gd];
                    assign icq_i_enq_rs2_from_rob[gd]               = id_rs2_from_rob[gd];
                end
            end
        end
        else if (P_CORE_W >= 3) begin : g_icq_enq_3w
            logic [2:0] enq_raw_v;
            logic       enq_s0_v, enq_s1_v, enq_s2_v;
            logic       enq_s0_use0, enq_s0_use1, enq_s1_use1;

            assign enq_raw_v[0] = disp_fire0 && (!zmv_elim0);
            assign enq_raw_v[1] = disp_fire1 && (!zmv_elim1);
            assign enq_raw_v[2] = disp_fire2 && (!zmv_elim2);

            assign enq_s0_v     = enq_raw_v[0] || enq_raw_v[1] || enq_raw_v[2];
            assign enq_s1_v     = (enq_raw_v[0] && enq_raw_v[1])
                               || (enq_raw_v[0] && enq_raw_v[2])
                               || (enq_raw_v[1] && enq_raw_v[2]);
            assign enq_s2_v     = enq_raw_v[0] && enq_raw_v[1] && enq_raw_v[2];

            assign enq_s0_use0  = enq_raw_v[0];
            assign enq_s0_use1  = (!enq_raw_v[0]) && enq_raw_v[1];
            assign enq_s1_use1  = enq_raw_v[0] && enq_raw_v[1];

            assign icq_i_enq_valid = {enq_s2_v, enq_s1_v, enq_s0_v};

            assign icq_i_enq_uop[0*p_uop_w +: p_uop_w]     = enq_s0_use0 ? f_pack_icq_uop(dec_uop[0]) : enq_s0_use1 ? f_pack_icq_uop(dec_uop[1]) : f_pack_icq_uop(dec_uop[2]);
            assign icq_i_enq_uop[1*p_uop_w +: p_uop_w]     = enq_s1_use1 ? f_pack_icq_uop(dec_uop[1]) : f_pack_icq_uop(dec_uop[2]);
            assign icq_i_enq_uop[2*p_uop_w +: p_uop_w]     = f_pack_icq_uop(dec_uop[2]);

            assign icq_i_enq_tag[0*p_tag_w +: p_tag_w]     = enq_s0_use0 ? alloc_tag[0] : enq_s0_use1 ? alloc_tag[1] : alloc_tag[2];
            assign icq_i_enq_tag[1*p_tag_w +: p_tag_w]     = enq_s1_use1 ? alloc_tag[1] : alloc_tag[2];
            assign icq_i_enq_tag[2*p_tag_w +: p_tag_w]     = alloc_tag[2];

            assign icq_i_enq_rs1_tag[0*p_tag_w +: p_tag_w] = enq_s0_use0 ? id_rs1_tag[0] : enq_s0_use1 ? id_rs1_tag[1] : id_rs1_tag[2];
            assign icq_i_enq_rs1_tag[1*p_tag_w +: p_tag_w] = enq_s1_use1 ? id_rs1_tag[1] : id_rs1_tag[2];
            assign icq_i_enq_rs1_tag[2*p_tag_w +: p_tag_w] = id_rs1_tag[2];

            assign icq_i_enq_rs2_tag[0*p_tag_w +: p_tag_w] = enq_s0_use0 ? id_rs2_tag[0] : enq_s0_use1 ? id_rs2_tag[1] : id_rs2_tag[2];
            assign icq_i_enq_rs2_tag[1*p_tag_w +: p_tag_w] = enq_s1_use1 ? id_rs2_tag[1] : id_rs2_tag[2];
            assign icq_i_enq_rs2_tag[2*p_tag_w +: p_tag_w] = id_rs2_tag[2];

            assign icq_i_enq_rs1_rdy[0]      = enq_s0_use0 ? eff_rs1_rdy[0]     : enq_s0_use1 ? eff_rs1_rdy[1]     : eff_rs1_rdy[2];
            assign icq_i_enq_rs1_rdy[1]      = enq_s1_use1 ? eff_rs1_rdy[1]     : eff_rs1_rdy[2];
            assign icq_i_enq_rs1_rdy[2]      = eff_rs1_rdy[2];

            assign icq_i_enq_rs2_rdy[0]      = enq_s0_use0 ? eff_rs2_rdy[0]     : enq_s0_use1 ? eff_rs2_rdy[1]     : eff_rs2_rdy[2];
            assign icq_i_enq_rs2_rdy[1]      = enq_s1_use1 ? eff_rs2_rdy[1]     : eff_rs2_rdy[2];
            assign icq_i_enq_rs2_rdy[2]      = eff_rs2_rdy[2];

            assign icq_i_enq_rs1_from_rob[0] = enq_s0_use0 ? id_rs1_from_rob[0] : enq_s0_use1 ? id_rs1_from_rob[1] : id_rs1_from_rob[2];
            assign icq_i_enq_rs1_from_rob[1] = enq_s1_use1 ? id_rs1_from_rob[1] : id_rs1_from_rob[2];
            assign icq_i_enq_rs1_from_rob[2] = id_rs1_from_rob[2];

            assign icq_i_enq_rs2_from_rob[0] = enq_s0_use0 ? id_rs2_from_rob[0] : enq_s0_use1 ? id_rs2_from_rob[1] : id_rs2_from_rob[2];
            assign icq_i_enq_rs2_from_rob[1] = enq_s1_use1 ? id_rs2_from_rob[1] : id_rs2_from_rob[2];
            assign icq_i_enq_rs2_from_rob[2] = id_rs2_from_rob[2];

            logic unused_raw_2;
            assign unused_raw_2 = (^id_raw_rs1[2]) ^ (^id_raw_rs2[2]) ^ (^id_raw_rd[2]);
        end
        else begin : g_icq_enq_2w
            logic [1:0] enq_raw_v;
            logic       enq_s0_use0;
            assign enq_raw_v[0]              = disp_fire0 && (!zmv_elim0);
            assign enq_raw_v[1]              = disp_fire1 && (!zmv_elim1);
            assign enq_s0_use0               = enq_raw_v[0];
            assign icq_i_enq_valid           = {enq_raw_v[0] && enq_raw_v[1], enq_raw_v[0] || enq_raw_v[1]};
            assign icq_i_enq_uop[0*p_uop_w +: p_uop_w]     = enq_s0_use0 ? f_pack_icq_uop(dec_uop[0]) : f_pack_icq_uop(dec_uop[1]);
            assign icq_i_enq_uop[1*p_uop_w +: p_uop_w]     = f_pack_icq_uop(dec_uop[1]);
            assign icq_i_enq_tag[0*p_tag_w +: p_tag_w]     = enq_s0_use0 ? alloc_tag[0] : alloc_tag[1];
            assign icq_i_enq_tag[1*p_tag_w +: p_tag_w]     = alloc_tag[1];
            assign icq_i_enq_rs1_tag[0*p_tag_w +: p_tag_w] = enq_s0_use0 ? id_rs1_tag[0] : id_rs1_tag[1];
            assign icq_i_enq_rs1_tag[1*p_tag_w +: p_tag_w] = id_rs1_tag[1];
            assign icq_i_enq_rs2_tag[0*p_tag_w +: p_tag_w] = enq_s0_use0 ? id_rs2_tag[0] : id_rs2_tag[1];
            assign icq_i_enq_rs2_tag[1*p_tag_w +: p_tag_w] = id_rs2_tag[1];
            assign icq_i_enq_rs1_rdy[0]      = enq_s0_use0 ? eff_rs1_rdy[0]     : eff_rs1_rdy[1];
            assign icq_i_enq_rs1_rdy[1]      = eff_rs1_rdy[1];
            assign icq_i_enq_rs2_rdy[0]      = enq_s0_use0 ? eff_rs2_rdy[0]     : eff_rs2_rdy[1];
            assign icq_i_enq_rs2_rdy[1]      = eff_rs2_rdy[1];
            assign icq_i_enq_rs1_from_rob[0] = enq_s0_use0 ? id_rs1_from_rob[0] : id_rs1_from_rob[1];
            assign icq_i_enq_rs1_from_rob[1] = id_rs1_from_rob[1];
            assign icq_i_enq_rs2_from_rob[0] = enq_s0_use0 ? id_rs2_from_rob[0] : id_rs2_from_rob[1];
            assign icq_i_enq_rs2_from_rob[1] = id_rs2_from_rob[1];
        end
    endgenerate

    assign icq_i_flush     = reset_boot_pending_q
                          || global_flush;

    // ========================================================================
    // IS -> EX1 / MUL_DIV / CSR_SYS / AGU Routing
    // ========================================================================
    icq_uop_t          iss_icq_uop  [0:p_issue_w-1];
    p8_pkg::dec_uop_t  iss_uop      [0:p_issue_w-1];
    logic [p_tag_w-1:0] iss_tag     [0:p_issue_w-1];
    logic [P_XLEN-1:0] iss_rs1_data [0:p_issue_w-1];
    logic [P_XLEN-1:0] iss_rs2_data [0:p_issue_w-1];

    logic [p_tag_w-1:0] iss_rs1_tag      [0:p_issue_w-1];
    logic [p_tag_w-1:0] iss_rs2_tag      [0:p_issue_w-1];
    logic [P_XLEN-1:0]  iss_rs1_gpr      [0:p_issue_w-1];
    logic [P_XLEN-1:0]  iss_rs2_gpr      [0:p_issue_w-1];
    logic [P_XLEN-1:0]  iss_rs1_rob_data [0:p_issue_w-1];
    logic [P_XLEN-1:0]  iss_rs2_rob_data [0:p_issue_w-1];

    generate
        for (genvar g_is = 0; g_is < p_issue_w; g_is = g_is + 1) begin : g_iss_unpack
            assign iss_icq_uop[g_is] = icq_o_iss_uop[g_is*p_uop_w +: p_uop_w];
            assign iss_uop[g_is]     = f_unpack_icq_uop(iss_icq_uop[g_is]);
            assign iss_tag[g_is]     = icq_o_iss_tag[g_is*p_tag_w +: p_tag_w];
            assign iss_rs1_tag[g_is] = icq_o_iss_rs1_tag[g_is*p_tag_w +: p_tag_w];
            assign iss_rs2_tag[g_is] = icq_o_iss_rs2_tag[g_is*p_tag_w +: p_tag_w];
        end
    endgenerate

    assign gpr_i_raddr0        = iss_uop[0].rs1_re ? iss_uop[0].rs1 : 5'd0;
    assign gpr_i_raddr1        = iss_uop[0].rs2_re ? iss_uop[0].rs2 : 5'd0;
    assign gpr_i_raddr2        = iss_uop[1].rs1_re ? iss_uop[1].rs1 : 5'd0;
    assign gpr_i_raddr3        = iss_uop[1].rs2_re ? iss_uop[1].rs2 : 5'd0;
    assign iss_rs1_gpr[0]      = gpr_o_rdata0;
    assign iss_rs2_gpr[0]      = gpr_o_rdata1;
    assign iss_rs1_gpr[1]      = gpr_o_rdata2;
    assign iss_rs2_gpr[1]      = gpr_o_rdata3;

    assign wb_i_rob_rtag0      = iss_rs1_tag[0];
    assign wb_i_rob_rtag1      = iss_rs2_tag[0];
    assign wb_i_rob_rtag2      = iss_rs1_tag[1];
    assign wb_i_rob_rtag3      = iss_rs2_tag[1];
    assign iss_rs1_rob_data[0] = wb_o_rob_rdata0;
    assign iss_rs2_rob_data[0] = wb_o_rob_rdata1;
    assign iss_rs1_rob_data[1] = wb_o_rob_rdata2;
    assign iss_rs2_rob_data[1] = wb_o_rob_rdata3;

    generate
        if (P_CORE_W >= 3) begin : g_iss_lane2
            assign gpr_i_raddr4        = iss_uop[2].rs1_re ? iss_uop[2].rs1 : 5'd0;
            assign gpr_i_raddr5        = iss_uop[2].rs2_re ? iss_uop[2].rs2 : 5'd0;
            assign iss_rs1_gpr[2]      = gpr_o_rdata4;
            assign iss_rs2_gpr[2]      = gpr_o_rdata5;
            assign wb_i_rob_rtag4      = iss_rs1_tag[2];
            assign wb_i_rob_rtag5      = iss_rs2_tag[2];
            assign iss_rs1_rob_data[2] = wb_o_rob_rdata4;
            assign iss_rs2_rob_data[2] = wb_o_rob_rdata5;
        end
        else begin : g_no_iss_lane2
            assign gpr_i_raddr4        = 5'd0;
            assign gpr_i_raddr5        = 5'd0;
            assign wb_i_rob_rtag4      = {p_tag_w{1'b0}};
            assign wb_i_rob_rtag5      = {p_tag_w{1'b0}};
            logic unused_iss_lane2;
            assign unused_iss_lane2    = (^gpr_o_rdata4) ^ (^gpr_o_rdata5)
                                       ^ (^wb_o_rob_rdata4) ^ (^wb_o_rob_rdata5);
        end
    endgenerate

    logic unused_iss_rob_rdone;
    assign unused_iss_rob_rdone = wb_o_rob_rdone0 ^ wb_o_rob_rdone1 ^ wb_o_rob_rdone2
                                ^ wb_o_rob_rdone3 ^ wb_o_rob_rdone4 ^ wb_o_rob_rdone5;

    genvar g_isop;
    generate
        for (g_isop = 0; g_isop < p_issue_w; g_isop = g_isop + 1) begin : g_is_op_rd
            logic                    r1_nz;
            logic                    r2_nz;
            logic                    r1_from_rob;
            logic                    r2_from_rob;
            logic [p_num_wakeup-1:0] r1_wk_m;
            logic [p_num_wakeup-1:0] r2_wk_m;
            logic                    r1_use_wk;
            logic                    r2_use_wk;
            logic [P_XLEN-1:0]       r1_base_val;
            logic [P_XLEN-1:0]       r2_base_val;
            logic [P_XLEN-1:0]       r1_wk_val;
            logic [P_XLEN-1:0]       r2_wk_val;

            assign r1_nz       = iss_uop[g_isop].rs1_re;
            assign r2_nz       = iss_uop[g_isop].rs2_re;
            assign r1_from_rob = r1_nz && icq_o_iss_rs1_from_rob[g_isop];
            assign r2_from_rob = r2_nz && icq_o_iss_rs2_from_rob[g_isop];

            for (genvar gw = 0; gw < p_num_wakeup; gw = gw + 1) begin : g_isop_wk
                assign r1_wk_m[gw] = wk_valid_bus[gw] && (wk_tag_bus[gw] == iss_rs1_tag[g_isop]);
                assign r2_wk_m[gw] = wk_valid_bus[gw] && (wk_tag_bus[gw] == iss_rs2_tag[g_isop]);
            end

            if (p_num_wakeup == 3) begin : g_wk_mux_3_factored
                // 2-LUT factored 5:1 bypass tree: Stage 0 = {wk0, rob, gpr} (1 LUT5/bit), Stage 1 = {wk2, wk1, s0} (1 LUT5/bit)
                logic r1_w0, r1_w1, r1_w2;
                logic r2_w0, r2_w1, r2_w2;
                assign r1_w0 = r1_from_rob && r1_wk_m[0];
                assign r1_w1 = r1_from_rob && r1_wk_m[1];
                assign r1_w2 = r1_from_rob && r1_wk_m[2];
                assign r2_w0 = r2_from_rob && r2_wk_m[0];
                assign r2_w1 = r2_from_rob && r2_wk_m[1];
                assign r2_w2 = r2_from_rob && r2_wk_m[2];

                assign r1_base_val = r1_w0 ? wk_data_bus[0] : (r1_from_rob ? iss_rs1_rob_data[g_isop] : iss_rs1_gpr[g_isop]);
                assign r2_base_val = r2_w0 ? wk_data_bus[0] : (r2_from_rob ? iss_rs2_rob_data[g_isop] : iss_rs2_gpr[g_isop]);

                assign iss_rs1_data[g_isop] = r1_w2 ? wk_data_bus[2] : (r1_w1 ? wk_data_bus[1] : r1_base_val);
                assign iss_rs2_data[g_isop] = r2_w2 ? wk_data_bus[2] : (r2_w1 ? wk_data_bus[1] : r2_base_val);

                assign r1_use_wk = 1'b0;
                assign r2_use_wk = 1'b0;
                assign r1_wk_val = {P_XLEN{1'b0}};
                assign r2_wk_val = {P_XLEN{1'b0}};
            end
            else begin : g_wk_mux_gen
                assign r1_use_wk   = r1_from_rob && (|r1_wk_m);
                assign r2_use_wk   = r2_from_rob && (|r2_wk_m);
                assign r1_base_val = r1_from_rob ? iss_rs1_rob_data[g_isop] : iss_rs1_gpr[g_isop];
                assign r2_base_val = r2_from_rob ? iss_rs2_rob_data[g_isop] : iss_rs2_gpr[g_isop];

                if (p_num_wakeup == 2) begin : g_wk_mux_2
                    assign r1_wk_val = r1_wk_m[1] ? wk_data_bus[1] : wk_data_bus[0];
                    assign r2_wk_val = r2_wk_m[1] ? wk_data_bus[1] : wk_data_bus[0];
                end
                else begin : g_wk_mux_n
                    always_comb begin
                        r1_wk_val = wk_data_bus[0];
                        r2_wk_val = wk_data_bus[0];
                        for (int w = 1; w < p_num_wakeup; w = w + 1) begin
                            if (r1_wk_m[w]) r1_wk_val = wk_data_bus[w];
                            if (r2_wk_m[w]) r2_wk_val = wk_data_bus[w];
                        end
                    end
                end

                assign iss_rs1_data[g_isop] = r1_use_wk ? r1_wk_val : r1_base_val;
                assign iss_rs2_data[g_isop] = r2_use_wk ? r2_wk_val : r2_base_val;
            end
        end
    endgenerate

    function automatic logic [1:0] f_enc_ex1_byp(input logic [2:0] oh);
        if (oh[0])                           return 2'd1;
        else if ((P_NUM_ALU >= 2) && oh[1])  return 2'd2;
        else if (P_ENABLE_LATE_ALU && oh[2]) return 2'd3;
        else                                 return 2'd0;
    endfunction

    function automatic logic [P_XLEN-1:0] f_ex1_byp4(
        input logic [1:0]        sel,
        input logic [P_XLEN-1:0] reg_v,
        input logic [P_XLEN-1:0] wb0_v,
        input logic [P_XLEN-1:0] wb1_v,
        input logic [P_XLEN-1:0] late_v
    );
        if (!P_ENABLE_LATE_ALU) begin
            if (P_NUM_ALU >= 2) begin
                return sel[1] ? wb1_v : (sel[0] ? wb0_v : reg_v);
            end
            else begin
                return sel[0] ? wb0_v : reg_v;
            end
        end
        else begin
            case (sel)
                2'd1:    return wb0_v;
                2'd2:    return (P_NUM_ALU >= 2) ? wb1_v : reg_v;
                2'd3:    return late_v;
                default: return reg_v;
            endcase
        end
    endfunction

    logic [1:0] iss_rs1_ex1_byp [0:p_issue_w-1];
    logic [1:0] iss_rs2_ex1_byp [0:p_issue_w-1];
    generate
        for (genvar g_eb = 0; g_eb < p_issue_w; g_eb = g_eb + 1) begin : g_iss_ex1_byp
            assign iss_rs1_ex1_byp[g_eb] = f_enc_ex1_byp(icq_o_iss_rs1_ex1_byp[g_eb*3 +: 3]);
            assign iss_rs2_ex1_byp[g_eb] = f_enc_ex1_byp(icq_o_iss_rs2_ex1_byp[g_eb*3 +: 3]);
        end
    endgenerate

    // IS -> EX1 Pipeline Registers (ALU0 / ALU1 / BRU / AGU0 / AGU1)
    logic               iss_ex1_alu0_valid_q;
    logic [p_tag_w-1:0] iss_ex1_alu0_tag_q;
    logic [4:0]         iss_ex1_alu0_rd_q;
    logic               iss_ex1_alu0_rd_we_q;
    logic [3:0]         iss_ex1_alu0_op_q;
    logic [4:0]         iss_ex1_alu0_z_op_q;
    logic               iss_ex1_alu0_is_word_op_q;
    logic [P_XLEN-1:0]  iss_ex1_alu0_op_a_q;
    logic [P_XLEN-1:0]  iss_ex1_alu0_op_b_q;
    logic [1:0]         iss_ex1_alu0_op_a_byp_q;
    logic [1:0]         iss_ex1_alu0_op_b_byp_q;

    logic               iss_ex1_alu1_valid_q;
    logic [p_tag_w-1:0] iss_ex1_alu1_tag_q;
    logic [4:0]         iss_ex1_alu1_rd_q;
    logic               iss_ex1_alu1_rd_we_q;
    logic [3:0]         iss_ex1_alu1_op_q;
    logic [4:0]         iss_ex1_alu1_z_op_q;
    logic               iss_ex1_alu1_is_word_op_q;
    logic [P_XLEN-1:0]  iss_ex1_alu1_op_a_q;
    logic [P_XLEN-1:0]  iss_ex1_alu1_op_b_q;
    logic [1:0]         iss_ex1_alu1_op_a_byp_q;
    logic [1:0]         iss_ex1_alu1_op_b_byp_q;

    logic               iss_ex1_bru_valid_q;
    logic [p_tag_w-1:0] iss_ex1_bru_tag_q;
    logic [4:0]         iss_ex1_bru_rd_q;
    logic               iss_ex1_bru_rd_we_q;
    logic [3:0]         iss_ex1_bru_op_q;
    logic               iss_ex1_bru_is_rvc_q;
    logic [p_pc_comp_w-1:0] iss_ex1_bru_pc_q;
    logic [P_XLEN-1:0]      iss_ex1_bru_rs1_q;
    logic [P_XLEN-1:0]      iss_ex1_bru_rs2_q;
    logic [1:0]             iss_ex1_bru_rs1_byp_q;
    logic [1:0]             iss_ex1_bru_rs2_byp_q;
    logic [20:0]            iss_ex1_bru_imm_q;
    logic                   iss_ex1_bru_pred_taken_q;
    logic [p_pc_comp_w-1:0] iss_ex1_bru_pred_target_q;



    // Late-ALU / Late-BRU 1-cycle issue register + 2-entry speculative replay buffer
    typedef struct packed {
        logic [p_tag_w-1:0] tag;
        logic [4:0]         rd;
        logic               rd_we;
        logic [3:0]         op;
        logic               is_word_op;
        logic [P_XLEN-1:0]  op_a;
        logic [P_XLEN-1:0]  op_b;
        logic               r1_rdy;
        logic [p_tag_w-1:0] r1_tag;
        logic               r2_rdy;
        logic [p_tag_w-1:0] r2_tag;
        logic               is_branch;
        logic [3:0]         bru_op;
        logic               pred_taken;
        logic [P_XLEN-1:0]  pc;
        logic [P_XLEN-1:0]  taken_pc;
        logic [P_XLEN-1:0]  fall_pc;
        logic               tgt_mismatch;
    } late_rpl_entry_t;

    logic               late_iss_valid_q;
    logic [p_tag_w-1:0] late_iss_tag_q;
    logic [4:0]         late_iss_rd_q;
    logic               late_iss_rd_we_q;
    logic [3:0]         late_iss_op_q;
    logic               late_iss_is_word_op_q;
    logic [P_XLEN-1:0]  late_iss_op_a_q;
    logic [P_XLEN-1:0]  late_iss_op_b_q;
    logic               late_iss_use_ld0_a_q;
    logic               late_iss_use_ld0_b_q;
    logic               late_iss_use_ld1_a_q;
    logic               late_iss_use_ld1_b_q;
    logic [p_tag_w-1:0] late_iss_ld0_tag_q;
    logic [p_tag_w-1:0] late_iss_ld1_tag_q;
    logic               late_iss_is_branch_q;
    logic [3:0]         late_iss_bru_op_q;
    logic               late_iss_pred_taken_q;
    logic [P_XLEN-1:0]  late_iss_pc_q;
    logic [P_XLEN-1:0]  late_iss_imm_q;
    logic               late_iss_is_rvc_q;
    logic [P_XLEN-1:0]  late_iss_pred_target_q;

    late_rpl_entry_t    late_rpl_q [0:1];
    logic [1:0]         late_rpl_cnt_q;
    logic               late_rpl_has_br;
    logic               late_br_inflight;

    assign late_rpl_has_br  = ((late_rpl_cnt_q >= 2'd1) && late_rpl_q[0].is_branch)
                           || ((late_rpl_cnt_q == 2'd2) && late_rpl_q[1].is_branch);
    assign late_br_inflight = (late_iss_valid_q && late_iss_is_branch_q) || late_rpl_has_br;

    // Backend drained check for serialized CSR/SYS in ICQ slot 0:
    // Slot 0 itself is already allocated in ROB, so older ops are drained when
    // rob_head_id == iss_tag[0] and all execution/memory pipes are idle.
    assign icq_i_backend_empty =
           (wb_o_rob_empty || (wb_o_rob_head_id == icq_o_head_tag))
        && (!muldiv_o_busy)
        && (!iss_md_valid_q)
        && (!csrsys_o_busy)
        && (!amo_pipe_busy)
        && mem_o_sbuf_empty
        && (!mem_o_mshr_busy)
        && (!mem_o_mmio_busy)
        && (!ex1_o_ex1_wb0.valid)
        && (!ex1_o_ex1_wb1.valid)
        && (!ex1_o_bru_wb.valid)
        && (!ex1_o_agu0_valid)
        && ((P_NUM_MEM < 2) || (!ex1_o_agu1_valid))
        && (!iss_ex1_alu0_valid_q)
        && (!iss_ex1_alu1_valid_q)
        && (!iss_ex1_bru_valid_q)
        && ((P_NUM_MEM < 2) || (!ex1_o_agu1_bank_replay))
        && ((P_NUM_MEM < 2) || (!agu1_rpl_valid_q))
        && (!mem_rpl_busy)
        && (!late_iss_valid_q)
        && (late_rpl_cnt_q == 2'd0)
        && (!late_alu_o_wb.valid)
        && (bru_skid_valid_q == 2'b00)
        && (late_skid_cnt_q == 2'd0);

    assign mem_rpl_busy       = (mem_rpl_count_q != {p_rpl_cnt_w{1'b0}})
                             || mem_o_replay0_valid
                             || ((P_NUM_MEM >= 2) && mem_o_replay1_valid)
                             || (mem_rpl_wait_q != 2'd0);

    assign icq_i_alu_ready[0]   = (!csrsys_o_busy);
    generate
        if (P_NUM_ALU >= 2) begin : g_alu1_rdy
            assign icq_i_alu_ready[1] = (!csrsys_o_busy);
        end
    endgenerate
    assign icq_i_bru_ready      = (bru_skid_valid_q == 2'b00) && (!csrsys_o_busy) && (!late_br_inflight);
    assign icq_i_late_alu_ready = (late_rpl_cnt_q == 2'd0) && (late_skid_cnt_q == 2'd0)
                               && (!csrsys_o_busy) && (!amo_pipe_busy);
    assign icq_i_late_bru_ready = icq_i_late_alu_ready && (!late_br_inflight);
    logic mem_ld_pipe_busy;
    assign mem_ld_pipe_busy   = (ex1_o_agu0_valid && agu0_sb_is_load_q)
                             || (ex1_o_agu1_valid && agu1_sb_is_load_q)
                             || (agu1_rpl_valid_q && agu1_rpl_is_load_q)
                             || (m1_trk_p0_s1_q.is_load && m1_trk_p0_s1_v_q)
                             || (m1_trk_p1_s1_q.is_load && m1_trk_p1_s1_v_q);

    logic unused_mem_ld_pipe_busy;
    assign unused_mem_ld_pipe_busy = mem_ld_pipe_busy;

    // Decouple store-buffer full from load issue: AGU ready gates both loads & stores,
    // while icq_i_sbuf_ready gates only stores/AMOs inside u_icq_issue.
    // Hazard guard: if an older store is in EX1->MEM1 while SBUF is full, or two stores
    // occupy EX1, or a store in MEM2 failed SBUF alloc and is about to assert replay_q,
    // block younger loads from issuing so they cannot overtake the replaying store.
    logic mem_st_ex1_busy;
    logic mem_dual_st_ex1;
    assign mem_st_ex1_busy = (ex1_o_agu0_valid && (!agu0_sb_is_load_q))
                          || ((P_NUM_MEM >= 2) && ex1_o_agu1_valid && (!agu1_sb_is_load_q));
    assign mem_dual_st_ex1 = (P_NUM_MEM >= 2)
                          && (ex1_o_agu0_valid && (!agu0_sb_is_load_q))
                          && (ex1_o_agu1_valid && (!agu1_sb_is_load_q));

    logic agu_common_rdy;
    assign agu_common_rdy     = (!mem_o_mshr_full) && (!mem_o_mmio_busy)
                             && ((P_NUM_MEM < 2) || (!ex1_o_agu1_bank_replay))
                             && (!mem_rpl_busy) && (!amo_pipe_busy)
                             && (P_ENABLE_SLOW_WB || ((!async_fifo_nonempty) && (!mem_o_async_wb_valid)))
                             && (!(mem_o_sbuf_full && mem_st_ex1_busy))
                             && (!mem_dual_st_ex1)
                             && (!mem_o_st_replay_pend)
                             && (!csrsys_o_busy);
    assign icq_i_agu_ready[0] = agu_common_rdy;
    generate
        if (P_NUM_MEM >= 2) begin : g_agu1_rdy
            assign icq_i_agu_ready[1] = agu_common_rdy;
        end
    endgenerate
    assign icq_i_sbuf_ready   = (!mem_o_sbuf_full) && (!late_br_inflight);
    assign icq_i_muldiv_ready = muldiv_o_ready && (!(iss_md_valid_q && (iss_md_funct3_q[2] || iss_md_is_clmul_q))) && (!csrsys_o_busy) && (!late_br_inflight);
    assign icq_i_csrsys_ready = csrsys_o_ready;

    // Direct decoupled ALU0, ALU1, and BRU EX1 issue routing (supports 2 ALU + 1 BRU 3-wide!)
    logic [1:0] sel_alu0_s;
    logic [1:0] sel_alu1_s;
    logic [1:0] sel_bru_s;

    assign sel_alu0_s       = icq_o_alu_slot[1:0];
    generate
        if (P_NUM_ALU >= 2) begin : g_sel_alu1
            assign sel_alu1_s = icq_o_alu_slot[3:2];
        end
        else begin : g_no_sel_alu1
            assign sel_alu1_s = 2'd0;
        end
    endgenerate
    assign sel_bru_s        = icq_o_bru_slot;

    // Pre-factor per-lane ALU op_a / op_b and 32-bit sign-extended imm before ALU0/ALU1 slot muxes
    localparam bit p_any_zext = (P_ENABLE_ZBA != 0) || (P_ENABLE_ZBB != 0)
                             || (P_ENABLE_ZBS != 0) || (P_ENABLE_ZBC != 0)
                             || (P_ENABLE_ZICOND != 0);
    logic [31:0]       iss_imm32    [0:p_issue_w-1];
    logic [P_XLEN-1:0] iss_imm64    [0:p_issue_w-1];
    generate
        for (genvar gi = 0; gi < p_issue_w; gi = gi + 1) begin : g_iss_alu_pre
            assign iss_imm32[gi] = iss_uop[gi].imm[31:0];
            assign iss_imm64[gi] = P_XLEN'(signed'(iss_imm32[gi]));
        end
    endgenerate

    p8_pkg::dec_uop_t  alu0_uop;
    logic [p_tag_w-1:0] alu0_tag;
    logic [P_XLEN-1:0] alu0_rs1;
    logic [P_XLEN-1:0] alu0_rs2;
    logic [P_XLEN-1:0] alu0_op_a;
    logic [P_XLEN-1:0] alu0_op_b;

    logic [1:0] alu0_rs1_byp;
    logic [1:0] alu0_rs2_byp;
    p8_pkg::dec_uop_t  alu1_uop;
    logic [p_tag_w-1:0] alu1_tag;
    logic [P_XLEN-1:0] alu1_rs1;
    logic [P_XLEN-1:0] alu1_rs2;
    logic [P_XLEN-1:0] alu1_op_a;
    logic [P_XLEN-1:0] alu1_op_b;
    logic [1:0]        alu1_rs1_byp;
    logic [1:0]        alu1_rs2_byp;
    p8_pkg::dec_uop_t  bru_uop;
    logic [p_tag_w-1:0] bru_tag;
    logic [P_XLEN-1:0] bru_rs1;
    logic [P_XLEN-1:0] bru_rs2;
    logic [1:0]        bru_rs1_byp;
    logic [1:0]        bru_rs2_byp;
    logic [57:0]       alu0_pay;
    logic [57:0]       alu1_pay;
    logic [57:0]       bru_pay;

    generate
        if (P_CORE_W >= 3) begin : g_slot_mux_3w
            assign alu0_uop     = (sel_alu0_s == 2'd2) ? iss_uop[2]         : (sel_alu0_s == 2'd1) ? iss_uop[1]         : iss_uop[0];
            assign alu0_tag     = (sel_alu0_s == 2'd2) ? iss_tag[2]         : (sel_alu0_s == 2'd1) ? iss_tag[1]         : iss_tag[0];
            assign alu0_rs1     = (sel_alu0_s == 2'd2) ? iss_rs1_data[2]    : (sel_alu0_s == 2'd1) ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign alu0_rs2     = (sel_alu0_s == 2'd2) ? iss_rs2_data[2]    : (sel_alu0_s == 2'd1) ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign alu0_rs1_byp = (sel_alu0_s == 2'd2) ? iss_rs1_ex1_byp[2] : (sel_alu0_s == 2'd1) ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign alu0_rs2_byp = (sel_alu0_s == 2'd2) ? iss_rs2_ex1_byp[2] : (sel_alu0_s == 2'd1) ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];

            assign alu1_uop     = sel_alu1_s[1] ? iss_uop[2]         : iss_uop[1];
            assign alu1_tag     = sel_alu1_s[1] ? iss_tag[2]         : iss_tag[1];
            assign alu1_rs1     = sel_alu1_s[1] ? iss_rs1_data[2]    : iss_rs1_data[1];
            assign alu1_rs2     = sel_alu1_s[1] ? iss_rs2_data[2]    : iss_rs2_data[1];
            assign alu1_rs1_byp = sel_alu1_s[1] ? iss_rs1_ex1_byp[2] : iss_rs1_ex1_byp[1];
            assign alu1_rs2_byp = sel_alu1_s[1] ? iss_rs2_ex1_byp[2] : iss_rs2_ex1_byp[1];

            assign bru_uop      = (sel_bru_s == 2'd2) ? iss_uop[2]          : (sel_bru_s == 2'd1) ? iss_uop[1]          : iss_uop[0];
            assign bru_tag      = (sel_bru_s == 2'd2) ? iss_tag[2]          : (sel_bru_s == 2'd1) ? iss_tag[1]          : iss_tag[0];
            assign bru_rs1      = (sel_bru_s == 2'd2) ? iss_rs1_data[2]     : (sel_bru_s == 2'd1) ? iss_rs1_data[1]     : iss_rs1_data[0];
            assign bru_rs2      = (sel_bru_s == 2'd2) ? iss_rs2_data[2]     : (sel_bru_s == 2'd1) ? iss_rs2_data[1]     : iss_rs2_data[0];
            assign bru_rs1_byp  = (sel_bru_s == 2'd2) ? iss_rs1_ex1_byp[2]  : (sel_bru_s == 2'd1) ? iss_rs1_ex1_byp[1]  : iss_rs1_ex1_byp[0];
            assign bru_rs2_byp  = (sel_bru_s == 2'd2) ? iss_rs2_ex1_byp[2]  : (sel_bru_s == 2'd1) ? iss_rs2_ex1_byp[1]  : iss_rs2_ex1_byp[0];
            assign alu0_pay     = (sel_alu0_s == 2'd2) ? iss_icq_uop[2].pay : (sel_alu0_s == 2'd1) ? iss_icq_uop[1].pay : iss_icq_uop[0].pay;
            assign alu1_pay     = sel_alu1_s[1] ? iss_icq_uop[2].pay : iss_icq_uop[1].pay;
            assign bru_pay      = (sel_bru_s == 2'd2) ? iss_icq_uop[2].pay  : (sel_bru_s == 2'd1) ? iss_icq_uop[1].pay  : iss_icq_uop[0].pay;
        end
        else begin : g_slot_mux_2w
            assign alu0_uop     = sel_alu0_s[0] ? iss_uop[1]         : iss_uop[0];
            assign alu0_tag     = sel_alu0_s[0] ? iss_tag[1]         : iss_tag[0];
            assign alu0_rs1     = sel_alu0_s[0] ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign alu0_rs2     = sel_alu0_s[0] ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign alu0_rs1_byp = sel_alu0_s[0] ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign alu0_rs2_byp = sel_alu0_s[0] ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];

            assign alu1_uop     = sel_alu1_s[0] ? iss_uop[1]         : iss_uop[0];
            assign alu1_tag     = sel_alu1_s[0] ? iss_tag[1]         : iss_tag[0];
            assign alu1_rs1     = sel_alu1_s[0] ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign alu1_rs2     = sel_alu1_s[0] ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign alu1_rs1_byp = sel_alu1_s[0] ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign alu1_rs2_byp = sel_alu1_s[0] ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];

            assign bru_uop      = sel_bru_s[0] ? iss_uop[1]          : iss_uop[0];
            assign bru_tag      = sel_bru_s[0] ? iss_tag[1]          : iss_tag[0];
            assign bru_rs1      = sel_bru_s[0] ? iss_rs1_data[1]     : iss_rs1_data[0];
            assign bru_rs2      = sel_bru_s[0] ? iss_rs2_data[1]     : iss_rs2_data[0];
            assign bru_rs1_byp  = sel_bru_s[0] ? iss_rs1_ex1_byp[1]  : iss_rs1_ex1_byp[0];
            assign bru_rs2_byp  = sel_bru_s[0] ? iss_rs2_ex1_byp[1]  : iss_rs2_ex1_byp[0];
            assign alu0_pay     = sel_alu0_s[0] ? iss_icq_uop[1].pay : iss_icq_uop[0].pay;
            assign alu1_pay     = sel_alu1_s[0] ? iss_icq_uop[1].pay : iss_icq_uop[0].pay;
            assign bru_pay      = sel_bru_s[0]  ? iss_icq_uop[1].pay : iss_icq_uop[0].pay;
            logic unused_sel_hi;
            assign unused_sel_hi = sel_alu0_s[1] ^ sel_alu1_s[1] ^ sel_bru_s[1];
        end
    endgenerate

    assign alu0_op_a = (alu0_uop.alu_op == p8_pkg::ALU_AUIPC) ? alu0_uop.pc : alu0_rs1;
    assign alu0_op_b = alu0_uop.use_imm ? P_XLEN'(signed'(alu0_uop.imm[31:0])) : alu0_rs2;
    assign alu1_op_a = (alu1_uop.alu_op == p8_pkg::ALU_AUIPC) ? alu1_uop.pc : alu1_rs1;
    assign alu1_op_b = alu1_uop.use_imm ? P_XLEN'(signed'(alu1_uop.imm[31:0])) : alu1_rs2;

    // Pure-FF early-EX1 tag wakeup for 0-bubble back-to-back ALU0/ALU1 -> EX1
    assign icq_i_ex1_wk0_valid = iss_ex1_alu0_valid_q && iss_ex1_alu0_rd_we_q && (iss_ex1_alu0_rd_q != 5'd0);
    assign icq_i_ex1_wk0_tag   = iss_ex1_alu0_tag_q;
    assign icq_i_ex1_wk1_valid = (P_NUM_ALU >= 2)
                              && iss_ex1_alu1_valid_q && iss_ex1_alu1_rd_we_q && (iss_ex1_alu1_rd_q != 5'd0);
    assign icq_i_ex1_wk1_tag   = iss_ex1_alu1_tag_q;
    // icq_i_ex1_wk2_valid/tag assigned inside g_late_alu_ctrl / g_no_late_alu_ctrl below

    // Registered IS -> EX1 pipeline outputs (severs ICQ Pick-3 from EX1 ALU/BRU)
    // with 4:1 EX1-input bypass from registered ex1_o_ex1_wb0/1.data and late_alu_o_wb.data (+1 LUT)
    assign ex1_i_alu0_valid      = iss_ex1_alu0_valid_q
                                && !(partial_rollback_fire && sb_i_kill_tag_mask[iss_ex1_alu0_tag_q]);
    assign ex1_i_alu0_tag        = iss_ex1_alu0_tag_q;
    assign ex1_i_alu0_rd         = iss_ex1_alu0_rd_q;
    assign ex1_i_alu0_rd_we      = iss_ex1_alu0_rd_we_q;
    assign ex1_i_alu0_op         = iss_ex1_alu0_op_q;
    assign ex1_i_alu0_z_op       = iss_ex1_alu0_z_op_q;
    assign ex1_i_alu0_is_word_op = iss_ex1_alu0_is_word_op_q;
    assign ex1_i_alu0_op_a       = f_ex1_byp4(iss_ex1_alu0_op_a_byp_q, iss_ex1_alu0_op_a_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data);
    assign ex1_i_alu0_op_b       = f_ex1_byp4(iss_ex1_alu0_op_b_byp_q, iss_ex1_alu0_op_b_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data);

    assign ex1_i_alu1_valid      = (P_NUM_ALU >= 2) ? (iss_ex1_alu1_valid_q
                                && !(partial_rollback_fire && sb_i_kill_tag_mask[iss_ex1_alu1_tag_q])) : 1'b0;
    assign ex1_i_alu1_tag        = (P_NUM_ALU >= 2) ? iss_ex1_alu1_tag_q        : {p_tag_w{1'b0}};
    assign ex1_i_alu1_rd         = (P_NUM_ALU >= 2) ? iss_ex1_alu1_rd_q         : 5'd0;
    assign ex1_i_alu1_rd_we      = (P_NUM_ALU >= 2) ? iss_ex1_alu1_rd_we_q      : 1'b0;
    assign ex1_i_alu1_op         = (P_NUM_ALU >= 2) ? iss_ex1_alu1_op_q         : 4'd0;
    assign ex1_i_alu1_z_op       = (P_NUM_ALU >= 2) ? iss_ex1_alu1_z_op_q       : 5'd0;
    assign ex1_i_alu1_is_word_op = (P_NUM_ALU >= 2) ? iss_ex1_alu1_is_word_op_q : 1'b0;
    assign ex1_i_alu1_op_a       = (P_NUM_ALU >= 2) ? f_ex1_byp4(iss_ex1_alu1_op_a_byp_q, iss_ex1_alu1_op_a_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data) : {P_XLEN{1'b0}};
    assign ex1_i_alu1_op_b       = (P_NUM_ALU >= 2) ? f_ex1_byp4(iss_ex1_alu1_op_b_byp_q, iss_ex1_alu1_op_b_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data) : {P_XLEN{1'b0}};

    assign ex1_i_bru_valid       = iss_ex1_bru_valid_q
                                && !(partial_rollback_fire && sb_i_kill_tag_mask[iss_ex1_bru_tag_q]);
    assign ex1_i_bru_tag         = iss_ex1_bru_tag_q;
    assign ex1_i_bru_rd          = iss_ex1_bru_rd_q;
    assign ex1_i_bru_rd_we       = iss_ex1_bru_rd_we_q;
    assign ex1_i_bru_op          = iss_ex1_bru_op_q;
    assign ex1_i_bru_is_rvc      = iss_ex1_bru_is_rvc_q;
    assign ex1_i_bru_pc          = {{(P_XLEN - p_pc_comp_w - 1){iss_ex1_bru_pc_q[p_pc_comp_w-1]}}, iss_ex1_bru_pc_q, 1'b0};
    assign ex1_i_bru_rs1_data    = f_ex1_byp4(iss_ex1_bru_rs1_byp_q, iss_ex1_bru_rs1_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data);
    assign ex1_i_bru_rs2_data    = f_ex1_byp4(iss_ex1_bru_rs2_byp_q, iss_ex1_bru_rs2_q, ex1_o_ex1_wb0.data, ex1_o_ex1_wb1.data, late_alu_o_wb.data);
    assign ex1_i_bru_imm         = P_XLEN'(signed'(iss_ex1_bru_imm_q));
    assign ex1_i_bru_pred_taken  = iss_ex1_bru_pred_taken_q;
    assign ex1_i_bru_pred_target = {{(P_XLEN - p_pc_comp_w - 1){iss_ex1_bru_pred_target_q[p_pc_comp_w-1]}}, iss_ex1_bru_pred_target_q, 1'b0};

    // ========================================================================
    // Late-ALU / Late-BRU Early-Wakeup Issue, Speculative Cancel & Replay
    // (Disabled by default when P_ENABLE_LATE_ALU = 0)
    // ========================================================================
    logic late_need_ld0;
    logic late_need_ld1;
    logic late_alu_i_tgt_mismatch;

    generate
        if (P_ENABLE_LATE_ALU) begin : g_late_alu_ctrl
            // ========================================================================
            // Late-ALU / Late-BRU Early-Wakeup Issue, Speculative Cancel & Replay
            // ========================================================================
            // Pure-FF early wakeup from EX1->MEM1 AGU loads (severs u_commit_wb/mem_rpl_pop from ICQ!)
            assign icq_i_early_wk0_valid = (!mem_rpl_busy) && (
                                           agu1_rpl_valid_q
                                           ? (agu1_rpl_is_load_q && agu1_rpl_rd_we_q && (agu1_rpl_rd_q != 5'd0))
                                           : (ex1_o_agu0_valid && agu0_sb_is_load_q && agu0_sb_rd_we_q && (agu0_sb_rd_q != 5'd0))
                                        );
            assign icq_i_early_wk0_tag   = agu1_rpl_valid_q ? agu1_rpl_tag_q : ex1_o_agu0_tag;
            assign icq_i_early_wk1_valid = (!mem_rpl_busy) && (!agu1_rpl_valid_q)
                                        && ex1_o_agu1_valid && (!ex1_o_agu1_bank_replay)
                                        && agu1_sb_is_load_q && agu1_sb_rd_we_q && (agu1_sb_rd_q != 5'd0);
            assign icq_i_early_wk1_tag   = ex1_o_agu1_tag;
            assign icq_i_ex1_wk2_valid   = (late_iss_valid_q && (!late_need_ld0) && (!late_need_ld1)
                                            && late_iss_rd_we_q && (late_iss_rd_q != 5'd0))
                                        || ((!late_iss_valid_q) && (late_rpl_cnt_q >= 2'd1)
                                            && late_rpl_q[0].r1_rdy && late_rpl_q[0].r2_rdy
                                            && late_rpl_q[0].rd_we && (late_rpl_q[0].rd != 5'd0));
            assign icq_i_ex1_wk2_tag     = late_iss_valid_q ? late_iss_tag_q : late_rpl_q[0].tag;

            p8_pkg::dec_uop_t   late_uop;
            logic [p_tag_w-1:0] late_tag;
            logic [P_XLEN-1:0]  late_rs1;
            logic [P_XLEN-1:0]  late_rs2;
            logic               late_is_branch_c;
            logic [P_XLEN-1:0]  late_op_a_c;
            logic [P_XLEN-1:0]  late_op_b_c;
            logic               late_use_ld0_a_c;
            logic               late_use_ld1_a_c;
            logic               late_use_ld0_b_c;
            logic               late_use_ld1_b_c;
            logic [P_XLEN-1:0]  late_taken_pc_c;
            logic               unused_late_tkn_co;
            logic [P_XLEN-1:0]  late_fall_pc_c;
            logic               unused_late_fall_co;
            logic               late_tgt_mismatch_c;

            if (P_CORE_W >= 3) begin : g_late_mux_3w
                assign late_uop = (icq_o_late_slot == 2'd2) ? iss_uop[2]      : (icq_o_late_slot == 2'd1) ? iss_uop[1]      : iss_uop[0];
                assign late_tag = (icq_o_late_slot == 2'd2) ? iss_tag[2]      : (icq_o_late_slot == 2'd1) ? iss_tag[1]      : iss_tag[0];
                assign late_rs1 = (icq_o_late_slot == 2'd2) ? iss_rs1_data[2] : (icq_o_late_slot == 2'd1) ? iss_rs1_data[1] : iss_rs1_data[0];
                assign late_rs2 = (icq_o_late_slot == 2'd2) ? iss_rs2_data[2] : (icq_o_late_slot == 2'd1) ? iss_rs2_data[1] : iss_rs2_data[0];
            end
            else begin : g_late_mux_2w
                assign late_uop = icq_o_late_slot[0] ? iss_uop[1]      : iss_uop[0];
                assign late_tag = icq_o_late_slot[0] ? iss_tag[1]      : iss_tag[0];
                assign late_rs1 = icq_o_late_slot[0] ? iss_rs1_data[1] : iss_rs1_data[0];
                assign late_rs2 = icq_o_late_slot[0] ? iss_rs2_data[1] : iss_rs2_data[0];
            end

            assign late_is_branch_c    = (late_uop.fu == p8_pkg::FU_BRU);
            assign late_op_a_c         = late_rs1;
            assign late_op_b_c         = ((!late_is_branch_c) && late_uop.use_imm) ? late_uop.imm : late_rs2;
            assign late_use_ld0_a_c    = icq_o_late_use_ld0_a;
            assign late_use_ld1_a_c    = icq_o_late_use_ld1_a;
            assign late_use_ld0_b_c    = icq_o_late_use_ld0_b && (late_is_branch_c || (!late_uop.use_imm));
            assign late_use_ld1_b_c    = icq_o_late_use_ld1_b && (late_is_branch_c || (!late_uop.use_imm));
            // Computed in EX2 from registered late_iss_*_q (severs 64b adder/cmp from ICQ issue!)
            assign {unused_late_tkn_co, late_taken_pc_c}   = {1'b0, late_iss_pc_q} + {1'b0, late_iss_imm_q};
            assign {unused_late_fall_co, late_fall_pc_c}   = {1'b0, late_iss_pc_q} + (late_iss_is_rvc_q ? (P_XLEN + 1)'(2) : (P_XLEN + 1)'(4));
            assign late_tgt_mismatch_c = late_iss_pred_taken_q && (late_iss_pred_target_q != late_taken_pc_c);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    late_iss_valid_q <= 1'b0;
                end
                else if (global_flush) begin
                    late_iss_valid_q <= 1'b0;
                end
                else begin
                    late_iss_valid_q <= icq_o_late_valid;
                end
            end

            always_ff @(posedge clk) begin
                begin
                    late_iss_tag_q          <= late_tag;
                    late_iss_rd_q           <= late_uop.rd;
                    late_iss_rd_we_q        <= late_uop.rd_we;
                    late_iss_op_q           <= late_uop.alu_op;
                    late_iss_is_word_op_q   <= late_uop.is_word_op;
                    late_iss_op_a_q         <= late_op_a_c;
                    late_iss_op_b_q         <= late_op_b_c;
                    late_iss_use_ld0_a_q    <= late_use_ld0_a_c;
                    late_iss_use_ld0_b_q    <= late_use_ld0_b_c;
                    late_iss_use_ld1_a_q    <= late_use_ld1_a_c;
                    late_iss_use_ld1_b_q    <= late_use_ld1_b_c;
                    late_iss_ld0_tag_q      <= icq_i_early_wk0_tag;
                    late_iss_ld1_tag_q      <= icq_i_early_wk1_tag;
                    late_iss_is_branch_q    <= late_is_branch_c;
                    late_iss_bru_op_q       <= late_uop.bru_op;
                    late_iss_pred_taken_q   <= late_uop.pred_taken;
                    late_iss_pc_q           <= late_uop.pc;
                    late_iss_imm_q          <= late_uop.imm;
                    late_iss_is_rvc_q       <= late_uop.is_rvc;
                    late_iss_pred_target_q  <= late_uop.pred_target;
                end
            end

            // MEM2 load-hit verification & cancel generation
            logic late_ld0_ok;
            logic late_ld1_ok;
            logic late_load_miss;
            logic late_iss_br_killed;
            logic late_rpl_push;

            assign late_ld0_ok        = mem_o_wakeup0_valid && (mem_o_wakeup0_tag == late_iss_ld0_tag_q);
            assign late_ld1_ok        = mem_o_wakeup1_valid && (mem_o_wakeup1_tag == late_iss_ld1_tag_q);
            assign late_need_ld0      = late_iss_use_ld0_a_q || late_iss_use_ld0_b_q;
            assign late_need_ld1      = late_iss_use_ld1_a_q || late_iss_use_ld1_b_q;
            assign late_load_miss     = late_iss_valid_q && ((late_need_ld0 && (!late_ld0_ok)) || (late_need_ld1 && (!late_ld1_ok)));
            assign late_iss_br_killed = late_iss_valid_q && partial_rollback_fire && sb_i_kill_tag_mask[late_iss_tag_q];
            assign late_rpl_push      = late_load_miss && (!late_iss_br_killed) && (!global_flush);

            // Build new replay entry on speculative cancel (capture any operand that DID hit in MEM2)
            late_rpl_entry_t late_rpl_new;
            always_comb begin
                late_rpl_new.tag          = late_iss_tag_q;
                late_rpl_new.rd           = late_iss_rd_q;
                late_rpl_new.rd_we        = late_iss_rd_we_q;
                late_rpl_new.op           = late_iss_op_q;
                late_rpl_new.is_word_op   = late_iss_is_word_op_q;
                late_rpl_new.is_branch    = late_iss_is_branch_q;
                late_rpl_new.bru_op       = late_iss_bru_op_q;
                late_rpl_new.pred_taken   = late_iss_pred_taken_q;
                late_rpl_new.pc           = late_iss_pc_q;
                late_rpl_new.taken_pc     = late_taken_pc_c;
                late_rpl_new.fall_pc      = late_fall_pc_c;
                late_rpl_new.tgt_mismatch = late_tgt_mismatch_c;

                if (late_iss_use_ld0_a_q) begin
                    late_rpl_new.r1_rdy = late_ld0_ok;
                    late_rpl_new.r1_tag = late_iss_ld0_tag_q;
                    late_rpl_new.op_a   = late_ld0_ok ? mem_o_wakeup0_data : late_iss_op_a_q;
                end
                else if (late_iss_use_ld1_a_q) begin
                    late_rpl_new.r1_rdy = late_ld1_ok;
                    late_rpl_new.r1_tag = late_iss_ld1_tag_q;
                    late_rpl_new.op_a   = late_ld1_ok ? mem_o_wakeup1_data : late_iss_op_a_q;
                end
                else begin
                    late_rpl_new.r1_rdy = 1'b1;
                    late_rpl_new.r1_tag = {p_tag_w{1'b0}};
                    late_rpl_new.op_a   = late_iss_op_a_q;
                end

                if (late_iss_use_ld0_b_q) begin
                    late_rpl_new.r2_rdy = late_ld0_ok;
                    late_rpl_new.r2_tag = late_iss_ld0_tag_q;
                    late_rpl_new.op_b   = late_ld0_ok ? mem_o_wakeup0_data : late_iss_op_b_q;
                end
                else if (late_iss_use_ld1_b_q) begin
                    late_rpl_new.r2_rdy = late_ld1_ok;
                    late_rpl_new.r2_tag = late_iss_ld1_tag_q;
                    late_rpl_new.op_b   = late_ld1_ok ? mem_o_wakeup1_data : late_iss_op_b_q;
                end
                else begin
                    late_rpl_new.r2_rdy = 1'b1;
                    late_rpl_new.r2_tag = {p_tag_w{1'b0}};
                    late_rpl_new.op_b   = late_iss_op_b_q;
                end
            end

            // Wakeup snoop for 2-entry replay buffer
            late_rpl_entry_t late_rpl_upd [0:1];
            always_comb begin
                for (int e = 0; e < 2; e = e + 1) begin
                    late_rpl_upd[e].tag          = late_rpl_q[e].tag;
                    late_rpl_upd[e].rd           = late_rpl_q[e].rd;
                    late_rpl_upd[e].rd_we        = late_rpl_q[e].rd_we;
                    late_rpl_upd[e].op           = late_rpl_q[e].op;
                    late_rpl_upd[e].is_word_op   = late_rpl_q[e].is_word_op;
                    late_rpl_upd[e].op_a         = late_rpl_q[e].op_a;
                    late_rpl_upd[e].op_b         = late_rpl_q[e].op_b;
                    late_rpl_upd[e].r1_rdy       = late_rpl_q[e].r1_rdy;
                    late_rpl_upd[e].r1_tag       = late_rpl_q[e].r1_tag;
                    late_rpl_upd[e].r2_rdy       = late_rpl_q[e].r2_rdy;
                    late_rpl_upd[e].r2_tag       = late_rpl_q[e].r2_tag;
                    late_rpl_upd[e].is_branch    = late_rpl_q[e].is_branch;
                    late_rpl_upd[e].bru_op       = late_rpl_q[e].bru_op;
                    late_rpl_upd[e].pred_taken   = late_rpl_q[e].pred_taken;
                    late_rpl_upd[e].pc           = late_rpl_q[e].pc;
                    late_rpl_upd[e].taken_pc     = late_rpl_q[e].taken_pc;
                    late_rpl_upd[e].fall_pc      = late_rpl_q[e].fall_pc;
                    late_rpl_upd[e].tgt_mismatch = late_rpl_q[e].tgt_mismatch;
                    if (!late_rpl_q[e].r1_rdy) begin
                        for (int w = 0; w < p_num_wakeup; w = w + 1) begin
                            if (wk_valid_bus[w] && (wk_tag_bus[w] == late_rpl_q[e].r1_tag)) begin
                                late_rpl_upd[e].r1_rdy = 1'b1;
                                late_rpl_upd[e].op_a   = wk_data_bus[w];
                            end
                        end
                    end
                    if (!late_rpl_q[e].r2_rdy) begin
                        for (int w = 0; w < p_num_wakeup; w = w + 1) begin
                            if (wk_valid_bus[w] && (wk_tag_bus[w] == late_rpl_q[e].r2_tag)) begin
                                late_rpl_upd[e].r2_rdy = 1'b1;
                                late_rpl_upd[e].op_b   = wk_data_bus[w];
                            end
                        end
                    end
                end
            end

            logic late_rpl_e0_killed;
            logic late_rpl_e1_killed;
            logic late_rpl_fire;
            logic late_rpl_e0_keep;
            logic late_rpl_e1_keep;

            assign late_rpl_e0_killed = (late_rpl_cnt_q >= 2'd1) && partial_rollback_fire && sb_i_kill_tag_mask[late_rpl_q[0].tag];
            assign late_rpl_e1_killed = (late_rpl_cnt_q == 2'd2) && partial_rollback_fire && sb_i_kill_tag_mask[late_rpl_q[1].tag];
            assign late_rpl_fire      = (!late_iss_valid_q) && (late_rpl_cnt_q >= 2'd1)
                                     && (!late_rpl_e0_killed) && (!global_flush)
                                     && late_rpl_upd[0].r1_rdy && late_rpl_upd[0].r2_rdy;
            assign late_rpl_e0_keep   = (late_rpl_cnt_q >= 2'd1) && (!late_rpl_fire) && (!late_rpl_e0_killed);
            assign late_rpl_e1_keep   = (late_rpl_cnt_q == 2'd2) && (!late_rpl_e1_killed);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    late_rpl_cnt_q <= 2'd0;
                    late_rpl_q[0]  <= '0;
                    late_rpl_q[1]  <= '0;
                end
                else if (global_flush) begin
                    late_rpl_cnt_q <= 2'd0;
                end
                else begin
                    if (late_rpl_e0_keep && late_rpl_e1_keep) begin
                        late_rpl_q[0]  <= late_rpl_upd[0];
                        late_rpl_q[1]  <= late_rpl_upd[1];
                        late_rpl_cnt_q <= 2'd2;
                    end
                    else if (late_rpl_e0_keep && late_rpl_push) begin
                        late_rpl_q[0]  <= late_rpl_upd[0];
                        late_rpl_q[1]  <= late_rpl_new;
                        late_rpl_cnt_q <= 2'd2;
                    end
                    else if (late_rpl_e0_keep) begin
                        late_rpl_q[0]  <= late_rpl_upd[0];
                        late_rpl_cnt_q <= 2'd1;
                    end
                    else if (late_rpl_e1_keep && late_rpl_push) begin
                        late_rpl_q[0]  <= late_rpl_upd[1];
                        late_rpl_q[1]  <= late_rpl_new;
                        late_rpl_cnt_q <= 2'd2;
                    end
                    else if (late_rpl_e1_keep) begin
                        late_rpl_q[0]  <= late_rpl_upd[1];
                        late_rpl_cnt_q <= 2'd1;
                    end
                    else if (late_rpl_push) begin
                        late_rpl_q[0]  <= late_rpl_new;
                        late_rpl_cnt_q <= 2'd1;
                    end
                    else begin
                        late_rpl_cnt_q <= 2'd0;
                    end
                end
            end

            // Drive u_ex2_late_alu inputs (live MEM2-aligned issue has priority over replay)
            assign late_alu_i_flush      = global_flush;
            assign late_alu_i_valid      = late_iss_valid_q || late_rpl_fire;
            assign late_alu_i_cancel     = late_iss_valid_q ? (late_load_miss || late_iss_br_killed) : 1'b0;
            assign late_alu_i_tag        = late_iss_valid_q ? late_iss_tag_q        : late_rpl_upd[0].tag;
            assign late_alu_i_rd         = late_iss_valid_q ? late_iss_rd_q         : late_rpl_upd[0].rd;
            assign late_alu_i_rd_we      = late_iss_valid_q ? late_iss_rd_we_q      : late_rpl_upd[0].rd_we;
            assign late_alu_i_op         = late_iss_valid_q ? late_iss_op_q         : late_rpl_upd[0].op;
            assign late_alu_i_is_word_op = late_iss_valid_q ? late_iss_is_word_op_q : late_rpl_upd[0].is_word_op;
            assign late_alu_i_op_a       = late_iss_valid_q ? late_iss_op_a_q       : late_rpl_upd[0].op_a;
            assign late_alu_i_op_b       = late_iss_valid_q ? late_iss_op_b_q       : late_rpl_upd[0].op_b;
            assign late_alu_i_use_ld0_a  = late_iss_valid_q ? late_iss_use_ld0_a_q  : 1'b0;
            assign late_alu_i_use_ld0_b  = late_iss_valid_q ? late_iss_use_ld0_b_q  : 1'b0;
            assign late_alu_i_use_ld1_a  = late_iss_valid_q ? late_iss_use_ld1_a_q  : 1'b0;
            assign late_alu_i_use_ld1_b  = late_iss_valid_q ? late_iss_use_ld1_b_q  : 1'b0;
            assign late_alu_i_ld0_data   = mem_o_wakeup0_data;
            assign late_alu_i_ld1_data   = mem_o_wakeup1_data;
            assign late_alu_i_is_branch  = late_iss_valid_q ? late_iss_is_branch_q  : late_rpl_upd[0].is_branch;
            assign late_alu_i_bru_op     = late_iss_valid_q ? late_iss_bru_op_q     : late_rpl_upd[0].bru_op;
            assign late_alu_i_pred_taken = late_iss_valid_q ? late_iss_pred_taken_q : late_rpl_upd[0].pred_taken;

            assign late_alu_i_tgt_mismatch = late_iss_valid_q ? late_tgt_mismatch_c : late_rpl_upd[0].tgt_mismatch;

            always_ff @(posedge clk) begin
                if (late_alu_i_valid && (!late_alu_i_flush) && (!late_alu_i_cancel) && late_alu_i_is_branch) begin
                    late_ex2_br_pc_q       <= late_iss_valid_q ? late_iss_pc_q   : late_rpl_upd[0].pc;
                    late_ex2_br_taken_pc_q <= late_iss_valid_q ? late_taken_pc_c : late_rpl_upd[0].taken_pc;
                    late_ex2_br_fall_pc_q  <= late_iss_valid_q ? late_fall_pc_c  : late_rpl_upd[0].fall_pc;
                end
            end
        end
        else begin : g_no_late_alu_ctrl
            assign icq_i_early_wk0_valid   = 1'b0;
            assign icq_i_early_wk0_tag     = {p_tag_w{1'b0}};
            assign icq_i_early_wk1_valid   = 1'b0;
            assign icq_i_early_wk1_tag     = {p_tag_w{1'b0}};
            assign icq_i_ex1_wk2_valid     = 1'b0;
            assign icq_i_ex1_wk2_tag       = {p_tag_w{1'b0}};
            assign late_need_ld0           = 1'b0;
            assign late_need_ld1           = 1'b0;
            assign late_iss_valid_q        = 1'b0;
            assign late_iss_tag_q          = {p_tag_w{1'b0}};
            assign late_iss_rd_q           = 5'd0;
            assign late_iss_rd_we_q        = 1'b0;
            assign late_iss_op_q           = 4'd0;
            assign late_iss_is_word_op_q   = 1'b0;
            assign late_iss_op_a_q         = {P_XLEN{1'b0}};
            assign late_iss_op_b_q         = {P_XLEN{1'b0}};
            assign late_iss_use_ld0_a_q    = 1'b0;
            assign late_iss_use_ld0_b_q    = 1'b0;
            assign late_iss_use_ld1_a_q    = 1'b0;
            assign late_iss_use_ld1_b_q    = 1'b0;
            assign late_iss_ld0_tag_q      = {p_tag_w{1'b0}};
            assign late_iss_ld1_tag_q      = {p_tag_w{1'b0}};
            assign late_iss_is_branch_q    = 1'b0;
            assign late_iss_bru_op_q       = 4'd0;
            assign late_iss_pred_taken_q   = 1'b0;
            assign late_iss_pc_q           = {P_XLEN{1'b0}};
            assign late_iss_imm_q          = {P_XLEN{1'b0}};
            assign late_iss_is_rvc_q       = 1'b0;
            assign late_iss_pred_target_q  = {P_XLEN{1'b0}};
            assign late_rpl_q[0]           = '0;
            assign late_rpl_q[1]           = '0;
            assign late_rpl_cnt_q          = 2'd0;
            assign late_ex2_br_pc_q        = {P_XLEN{1'b0}};
            assign late_ex2_br_taken_pc_q  = {P_XLEN{1'b0}};
            assign late_ex2_br_fall_pc_q   = {P_XLEN{1'b0}};
            assign late_alu_i_flush        = 1'b0;
            assign late_alu_i_valid        = 1'b0;
            assign late_alu_i_cancel       = 1'b0;
            assign late_alu_i_tag          = {p_tag_w{1'b0}};
            assign late_alu_i_rd           = 5'd0;
            assign late_alu_i_rd_we        = 1'b0;
            assign late_alu_i_op           = 4'd0;
            assign late_alu_i_is_word_op   = 1'b0;
            assign late_alu_i_op_a         = {P_XLEN{1'b0}};
            assign late_alu_i_op_b         = {P_XLEN{1'b0}};
            assign late_alu_i_use_ld0_a    = 1'b0;
            assign late_alu_i_use_ld0_b    = 1'b0;
            assign late_alu_i_use_ld1_a    = 1'b0;
            assign late_alu_i_use_ld1_b    = 1'b0;
            assign late_alu_i_ld0_data     = {P_XLEN{1'b0}};
            assign late_alu_i_ld1_data     = {P_XLEN{1'b0}};
            assign late_alu_i_is_branch    = 1'b0;
            assign late_alu_i_bru_op       = 4'd0;
            assign late_alu_i_pred_taken   = 1'b0;
            assign late_alu_i_tgt_mismatch = 1'b0;
            logic unused_late_icq_o;
            assign unused_late_icq_o = icq_o_late_valid ^ (^icq_o_late_slot)
                                     ^ icq_o_late_use_ld0_a ^ icq_o_late_use_ld0_b
                                     ^ icq_o_late_use_ld1_a ^ icq_o_late_use_ld1_b;
        end
    endgenerate

    // Optional ALU2 tie-off when P_NUM_ALU == 2
    assign ex1_i_alu2_valid      = 1'b0;
    assign ex1_i_alu2_tag        = {p_tag_w{1'b0}};
    assign ex1_i_alu2_rd         = 5'd0;
    assign ex1_i_alu2_rd_we      = 1'b0;
    assign ex1_i_alu2_z_op       = 5'd0;
    assign ex1_i_alu2_op         = 4'd0;
    assign ex1_i_alu2_is_word_op = 1'b0;
    assign ex1_i_alu2_op_a       = {P_XLEN{1'b0}};
    assign ex1_i_alu2_op_b       = {P_XLEN{1'b0}};

    // AGU0 & AGU1 inputs to EX1 + 1-cycle sideband registers for MEM1
    logic [1:0]        agu0_s;
    logic [1:0]        agu1_s;
    p8_pkg::dec_uop_t  agu0_uop;
    logic [p_tag_w-1:0] agu0_tag;
    logic [P_XLEN-1:0] agu0_rs1;
    logic [P_XLEN-1:0] agu0_rs2;

    p8_pkg::dec_uop_t  agu1_uop;
    logic [p_tag_w-1:0] agu1_tag;
    logic [P_XLEN-1:0] agu1_rs1;
    logic [P_XLEN-1:0] agu1_rs2;

    assign agu0_s   = icq_o_agu_slot[1:0];
    generate
        if (P_NUM_MEM >= 2) begin : g_agu1_slot
            assign agu1_s = icq_o_agu_slot[3:2];
        end
        else begin : g_no_agu1_slot
            assign agu1_s = 2'd0;
        end
    endgenerate

    logic [1:0] agu0_rs1_byp;
    logic [1:0] agu0_rs2_byp;
    logic [1:0] agu1_rs1_byp;
    logic [1:0] agu1_rs2_byp;
    logic [19:0] agu0_pay;
    logic [19:0] agu1_pay;

    generate
        if (P_CORE_W >= 3) begin : g_agu_mux_3w
            assign agu0_uop     = (agu0_s == 2'd2) ? iss_uop[2]         : (agu0_s == 2'd1) ? iss_uop[1]         : iss_uop[0];
            assign agu0_tag     = (agu0_s == 2'd2) ? iss_tag[2]         : (agu0_s == 2'd1) ? iss_tag[1]         : iss_tag[0];
            assign agu0_rs1     = (agu0_s == 2'd2) ? iss_rs1_data[2]    : (agu0_s == 2'd1) ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign agu0_rs2     = (agu0_s == 2'd2) ? iss_rs2_data[2]    : (agu0_s == 2'd1) ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign agu0_rs1_byp = (agu0_s == 2'd2) ? iss_rs1_ex1_byp[2] : (agu0_s == 2'd1) ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign agu0_rs2_byp = (agu0_s == 2'd2) ? iss_rs2_ex1_byp[2] : (agu0_s == 2'd1) ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];

            assign agu1_uop     = (agu1_s == 2'd2) ? iss_uop[2]         : (agu1_s == 2'd1) ? iss_uop[1]         : iss_uop[0];
            assign agu1_tag     = (agu1_s == 2'd2) ? iss_tag[2]         : (agu1_s == 2'd1) ? iss_tag[1]         : iss_tag[0];
            assign agu1_rs1     = (agu1_s == 2'd2) ? iss_rs1_data[2]    : (agu1_s == 2'd1) ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign agu1_rs2     = (agu1_s == 2'd2) ? iss_rs2_data[2]    : (agu1_s == 2'd1) ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign agu1_rs1_byp = (agu1_s == 2'd2) ? iss_rs1_ex1_byp[2] : (agu1_s == 2'd1) ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign agu1_rs2_byp = (agu1_s == 2'd2) ? iss_rs2_ex1_byp[2] : (agu1_s == 2'd1) ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];
            assign agu0_pay     = (agu0_s == 2'd2) ? iss_icq_uop[2].pay[19:0] : (agu0_s == 2'd1) ? iss_icq_uop[1].pay[19:0] : iss_icq_uop[0].pay[19:0];
            assign agu1_pay     = (agu1_s == 2'd2) ? iss_icq_uop[2].pay[19:0] : (agu1_s == 2'd1) ? iss_icq_uop[1].pay[19:0] : iss_icq_uop[0].pay[19:0];
        end
        else begin : g_agu_mux_2w
            assign agu0_uop     = agu0_s[0] ? iss_uop[1]         : iss_uop[0];
            assign agu0_tag     = agu0_s[0] ? iss_tag[1]         : iss_tag[0];
            assign agu0_rs1     = agu0_s[0] ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign agu0_rs2     = agu0_s[0] ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign agu0_rs1_byp = agu0_s[0] ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign agu0_rs2_byp = agu0_s[0] ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];

            assign agu1_uop     = agu1_s[0] ? iss_uop[1]         : iss_uop[0];
            assign agu1_tag     = agu1_s[0] ? iss_tag[1]         : iss_tag[0];
            assign agu1_rs1     = agu1_s[0] ? iss_rs1_data[1]    : iss_rs1_data[0];
            assign agu1_rs2     = agu1_s[0] ? iss_rs2_data[1]    : iss_rs2_data[0];
            assign agu1_rs1_byp = agu1_s[0] ? iss_rs1_ex1_byp[1] : iss_rs1_ex1_byp[0];
            assign agu1_rs2_byp = agu1_s[0] ? iss_rs2_ex1_byp[1] : iss_rs2_ex1_byp[0];
            assign agu0_pay     = agu0_s[0] ? iss_icq_uop[1].pay[19:0] : iss_icq_uop[0].pay[19:0];
            assign agu1_pay     = agu1_s[0] ? iss_icq_uop[1].pay[19:0] : iss_icq_uop[0].pay[19:0];
            logic unused_agu_s_hi;
            assign unused_agu_s_hi = agu0_s[1] ^ agu1_s[1];
        end
    endgenerate

    // Latch IS -> EX1 pipeline stage for ALU0 / ALU1 / BRU (AGU0/1 bypass IS->EX1)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            iss_ex1_alu0_valid_q <= 1'b0;
            iss_ex1_bru_valid_q  <= 1'b0;
        end
        else if (global_flush) begin
            iss_ex1_alu0_valid_q <= 1'b0;
            iss_ex1_bru_valid_q  <= 1'b0;
        end
        else begin
            // icq_o_*_valid are already gated to 0 by u_icq_issue when global_flush or br_mispred_fire is asserted
            iss_ex1_alu0_valid_q <= icq_o_alu_valid[0];
            iss_ex1_bru_valid_q  <= icq_o_bru_valid;
        end
    end

    generate
        if (P_NUM_ALU >= 2) begin : g_iss_alu1_v
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    iss_ex1_alu1_valid_q <= 1'b0;
                end
                else if (global_flush) begin
                    iss_ex1_alu1_valid_q <= 1'b0;
                end
                else begin
                    iss_ex1_alu1_valid_q <= icq_o_alu_valid[1];
                end
            end
        end
        else begin : g_no_iss_alu1_v
            assign iss_ex1_alu1_valid_q = 1'b0;
        end
    endgenerate

    always_ff @(posedge clk) begin
        begin
            iss_ex1_alu0_tag_q        <= alu0_tag;
            iss_ex1_alu0_rd_q         <= alu0_uop.rd;
            iss_ex1_alu0_rd_we_q      <= alu0_uop.rd_we;
            iss_ex1_alu0_op_q         <= alu0_uop.alu_op;
            iss_ex1_alu0_z_op_q       <= p_any_zext ? alu0_pay[36:32] : 5'd0;
            iss_ex1_alu0_is_word_op_q <= alu0_uop.is_word_op;
            iss_ex1_alu0_op_a_q       <= alu0_op_a;
            iss_ex1_alu0_op_b_q       <= alu0_op_b;
            iss_ex1_alu0_op_a_byp_q   <= ((alu0_uop.alu_op == p8_pkg::ALU_AUIPC) || (!alu0_uop.rs1_re))
                                       ? 2'd0 : alu0_rs1_byp;
            iss_ex1_alu0_op_b_byp_q   <= (alu0_uop.use_imm || (!alu0_uop.rs2_re))
                                       ? 2'd0 : alu0_rs2_byp;
        end
        if (P_NUM_ALU >= 2) begin
            iss_ex1_alu1_tag_q        <= alu1_tag;
            iss_ex1_alu1_rd_q         <= alu1_uop.rd;
            iss_ex1_alu1_rd_we_q      <= alu1_uop.rd_we;
            iss_ex1_alu1_op_q         <= alu1_uop.alu_op;
            iss_ex1_alu1_z_op_q       <= p_any_zext ? alu1_pay[36:32] : 5'd0;
            iss_ex1_alu1_is_word_op_q <= alu1_uop.is_word_op;
            iss_ex1_alu1_op_a_q       <= alu1_op_a;
            iss_ex1_alu1_op_b_q       <= alu1_op_b;
            iss_ex1_alu1_op_a_byp_q   <= ((alu1_uop.alu_op == p8_pkg::ALU_AUIPC) || (!alu1_uop.rs1_re))
                                       ? 2'd0 : alu1_rs1_byp;
            iss_ex1_alu1_op_b_byp_q   <= (alu1_uop.use_imm || (!alu1_uop.rs2_re))
                                       ? 2'd0 : alu1_rs2_byp;
        end
        begin
            iss_ex1_bru_tag_q         <= bru_tag;
            iss_ex1_bru_rd_q          <= bru_uop.rd;
            iss_ex1_bru_rd_we_q       <= bru_uop.rd_we;
            iss_ex1_bru_op_q          <= bru_uop.bru_op;
            iss_ex1_bru_is_rvc_q      <= bru_uop.is_rvc;
            iss_ex1_bru_pc_q          <= bru_uop.pc[p_pc_comp_w:1];
            iss_ex1_bru_rs1_q         <= bru_rs1;
            iss_ex1_bru_rs2_q         <= bru_rs2;
            iss_ex1_bru_rs1_byp_q     <= bru_uop.rs1_re ? bru_rs1_byp : 2'd0;
            iss_ex1_bru_rs2_byp_q     <= bru_uop.rs2_re ? bru_rs2_byp : 2'd0;
            iss_ex1_bru_imm_q         <= (bru_uop.bru_op == p8_pkg::BR_JALR) ? {bru_pay[18], bru_pay[18:0], bru_pay[19]} : {bru_pay[19:0], 1'b0};
            iss_ex1_bru_pred_taken_q  <= bru_uop.pred_taken;
            iss_ex1_bru_pred_target_q <= bru_uop.pred_target[p_pc_comp_w:1];
        end
    end

    assign ex1_i_flush         = global_flush;
    assign ex1_i_agu0_valid    = icq_o_agu_valid[0];
    assign ex1_i_agu0_tag      = agu0_tag;
    assign ex1_i_agu0_is_store = agu0_uop.is_store || agu0_uop.is_amo;
    assign ex1_i_agu0_mem_size = agu0_uop.mem_size;
    assign ex1_i_agu0_base     = agu0_rs1;
    assign ex1_i_agu0_imm      = P_XLEN'(signed'(agu0_pay[11:0]));

    always_ff @(posedge clk) begin
        agu0_sb_is_load_q      <= agu0_uop.is_load;
        agu0_sb_is_store_q     <= agu0_uop.is_store;
        agu0_sb_st_data_q      <= agu0_rs2;
        agu0_sb_mem_size_q     <= agu0_uop.mem_size;
        agu0_sb_mem_unsigned_q <= agu0_uop.mem_unsigned;
        agu0_sb_rd_q           <= agu0_uop.rd;
        agu0_sb_rd_we_q        <= agu0_uop.rd_we;
        agu0_sb_is_amo_q       <= agu0_uop.is_amo;
        agu0_sb_amo_f3_q       <= agu0_pay[14:12];
        agu0_sb_amo_op_q       <= agu0_pay[19:15];
    end

    generate
        if (P_NUM_MEM >= 2) begin : g_agu1_pipe
            assign ex1_i_agu1_valid    = icq_o_agu_valid[1];
            assign ex1_i_agu1_tag      = agu1_tag;
            assign ex1_i_agu1_is_store = agu1_uop.is_store;
            assign ex1_i_agu1_mem_size = agu1_uop.mem_size;
            assign ex1_i_agu1_base     = agu1_rs1;
            assign ex1_i_agu1_imm      = P_XLEN'(signed'(agu1_pay[11:0]));

            always_ff @(posedge clk) begin
                agu1_sb_is_load_q      <= agu1_uop.is_load;
                agu1_sb_is_store_q     <= agu1_uop.is_store;
                agu1_sb_st_data_q      <= agu1_rs2;
                agu1_sb_mem_size_q     <= agu1_uop.mem_size;
                agu1_sb_mem_unsigned_q <= agu1_uop.mem_unsigned;
                agu1_sb_rd_q           <= agu1_uop.rd;
                agu1_sb_rd_we_q        <= agu1_uop.rd_we;

                if (ex1_o_agu1_bank_replay && (!global_flush) && (!(br_mispred_fire && sb_i_kill_tag_mask[ex1_o_agu1_tag]))) begin
                    agu1_rpl_tag_q          <= ex1_o_agu1_tag;
                    agu1_rpl_va_q           <= ex1_o_agu1_va;
                    agu1_rpl_is_load_q      <= agu1_sb_is_load_q;
                    agu1_rpl_is_store_q     <= agu1_sb_is_store_q;
                    agu1_rpl_st_data_q      <= agu1_sb_st_data_q;
                    agu1_rpl_mem_size_q     <= agu1_sb_mem_size_q;
                    agu1_rpl_mem_unsigned_q <= agu1_sb_mem_unsigned_q;
                    agu1_rpl_rd_q           <= agu1_sb_rd_q;
                    agu1_rpl_rd_we_q        <= agu1_sb_rd_we_q;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    agu1_rpl_valid_q <= 1'b0;
                end
                else if (global_flush) begin
                    agu1_rpl_valid_q <= 1'b0;
                end
                else begin
                    agu1_rpl_valid_q <= ex1_o_agu1_bank_replay && (!(br_mispred_fire && sb_i_kill_tag_mask[ex1_o_agu1_tag]));
                end
            end
        end
        else begin : g_no_agu1_pipe
            assign ex1_i_agu1_valid       = 1'b0;
            assign ex1_i_agu1_tag         = {p_tag_w{1'b0}};
            assign ex1_i_agu1_is_store    = 1'b0;
            assign ex1_i_agu1_mem_size    = 3'd0;
            assign ex1_i_agu1_base        = {P_XLEN{1'b0}};
            assign ex1_i_agu1_imm         = {P_XLEN{1'b0}};
            assign agu1_sb_is_load_q      = 1'b0;
            assign agu1_sb_is_store_q     = 1'b0;
            assign agu1_sb_st_data_q      = {P_XLEN{1'b0}};
            assign agu1_sb_mem_size_q     = 3'd0;
            assign agu1_sb_mem_unsigned_q = 1'b0;
            assign agu1_sb_rd_q           = 5'd0;
            assign agu1_sb_rd_we_q        = 1'b0;
            assign agu1_rpl_valid_q       = 1'b0;
            assign agu1_rpl_tag_q         = {p_tag_w{1'b0}};
            assign agu1_rpl_va_q          = {P_XLEN{1'b0}};
            assign agu1_rpl_is_load_q     = 1'b0;
            assign agu1_rpl_is_store_q    = 1'b0;
            assign agu1_rpl_st_data_q     = {P_XLEN{1'b0}};
            assign agu1_rpl_mem_size_q    = 3'd0;
            assign agu1_rpl_mem_unsigned_q= 1'b0;
            assign agu1_rpl_rd_q          = 5'd0;
            assign agu1_rpl_rd_we_q       = 1'b0;
            logic unused_agu1_in;
            assign unused_agu1_in = (^agu1_uop) ^ (^agu1_tag) ^ (^agu1_rs1) ^ (^agu1_rs2);
        end
    endgenerate

    // MUL/DIV issue routing (registered IS -> MD stage severs ICQ Pick from Booth+CSA)
    p8_pkg::dec_uop_t  md_uop;
    logic [p_tag_w-1:0] md_tag;
    logic [P_XLEN-1:0] md_rs1;
    logic [P_XLEN-1:0] md_rs2;
    logic [4:0]        md_pay;

    logic [1:0]        iss_md_clmul_op_q;
    logic              iss_md_is_word_op_q;
    logic [p_tag_w-1:0] iss_md_tag_q;
    logic [4:0]        iss_md_rd_q;
    logic              iss_md_rd_we_q;
    logic [P_XLEN-1:0] iss_md_rs1_q;
    logic [P_XLEN-1:0] iss_md_rs2_q;

    generate
        if (P_CORE_W >= 3) begin : g_md_mux_3w
            assign md_uop = (icq_o_muldiv_slot == 2'd2) ? iss_uop[2]      : (icq_o_muldiv_slot == 2'd1) ? iss_uop[1]      : iss_uop[0];
            assign md_tag = (icq_o_muldiv_slot == 2'd2) ? iss_tag[2]      : (icq_o_muldiv_slot == 2'd1) ? iss_tag[1]      : iss_tag[0];
            assign md_rs1 = (icq_o_muldiv_slot == 2'd2) ? iss_rs1_data[2] : (icq_o_muldiv_slot == 2'd1) ? iss_rs1_data[1] : iss_rs1_data[0];
            assign md_rs2 = (icq_o_muldiv_slot == 2'd2) ? iss_rs2_data[2] : (icq_o_muldiv_slot == 2'd1) ? iss_rs2_data[1] : iss_rs2_data[0];
            assign md_pay = (icq_o_muldiv_slot == 2'd2) ? iss_icq_uop[2].pay[4:0] : (icq_o_muldiv_slot == 2'd1) ? iss_icq_uop[1].pay[4:0] : iss_icq_uop[0].pay[4:0];
        end
        else begin : g_md_mux_2w
            assign md_uop = icq_o_muldiv_slot[0] ? iss_uop[1]      : iss_uop[0];
            assign md_tag = icq_o_muldiv_slot[0] ? iss_tag[1]      : iss_tag[0];
            assign md_rs1 = icq_o_muldiv_slot[0] ? iss_rs1_data[1] : iss_rs1_data[0];
            assign md_rs2 = icq_o_muldiv_slot[0] ? iss_rs2_data[1] : iss_rs2_data[0];
            assign md_pay = icq_o_muldiv_slot[0] ? iss_icq_uop[1].pay[4:0] : iss_icq_uop[0].pay[4:0];
            logic unused_md_s_hi;
            assign unused_md_s_hi = icq_o_muldiv_slot[1];
        end
    endgenerate

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            iss_md_valid_q <= 1'b0;
        end
        else if (global_flush) begin
            iss_md_valid_q <= 1'b0;
        end
        else if (iss_md_valid_q && (!muldiv_o_ready)) begin
            if (partial_rollback_fire && sb_i_kill_tag_mask[iss_md_tag_q]) begin
                iss_md_valid_q <= 1'b0;
            end
        end
        else begin
            iss_md_valid_q <= icq_o_muldiv_valid;
        end
    end

    always_ff @(posedge clk) begin
        if (icq_o_muldiv_valid && ((!iss_md_valid_q) || muldiv_o_ready)) begin
            iss_md_funct3_q     <= md_pay[2:0];
            iss_md_is_clmul_q   <= (md_uop.alu_op == p8_pkg::ALU_ZEXT);
            iss_md_clmul_op_q   <= md_pay[4:3];
            iss_md_is_word_op_q <= md_uop.is_word_op;
            iss_md_tag_q        <= md_tag;
            iss_md_rd_q         <= md_uop.rd;
            iss_md_rd_we_q      <= md_uop.rd_we;
        end
    end

    // Async-reset slice FFs prevent FPGA synthesis from packing iss_md_rs1/2_q into DSP48 AREG/BREG
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            iss_md_rs1_q <= {P_XLEN{1'b0}};
            iss_md_rs2_q <= {P_XLEN{1'b0}};
        end
        else if (icq_o_muldiv_valid && ((!iss_md_valid_q) || muldiv_o_ready)) begin
            iss_md_rs1_q <= md_rs1;
            iss_md_rs2_q <= md_rs2;
        end
    end

    assign muldiv_i_flush      = global_flush;
    assign muldiv_i_valid      = iss_md_valid_q && !(partial_rollback_fire && sb_i_kill_tag_mask[iss_md_tag_q]);
    assign muldiv_i_funct3     = iss_md_funct3_q;
    assign muldiv_i_is_clmul   = iss_md_is_clmul_q;
    assign muldiv_i_clmul_op   = iss_md_clmul_op_q;
    assign muldiv_i_is_word_op = iss_md_is_word_op_q;
    assign muldiv_i_tag        = iss_md_tag_q;
    assign muldiv_i_rd         = iss_md_rd_q;
    assign muldiv_i_rd_we      = iss_md_rd_we_q;
    assign muldiv_i_rs1_data   = iss_md_rs1_q;
    assign muldiv_i_rs2_data   = iss_md_rs2_q;

    // CSR/SYS issue routing (always ICQ slot 0)
    assign csrsys_i_flush       = global_flush;
    assign csrsys_i_valid       = icq_o_csrsys_valid;
    always_comb begin
        csrsys_i_uop     = iss_uop[0];
        csrsys_i_uop.imm = iss_imm64[0];
    end
    assign csrsys_i_tag         = iss_tag[0];
    assign csrsys_i_rs1_data    = iss_rs1_data[0];
    assign csrsys_i_rs2_data    = iss_rs2_data[0];

    // CSR/SYS <-> Standalone CSR File connectivity
    assign csr_i_csr_raddr      = csrsys_o_csr_raddr;
    assign csr_i_csr_rsel       = csrsys_o_csr_rsel;
    assign csrsys_i_csr_rdata   = csr_o_csr_rdata;
    assign csr_i_csr_we         = csrsys_o_csr_we;
    assign csr_i_csr_waddr      = csrsys_o_csr_waddr;
    assign csr_i_csr_wdata      = csrsys_o_csr_wdata;

    assign csrsys_i_cur_priv    = csr_o_cur_priv;
    assign csrsys_i_mstatus_tvm = csr_o_mstatus_tvm;
    assign csrsys_i_mstatus_tw  = csr_o_mstatus_tw;
    assign csrsys_i_mstatus_tsr = csr_o_mstatus_tsr;
    assign csrsys_i_mcounteren  = csr_o_mcounteren;
    assign csrsys_i_scounteren  = csr_o_scounteren;
    assign csrsys_i_csr_seip_sw = csr_o_csr_seip_sw;

    assign csr_i_irq_mtip       = i_irq_mtip;
    assign csr_i_irq_msip       = i_irq_msip;
    assign csr_i_irq_meip       = i_irq_meip;
    assign csr_i_irq_seip       = i_irq_seip;

    assign csr_i_trap_valid     = wb_o_trap_valid;
    assign csr_i_trap_pc        = wb_o_trap_pc;
    assign csr_i_trap_cause     = wb_o_trap_cause;
    assign csr_i_trap_tval      = wb_o_trap_tval;
    assign csr_i_sys_mret       = csrsys_o_sys_mret;
    assign csr_i_sys_sret       = csrsys_o_sys_sret;
    assign csr_i_commit_count   = wb_o_retire_cnt;

    // ========================================================================
    // EX1 AGU -> MEM1/MEM2 Connectivity
    // ========================================================================
    assign mem_i_flush              = global_flush;
    assign mem_i_invalidate_all     = csrsys_o_fence_i || amo_dcache_inv_pulse;

    logic       mem_rpl_s1_q;
    logic       mem_rpl_s2_q;
    logic       mem_rpl_done;

    logic [p_rpl_depth-1:0] mem_rpl_killed_q;
    mem_rpl_payload_t       mem_rpl_head_pay;
    mem_rpl_entry_t         mem_rpl_head_entry;
    logic                   mem_rpl_discard;
    generate
        if (P_NUM_MEM >= 2) begin : g_rpl_head_2b
            assign mem_rpl_head_pay = mem_rpl_head_q[0] ? mem_rpl_ram_odd[mem_rpl_head_q[p_rpl_ptr_w-1:1]]
                                                        : mem_rpl_ram_even[mem_rpl_head_q[p_rpl_ptr_w-1:1]];
        end
        else begin : g_rpl_head_1b
            assign mem_rpl_head_pay = mem_rpl_ram_1b[mem_rpl_head_q];
        end
    endgenerate
    assign mem_rpl_head_entry = '{
        tag:          mem_rpl_tag_q[mem_rpl_head_q],
        va:           mem_rpl_head_pay.va,
        is_load:      mem_rpl_head_pay.is_load,
        is_store:     !mem_rpl_head_pay.is_load,
        st_data:      mem_rpl_head_pay.st_data,
        mem_size:     {1'b0, mem_rpl_head_pay.mem_size},
        mem_unsigned: mem_rpl_head_pay.mem_unsigned,
        rd:           mem_rpl_head_pay.rd,
        rd_we:        mem_rpl_head_pay.rd_we
    };
    assign mem_rpl_discard     = (mem_rpl_count_q != {p_rpl_cnt_w{1'b0}})
                      && (!mem_rpl_s1_q)
                      && (!mem_rpl_s2_q)
                      && (!global_flush)
                      && mem_rpl_killed_q[mem_rpl_head_q];

    assign mem_rpl_pop = (mem_rpl_count_q != {p_rpl_cnt_w{1'b0}})
                      && (!mem_rpl_killed_q[mem_rpl_head_q])
                      && (!ex1_o_agu0_valid)
                      && ((P_NUM_MEM < 2) || (!ex1_o_agu1_valid))
                      && ((P_NUM_MEM < 2) || (!agu1_rpl_valid_q))
                      && (mem_rpl_wait_q == 2'd0)
                      && (!mem_rpl_s1_q)
                      && (!mem_rpl_s2_q)
                      && (!mem_o_replay0_valid)
                      && ((P_NUM_MEM < 2) || (!mem_o_replay1_valid))
                      && (!global_flush);

    logic agu0_br_killed;
    logic agu1_br_killed;
    logic agu1_rpl_br_killed;
    logic agu0_mem_live;
    logic agu1_mem_live;
    logic agu1_rpl_live;

    assign agu0_br_killed           = br_mispred_fire && sb_i_kill_tag_mask[ex1_o_agu0_tag];
    assign agu1_br_killed           = br_mispred_fire && sb_i_kill_tag_mask[ex1_o_agu1_tag];
    assign agu1_rpl_br_killed       = br_mispred_fire && sb_i_kill_tag_mask[agu1_rpl_tag_q];

    assign agu0_mem_live            = ex1_o_agu0_valid && (!ex1_o_agu0_exc_valid) && (!agu0_br_killed) && (!agu0_sb_is_amo_q);
    assign agu1_mem_live            = ex1_o_agu1_valid && (!ex1_o_agu1_exc_valid) && (!agu1_br_killed);
    assign agu1_rpl_live            = agu1_rpl_valid_q && (!agu1_rpl_br_killed);



    assign mem_i_m1_p0_valid        = mem_rpl_pop      ? 1'b1 :
                                      agu1_rpl_valid_q ? agu1_rpl_live :
                                                         agu0_mem_live;

    // ========================================================================
    // Serialized AMO Controller FSM (ROB-head, Store-Buffer Drain, D-TLB)
    // ========================================================================
    logic amo_launch_ex1;
    assign amo_launch_ex1 = ex1_o_agu0_valid && (!ex1_o_agu0_exc_valid) && (!agu0_br_killed) && agu0_sb_is_amo_q;
    assign amo_pipe_busy  = (amo_ctrl_state_q != AMO_CTRL_IDLE)
                         || amo_launch_ex1;

    logic amo_dp_load_en;
    logic amo_tlb_cap_en;
    logic amo_tlb_fault_en;
    assign amo_dp_load_en   = (!global_flush) && (amo_ctrl_state_q == AMO_CTRL_IDLE) && amo_launch_ex1;
    assign amo_tlb_cap_en   = (!global_flush) && (amo_ctrl_state_q == AMO_CTRL_TLB) && brg_o_dtlb0_hit && (!brg_o_dtlb0_fault);
    assign amo_tlb_fault_en = (!global_flush) && (amo_ctrl_state_q == AMO_CTRL_TLB) && brg_o_dtlb0_hit && brg_o_dtlb0_fault;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            amo_ctrl_state_q <= AMO_CTRL_IDLE;
        end
        else if (global_flush) begin
            amo_ctrl_state_q <= AMO_CTRL_IDLE;
        end
        else begin
            case (amo_ctrl_state_q)
                AMO_CTRL_IDLE: begin
                    if (amo_launch_ex1) begin
                        amo_ctrl_state_q <= AMO_CTRL_WAIT_HDR;
                    end
                end

                AMO_CTRL_WAIT_HDR: begin
                    if ((wb_o_rob_head_id == amo_ctrl_tag_q)
                        && mem_o_sbuf_empty
                        && (!mem_o_mshr_busy)
                        && (!mem_o_mmio_busy)
                        && (!brg_o_wr_busy)
                        && (mem_rpl_count_q == {p_rpl_cnt_w{1'b0}})
                        && (!mem_o_replay0_valid)
                        && (!mem_o_replay1_valid)) begin
                        amo_ctrl_state_q <= AMO_CTRL_TLB;
                    end
                end

                AMO_CTRL_TLB: begin
                    if (brg_o_dtlb0_hit) begin
                        if (brg_o_dtlb0_fault) begin
                            amo_ctrl_state_q <= AMO_CTRL_FAULT_WB;
                        end
                        else begin
                            amo_ctrl_state_q <= AMO_CTRL_ISSUE;
                        end
                    end
                end

                AMO_CTRL_FAULT_WB: begin
                    if (amo_fault_wb_ready) begin
                        amo_ctrl_state_q <= AMO_CTRL_IDLE;
                    end
                end

                AMO_CTRL_ISSUE: begin
                    if (amo_o_ready) begin
                        amo_ctrl_state_q <= AMO_CTRL_EXEC;
                    end
                end

                AMO_CTRL_EXEC: begin
                    if (amo_o_wb_pkt.valid && amo_i_wb_ready) begin
                        amo_ctrl_state_q <= AMO_CTRL_IDLE;
                    end
                end

                default: begin
                    amo_ctrl_state_q <= AMO_CTRL_IDLE;
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (amo_dp_load_en) begin
            amo_ctrl_tag_q   <= ex1_o_agu0_tag;
            amo_ctrl_va_q    <= ex1_o_agu0_va;
            amo_ctrl_rs2_q   <= agu0_sb_st_data_q;
            amo_ctrl_f3_q    <= agu0_sb_amo_f3_q;
            amo_ctrl_op_q    <= agu0_sb_amo_op_q;
            amo_ctrl_rd_q    <= agu0_sb_rd_q;
            amo_ctrl_rd_we_q <= agu0_sb_rd_we_q;
        end
        if (amo_tlb_fault_en) begin
            amo_ctrl_fault_cause_q <= brg_o_dtlb0_exc_cause;
        end
    end

    generate
        if (P_ENABLE_MMU_SV39) begin : g_amo_pa_reg
            always_ff @(posedge clk) begin
                if (amo_tlb_cap_en) begin
                    amo_ctrl_pa_q <= brg_o_dtlb0_pa;
                end
            end
            assign amo_i_paddr = amo_ctrl_pa_q;
        end
        else begin : g_amo_pa_direct
            assign amo_ctrl_pa_q = {P_PA_W{1'b0}};
            assign amo_i_paddr   = amo_ctrl_va_q[P_PA_W-1:0];
            logic unused_amo_tlb_cap;
            assign unused_amo_tlb_cap = amo_tlb_cap_en;
        end
    endgenerate

    assign amo_i_flush          = global_flush;
    assign amo_i_trap_valid     = wb_o_trap_valid;
    assign amo_i_xret_valid     = csrsys_o_sys_mret || csrsys_o_sys_sret;
    assign amo_i_snoop_st_valid = mem_o_snoop_st_valid;
    assign amo_i_snoop_st_paddr = mem_o_snoop_st_paddr;

    assign amo_i_valid          = (amo_ctrl_state_q == AMO_CTRL_ISSUE);
    assign amo_i_funct3         = amo_ctrl_f3_q;
    assign amo_i_amo_op         = amo_ctrl_op_q;
    assign amo_i_tag            = amo_ctrl_tag_q;
    assign amo_i_rd             = amo_ctrl_rd_q;
    assign amo_i_rd_we          = amo_ctrl_rd_we_q;
    assign amo_i_vaddr          = amo_ctrl_va_q;
    assign amo_i_rs2_data       = amo_ctrl_rs2_q;

    assign amo_fault_wb_valid   = (amo_ctrl_state_q == AMO_CTRL_FAULT_WB);
    assign amo_dcache_inv_pulse = (amo_ctrl_state_q == AMO_CTRL_EXEC)
                               && amo_o_wb_pkt.valid && amo_i_wb_ready
                               && (amo_ctrl_op_q != 5'b00010)
                               && (!amo_o_wb_pkt.exc_valid);
    assign mem_i_m1_p0_is_load      = mem_rpl_pop ? mem_rpl_head_entry.is_load      : (agu1_rpl_valid_q ? agu1_rpl_is_load_q      : agu0_sb_is_load_q);
    assign mem_i_m1_p0_is_store     = mem_rpl_pop ? mem_rpl_head_entry.is_store     : (agu1_rpl_valid_q ? agu1_rpl_is_store_q     : agu0_sb_is_store_q);
    assign mem_i_m1_p0_va           = mem_rpl_pop ? mem_rpl_head_entry.va           : (agu1_rpl_valid_q ? agu1_rpl_va_q           : ex1_o_agu0_va);
    assign mem_i_m1_p0_st_data      = mem_rpl_pop ? mem_rpl_head_entry.st_data      : (agu1_rpl_valid_q ? agu1_rpl_st_data_q      : agu0_sb_st_data_q);
    assign mem_i_m1_p0_mem_size     = mem_rpl_pop ? mem_rpl_head_entry.mem_size     : (agu1_rpl_valid_q ? agu1_rpl_mem_size_q     : agu0_sb_mem_size_q);
    assign mem_i_m1_p0_mem_unsigned = mem_rpl_pop ? mem_rpl_head_entry.mem_unsigned : (agu1_rpl_valid_q ? agu1_rpl_mem_unsigned_q : agu0_sb_mem_unsigned_q);
    assign mem_i_m1_p0_rd           = mem_rpl_pop ? mem_rpl_head_entry.rd           : (agu1_rpl_valid_q ? agu1_rpl_rd_q           : agu0_sb_rd_q);
    assign mem_i_m1_p0_rd_we        = mem_rpl_pop ? mem_rpl_head_entry.rd_we        : (agu1_rpl_valid_q ? agu1_rpl_rd_we_q        : agu0_sb_rd_we_q);
    assign mem_i_m1_p0_tag          = mem_rpl_pop ? mem_rpl_head_entry.tag          : (agu1_rpl_valid_q ? agu1_rpl_tag_q          : ex1_o_agu0_tag);

    // Track MEM1 requests for 2 cycles to align with o_replay0/1_valid
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_trk_p0_s1_v_q <= 1'b0;
        end
        else if (global_flush) begin
            m1_trk_p0_s1_v_q <= 1'b0;
        end
        else begin
            m1_trk_p0_s1_v_q <= mem_i_m1_p0_valid;
        end
    end

    always_ff @(posedge clk) begin
        m1_trk_p0_s1_q.tag          <= mem_i_m1_p0_tag;
        m1_trk_p0_s1_q.va           <= mem_i_m1_p0_va;
        m1_trk_p0_s1_q.is_load      <= mem_i_m1_p0_is_load;
        m1_trk_p0_s1_q.is_store     <= mem_i_m1_p0_is_store;
        m1_trk_p0_s1_q.st_data      <= mem_i_m1_p0_st_data;
        m1_trk_p0_s1_q.mem_size     <= mem_i_m1_p0_mem_size;
        m1_trk_p0_s1_q.mem_unsigned <= mem_i_m1_p0_mem_unsigned;
        m1_trk_p0_s1_q.rd           <= mem_i_m1_p0_rd;
        m1_trk_p0_s1_q.rd_we        <= mem_i_m1_p0_rd_we;
        m1_trk_p0_s2_q              <= m1_trk_p0_s1_q;
    end

    generate
        if (P_NUM_MEM >= 2) begin : g_m1_trk_p1
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m1_trk_p1_s1_v_q <= 1'b0;
                end
                else if (global_flush) begin
                    m1_trk_p1_s1_v_q <= 1'b0;
                end
                else begin
                    m1_trk_p1_s1_v_q <= mem_i_m1_p1_valid;
                end
            end
            always_ff @(posedge clk) begin
                m1_trk_p1_s1_q.tag          <= mem_i_m1_p1_tag;
                m1_trk_p1_s1_q.va           <= mem_i_m1_p1_va;
                m1_trk_p1_s1_q.is_load      <= mem_i_m1_p1_is_load;
                m1_trk_p1_s1_q.is_store     <= mem_i_m1_p1_is_store;
                m1_trk_p1_s1_q.st_data      <= mem_i_m1_p1_st_data;
                m1_trk_p1_s1_q.mem_size     <= mem_i_m1_p1_mem_size;
                m1_trk_p1_s1_q.mem_unsigned <= mem_i_m1_p1_mem_unsigned;
                m1_trk_p1_s1_q.rd           <= mem_i_m1_p1_rd;
                m1_trk_p1_s1_q.rd_we        <= mem_i_m1_p1_rd_we;
                m1_trk_p1_s2_q              <= m1_trk_p1_s1_q;
            end
        end
        else begin : g_no_m1_trk_p1
            assign m1_trk_p1_s1_v_q = 1'b0;
            assign m1_trk_p1_s1_q   = '0;
            assign m1_trk_p1_s2_q   = '0;
        end
    endgenerate

    logic                   mem_rpl_push0;
    logic                   mem_rpl_push1;
    logic [1:0]             mem_rpl_push_cnt;
    logic [p_rpl_ptr_w-1:0] mem_rpl_tail_p1;

    logic       mem_rpl_adv;
    assign mem_rpl_done     = mem_rpl_s2_q && (!mem_o_replay0_valid) && (!global_flush);
    assign mem_rpl_adv      = mem_rpl_done || mem_rpl_discard;
    assign mem_rpl_push0    = mem_o_replay0_valid && (!mem_rpl_s2_q) && (!global_flush) && (!(partial_rollback_fire && sb_i_kill_tag_mask[m1_trk_p0_s2_q.tag]));
    assign mem_rpl_push1    = (P_NUM_MEM >= 2) && mem_o_replay1_valid && (!global_flush) && (!(partial_rollback_fire && sb_i_kill_tag_mask[m1_trk_p1_s2_q.tag]));
    assign mem_rpl_push_cnt = {1'b0, mem_rpl_push0} + {1'b0, mem_rpl_push1};
    assign mem_rpl_tail_p1  = mem_rpl_tail_q + p_rpl_ptr_w'(1);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_rpl_head_q   <= '0;
            mem_rpl_tail_q   <= '0;
            mem_rpl_count_q  <= '0;
            mem_rpl_wait_q   <= 2'd0;
            mem_rpl_s1_q     <= 1'b0;
            mem_rpl_s2_q     <= 1'b0;
            mem_rpl_killed_q <= '0;
        end
        else if (global_flush) begin
            mem_rpl_head_q   <= '0;
            mem_rpl_tail_q   <= '0;
            mem_rpl_count_q  <= '0;
            mem_rpl_wait_q   <= 2'd0;
            mem_rpl_s1_q     <= 1'b0;
            mem_rpl_s2_q     <= 1'b0;
            mem_rpl_killed_q <= '0;
        end
        else begin
            if (partial_rollback_fire) begin
                for (int r_i = 0; r_i < p_rpl_depth; r_i = r_i + 1) begin
                    if (sb_i_kill_tag_mask[mem_rpl_tag_q[r_i]]) begin
                        mem_rpl_killed_q[r_i] <= 1'b1;
                    end
                end
            end
            if (mem_rpl_push0) begin
                mem_rpl_tag_q[mem_rpl_tail_q]    <= m1_trk_p0_s2_q.tag;
                mem_rpl_killed_q[mem_rpl_tail_q] <= 1'b0;
            end
            if (mem_rpl_push1) begin
                mem_rpl_tag_q[mem_rpl_push0 ? mem_rpl_tail_p1 : mem_rpl_tail_q]    <= m1_trk_p1_s2_q.tag;
                mem_rpl_killed_q[mem_rpl_push0 ? mem_rpl_tail_p1 : mem_rpl_tail_q] <= 1'b0;
            end

            mem_rpl_tail_q  <= mem_rpl_tail_q + p_rpl_ptr_w'(mem_rpl_push_cnt);
            mem_rpl_head_q  <= mem_rpl_head_q + p_rpl_ptr_w'(mem_rpl_adv);
            mem_rpl_count_q <= mem_rpl_count_q + p_rpl_cnt_w'(mem_rpl_push_cnt) - p_rpl_cnt_w'(mem_rpl_adv);
            mem_rpl_s1_q    <= mem_rpl_pop;
            mem_rpl_s2_q    <= mem_rpl_s1_q;

            if (mem_rpl_pop) begin
                mem_rpl_wait_q <= 2'd2;
            end
            else if (mem_rpl_wait_q != 2'd0) begin
                mem_rpl_wait_q <= mem_rpl_wait_q - 2'd1;
            end
        end
    end

    logic [p_rpl_ptr_w-1:0] mem_rpl_push1_idx;
    mem_rpl_payload_t       mem_rpl_p0_pay;
    mem_rpl_payload_t       mem_rpl_p1_pay;
    logic                   mem_rpl_we_even;
    logic                   mem_rpl_we_odd;
    logic [1:0]             mem_rpl_wrow_even;
    logic [1:0]             mem_rpl_wrow_odd;
    mem_rpl_payload_t       mem_rpl_wdata_even;
    mem_rpl_payload_t       mem_rpl_wdata_odd;

    assign mem_rpl_push1_idx = mem_rpl_push0 ? mem_rpl_tail_p1 : mem_rpl_tail_q;
    assign mem_rpl_p0_pay = '{
        va:           m1_trk_p0_s2_q.va,
        is_load:      m1_trk_p0_s2_q.is_load,
        st_data:      m1_trk_p0_s2_q.st_data,
        mem_size:     m1_trk_p0_s2_q.mem_size[1:0],
        mem_unsigned: m1_trk_p0_s2_q.mem_unsigned,
        rd:           m1_trk_p0_s2_q.rd,
        rd_we:        m1_trk_p0_s2_q.rd_we
    };
    assign mem_rpl_p1_pay = '{
        va:           m1_trk_p1_s2_q.va,
        is_load:      m1_trk_p1_s2_q.is_load,
        st_data:      m1_trk_p1_s2_q.st_data,
        mem_size:     m1_trk_p1_s2_q.mem_size[1:0],
        mem_unsigned: m1_trk_p1_s2_q.mem_unsigned,
        rd:           m1_trk_p1_s2_q.rd,
        rd_we:        m1_trk_p1_s2_q.rd_we
    };

    assign mem_rpl_we_even    = (mem_rpl_push0 && (!mem_rpl_tail_q[0]))
                             || (mem_rpl_push1 && (!mem_rpl_push1_idx[0]));
    assign mem_rpl_wrow_even  = (mem_rpl_push1 && (!mem_rpl_push1_idx[0])) ? 2'(mem_rpl_push1_idx >> 1) : 2'(mem_rpl_tail_q >> 1);
    assign mem_rpl_wdata_even = (mem_rpl_push1 && (!mem_rpl_push1_idx[0])) ? mem_rpl_p1_pay             : mem_rpl_p0_pay;

    assign mem_rpl_we_odd     = (mem_rpl_push0 && mem_rpl_tail_q[0])
                             || (mem_rpl_push1 && mem_rpl_push1_idx[0]);
    assign mem_rpl_wrow_odd   = (mem_rpl_push1 && mem_rpl_push1_idx[0]) ? 2'(mem_rpl_push1_idx >> 1) : 2'(mem_rpl_tail_q >> 1);
    assign mem_rpl_wdata_odd  = (mem_rpl_push1 && mem_rpl_push1_idx[0]) ? mem_rpl_p1_pay             : mem_rpl_p0_pay;

    generate
        if (P_NUM_MEM >= 2) begin : g_mem_rpl_ram_2b
            always_ff @(posedge clk) begin
                if (mem_rpl_we_even) begin
                    mem_rpl_ram_even[mem_rpl_wrow_even] <= mem_rpl_wdata_even;
                end
            end
            always_ff @(posedge clk) begin
                if (mem_rpl_we_odd) begin
                    mem_rpl_ram_odd[mem_rpl_wrow_odd] <= mem_rpl_wdata_odd;
                end
            end
        end
        else begin : g_mem_rpl_ram_1b
            always_ff @(posedge clk) begin
                if (mem_rpl_push0) begin
                    mem_rpl_ram_1b[mem_rpl_tail_q] <= mem_rpl_p0_pay;
                end
            end
            logic unused_rpl_2b;
            assign unused_rpl_2b = mem_rpl_we_even ^ mem_rpl_we_odd
                                 ^ (^mem_rpl_wrow_even) ^ (^mem_rpl_wrow_odd)
                                 ^ (^mem_rpl_wdata_even) ^ (^mem_rpl_wdata_odd);
        end
    endgenerate

    assign mem_i_m1_p1_valid        = (P_NUM_MEM >= 2) ? agu1_mem_live          : 1'b0;
    assign mem_i_m1_p1_is_load      = (P_NUM_MEM >= 2) ? agu1_sb_is_load_q      : 1'b0;
    assign mem_i_m1_p1_is_store     = (P_NUM_MEM >= 2) ? agu1_sb_is_store_q     : 1'b0;
    assign mem_i_m1_p1_va           = (P_NUM_MEM >= 2) ? ex1_o_agu1_va          : {P_XLEN{1'b0}};
    assign mem_i_m1_p1_st_data      = (P_NUM_MEM >= 2) ? agu1_sb_st_data_q      : {P_XLEN{1'b0}};
    assign mem_i_m1_p1_mem_size     = (P_NUM_MEM >= 2) ? agu1_sb_mem_size_q     : 3'd0;
    assign mem_i_m1_p1_mem_unsigned = (P_NUM_MEM >= 2) ? agu1_sb_mem_unsigned_q : 1'b0;
    assign mem_i_m1_p1_rd           = (P_NUM_MEM >= 2) ? agu1_sb_rd_q           : 5'd0;
    assign mem_i_m1_p1_rd_we        = (P_NUM_MEM >= 2) ? agu1_sb_rd_we_q        : 1'b0;
    assign mem_i_m1_p1_tag          = (P_NUM_MEM >= 2) ? ex1_o_agu1_tag         : {p_tag_w{1'b0}};

    assign mem_i_commit0_valid      = wb_o_sbuf_commit_valid;
    assign mem_i_commit0_id         = wb_o_sbuf_commit_id;
    assign mem_i_commit1_valid      = wb_o_sbuf_commit1_valid;
    assign mem_i_commit1_id         = wb_o_sbuf_commit1_id;
    assign mem_i_commit2_valid      = (P_CORE_W >= 3) ? wb_o_sbuf_commit2_valid : 1'b0;
    assign mem_i_commit2_id         = (P_CORE_W >= 3) ? wb_o_sbuf_commit2_id    : {p_tag_w{1'b0}};

    // ========================================================================
    // Commit / WB Ring Connectivity (3W Alloc + 5-to-3 WB + Slow Port Arbiter)
    // ========================================================================
    assign wb_i_alloc0_valid     = disp_fire0;
    assign wb_i_alloc0_pc        = id_dec_uop[0].pc;
    assign wb_i_alloc0_is_rvc    = id_dec_uop[0].is_rvc;
    assign wb_i_alloc0_rd        = id_dec_uop[0].rd;
    assign wb_i_alloc0_rd_we     = id_dec_uop[0].rd_we;
    assign wb_i_alloc0_is_store  = id_dec_uop[0].is_store;
    assign wb_i_alloc0_is_serial = id_dec_uop[0].is_serial;
    assign wb_i_alloc0_exc_valid = id_dec_uop[0].exc_valid;
    assign wb_i_alloc0_exc_cause = id_dec_uop[0].exc_cause;
    assign wb_i_alloc0_tval      = (id_dec_uop[0].exc_cause == 4'd2) ?
                                   P_XLEN'(id_dec_uop[0].raw_inst) : id_dec_uop[0].pc;

    assign wb_i_alloc1_valid     = disp_fire1;
    assign wb_i_alloc1_pc        = id_dec_uop[1].pc;
    assign wb_i_alloc1_is_rvc    = id_dec_uop[1].is_rvc;
    assign wb_i_alloc1_rd        = id_dec_uop[1].rd;
    assign wb_i_alloc1_rd_we     = id_dec_uop[1].rd_we;
    assign wb_i_alloc1_is_store  = id_dec_uop[1].is_store;
    assign wb_i_alloc1_is_serial = id_dec_uop[1].is_serial;
    assign wb_i_alloc1_exc_valid = id_dec_uop[1].exc_valid;
    assign wb_i_alloc1_exc_cause = id_dec_uop[1].exc_cause;
    assign wb_i_alloc1_tval      = (id_dec_uop[1].exc_cause == 4'd2) ?
                                   P_XLEN'(id_dec_uop[1].raw_inst) : id_dec_uop[1].pc;

    assign wb_i_alloc2_valid     = (P_CORE_W >= 3) ? disp_fire2                : 1'b0;
    assign wb_i_alloc2_pc        = (P_CORE_W >= 3) ? id_dec_uop[2].pc          : {P_XLEN{1'b0}};
    assign wb_i_alloc2_is_rvc    = (P_CORE_W >= 3) ? id_dec_uop[2].is_rvc      : 1'b0;
    assign wb_i_alloc2_rd        = (P_CORE_W >= 3) ? id_dec_uop[2].rd          : 5'd0;
    assign wb_i_alloc2_rd_we     = (P_CORE_W >= 3) ? id_dec_uop[2].rd_we       : 1'b0;
    assign wb_i_alloc2_is_store  = (P_CORE_W >= 3) ? id_dec_uop[2].is_store    : 1'b0;
    assign wb_i_alloc2_is_serial = (P_CORE_W >= 3) ? id_dec_uop[2].is_serial   : 1'b0;
    assign wb_i_alloc2_exc_valid = (P_CORE_W >= 3) ? id_dec_uop[2].exc_valid   : 1'b0;
    assign wb_i_alloc2_exc_cause = (P_CORE_W >= 3) ? id_dec_uop[2].exc_cause   : 4'd0;
    assign wb_i_alloc2_tval      = (P_CORE_W >= 3) ? ((id_dec_uop[2].exc_cause == 4'd2) ?
                                   P_XLEN'(id_dec_uop[2].raw_inst) : id_dec_uop[2].pc) : {P_XLEN{1'b0}};

    assign wb_i_alloc_done0      = zmv_elim0;
    assign wb_i_alloc_data0      = zmv_data0;
    assign wb_i_alloc_done1      = zmv_elim1;
    assign wb_i_alloc_data1      = zmv_data1;
    assign wb_i_alloc_done2      = zmv_elim2;
    assign wb_i_alloc_data2      = zmv_data2;

    // BRU / Late WB Skid FIFO control (ALU0/ALU1 WB ready is always 1'b1 in u_commit_wb)
    logic            bru_wb_ready;
    logic            bru_wb_req_valid;
    bru_skid_entry_t bru_wb_req_pkt;
    bru_skid_entry_t bru_in_entry;
    logic            bru_in_valid;
    logic            bru_e0_keep;
    logic            bru_e1_keep;
    logic            bru_push_new;

    logic            bru_is_done_only;
    logic            bru_need_slow_wb;

    assign bru_is_done_only = ex1_o_bru_wb.valid
                           && (!ex1_o_bru_wb.exc_valid)
                           && ((!ex1_o_bru_wb.rd_we) || (ex1_o_bru_wb.rd == 5'd0));
    assign bru_need_slow_wb = ex1_o_bru_wb.valid && (!bru_is_done_only);

    assign wb_i_wb_bru_done_valid = bru_is_done_only || late_alu_o_br_valid;
    assign wb_i_wb_bru_done_tag   = late_alu_o_br_valid ? late_alu_o_wb.tag : ex1_o_bru_wb.tag;

    logic            late_wb_ready;
    logic            late_wb_req_valid;
    p8_pkg::wb_pkt_t late_wb_req_pkt;
    logic            late_in_raw;
    logic            late_in_valid;
    logic            late_e0_keep;
    logic            late_e1_keep;
    logic            late_push_new;

    assign late_wb_ready     = slow_arb_ready && (!async_eff_valid);
    assign late_in_raw       = P_ENABLE_LATE_ALU && late_alu_o_wb.valid && (!late_alu_o_br_valid);
    assign late_in_valid     = late_in_raw
                            && !(partial_rollback_fire && sb_i_kill_tag_mask[late_alu_o_wb.tag]);
    assign late_wb_req_valid = (late_skid_cnt_q != 2'd0) || late_in_raw;
    assign late_wb_req_pkt   = (late_skid_cnt_q != 2'd0) ? late_skid_q[0] : late_alu_o_wb;
    assign late_e0_keep      = (late_skid_cnt_q >= 2'd1)
                            && (!late_wb_ready)
                            && !(partial_rollback_fire && sb_i_kill_tag_mask[late_skid_q[0].tag]);
    assign late_e1_keep      = (late_skid_cnt_q == 2'd2)
                            && !(partial_rollback_fire && sb_i_kill_tag_mask[late_skid_q[1].tag]);
    assign late_push_new     = late_in_valid
                            && ((late_skid_cnt_q != 2'd0) || (!late_wb_ready));

    logic bru_skid_any;
    logic bru_skid_other;
    logic bru_skid_wr_en;
    logic bru_skid_wr_idx;

    assign bru_skid_any     = |bru_skid_valid_q;
    assign bru_skid_other   = ~bru_skid_head_q;
    assign bru_in_entry     = '{tag: ex1_o_bru_wb.tag, rd: ex1_o_bru_wb.rd, data_hi: ex1_o_bru_wb.data[p_pc_comp_w:1]};
    assign bru_wb_ready     = slow_arb_ready && (!async_eff_valid) && (!late_wb_req_valid);
    assign bru_wb_req_valid = bru_skid_any || bru_need_slow_wb;
    assign bru_wb_req_pkt   = bru_skid_any ? bru_skid_q[bru_skid_head_q] : bru_in_entry;

    assign bru_in_valid = bru_need_slow_wb
                       && !(partial_rollback_fire && sb_i_kill_tag_mask[ex1_o_bru_wb.tag]);
    assign bru_e0_keep  = bru_skid_valid_q[bru_skid_head_q]
                       && (!bru_wb_ready)
                       && !(partial_rollback_fire && sb_i_kill_tag_mask[bru_skid_q[bru_skid_head_q].tag]);
    assign bru_e1_keep  = bru_skid_valid_q[bru_skid_other]
                       && !(partial_rollback_fire && sb_i_kill_tag_mask[bru_skid_q[bru_skid_other].tag]);
    assign bru_push_new = bru_in_valid
                       && (bru_skid_any || (!bru_wb_ready));

    assign bru_skid_wr_en  = (!global_flush) && bru_push_new && (!(bru_e0_keep && bru_e1_keep));
    assign bru_skid_wr_idx = bru_e0_keep ? bru_skid_other : bru_skid_head_q;

    always_ff @(posedge clk) begin
        if (bru_skid_wr_en) begin
            bru_skid_q[bru_skid_wr_idx] <= bru_in_entry;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bru_skid_valid_q <= 2'b00;
            bru_skid_head_q  <= 1'b0;
        end
        else if (global_flush) begin
            bru_skid_valid_q <= 2'b00;
            bru_skid_head_q  <= 1'b0;
        end
        else begin
            if (bru_e0_keep) begin
                bru_skid_valid_q[bru_skid_head_q] <= 1'b1;
                bru_skid_valid_q[bru_skid_other]  <= bru_e1_keep || bru_push_new;
            end
            else if (bru_e1_keep) begin
                bru_skid_head_q                   <= bru_skid_other;
                bru_skid_valid_q[bru_skid_other]  <= 1'b1;
                bru_skid_valid_q[bru_skid_head_q] <= bru_push_new;
            end
            else if (bru_push_new) begin
                bru_skid_valid_q[bru_skid_head_q] <= 1'b1;
                bru_skid_valid_q[bru_skid_other]  <= 1'b0;
            end
            else begin
                bru_skid_valid_q <= 2'b00;
            end
        end
    end

    generate
        if (P_ENABLE_LATE_ALU) begin : g_late_skid_ff
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    late_skid_cnt_q <= 2'd0;
                    late_skid_q[0]  <= '0;
                    late_skid_q[1]  <= '0;
                end
                else if (global_flush) begin
                    late_skid_cnt_q <= 2'd0;
                end
                else begin
                    if (late_e0_keep && late_e1_keep) begin
                        late_skid_cnt_q <= 2'd2;
                    end
                    else if (late_e0_keep && late_push_new) begin
                        late_skid_q[1]  <= late_alu_o_wb;
                        late_skid_cnt_q <= 2'd2;
                    end
                    else if (late_e0_keep) begin
                        late_skid_cnt_q <= 2'd1;
                    end
                    else if (late_e1_keep && late_push_new) begin
                        late_skid_q[0]  <= late_skid_q[1];
                        late_skid_q[1]  <= late_alu_o_wb;
                        late_skid_cnt_q <= 2'd2;
                    end
                    else if (late_e1_keep) begin
                        late_skid_q[0]  <= late_skid_q[1];
                        late_skid_cnt_q <= 2'd1;
                    end
                    else if (late_push_new) begin
                        late_skid_q[0]  <= late_alu_o_wb;
                        late_skid_cnt_q <= 2'd1;
                    end
                    else begin
                        late_skid_cnt_q <= 2'd0;
                    end
                end
            end
        end
        else begin : g_no_late_skid_ff
            assign late_skid_cnt_q = 2'd0;
            assign late_skid_q[0]  = '0;
            assign late_skid_q[1]  = '0;
        end
    endgenerate

    // ALU0 / ALU1 WB ports (EX1 ALU never raises exceptions; slow_arb steers onto MEM0 only)
    assign wb_i_wb_alu0_valid     = ex1_o_ex1_wb0.valid;
    assign wb_i_wb_alu0_tag       = ex1_o_ex1_wb0.tag;
    assign wb_i_wb_alu0_rd        = ex1_o_ex1_wb0.rd;
    assign wb_i_wb_alu0_rd_we     = ex1_o_ex1_wb0.rd_we;
    assign wb_i_wb_alu0_data      = ex1_o_ex1_wb0.data;
    assign wb_i_wb_alu0_exc_valid = 1'b0;
    assign wb_i_wb_alu0_exc_cause = 4'd0;
    assign wb_i_wb_alu0_tval      = {P_XLEN{1'b0}};

    assign wb_i_wb_alu1_valid     = (P_NUM_ALU >= 2) ? (ex1_o_ex1_wb1.valid || ((!P_ENABLE_SLOW_WB) && slow_steer_alu1 && slow_arb_valid)) : 1'b0;
    assign wb_i_wb_alu1_tag       = (P_NUM_ALU >= 2) ? (ex1_o_ex1_wb1.valid ? ex1_o_ex1_wb1.tag       : slow_arb_tag)       : {p_tag_w{1'b0}};
    assign wb_i_wb_alu1_rd        = (P_NUM_ALU >= 2) ? (ex1_o_ex1_wb1.valid ? ex1_o_ex1_wb1.rd        : slow_arb_rd)        : 5'd0;
    assign wb_i_wb_alu1_rd_we     = (P_NUM_ALU >= 2) ? (ex1_o_ex1_wb1.valid ? ex1_o_ex1_wb1.rd_we     : slow_arb_rd_we)     : 1'b0;
    assign wb_i_wb_alu1_data      = (P_NUM_ALU >= 2) ? (P_ENABLE_SLOW_WB ? ex1_o_ex1_wb1.data : wk_data_bus[p_num_wakeup-1]) : {P_XLEN{1'b0}};
    assign wb_i_wb_alu1_exc_valid = (P_NUM_ALU >= 2) ? ((!P_ENABLE_SLOW_WB) && slow_steer_alu1 && slow_arb_valid && slow_arb_exc_valid) : 1'b0;
    assign wb_i_wb_alu1_exc_cause = (P_NUM_ALU >= 2) ? slow_arb_exc_cause : 4'd0;
    assign wb_i_wb_alu1_tval      = (P_NUM_ALU >= 2) ? slow_arb_tval      : {P_XLEN{1'b0}};

    // MEM0 / MEM1 WB ports (with AGU misaligned exception injection when MEM2 port idle)
    logic [p_tag_w-1:0] mem0_raw_tag;
    logic [4:0]         mem0_raw_rd;
    logic               mem0_raw_rd_we;
    logic [P_XLEN-1:0]  mem0_raw_data;
    logic               mem0_raw_exc_valid;
    logic [3:0]         mem0_raw_exc_cause;
    logic [P_XLEN-1:0]  mem0_raw_tval;

    assign mem0_raw_valid     = mem_o_wb0_valid || ex1_o_agu0_exc_valid;
    assign mem0_raw_tag       = mem_o_wb0_valid ? mem_o_wb0_tag       : ex1_o_agu0_tag;
    assign mem0_raw_rd        = mem_o_wb0_valid ? mem_o_wb0_rd        : 5'd0;
    assign mem0_raw_rd_we     = mem_o_wb0_valid ? mem_o_wb0_rd_we     : 1'b0;
    assign mem0_raw_data      = mem_o_wb0_data;
    assign mem0_raw_exc_valid = mem_o_wb0_valid ? mem_o_wb0_exc_valid : ex1_o_agu0_exc_valid;
    assign mem0_raw_exc_cause = mem_o_wb0_valid ? mem_o_wb0_exc_cause : ex1_o_agu0_exc_cause;
    assign mem0_raw_tval      = mem_o_wb0_valid ? mem_o_wb0_tval      : ex1_o_agu0_va;

    assign wb_i_wb_mem1_valid     = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid || ex1_o_agu1_exc_valid)                     : 1'b0;
    assign wb_i_wb_mem1_tag       = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_tag       : ex1_o_agu1_tag)      : {p_tag_w{1'b0}};
    assign wb_i_wb_mem1_rd        = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_rd        : 5'd0)                : 5'd0;
    assign wb_i_wb_mem1_rd_we     = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_rd_we     : 1'b0)                : 1'b0;
    assign wb_i_wb_mem1_data      = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_data      : {P_XLEN{1'b0}})      : {P_XLEN{1'b0}};
    assign wb_i_wb_mem1_exc_valid = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_exc_valid : ex1_o_agu1_exc_valid): 1'b0;
    assign wb_i_wb_mem1_exc_cause = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_exc_cause : ex1_o_agu1_exc_cause): 4'd0;
    assign wb_i_wb_mem1_tval      = (P_NUM_MEM >= 2) ? (mem_o_wb1_valid ? mem_o_wb1_tval      : ex1_o_agu1_va)       : {P_XLEN{1'b0}};

    // 8-entry Async WB Ring Skid Buffer (used only when P_ENABLE_SLOW_WB==0 to share WB1 with MEM0)
    generate
        if (P_ENABLE_SLOW_WB) begin : g_async_direct
            assign async_fifo_nonempty = 1'b0;
            assign async_eff_valid     = mem_o_async_wb_valid;
            assign async_eff_tag       = mem_o_async_wb_tag;
            assign async_eff_rd        = mem_o_async_wb_rd;
            assign async_eff_rd_we     = mem_o_async_wb_rd_we;
            assign async_eff_data      = mem_o_async_wb_data;
            assign async_eff_exc_valid = mem_o_async_wb_exc_valid;
            assign async_eff_exc_cause = mem_o_async_wb_exc_cause;
            assign slow_arb_ready      = wb_o_wb_slow_ready;
        end
        else begin : g_async_skid
            localparam int p_af_pay_w = 5 + 1 + P_XLEN + 1 + 4;
            logic [p_af_pay_w-1:0] af_ram [0:3];
            logic [3:0]            af_valid_q;
            logic [p_tag_w-1:0]    af_tag_q [0:3];
            logic [1:0]            af_head_q;
            logic [1:0]            af_tail_q;
            logic [2:0]            af_cnt_q;
            logic                  af_head_live;
            logic                  af_pop;
            logic                  af_push;
            logic                  af_in_killed;
            logic [p_af_pay_w-1:0] af_rd_pay;
            logic                  unused_wb_slow_rdy;

            assign unused_wb_slow_rdy  = wb_o_wb_slow_ready;
            assign slow_arb_ready      = slow_steer_mem0 || slow_steer_alu1 || slow_steer_alu0;
            assign async_fifo_nonempty = (af_cnt_q != 3'd0);
            assign af_head_live        = async_fifo_nonempty && af_valid_q[af_head_q];
            assign af_in_killed        = partial_rollback_fire && sb_i_kill_tag_mask[mem_o_async_wb_tag];
            assign af_rd_pay           = af_ram[af_head_q];

            assign async_eff_valid     = async_fifo_nonempty ? af_head_live
                                                             : mem_o_async_wb_valid;
            assign async_eff_tag       = async_fifo_nonempty ? af_tag_q[af_head_q]                 : mem_o_async_wb_tag;
            assign async_eff_rd        = async_fifo_nonempty ? af_rd_pay[p_af_pay_w-1 -: 5]        : mem_o_async_wb_rd;
            assign async_eff_rd_we     = async_fifo_nonempty ? af_rd_pay[P_XLEN+5]                 : mem_o_async_wb_rd_we;
            assign async_eff_data      = async_fifo_nonempty ? af_rd_pay[P_XLEN+4 : 5]             : mem_o_async_wb_data;
            assign async_eff_exc_valid = async_fifo_nonempty ? af_rd_pay[4]                        : mem_o_async_wb_exc_valid;
            assign async_eff_exc_cause = async_fifo_nonempty ? af_rd_pay[3:0]                      : mem_o_async_wb_exc_cause;

            assign af_pop  = async_fifo_nonempty && ((!af_head_live) || slow_arb_ready);
            assign af_push = mem_o_async_wb_valid && (!af_in_killed)
                          && (async_fifo_nonempty || (!slow_arb_ready));

            always_ff @(posedge clk) begin
                if (af_push) begin
                    af_ram[af_tail_q]   <= {mem_o_async_wb_rd, mem_o_async_wb_rd_we, mem_o_async_wb_data,
                                            mem_o_async_wb_exc_valid, mem_o_async_wb_exc_cause};
                    af_tag_q[af_tail_q] <= mem_o_async_wb_tag;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    af_head_q  <= 2'd0;
                    af_tail_q  <= 2'd0;
                    af_cnt_q   <= 3'd0;
                    af_valid_q <= 4'd0;
                end
                else if (global_flush) begin
                    af_head_q  <= 2'd0;
                    af_tail_q  <= 2'd0;
                    af_cnt_q   <= 3'd0;
                    af_valid_q <= 4'd0;
                end
                else begin
                    if (partial_rollback_fire) begin
                        for (int k = 0; k < 4; k = k + 1) begin
                            if (af_valid_q[k] && sb_i_kill_tag_mask[af_tag_q[k]]) begin
                                af_valid_q[k] <= 1'b0;
                            end
                        end
                    end
                    if (af_pop) begin
                        af_valid_q[af_head_q] <= 1'b0;
                        af_head_q             <= af_head_q + 2'd1;
                    end
                    if (af_push) begin
                        af_valid_q[af_tail_q] <= 1'b1;
                        af_tail_q             <= af_tail_q + 2'd1;
                    end
                    af_cnt_q <= af_cnt_q + (af_push ? 3'd1 : 3'd0) - (af_pop ? 3'd1 : 3'd0);
                end
            end
        end
    endgenerate

    // Slow WB port arbiter: Async MEM (MSHR/MMIO) > Late > BRU > CSR/SYS > MUL/DIV > AMO
    // Only CSR/SYS and AMO (both fault & exec use amo_ctrl_va_q) ever produce non-zero tval.
    assign slow_arb_tval = csrsys_o_wb.valid ? csrsys_o_wb.tval : amo_ctrl_va_q;

    logic [P_XLEN-1:0] bru_wb_req_data64;
    logic [P_XLEN-1:0] slow_data_lo;
    logic [P_XLEN-1:0] slow_data_hi;

    assign bru_wb_req_data64 = {{(P_XLEN - p_pc_comp_w - 1){bru_wb_req_pkt.data_hi[p_pc_comp_w-1]}}, bru_wb_req_pkt.data_hi, 1'b0};
    assign slow_data_lo      = csrsys_o_wb.valid     ? csrsys_o_wb.data     :
                               muldiv_o_wb_pkt.valid ? muldiv_o_wb_pkt.data :
                                                       amo_o_wb_pkt.data;
    assign slow_data_hi      = (P_ENABLE_LATE_ALU && late_wb_req_valid) ? late_wb_req_pkt.data :
                               bru_wb_req_valid                         ? bru_wb_req_data64    :
                                                                          slow_data_lo;
    assign slow_arb_data     = async_eff_valid ? async_eff_data : slow_data_hi;

    always_comb begin
        slow_arb_valid     = 1'b0;
        slow_arb_tag       = {p_tag_w{1'b0}};
        slow_arb_rd        = 5'd0;
        slow_arb_rd_we     = 1'b0;
        slow_arb_exc_valid = 1'b0;
        slow_arb_exc_cause = 4'd0;

        if (async_eff_valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = async_eff_tag;
            slow_arb_rd        = async_eff_rd;
            slow_arb_rd_we     = async_eff_rd_we;
            slow_arb_exc_valid = async_eff_exc_valid;
            slow_arb_exc_cause = async_eff_exc_cause;
        end
        else if (P_ENABLE_LATE_ALU && late_wb_req_valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = late_wb_req_pkt.tag;
            slow_arb_rd        = late_wb_req_pkt.rd;
            slow_arb_rd_we     = late_wb_req_pkt.rd_we;
            slow_arb_exc_valid = late_wb_req_pkt.exc_valid;
            slow_arb_exc_cause = late_wb_req_pkt.exc_cause;
        end
        else if (bru_wb_req_valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = bru_wb_req_pkt.tag;
            slow_arb_rd        = bru_wb_req_pkt.rd;
            slow_arb_rd_we     = 1'b1;
        end
        else if (csrsys_o_wb.valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = csrsys_o_wb.tag;
            slow_arb_rd        = csrsys_o_wb.rd;
            slow_arb_rd_we     = csrsys_o_wb.rd_we;
            slow_arb_exc_valid = csrsys_o_wb.exc_valid;
            slow_arb_exc_cause = csrsys_o_wb.exc_cause;
        end
        else if (muldiv_o_wb_pkt.valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = muldiv_o_wb_pkt.tag;
            slow_arb_rd        = muldiv_o_wb_pkt.rd;
            slow_arb_rd_we     = muldiv_o_wb_pkt.rd_we;
        end
        else if (amo_fault_wb_valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = amo_ctrl_tag_q;
            slow_arb_exc_valid = 1'b1;
            slow_arb_exc_cause = amo_ctrl_fault_cause_q;
        end
        else if (amo_o_wb_pkt.valid) begin
            slow_arb_valid     = 1'b1;
            slow_arb_tag       = amo_o_wb_pkt.tag;
            slow_arb_rd        = amo_o_wb_pkt.rd;
            slow_arb_rd_we     = amo_o_wb_pkt.rd_we;
            slow_arb_exc_valid = amo_o_wb_pkt.exc_valid;
            slow_arb_exc_cause = amo_o_wb_pkt.exc_cause;
        end
    end

    generate
        if (P_ENABLE_SLOW_WB) begin : g_wb_port_sep
            assign wb_i_wb_mem0_valid     = mem0_raw_valid;
            assign wb_i_wb_mem0_tag       = mem0_raw_tag;
            assign wb_i_wb_mem0_rd        = mem0_raw_rd;
            assign wb_i_wb_mem0_rd_we     = mem0_raw_rd_we;
            assign wb_i_wb_mem0_data      = mem0_raw_data;
            assign wb_i_wb_mem0_exc_valid = mem0_raw_exc_valid;
            assign wb_i_wb_mem0_exc_cause = mem0_raw_exc_cause;
            assign wb_i_wb_mem0_tval      = mem0_raw_tval;

            assign wb_i_wb_slow_valid     = slow_arb_valid;
            assign wb_i_wb_slow_tag       = slow_arb_tag;
            assign wb_i_wb_slow_rd        = slow_arb_rd;
            assign wb_i_wb_slow_rd_we     = slow_arb_rd_we;
            assign wb_i_wb_slow_data      = slow_arb_data;
            assign wb_i_wb_slow_exc_valid = slow_arb_exc_valid;
            assign wb_i_wb_slow_exc_cause = slow_arb_exc_cause;
            assign wb_i_wb_slow_tval      = slow_arb_tval;
        end
        else begin : g_wb_port_merged
            assign wb_i_wb_mem0_valid     = mem0_raw_valid || (slow_steer_mem0 && slow_arb_valid);
            assign wb_i_wb_mem0_tag       = mem0_raw_valid ? mem0_raw_tag       : slow_arb_tag;
            assign wb_i_wb_mem0_rd        = mem0_raw_valid ? mem0_raw_rd        : slow_arb_rd;
            assign wb_i_wb_mem0_rd_we     = mem0_raw_valid ? mem0_raw_rd_we     : slow_arb_rd_we;
            assign wb_i_wb_mem0_data      = wk_data_bus[1];
            assign wb_i_wb_mem0_exc_valid = mem0_raw_valid ? mem0_raw_exc_valid : slow_arb_exc_valid;
            assign wb_i_wb_mem0_exc_cause = mem0_raw_valid ? mem0_raw_exc_cause : slow_arb_exc_cause;
            assign wb_i_wb_mem0_tval      = mem0_raw_valid ? mem0_raw_tval      : slow_arb_tval;

            assign wb_i_wb_slow_valid     = 1'b0;
            assign wb_i_wb_slow_tag       = {p_tag_w{1'b0}};
            assign wb_i_wb_slow_rd        = 5'd0;
            assign wb_i_wb_slow_rd_we     = 1'b0;
            assign wb_i_wb_slow_data      = {P_XLEN{1'b0}};
            assign wb_i_wb_slow_exc_valid = 1'b0;
            assign wb_i_wb_slow_exc_cause = 4'd0;
            assign wb_i_wb_slow_tval      = {P_XLEN{1'b0}};
        end
    endgenerate

    assign csrsys_i_wb_ready  = slow_arb_ready && (!async_eff_valid) && (!late_wb_req_valid) && (!bru_wb_req_valid);
    assign muldiv_i_wb_ready  = slow_arb_ready && (!async_eff_valid) && (!late_wb_req_valid) && (!bru_wb_req_valid) && (!csrsys_o_wb.valid);
    assign amo_fault_wb_ready = slow_arb_ready && (!async_eff_valid) && (!late_wb_req_valid) && (!bru_wb_req_valid) && (!csrsys_o_wb.valid) && (!muldiv_o_wb_pkt.valid);
    assign amo_i_wb_ready     = slow_arb_ready && (!async_eff_valid) && (!late_wb_req_valid) && (!bru_wb_req_valid) && (!csrsys_o_wb.valid) && (!muldiv_o_wb_pkt.valid) && (!amo_fault_wb_valid);

    assign wb_i_br_mispred   = partial_rollback_fire;
    assign wb_i_br_tag       = late_br_mispred   ? late_alu_o_wb.tag :
                                                   ex1_o_bru_wb.tag;
    assign wb_i_irq_valid    = csr_o_irq_valid;
    assign wb_i_irq_cause    = csr_o_irq_cause;
    assign wb_i_irq_hold     = csrsys_o_csr_irq_hold;

    // 3W GPR Writeback from Commit/WB Ring
    assign gpr_i_we0         = wb_o_gpr_we0;
    assign gpr_i_waddr0      = wb_o_gpr_waddr0;
    assign gpr_i_wdata0      = wb_o_gpr_wdata0;
    assign gpr_i_we1         = wb_o_gpr_we1;
    assign gpr_i_waddr1      = wb_o_gpr_waddr1;
    assign gpr_i_wdata1      = wb_o_gpr_wdata1;
    assign gpr_i_we2         = (P_CORE_W >= 3) ? wb_o_gpr_we2    : 1'b0;
    assign gpr_i_waddr2      = (P_CORE_W >= 3) ? wb_o_gpr_waddr2 : 5'd0;
    assign gpr_i_wdata2      = (P_CORE_W >= 3) ? wb_o_gpr_wdata2 : {P_XLEN{1'b0}};

    // ========================================================================
    // Memory Bridge Connectivity (IF + MEM1/2 <-> M0/M1 AXI4-Full)
    // ========================================================================
    assign brg_i_if_redirect_valid = if_i_redirect_valid;
    assign brg_i_if_fb_busy        = if_o_fb_valid[0];
    assign brg_i_mem_flush         = global_flush;
    assign brg_i_lsu_write_busy    = !mem_o_sbuf_empty;
    assign brg_i_cur_priv          = csr_o_cur_priv;
    assign brg_i_satp              = 64'(csr_o_satp);
    assign brg_i_mstatus_mprv      = csr_o_mstatus_mprv;
    assign brg_i_mstatus_mpp       = csr_o_mstatus_mpp;
    assign brg_i_mmu_sfence_busy   = i_mmu_sfence_busy;
    assign csr_i_mtime             = i_mtime;

    assign brg_i_if_itlb_req_valid = if_o_itlb_req_valid;
    assign brg_i_if_itlb_req_vaddr = if_o_itlb_req_vaddr;
    assign if_i_itlb_req_ready     = brg_o_if_itlb_req_ready;
    assign if_i_itlb_resp_valid    = brg_o_if_itlb_resp_valid;
    assign if_i_itlb_resp_paddr    = brg_o_if_itlb_resp_paddr;
    assign if_i_itlb_resp_exc_valid = brg_o_if_itlb_resp_exc_valid;
    assign if_i_itlb_resp_exc_cause = brg_o_if_itlb_resp_exc_cause;

    assign brg_i_if_axi_arid       = if_o_axi_arid;
    assign brg_i_if_axi_araddr     = if_o_axi_araddr;
    assign brg_i_if_axi_arlen      = if_o_axi_arlen;
    assign brg_i_if_axi_arsize     = if_o_axi_arsize;
    assign brg_i_if_axi_arburst    = if_o_axi_arburst;
    assign brg_i_if_axi_arvalid    = if_o_axi_arvalid;
    assign if_i_axi_arready        = brg_o_if_axi_arready;
    assign if_i_axi_rid            = brg_o_if_axi_rid;
    assign if_i_axi_rdata          = brg_o_if_axi_rdata;
    assign if_i_axi_rresp          = brg_o_if_axi_rresp;
    assign if_i_axi_rlast          = brg_o_if_axi_rlast;
    assign if_i_axi_rvalid         = brg_o_if_axi_rvalid;
    assign brg_i_if_axi_rready     = if_o_axi_rready;

    // Decouple D-TLB lookup valid from br_mispred_fire/sb_i_kill_tag_mask (cuts EX2->SB->DTLB->SBUF path)
    logic m1_p0_dtlb_valid_raw;
    logic m1_p1_dtlb_valid_raw;
    logic unused_mem_dtlb_valid;
    assign m1_p0_dtlb_valid_raw    = mem_rpl_pop      ? 1'b1 :
                                     agu1_rpl_valid_q ? 1'b1 :
                                                        (ex1_o_agu0_valid && (!ex1_o_agu0_exc_valid) && (!agu0_sb_is_amo_q));
    assign m1_p1_dtlb_valid_raw    = ex1_o_agu1_valid && (!ex1_o_agu1_exc_valid);
    assign unused_mem_dtlb_valid   = mem_o_dtlb0_valid ^ mem_o_dtlb1_valid;

    assign brg_i_dtlb0_valid       = (amo_ctrl_state_q == AMO_CTRL_TLB) ? 1'b1 : m1_p0_dtlb_valid_raw;
    assign brg_i_dtlb0_va          = (amo_ctrl_state_q == AMO_CTRL_TLB) ? amo_ctrl_va_q : mem_o_dtlb0_va;
    assign brg_i_dtlb0_is_store    = (amo_ctrl_state_q == AMO_CTRL_TLB) ? (amo_ctrl_op_q != 5'b00010) : mem_o_dtlb0_is_store;
    assign mem_i_dtlb0_hit         = brg_o_dtlb0_hit;
    assign mem_i_dtlb0_pa          = brg_o_dtlb0_pa;
    assign mem_i_dtlb0_fault       = brg_o_dtlb0_fault;
    assign mem_i_dtlb0_exc_cause   = brg_o_dtlb0_exc_cause;

    assign brg_i_dtlb1_valid       = (P_NUM_MEM >= 2) ? m1_p1_dtlb_valid_raw : 1'b0;
    assign brg_i_dtlb1_va          = (P_NUM_MEM >= 2) ? mem_o_dtlb1_va       : {P_XLEN{1'b0}};
    assign brg_i_dtlb1_is_store    = (P_NUM_MEM >= 2) ? mem_o_dtlb1_is_store : 1'b0;
    assign mem_i_dtlb1_hit         = brg_o_dtlb1_hit;
    assign mem_i_dtlb1_pa          = brg_o_dtlb1_pa;
    assign mem_i_dtlb1_fault       = brg_o_dtlb1_fault;
    assign mem_i_dtlb1_exc_cause   = brg_o_dtlb1_exc_cause;

    assign brg_i_mshr_axi_arvalid  = mem_o_mshr_axi_arvalid;
    assign mem_i_mshr_axi_arready  = brg_o_mshr_axi_arready;
    assign brg_i_mshr_axi_arid     = mem_o_mshr_axi_arid;
    assign brg_i_mshr_axi_araddr   = mem_o_mshr_axi_araddr;
    assign brg_i_mshr_axi_arlen    = mem_o_mshr_axi_arlen;
    assign brg_i_mshr_axi_arsize   = mem_o_mshr_axi_arsize;
    assign brg_i_mshr_axi_arburst  = mem_o_mshr_axi_arburst;
    assign mem_i_mshr_axi_rvalid   = brg_o_mshr_axi_rvalid;
    assign brg_i_mshr_axi_rready   = mem_o_mshr_axi_rready;
    assign mem_i_mshr_axi_rid      = brg_o_mshr_axi_rid;
    assign mem_i_mshr_axi_rdata    = brg_o_mshr_axi_rdata;
    assign mem_i_mshr_axi_rresp    = brg_o_mshr_axi_rresp;
    assign mem_i_mshr_axi_rlast    = brg_o_mshr_axi_rlast;

    assign brg_i_mmio_axi_arvalid  = mem_o_mmio_axi_arvalid;
    assign mem_i_mmio_axi_arready  = brg_o_mmio_axi_arready;
    assign brg_i_mmio_axi_arid     = mem_o_mmio_axi_arid;
    assign brg_i_mmio_axi_araddr   = mem_o_mmio_axi_araddr;
    assign brg_i_mmio_axi_arlen    = mem_o_mmio_axi_arlen;
    assign brg_i_mmio_axi_arsize   = mem_o_mmio_axi_arsize;
    assign brg_i_mmio_axi_arburst  = mem_o_mmio_axi_arburst;
    assign mem_i_mmio_axi_rvalid   = brg_o_mmio_axi_rvalid;
    assign brg_i_mmio_axi_rready   = mem_o_mmio_axi_rready;
    assign mem_i_mmio_axi_rid      = brg_o_mmio_axi_rid;
    assign mem_i_mmio_axi_rdata    = brg_o_mmio_axi_rdata;
    assign mem_i_mmio_axi_rresp    = brg_o_mmio_axi_rresp;
    assign mem_i_mmio_axi_rlast    = brg_o_mmio_axi_rlast;

    assign brg_i_st_axi_awvalid    = mem_o_axi_awvalid;
    assign mem_i_axi_awready       = brg_o_st_axi_awready;
    assign brg_i_st_axi_awid       = mem_o_axi_awid;
    assign brg_i_st_axi_awaddr     = mem_o_axi_awaddr;
    assign brg_i_st_axi_awlen      = mem_o_axi_awlen;
    assign brg_i_st_axi_awsize     = mem_o_axi_awsize;
    assign brg_i_st_axi_awburst    = mem_o_axi_awburst;
    assign brg_i_st_axi_wvalid     = mem_o_axi_wvalid;
    assign mem_i_axi_wready        = brg_o_st_axi_wready;
    assign brg_i_st_axi_wdata      = mem_o_axi_wdata;
    assign brg_i_st_axi_wstrb      = mem_o_axi_wstrb;
    assign brg_i_st_axi_wlast      = mem_o_axi_wlast;
    assign mem_i_axi_bvalid        = brg_o_st_axi_bvalid;
    assign brg_i_st_axi_bready     = mem_o_axi_bready;
    assign mem_i_axi_bid           = brg_o_st_axi_bid;
    assign mem_i_axi_bresp         = brg_o_st_axi_bresp;

    // ========================================================================
    // Observability PC Shadow Table (gated by P_ENABLE_COMMIT_PC_OBS)
    // ========================================================================
    generate
        if (P_ENABLE_COMMIT_PC_OBS) begin : g_commit_pc_obs
            logic [P_XLEN-1:0]  commit_pc_tbl_q [0:p_rob_depth-1];
            logic [P_XLEN-1:0]  commit_pc0_q;
            logic [P_XLEN-1:0]  commit_pc1_q;
            logic [P_XLEN-1:0]  commit_pc2_q;
            logic [p_tag_w-1:0] rob_head_p1;
            logic [p_tag_w-1:0] rob_head_p2;

            assign rob_head_p1 = (wb_o_rob_head_id == p_rob_last_tag)  ? p_tag_w'(0) : (wb_o_rob_head_id + p_tag_w'(1));
            assign rob_head_p2 = (wb_o_rob_head_id == p_rob_last2_tag) ? p_tag_w'(0) :
                                 (wb_o_rob_head_id == p_rob_last_tag)  ? p_tag_w'(1) : (wb_o_rob_head_id + p_tag_w'(2));

            always_ff @(posedge clk) begin
                if (disp_fire0) begin
                    commit_pc_tbl_q[wb_o_alloc0_id] <= id_dec_uop[0].pc;
                end
                if (disp_fire1) begin
                    commit_pc_tbl_q[wb_o_alloc1_id] <= id_dec_uop[1].pc;
                end
                if (disp_fire2) begin
                    commit_pc_tbl_q[wb_o_alloc2_id] <= id_dec_uop[2].pc;
                end

                commit_pc0_q <= commit_pc_tbl_q[wb_o_rob_head_id];
                commit_pc1_q <= commit_pc_tbl_q[rob_head_p1];
                commit_pc2_q <= commit_pc_tbl_q[rob_head_p2];
            end

            assign o_commit_pc0 = commit_pc0_q;
            assign o_commit_pc1 = commit_pc1_q;
            assign o_commit_pc2 = commit_pc2_q;
        end
        else begin : g_no_commit_pc_obs
            assign o_commit_pc0 = {P_XLEN{1'b0}};
            assign o_commit_pc1 = {P_XLEN{1'b0}};
            assign o_commit_pc2 = {P_XLEN{1'b0}};
        end
    endgenerate

    assign o_cycle_count     = csr_o_cycle_count;
    assign o_instret_count   = csr_o_instret_count;
    assign o_commit_count    = wb_o_retire_cnt;
    assign o_commit_valid[0] = (wb_o_retire_cnt >= 2'd1);
    assign o_commit_valid[1] = (wb_o_retire_cnt >= 2'd2);
    assign o_commit_valid[2] = (wb_o_retire_cnt == 2'd3);

    assign o_cur_priv               = csr_o_cur_priv;
    assign o_satp                   = csr_o_satp;
    assign o_mstatus_mprv           = csr_o_mstatus_mprv;
    assign o_mstatus_mpp            = csr_o_mstatus_mpp;
    assign o_mstatus_sum            = csr_o_mstatus_sum;
    assign o_mstatus_mxr            = csr_o_mstatus_mxr;
    assign o_sfence_vma_valid       = csrsys_o_sfence_vma_valid;
    assign o_sfence_vma_vaddr       = csrsys_o_sfence_vma_vaddr;
    assign o_sfence_vma_vaddr_valid = csrsys_o_sfence_vma_vaddr_valid;
    assign o_sfence_vma_asid        = csrsys_o_sfence_vma_asid;
    assign o_sfence_vma_asid_valid  = csrsys_o_sfence_vma_asid_valid;

    assign o_mmu_ifu_req_valid      = brg_o_mmu_ifu_req_valid;
    assign o_mmu_ifu_req_va         = brg_o_mmu_ifu_req_va;
    assign o_mmu_lsu_req_valid      = brg_o_mmu_lsu_req_valid;
    assign o_mmu_lsu_req_va         = brg_o_mmu_lsu_req_va;
    assign o_mmu_lsu_req_acc_type   = brg_o_mmu_lsu_req_acc_type;
    assign o_mmu_lsu_ex_hold        = brg_o_mmu_lsu_ex_hold;
    assign o_ptw_axi_arready        = brg_o_ptw_axi_arready;
    assign o_ptw_axi_rid            = brg_o_ptw_axi_rid;
    assign o_ptw_axi_rdata          = brg_o_ptw_axi_rdata;
    assign o_ptw_axi_rresp          = brg_o_ptw_axi_rresp;
    assign o_ptw_axi_rlast          = brg_o_ptw_axi_rlast;
    assign o_ptw_axi_rvalid         = brg_o_ptw_axi_rvalid;

    assign o_dbg_trap_valid         = wb_o_trap_valid;
    assign o_dbg_mcause             = csr_o_dbg_mcause;
    assign o_dbg_mepc               = csr_o_dbg_mepc;
    assign o_dbg_mtval              = csr_o_dbg_mtval;
    assign o_dbg_scause             = csr_o_dbg_scause;
    assign o_dbg_sepc               = csr_o_dbg_sepc;
    assign o_dbg_stval              = csr_o_dbg_stval;

    // ========================================================================
    // Submodule Instances
    // ========================================================================
    p8_if1_if2 #(
        .P_XLEN        (P_XLEN),
        .P_PA_W        (P_PA_W),
        .P_FETCH_W     (p_fetch_w),
        .P_FETCH_LANES (P_CORE_W),
        .P_FB_DEPTH    ((P_CORE_W >= 3) ? 16 : 8),
        .P_AXI_ID_W    (P_AXI_ID_W),
        .P_RESET_PC    (P_RESET_PC)
    ) u_if1_if2 (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .i_redirect_valid      (if_i_redirect_valid),
        .i_redirect_pc         (if_i_redirect_pc),
        .i_fence_i             (if_i_fence_i),
        .i_btb_upd_valid       (if_i_btb_upd_valid),
        .i_btb_upd_pc          (if_i_btb_upd_pc),
        .i_btb_upd_taken       (if_i_btb_upd_taken),
        .i_btb_upd_is_uncond   (if_i_btb_upd_is_uncond),
        .i_btb_upd_target      (if_i_btb_upd_target),
        .i_btb_upd_is_cond     (if_i_btb_upd_is_cond),
        .i_btb_upd_is_call     (if_i_btb_upd_is_call),
        .i_btb_upd_is_ret      (if_i_btb_upd_is_ret),
        .i_btb_upd_is_rvc      (if_i_btb_upd_is_rvc),
        .i_btb_upd_mispred     (if_i_btb_upd_mispred),
        .i_btb_upd_ghr         (if_i_btb_upd_ghr),
        .i_btb_upd_ras_tos     (if_i_btb_upd_ras_tos),
        .i_btb_upd_tage_meta   (if_i_btb_upd_tage_meta),
        .o_itlb_req_valid      (if_o_itlb_req_valid),
        .o_itlb_req_vaddr      (if_o_itlb_req_vaddr),
        .i_itlb_req_ready      (if_i_itlb_req_ready),
        .i_itlb_resp_valid     (if_i_itlb_resp_valid),
        .i_itlb_resp_paddr     (if_i_itlb_resp_paddr),
        .i_itlb_resp_exc_valid (if_i_itlb_resp_exc_valid),
        .i_itlb_resp_exc_cause (if_i_itlb_resp_exc_cause),
        .o_axi_arid            (if_o_axi_arid),
        .o_axi_araddr          (if_o_axi_araddr),
        .o_axi_arlen           (if_o_axi_arlen),
        .o_axi_arsize          (if_o_axi_arsize),
        .o_axi_arburst         (if_o_axi_arburst),
        .o_axi_arvalid         (if_o_axi_arvalid),
        .i_axi_arready         (if_i_axi_arready),
        .i_axi_rid             (if_i_axi_rid),
        .i_axi_rdata           (if_i_axi_rdata),
        .i_axi_rresp           (if_i_axi_rresp),
        .i_axi_rlast           (if_i_axi_rlast),
        .i_axi_rvalid          (if_i_axi_rvalid),
        .o_axi_rready          (if_o_axi_rready),
        .i_id_ready            (if_i_id_ready),
        .o_fb_valid            (if_o_fb_valid),
        .o_fb_pc               (if_o_fb_pc),
        .o_fb_inst             (if_o_fb_inst),
        .o_fb_is_rvc           (if_o_fb_is_rvc),
        .o_fb_pred_taken       (if_o_fb_pred_taken),
        .o_fb_pred_target      (if_o_fb_pred_target),
        .o_fb_exc_valid        (if_o_fb_exc_valid),
        .o_fb_exc_cause        (if_o_fb_exc_cause),
        .o_fb_pred_ghr         (if_o_fb_pred_ghr),
        .o_fb_pred_ras_tos     (if_o_fb_pred_ras_tos),
        .o_fb_pred_tage_meta   (if_o_fb_pred_tage_meta)
    );

    p8_decoder_3w #(
        .P_XLEN          (P_XLEN),
        .P_ENABLE_ZBA    (P_ENABLE_ZBA),
        .P_ENABLE_ZBB    (P_ENABLE_ZBB),
        .P_ENABLE_ZBS    (P_ENABLE_ZBS),
        .P_ENABLE_ZBC    (P_ENABLE_ZBC),
        .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
    ) u_decoder_3w (
        .i_slot0          (dec_i_slot0),
        .i_slot1          (dec_i_slot1),
        .i_slot2          (dec_i_slot2),
        .o_uop0           (dec_o_uop0),
        .o_uop1           (dec_o_uop1),
        .o_uop2           (dec_o_uop2),
        .o_is_zero_mv     (dec_o_is_zero_mv),
        .o_is_late_alu_ok (dec_o_is_late_alu_ok)
    );

    p8_gpr_6r3w #(
        .P_XLEN       (P_XLEN),
        .P_NUM_LANES  (P_CORE_W),
        .P_NUM_WP     (2),
        .P_ENABLE_BYP (1'b0)
    ) u_gpr_6r3w (
        .clk      (clk),
        .rst_n    (rst_n),
        .i_we0    (gpr_i_we0),
        .i_waddr0 (gpr_i_waddr0),
        .i_wdata0 (gpr_i_wdata0),
        .i_we1    (gpr_i_we1),
        .i_waddr1 (gpr_i_waddr1),
        .i_wdata1 (gpr_i_wdata1),
        .i_we2    (gpr_i_we2),
        .i_waddr2 (gpr_i_waddr2),
        .i_wdata2 (gpr_i_wdata2),
        .i_raddr0 (gpr_i_raddr0),
        .i_raddr1 (gpr_i_raddr1),
        .i_raddr2 (gpr_i_raddr2),
        .i_raddr3 (gpr_i_raddr3),
        .i_raddr4 (gpr_i_raddr4),
        .i_raddr5 (gpr_i_raddr5),
        .o_rdata0 (gpr_o_rdata0),
        .o_rdata1 (gpr_o_rdata1),
        .o_rdata2 (gpr_o_rdata2),
        .o_rdata3 (gpr_o_rdata3),
        .o_rdata4 (gpr_o_rdata4),
        .o_rdata5 (gpr_o_rdata5)
    );

    p8_scoreboard #(
        .P_XLEN             (P_XLEN),
        .P_ENABLE_COMB_SURV (1'b0),
        .P_NUM_LANES        (P_CORE_W)
    ) u_scoreboard (
        .clk             (clk),
        .rst_n           (rst_n),
        .i_flush_all     (sb_i_flush_all),
        .i_br_mispred    (sb_i_br_mispred),
        .i_kill_tag_mask (sb_i_kill_tag_mask),
        .i_surv_busy     (sb_i_surv_busy),
        .i_surv_tag      (sb_i_surv_tag),
        .i_recov_valid   (1'b0),
        .i_recov_rd      (5'd0),
        .i_recov_tag     ({p_tag_w{1'b0}}),
        .i_rs1_0         (sb_i_rs1_0),
        .i_rs2_0         (sb_i_rs2_0),
        .i_rs1_1         (sb_i_rs1_1),
        .i_rs2_1         (sb_i_rs2_1),
        .i_rs1_2         (sb_i_rs1_2),
        .i_rs2_2         (sb_i_rs2_2),
        .i_alloc_en      (sb_i_alloc_en),
        .i_alloc_valid0  (sb_i_alloc_valid0),
        .i_alloc_rd_we0  (sb_i_alloc_rd_we0),
        .i_alloc_rd0     (sb_i_alloc_rd0),
        .i_alloc_tag0    (sb_i_alloc_tag0),
        .i_alloc_valid1  (sb_i_alloc_valid1),
        .i_alloc_rd_we1  (sb_i_alloc_rd_we1),
        .i_alloc_rd1     (sb_i_alloc_rd1),
        .i_alloc_tag1    (sb_i_alloc_tag1),
        .i_alloc_valid2  (sb_i_alloc_valid2),
        .i_alloc_rd_we2  (sb_i_alloc_rd_we2),
        .i_alloc_rd2     (sb_i_alloc_rd2),
        .i_alloc_tag2    (sb_i_alloc_tag2),
        .i_wb_valid0     (sb_i_wb_valid0),
        .i_wb_rd0        (sb_i_wb_rd0),
        .i_wb_tag0       (sb_i_wb_tag0),
        .i_wb_valid1     (sb_i_wb_valid1),
        .i_wb_rd1        (sb_i_wb_rd1),
        .i_wb_tag1       (sb_i_wb_tag1),
        .i_wb_valid2     (sb_i_wb_valid2),
        .i_wb_rd2        (sb_i_wb_rd2),
        .i_wb_tag2       (sb_i_wb_tag2),
        .o_rs1_busy0     (sb_o_rs1_busy0),
        .o_rs1_tag0      (sb_o_rs1_tag0),
        .o_rs2_busy0     (sb_o_rs2_busy0),
        .o_rs2_tag0      (sb_o_rs2_tag0),
        .o_rs1_busy1     (sb_o_rs1_busy1),
        .o_rs1_tag1      (sb_o_rs1_tag1),
        .o_rs2_busy1     (sb_o_rs2_busy1),
        .o_rs2_tag1      (sb_o_rs2_tag1),
        .o_rs1_busy2     (sb_o_rs1_busy2),
        .o_rs1_tag2      (sb_o_rs1_tag2),
        .o_rs2_busy2     (sb_o_rs2_busy2),
        .o_rs2_tag2      (sb_o_rs2_tag2),
        .o_intra_waw     (sb_o_intra_waw),
        .o_rs1_intra     (sb_o_rs1_intra),
        .o_rs2_intra     (sb_o_rs2_intra),
        .o_busy_bitmap   (sb_o_busy_bitmap)
    );

    p8_icq_issue #(
        .P_ICQ_DEPTH       (p_icq_depth),
        .P_ROB_DEPTH       (p_rob_depth),
        .P_ISSUE_W         (p_issue_w),
        .P_NUM_ALU         (P_NUM_ALU),
        .P_NUM_AGU         (p_num_agu),
        .P_NUM_WAKEUP      (p_num_wakeup),
        .P_ENABLE_LATE_ALU (P_ENABLE_LATE_ALU),
        .P_XLEN            (P_XLEN),
        .P_TAG_W           (p_tag_w),
        .P_UOP_W           (p_uop_w)
    ) u_icq_issue (
        .clk                (clk),
        .rst_n              (rst_n),
        .i_flush            (icq_i_flush),
        .i_backend_empty    (icq_i_backend_empty),
        .i_enq_valid        (icq_i_enq_valid),
        .i_enq_uop          (icq_i_enq_uop),
        .i_enq_tag          (icq_i_enq_tag),
        .i_enq_rs1_rdy      (icq_i_enq_rs1_rdy),
        .i_enq_rs1_from_rob (icq_i_enq_rs1_from_rob),
        .i_enq_rs1_tag      (icq_i_enq_rs1_tag),
        .i_enq_rs2_rdy      (icq_i_enq_rs2_rdy),
        .i_enq_rs2_from_rob (icq_i_enq_rs2_from_rob),
        .i_enq_rs2_tag      (icq_i_enq_rs2_tag),
        .o_enq_ready        (icq_o_enq_ready),
        .i_wk_valid         (icq_i_wk_valid),
        .i_wk_tag           (icq_i_wk_tag),
        .i_ret_valid        (icq_i_ret_valid),
        .i_ret_tag          (icq_i_ret_tag),
        .i_alu_ready        (icq_i_alu_ready),
        .i_bru_ready        (icq_i_bru_ready),
        .i_agu_ready        (icq_i_agu_ready),
        .i_sbuf_ready       (icq_i_sbuf_ready),
        .i_muldiv_ready     (icq_i_muldiv_ready),
        .i_csrsys_ready     (icq_i_csrsys_ready),
        .o_iss_valid        (icq_o_iss_valid),
        .o_iss_uop          (icq_o_iss_uop),
        .o_iss_tag          (icq_o_iss_tag),
        .o_iss_rs1_tag      (icq_o_iss_rs1_tag),
        .o_iss_rs2_tag      (icq_o_iss_rs2_tag),
        .o_iss_rs1_from_rob (icq_o_iss_rs1_from_rob),
        .o_iss_rs2_from_rob (icq_o_iss_rs2_from_rob),
        .o_iss_count     (icq_o_iss_count),
        .o_alu_valid     (icq_o_alu_valid),
        .o_alu_slot      (icq_o_alu_slot),
        .o_bru_valid     (icq_o_bru_valid),
        .o_bru_slot      (icq_o_bru_slot),
        .o_agu_valid     (icq_o_agu_valid),
        .o_agu_slot      (icq_o_agu_slot),
        .o_muldiv_valid  (icq_o_muldiv_valid),
        .o_muldiv_slot   (icq_o_muldiv_slot),
        .o_csrsys_valid  (icq_o_csrsys_valid),
        .o_count         (icq_o_count),
        .o_free_slots    (icq_o_free_slots),
        .o_empty         (icq_o_empty),
        .o_full          (icq_o_full),
        .i_early_wk0_valid (icq_i_early_wk0_valid),
        .i_early_wk0_tag   (icq_i_early_wk0_tag),
        .i_early_wk1_valid (icq_i_early_wk1_valid),
        .i_early_wk1_tag   (icq_i_early_wk1_tag),
        .i_late_alu_ready  (icq_i_late_alu_ready),
        .i_late_bru_ready  (icq_i_late_bru_ready),
        .o_late_valid      (icq_o_late_valid),
        .o_late_slot       (icq_o_late_slot),
        .o_late_use_ld0_a  (icq_o_late_use_ld0_a),
        .o_late_use_ld0_b  (icq_o_late_use_ld0_b),
        .o_late_use_ld1_a  (icq_o_late_use_ld1_a),
        .o_late_use_ld1_b  (icq_o_late_use_ld1_b),
        .i_ex1_wk0_valid   (icq_i_ex1_wk0_valid),
        .i_ex1_wk0_tag     (icq_i_ex1_wk0_tag),
        .i_ex1_wk1_valid   (icq_i_ex1_wk1_valid),
        .i_ex1_wk1_tag     (icq_i_ex1_wk1_tag),
        .i_ex1_wk2_valid   (icq_i_ex1_wk2_valid),
        .i_ex1_wk2_tag     (icq_i_ex1_wk2_tag),
        .o_head_tag        (icq_o_head_tag),
        .o_iss_rs1_ex1_byp (icq_o_iss_rs1_ex1_byp),
        .o_iss_rs2_ex1_byp (icq_o_iss_rs2_ex1_byp),
        .i_kill_valid      (br_mispred_fire),
        .i_kill_tag_mask   (sb_i_kill_tag_mask)
    );

    p8_ex1_cluster #(
        .P_NUM_ALU       (P_NUM_ALU),
        .P_XLEN          (P_XLEN),
        .P_ENABLE_ZBA    (P_ENABLE_ZBA),
        .P_ENABLE_ZBB    (P_ENABLE_ZBB),
        .P_ENABLE_ZBS    (P_ENABLE_ZBS),
        .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
    ) u_ex1_cluster (
        .clk               (clk),
        .rst_n             (rst_n),
        .i_flush           (ex1_i_flush),
        .i_alu0_valid      (ex1_i_alu0_valid),
        .i_alu0_tag        (ex1_i_alu0_tag),
        .i_alu0_rd         (ex1_i_alu0_rd),
        .i_alu0_rd_we      (ex1_i_alu0_rd_we),
        .i_alu0_op         (ex1_i_alu0_op),
        .i_alu0_z_op       (ex1_i_alu0_z_op),
        .i_alu0_is_word_op (ex1_i_alu0_is_word_op),
        .i_alu0_op_a       (ex1_i_alu0_op_a),
        .i_alu0_op_b       (ex1_i_alu0_op_b),
        .i_bru_valid       (ex1_i_bru_valid),
        .i_bru_tag         (ex1_i_bru_tag),
        .i_bru_rd          (ex1_i_bru_rd),
        .i_bru_rd_we       (ex1_i_bru_rd_we),
        .i_bru_op          (ex1_i_bru_op),
        .i_bru_is_rvc      (ex1_i_bru_is_rvc),
        .i_bru_pc          (ex1_i_bru_pc),
        .i_bru_rs1_data    (ex1_i_bru_rs1_data),
        .i_bru_rs2_data    (ex1_i_bru_rs2_data),
        .i_bru_imm         (ex1_i_bru_imm),
        .i_bru_pred_taken  (ex1_i_bru_pred_taken),
        .i_bru_pred_target (ex1_i_bru_pred_target),
        .i_alu1_valid      (ex1_i_alu1_valid),
        .i_alu1_tag        (ex1_i_alu1_tag),
        .i_alu1_rd         (ex1_i_alu1_rd),
        .i_alu1_rd_we      (ex1_i_alu1_rd_we),
        .i_alu1_op         (ex1_i_alu1_op),
        .i_alu1_z_op       (ex1_i_alu1_z_op),
        .i_alu1_is_word_op (ex1_i_alu1_is_word_op),
        .i_alu1_op_a       (ex1_i_alu1_op_a),
        .i_alu1_op_b       (ex1_i_alu1_op_b),
        .i_alu2_valid      (ex1_i_alu2_valid),
        .i_alu2_tag        (ex1_i_alu2_tag),
        .i_alu2_rd         (ex1_i_alu2_rd),
        .i_alu2_rd_we      (ex1_i_alu2_rd_we),
        .i_alu2_op         (ex1_i_alu2_op),
        .i_alu2_z_op       (ex1_i_alu2_z_op),
        .i_alu2_is_word_op (ex1_i_alu2_is_word_op),
        .i_alu2_op_a       (ex1_i_alu2_op_a),
        .i_alu2_op_b       (ex1_i_alu2_op_b),
        .i_agu0_valid      (ex1_i_agu0_valid),
        .i_agu0_tag        (ex1_i_agu0_tag),
        .i_agu0_is_store   (ex1_i_agu0_is_store),
        .i_agu0_mem_size   (ex1_i_agu0_mem_size),
        .i_agu0_base       (ex1_i_agu0_base),
        .i_agu0_imm        (ex1_i_agu0_imm),
        .i_agu1_valid      (ex1_i_agu1_valid),
        .i_agu1_tag        (ex1_i_agu1_tag),
        .i_agu1_is_store   (ex1_i_agu1_is_store),
        .i_agu1_mem_size   (ex1_i_agu1_mem_size),
        .i_agu1_base       (ex1_i_agu1_base),
        .i_agu1_imm        (ex1_i_agu1_imm),
        .o_ex1_wakeup0     (ex1_o_ex1_wakeup0),
        .o_ex1_wakeup1     (ex1_o_ex1_wakeup1),
        .o_ex1_wakeup2     (ex1_o_ex1_wakeup2),
        .o_ex1_bru_wakeup  (ex1_o_bru_wakeup),
        .o_ex1_wb0         (ex1_o_ex1_wb0),
        .o_ex1_wb1         (ex1_o_ex1_wb1),
        .o_ex1_wb2         (ex1_o_ex1_wb2),
        .o_ex1_bru_wb      (ex1_o_bru_wb),
        .o_bru_taken       (ex1_o_bru_taken),
        .o_bru_mispred     (ex1_o_bru_mispred),
        .o_bru_redirect_pc (ex1_o_bru_redirect_pc),
        .o_btb_upd_valid   (ex1_o_btb_upd_valid),
        .o_btb_upd_pc      (ex1_o_btb_upd_pc),
        .o_btb_upd_taken   (ex1_o_btb_upd_taken),
        .o_btb_upd_target  (ex1_o_btb_upd_target),
        .o_btb_upd_is_cond (ex1_o_btb_upd_is_cond),
        .o_btb_upd_is_jal  (ex1_o_btb_upd_is_jal),
        .o_btb_upd_is_jalr (ex1_o_btb_upd_is_jalr),
        .o_btb_upd_mispred (ex1_o_btb_upd_mispred),
        .o_agu0_valid      (ex1_o_agu0_valid),
        .o_agu0_tag        (ex1_o_agu0_tag),
        .o_agu0_va         (ex1_o_agu0_va),
        .o_agu0_exc_valid  (ex1_o_agu0_exc_valid),
        .o_agu0_exc_cause  (ex1_o_agu0_exc_cause),
        .o_agu1_valid      (ex1_o_agu1_valid),
        .o_agu1_tag        (ex1_o_agu1_tag),
        .o_agu1_va         (ex1_o_agu1_va),
        .o_agu1_exc_valid  (ex1_o_agu1_exc_valid),
        .o_agu1_exc_cause  (ex1_o_agu1_exc_cause),
        .o_agu1_bank_replay (ex1_o_agu1_bank_replay)
    );

    generate
        if (P_ENABLE_LATE_ALU) begin : g_u_ex2_late_alu
            p8_ex2_late_alu #(
                .P_XLEN  (P_XLEN),
                .p_tag_w (p_tag_w)
            ) u_ex2_late_alu (
                .clk            (clk),
                .rst_n          (rst_n),
                .i_flush        (late_alu_i_flush),
                .i_valid        (late_alu_i_valid),
                .i_cancel       (late_alu_i_cancel),
                .i_tag          (late_alu_i_tag),
                .i_rd           (late_alu_i_rd),
                .i_rd_we        (late_alu_i_rd_we),
                .i_op           (late_alu_i_op),
                .i_is_word_op   (late_alu_i_is_word_op),
                .i_op_a         (late_alu_i_op_a),
                .i_op_b         (late_alu_i_op_b),
                .i_use_ld0_a    (late_alu_i_use_ld0_a),
                .i_use_ld0_b    (late_alu_i_use_ld0_b),
                .i_use_ld1_a    (late_alu_i_use_ld1_a),
                .i_use_ld1_b    (late_alu_i_use_ld1_b),
                .i_ld0_data     (late_alu_i_ld0_data),
                .i_ld1_data     (late_alu_i_ld1_data),
                .i_is_branch    (late_alu_i_is_branch),
                .i_bru_op       (late_alu_i_bru_op),
                .i_pred_taken   (late_alu_i_pred_taken),
                .i_tgt_mismatch (late_alu_i_tgt_mismatch),
                .o_wb           (late_alu_o_wb),
                .o_wakeup       (late_alu_o_wakeup),
                .o_br_valid     (late_alu_o_br_valid),
                .o_br_taken     (late_alu_o_br_taken),
                .o_br_mispred   (late_alu_o_br_mispred)
            );
        end
        else begin : g_no_u_ex2_late_alu
            assign late_alu_o_wb         = '0;
            assign late_alu_o_wakeup     = '0;
            assign late_alu_o_br_valid   = 1'b0;
            assign late_alu_o_br_taken   = 1'b0;
            assign late_alu_o_br_mispred = 1'b0;
            logic unused_late_alu_in;
            assign unused_late_alu_in = late_alu_i_flush ^ late_alu_i_valid ^ late_alu_i_cancel
                                      ^ (^late_alu_i_tag) ^ (^late_alu_i_rd) ^ late_alu_i_rd_we
                                      ^ (^late_alu_i_op) ^ late_alu_i_is_word_op
                                      ^ (^late_alu_i_op_a) ^ (^late_alu_i_op_b)
                                      ^ late_alu_i_use_ld0_a ^ late_alu_i_use_ld0_b
                                      ^ late_alu_i_use_ld1_a ^ late_alu_i_use_ld1_b
                                      ^ (^late_alu_i_ld0_data) ^ (^late_alu_i_ld1_data)
                                      ^ late_alu_i_is_branch ^ (^late_alu_i_bru_op)
                                      ^ late_alu_i_pred_taken ^ late_alu_i_tgt_mismatch;
        end
    endgenerate

    p8_mul_div_unit #(
        .P_XLEN       (P_XLEN),
        .P_TAG_W      (p_tag_w),
        .P_ENABLE_ZBC    (P_ENABLE_ZBC),
        .P_USE_BOOTH_MUL (P_USE_BOOTH_MUL)
    ) u_mul_div_unit (
        .clk          (clk),
        .rst_n        (rst_n),
        .i_flush      (muldiv_i_flush),
        .i_valid      (muldiv_i_valid),
        .i_funct3     (muldiv_i_funct3),
        .i_is_clmul   (muldiv_i_is_clmul),
        .i_clmul_op   (muldiv_i_clmul_op),
        .i_is_word_op (muldiv_i_is_word_op),
        .i_tag        (muldiv_i_tag),
        .i_rd         (muldiv_i_rd),
        .i_rd_we      (muldiv_i_rd_we),
        .i_rs1_data   (muldiv_i_rs1_data),
        .i_rs2_data   (muldiv_i_rs2_data),
        .o_ready      (muldiv_o_ready),
        .o_busy       (muldiv_o_busy),
        .i_wb_ready   (muldiv_i_wb_ready),
        .o_wb_pkt     (muldiv_o_wb_pkt),
        .o_wk_valid   (muldiv_o_wk_valid),
        .o_wk_tag     (muldiv_o_wk_tag),
        .o_wk_data    (muldiv_o_wk_data)
    );

    p8_amo_unit #(
        .P_XLEN     (P_XLEN),
        .P_PA_W     (P_PA_W),
        .P_TAG_W    (p_tag_w),
        .P_AXI_ID_W (P_AXI_ID_W)
    ) u_amo_unit (
        .clk              (clk),
        .rst_n            (rst_n),
        .i_flush          (amo_i_flush),
        .i_trap_valid     (amo_i_trap_valid),
        .i_xret_valid     (amo_i_xret_valid),
        .i_snoop_st_valid (amo_i_snoop_st_valid),
        .i_snoop_st_paddr (amo_i_snoop_st_paddr),
        .i_valid          (amo_i_valid),
        .i_funct3         (amo_i_funct3),
        .i_amo_op         (amo_i_amo_op),
        .i_tag            (amo_i_tag),
        .i_rd             (amo_i_rd),
        .i_rd_we          (amo_i_rd_we),
        .i_vaddr          (amo_i_vaddr),
        .i_paddr          (amo_i_paddr),
        .i_rs2_data       (amo_i_rs2_data),
        .o_ready          (amo_o_ready),
        .o_busy           (amo_o_busy),
        .o_res_valid      (amo_o_res_valid),
        .i_wb_ready       (amo_i_wb_ready),
        .o_wb_pkt         (amo_o_wb_pkt),
        .o_axi_arvalid    (amo_o_axi_arvalid),
        .i_axi_arready    (amo_i_axi_arready),
        .o_axi_arid       (amo_o_axi_arid),
        .o_axi_araddr     (amo_o_axi_araddr),
        .o_axi_arlen      (amo_o_axi_arlen),
        .o_axi_arsize     (amo_o_axi_arsize),
        .o_axi_arburst    (amo_o_axi_arburst),
        .i_axi_rvalid     (amo_i_axi_rvalid),
        .o_axi_rready     (amo_o_axi_rready),
        .i_axi_rid        (amo_i_axi_rid),
        .i_axi_rdata      (amo_i_axi_rdata),
        .i_axi_rresp      (amo_i_axi_rresp),
        .i_axi_rlast      (amo_i_axi_rlast),
        .o_axi_awvalid    (amo_o_axi_awvalid),
        .i_axi_awready    (amo_i_axi_awready),
        .o_axi_awid       (amo_o_axi_awid),
        .o_axi_awaddr     (amo_o_axi_awaddr),
        .o_axi_awlen      (amo_o_axi_awlen),
        .o_axi_awsize     (amo_o_axi_awsize),
        .o_axi_awburst    (amo_o_axi_awburst),
        .o_axi_wvalid     (amo_o_axi_wvalid),
        .i_axi_wready     (amo_i_axi_wready),
        .o_axi_wdata      (amo_o_axi_wdata),
        .o_axi_wstrb      (amo_o_axi_wstrb),
        .o_axi_wlast      (amo_o_axi_wlast),
        .i_axi_bvalid     (amo_i_axi_bvalid),
        .o_axi_bready     (amo_o_axi_bready),
        .i_axi_bid        (amo_i_axi_bid),
        .i_axi_bresp      (amo_i_axi_bresp)
    );

    p8_csr_sys_unit #(
        .P_XLEN              (P_XLEN),
        .P_TAG_W             (p_tag_w),
        .P_ENABLE_SUPERVISOR (1'b1)
    ) u_csr_sys_unit (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .i_flush                  (csrsys_i_flush),
        .o_ready                  (csrsys_o_ready),
        .o_busy                   (csrsys_o_busy),
        .i_valid                  (csrsys_i_valid),
        .i_uop                    (csrsys_i_uop),
        .i_tag                    (csrsys_i_tag),
        .i_rs1_data               (csrsys_i_rs1_data),
        .i_rs2_data               (csrsys_i_rs2_data),
        .o_csr_raddr              (csrsys_o_csr_raddr),
        .o_csr_rsel               (csrsys_o_csr_rsel),
        .i_csr_rdata              (csrsys_i_csr_rdata),
        .o_csr_we                 (csrsys_o_csr_we),
        .o_csr_waddr              (csrsys_o_csr_waddr),
        .o_csr_wdata              (csrsys_o_csr_wdata),
        .i_cur_priv               (csrsys_i_cur_priv),
        .i_mstatus_tvm            (csrsys_i_mstatus_tvm),
        .i_mstatus_tw             (csrsys_i_mstatus_tw),
        .i_mstatus_tsr            (csrsys_i_mstatus_tsr),
        .i_mcounteren             (csrsys_i_mcounteren),
        .i_scounteren             (csrsys_i_scounteren),
        .i_csr_seip_sw            (csrsys_i_csr_seip_sw),
        .o_csr_irq_hold           (csrsys_o_csr_irq_hold),
        .o_fence                  (csrsys_o_fence),
        .o_fence_i                (csrsys_o_fence_i),
        .o_satp_flush             (csrsys_o_satp_flush),
        .o_sfence_vma_valid       (csrsys_o_sfence_vma_valid),
        .o_sfence_vma_vaddr       (csrsys_o_sfence_vma_vaddr),
        .o_sfence_vma_vaddr_valid (csrsys_o_sfence_vma_vaddr_valid),
        .o_sfence_vma_asid        (csrsys_o_sfence_vma_asid),
        .o_sfence_vma_asid_valid  (csrsys_o_sfence_vma_asid_valid),
        .o_sys_ecall              (csrsys_o_sys_ecall),
        .o_sys_ebreak             (csrsys_o_sys_ebreak),
        .o_sys_mret               (csrsys_o_sys_mret),
        .o_sys_sret               (csrsys_o_sys_sret),
        .o_sys_pc                 (csrsys_o_sys_pc),
        .o_sys_is_rvc             (csrsys_o_sys_is_rvc),
        .o_wb                     (csrsys_o_wb),
        .i_wb_ready               (csrsys_i_wb_ready)
    );

    p8_csr_file #(
        .P_XLEN              (P_XLEN),
        .P_ENABLE_SUPERVISOR (1'b1),
        .P_ENABLE_MMU_SV39   (P_ENABLE_MMU_SV39)
    ) u_csr_file (
        .clk             (clk),
        .rst_n           (rst_n),
        .i_csr_raddr     (csr_i_csr_raddr),
        .i_csr_rsel      (csr_i_csr_rsel),
        .o_csr_rdata     (csr_o_csr_rdata),
        .i_csr_we        (csr_i_csr_we),
        .i_csr_waddr     (csr_i_csr_waddr),
        .i_csr_wdata     (csr_i_csr_wdata),
        .o_cur_priv      (csr_o_cur_priv),
        .o_mstatus_tvm   (csr_o_mstatus_tvm),
        .o_mstatus_tw    (csr_o_mstatus_tw),
        .o_mstatus_tsr   (csr_o_mstatus_tsr),
        .o_mstatus_mprv  (csr_o_mstatus_mprv),
        .o_mstatus_mpp   (csr_o_mstatus_mpp),
        .o_mstatus_sum   (csr_o_mstatus_sum),
        .o_mstatus_mxr   (csr_o_mstatus_mxr),
        .o_mcounteren    (csr_o_mcounteren),
        .o_scounteren    (csr_o_scounteren),
        .o_csr_seip_sw   (csr_o_csr_seip_sw),
        .o_satp          (csr_o_satp),
        .i_irq_mtip      (csr_i_irq_mtip),
        .i_irq_msip      (csr_i_irq_msip),
        .i_irq_meip      (csr_i_irq_meip),
        .i_irq_seip      (csr_i_irq_seip),
        .o_irq_valid     (csr_o_irq_valid),
        .o_irq_cause     (csr_o_irq_cause),
        .i_trap_valid    (csr_i_trap_valid),
        .i_trap_pc       (csr_i_trap_pc),
        .i_trap_cause    (csr_i_trap_cause),
        .i_trap_tval     (csr_i_trap_tval),
        .o_trap_pc       (csr_o_trap_pc),
        .i_sys_mret      (csr_i_sys_mret),
        .i_sys_sret      (csr_i_sys_sret),
        .o_mret_pc       (csr_o_mret_pc),
        .o_sret_pc       (csr_o_sret_pc),
        .i_commit_count  (csr_i_commit_count),
        .o_cycle_count   (csr_o_cycle_count),
        .o_instret_count (csr_o_instret_count),
        .i_mtime         (csr_i_mtime),
        .o_dbg_mcause    (csr_o_dbg_mcause),
        .o_dbg_mepc      (csr_o_dbg_mepc),
        .o_dbg_mtval     (csr_o_dbg_mtval),
        .o_dbg_scause    (csr_o_dbg_scause),
        .o_dbg_sepc      (csr_o_dbg_sepc),
        .o_dbg_stval     (csr_o_dbg_stval)
    );

    p8_mem1_mem2 #(
        .P_NUM_BANKS  ((P_NUM_MEM >= 2) ? 4 : 1),
        .P_NUM_MEM    (P_NUM_MEM),
        .P_SBUF_DEPTH (4),
        .P_WAITER_DEPTH (2),
        .P_PA_W      (P_PA_W),
        .P_XLEN      (P_XLEN),
        .P_TAG_W     (p_tag_w),
        .P_AXI_ID_W  (P_AXI_ID_W),
        .P_ROB_DEPTH (p_rob_depth)
    ) u_mem1_mem2 (
        .clk                  (clk),
        .rst_n                (rst_n),
        .i_flush              (mem_i_flush),
        .i_kill_valid         (partial_rollback_fire),
        .i_kill_tag_mask      (sb_i_kill_tag_mask),
        .i_invalidate_all     (mem_i_invalidate_all),
        .i_m1_p0_valid        (mem_i_m1_p0_valid),
        .i_m1_p0_is_load      (mem_i_m1_p0_is_load),
        .i_m1_p0_is_store     (mem_i_m1_p0_is_store),
        .i_m1_p0_va           (mem_i_m1_p0_va),
        .i_m1_p0_st_data      (mem_i_m1_p0_st_data),
        .i_m1_p0_mem_size     (mem_i_m1_p0_mem_size),
        .i_m1_p0_mem_unsigned (mem_i_m1_p0_mem_unsigned),
        .i_m1_p0_rd           (mem_i_m1_p0_rd),
        .i_m1_p0_rd_we        (mem_i_m1_p0_rd_we),
        .i_m1_p0_tag          (mem_i_m1_p0_tag),
        .i_m1_p1_valid        (mem_i_m1_p1_valid),
        .i_m1_p1_is_load      (mem_i_m1_p1_is_load),
        .i_m1_p1_is_store     (mem_i_m1_p1_is_store),
        .i_m1_p1_va           (mem_i_m1_p1_va),
        .i_m1_p1_st_data      (mem_i_m1_p1_st_data),
        .i_m1_p1_mem_size     (mem_i_m1_p1_mem_size),
        .i_m1_p1_mem_unsigned (mem_i_m1_p1_mem_unsigned),
        .i_m1_p1_rd           (mem_i_m1_p1_rd),
        .i_m1_p1_rd_we        (mem_i_m1_p1_rd_we),
        .i_m1_p1_tag          (mem_i_m1_p1_tag),
        .o_dtlb0_valid        (mem_o_dtlb0_valid),
        .o_dtlb0_va           (mem_o_dtlb0_va),
        .o_dtlb0_is_store     (mem_o_dtlb0_is_store),
        .i_dtlb0_hit          (mem_i_dtlb0_hit),
        .i_dtlb0_pa           (mem_i_dtlb0_pa),
        .i_dtlb0_fault        (mem_i_dtlb0_fault),
        .i_dtlb0_exc_cause    (mem_i_dtlb0_exc_cause),
        .o_dtlb1_valid        (mem_o_dtlb1_valid),
        .o_dtlb1_va           (mem_o_dtlb1_va),
        .o_dtlb1_is_store     (mem_o_dtlb1_is_store),
        .i_dtlb1_hit          (mem_i_dtlb1_hit),
        .i_dtlb1_pa           (mem_i_dtlb1_pa),
        .i_dtlb1_fault        (mem_i_dtlb1_fault),
        .i_dtlb1_exc_cause    (mem_i_dtlb1_exc_cause),
        .i_rob_head_id        (wb_o_rob_head_id),
        .i_commit0_valid      (mem_i_commit0_valid),
        .i_commit0_id         (mem_i_commit0_id),
        .i_commit1_valid      (mem_i_commit1_valid),
        .i_commit1_id         (mem_i_commit1_id),
        .i_commit2_valid      (mem_i_commit2_valid),
        .i_commit2_id         (mem_i_commit2_id),
        .o_wakeup0_valid      (mem_o_wakeup0_valid),
        .o_wakeup0_tag        (mem_o_wakeup0_tag),
        .o_wakeup0_rd         (mem_o_wakeup0_rd),
        .o_wakeup0_data       (mem_o_wakeup0_data),
        .o_wb0_valid          (mem_o_wb0_valid),
        .o_wb0_tag            (mem_o_wb0_tag),
        .o_wb0_rd             (mem_o_wb0_rd),
        .o_wb0_rd_we          (mem_o_wb0_rd_we),
        .o_wb0_data           (mem_o_wb0_data),
        .o_wb0_exc_valid      (mem_o_wb0_exc_valid),
        .o_wb0_exc_cause      (mem_o_wb0_exc_cause),
        .o_wb0_tval           (mem_o_wb0_tval),
        .o_replay0_valid      (mem_o_replay0_valid),
        .o_replay0_tag        (mem_o_replay0_tag),
        .o_wakeup1_valid      (mem_o_wakeup1_valid),
        .o_wakeup1_tag        (mem_o_wakeup1_tag),
        .o_wakeup1_rd         (mem_o_wakeup1_rd),
        .o_wakeup1_data       (mem_o_wakeup1_data),
        .o_wb1_valid          (mem_o_wb1_valid),
        .o_wb1_tag            (mem_o_wb1_tag),
        .o_wb1_rd             (mem_o_wb1_rd),
        .o_wb1_rd_we          (mem_o_wb1_rd_we),
        .o_wb1_data           (mem_o_wb1_data),
        .o_wb1_exc_valid      (mem_o_wb1_exc_valid),
        .o_wb1_exc_cause      (mem_o_wb1_exc_cause),
        .o_wb1_tval           (mem_o_wb1_tval),
        .o_replay1_valid      (mem_o_replay1_valid),
        .o_replay1_tag        (mem_o_replay1_tag),
        .o_async_wakeup_valid (mem_o_async_wakeup_valid),
        .o_async_wakeup_tag   (mem_o_async_wakeup_tag),
        .o_async_wakeup_rd    (mem_o_async_wakeup_rd),
        .o_async_wakeup_data  (mem_o_async_wakeup_data),
        .o_async_wb_valid     (mem_o_async_wb_valid),
        .o_async_wb_tag       (mem_o_async_wb_tag),
        .o_async_wb_rd        (mem_o_async_wb_rd),
        .o_async_wb_rd_we     (mem_o_async_wb_rd_we),
        .o_async_wb_data      (mem_o_async_wb_data),
        .o_async_wb_exc_valid (mem_o_async_wb_exc_valid),
        .o_async_wb_exc_cause (mem_o_async_wb_exc_cause),
        .o_mshr_axi_arvalid   (mem_o_mshr_axi_arvalid),
        .i_mshr_axi_arready   (mem_i_mshr_axi_arready),
        .o_mshr_axi_arid      (mem_o_mshr_axi_arid),
        .o_mshr_axi_araddr    (mem_o_mshr_axi_araddr),
        .o_mshr_axi_arlen     (mem_o_mshr_axi_arlen),
        .o_mshr_axi_arsize    (mem_o_mshr_axi_arsize),
        .o_mshr_axi_arburst   (mem_o_mshr_axi_arburst),
        .i_mshr_axi_rvalid    (mem_i_mshr_axi_rvalid),
        .o_mshr_axi_rready    (mem_o_mshr_axi_rready),
        .i_mshr_axi_rid       (mem_i_mshr_axi_rid),
        .i_mshr_axi_rdata     (mem_i_mshr_axi_rdata),
        .i_mshr_axi_rresp     (mem_i_mshr_axi_rresp),
        .i_mshr_axi_rlast     (mem_i_mshr_axi_rlast),
        .o_mmio_axi_arvalid   (mem_o_mmio_axi_arvalid),
        .i_mmio_axi_arready   (mem_i_mmio_axi_arready),
        .o_mmio_axi_arid      (mem_o_mmio_axi_arid),
        .o_mmio_axi_araddr    (mem_o_mmio_axi_araddr),
        .o_mmio_axi_arlen     (mem_o_mmio_axi_arlen),
        .o_mmio_axi_arsize    (mem_o_mmio_axi_arsize),
        .o_mmio_axi_arburst   (mem_o_mmio_axi_arburst),
        .i_mmio_axi_rvalid    (mem_i_mmio_axi_rvalid),
        .o_mmio_axi_rready    (mem_o_mmio_axi_rready),
        .i_mmio_axi_rid       (mem_i_mmio_axi_rid),
        .i_mmio_axi_rdata     (mem_i_mmio_axi_rdata),
        .i_mmio_axi_rresp     (mem_i_mmio_axi_rresp),
        .i_mmio_axi_rlast     (mem_i_mmio_axi_rlast),
        .o_axi_awvalid        (mem_o_axi_awvalid),
        .i_axi_awready        (mem_i_axi_awready),
        .o_axi_awid           (mem_o_axi_awid),
        .o_axi_awaddr         (mem_o_axi_awaddr),
        .o_axi_awlen          (mem_o_axi_awlen),
        .o_axi_awsize         (mem_o_axi_awsize),
        .o_axi_awburst        (mem_o_axi_awburst),
        .o_axi_wvalid         (mem_o_axi_wvalid),
        .i_axi_wready         (mem_i_axi_wready),
        .o_axi_wdata          (mem_o_axi_wdata),
        .o_axi_wstrb          (mem_o_axi_wstrb),
        .o_axi_wlast          (mem_o_axi_wlast),
        .i_axi_bvalid         (mem_i_axi_bvalid),
        .o_axi_bready         (mem_o_axi_bready),
        .i_axi_bid            (mem_i_axi_bid),
        .i_axi_bresp          (mem_i_axi_bresp),
        .o_sbuf_full          (mem_o_sbuf_full),
        .o_sbuf_empty         (mem_o_sbuf_empty),
        .o_st_replay_pend     (mem_o_st_replay_pend),
        .o_mshr_full          (mem_o_mshr_full),
        .o_mshr_busy           (mem_o_mshr_busy),
        .o_mmio_busy           (mem_o_mmio_busy),
        .o_early_wakeup0_valid (unused_mem_early_wk0_v),
        .o_early_wakeup0_tag   (unused_mem_early_wk0_tag),
        .o_early_wakeup0_rd    (unused_mem_early_wk0_rd),
        .o_early_wakeup1_valid (unused_mem_early_wk1_v),
        .o_early_wakeup1_tag   (unused_mem_early_wk1_tag),
        .o_early_wakeup1_rd    (unused_mem_early_wk1_rd),
        .o_snoop_st_valid      (mem_o_snoop_st_valid),
        .o_snoop_st_paddr      (mem_o_snoop_st_paddr)
    );

    p8_commit_wb #(
        .P_ROB_DEPTH        (p_rob_depth),
        .P_XLEN             (P_XLEN),
        .P_TAG_W            (p_tag_w),
        .P_CAUSE_W          (4),
        .P_ENABLE_ZMV       (P_ENABLE_ZMV),
        .P_ENABLE_ID_BYPASS (1'b1),
        .P_ENABLE_COMB_SURV (1'b0),
        .P_ENABLE_ALU1_WB   (P_NUM_ALU >= 2),
        .P_ENABLE_MEM1_WB   (P_NUM_MEM >= 2),
        .P_ENABLE_SLOW_WB   (P_ENABLE_SLOW_WB),
        .P_COMMIT_W         (P_CORE_W),
        .P_MAX_GPR_WP       (2)
    ) u_commit_wb (
        .clk                  (clk),
        .rst_n                (rst_n),
        .i_alloc0_valid       (wb_i_alloc0_valid),
        .i_alloc0_pc          (wb_i_alloc0_pc),
        .i_alloc0_is_rvc      (wb_i_alloc0_is_rvc),
        .i_alloc0_rd          (wb_i_alloc0_rd),
        .i_alloc0_rd_we       (wb_i_alloc0_rd_we),
        .i_alloc0_is_store    (wb_i_alloc0_is_store),
        .i_alloc0_is_serial   (wb_i_alloc0_is_serial),
        .i_alloc0_exc_valid   (wb_i_alloc0_exc_valid),
        .i_alloc0_exc_cause   (wb_i_alloc0_exc_cause),
        .i_alloc0_tval        (wb_i_alloc0_tval),
        .i_alloc1_valid       (wb_i_alloc1_valid),
        .i_alloc1_pc          (wb_i_alloc1_pc),
        .i_alloc1_is_rvc      (wb_i_alloc1_is_rvc),
        .i_alloc1_rd          (wb_i_alloc1_rd),
        .i_alloc1_rd_we       (wb_i_alloc1_rd_we),
        .i_alloc1_is_store    (wb_i_alloc1_is_store),
        .i_alloc1_is_serial   (wb_i_alloc1_is_serial),
        .i_alloc1_exc_valid   (wb_i_alloc1_exc_valid),
        .i_alloc1_exc_cause   (wb_i_alloc1_exc_cause),
        .i_alloc1_tval        (wb_i_alloc1_tval),
        .i_alloc2_valid       (wb_i_alloc2_valid),
        .i_alloc2_pc          (wb_i_alloc2_pc),
        .i_alloc2_is_rvc      (wb_i_alloc2_is_rvc),
        .i_alloc2_rd          (wb_i_alloc2_rd),
        .i_alloc2_rd_we       (wb_i_alloc2_rd_we),
        .i_alloc2_is_store    (wb_i_alloc2_is_store),
        .i_alloc2_is_serial   (wb_i_alloc2_is_serial),
        .i_alloc2_exc_valid   (wb_i_alloc2_exc_valid),
        .i_alloc2_exc_cause   (wb_i_alloc2_exc_cause),
        .i_alloc2_tval        (wb_i_alloc2_tval),
        .i_alloc_done0        (wb_i_alloc_done0),
        .i_alloc_data0        (wb_i_alloc_data0),
        .i_alloc_done1        (wb_i_alloc_done1),
        .i_alloc_data1        (wb_i_alloc_data1),
        .i_alloc_done2        (wb_i_alloc_done2),
        .i_alloc_data2        (wb_i_alloc_data2),
        .o_alloc0_ready       (wb_o_alloc0_ready),
        .o_alloc1_ready       (wb_o_alloc1_ready),
        .o_alloc2_ready       (wb_o_alloc2_ready),
        .o_alloc0_id          (wb_o_alloc0_id),
        .o_alloc1_id          (wb_o_alloc1_id),
        .o_alloc2_id          (wb_o_alloc2_id),
        .i_wb_alu0_valid      (wb_i_wb_alu0_valid),
        .i_wb_alu0_tag        (wb_i_wb_alu0_tag),
        .i_wb_alu0_rd         (wb_i_wb_alu0_rd),
        .i_wb_alu0_rd_we      (wb_i_wb_alu0_rd_we),
        .i_wb_alu0_data       (wb_i_wb_alu0_data),
        .i_wb_alu0_exc_valid  (wb_i_wb_alu0_exc_valid),
        .i_wb_alu0_exc_cause  (wb_i_wb_alu0_exc_cause),
        .i_wb_alu0_tval       (wb_i_wb_alu0_tval),
        .o_wb_alu0_ready      (wb_o_wb_alu0_ready),
        .i_wb_alu1_valid      (wb_i_wb_alu1_valid),
        .i_wb_alu1_tag        (wb_i_wb_alu1_tag),
        .i_wb_alu1_rd         (wb_i_wb_alu1_rd),
        .i_wb_alu1_rd_we      (wb_i_wb_alu1_rd_we),
        .i_wb_alu1_data       (wb_i_wb_alu1_data),
        .i_wb_alu1_exc_valid  (wb_i_wb_alu1_exc_valid),
        .i_wb_alu1_exc_cause  (wb_i_wb_alu1_exc_cause),
        .i_wb_alu1_tval       (wb_i_wb_alu1_tval),
        .o_wb_alu1_ready      (wb_o_wb_alu1_ready),
        .i_wb_mem0_valid      (wb_i_wb_mem0_valid),
        .i_wb_mem0_tag        (wb_i_wb_mem0_tag),
        .i_wb_mem0_rd         (wb_i_wb_mem0_rd),
        .i_wb_mem0_rd_we      (wb_i_wb_mem0_rd_we),
        .i_wb_mem0_data       (wb_i_wb_mem0_data),
        .i_wb_mem0_exc_valid  (wb_i_wb_mem0_exc_valid),
        .i_wb_mem0_exc_cause  (wb_i_wb_mem0_exc_cause),
        .i_wb_mem0_tval       (wb_i_wb_mem0_tval),
        .o_wb_mem0_ready      (wb_o_wb_mem0_ready),
        .i_wb_mem1_valid      (wb_i_wb_mem1_valid),
        .i_wb_mem1_tag        (wb_i_wb_mem1_tag),
        .i_wb_mem1_rd         (wb_i_wb_mem1_rd),
        .i_wb_mem1_rd_we      (wb_i_wb_mem1_rd_we),
        .i_wb_mem1_data       (wb_i_wb_mem1_data),
        .i_wb_mem1_exc_valid  (wb_i_wb_mem1_exc_valid),
        .i_wb_mem1_exc_cause  (wb_i_wb_mem1_exc_cause),
        .i_wb_mem1_tval       (wb_i_wb_mem1_tval),
        .o_wb_mem1_ready      (wb_o_wb_mem1_ready),
        .i_wb_slow_valid      (wb_i_wb_slow_valid),
        .i_wb_slow_tag        (wb_i_wb_slow_tag),
        .i_wb_slow_rd         (wb_i_wb_slow_rd),
        .i_wb_slow_rd_we      (wb_i_wb_slow_rd_we),
        .i_wb_slow_data       (wb_i_wb_slow_data),
        .i_wb_slow_exc_valid  (wb_i_wb_slow_exc_valid),
        .i_wb_slow_exc_cause  (wb_i_wb_slow_exc_cause),
        .i_wb_slow_tval       (wb_i_wb_slow_tval),
        .o_wb_slow_ready      (wb_o_wb_slow_ready),
        .i_wb_bru_done_valid  (wb_i_wb_bru_done_valid),
        .i_wb_bru_done_tag    (wb_i_wb_bru_done_tag),
        .i_br_mispred         (wb_i_br_mispred),
        .i_br_tag             (wb_i_br_tag),
        .i_sys_flush          (sys_flush_q),
        .i_irq_valid          (wb_i_irq_valid),
        .i_irq_cause          (wb_i_irq_cause),
        .i_irq_hold           (wb_i_irq_hold),
        .o_gpr_we0            (wb_o_gpr_we0),
        .o_gpr_waddr0         (wb_o_gpr_waddr0),
        .o_gpr_wdata0         (wb_o_gpr_wdata0),
        .o_gpr_we1            (wb_o_gpr_we1),
        .o_gpr_waddr1         (wb_o_gpr_waddr1),
        .o_gpr_wdata1         (wb_o_gpr_wdata1),
        .o_gpr_we2            (wb_o_gpr_we2),
        .o_gpr_waddr2         (wb_o_gpr_waddr2),
        .o_gpr_wdata2         (wb_o_gpr_wdata2),
        .o_sb_rel_valid0      (wb_o_sb_rel_valid0),
        .o_sb_rel_tag0        (wb_o_sb_rel_tag0),
        .o_sb_rel_rd0         (wb_o_sb_rel_rd0),
        .o_sb_rel_valid1      (wb_o_sb_rel_valid1),
        .o_sb_rel_tag1        (wb_o_sb_rel_tag1),
        .o_sb_rel_rd1         (wb_o_sb_rel_rd1),
        .o_sb_rel_valid2      (wb_o_sb_rel_valid2),
        .o_sb_rel_tag2        (wb_o_sb_rel_tag2),
        .o_sb_rel_rd2         (wb_o_sb_rel_rd2),
        .o_trap_valid         (wb_o_trap_valid),
        .o_trap_pc            (wb_o_trap_pc),
        .o_trap_cause         (wb_o_trap_cause),
        .o_trap_tval          (wb_o_trap_tval),
        .o_trap_is_rvc        (wb_o_trap_is_rvc),
        .o_full_flush         (wb_o_full_flush),
        .o_sbuf_commit_valid  (wb_o_sbuf_commit_valid),
        .o_sbuf_commit_id     (wb_o_sbuf_commit_id),
        .o_sbuf_commit1_valid (wb_o_sbuf_commit1_valid),
        .o_sbuf_commit1_id    (wb_o_sbuf_commit1_id),
        .o_sbuf_commit2_valid (wb_o_sbuf_commit2_valid),
        .o_sbuf_commit2_id    (wb_o_sbuf_commit2_id),
        .o_sbuf_abort_all     (wb_o_sbuf_abort_all),
        .o_sbuf_abort_younger (wb_o_sbuf_abort_younger),
        .o_sbuf_abort_tag     (wb_o_sbuf_abort_tag),
        .o_retire_cnt         (wb_o_retire_cnt),
        .o_rob_head_id        (wb_o_rob_head_id),
        .o_rob_empty          (wb_o_rob_empty),
        .o_rob_full           (wb_o_rob_full),
        .i_rob_rtag0          (wb_i_rob_rtag0),
        .i_rob_rtag1          (wb_i_rob_rtag1),
        .i_rob_rtag2          (wb_i_rob_rtag2),
        .i_rob_rtag3          (wb_i_rob_rtag3),
        .i_rob_rtag4          (wb_i_rob_rtag4),
        .i_rob_rtag5          (wb_i_rob_rtag5),
        .o_rob_rdone0         (wb_o_rob_rdone0),
        .o_rob_rdata0         (wb_o_rob_rdata0),
        .o_rob_rdone1         (wb_o_rob_rdone1),
        .o_rob_rdata1         (wb_o_rob_rdata1),
        .o_rob_rdone2         (wb_o_rob_rdone2),
        .o_rob_rdata2         (wb_o_rob_rdata2),
        .o_rob_rdone3         (wb_o_rob_rdone3),
        .o_rob_rdata3         (wb_o_rob_rdata3),
        .o_rob_rdone4         (wb_o_rob_rdone4),
        .o_rob_rdata4         (wb_o_rob_rdata4),
        .o_rob_rdone5         (wb_o_rob_rdone5),
        .o_rob_rdata5         (wb_o_rob_rdata5),
        .i_rob_done_rtag0     (wb_i_rob_done_rtag0),
        .i_rob_done_rtag1     (wb_i_rob_done_rtag1),
        .i_rob_done_rtag2     (wb_i_rob_done_rtag2),
        .i_rob_done_rtag3     (wb_i_rob_done_rtag3),
        .i_rob_done_rtag4     (wb_i_rob_done_rtag4),
        .i_rob_done_rtag5     (wb_i_rob_done_rtag5),
        .o_rob_id_rdone0      (wb_o_rob_id_rdone0),
        .o_rob_id_rdone1      (wb_o_rob_id_rdone1),
        .o_rob_id_rdone2      (wb_o_rob_id_rdone2),
        .o_rob_id_rdone3      (wb_o_rob_id_rdone3),
        .o_rob_id_rdone4      (wb_o_rob_id_rdone4),
        .o_rob_id_rdone5      (wb_o_rob_id_rdone5),
        .o_surv_busy          (wb_o_surv_busy),
        .o_surv_tag           (wb_o_surv_tag),
        .o_br_recov_busy      (wb_o_br_recov_busy),
        .o_sb_recov_valid     (wb_o_sb_recov_valid),
        .o_sb_recov_rd        (wb_o_sb_recov_rd),
        .o_sb_recov_tag       (wb_o_sb_recov_tag),
        .o_sb_recov_valid1    (wb_o_sb_recov_valid1),
        .o_sb_recov_rd1       (wb_o_sb_recov_rd1),
        .o_sb_recov_tag1      (wb_o_sb_recov_tag1),
        .o_sb_recov_valid2    (wb_o_sb_recov_valid2),
        .o_sb_recov_rd2       (wb_o_sb_recov_rd2),
        .o_sb_recov_tag2      (wb_o_sb_recov_tag2)
    );

    p8_mem_bridge #(
        .P_XLEN             (P_XLEN),
        .P_PA_W             (P_PA_W),
        .P_AXI_ADDR_W       (P_XLEN),
        .P_AXI_DATA_W       (P_AXI_DATA_W),
        .P_CORE_ID_W        (P_AXI_ID_W),
        .P_BUS_ID_W         (P_AXI_ID_W),
        .P_ITCM_ADDR_W      (p_itcm_addr_w),
        .P_DTCM_ADDR_W      (p_dtcm_addr_w),
        .P_ENABLE_MMU_SV39  (P_ENABLE_MMU_SV39),
        .P_ENABLE_LINUX_SOC (1'b0)
    ) u_mem_bridge (
        .clk                        (clk),
        .rst_n                      (rst_n),
        .i_if_redirect_valid        (brg_i_if_redirect_valid),
        .i_if_fb_busy               (brg_i_if_fb_busy),
        .o_itlb_miss_replay_valid   (brg_o_itlb_miss_replay_valid),
        .o_itlb_miss_replay_pc      (brg_o_itlb_miss_replay_pc),
        .i_mem_flush                (brg_i_mem_flush),
        .i_lsu_write_busy           (brg_i_lsu_write_busy),
        .o_wr_busy                  (brg_o_wr_busy),
        .i_cur_priv                 (brg_i_cur_priv),
        .i_satp                     (brg_i_satp),
        .i_mstatus_mprv             (brg_i_mstatus_mprv),
        .i_mstatus_mpp              (brg_i_mstatus_mpp),
        .i_mmu_sfence_busy          (brg_i_mmu_sfence_busy),
        .i_if_itlb_req_valid        (brg_i_if_itlb_req_valid),
        .i_if_itlb_req_vaddr        (brg_i_if_itlb_req_vaddr),
        .o_if_itlb_req_ready        (brg_o_if_itlb_req_ready),
        .o_if_itlb_resp_valid       (brg_o_if_itlb_resp_valid),
        .o_if_itlb_resp_paddr       (brg_o_if_itlb_resp_paddr),
        .o_if_itlb_resp_exc_valid   (brg_o_if_itlb_resp_exc_valid),
        .o_if_itlb_resp_exc_cause   (brg_o_if_itlb_resp_exc_cause),
        .i_if_axi_arid              (brg_i_if_axi_arid),
        .i_if_axi_araddr            (brg_i_if_axi_araddr),
        .i_if_axi_arlen             (brg_i_if_axi_arlen),
        .i_if_axi_arsize            (brg_i_if_axi_arsize),
        .i_if_axi_arburst           (brg_i_if_axi_arburst),
        .i_if_axi_arvalid           (brg_i_if_axi_arvalid),
        .o_if_axi_arready           (brg_o_if_axi_arready),
        .o_if_axi_rid               (brg_o_if_axi_rid),
        .o_if_axi_rdata             (brg_o_if_axi_rdata),
        .o_if_axi_rresp             (brg_o_if_axi_rresp),
        .o_if_axi_rlast             (brg_o_if_axi_rlast),
        .o_if_axi_rvalid            (brg_o_if_axi_rvalid),
        .i_if_axi_rready            (brg_i_if_axi_rready),
        .i_dtlb0_valid              (brg_i_dtlb0_valid),
        .i_dtlb0_va                 (brg_i_dtlb0_va),
        .i_dtlb0_is_store           (brg_i_dtlb0_is_store),
        .o_dtlb0_hit                (brg_o_dtlb0_hit),
        .o_dtlb0_pa                 (brg_o_dtlb0_pa),
        .o_dtlb0_fault              (brg_o_dtlb0_fault),
        .o_dtlb0_exc_cause          (brg_o_dtlb0_exc_cause),
        .i_dtlb1_valid              (brg_i_dtlb1_valid),
        .i_dtlb1_va                 (brg_i_dtlb1_va),
        .i_dtlb1_is_store           (brg_i_dtlb1_is_store),
        .o_dtlb1_hit                (brg_o_dtlb1_hit),
        .o_dtlb1_pa                 (brg_o_dtlb1_pa),
        .o_dtlb1_fault              (brg_o_dtlb1_fault),
        .o_dtlb1_exc_cause          (brg_o_dtlb1_exc_cause),
        .i_mshr_axi_arvalid         (brg_i_mshr_axi_arvalid),
        .o_mshr_axi_arready         (brg_o_mshr_axi_arready),
        .i_mshr_axi_arid            (brg_i_mshr_axi_arid),
        .i_mshr_axi_araddr          (brg_i_mshr_axi_araddr),
        .i_mshr_axi_arlen           (brg_i_mshr_axi_arlen),
        .i_mshr_axi_arsize          (brg_i_mshr_axi_arsize),
        .i_mshr_axi_arburst         (brg_i_mshr_axi_arburst),
        .o_mshr_axi_rvalid          (brg_o_mshr_axi_rvalid),
        .i_mshr_axi_rready          (brg_i_mshr_axi_rready),
        .o_mshr_axi_rid             (brg_o_mshr_axi_rid),
        .o_mshr_axi_rdata           (brg_o_mshr_axi_rdata),
        .o_mshr_axi_rresp           (brg_o_mshr_axi_rresp),
        .o_mshr_axi_rlast           (brg_o_mshr_axi_rlast),
        .i_mmio_axi_arvalid         (brg_i_mmio_axi_arvalid),
        .o_mmio_axi_arready         (brg_o_mmio_axi_arready),
        .i_mmio_axi_arid            (brg_i_mmio_axi_arid),
        .i_mmio_axi_araddr          (brg_i_mmio_axi_araddr),
        .i_mmio_axi_arlen           (brg_i_mmio_axi_arlen),
        .i_mmio_axi_arsize          (brg_i_mmio_axi_arsize),
        .i_mmio_axi_arburst         (brg_i_mmio_axi_arburst),
        .o_mmio_axi_rvalid          (brg_o_mmio_axi_rvalid),
        .i_mmio_axi_rready          (brg_i_mmio_axi_rready),
        .o_mmio_axi_rid             (brg_o_mmio_axi_rid),
        .o_mmio_axi_rdata           (brg_o_mmio_axi_rdata),
        .o_mmio_axi_rresp           (brg_o_mmio_axi_rresp),
        .o_mmio_axi_rlast           (brg_o_mmio_axi_rlast),
        .i_st_axi_awvalid           (brg_i_st_axi_awvalid),
        .o_st_axi_awready           (brg_o_st_axi_awready),
        .i_st_axi_awid              (brg_i_st_axi_awid),
        .i_st_axi_awaddr            (brg_i_st_axi_awaddr),
        .i_st_axi_awlen             (brg_i_st_axi_awlen),
        .i_st_axi_awsize            (brg_i_st_axi_awsize),
        .i_st_axi_awburst           (brg_i_st_axi_awburst),
        .i_st_axi_wvalid            (brg_i_st_axi_wvalid),
        .o_st_axi_wready            (brg_o_st_axi_wready),
        .i_st_axi_wdata             (brg_i_st_axi_wdata),
        .i_st_axi_wstrb             (brg_i_st_axi_wstrb),
        .i_st_axi_wlast             (brg_i_st_axi_wlast),
        .o_st_axi_bvalid            (brg_o_st_axi_bvalid),
        .i_st_axi_bready            (brg_i_st_axi_bready),
        .o_st_axi_bid               (brg_o_st_axi_bid),
        .o_st_axi_bresp             (brg_o_st_axi_bresp),
        .i_amo_axi_arvalid          (amo_o_axi_arvalid),
        .o_amo_axi_arready          (amo_i_axi_arready),
        .i_amo_axi_arid             (amo_o_axi_arid),
        .i_amo_axi_araddr           (amo_o_axi_araddr),
        .i_amo_axi_arlen            (amo_o_axi_arlen),
        .i_amo_axi_arsize           (amo_o_axi_arsize),
        .i_amo_axi_arburst          (amo_o_axi_arburst),
        .o_amo_axi_rvalid           (amo_i_axi_rvalid),
        .i_amo_axi_rready           (amo_o_axi_rready),
        .o_amo_axi_rid              (amo_i_axi_rid),
        .o_amo_axi_rdata            (amo_i_axi_rdata),
        .o_amo_axi_rresp            (amo_i_axi_rresp),
        .o_amo_axi_rlast            (amo_i_axi_rlast),
        .i_amo_axi_awvalid          (amo_o_axi_awvalid),
        .o_amo_axi_awready          (amo_i_axi_awready),
        .i_amo_axi_awid             (amo_o_axi_awid),
        .i_amo_axi_awaddr           (amo_o_axi_awaddr),
        .i_amo_axi_awlen            (amo_o_axi_awlen),
        .i_amo_axi_awsize           (amo_o_axi_awsize),
        .i_amo_axi_awburst          (amo_o_axi_awburst),
        .i_amo_axi_wvalid           (amo_o_axi_wvalid),
        .o_amo_axi_wready           (amo_i_axi_wready),
        .i_amo_axi_wdata            (amo_o_axi_wdata),
        .i_amo_axi_wstrb            (amo_o_axi_wstrb),
        .i_amo_axi_wlast            (amo_o_axi_wlast),
        .o_amo_axi_bvalid           (amo_i_axi_bvalid),
        .i_amo_axi_bready           (amo_o_axi_bready),
        .o_amo_axi_bid              (amo_i_axi_bid),
        .o_amo_axi_bresp            (amo_i_axi_bresp),
        // External Sv39 MMU ports (default tied off at p8_core_top boundary when unused)
        .o_mmu_ifu_req_valid        (brg_o_mmu_ifu_req_valid),
        .o_mmu_ifu_req_va           (brg_o_mmu_ifu_req_va),
        .i_mmu_ifu_resp_valid       (i_mmu_ifu_resp_valid),
        .i_mmu_ifu_resp_pa          (i_mmu_ifu_resp_pa),
        .i_mmu_ifu_resp_fault       (i_mmu_ifu_resp_fault),
        .i_mmu_ifu_resp_fault_cause (i_mmu_ifu_resp_fault_cause),
        .i_mmu_ifu_stall            (i_mmu_ifu_stall),
        .o_mmu_lsu_req_valid        (brg_o_mmu_lsu_req_valid),
        .o_mmu_lsu_req_va           (brg_o_mmu_lsu_req_va),
        .o_mmu_lsu_req_acc_type     (brg_o_mmu_lsu_req_acc_type),
        .o_mmu_lsu_ex_hold          (brg_o_mmu_lsu_ex_hold),
        .i_mmu_lsu_resp_valid       (i_mmu_lsu_resp_valid),
        .i_mmu_lsu_resp_pa          (i_mmu_lsu_resp_pa),
        .i_mmu_lsu_resp_fault       (i_mmu_lsu_resp_fault),
        .i_mmu_lsu_resp_fault_cause (i_mmu_lsu_resp_fault_cause),
        .i_mmu_lsu_stall            (i_mmu_lsu_stall),
        .i_ptw_axi_arid             (i_ptw_axi_arid),
        .i_ptw_axi_araddr           (i_ptw_axi_araddr),
        .i_ptw_axi_arlen            (i_ptw_axi_arlen),
        .i_ptw_axi_arsize           (i_ptw_axi_arsize),
        .i_ptw_axi_arburst          (i_ptw_axi_arburst),
        .i_ptw_axi_arlock           (i_ptw_axi_arlock),
        .i_ptw_axi_arcache          (i_ptw_axi_arcache),
        .i_ptw_axi_arprot           (i_ptw_axi_arprot),
        .i_ptw_axi_arvalid          (i_ptw_axi_arvalid),
        .o_ptw_axi_arready          (brg_o_ptw_axi_arready),
        .o_ptw_axi_rid              (brg_o_ptw_axi_rid),
        .o_ptw_axi_rdata            (brg_o_ptw_axi_rdata),
        .o_ptw_axi_rresp            (brg_o_ptw_axi_rresp),
        .o_ptw_axi_rlast            (brg_o_ptw_axi_rlast),
        .o_ptw_axi_rvalid           (brg_o_ptw_axi_rvalid),
        .i_ptw_axi_rready           (i_ptw_axi_rready),
        // M0 / M1 AXI4-Full Master Ports
        .o_m0_axi_arid              (o_m0_axi_arid),
        .o_m0_axi_araddr            (o_m0_axi_araddr),
        .o_m0_axi_arlen             (o_m0_axi_arlen),
        .o_m0_axi_arsize            (o_m0_axi_arsize),
        .o_m0_axi_arburst           (o_m0_axi_arburst),
        .o_m0_axi_arlock            (o_m0_axi_arlock),
        .o_m0_axi_arcache           (o_m0_axi_arcache),
        .o_m0_axi_arprot            (o_m0_axi_arprot),
        .o_m0_axi_arqos             (o_m0_axi_arqos),
        .o_m0_axi_arvalid           (o_m0_axi_arvalid),
        .i_m0_axi_arready           (i_m0_axi_arready),
        .i_m0_axi_rid               (i_m0_axi_rid),
        .i_m0_axi_rdata             (i_m0_axi_rdata),
        .i_m0_axi_rresp             (i_m0_axi_rresp),
        .i_m0_axi_rlast             (i_m0_axi_rlast),
        .i_m0_axi_rvalid            (i_m0_axi_rvalid),
        .o_m0_axi_rready            (o_m0_axi_rready),
        .o_m1_axi_awid              (o_m1_axi_awid),
        .o_m1_axi_awaddr            (o_m1_axi_awaddr),
        .o_m1_axi_awlen             (o_m1_axi_awlen),
        .o_m1_axi_awsize            (o_m1_axi_awsize),
        .o_m1_axi_awburst           (o_m1_axi_awburst),
        .o_m1_axi_awlock            (o_m1_axi_awlock),
        .o_m1_axi_awcache           (o_m1_axi_awcache),
        .o_m1_axi_awprot            (o_m1_axi_awprot),
        .o_m1_axi_awqos             (o_m1_axi_awqos),
        .o_m1_axi_awvalid           (o_m1_axi_awvalid),
        .i_m1_axi_awready           (i_m1_axi_awready),
        .o_m1_axi_wdata             (o_m1_axi_wdata),
        .o_m1_axi_wstrb             (o_m1_axi_wstrb),
        .o_m1_axi_wlast             (o_m1_axi_wlast),
        .o_m1_axi_wvalid            (o_m1_axi_wvalid),
        .i_m1_axi_wready            (i_m1_axi_wready),
        .i_m1_axi_bid               (i_m1_axi_bid),
        .i_m1_axi_bresp             (i_m1_axi_bresp),
        .i_m1_axi_bvalid            (i_m1_axi_bvalid),
        .o_m1_axi_bready            (o_m1_axi_bready),
        .o_m1_axi_arid              (o_m1_axi_arid),
        .o_m1_axi_araddr            (o_m1_axi_araddr),
        .o_m1_axi_arlen             (o_m1_axi_arlen),
        .o_m1_axi_arsize            (o_m1_axi_arsize),
        .o_m1_axi_arburst           (o_m1_axi_arburst),
        .o_m1_axi_arlock            (o_m1_axi_arlock),
        .o_m1_axi_arcache           (o_m1_axi_arcache),
        .o_m1_axi_arprot            (o_m1_axi_arprot),
        .o_m1_axi_arqos             (o_m1_axi_arqos),
        .o_m1_axi_arvalid           (o_m1_axi_arvalid),
        .i_m1_axi_arready           (i_m1_axi_arready),
        .i_m1_axi_rid               (i_m1_axi_rid),
        .i_m1_axi_rdata             (i_m1_axi_rdata),
        .i_m1_axi_rresp             (i_m1_axi_rresp),
        .i_m1_axi_rlast             (i_m1_axi_rlast),
        .i_m1_axi_rvalid            (i_m1_axi_rvalid),
        .o_m1_axi_rready            (o_m1_axi_rready),
        // ITCM / DTCM Direct Ports tied off cleanly
        .o_itcm_req                 (brg_o_itcm_req),
        .o_itcm_addr                (brg_o_itcm_addr),
        .i_itcm_gnt                 (1'b0),
        .i_itcm_rdata               ('0),
        .i_itcm_rvalid              (1'b0),
        .o_dtcm_re                  (brg_o_dtcm_re),
        .o_dtcm_raddr               (brg_o_dtcm_raddr),
        .i_dtcm_rdata               ('0),
        .i_dtcm_rvalid              (1'b0),
        .o_dtcm_we                  (brg_o_dtcm_we),
        .o_dtcm_wstrb               (brg_o_dtcm_wstrb),
        .o_dtcm_waddr               (brg_o_dtcm_waddr),
        .o_dtcm_wdata               (brg_o_dtcm_wdata),
        .i_dtcm_gnt                 (1'b0),
        .i_dtcm_axi_rd_busy         (1'b0)
    );


endmodule

`default_nettype wire
