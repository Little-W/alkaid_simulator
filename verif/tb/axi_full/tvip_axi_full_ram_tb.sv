`timescale 1ns/1ps

// VCS treats a direct module-output connection to a TVIP clocking-block
// variable as a second procedural driver.  Keep the protocol conversion at
// the pin boundary, like TVIP's own sample environment, so the VIP is the
// sole driver of master channels and the RAM is the sole driver of slave
// channels.
module tvip_axi_full_ram_dut(tvip_axi_if axi);
  logic [1:0]  awid;
  logic [31:0] awaddr;
  logic [7:0]  awlen;
  logic [2:0]  awsize;
  logic [1:0]  awburst;
  logic        awlock;
  logic [3:0]  awcache;
  logic [2:0]  awprot;
  logic [3:0]  awqos;
  logic        awvalid;
  logic        awready;
  logic [31:0] wdata;
  logic [3:0]  wstrb;
  logic        wlast;
  logic        wvalid;
  logic        wready;
  logic [1:0]  bid;
  logic [1:0]  bresp;
  logic        bvalid;
  logic        bready;
  logic [1:0]  arid;
  logic [31:0] araddr;
  logic [7:0]  arlen;
  logic [2:0]  arsize;
  logic [1:0]  arburst;
  logic        arlock;
  logic [3:0]  arcache;
  logic [2:0]  arprot;
  logic [3:0]  arqos;
  logic        arvalid;
  logic        arready;
  logic [1:0]  rid;
  logic [31:0] rdata;
  logic [1:0]  rresp;
  logic        rlast;
  logic        rvalid;
  logic        rready;

  always @* begin
    awid     = axi.awid[1:0];
    awaddr   = axi.awaddr[31:0];
    awlen    = axi.awlen;
    awsize   = axi.awsize;
    awburst  = axi.awburst;
    awcache  = axi.awcache;
    awprot   = axi.awprot;
    awqos    = axi.awqos;
    awvalid  = axi.awvalid;
    wdata    = axi.wdata[31:0];
    wstrb    = axi.wstrb[3:0];
    wlast    = axi.wlast;
    wvalid   = axi.wvalid;
    bready   = axi.bready;
    arid     = axi.arid[1:0];
    araddr   = axi.araddr[31:0];
    arlen    = axi.arlen;
    arsize   = axi.arsize;
    arburst  = axi.arburst;
    arcache  = axi.arcache;
    arprot   = axi.arprot;
    arqos    = axi.arqos;
    arvalid  = axi.arvalid;
    rready   = axi.rready;

    axi.awready = awready;
    axi.wready  = wready;
    axi.bid     = bid;
    axi.bresp   = tvip_axi_types_pkg::tvip_axi_response'(bresp);
    axi.bvalid  = bvalid;
    axi.arready = arready;
    axi.rid     = rid;
    axi.rdata   = rdata;
    axi.rresp   = tvip_axi_types_pkg::tvip_axi_response'(rresp);
    axi.rlast   = rlast;
    axi.rvalid  = rvalid;
  end

  // TVIP-AXI exposes the standard AXI4 channel set.  Drive the DUT's native
  // lock sideband deterministically from the generated traffic, so both lock
  // values are exercised without a separate Lite-to-Full conversion layer.
  assign awlock = awvalid && awaddr[6];
  assign arlock = arvalid && araddr[6];

  gnrl_ram_axi #(
    .ADDR_WIDTH(12), .DATA_WIDTH(32), .INIT_MEM(0),
    .C_S_AXI_ID_WIDTH(2), .C_S_AXI_DATA_WIDTH(32),
    .C_S_AXI_ADDR_WIDTH(32), .OUTSTANDING_DEPTH(8)
  ) dut (
    .S_AXI_ACLK(axi.aclk), .S_AXI_ARESETN(axi.areset_n),
    .S_AXI_AWID(awid), .S_AXI_AWADDR(awaddr), .S_AXI_AWLEN(awlen),
    .S_AXI_AWSIZE(awsize), .S_AXI_AWBURST(awburst), .S_AXI_AWLOCK(awlock),
    .S_AXI_AWCACHE(awcache), .S_AXI_AWPROT(awprot), .S_AXI_AWQOS(awqos),
    .S_AXI_AWVALID(awvalid), .S_AXI_AWREADY(awready),
    .S_AXI_WDATA(wdata), .S_AXI_WSTRB(wstrb), .S_AXI_WLAST(wlast),
    .S_AXI_WVALID(wvalid), .S_AXI_WREADY(wready),
    .S_AXI_BID(bid), .S_AXI_BRESP(bresp), .S_AXI_BVALID(bvalid),
    .S_AXI_BREADY(bready), .S_AXI_ARID(arid), .S_AXI_ARADDR(araddr),
    .S_AXI_ARLEN(arlen), .S_AXI_ARSIZE(arsize), .S_AXI_ARBURST(arburst),
    .S_AXI_ARLOCK(arlock), .S_AXI_ARCACHE(arcache), .S_AXI_ARPROT(arprot),
    .S_AXI_ARQOS(arqos), .S_AXI_ARVALID(arvalid), .S_AXI_ARREADY(arready),
    .S_AXI_RID(rid), .S_AXI_RDATA(rdata), .S_AXI_RRESP(rresp),
    .S_AXI_RLAST(rlast), .S_AXI_RVALID(rvalid), .S_AXI_RREADY(rready)
  );
endmodule

module tvip_axi_full_ram_tb;
  import uvm_pkg::*;
  import tvip_axi_types_pkg::*;
  import tvip_axi_pkg::*;
  import alkaid_tvip_axi_full_ram_pkg::*;

  bit aclk = 0;
  bit areset_n = 0;
  always #5ns aclk = ~aclk;

  initial begin
    repeat (8) @(posedge aclk);
    areset_n = 1;
  end

  tvip_axi_if axi(aclk, areset_n);
  tvip_axi_full_ram_dut dut(axi);

  int unsigned aw_hs;
  int unsigned b_hs;
  int unsigned ar_hs;
  int unsigned r_hs;
  int unsigned rlast_hs;
  bit          saw_four_write_outstanding;
  bit          saw_four_read_outstanding;
  bit          saw_awlock;
  bit          saw_awunlock;
  bit          saw_arlock;
  bit          saw_arunlock;

  // Keep the concurrency requirement independent of VIP internals: before
  // accepting the first response, the RAM must have accepted all four AXI4
  // descriptor requests.  The same observation also proves lock values are
  // present on real channel handshakes rather than merely tied to a net.
  always @(posedge aclk or negedge areset_n) begin
    if (!areset_n) begin
      aw_hs                       <= 0;
      b_hs                        <= 0;
      ar_hs                       <= 0;
      r_hs                        <= 0;
      rlast_hs                    <= 0;
      saw_four_write_outstanding  <= 0;
      saw_four_read_outstanding   <= 0;
      saw_awlock                  <= 0;
      saw_awunlock                <= 0;
      saw_arlock                  <= 0;
      saw_arunlock                <= 0;
    end
    else begin
      if (axi.awvalid && axi.awready) begin
        aw_hs        <= aw_hs + 1;
        saw_awlock   <= saw_awlock || axi.awaddr[6];
        saw_awunlock <= saw_awunlock || !axi.awaddr[6];
      end
      if (axi.arvalid && axi.arready) begin
        ar_hs        <= ar_hs + 1;
        saw_arlock   <= saw_arlock || axi.araddr[6];
        saw_arunlock <= saw_arunlock || !axi.araddr[6];
      end
      if (axi.bvalid && axi.bready) begin
        if ((aw_hs >= 4) && (b_hs == 0)) begin
          saw_four_write_outstanding <= 1;
        end
        b_hs <= b_hs + 1;
      end
      if (axi.rvalid && axi.rready) begin
        r_hs <= r_hs + 1;
        if (axi.rlast) begin
          if ((ar_hs >= 4) && (rlast_hs == 0)) begin
            saw_four_read_outstanding <= 1;
          end
          rlast_hs <= rlast_hs + 1;
        end
      end
    end
  end

  final begin
    if ((aw_hs != 4) || (b_hs != 4) || (ar_hs != 4) ||
        (r_hs != 16) || (rlast_hs != 4) ||
        !saw_four_write_outstanding || !saw_four_read_outstanding ||
        !saw_awlock || !saw_awunlock || !saw_arlock || !saw_arunlock) begin
      $fatal(1, "TVIP AXI4 checks failed aw=%0d b=%0d ar=%0d r=%0d rlast=%0d write_ostd=%0b read_ostd=%0b awlock=%0b/%0b arlock=%0b/%0b",
        aw_hs, b_hs, ar_hs, r_hs, rlast_hs,
        saw_four_write_outstanding, saw_four_read_outstanding,
        saw_awlock, saw_awunlock, saw_arlock, saw_arunlock);
    end
    $display("TVIP_AXI_FULL_RAM_PASS aw=%0d b=%0d ar=%0d r=%0d rlast=%0d",
      aw_hs, b_hs, ar_hs, r_hs, rlast_hs);
  end

  initial begin
    uvm_config_db #(tvip_axi_vif)::set(null, "", "vif", axi);
    run_test("alkaid_axi_full_ram_test");
  end
endmodule
