`timescale 1ns/1ps
`include "defines.svh"

module axi_dual_coherency_cov_tb;
    localparam int ID_WIDTH = 2;
    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;

    logic clk;
    logic rst_n;
    logic [1:0][ID_WIDTH-1:0] s_awid;
    logic [1:0][ADDR_WIDTH-1:0] s_awaddr;
    logic [1:0][7:0] s_awlen;
    logic [1:0][2:0] s_awsize;
    logic [1:0][1:0] s_awburst;
    logic [1:0] s_awlock;
    logic [1:0][3:0] s_awcache;
    logic [1:0][2:0] s_awprot;
    logic [1:0][3:0] s_awqos;
    logic [1:0][`AMO_OP_WIDTH-1:0] s_awatop;
    logic [1:0] s_awvalid;
    wire [1:0] s_awready;
    logic [1:0][DATA_WIDTH-1:0] s_wdata;
    logic [1:0][DATA_WIDTH/8-1:0] s_wstrb;
    logic [1:0] s_wlast;
    logic [1:0] s_wvalid;
    wire [1:0] s_wready;
    wire [1:0][ID_WIDTH-1:0] s_bid;
    wire [1:0][1:0] s_bresp;
    wire [1:0] s_bvalid;
    logic [1:0] s_bready;
    logic [1:0][ID_WIDTH-1:0] s_arid;
    logic [1:0][ADDR_WIDTH-1:0] s_araddr;
    logic [1:0][7:0] s_arlen;
    logic [1:0][2:0] s_arsize;
    logic [1:0][1:0] s_arburst;
    logic [1:0] s_arlock;
    logic [1:0][3:0] s_arcache;
    logic [1:0][2:0] s_arprot;
    logic [1:0][3:0] s_arqos;
    logic [1:0][`AMO_OP_WIDTH-1:0] s_aratop;
    logic [1:0] s_arvalid;
    wire [1:0] s_arready;
    wire [1:0][ID_WIDTH-1:0] s_rid;
    wire [1:0][DATA_WIDTH-1:0] s_rdata;
    wire [1:0][1:0] s_rresp;
    wire [1:0] s_rlast;
    wire [1:0] s_rvalid;
    logic [1:0] s_rready;
    wire snoop_invalidate_valid;
    wire snoop_invalidate_owner;
    wire [ADDR_WIDTH-1:0] snoop_invalidate_addr;

    wire [ID_WIDTH-1:0] m_awid;
    wire [ADDR_WIDTH-1:0] m_awaddr;
    wire [7:0] m_awlen;
    wire [2:0] m_awsize;
    wire [1:0] m_awburst;
    wire m_awlock;
    wire [3:0] m_awcache;
    wire [2:0] m_awprot;
    wire [3:0] m_awqos;
    wire m_awvalid;
    logic m_awready;
    wire [DATA_WIDTH-1:0] m_wdata;
    wire [DATA_WIDTH/8-1:0] m_wstrb;
    wire m_wlast;
    wire m_wvalid;
    logic m_wready;
    logic [ID_WIDTH-1:0] m_bid;
    logic [1:0] m_bresp;
    logic m_bvalid;
    wire m_bready;
    wire [ID_WIDTH-1:0] m_arid;
    wire [ADDR_WIDTH-1:0] m_araddr;
    wire [7:0] m_arlen;
    wire [2:0] m_arsize;
    wire [1:0] m_arburst;
    wire m_arlock;
    wire [3:0] m_arcache;
    wire [2:0] m_arprot;
    wire [3:0] m_arqos;
    wire m_arvalid;
    logic m_arready;
    logic [ID_WIDTH-1:0] m_rid;
    logic [DATA_WIDTH-1:0] m_rdata;
    logic [1:0] m_rresp;
    logic m_rlast;
    logic m_rvalid;
    wire m_rready;

    int pass_count;
    int fail_count;
    int downstream_aw_count;
    int downstream_ar_count;

    axi_dual_coherency_manager #(
        .ID_WIDTH(ID_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AXI_AWID(s_awid), .S_AXI_AWADDR(s_awaddr),
        .S_AXI_AWLEN(s_awlen), .S_AXI_AWSIZE(s_awsize),
        .S_AXI_AWBURST(s_awburst), .S_AXI_AWLOCK(s_awlock),
        .S_AXI_AWCACHE(s_awcache), .S_AXI_AWPROT(s_awprot),
        .S_AXI_AWQOS(s_awqos), .S_AXI_AWATOP(s_awatop),
        .S_AXI_AWVALID(s_awvalid), .S_AXI_AWREADY(s_awready),
        .S_AXI_WDATA(s_wdata), .S_AXI_WSTRB(s_wstrb),
        .S_AXI_WLAST(s_wlast), .S_AXI_WVALID(s_wvalid),
        .S_AXI_WREADY(s_wready), .S_AXI_BID(s_bid),
        .S_AXI_BRESP(s_bresp), .S_AXI_BVALID(s_bvalid),
        .S_AXI_BREADY(s_bready), .S_AXI_ARID(s_arid),
        .S_AXI_ARADDR(s_araddr), .S_AXI_ARLEN(s_arlen),
        .S_AXI_ARSIZE(s_arsize), .S_AXI_ARBURST(s_arburst),
        .S_AXI_ARLOCK(s_arlock), .S_AXI_ARCACHE(s_arcache),
        .S_AXI_ARPROT(s_arprot), .S_AXI_ARQOS(s_arqos),
        .S_AXI_ARATOP(s_aratop), .S_AXI_ARVALID(s_arvalid),
        .S_AXI_ARREADY(s_arready), .S_AXI_RID(s_rid),
        .S_AXI_RDATA(s_rdata), .S_AXI_RRESP(s_rresp),
        .S_AXI_RLAST(s_rlast), .S_AXI_RVALID(s_rvalid),
        .S_AXI_RREADY(s_rready),
        .SNOOP_INVALIDATE_VALID(snoop_invalidate_valid),
        .SNOOP_INVALIDATE_OWNER(snoop_invalidate_owner),
        .SNOOP_INVALIDATE_ADDR(snoop_invalidate_addr),
        .M_AXI_AWID(m_awid),
        .M_AXI_AWADDR(m_awaddr), .M_AXI_AWLEN(m_awlen),
        .M_AXI_AWSIZE(m_awsize), .M_AXI_AWBURST(m_awburst),
        .M_AXI_AWLOCK(m_awlock), .M_AXI_AWCACHE(m_awcache),
        .M_AXI_AWPROT(m_awprot), .M_AXI_AWQOS(m_awqos),
        .M_AXI_AWVALID(m_awvalid), .M_AXI_AWREADY(m_awready),
        .M_AXI_WDATA(m_wdata), .M_AXI_WSTRB(m_wstrb),
        .M_AXI_WLAST(m_wlast), .M_AXI_WVALID(m_wvalid),
        .M_AXI_WREADY(m_wready), .M_AXI_BID(m_bid),
        .M_AXI_BRESP(m_bresp), .M_AXI_BVALID(m_bvalid),
        .M_AXI_BREADY(m_bready), .M_AXI_ARID(m_arid),
        .M_AXI_ARADDR(m_araddr), .M_AXI_ARLEN(m_arlen),
        .M_AXI_ARSIZE(m_arsize), .M_AXI_ARBURST(m_arburst),
        .M_AXI_ARLOCK(m_arlock), .M_AXI_ARCACHE(m_arcache),
        .M_AXI_ARPROT(m_arprot), .M_AXI_ARQOS(m_arqos),
        .M_AXI_ARVALID(m_arvalid), .M_AXI_ARREADY(m_arready),
        .M_AXI_RID(m_rid), .M_AXI_RDATA(m_rdata),
        .M_AXI_RRESP(m_rresp), .M_AXI_RLAST(m_rlast),
        .M_AXI_RVALID(m_rvalid), .M_AXI_RREADY(m_rready)
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rst_n && m_awvalid && m_awready) downstream_aw_count++;
        if (rst_n && m_arvalid && m_arready) downstream_ar_count++;
    end

    task automatic check_bit(input string label, input logic expected,
                             input logic actual);
        if (actual === expected) pass_count++;
        else begin
            fail_count++;
            $error("%s expected=%0b actual=%0b", label, expected, actual);
        end
    endtask

    task automatic check_id(input string label,
                            input logic [ID_WIDTH-1:0] expected,
                            input logic [ID_WIDTH-1:0] actual);
        if (actual === expected) pass_count++;
        else begin
            fail_count++;
            $error("%s expected=%0d actual=%0d", label, expected, actual);
        end
    endtask

    task automatic check_word(input string label,
                              input logic [31:0] expected,
                              input logic [31:0] actual);
        if (actual === expected) pass_count++;
        else begin
            fail_count++;
            $error("%s expected=%08x actual=%08x", label, expected, actual);
        end
    endtask

    task automatic clear_sources;
        s_awid = '0;
        s_awaddr = '0;
        s_awlen = '0;
        s_awsize = '{default: 3'd2};
        s_awburst = '{default: 2'b01};
        s_awlock = '0;
        s_awcache = '0;
        s_awprot = '0;
        s_awqos = '0;
        s_awatop = '0;
        s_awvalid = '0;
        s_wdata = '0;
        s_wstrb = '1;
        s_wlast = '1;
        s_wvalid = '0;
        s_bready = '1;
        s_arid = '0;
        s_araddr = '0;
        s_arlen = '0;
        s_arsize = '{default: 3'd2};
        s_arburst = '{default: 2'b01};
        s_arlock = '0;
        s_arcache = '0;
        s_arprot = '0;
        s_arqos = '0;
        s_aratop = '0;
        s_arvalid = '0;
        s_rready = '1;
    endtask

    task automatic issue_read(
        input int owner,
        input logic [ID_WIDTH-1:0] local_id,
        input logic [31:0] addr,
        input logic [`AMO_OP_WIDTH-1:0] atop,
        output logic [ID_WIDTH-1:0] slot
    );
        int cycles;
        begin
            @(negedge clk);
            s_arid[owner] = local_id;
            s_araddr[owner] = addr;
            s_aratop[owner] = atop;
            s_arlock[owner] = atop != `AMO_OP_NONE;
            s_arvalid[owner] = 1'b1;
            cycles = 0;
            while (s_arready[owner] !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 30) $fatal(1, "read request timeout owner=%0d", owner);
            end
            slot = m_arid;
            check_word("forwarded read address", addr, m_araddr);
            @(negedge clk);
            s_arvalid[owner] = 1'b0;
            s_aratop[owner] = `AMO_OP_NONE;
            s_arlock[owner] = 1'b0;
        end
    endtask

    task automatic return_read(
        input int owner,
        input logic [ID_WIDTH-1:0] slot,
        input logic [ID_WIDTH-1:0] local_id,
        input logic [31:0] data
    );
        begin
            @(negedge clk);
            m_rid = slot;
            m_rdata = data;
            m_rresp = 2'b00;
            m_rlast = 1'b1;
            m_rvalid = 1'b1;
            #1;
            check_bit("read response owner valid", 1'b1, s_rvalid[owner]);
            check_bit("read response other hidden", 1'b0, s_rvalid[1-owner]);
            check_id("restored read ID", local_id, s_rid[owner]);
            check_word("forwarded read data", data, s_rdata[owner]);
            @(posedge clk);
            check_bit("downstream read response accepted", 1'b1, m_rready);
            @(negedge clk);
            m_rvalid = 1'b0;
        end
    endtask

    task automatic issue_write(
        input int owner,
        input logic [ID_WIDTH-1:0] local_id,
        input logic [31:0] addr,
        input logic [31:0] data,
        input logic [`AMO_OP_WIDTH-1:0] atop,
        input logic expect_forward,
        output logic [ID_WIDTH-1:0] slot
    );
        int cycles;
        begin
            @(negedge clk);
            s_awid[owner] = local_id;
            s_awaddr[owner] = addr;
            s_awatop[owner] = atop;
            s_awlock[owner] = atop != `AMO_OP_NONE;
            s_awvalid[owner] = 1'b1;
            s_wdata[owner] = data;
            s_wvalid[owner] = 1'b1;
            cycles = 0;
            while (!((s_awready[owner] === 1'b1) &&
                     (s_wready[owner] === 1'b1))) begin
                @(posedge clk);
                if (++cycles > 30) $fatal(1, "write request timeout owner=%0d", owner);
            end
            slot = m_awid;
            check_bit("write forwarding policy", expect_forward, m_awvalid);
            check_bit("write data forwarding policy", expect_forward, m_wvalid);
            if (expect_forward) begin
                check_word("forwarded write address", addr, m_awaddr);
                check_word("forwarded write data", data, m_wdata);
                check_bit("write emits peer snoop", 1'b1,
                          snoop_invalidate_valid);
                check_bit("snoop preserves source owner", owner[0],
                          snoop_invalidate_owner);
                check_word("snoop preserves write address", addr,
                           snoop_invalidate_addr);
            end else begin
                check_bit("dropped write emits no snoop", 1'b0,
                          snoop_invalidate_valid);
            end
            @(negedge clk);
            s_awvalid[owner] = 1'b0;
            s_wvalid[owner] = 1'b0;
            s_awatop[owner] = `AMO_OP_NONE;
            s_awlock[owner] = 1'b0;
        end
    endtask

    task automatic test_back_to_back_writes;
        logic [ID_WIDTH-1:0] slot0, slot1;
        int aw_count_before;
        begin
            aw_count_before = downstream_aw_count;
            @(negedge clk);
            s_awid[0] = 2'd0;
            s_awaddr[0] = 32'h0000_0240;
            s_awvalid[0] = 1'b1;
            s_wdata[0] = 32'h1010_1010;
            s_wvalid[0] = 1'b1;
            #1;
            check_bit("first direct write ready", 1'b1,
                      s_awready[0] && s_wready[0]);
            check_bit("first direct write snoop owner", 1'b0,
                      snoop_invalidate_owner);
            slot0 = m_awid;
            @(posedge clk);
            @(negedge clk);
            s_awvalid[0] = 1'b0;
            s_wvalid[0] = 1'b0;
            s_awid[1] = 2'd3;
            s_awaddr[1] = 32'h0000_0250;
            s_awvalid[1] = 1'b1;
            s_wdata[1] = 32'h2020_2020;
            s_wvalid[1] = 1'b1;
            #1;
            check_bit("back-to-back direct write ready", 1'b1,
                      s_awready[1] && s_wready[1]);
            check_bit("back-to-back direct write snoop", 1'b1,
                      snoop_invalidate_valid);
            check_bit("back-to-back direct write owner", 1'b1,
                      snoop_invalidate_owner);
            slot1 = m_awid;
            @(posedge clk);
            #1;
            check_bit("two writes accepted in adjacent cycles", 1'b1,
                      downstream_aw_count == aw_count_before + 2);
            check_bit("back-to-back writes use distinct slots", 1'b1,
                      slot0 != slot1);
            @(negedge clk);
            s_awvalid[1] = 1'b0;
            s_wvalid[1] = 1'b0;
            return_write(1, slot1, 2'd3, 2'b00);
            return_write(0, slot0, 2'd0, 2'b00);
        end
    endtask

    task automatic return_write(
        input int owner,
        input logic [ID_WIDTH-1:0] slot,
        input logic [ID_WIDTH-1:0] local_id,
        input logic [1:0] expected_resp
    );
        begin
            @(negedge clk);
            m_bid = slot;
            m_bresp = 2'b00;
            m_bvalid = 1'b1;
            #1;
            check_bit("write response owner valid", 1'b1, s_bvalid[owner]);
            check_bit("write response other hidden", 1'b0, s_bvalid[1-owner]);
            check_id("restored write ID", local_id, s_bid[owner]);
            if (s_bresp[owner] === expected_resp) pass_count++;
            else begin
                fail_count++;
                $error("write response expected=%0b actual=%0b",
                       expected_resp, s_bresp[owner]);
            end
            @(posedge clk);
            check_bit("downstream write response accepted", 1'b1, m_bready);
            @(negedge clk);
            m_bvalid = 1'b0;
        end
    endtask

    task automatic expect_failed_sc(
        input int owner,
        input logic [ID_WIDTH-1:0] local_id,
        input int aw_count_before
    );
        int cycles;
        begin
            cycles = 0;
            while (s_bvalid[owner] !== 1'b1) begin
                @(negedge clk);
                if (++cycles > 30) $fatal(1, "failed SC response timeout");
            end
            check_id("failed SC restored ID", local_id, s_bid[owner]);
            if (s_bresp[owner] === 2'b00) pass_count++;
            else begin
                fail_count++;
                $error("failed SC must return OKAY actual=%0b", s_bresp[owner]);
            end
            if (downstream_aw_count == aw_count_before) pass_count++;
            else begin
                fail_count++;
                $error("failed SC reached downstream before=%0d after=%0d",
                       aw_count_before, downstream_aw_count);
            end
            @(posedge clk);
        end
    endtask

    task automatic test_outstanding_ids;
        logic [ID_WIDTH-1:0] rslot0, rslot1;
        logic [ID_WIDTH-1:0] wslot0, wslot1;
        begin
            @(negedge clk);
            s_arid[0] = 2'd2;
            s_arid[1] = 2'd2;
            s_araddr[0] = 32'h0000_0100;
            s_araddr[1] = 32'h0000_0200;
            s_arvalid = 2'b11;
            @(posedge clk);
            check_bit("simultaneous read grants hart0 first", 1'b1,
                      s_arready[0]);
            rslot0 = m_arid;
            @(negedge clk);
            s_arvalid[0] = 1'b0;
            @(posedge clk);
            check_bit("round robin grants hart1 next", 1'b1, s_arready[1]);
            rslot1 = m_arid;
            check_bit("outstanding read slots differ", 1'b1,
                      rslot0 != rslot1);
            @(negedge clk);
            s_arvalid = '0;
            return_read(1, rslot1, 2'd2, 32'h2222_2222);
            return_read(0, rslot0, 2'd2, 32'h1111_1111);

            issue_write(0, 2'd1, 32'h0000_0110, 32'haaaa_0000,
                        `AMO_OP_NONE, 1'b1, wslot0);
            issue_write(1, 2'd1, 32'h0000_0210, 32'hbbbb_0001,
                        `AMO_OP_NONE, 1'b1, wslot1);
            check_bit("outstanding write slots differ", 1'b1,
                      wslot0 != wslot1);
            return_write(1, wslot1, 2'd1, 2'b00);
            return_write(0, wslot0, 2'd1, 2'b00);
        end
    endtask

    task automatic test_lr_sc;
        logic [ID_WIDTH-1:0] slot;
        logic [ID_WIDTH-1:0] unused_slot;
        int before_failed_sc;
        begin
            issue_read(0, 2'd1, 32'h0000_0300, `AMO_OP_LR, slot);
            return_read(0, slot, 2'd1, 32'h1234_5678);
            issue_write(0, 2'd3, 32'h0000_0300, 32'h8765_4321,
                        `AMO_OP_SC, 1'b1, slot);
            return_write(0, slot, 2'd3, 2'b01);

            issue_read(0, 2'd0, 32'h0000_0340, `AMO_OP_LR, slot);
            return_read(0, slot, 2'd0, 32'h0000_0001);
            issue_write(1, 2'd2, 32'h0000_0340, 32'h0000_0002,
                        `AMO_OP_NONE, 1'b1, slot);
            return_write(1, slot, 2'd2, 2'b00);
            before_failed_sc = downstream_aw_count;
            issue_write(0, 2'd3, 32'h0000_0340, 32'h0000_0003,
                        `AMO_OP_SC, 1'b0, unused_slot);
            expect_failed_sc(0, 2'd3, before_failed_sc);
        end
    endtask

    task automatic test_amo_exclusion;
        logic [ID_WIDTH-1:0] read_slot;
        logic [ID_WIDTH-1:0] write_slot;
        logic [ID_WIDTH-1:0] hart1_slot;
        int cycles;
        begin
            issue_read(0, 2'd0, 32'h0000_0380, `AMO_OP_SWAP, read_slot);
            @(negedge clk);
            s_arid[1] = 2'd3;
            s_araddr[1] = 32'h0000_0400;
            s_arvalid[1] = 1'b1;
            repeat (2) begin
                @(posedge clk);
                check_bit("AMO blocks peer reads", 1'b0, s_arready[1]);
            end
            @(negedge clk);
            s_arvalid[1] = 1'b0;
            return_read(0, read_slot, 2'd0, 32'h1111_2222);
            issue_write(0, 2'd0, 32'h0000_0380, 32'h3333_4444,
                        `AMO_OP_SWAP, 1'b1, write_slot);

            @(negedge clk);
            s_arid[1] = 2'd3;
            s_araddr[1] = 32'h0000_0400;
            s_arvalid[1] = 1'b1;
            repeat (2) begin
                @(posedge clk);
                check_bit("AMO remains exclusive until B", 1'b0,
                          s_arready[1]);
            end
            return_write(0, write_slot, 2'd0, 2'b00);
            cycles = 0;
            while (s_arready[1] !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "peer did not resume after AMO B");
            end
            hart1_slot = m_arid;
            @(negedge clk);
            s_arvalid[1] = 1'b0;
            return_read(1, hart1_slot, 2'd3, 32'hcafe_f00d);
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        downstream_aw_count = 0;
        downstream_ar_count = 0;
        clear_sources();
        m_awready = 1'b1;
        m_wready = 1'b1;
        m_bid = '0;
        m_bresp = 2'b00;
        m_bvalid = 1'b0;
        m_arready = 1'b1;
        m_rid = '0;
        m_rdata = '0;
        m_rresp = 2'b00;
        m_rlast = 1'b1;
        m_rvalid = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        test_outstanding_ids();
        test_back_to_back_writes();
        test_lr_sc();
        test_amo_exclusion();

        if (downstream_ar_count >= 6) pass_count++;
        else begin
            fail_count++;
            $error("insufficient downstream read traffic count=%0d",
                   downstream_ar_count);
        end
        if (fail_count == 0) begin
            $display("COV_CASE_PASS module=axi_dual_coherency pass=%0d fail=0",
                     pass_count);
            $finish;
        end else begin
            $fatal(1,
                   "COV_CASE_FAIL module=axi_dual_coherency pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=axi_dual_coherency");
    end
endmodule
