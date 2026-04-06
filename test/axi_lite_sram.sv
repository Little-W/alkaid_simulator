`timescale 1ns/1ps

module axi_lite_sram #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 32,
    parameter integer DEPTH_WORDS = 256
) (
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,

    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
    input  wire [                       2 : 0] S_AXI_AWPROT,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,

    input  wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,

    output reg  [                       1 : 0] S_AXI_BRESP,
    output reg                                 S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,

    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
    input  wire [                       2 : 0] S_AXI_ARPROT,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,

    output reg  [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
    output reg  [                       1 : 0] S_AXI_RRESP,
    output reg                                 S_AXI_RVALID,
    input  wire                                S_AXI_RREADY
);

    localparam integer STRB_WIDTH = C_S_AXI_DATA_WIDTH / 8;
    localparam integer ADDR_LSB = $clog2(STRB_WIDTH);

    reg [C_S_AXI_DATA_WIDTH-1:0] mem[0:DEPTH_WORDS-1];

    reg [C_S_AXI_ADDR_WIDTH-1:0] awaddr_lat;
    reg                          aw_seen;
    reg [C_S_AXI_DATA_WIDTH-1:0] wdata_lat;
    reg [STRB_WIDTH-1:0]         wstrb_lat;
    reg                          w_seen;

    reg [C_S_AXI_ADDR_WIDTH-1:0] araddr_lat;
    reg                          read_pending;

    integer i;
    integer idx;

    function automatic [C_S_AXI_DATA_WIDTH-1:0] apply_wstrb;
        input [C_S_AXI_DATA_WIDTH-1:0] old_data;
        input [C_S_AXI_DATA_WIDTH-1:0] new_data;
        input [STRB_WIDTH-1:0]         strb;
        integer b;
        begin
            apply_wstrb = old_data;
            for (b = 0; b < STRB_WIDTH; b = b + 1) begin
                if (strb[b]) begin
                    apply_wstrb[b*8 +: 8] = new_data[b*8 +: 8];
                end
            end
        end
    endfunction

    assign S_AXI_AWREADY = 1'b1;
    assign S_AXI_WREADY  = 1'b1;
    assign S_AXI_ARREADY = !S_AXI_RVALID && !read_pending;

    initial begin
        for (i = 0; i < DEPTH_WORDS; i = i + 1) begin
            mem[i] = '0;
        end
    end

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            awaddr_lat    <= '0;
            aw_seen       <= 1'b0;
            wdata_lat     <= '0;
            wstrb_lat     <= '0;
            w_seen        <= 1'b0;

            araddr_lat    <= '0;
            read_pending  <= 1'b0;

            S_AXI_BRESP   <= 2'b00;
            S_AXI_BVALID  <= 1'b0;
            S_AXI_RDATA   <= '0;
            S_AXI_RRESP   <= 2'b00;
            S_AXI_RVALID  <= 1'b0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                awaddr_lat <= S_AXI_AWADDR;
                aw_seen    <= 1'b1;
            end

            if (S_AXI_WVALID && S_AXI_WREADY) begin
                wdata_lat <= S_AXI_WDATA;
                wstrb_lat <= S_AXI_WSTRB;
                w_seen    <= 1'b1;
            end

            if (aw_seen && w_seen && !S_AXI_BVALID) begin
                idx = awaddr_lat[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] % DEPTH_WORDS;
                mem[idx] <= apply_wstrb(mem[idx], wdata_lat, wstrb_lat);

                S_AXI_BRESP <= 2'b00;
                S_AXI_BVALID <= 1'b1;
                aw_seen <= 1'b0;
                w_seen <= 1'b0;
            end else if (S_AXI_BVALID && S_AXI_BREADY) begin
                S_AXI_BVALID <= 1'b0;
            end

            if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                araddr_lat <= S_AXI_ARADDR;
                read_pending <= 1'b1;
            end

            if (read_pending && !S_AXI_RVALID) begin
                idx = araddr_lat[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] % DEPTH_WORDS;
                S_AXI_RDATA <= mem[idx];
                S_AXI_RRESP <= 2'b00;
                S_AXI_RVALID <= 1'b1;
                read_pending <= 1'b0;
            end else if (S_AXI_RVALID && S_AXI_RREADY) begin
                S_AXI_RVALID <= 1'b0;
            end
        end
    end

endmodule
