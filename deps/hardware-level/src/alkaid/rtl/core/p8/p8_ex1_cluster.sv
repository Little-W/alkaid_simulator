`default_nettype none

// ============================================================================
// Module: p8_ex1_cluster
// Description: EX1 Execution Cluster wrapper for the 8-stage, 3-wide A520
//              pipeline. Instantiates P_NUM_ALU (default 2; parameterizable
//              1, 2, or 3) p8_ex1_alu units, 1 p8_ex1_bru paired with ALU0,
//              1 dual p8_ex1_agu (AGU0/AGU1), and registers EX1 bypass/wakeup
//              (o_ex1_wakeup0, o_ex1_wakeup1, optional o_ex1_wakeup2), WB
//              completion, BRU redirect/BTB update, and AGU outputs.
// ============================================================================
module p8_ex1_cluster #(
    parameter int P_NUM_ALU       = p8_pkg::p_num_alu_def,
    parameter int P_NUM_AGU       = p8_pkg::p_num_agu_def,
    parameter int P_XLEN          = p8_pkg::p_xlen,
    parameter int P_ENABLE_ZBA    = p8_pkg::p_enable_zba,
    parameter int P_ENABLE_ZBB    = p8_pkg::p_enable_zbb,
    parameter int P_ENABLE_ZBS          = p8_pkg::p_enable_zbs,
    parameter int P_ENABLE_ZICOND       = p8_pkg::p_enable_zicond,
    parameter bit P_ALU1_HAS_SHIFTER    = 1'b1,
    parameter bit P_ALU1_HAS_LEFT_SHIFT = 1'b0
) (
    input  wire logic                       clk,
    input  wire logic                       rst_n,
    input  wire logic                       i_flush,

    // Pipe 0: ALU0 inputs
    input  wire logic                       i_alu0_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_alu0_tag,
    input  wire logic [4:0]                 i_alu0_rd,
    input  wire logic                       i_alu0_rd_we,
    input  wire logic [3:0]                 i_alu0_op,
    input  wire logic [4:0]                 i_alu0_z_op,
    input  wire logic                       i_alu0_is_word_op,
    input  wire logic [P_XLEN-1:0]          i_alu0_op_a,
    input  wire logic [P_XLEN-1:0]          i_alu0_op_b,

    // Pipe 0 (paired with ALU0): BRU inputs
    input  wire logic                       i_bru_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_bru_tag,
    input  wire logic [4:0]                 i_bru_rd,
    input  wire logic                       i_bru_rd_we,
    input  wire logic [3:0]                 i_bru_op,
    input  wire logic                       i_bru_is_rvc,
    input  wire logic [P_XLEN-1:0]          i_bru_pc,
    input  wire logic [P_XLEN-1:0]          i_bru_rs1_data,
    input  wire logic [P_XLEN-1:0]          i_bru_rs2_data,
    input  wire logic [P_XLEN-1:0]          i_bru_imm,
    input  wire logic                       i_bru_pred_taken,
    input  wire logic [P_XLEN-1:0]          i_bru_pred_target,

    // Pipe 1: ALU1 inputs
    input  wire logic                       i_alu1_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_alu1_tag,
    input  wire logic [4:0]                 i_alu1_rd,
    input  wire logic                       i_alu1_rd_we,
    input  wire logic [3:0]                 i_alu1_op,
    input  wire logic [4:0]                 i_alu1_z_op,
    input  wire logic                       i_alu1_is_word_op,
    input  wire logic [P_XLEN-1:0]          i_alu1_op_a,
    input  wire logic [P_XLEN-1:0]          i_alu1_op_b,

    // Optional Pipe 2: ALU2 inputs (active when P_NUM_ALU >= 3)
    input  wire logic                       i_alu2_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_alu2_tag,
    input  wire logic [4:0]                 i_alu2_rd,
    input  wire logic                       i_alu2_rd_we,
    input  wire logic [3:0]                 i_alu2_op,
    input  wire logic [4:0]                 i_alu2_z_op,
    input  wire logic                       i_alu2_is_word_op,
    input  wire logic [P_XLEN-1:0]          i_alu2_op_a,
    input  wire logic [P_XLEN-1:0]          i_alu2_op_b,

    // Dual AGU inputs (AGU0 & AGU1)
    input  wire logic                       i_agu0_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_agu0_tag,
    input  wire logic                       i_agu0_is_store,
    input  wire logic [2:0]                 i_agu0_mem_size,
    input  wire logic [P_XLEN-1:0]          i_agu0_base,
    input  wire logic [P_XLEN-1:0]          i_agu0_imm,

    input  wire logic                       i_agu1_valid,
    input  wire logic [p8_pkg::p_tag_w-1:0] i_agu1_tag,
    input  wire logic                       i_agu1_is_store,
    input  wire logic [2:0]                 i_agu1_mem_size,
    input  wire logic [P_XLEN-1:0]          i_agu1_base,
    input  wire logic [P_XLEN-1:0]          i_agu1_imm,

    // Registered EX1 bypass / wakeup outputs
    output p8_pkg::wakeup_pkt_t        o_ex1_wakeup0,
    output p8_pkg::wakeup_pkt_t        o_ex1_wakeup1,
    output p8_pkg::wakeup_pkt_t        o_ex1_wakeup2,
    output p8_pkg::wakeup_pkt_t        o_ex1_bru_wakeup,

    // Registered EX1 -> WB completion packets
    output p8_pkg::wb_pkt_t            o_ex1_wb0,
    output p8_pkg::wb_pkt_t            o_ex1_wb1,
    output p8_pkg::wb_pkt_t            o_ex1_wb2,
    output p8_pkg::wb_pkt_t            o_ex1_bru_wb,

    // Registered BRU resolution & BTB training outputs
    output logic                       o_bru_taken,
    output logic                       o_bru_mispred,
    output logic [P_XLEN-1:0]          o_bru_redirect_pc,
    output logic                       o_btb_upd_valid,
    output logic [P_XLEN-1:0]          o_btb_upd_pc,
    output logic                       o_btb_upd_taken,
    output logic [P_XLEN-1:0]          o_btb_upd_target,
    output logic                       o_btb_upd_is_cond,
    output logic                       o_btb_upd_is_jal,
    output logic                       o_btb_upd_is_jalr,
    output logic                       o_btb_upd_mispred,

    // Registered AGU0 / AGU1 -> MEM1 outputs & bank-conflict replay
    output logic                       o_agu0_valid,
    output logic [p8_pkg::p_tag_w-1:0] o_agu0_tag,
    output logic [P_XLEN-1:0]          o_agu0_va,
    output logic                       o_agu0_exc_valid,
    output logic [3:0]                 o_agu0_exc_cause,

    output logic                       o_agu1_valid,
    output logic [p8_pkg::p_tag_w-1:0] o_agu1_tag,
    output logic [P_XLEN-1:0]          o_agu1_va,
    output logic                       o_agu1_exc_valid,
    output logic [3:0]                 o_agu1_exc_cause,

    output logic                       o_agu1_bank_replay
);

    localparam int p_w     = P_XLEN;
    localparam int p_tag_w = p8_pkg::p_tag_w;

    // -------------------------------------------------------------------------
    // Instance-boundary signals: u_alu0
    // -------------------------------------------------------------------------
    logic [3:0]     alu0_i_alu_op;
    logic [4:0]     alu0_i_z_op;
    logic           alu0_i_is_word_op;
    logic [p_w-1:0] alu0_i_op_a;
    logic [p_w-1:0] alu0_i_op_b;
    logic [p_w-1:0] alu0_o_result;

    // -------------------------------------------------------------------------
    // Instance-boundary signals: u_bru
    // -------------------------------------------------------------------------
    logic           bru_i_valid;
    logic [3:0]     bru_i_bru_op;
    logic           bru_i_is_rvc;
    logic [p_w-1:0] bru_i_pc;
    logic [p_w-1:0] bru_i_rs1_data;
    logic [p_w-1:0] bru_i_rs2_data;
    logic [p_w-1:0] bru_i_imm;
    logic           bru_i_pred_taken;
    logic [p_w-1:0] bru_i_pred_target;

    logic           bru_o_taken;
    logic [p_w-1:0] unused_bru_o_target_pc;
    logic [p_w-1:0] bru_o_link_pc;
    logic           bru_o_mispred;
    logic [p_w-1:0] bru_o_redirect_pc;
    logic           bru_o_btb_upd_valid;
    logic [p_w-1:0] bru_o_btb_upd_pc;
    logic           bru_o_btb_upd_taken;
    logic [p_w-1:0] bru_o_btb_upd_target;
    logic           bru_o_btb_upd_is_cond;
    logic           bru_o_btb_upd_is_jal;
    logic           bru_o_btb_upd_is_jalr;
    logic           bru_o_btb_upd_mispred;

    // -------------------------------------------------------------------------
    // Instance-boundary signals: u_agu
    // -------------------------------------------------------------------------
    logic           agu_i_agu0_valid;
    logic           agu_i_agu0_is_store;
    logic [2:0]     agu_i_agu0_mem_size;
    logic [p_w-1:0] agu_i_agu0_base;
    logic [p_w-1:0] agu_i_agu0_imm;

    logic           agu_i_agu1_valid;
    logic           agu_i_agu1_is_store;
    logic [2:0]     agu_i_agu1_mem_size;
    logic [p_w-1:0] agu_i_agu1_base;
    logic [p_w-1:0] agu_i_agu1_imm;

    logic           agu_o_agu0_valid;
    logic [p_w-1:0] agu_o_agu0_va;
    logic           agu_o_agu0_exc_valid;
    logic [3:0]     agu_o_agu0_exc_cause;

    logic           agu_o_agu1_valid;
    logic [p_w-1:0] agu_o_agu1_va;
    logic           agu_o_agu1_exc_valid;
    logic [3:0]     agu_o_agu1_exc_cause;

    logic           agu_o_agu1_bank_replay;

    // -------------------------------------------------------------------------
    // Local combinational signals (EX1 stage next values)
    // -------------------------------------------------------------------------
    logic               p0_valid;
    logic               p0_wakeup_valid;

    logic               p1_valid;
    logic               p1_wakeup_valid;

    logic               p2_valid;
    logic               p2_wakeup_valid;

    logic               bru_wb_valid_d;
    logic               bru_wk_valid_d;

    // -------------------------------------------------------------------------
    // Registered EX1 pipeline outputs (*_q)
    // -------------------------------------------------------------------------
    logic               wk0_valid_q;
    logic               wk1_valid_q;
    logic               wk2_valid_q;
    logic               wb0_valid_q;
    logic               wb1_valid_q;
    logic               wb2_valid_q;

    logic [p_tag_w-1:0] p0_tag_q;
    logic [4:0]         p0_rd_q;
    logic               p0_rd_we_q;
    logic [p_w-1:0]     p0_data_q;

    logic [p_tag_w-1:0] p1_tag_q;
    logic [4:0]         p1_rd_q;
    logic               p1_rd_we_q;
    logic [p_w-1:0]     p1_data_q;

    logic [p_tag_w-1:0] p2_tag_q;
    logic [4:0]         p2_rd_q;
    logic               p2_rd_we_q;
    logic [p_w-1:0]     p2_data_q;

    logic               bru_wb_valid_q;
    logic               bru_wk_valid_q;
    logic [p_tag_w-1:0] bru_tag_q;
    logic [4:0]         bru_rd_q;
    logic               bru_rd_we_q;
    logic [p_w-1:0]     bru_link_pc_q;

    logic               bru_taken_q;
    logic               bru_mispred_q;
    logic [p_w-1:0]     bru_redirect_pc_q;
    logic               btb_upd_valid_q;
    logic [p_w-1:0]     btb_upd_pc_q;
    logic               btb_upd_taken_q;
    logic [p_w-1:0]     btb_upd_target_q;
    logic               btb_upd_is_cond_q;
    logic               btb_upd_is_jal_q;
    logic               btb_upd_is_jalr_q;
    logic               btb_upd_mispred_q;

    // Retimed AGU0/AGU1 input pipeline registers (severs IS-stage 64b CARRY4x16
    // adder from operand bypass while preserving 0-cycle Load-to-Use latency)
    logic               agu0_in_valid_q;
    logic [p_tag_w-1:0] agu0_in_tag_q;
    logic               agu0_in_is_store_q;
    logic [2:0]         agu0_in_mem_size_q;
    logic [p_w-1:0]     agu0_in_base_q;
    logic [p_w-1:0]     agu0_in_imm_q;

    logic               agu1_in_valid_q;
    logic [p_tag_w-1:0] agu1_in_tag_q;
    logic               agu1_in_is_store_q;
    logic [2:0]         agu1_in_mem_size_q;
    logic [p_w-1:0]     agu1_in_base_q;
    logic [p_w-1:0]     agu1_in_imm_q;
    logic               agu1_bank_replay_q;

    // -------------------------------------------------------------------------
    // Explicit module-to-instance boundary connectivity
    // -------------------------------------------------------------------------
    assign alu0_i_alu_op       = i_alu0_op;
    assign alu0_i_z_op         = i_alu0_z_op;
    assign alu0_i_is_word_op   = i_alu0_is_word_op;
    assign alu0_i_op_a         = i_alu0_op_a;
    assign alu0_i_op_b         = i_alu0_op_b;

    assign bru_i_valid         = i_bru_valid;
    assign bru_i_bru_op        = i_bru_op;
    assign bru_i_is_rvc        = i_bru_is_rvc;
    assign bru_i_pc            = i_bru_pc;
    assign bru_i_rs1_data      = i_bru_rs1_data;
    assign bru_i_rs2_data      = i_bru_rs2_data;
    assign bru_i_imm           = i_bru_imm;
    assign bru_i_pred_taken    = i_bru_pred_taken;
    assign bru_i_pred_target   = i_bru_pred_target;

    assign agu_i_agu0_valid    = agu0_in_valid_q;
    assign agu_i_agu0_is_store = agu0_in_is_store_q;
    assign agu_i_agu0_mem_size = agu0_in_mem_size_q;
    assign agu_i_agu0_base     = agu0_in_base_q;
    assign agu_i_agu0_imm      = agu0_in_imm_q;

    generate
        if (P_NUM_AGU >= 2) begin : g_agu1_in
            assign agu_i_agu1_valid    = agu1_in_valid_q;
            assign agu_i_agu1_is_store = agu1_in_is_store_q;
            assign agu_i_agu1_mem_size = agu1_in_mem_size_q;
            assign agu_i_agu1_base     = agu1_in_base_q;
            assign agu_i_agu1_imm      = agu1_in_imm_q;
        end
        else begin : g_no_agu1_in
            logic unused_agu1_in;
            assign unused_agu1_in      = i_agu1_valid ^ (^i_agu1_tag) ^ i_agu1_is_store
                                       ^ (^i_agu1_mem_size) ^ (^i_agu1_base) ^ (^i_agu1_imm);
            assign agu_i_agu1_valid    = 1'b0;
            assign agu_i_agu1_is_store = 1'b0;
            assign agu_i_agu1_mem_size = 3'd0;
            assign agu_i_agu1_base     = '0;
            assign agu_i_agu1_imm      = '0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Decoupled ALU0, ALU1, optional ALU2, and dedicated BRU completion/wakeup
    // -------------------------------------------------------------------------
    assign p0_valid        = (!i_flush) && i_alu0_valid;
    assign p0_wakeup_valid = p0_valid && i_alu0_rd_we && (i_alu0_rd != 5'd0);

    assign bru_wb_valid_d  = (!i_flush) && i_bru_valid;
    assign bru_wk_valid_d  = bru_wb_valid_d && i_bru_rd_we && (i_bru_rd != 5'd0);

    assign p1_valid        = (P_NUM_ALU >= 2) ? ((!i_flush) && i_alu1_valid) : 1'b0;
    assign p1_wakeup_valid = p1_valid && i_alu1_rd_we && (i_alu1_rd != 5'd0);

    assign p2_valid        = (P_NUM_ALU >= 3) ? ((!i_flush) && i_alu2_valid) : 1'b0;
    assign p2_wakeup_valid = p2_valid && i_alu2_rd_we && (i_alu2_rd != 5'd0);

    // -------------------------------------------------------------------------
    // Registered EX1 outputs (control/valid flops reset; datapath flops unreset)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wk0_valid_q        <= 1'b0;
            wb0_valid_q        <= 1'b0;
            bru_wb_valid_q     <= 1'b0;
            bru_wk_valid_q     <= 1'b0;
            bru_taken_q        <= 1'b0;
            bru_mispred_q      <= 1'b0;
            btb_upd_valid_q    <= 1'b0;
            agu0_in_valid_q    <= 1'b0;
        end
        else begin
            wk0_valid_q        <= p0_wakeup_valid;
            wb0_valid_q        <= p0_valid;
            bru_wb_valid_q     <= bru_wb_valid_d;
            bru_wk_valid_q     <= bru_wk_valid_d;
            bru_taken_q        <= (!i_flush) && i_bru_valid && bru_o_taken;
            bru_mispred_q      <= (!i_flush) && bru_o_mispred;
            btb_upd_valid_q    <= (!i_flush) && bru_o_btb_upd_valid;
            agu0_in_valid_q    <= (!i_flush) && i_agu0_valid;
        end
    end

    always_ff @(posedge clk) begin
        p0_tag_q          <= i_alu0_tag;
        p0_rd_q           <= i_alu0_rd;
        p0_rd_we_q        <= i_alu0_rd_we;
        p0_data_q         <= alu0_o_result;

        bru_tag_q         <= i_bru_tag;
        bru_rd_q          <= i_bru_rd;
        bru_rd_we_q       <= i_bru_rd_we;
        bru_link_pc_q     <= bru_o_link_pc;

        bru_redirect_pc_q <= bru_o_redirect_pc;
        btb_upd_pc_q      <= bru_o_btb_upd_pc;
        btb_upd_taken_q   <= bru_o_btb_upd_taken;
        btb_upd_target_q  <= bru_o_btb_upd_target;
        btb_upd_is_cond_q <= bru_o_btb_upd_is_cond;
        btb_upd_is_jal_q  <= bru_o_btb_upd_is_jal;
        btb_upd_is_jalr_q <= bru_o_btb_upd_is_jalr;
        btb_upd_mispred_q <= bru_o_btb_upd_mispred;

        agu0_in_tag_q      <= i_agu0_tag;
        agu0_in_is_store_q <= i_agu0_is_store;
        agu0_in_mem_size_q <= i_agu0_mem_size;
        agu0_in_base_q     <= i_agu0_base;
        agu0_in_imm_q      <= i_agu0_imm;
    end

    generate
        if (P_NUM_AGU >= 2) begin : g_agu1_regs
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    agu1_in_valid_q    <= 1'b0;
                    agu1_bank_replay_q <= 1'b0;
                end
                else begin
                    agu1_in_valid_q    <= (!i_flush) && i_agu1_valid;
                    agu1_bank_replay_q <= (!i_flush) && agu_o_agu1_bank_replay;
                end
            end

            always_ff @(posedge clk) begin
                agu1_in_tag_q      <= i_agu1_tag;
                agu1_in_is_store_q <= i_agu1_is_store;
                agu1_in_mem_size_q <= i_agu1_mem_size;
                agu1_in_base_q     <= i_agu1_base;
                agu1_in_imm_q      <= i_agu1_imm;
            end
        end
        else begin : g_no_agu1_regs
            logic unused_agu1_out;
            assign unused_agu1_out    = agu_o_agu1_valid ^ (^agu_o_agu1_va)
                                      ^ agu_o_agu1_exc_valid ^ (^agu_o_agu1_exc_cause)
                                      ^ agu_o_agu1_bank_replay;
            assign agu1_in_valid_q    = 1'b0;
            assign agu1_in_tag_q      = '0;
            assign agu1_in_is_store_q = 1'b0;
            assign agu1_in_mem_size_q = 3'd0;
            assign agu1_in_base_q     = '0;
            assign agu1_in_imm_q      = '0;
            assign agu1_bank_replay_q = 1'b0;
        end
    endgenerate

    // Optional ALU1 instantiation & pipeline registers when P_NUM_ALU >= 2
    generate
        if (P_NUM_ALU >= 2) begin : g_alu1
            logic [3:0]     alu1_i_alu_op;
            logic [4:0]     alu1_i_z_op;
            logic           alu1_i_is_word_op;
            logic [p_w-1:0] alu1_i_op_a;
            logic [p_w-1:0] alu1_i_op_b;
            logic [p_w-1:0] alu1_o_result;

            assign alu1_i_alu_op     = i_alu1_op;
            assign alu1_i_z_op       = i_alu1_z_op;
            assign alu1_i_is_word_op = i_alu1_is_word_op;
            assign alu1_i_op_a       = i_alu1_op_a;
            assign alu1_i_op_b       = i_alu1_op_b;

            p8_ex1_alu #(
                .P_XLEN           (P_XLEN),
                .P_ENABLE_ZBA     (P_ENABLE_ZBA),
                .P_ENABLE_ZBB     (P_ENABLE_ZBB),
                .P_ENABLE_ZBS     (P_ENABLE_ZBS),
                .P_ENABLE_ZICOND  (P_ENABLE_ZICOND),
                .P_HAS_SHIFTER    (P_ALU1_HAS_SHIFTER),
                .P_HAS_LEFT_SHIFT (P_ALU1_HAS_LEFT_SHIFT)
            ) u_alu1 (
                .i_alu_op     (alu1_i_alu_op),
                .i_z_op       (alu1_i_z_op),
                .i_is_word_op (alu1_i_is_word_op),
                .i_op_a       (alu1_i_op_a),
                .i_op_b       (alu1_i_op_b),
                .o_result     (alu1_o_result)
            );

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wk1_valid_q <= 1'b0;
                    wb1_valid_q <= 1'b0;
                end
                else begin
                    wk1_valid_q <= p1_wakeup_valid;
                    wb1_valid_q <= p1_valid;
                end
            end

            always_ff @(posedge clk) begin
                p1_tag_q   <= i_alu1_tag;
                p1_rd_q    <= i_alu1_rd;
                p1_rd_we_q <= i_alu1_rd_we;
                p1_data_q  <= alu1_o_result;
            end
        end
        else begin : g_no_alu1
            logic unused_alu1_inputs;

            assign unused_alu1_inputs =
                   i_alu1_valid
                ^ (|i_alu1_tag)
                ^ (|i_alu1_rd)
                ^ i_alu1_rd_we
                ^ (|i_alu1_op)
                ^ (|i_alu1_z_op)
                ^ i_alu1_is_word_op
                ^ (|i_alu1_op_a)
                ^ (|i_alu1_op_b)
                ^ p1_wakeup_valid;

            assign wk1_valid_q = 1'b0;
            assign wb1_valid_q = 1'b0;
            assign p1_tag_q    = {p_tag_w{1'b0}};
            assign p1_rd_q     = 5'd0;
            assign p1_rd_we_q  = 1'b0;
            assign p1_data_q   = {p_w{1'b0}};
        end
    endgenerate

    // Optional ALU2 instantiation & pipeline registers when P_NUM_ALU >= 3
    generate
        if (P_NUM_ALU >= 3) begin : g_alu2
            logic [3:0]     alu2_i_alu_op;
            logic [4:0]     alu2_i_z_op;
            logic           alu2_i_is_word_op;
            logic [p_w-1:0] alu2_i_op_a;
            logic [p_w-1:0] alu2_i_op_b;
            logic [p_w-1:0] alu2_o_result;

            assign alu2_i_alu_op     = i_alu2_op;
            assign alu2_i_z_op       = i_alu2_z_op;
            assign alu2_i_is_word_op = i_alu2_is_word_op;
            assign alu2_i_op_a       = i_alu2_op_a;
            assign alu2_i_op_b       = i_alu2_op_b;

            p8_ex1_alu #(
                .P_XLEN          (P_XLEN),
                .P_ENABLE_ZBA    (P_ENABLE_ZBA),
                .P_ENABLE_ZBB    (P_ENABLE_ZBB),
                .P_ENABLE_ZBS    (P_ENABLE_ZBS),
                .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
            ) u_alu2 (
                .i_alu_op     (alu2_i_alu_op),
                .i_z_op       (alu2_i_z_op),
                .i_is_word_op (alu2_i_is_word_op),
                .i_op_a       (alu2_i_op_a),
                .i_op_b       (alu2_i_op_b),
                .o_result     (alu2_o_result)
            );

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wk2_valid_q <= 1'b0;
                    wb2_valid_q <= 1'b0;
                end
                else begin
                    wk2_valid_q <= p2_wakeup_valid;
                    wb2_valid_q <= p2_valid;
                end
            end

            always_ff @(posedge clk) begin
                p2_tag_q   <= i_alu2_tag;
                p2_rd_q    <= i_alu2_rd;
                p2_rd_we_q <= i_alu2_rd_we;
                p2_data_q  <= alu2_o_result;
            end
        end
        else begin : g_no_alu2
            logic unused_alu2_inputs;

            assign unused_alu2_inputs =
                   i_alu2_valid
                ^ (|i_alu2_tag)
                ^ (|i_alu2_rd)
                ^ i_alu2_rd_we
                ^ (|i_alu2_op)
                ^ (|i_alu2_z_op)
                ^ i_alu2_is_word_op
                ^ (|i_alu2_op_a)
                ^ (|i_alu2_op_b)
                ^ p2_wakeup_valid;

            assign wk2_valid_q = 1'b0;
            assign wb2_valid_q = 1'b0;
            assign p2_tag_q    = {p_tag_w{1'b0}};
            assign p2_rd_q     = 5'd0;
            assign p2_rd_we_q  = 1'b0;
            assign p2_data_q   = {p_w{1'b0}};
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Submodule Instances
    // -------------------------------------------------------------------------
    p8_ex1_alu #(
        .P_XLEN           (P_XLEN),
        .P_ENABLE_ZBA     (P_ENABLE_ZBA),
        .P_ENABLE_ZBB     (P_ENABLE_ZBB),
        .P_ENABLE_ZBS     (P_ENABLE_ZBS),
        .P_ENABLE_ZICOND  (P_ENABLE_ZICOND),
        .P_HAS_SHIFTER    (1'b1),
        .P_HAS_LEFT_SHIFT (1'b1)
    ) u_alu0 (
        .i_alu_op     (alu0_i_alu_op),
        .i_z_op       (alu0_i_z_op),
        .i_is_word_op (alu0_i_is_word_op),
        .i_op_a       (alu0_i_op_a),
        .i_op_b       (alu0_i_op_b),
        .o_result     (alu0_o_result)
    );

    p8_ex1_bru #(
        .P_XLEN (P_XLEN)
    ) u_bru (
        .i_valid           (bru_i_valid),
        .i_bru_op          (bru_i_bru_op),
        .i_is_rvc          (bru_i_is_rvc),
        .i_pc              (bru_i_pc),
        .i_rs1_data        (bru_i_rs1_data),
        .i_rs2_data        (bru_i_rs2_data),
        .i_imm             (bru_i_imm),
        .i_pred_taken      (bru_i_pred_taken),
        .i_pred_target     (bru_i_pred_target),
        .o_taken           (bru_o_taken),
        .o_target_pc       (unused_bru_o_target_pc),
        .o_link_pc         (bru_o_link_pc),
        .o_mispred         (bru_o_mispred),
        .o_redirect_pc     (bru_o_redirect_pc),
        .o_btb_upd_valid   (bru_o_btb_upd_valid),
        .o_btb_upd_pc      (bru_o_btb_upd_pc),
        .o_btb_upd_taken   (bru_o_btb_upd_taken),
        .o_btb_upd_target  (bru_o_btb_upd_target),
        .o_btb_upd_is_cond (bru_o_btb_upd_is_cond),
        .o_btb_upd_is_jal  (bru_o_btb_upd_is_jal),
        .o_btb_upd_is_jalr (bru_o_btb_upd_is_jalr),
        .o_btb_upd_mispred (bru_o_btb_upd_mispred)
    );

    p8_ex1_agu #(
        .P_XLEN (P_XLEN)
    ) u_agu (
        .i_agu0_valid       (agu_i_agu0_valid),
        .i_agu0_is_store    (agu_i_agu0_is_store),
        .i_agu0_mem_size    (agu_i_agu0_mem_size),
        .i_agu0_base        (agu_i_agu0_base),
        .i_agu0_imm         (agu_i_agu0_imm),
        .i_agu1_valid       (agu_i_agu1_valid),
        .i_agu1_is_store    (agu_i_agu1_is_store),
        .i_agu1_mem_size    (agu_i_agu1_mem_size),
        .i_agu1_base        (agu_i_agu1_base),
        .i_agu1_imm         (agu_i_agu1_imm),
        .o_agu0_valid       (agu_o_agu0_valid),
        .o_agu0_va          (agu_o_agu0_va),
        .o_agu0_exc_valid   (agu_o_agu0_exc_valid),
        .o_agu0_exc_cause   (agu_o_agu0_exc_cause),
        .o_agu1_valid       (agu_o_agu1_valid),
        .o_agu1_va          (agu_o_agu1_va),
        .o_agu1_exc_valid   (agu_o_agu1_exc_valid),
        .o_agu1_exc_cause   (agu_o_agu1_exc_cause),
        .o_agu1_bank_replay (agu_o_agu1_bank_replay)
    );

    // -------------------------------------------------------------------------
    // Output assignments
    // -------------------------------------------------------------------------
    assign o_ex1_wakeup0.valid    = wk0_valid_q;
    assign o_ex1_wakeup0.tag      = p0_tag_q;
    assign o_ex1_wakeup0.rd       = p0_rd_q;

    assign o_ex1_wakeup1.valid    = wk1_valid_q;
    assign o_ex1_wakeup1.tag      = p1_tag_q;
    assign o_ex1_wakeup1.rd       = p1_rd_q;

    assign o_ex1_wakeup2.valid    = wk2_valid_q;
    assign o_ex1_wakeup2.tag      = p2_tag_q;
    assign o_ex1_wakeup2.rd       = p2_rd_q;

    assign o_ex1_bru_wakeup.valid = bru_wk_valid_q;
    assign o_ex1_bru_wakeup.tag   = bru_tag_q;
    assign o_ex1_bru_wakeup.rd    = bru_rd_q;

    assign o_ex1_wb0.valid        = wb0_valid_q;
    assign o_ex1_wb0.tag          = p0_tag_q;
    assign o_ex1_wb0.rd           = p0_rd_q;
    assign o_ex1_wb0.rd_we        = p0_rd_we_q;
    assign o_ex1_wb0.exc_valid    = 1'b0;
    assign o_ex1_wb0.exc_cause    = 4'd0;
    assign o_ex1_wb0.tval         = {p8_pkg::p_xlen{1'b0}};

    assign o_ex1_wb1.valid        = wb1_valid_q;
    assign o_ex1_wb1.tag          = p1_tag_q;
    assign o_ex1_wb1.rd           = p1_rd_q;
    assign o_ex1_wb1.rd_we        = p1_rd_we_q;
    assign o_ex1_wb1.exc_valid    = 1'b0;
    assign o_ex1_wb1.exc_cause    = 4'd0;
    assign o_ex1_wb1.tval         = {p8_pkg::p_xlen{1'b0}};

    assign o_ex1_wb2.valid        = wb2_valid_q;
    assign o_ex1_wb2.tag          = p2_tag_q;
    assign o_ex1_wb2.rd           = p2_rd_q;
    assign o_ex1_wb2.rd_we        = p2_rd_we_q;
    assign o_ex1_wb2.exc_valid    = 1'b0;
    assign o_ex1_wb2.exc_cause    = 4'd0;
    assign o_ex1_wb2.tval         = {p8_pkg::p_xlen{1'b0}};

    assign o_ex1_bru_wb.valid     = bru_wb_valid_q;
    assign o_ex1_bru_wb.tag       = bru_tag_q;
    assign o_ex1_bru_wb.rd        = bru_rd_q;
    assign o_ex1_bru_wb.rd_we     = bru_rd_we_q;
    assign o_ex1_bru_wb.exc_valid = 1'b0;
    assign o_ex1_bru_wb.exc_cause = 4'd0;
    assign o_ex1_bru_wb.tval      = {p8_pkg::p_xlen{1'b0}};

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_pkt_data_match
            assign o_ex1_wakeup0.data    = p0_data_q;
            assign o_ex1_wakeup1.data    = p1_data_q;
            assign o_ex1_wakeup2.data    = p2_data_q;
            assign o_ex1_bru_wakeup.data = bru_link_pc_q;
            assign o_ex1_wb0.data        = p0_data_q;
            assign o_ex1_wb1.data        = p1_data_q;
            assign o_ex1_wb2.data        = p2_data_q;
            assign o_ex1_bru_wb.data     = bru_link_pc_q;
        end
        else begin : g_pkt_data_ext
            assign o_ex1_wakeup0.data    = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p0_data_q};
            assign o_ex1_wakeup1.data    = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p1_data_q};
            assign o_ex1_wakeup2.data    = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p2_data_q};
            assign o_ex1_bru_wakeup.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, bru_link_pc_q};
            assign o_ex1_wb0.data        = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p0_data_q};
            assign o_ex1_wb1.data        = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p1_data_q};
            assign o_ex1_wb2.data        = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, p2_data_q};
            assign o_ex1_bru_wb.data     = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, bru_link_pc_q};
        end
    endgenerate

    assign o_bru_taken        = bru_taken_q;
    assign o_bru_mispred      = bru_mispred_q;
    assign o_bru_redirect_pc  = bru_redirect_pc_q;
    assign o_btb_upd_valid    = btb_upd_valid_q;
    assign o_btb_upd_pc       = btb_upd_pc_q;
    assign o_btb_upd_taken    = btb_upd_taken_q;
    assign o_btb_upd_target   = btb_upd_target_q;
    assign o_btb_upd_is_cond  = btb_upd_is_cond_q;
    assign o_btb_upd_is_jal   = btb_upd_is_jal_q;
    assign o_btb_upd_is_jalr  = btb_upd_is_jalr_q;
    assign o_btb_upd_mispred  = btb_upd_mispred_q;

    assign o_agu0_valid       = agu_o_agu0_valid;
    assign o_agu0_tag         = agu0_in_tag_q;
    assign o_agu0_va          = agu_o_agu0_va;
    assign o_agu0_exc_valid   = agu_o_agu0_exc_valid;
    assign o_agu0_exc_cause   = agu_o_agu0_exc_cause;

    assign o_agu1_valid       = (P_NUM_AGU >= 2) ? agu_o_agu1_valid       : 1'b0;
    assign o_agu1_tag         = (P_NUM_AGU >= 2) ? agu1_in_tag_q          : '0;
    assign o_agu1_va          = (P_NUM_AGU >= 2) ? agu_o_agu1_va          : '0;
    assign o_agu1_exc_valid   = (P_NUM_AGU >= 2) ? agu_o_agu1_exc_valid   : 1'b0;
    assign o_agu1_exc_cause   = (P_NUM_AGU >= 2) ? agu_o_agu1_exc_cause   : 4'd0;

    assign o_agu1_bank_replay = (P_NUM_AGU >= 2) ? agu_o_agu1_bank_replay : 1'b0;

endmodule

`default_nettype wire
