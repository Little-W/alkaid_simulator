`default_nettype none

`include "defines.svh"

module csr_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg we_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] raddr_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] waddr_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] data_i;
    (* anyseq *) reg clint_we_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] clint_raddr_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] clint_waddr_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] clint_data_i;
    (* anyseq *) reg inst_valid_i;

    wire [`REG_DATA_WIDTH-1:0] clint_data_o;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mtvec;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mepc;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mstatus;
    wire [`REG_DATA_WIDTH-1:0] clint_csr_mie;
    wire [`REG_DATA_WIDTH-1:0] data_o;

    reg f_past_valid = 1'b0;

    initial assume(!rst_n);

    csr #(.ENABLE_RV64(1'b0)) dut (
        .clk(clk), .rst_n(rst_n),
        .we_i(we_i), .raddr_i(raddr_i), .waddr_i(waddr_i), .data_i(data_i),
        .clint_we_i(clint_we_i), .clint_raddr_i(clint_raddr_i),
        .clint_waddr_i(clint_waddr_i), .clint_data_i(clint_data_i),
        .inst_valid_i(inst_valid_i),
        .clint_data_o(clint_data_o), .clint_csr_mtvec(clint_csr_mtvec),
        .clint_csr_mepc(clint_csr_mepc), .clint_csr_mstatus(clint_csr_mstatus),
        .clint_csr_mie(clint_csr_mie), .data_o(data_o)
    );

    wire [`REG_DATA_WIDTH-1:0] misa_expected = {
        `MISA_MXL,
        {(`REG_DATA_WIDTH-28){1'b0}},
        `MISA_Z_SUPPORT, `MISA_Y_SUPPORT, `MISA_X_SUPPORT, `MISA_W_SUPPORT,
        `MISA_V_SUPPORT, `MISA_U_SUPPORT, `MISA_T_SUPPORT, `MISA_S_SUPPORT,
        `MISA_R_SUPPORT, `MISA_Q_SUPPORT, `MISA_P_SUPPORT, `MISA_O_SUPPORT,
        `MISA_N_SUPPORT, `MISA_M_SUPPORT, `MISA_L_SUPPORT, `MISA_K_SUPPORT,
        `MISA_J_SUPPORT, `MISA_I_SUPPORT, `MISA_H_SUPPORT, `MISA_G_SUPPORT,
        `MISA_F_SUPPORT, `MISA_E_SUPPORT, `MISA_D_SUPPORT, `MISA_C_SUPPORT,
        `MISA_B_SUPPORT, `MISA_A_SUPPORT
    };

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);

        if (!rst_n) begin
            assert(clint_csr_mtvec == `ZeroWord);
            assert(clint_csr_mepc == `ZeroWord);
            assert(clint_csr_mstatus == `ZeroWord);
            assert(clint_csr_mie == `ZeroWord);
        end

        if (we_i && (waddr_i[11:0] == raddr_i[11:0]))
            assert(data_o == data_i);
        if (clint_we_i && (clint_waddr_i[11:0] == clint_raddr_i[11:0]))
            assert(clint_data_o == clint_data_i);

        if ((raddr_i[11:0] == `CSR_MVENDORID) &&
            !(we_i && (waddr_i[11:0] == raddr_i[11:0])))
            assert(data_o == `ZeroWord);
        if ((raddr_i[11:0] == `CSR_MHARTID) &&
            !(we_i && (waddr_i[11:0] == raddr_i[11:0])))
            assert(data_o == `ZeroWord);
        if ((raddr_i[11:0] == `CSR_MISA) &&
            !(we_i && (waddr_i[11:0] == raddr_i[11:0])))
            assert(data_o == misa_expected);

        if (f_past_valid && $past(rst_n)) begin
            if ($past(we_i && (waddr_i[11:0] == `CSR_MTVEC)) &&
                (raddr_i[11:0] == `CSR_MTVEC) &&
                !(we_i && (waddr_i[11:0] == `CSR_MTVEC))) begin
                assert(data_o == $past(data_i));
                assert(clint_csr_mtvec == $past(data_i));
            end

            if ($past(clint_we_i && (clint_waddr_i[11:0] == `CSR_MEPC) &&
                      !(we_i && (waddr_i[11:0] == `CSR_MEPC))) &&
                (clint_raddr_i[11:0] == `CSR_MEPC) &&
                !(clint_we_i && (clint_waddr_i[11:0] == `CSR_MEPC))) begin
                assert(clint_data_o == $past(clint_data_i));
                assert(clint_csr_mepc == $past(clint_data_i));
            end

            if ($past(we_i && (waddr_i[11:0] == `CSR_MSTATUS)) &&
                (raddr_i[11:0] == `CSR_MSTATUS) &&
                !(we_i && (waddr_i[11:0] == `CSR_MSTATUS))) begin
                assert(data_o == $past(data_i));
                assert(clint_csr_mstatus == $past(data_i));
            end

            if ($past(we_i && (waddr_i[11:0] == `CSR_MIE)) &&
                (raddr_i[11:0] == `CSR_MIE) &&
                !(we_i && (waddr_i[11:0] == `CSR_MIE))) begin
                assert(data_o == $past(data_i));
                assert(clint_csr_mie == $past(data_i));
            end
        end

        cover(we_i && (waddr_i[11:0] == raddr_i[11:0]) && (raddr_i[11:0] == `CSR_MTVEC));
        cover(clint_we_i && (clint_waddr_i[11:0] == clint_raddr_i[11:0]) &&
              (clint_raddr_i[11:0] == `CSR_MEPC));
        cover(f_past_valid && $past(we_i && (waddr_i[11:0] == `CSR_MSTATUS)) &&
              (raddr_i[11:0] == `CSR_MSTATUS));
    end
endmodule

`default_nettype wire
