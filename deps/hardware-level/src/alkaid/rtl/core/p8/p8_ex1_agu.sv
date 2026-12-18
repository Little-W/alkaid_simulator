`default_nettype none

// ============================================================================
// Module: p8_ex1_agu
// Description: Dual P_XLEN-bit Address Generation Unit (AGU0 & AGU1) for the
//              8-stage A520 EX1 execution cluster.
//              Computes va = base + imm using native '+' adders (maps to
//              hardened CARRY4 chains on Xilinx 7-series FPGA and ABC/synthesis
//              adders on ASIC), performs natural alignment checks (Load/Store
//              address misaligned exceptions), and detects 4-bank conflicts
//              (va0[4:3] == va1[4:3]) when both AGU0 and AGU1 are valid,
//              asserting o_agu1_bank_replay so AGU1 replays 1 cycle later
//              without combinational stall to IS.
// ============================================================================
module p8_ex1_agu #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic              i_agu0_valid,
    input  wire logic              i_agu0_is_store,
    input  wire logic [2:0]        i_agu0_mem_size,
    input  wire logic [P_XLEN-1:0] i_agu0_base,
    input  wire logic [P_XLEN-1:0] i_agu0_imm,

    input  wire logic              i_agu1_valid,
    input  wire logic              i_agu1_is_store,
    input  wire logic [2:0]        i_agu1_mem_size,
    input  wire logic [P_XLEN-1:0] i_agu1_base,
    input  wire logic [P_XLEN-1:0] i_agu1_imm,

    output logic              o_agu0_valid,
    output logic [P_XLEN-1:0] o_agu0_va,
    output logic              o_agu0_exc_valid,
    output logic [3:0]        o_agu0_exc_cause,

    output logic              o_agu1_valid,
    output logic [P_XLEN-1:0] o_agu1_va,
    output logic              o_agu1_exc_valid,
    output logic [3:0]        o_agu1_exc_cause,

    output logic              o_agu1_bank_replay
);

    localparam int         p_w                    = P_XLEN;
    localparam logic [3:0] p_exc_load_misaligned  = 4'd4;
    localparam logic [3:0] p_exc_store_misaligned = 4'd6;

    // -------------------------------------------------------------------------
    // AGU0 & AGU1: Native '+' Adders (va = base + imm)
    // -------------------------------------------------------------------------
    logic [p_w-1:0] va0;
    logic [p_w-1:0] va1;

    assign va0 = i_agu0_base + i_agu0_imm;
    assign va1 = i_agu1_base + i_agu1_imm;

    // -------------------------------------------------------------------------
    // Natural Alignment Checks & 4-Bank Conflict Detector
    // -------------------------------------------------------------------------
    logic agu0_misaligned;
    logic agu1_misaligned;
    logic bank_conflict;

    always_comb begin
        agu0_misaligned = 1'b0;

        case (i_agu0_mem_size)
            p8_pkg::MEM_BYTE:  agu0_misaligned = 1'b0;
            p8_pkg::MEM_HALF:  agu0_misaligned = va0[0];
            p8_pkg::MEM_WORD:  agu0_misaligned = |va0[1:0];
            p8_pkg::MEM_DWORD: agu0_misaligned = |va0[2:0];
            default:           agu0_misaligned = 1'b0;
        endcase
    end

    always_comb begin
        agu1_misaligned = 1'b0;

        case (i_agu1_mem_size)
            p8_pkg::MEM_BYTE:  agu1_misaligned = 1'b0;
            p8_pkg::MEM_HALF:  agu1_misaligned = va1[0];
            p8_pkg::MEM_WORD:  agu1_misaligned = |va1[1:0];
            p8_pkg::MEM_DWORD: agu1_misaligned = |va1[2:0];
            default:           agu1_misaligned = 1'b0;
        endcase
    end

    assign bank_conflict      = i_agu0_valid && i_agu1_valid && (!i_agu0_is_store) && (!i_agu1_is_store) && (va0[4:3] == va1[4:3]) && (va0[11:5] != va1[11:5]);

    // -------------------------------------------------------------------------
    // Outputs
    // -------------------------------------------------------------------------
    assign o_agu0_valid       = i_agu0_valid;
    assign o_agu0_va          = va0;
    assign o_agu0_exc_valid   = i_agu0_valid && agu0_misaligned;
    assign o_agu0_exc_cause   = i_agu0_is_store ? p_exc_store_misaligned : p_exc_load_misaligned;

    assign o_agu1_valid       = i_agu1_valid && (!bank_conflict);
    assign o_agu1_va          = va1;
    assign o_agu1_exc_valid   = i_agu1_valid && (!bank_conflict) && agu1_misaligned;
    assign o_agu1_exc_cause   = i_agu1_is_store ? p_exc_store_misaligned : p_exc_load_misaligned;

    assign o_agu1_bank_replay = bank_conflict;

endmodule

`default_nettype wire
