`default_nettype none

// ============================================================================
// Module: p8_gpr_6r3w
// Description: 31xP_XLEN General Purpose Register File (x0 hardwired to 0)
//              with 6 asynchronous read ports, 3 synchronous write ports,
//              same-cycle write-back write-through bypass, and explicit
//              priority encoding (w2 > w1 > w0).
// ============================================================================
module p8_gpr_6r3w #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic              clk,
    input  wire logic              rst_n,

    // 3 synchronous write ports (priority: w2 > w1 > w0)
    input  wire logic              i_we0,
    input  wire logic [4:0]        i_waddr0,
    input  wire logic [P_XLEN-1:0] i_wdata0,

    input  wire logic              i_we1,
    input  wire logic [4:0]        i_waddr1,
    input  wire logic [P_XLEN-1:0] i_wdata1,

    input  wire logic              i_we2,
    input  wire logic [4:0]        i_waddr2,
    input  wire logic [P_XLEN-1:0] i_wdata2,

    // 6 asynchronous read ports (3 lanes x {rs1, rs2})
    input  wire logic [4:0]        i_raddr0,
    input  wire logic [4:0]        i_raddr1,
    input  wire logic [4:0]        i_raddr2,
    input  wire logic [4:0]        i_raddr3,
    input  wire logic [4:0]        i_raddr4,
    input  wire logic [4:0]        i_raddr5,

    output logic [P_XLEN-1:0] o_rdata0,
    output logic [P_XLEN-1:0] o_rdata1,
    output logic [P_XLEN-1:0] o_rdata2,
    output logic [P_XLEN-1:0] o_rdata3,
    output logic [P_XLEN-1:0] o_rdata4,
    output logic [P_XLEN-1:0] o_rdata5
);

    localparam int                  p_xlen      = P_XLEN;
    localparam logic [4:0]          p_reg_zero  = 5'd0;
    localparam logic [p_xlen-1:0]   p_zero_word = {p_xlen{1'b0}};

    // ------------------------------------------------------------------------
    // Storage: 31 x P_XLEN registers (x1..x31); x0 is hardwired to zero
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0] regs_q    [1:31];
    logic [p_xlen-1:0] regs_view [0:31];

    // ------------------------------------------------------------------------
    // Per-register write hit decodes (gated by rst_n)
    // ------------------------------------------------------------------------
    logic [31:1] wr_hit0;
    logic [31:1] wr_hit1;
    logic [31:1] wr_hit2;

    assign regs_view[0] = p_zero_word;

    genvar g_r;
    generate
        for (g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_reg_bank
            localparam logic [4:0] p_reg_idx = g_r[4:0];

            assign regs_view[g_r] = regs_q[g_r];

            assign wr_hit0[g_r] = rst_n && i_we0 && (i_waddr0 == p_reg_idx);
            assign wr_hit1[g_r] = rst_n && i_we1 && (i_waddr1 == p_reg_idx);
            assign wr_hit2[g_r] = rst_n && i_we2 && (i_waddr2 == p_reg_idx);

            always_ff @(posedge clk) begin
                if (wr_hit2[g_r]) begin
                    regs_q[g_r] <= i_wdata2;
                end
                else if (wr_hit1[g_r]) begin
                    regs_q[g_r] <= i_wdata1;
                end
                else if (wr_hit0[g_r]) begin
                    regs_q[g_r] <= i_wdata0;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 6 asynchronous read ports with same-cycle WB write-through bypass
    // Priority: w2 > w1 > w0 > regs_view[raddr] (x0 always returns 0)
    // ------------------------------------------------------------------------
    logic [4:0]        raddr_bus [0:5];
    logic [p_xlen-1:0] rdata_bus [0:5];

    assign raddr_bus[0] = i_raddr0;
    assign raddr_bus[1] = i_raddr1;
    assign raddr_bus[2] = i_raddr2;
    assign raddr_bus[3] = i_raddr3;
    assign raddr_bus[4] = i_raddr4;
    assign raddr_bus[5] = i_raddr5;

    assign o_rdata0 = rdata_bus[0];
    assign o_rdata1 = rdata_bus[1];
    assign o_rdata2 = rdata_bus[2];
    assign o_rdata3 = rdata_bus[3];
    assign o_rdata4 = rdata_bus[4];
    assign o_rdata5 = rdata_bus[5];

    genvar g_p;
    generate
        for (g_p = 0; g_p < 6; g_p = g_p + 1) begin : g_rd_port
            logic              raddr_nz;
            logic              byp_hit0;
            logic              byp_hit1;
            logic              byp_hit2;
            logic [p_xlen-1:0] raw_data;

            assign raddr_nz = (raddr_bus[g_p] != p_reg_zero);
            assign byp_hit0 = raddr_nz && i_we0 && (raddr_bus[g_p] == i_waddr0);
            assign byp_hit1 = raddr_nz && i_we1 && (raddr_bus[g_p] == i_waddr1);
            assign byp_hit2 = raddr_nz && i_we2 && (raddr_bus[g_p] == i_waddr2);
            assign raw_data = regs_view[raddr_bus[g_p]];

            always_comb begin
                rdata_bus[g_p] = raw_data;

                if (byp_hit2) begin
                    rdata_bus[g_p] = i_wdata2;
                end
                else if (byp_hit1) begin
                    rdata_bus[g_p] = i_wdata1;
                end
                else if (byp_hit0) begin
                    rdata_bus[g_p] = i_wdata0;
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
