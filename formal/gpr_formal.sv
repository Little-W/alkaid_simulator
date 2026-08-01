`default_nettype none

`include "defines.svh"

module gpr_formal;
    reg clk;

    (* anyseq *) reg                       rst_n;
    (* anyseq *) reg                       we_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] waddr_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] wdata_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] raddr1_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] raddr2_i;

    wire [`REG_DATA_WIDTH-1:0] rdata1_o;
    wire [`REG_DATA_WIDTH-1:0] rdata2_o;

    gpr dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .we_i     (we_i),
        .waddr_i  (waddr_i),
        .wdata_i  (wdata_i),
        .raddr1_i (raddr1_i),
        .rdata1_o (rdata1_o),
        .raddr2_i (raddr2_i),
        .rdata2_o (rdata2_o)
    );

    wire write_en = rst_n && (we_i == `WriteEnable) && (waddr_i != `ZeroReg);

    always @(posedge clk) begin
        if (raddr1_i == `ZeroReg) begin
            assert(rdata1_o == `ZeroWord);
        end

        if (raddr2_i == `ZeroReg) begin
            assert(rdata2_o == `ZeroWord);
        end

        if (write_en && (raddr1_i == waddr_i)) begin
            assert(rdata1_o == wdata_i);
        end

        if (write_en && (raddr2_i == waddr_i)) begin
            assert(rdata2_o == wdata_i);
        end

        cover(write_en && (waddr_i != `ZeroReg) && (raddr1_i == waddr_i));
    end
endmodule

`default_nettype wire
