`default_nettype none

`include "defines.svh"

module clint_swi_formal;
    reg S_AXI_ACLK;
    (* anyseq *) reg S_AXI_ARESETN;
    (* anyseq *) reg [`CLINT_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR;
    (* anyseq *) reg [2:0] S_AXI_AWPROT;
    (* anyseq *) reg S_AXI_AWVALID;
    wire S_AXI_AWREADY;
    (* anyseq *) reg [`CLINT_AXI_DATA_WIDTH-1:0] S_AXI_WDATA;
    (* anyseq *) reg [(`CLINT_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB;
    (* anyseq *) reg S_AXI_WVALID;
    wire S_AXI_WREADY;
    wire [1:0] S_AXI_BRESP;
    wire S_AXI_BVALID;
    (* anyseq *) reg S_AXI_BREADY;
    (* anyseq *) reg [`CLINT_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR;
    (* anyseq *) reg [2:0] S_AXI_ARPROT;
    (* anyseq *) reg S_AXI_ARVALID;
    wire S_AXI_ARREADY;
    wire [`CLINT_AXI_DATA_WIDTH-1:0] S_AXI_RDATA;
    wire [1:0] S_AXI_RRESP;
    wire S_AXI_RVALID;
    (* anyseq *) reg S_AXI_RREADY;
    wire timer_irq;
    wire soft_irq;

    clint_swi #(
        .C_S_AXI_DATA_WIDTH(`CLINT_AXI_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`CLINT_AXI_ADDR_WIDTH)
    ) dut (
        .S_AXI_ACLK(S_AXI_ACLK),
        .S_AXI_ARESETN(S_AXI_ARESETN),
        .S_AXI_AWADDR(S_AXI_AWADDR),
        .S_AXI_AWPROT(S_AXI_AWPROT),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),
        .S_AXI_WDATA(S_AXI_WDATA),
        .S_AXI_WSTRB(S_AXI_WSTRB),
        .S_AXI_WVALID(S_AXI_WVALID),
        .S_AXI_WREADY(S_AXI_WREADY),
        .S_AXI_BRESP(S_AXI_BRESP),
        .S_AXI_BVALID(S_AXI_BVALID),
        .S_AXI_BREADY(S_AXI_BREADY),
        .S_AXI_ARADDR(S_AXI_ARADDR),
        .S_AXI_ARPROT(S_AXI_ARPROT),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),
        .S_AXI_RDATA(S_AXI_RDATA),
        .S_AXI_RRESP(S_AXI_RRESP),
        .S_AXI_RVALID(S_AXI_RVALID),
        .S_AXI_RREADY(S_AXI_RREADY),
        .timer_irq(timer_irq),
        .soft_irq(soft_irq)
    );

    reg f_past_valid = 1'b0;
    reg [`CLINT_AXI_ADDR_WIDTH-1:0] model_awaddr;
    reg model_msip;

    wire [`CLINT_AXI_ADDR_WIDTH-1:0] effective_waddr =
        S_AXI_AWVALID ? S_AXI_AWADDR : model_awaddr;
    wire [31:0] wdata_word = S_AXI_WDATA[31:0];
    wire [3:0] wstrb_word = S_AXI_WSTRB[3:0];

    initial assume(!S_AXI_ARESETN);

    always_ff @(posedge S_AXI_ACLK) begin
        f_past_valid <= 1'b1;
        if (f_past_valid) begin
            assume(S_AXI_ARESETN);
        end

        if (!f_past_valid || !S_AXI_ARESETN) begin
            model_awaddr <= {`CLINT_AXI_ADDR_WIDTH{1'b0}};
            model_msip <= 1'b0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                model_awaddr <= S_AXI_AWADDR;
            end
            if (S_AXI_WVALID) begin
                unique case (effective_waddr)
                    `CLINT_MSIP_ADDR: begin
                        if (wstrb_word[0]) begin
                            model_msip <= wdata_word[0];
                        end
                    end
                    default: begin
                    end
                endcase
            end
        end

        if (f_past_valid) begin
            assert(S_AXI_BRESP == 2'b00);
            assert(S_AXI_RRESP == 2'b00);
            assert(soft_irq == model_msip);

            if (!$past(S_AXI_ARESETN)) begin
                assert(!S_AXI_AWREADY);
                assert(!S_AXI_WREADY);
                assert(!S_AXI_BVALID);
                assert(!S_AXI_ARREADY);
                assert(!S_AXI_RVALID);
                assert(!soft_irq);
                assert(!timer_irq);
            end

            if ($past(S_AXI_BVALID && !S_AXI_BREADY && S_AXI_ARESETN)) begin
                assert(S_AXI_BVALID);
            end
            if ($past(S_AXI_RVALID && !S_AXI_RREADY && S_AXI_ARESETN)) begin
                assert(S_AXI_RVALID);
                assert(!S_AXI_ARREADY);
            end
        end

        cover(f_past_valid && S_AXI_AWVALID && S_AXI_AWREADY &&
              S_AXI_WVALID && S_AXI_WREADY);
        cover(f_past_valid && S_AXI_BVALID && S_AXI_BREADY);
        cover(f_past_valid && S_AXI_ARVALID && S_AXI_ARREADY);
        cover(f_past_valid && S_AXI_RVALID && S_AXI_RREADY);
        cover(f_past_valid && soft_irq);
        cover(f_past_valid && timer_irq);
    end
endmodule

`default_nettype wire
