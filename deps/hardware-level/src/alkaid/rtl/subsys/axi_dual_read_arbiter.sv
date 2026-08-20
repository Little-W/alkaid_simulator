`timescale 1 ns / 1 ps

// Two-master AXI4 read-channel arbiter with downstream ID remapping.
//
// A downstream ID names a live table slot rather than either master's local
// epoch ID.  The response uses that slot to recover both the source hart and
// the original ID.  This permits both harts to keep requests outstanding even
// when they reuse the same local AXI IDs.
module axi_dual_read_arbiter #(
    parameter int ID_WIDTH = 2,
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32,
    parameter int SLOT_COUNT = (1 << ID_WIDTH)
) (
    input wire clk,
    input wire rst_n,

    input  wire [1:0][ID_WIDTH-1:0]   S_AXI_ARID,
    input  wire [1:0][ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [1:0][7:0]            S_AXI_ARLEN,
    input  wire [1:0][2:0]            S_AXI_ARSIZE,
    input  wire [1:0][1:0]            S_AXI_ARBURST,
    input  wire [1:0]                 S_AXI_ARLOCK,
    input  wire [1:0][3:0]            S_AXI_ARCACHE,
    input  wire [1:0][2:0]            S_AXI_ARPROT,
    input  wire [1:0][3:0]            S_AXI_ARQOS,
    input  wire [1:0]                 S_AXI_ARVALID,
    output wire [1:0]                 S_AXI_ARREADY,

    output wire [1:0][ID_WIDTH-1:0]   S_AXI_RID,
    output wire [1:0][DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0][1:0]            S_AXI_RRESP,
    output wire [1:0]                 S_AXI_RLAST,
    output wire [1:0]                 S_AXI_RVALID,
    input  wire [1:0]                 S_AXI_RREADY,

    output wire [ID_WIDTH-1:0]   M_AXI_ARID,
    output wire [ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [7:0]            M_AXI_ARLEN,
    output wire [2:0]            M_AXI_ARSIZE,
    output wire [1:0]            M_AXI_ARBURST,
    output wire                  M_AXI_ARLOCK,
    output wire [3:0]            M_AXI_ARCACHE,
    output wire [2:0]            M_AXI_ARPROT,
    output wire [3:0]            M_AXI_ARQOS,
    output wire                  M_AXI_ARVALID,
    input  wire                  M_AXI_ARREADY,

    input  wire [ID_WIDTH-1:0]   M_AXI_RID,
    input  wire [DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [1:0]            M_AXI_RRESP,
    input  wire                  M_AXI_RLAST,
    input  wire                  M_AXI_RVALID,
    output wire                  M_AXI_RREADY
);

    logic [SLOT_COUNT-1:0] slot_valid;
    logic [SLOT_COUNT-1:0] slot_owner;
    logic [ID_WIDTH-1:0] slot_original_id [0:SLOT_COUNT-1];
    logic last_grant;

    logic free_valid;
    logic [ID_WIDTH-1:0] free_slot;
    logic request_valid;
    logic request_owner;

    always_comb begin
        free_valid = 1'b0;
        free_slot = {ID_WIDTH{1'b0}};
        for (int slot = 0; slot < SLOT_COUNT; slot++) begin
            if (!free_valid && !slot_valid[slot]) begin
                free_valid = 1'b1;
                free_slot = ID_WIDTH'(slot);
            end
        end
    end

    always_comb begin
        request_valid = |S_AXI_ARVALID;
        unique case (S_AXI_ARVALID)
            2'b01: request_owner = 1'b0;
            2'b10: request_owner = 1'b1;
            2'b11: request_owner = ~last_grant;
            default: request_owner = 1'b0;
        endcase
    end

    assign M_AXI_ARID = free_slot;
    assign M_AXI_ARADDR = S_AXI_ARADDR[request_owner];
    assign M_AXI_ARLEN = S_AXI_ARLEN[request_owner];
    assign M_AXI_ARSIZE = S_AXI_ARSIZE[request_owner];
    assign M_AXI_ARBURST = S_AXI_ARBURST[request_owner];
    assign M_AXI_ARLOCK = S_AXI_ARLOCK[request_owner];
    assign M_AXI_ARCACHE = S_AXI_ARCACHE[request_owner];
    assign M_AXI_ARPROT = S_AXI_ARPROT[request_owner];
    assign M_AXI_ARQOS = S_AXI_ARQOS[request_owner];
    assign M_AXI_ARVALID = request_valid && free_valid;
    assign S_AXI_ARREADY[0] = M_AXI_ARREADY && M_AXI_ARVALID &&
                              !request_owner;
    assign S_AXI_ARREADY[1] = M_AXI_ARREADY && M_AXI_ARVALID &&
                              request_owner;

    wire response_known = slot_valid[M_AXI_RID];
    wire response_owner = slot_owner[M_AXI_RID];
    wire [ID_WIDTH-1:0] response_original_id =
        slot_original_id[M_AXI_RID];

    assign S_AXI_RID[0] = response_original_id;
    assign S_AXI_RID[1] = response_original_id;
    assign S_AXI_RDATA[0] = M_AXI_RDATA;
    assign S_AXI_RDATA[1] = M_AXI_RDATA;
    assign S_AXI_RRESP[0] = M_AXI_RRESP;
    assign S_AXI_RRESP[1] = M_AXI_RRESP;
    assign S_AXI_RLAST[0] = M_AXI_RLAST;
    assign S_AXI_RLAST[1] = M_AXI_RLAST;
    assign S_AXI_RVALID[0] = M_AXI_RVALID && response_known &&
                             !response_owner;
    assign S_AXI_RVALID[1] = M_AXI_RVALID && response_known &&
                             response_owner;
    assign M_AXI_RREADY = response_known &&
                          S_AXI_RREADY[response_owner];

    wire request_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    wire response_fire = M_AXI_RVALID && M_AXI_RREADY && M_AXI_RLAST;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slot_valid <= {SLOT_COUNT{1'b0}};
            slot_owner <= {SLOT_COUNT{1'b0}};
            last_grant <= 1'b1;
            for (int reset_slot = 0; reset_slot < SLOT_COUNT; reset_slot++) begin
                slot_original_id[reset_slot] <= {ID_WIDTH{1'b0}};
            end
        end else begin
            if (request_fire) begin
                slot_valid[free_slot] <= 1'b1;
                slot_owner[free_slot] <= request_owner;
                slot_original_id[free_slot] <= S_AXI_ARID[request_owner];
                last_grant <= request_owner;
            end
            if (response_fire && response_known) begin
                slot_valid[M_AXI_RID] <= 1'b0;
            end
        end
    end

    initial begin
        if ((ID_WIDTH < 1) || (SLOT_COUNT != (1 << ID_WIDTH))) begin
            $fatal(1, "AXI read arbiter requires one slot for every downstream ID");
        end
    end

endmodule
