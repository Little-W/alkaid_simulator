`timescale 1 ns / 1 ps
`include "defines.svh"

// Two-master AXI4 data arbiter with a small coherent atomic extension.
//
// S_AXI_*ATOP carries the RISC-V A-operation code alongside the standard AXI
// channels.  A zero code is a normal access, LR and SC use their architectural
// codes, and the remaining values identify AMO read-modify-write sequences.
// The extension is consumed here; downstream remains native AXI4-Full.
//
// The manager provides:
//   * downstream ID remapping for outstanding requests from both harts;
//   * one reservation monitor per hart, invalidated by every matching write;
//   * EXOKAY on successful SC and a synthetic OKAY response on failed SC;
//   * global exclusion from an AMO read until its matching write response.
module axi_dual_coherency_manager #(
    parameter int ID_WIDTH = 2,
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32,
    parameter int SLOT_COUNT = (1 << ID_WIDTH)
) (
    input wire clk,
    input wire rst_n,

    input  wire [1:0][ID_WIDTH-1:0]   S_AXI_AWID,
    input  wire [1:0][ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [1:0][7:0]            S_AXI_AWLEN,
    input  wire [1:0][2:0]            S_AXI_AWSIZE,
    input  wire [1:0][1:0]            S_AXI_AWBURST,
    input  wire [1:0]                 S_AXI_AWLOCK,
    input  wire [1:0][3:0]            S_AXI_AWCACHE,
    input  wire [1:0][2:0]            S_AXI_AWPROT,
    input  wire [1:0][3:0]            S_AXI_AWQOS,
    input  wire [1:0][`AMO_OP_WIDTH-1:0] S_AXI_AWATOP,
    input  wire [1:0]                 S_AXI_AWVALID,
    output wire [1:0]                 S_AXI_AWREADY,
    input  wire [1:0][DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [1:0][(DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire [1:0]                 S_AXI_WLAST,
    input  wire [1:0]                 S_AXI_WVALID,
    output wire [1:0]                 S_AXI_WREADY,
    output wire [1:0][ID_WIDTH-1:0]   S_AXI_BID,
    output wire [1:0][1:0]            S_AXI_BRESP,
    output wire [1:0]                 S_AXI_BVALID,
    input  wire [1:0]                 S_AXI_BREADY,

    input  wire [1:0][ID_WIDTH-1:0]   S_AXI_ARID,
    input  wire [1:0][ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [1:0][7:0]            S_AXI_ARLEN,
    input  wire [1:0][2:0]            S_AXI_ARSIZE,
    input  wire [1:0][1:0]            S_AXI_ARBURST,
    input  wire [1:0]                 S_AXI_ARLOCK,
    input  wire [1:0][3:0]            S_AXI_ARCACHE,
    input  wire [1:0][2:0]            S_AXI_ARPROT,
    input  wire [1:0][3:0]            S_AXI_ARQOS,
    input  wire [1:0][`AMO_OP_WIDTH-1:0] S_AXI_ARATOP,
    input  wire [1:0]                 S_AXI_ARVALID,
    output wire [1:0]                 S_AXI_ARREADY,
    output wire [1:0][ID_WIDTH-1:0]   S_AXI_RID,
    output wire [1:0][DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0][1:0]            S_AXI_RRESP,
    output wire [1:0]                 S_AXI_RLAST,
    output wire [1:0]                 S_AXI_RVALID,
    input  wire [1:0]                 S_AXI_RREADY,

    output wire                        SNOOP_INVALIDATE_VALID,
    output wire                        SNOOP_INVALIDATE_OWNER,
    output wire [ADDR_WIDTH-1:0]       SNOOP_INVALIDATE_ADDR,

    output wire [ID_WIDTH-1:0]   M_AXI_AWID,
    output wire [ADDR_WIDTH-1:0] M_AXI_AWADDR,
    output wire [7:0]            M_AXI_AWLEN,
    output wire [2:0]            M_AXI_AWSIZE,
    output wire [1:0]            M_AXI_AWBURST,
    output wire                  M_AXI_AWLOCK,
    output wire [3:0]            M_AXI_AWCACHE,
    output wire [2:0]            M_AXI_AWPROT,
    output wire [3:0]            M_AXI_AWQOS,
    output wire                  M_AXI_AWVALID,
    input  wire                  M_AXI_AWREADY,
    output wire [DATA_WIDTH-1:0] M_AXI_WDATA,
    output wire [(DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                  M_AXI_WLAST,
    output wire                  M_AXI_WVALID,
    input  wire                  M_AXI_WREADY,
    input  wire [ID_WIDTH-1:0]   M_AXI_BID,
    input  wire [1:0]            M_AXI_BRESP,
    input  wire                  M_AXI_BVALID,
    output wire                  M_AXI_BREADY,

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

    // Read response remap table.
    logic [SLOT_COUNT-1:0] rslot_valid;
    logic [SLOT_COUNT-1:0] rslot_owner;
    logic [ID_WIDTH-1:0] rslot_original_id [0:SLOT_COUNT-1];
    logic read_last_grant;
    logic read_free_valid;
    logic [ID_WIDTH-1:0] read_free_slot;
    logic read_request_valid;
    logic read_request_owner;

    // Write response remap table.
    logic [SLOT_COUNT-1:0] wslot_valid;
    logic [SLOT_COUNT-1:0] wslot_owner;
    logic [SLOT_COUNT-1:0] wslot_exclusive;
    logic [SLOT_COUNT-1:0] wslot_amo;
    logic [ID_WIDTH-1:0] wslot_original_id [0:SLOT_COUNT-1];
    logic [ADDR_WIDTH-1:3] wslot_start_granule [0:SLOT_COUNT-1];
    logic [ADDR_WIDTH-1:3] wslot_end_granule [0:SLOT_COUNT-1];
    logic write_last_grant;
    logic write_free_valid;
    logic [ID_WIDTH-1:0] write_free_slot;

    // Reservation granules are conservatively eight bytes so LR.W/SC.W and
    // LR.D/SC.D share one comparison rule in RV32 and RV64 configurations.
    logic [1:0] reservation_valid;
    logic [ADDR_WIDTH-1:3] reservation_granule [0:1];

    logic amo_active;
    logic amo_owner;
    logic [ADDR_WIDTH-1:3] amo_granule;

    logic write_active;
    logic write_owner;
    logic [ID_WIDTH-1:0] write_slot;
    logic [ID_WIDTH-1:0] write_original_id;
    logic write_is_sc;
    logic write_sc_success;
    logic write_is_amo;
    logic write_drop;
    logic write_aw_done;
    logic write_w_done;

    logic fake_bvalid;
    logic fake_bowner;
    logic [ID_WIDTH-1:0] fake_bid;

    function automatic [ADDR_WIDTH-1:3] burst_end_granule(
        input logic [ADDR_WIDTH-1:0] addr,
        input logic [7:0] len,
        input logic [2:0] size
    );
        logic [ADDR_WIDTH:0] byte_count;
        logic [ADDR_WIDTH:0] last_addr;
        begin
            byte_count = ({{(ADDR_WIDTH-8){1'b0}}, 1'b0, len} + 1'b1)
                         << size;
            last_addr = {1'b0, addr} + byte_count - 1'b1;
            burst_end_granule = last_addr[ADDR_WIDTH-1:3];
        end
    endfunction

    always_comb begin
        read_free_valid = 1'b0;
        read_free_slot = {ID_WIDTH{1'b0}};
        write_free_valid = 1'b0;
        write_free_slot = {ID_WIDTH{1'b0}};
        for (int free_index = 0; free_index < SLOT_COUNT; free_index++) begin
            if (!read_free_valid && !rslot_valid[free_index]) begin
                read_free_valid = 1'b1;
                read_free_slot = ID_WIDTH'(free_index);
            end
            if (!write_free_valid && !wslot_valid[free_index]) begin
                write_free_valid = 1'b1;
                write_free_slot = ID_WIDTH'(free_index);
            end
        end
    end

    wire write_transactions_pending = |wslot_valid;
    wire write_issue_pending = write_active || fake_bvalid ||
                               (|S_AXI_AWVALID);

    logic [1:0] readable_request;
    always_comb begin
        for (int read_hart = 0; read_hart < 2; read_hart++) begin
            logic [ADDR_WIDTH-1:3] read_start;
            logic [ADDR_WIDTH-1:3] read_end;
            logic read_write_conflict;

            read_start = S_AXI_ARADDR[read_hart][ADDR_WIDTH-1:3];
            read_end = burst_end_granule(S_AXI_ARADDR[read_hart],
                                         S_AXI_ARLEN[read_hart],
                                         S_AXI_ARSIZE[read_hart]);
            read_write_conflict = 1'b0;
            for (int source_hart = 0; source_hart < 2; source_hart++) begin
                logic [ADDR_WIDTH-1:3] source_start;
                logic [ADDR_WIDTH-1:3] source_end;

                source_start =
                    S_AXI_AWADDR[source_hart][ADDR_WIDTH-1:3];
                source_end = burst_end_granule(
                    S_AXI_AWADDR[source_hart], S_AXI_AWLEN[source_hart],
                    S_AXI_AWSIZE[source_hart]);
                if (S_AXI_AWVALID[source_hart] &&
                    (read_start <= source_end) &&
                    (source_start <= read_end)) begin
                    read_write_conflict = 1'b1;
                end
            end
            for (int conflict_slot = 0; conflict_slot < SLOT_COUNT;
                 conflict_slot++) begin
                if (wslot_valid[conflict_slot] &&
                    (read_start <= wslot_end_granule[conflict_slot]) &&
                    (wslot_start_granule[conflict_slot] <= read_end)) begin
                    read_write_conflict = 1'b1;
                end
            end
            readable_request[read_hart] = S_AXI_ARVALID[read_hart] &&
                (!amo_active || (amo_owner == read_hart[0])) &&
                !read_write_conflict;
            if (S_AXI_ARATOP[read_hart] >= `AMO_OP_SWAP) begin
                readable_request[read_hart] = readable_request[read_hart] &&
                    !amo_active && !write_transactions_pending &&
                    !write_issue_pending;
            end
            if (S_AXI_ARATOP[read_hart] == `AMO_OP_LR) begin
                readable_request[read_hart] = readable_request[read_hart] &&
                    !write_active && !write_transactions_pending &&
                    !write_issue_pending;
            end
        end
    end

    always_comb begin
        read_request_valid = |readable_request;
        unique case (readable_request)
            2'b01: read_request_owner = 1'b0;
            2'b10: read_request_owner = 1'b1;
            2'b11: read_request_owner = ~read_last_grant;
            default: read_request_owner = 1'b0;
        endcase
    end

    assign M_AXI_ARID = read_free_slot;
    assign M_AXI_ARADDR = S_AXI_ARADDR[read_request_owner];
    assign M_AXI_ARLEN = S_AXI_ARLEN[read_request_owner];
    assign M_AXI_ARSIZE = S_AXI_ARSIZE[read_request_owner];
    assign M_AXI_ARBURST = S_AXI_ARBURST[read_request_owner];
    assign M_AXI_ARLOCK = S_AXI_ARLOCK[read_request_owner];
    assign M_AXI_ARCACHE = S_AXI_ARCACHE[read_request_owner];
    assign M_AXI_ARPROT = S_AXI_ARPROT[read_request_owner];
    assign M_AXI_ARQOS = S_AXI_ARQOS[read_request_owner];
    assign M_AXI_ARVALID = read_request_valid && read_free_valid;
    assign S_AXI_ARREADY[0] = M_AXI_ARREADY && M_AXI_ARVALID &&
                              !read_request_owner;
    assign S_AXI_ARREADY[1] = M_AXI_ARREADY && M_AXI_ARVALID &&
                              read_request_owner;

    wire read_response_known = rslot_valid[M_AXI_RID];
    wire read_response_owner = rslot_owner[M_AXI_RID];
    wire [ID_WIDTH-1:0] read_response_original_id =
        rslot_original_id[M_AXI_RID];
    assign S_AXI_RID[0] = read_response_original_id;
    assign S_AXI_RID[1] = read_response_original_id;
    assign S_AXI_RDATA[0] = M_AXI_RDATA;
    assign S_AXI_RDATA[1] = M_AXI_RDATA;
    assign S_AXI_RRESP[0] = M_AXI_RRESP;
    assign S_AXI_RRESP[1] = M_AXI_RRESP;
    assign S_AXI_RLAST[0] = M_AXI_RLAST;
    assign S_AXI_RLAST[1] = M_AXI_RLAST;
    assign S_AXI_RVALID[0] = M_AXI_RVALID && read_response_known &&
                             !read_response_owner;
    assign S_AXI_RVALID[1] = M_AXI_RVALID && read_response_known &&
                             read_response_owner;
    assign M_AXI_RREADY = read_response_known &&
                          S_AXI_RREADY[read_response_owner];

    wire read_request_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    wire read_response_fire = M_AXI_RVALID && M_AXI_RREADY && M_AXI_RLAST;

    logic writable_request_valid;
    logic writable_request_owner;
    logic [1:0] writable_request;
    always_comb begin
        for (int write_hart = 0; write_hart < 2; write_hart++) begin
            writable_request[write_hart] = S_AXI_AWVALID[write_hart] &&
                (!amo_active || (amo_owner == write_hart[0]));
            if (S_AXI_AWATOP[write_hart] >= `AMO_OP_SWAP) begin
                writable_request[write_hart] =
                    writable_request[write_hart] && amo_active &&
                    (amo_owner == write_hart[0]) &&
                    (amo_granule ==
                     S_AXI_AWADDR[write_hart][ADDR_WIDTH-1:3]);
            end
        end
        writable_request_valid = |writable_request;
        unique case (writable_request)
            2'b01: writable_request_owner = 1'b0;
            2'b10: writable_request_owner = 1'b1;
            2'b11: writable_request_owner = ~write_last_grant;
            default: writable_request_owner = 1'b0;
        endcase
    end

    wire selected_is_sc =
        S_AXI_AWATOP[writable_request_owner] == `AMO_OP_SC;
    wire selected_sc_success =
        reservation_valid[writable_request_owner] &&
        (reservation_granule[writable_request_owner] ==
         S_AXI_AWADDR[writable_request_owner][ADDR_WIDTH-1:3]);
    wire select_write = !write_active && !fake_bvalid &&
                        writable_request_valid && write_free_valid;

    // An idle manager can issue the selected request immediately.  If AW and W
    // do not complete together, the registered state below retains the owner,
    // slot and completed-channel mask until the remaining channel arrives.
    // This removes the otherwise mandatory arbitration bubble between writes.
    wire issue_write = write_active || select_write;
    wire issue_owner = write_active ? write_owner : writable_request_owner;
    wire [ID_WIDTH-1:0] issue_slot = write_active ? write_slot :
                                                  write_free_slot;
    wire [ID_WIDTH-1:0] issue_original_id = write_active ?
        write_original_id : S_AXI_AWID[writable_request_owner];
    wire issue_is_sc = write_active ? write_is_sc : selected_is_sc;
    wire issue_sc_success = write_active ? write_sc_success :
                                          selected_sc_success;
    wire issue_is_amo = write_active ? write_is_amo :
        (S_AXI_AWATOP[writable_request_owner] >= `AMO_OP_SWAP);
    wire issue_drop = write_active ? write_drop :
        (selected_is_sc && !selected_sc_success);
    wire issue_aw_done = write_active && write_aw_done;
    wire issue_w_done = write_active && write_w_done;

    assign M_AXI_AWID = issue_slot;
    assign M_AXI_AWADDR = S_AXI_AWADDR[issue_owner];
    assign M_AXI_AWLEN = S_AXI_AWLEN[issue_owner];
    assign M_AXI_AWSIZE = S_AXI_AWSIZE[issue_owner];
    assign M_AXI_AWBURST = S_AXI_AWBURST[issue_owner];
    assign M_AXI_AWLOCK = S_AXI_AWLOCK[issue_owner];
    assign M_AXI_AWCACHE = S_AXI_AWCACHE[issue_owner];
    assign M_AXI_AWPROT = S_AXI_AWPROT[issue_owner];
    assign M_AXI_AWQOS = S_AXI_AWQOS[issue_owner];
    assign M_AXI_AWVALID = issue_write && !issue_drop && !issue_aw_done &&
                           S_AXI_AWVALID[issue_owner];
    assign M_AXI_WDATA = S_AXI_WDATA[issue_owner];
    assign M_AXI_WSTRB = S_AXI_WSTRB[issue_owner];
    assign M_AXI_WLAST = S_AXI_WLAST[issue_owner];
    assign M_AXI_WVALID = issue_write && !issue_drop && !issue_w_done &&
                          S_AXI_WVALID[issue_owner];

    assign S_AXI_AWREADY[0] = issue_write && !issue_owner && !issue_aw_done &&
                              (issue_drop || M_AXI_AWREADY);
    assign S_AXI_AWREADY[1] = issue_write && issue_owner && !issue_aw_done &&
                              (issue_drop || M_AXI_AWREADY);
    assign S_AXI_WREADY[0] = issue_write && !issue_owner && !issue_w_done &&
                             (issue_drop || M_AXI_WREADY);
    assign S_AXI_WREADY[1] = issue_write && issue_owner && !issue_w_done &&
                             (issue_drop || M_AXI_WREADY);

    wire source_aw_fire = |(S_AXI_AWVALID & S_AXI_AWREADY);
    wire source_w_fire = |(S_AXI_WVALID & S_AXI_WREADY);
    wire downstream_aw_fire = M_AXI_AWVALID && M_AXI_AWREADY;
    assign SNOOP_INVALIDATE_VALID = downstream_aw_fire;
    assign SNOOP_INVALIDATE_OWNER = issue_owner;
    assign SNOOP_INVALIDATE_ADDR = M_AXI_AWADDR;

    wire write_response_known = wslot_valid[M_AXI_BID];
    wire write_response_owner = wslot_owner[M_AXI_BID];
    wire [ID_WIDTH-1:0] write_response_original_id =
        wslot_original_id[M_AXI_BID];
    wire [1:0] write_response_code = wslot_exclusive[M_AXI_BID] ?
                                     2'b01 : M_AXI_BRESP;

    assign S_AXI_BID[0] = fake_bvalid ? fake_bid : write_response_original_id;
    assign S_AXI_BID[1] = fake_bvalid ? fake_bid : write_response_original_id;
    assign S_AXI_BRESP[0] = fake_bvalid ? 2'b00 : write_response_code;
    assign S_AXI_BRESP[1] = fake_bvalid ? 2'b00 : write_response_code;
    assign S_AXI_BVALID[0] = fake_bvalid ? !fake_bowner :
                             (M_AXI_BVALID && write_response_known &&
                              !write_response_owner);
    assign S_AXI_BVALID[1] = fake_bvalid ? fake_bowner :
                             (M_AXI_BVALID && write_response_known &&
                              write_response_owner);
    assign M_AXI_BREADY = !fake_bvalid && write_response_known &&
                          S_AXI_BREADY[write_response_owner];

    wire fake_b_fire = fake_bvalid && S_AXI_BREADY[fake_bowner];
    wire downstream_b_fire = M_AXI_BVALID && M_AXI_BREADY;
    wire write_channels_done =
        (write_aw_done || source_aw_fire) &&
        (write_w_done || source_w_fire);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rslot_valid <= {SLOT_COUNT{1'b0}};
            rslot_owner <= {SLOT_COUNT{1'b0}};
            wslot_valid <= {SLOT_COUNT{1'b0}};
            wslot_owner <= {SLOT_COUNT{1'b0}};
            wslot_exclusive <= {SLOT_COUNT{1'b0}};
            wslot_amo <= {SLOT_COUNT{1'b0}};
            read_last_grant <= 1'b1;
            write_last_grant <= 1'b1;
            reservation_valid <= 2'b00;
            amo_active <= 1'b0;
            amo_owner <= 1'b0;
            amo_granule <= {(ADDR_WIDTH-3){1'b0}};
            write_active <= 1'b0;
            write_owner <= 1'b0;
            write_slot <= {ID_WIDTH{1'b0}};
            write_original_id <= {ID_WIDTH{1'b0}};
            write_is_sc <= 1'b0;
            write_sc_success <= 1'b0;
            write_is_amo <= 1'b0;
            write_drop <= 1'b0;
            write_aw_done <= 1'b0;
            write_w_done <= 1'b0;
            fake_bvalid <= 1'b0;
            fake_bowner <= 1'b0;
            fake_bid <= {ID_WIDTH{1'b0}};
            for (int reset_slot = 0; reset_slot < SLOT_COUNT; reset_slot++) begin
                rslot_original_id[reset_slot] <= {ID_WIDTH{1'b0}};
                wslot_original_id[reset_slot] <= {ID_WIDTH{1'b0}};
                wslot_start_granule[reset_slot] <= '0;
                wslot_end_granule[reset_slot] <= '0;
            end
            for (int reset_hart = 0; reset_hart < 2; reset_hart++) begin
                reservation_granule[reset_hart] <= {(ADDR_WIDTH-3){1'b0}};
            end
        end else begin
            if (read_request_fire) begin
                rslot_valid[read_free_slot] <= 1'b1;
                rslot_owner[read_free_slot] <= read_request_owner;
                rslot_original_id[read_free_slot] <=
                    S_AXI_ARID[read_request_owner];
                read_last_grant <= read_request_owner;
                if (S_AXI_ARATOP[read_request_owner] == `AMO_OP_LR) begin
                    reservation_valid[read_request_owner] <= 1'b1;
                    reservation_granule[read_request_owner] <=
                        S_AXI_ARADDR[read_request_owner][ADDR_WIDTH-1:3];
                end
                if (S_AXI_ARATOP[read_request_owner] >= `AMO_OP_SWAP) begin
                    amo_active <= 1'b1;
                    amo_owner <= read_request_owner;
                    amo_granule <=
                        S_AXI_ARADDR[read_request_owner][ADDR_WIDTH-1:3];
                end
            end
            if (read_response_fire && read_response_known) begin
                rslot_valid[M_AXI_RID] <= 1'b0;
            end

            if (select_write) begin
                write_owner <= writable_request_owner;
                write_slot <= write_free_slot;
                write_original_id <= S_AXI_AWID[writable_request_owner];
                write_is_sc <= selected_is_sc;
                write_sc_success <= selected_sc_success;
                write_is_amo <=
                    S_AXI_AWATOP[writable_request_owner] >= `AMO_OP_SWAP;
                write_drop <= selected_is_sc && !selected_sc_success;
                write_aw_done <= source_aw_fire;
                write_w_done <= source_w_fire;
                write_last_grant <= writable_request_owner;
                if (selected_is_sc) begin
                    reservation_valid[writable_request_owner] <= 1'b0;
                end
                if (source_aw_fire && source_w_fire) begin
                    write_active <= 1'b0;
                    write_aw_done <= 1'b0;
                    write_w_done <= 1'b0;
                    if (selected_is_sc && !selected_sc_success) begin
                        fake_bvalid <= 1'b1;
                        fake_bowner <= writable_request_owner;
                        fake_bid <= S_AXI_AWID[writable_request_owner];
                    end
                end else begin
                    write_active <= 1'b1;
                end
            end else if (write_active) begin
                if (source_aw_fire) begin
                    write_aw_done <= 1'b1;
                end
                if (source_w_fire) begin
                    write_w_done <= 1'b1;
                end
                if (write_channels_done) begin
                    write_active <= 1'b0;
                    write_aw_done <= 1'b0;
                    write_w_done <= 1'b0;
                    if (write_drop) begin
                        fake_bvalid <= 1'b1;
                        fake_bowner <= write_owner;
                        fake_bid <= write_original_id;
                    end
                end
            end

            if (downstream_aw_fire) begin
                wslot_valid[issue_slot] <= 1'b1;
                wslot_owner[issue_slot] <= issue_owner;
                wslot_original_id[issue_slot] <= issue_original_id;
                wslot_exclusive[issue_slot] <=
                    issue_is_sc && issue_sc_success;
                wslot_amo[issue_slot] <= issue_is_amo;
                wslot_start_granule[issue_slot] <=
                    M_AXI_AWADDR[ADDR_WIDTH-1:3];
                wslot_end_granule[issue_slot] <= burst_end_granule(
                    M_AXI_AWADDR, M_AXI_AWLEN, M_AXI_AWSIZE);
                for (int invalidate_hart = 0;
                     invalidate_hart < 2; invalidate_hart++) begin
                    if (reservation_valid[invalidate_hart] &&
                        (reservation_granule[invalidate_hart] ==
                         M_AXI_AWADDR[ADDR_WIDTH-1:3])) begin
                        reservation_valid[invalidate_hart] <= 1'b0;
                    end
                end
            end

            if (fake_b_fire) begin
                fake_bvalid <= 1'b0;
            end
            if (downstream_b_fire && write_response_known) begin
                wslot_valid[M_AXI_BID] <= 1'b0;
                if (wslot_amo[M_AXI_BID]) begin
                    amo_active <= 1'b0;
                end
            end
        end
    end

    initial begin
        if ((ID_WIDTH < 1) || (ADDR_WIDTH < 4) ||
            (SLOT_COUNT != (1 << ID_WIDTH))) begin
            $fatal(1, "invalid AXI coherency manager parameters");
        end
    end

endmodule
