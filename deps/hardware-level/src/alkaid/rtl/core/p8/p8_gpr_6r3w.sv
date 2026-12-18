`default_nettype none

// ============================================================================
// Module: p8_gpr_6r3w
// Description: 31xP_XLEN General Purpose Register File (x0 hardwired to 0)
//              with parameterized read-lane count (P_NUM_LANES: 2=4R, 3=6R),
//              decoupled write-port count (P_NUM_WP: 2 or 3), and optional
//              same-cycle write-through bypass (P_ENABLE_BYP).
//              Uses P_NUM_WP single-write-port 32xP_XLEN Distributed RAM
//              banks + Live Value Table (LVT), pure RTL with 0 pragmas.
// ============================================================================
module p8_gpr_6r3w #(
    parameter int          P_XLEN       = p8_pkg::p_xlen,
    parameter int unsigned P_NUM_LANES  = 2,
    parameter int unsigned P_NUM_WP     = P_NUM_LANES,
    parameter bit          P_ENABLE_BYP = 1'b1
) (
    input  wire logic              clk,
    input  wire logic              rst_n,

    // 3 synchronous write ports (priority: w2 > w1 > w0; w2 ignored when P_NUM_WP<=2)
    input  wire logic              i_we0,
    input  wire logic [4:0]        i_waddr0,
    input  wire logic [P_XLEN-1:0] i_wdata0,

    input  wire logic              i_we1,
    input  wire logic [4:0]        i_waddr1,
    input  wire logic [P_XLEN-1:0] i_wdata1,

    input  wire logic              i_we2,
    input  wire logic [4:0]        i_waddr2,
    input  wire logic [P_XLEN-1:0] i_wdata2,

    // 6 asynchronous read ports (4 active when P_NUM_LANES==2; rdata4/5 tied to 0)
    input  wire logic [4:0]        i_raddr0,
    input  wire logic [4:0]        i_raddr1,
    input  wire logic [4:0]        i_raddr2,
    input  wire logic [4:0]        i_raddr3,
    input  wire logic [4:0]        i_raddr4,
    input  wire logic [4:0]        i_raddr5,

    output logic [P_XLEN-1:0]      o_rdata0,
    output logic [P_XLEN-1:0]      o_rdata1,
    output logic [P_XLEN-1:0]      o_rdata2,
    output logic [P_XLEN-1:0]      o_rdata3,
    output logic [P_XLEN-1:0]      o_rdata4,
    output logic [P_XLEN-1:0]      o_rdata5
);

    localparam int                p_xlen      = P_XLEN;
    localparam int unsigned       p_num_rp    = (P_NUM_LANES <= 2) ? 4 : 6;
    localparam logic [4:0]        p_reg_zero  = 5'd0;
    localparam logic [p_xlen-1:0] p_zero_word = {p_xlen{1'b0}};

    // ------------------------------------------------------------------------
    // Bank 0 and Bank 1: 32 x P_XLEN Distributed RAM banks (no reset)
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0] bank0_ram [0:31];
    logic [p_xlen-1:0] bank1_ram [0:31];

    logic we0_eff;
    logic we1_eff;

    assign we0_eff = rst_n && i_we0 && (i_waddr0 != p_reg_zero);
    assign we1_eff = rst_n && i_we1 && (i_waddr1 != p_reg_zero);

    always_ff @(posedge clk) begin
        if (we0_eff) begin
            bank0_ram[i_waddr0] <= i_wdata0;
        end
    end

    always_ff @(posedge clk) begin
        if (we1_eff) begin
            bank1_ram[i_waddr1] <= i_wdata1;
        end
    end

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
    assign o_rdata4 = (p_num_rp >= 6) ? rdata_bus[4] : p_zero_word;
    assign o_rdata5 = (p_num_rp >= 6) ? rdata_bus[5] : p_zero_word;

    generate
        if (p_num_rp < 6) begin : g_unused_rp45
            assign rdata_bus[4] = p_zero_word;
            assign rdata_bus[5] = p_zero_word;
            logic unused_rp45;
            assign unused_rp45 = (^i_raddr4) ^ (^i_raddr5);
        end
    endgenerate

    generate
        if (P_NUM_WP <= 2) begin : g_gpr_2wp
            // ----------------------------------------------------------------
            // 2-Write-Port mode (4R2W or 6R2W): 2 RAM banks + 31 x 1-bit LVT
            // Priority: w1 > w0
            // ----------------------------------------------------------------
            logic [31:1] lvt_q;
            logic [31:0] lvt_view;

            assign lvt_view[0] = 1'b0;

            for (genvar g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_lvt_2w
                localparam logic [4:0] p_reg_idx = g_r[4:0];
                logic wr_hit0;
                logic wr_hit1;

                assign lvt_view[g_r] = lvt_q[g_r];
                assign wr_hit0       = we0_eff && (i_waddr0 == p_reg_idx);
                assign wr_hit1       = we1_eff && (i_waddr1 == p_reg_idx);

                always_ff @(posedge clk) begin
                    if (wr_hit1) begin
                        lvt_q[g_r] <= 1'b1;
                    end
                    else if (wr_hit0) begin
                        lvt_q[g_r] <= 1'b0;
                    end
                end
            end

            for (genvar g_p = 0; g_p < p_num_rp; g_p = g_p + 1) begin : g_rd_port_2w
                logic              raddr_nz;
                logic              bank_sel;
                logic [p_xlen-1:0] bank0_data;
                logic [p_xlen-1:0] bank1_data;
                logic [p_xlen-1:0] ram_masked;

                assign raddr_nz   = (raddr_bus[g_p] != p_reg_zero);
                assign bank0_data = bank0_ram[raddr_bus[g_p]];
                assign bank1_data = bank1_ram[raddr_bus[g_p]];
                assign bank_sel   = lvt_view[raddr_bus[g_p]];
                assign ram_masked = raddr_nz ? (bank_sel ? bank1_data : bank0_data) : p_zero_word;

                if (P_ENABLE_BYP) begin : g_byp_on
                    logic byp_hit0;
                    logic byp_hit1;
                    logic sel_byp0;
                    assign byp_hit0       = raddr_nz && i_we0 && (raddr_bus[g_p] == i_waddr0);
                    assign byp_hit1       = raddr_nz && i_we1 && (raddr_bus[g_p] == i_waddr1);
                    assign sel_byp0       = byp_hit0 && !byp_hit1;
                    assign rdata_bus[g_p] = byp_hit1 ? i_wdata1 : (sel_byp0 ? i_wdata0 : ram_masked);
                end
                else begin : g_byp_off
                    assign rdata_bus[g_p] = ram_masked;
                end
            end

            logic unused_w2;
            assign unused_w2 = i_we2 ^ (^i_waddr2) ^ (^i_wdata2);
        end
        else begin : g_gpr_3wp
            // ----------------------------------------------------------------
            // 3-Write-Port mode (6R3W): 3 RAM banks + 31 x 2-bit LVT
            // Priority: w2 > w1 > w0
            // ----------------------------------------------------------------
            logic [p_xlen-1:0] bank2_ram [0:31];
            logic              we2_eff;

            assign we2_eff = rst_n && i_we2 && (i_waddr2 != p_reg_zero);

            always_ff @(posedge clk) begin
                if (we2_eff) begin
                    bank2_ram[i_waddr2] <= i_wdata2;
                end
            end

            logic [1:0] lvt_q    [1:31];
            logic [1:0] lvt_view [0:31];

            assign lvt_view[0] = 2'd0;

            for (genvar g_r = 1; g_r < 32; g_r = g_r + 1) begin : g_lvt_3w
                localparam logic [4:0] p_reg_idx = g_r[4:0];
                logic wr_hit0;
                logic wr_hit1;
                logic wr_hit2;

                assign lvt_view[g_r] = lvt_q[g_r];
                assign wr_hit0       = we0_eff && (i_waddr0 == p_reg_idx);
                assign wr_hit1       = we1_eff && (i_waddr1 == p_reg_idx);
                assign wr_hit2       = we2_eff && (i_waddr2 == p_reg_idx);

                always_ff @(posedge clk) begin
                    if (wr_hit2) begin
                        lvt_q[g_r] <= 2'd2;
                    end
                    else if (wr_hit1) begin
                        lvt_q[g_r] <= 2'd1;
                    end
                    else if (wr_hit0) begin
                        lvt_q[g_r] <= 2'd0;
                    end
                end
            end

            for (genvar g_p = 0; g_p < p_num_rp; g_p = g_p + 1) begin : g_rd_port_3w
                logic              raddr_nz;
                logic [1:0]        bank_sel;
                logic [p_xlen-1:0] bank0_data;
                logic [p_xlen-1:0] bank1_data;
                logic [p_xlen-1:0] bank2_data;
                logic [p_xlen-1:0] raw_data;

                assign raddr_nz   = (raddr_bus[g_p] != p_reg_zero);
                assign bank0_data = bank0_ram[raddr_bus[g_p]];
                assign bank1_data = bank1_ram[raddr_bus[g_p]];
                assign bank2_data = bank2_ram[raddr_bus[g_p]];
                assign bank_sel   = lvt_view[raddr_bus[g_p]];

                always_comb begin
                    if (!raddr_nz) begin
                        raw_data = p_zero_word;
                    end
                    else if (bank_sel == 2'd2) begin
                        raw_data = bank2_data;
                    end
                    else if (bank_sel == 2'd1) begin
                        raw_data = bank1_data;
                    end
                    else begin
                        raw_data = bank0_data;
                    end
                end

                if (P_ENABLE_BYP) begin : g_byp_on
                    logic byp_hit0;
                    logic byp_hit1;
                    logic byp_hit2;
                    assign byp_hit0 = raddr_nz && i_we0 && (raddr_bus[g_p] == i_waddr0);
                    assign byp_hit1 = raddr_nz && i_we1 && (raddr_bus[g_p] == i_waddr1);
                    assign byp_hit2 = raddr_nz && i_we2 && (raddr_bus[g_p] == i_waddr2);
                    always_comb begin
                        if (byp_hit2) begin
                            rdata_bus[g_p] = i_wdata2;
                        end
                        else if (byp_hit1) begin
                            rdata_bus[g_p] = i_wdata1;
                        end
                        else if (byp_hit0) begin
                            rdata_bus[g_p] = i_wdata0;
                        end
                        else begin
                            rdata_bus[g_p] = raw_data;
                        end
                    end
                end
                else begin : g_byp_off
                    assign rdata_bus[g_p] = raw_data;
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
