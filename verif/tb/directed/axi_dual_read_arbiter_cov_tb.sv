`timescale 1ns/1ps

module axi_dual_read_arbiter_cov_tb;
    localparam int ID_WIDTH = 2;
    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;

    logic clk;
    logic rst_n;
    logic [1:0][ID_WIDTH-1:0] s_arid;
    logic [1:0][ADDR_WIDTH-1:0] s_araddr;
    logic [1:0][7:0] s_arlen;
    logic [1:0][2:0] s_arsize;
    logic [1:0][1:0] s_arburst;
    logic [1:0] s_arlock;
    logic [1:0][3:0] s_arcache;
    logic [1:0][2:0] s_arprot;
    logic [1:0][3:0] s_arqos;
    logic [1:0] s_arvalid;
    wire [1:0] s_arready;
    wire [1:0][ID_WIDTH-1:0] s_rid;
    wire [1:0][DATA_WIDTH-1:0] s_rdata;
    wire [1:0][1:0] s_rresp;
    wire [1:0] s_rlast;
    wire [1:0] s_rvalid;
    logic [1:0] s_rready;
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

    axi_dual_read_arbiter #(
        .ID_WIDTH(ID_WIDTH), .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .S_AXI_ARID(s_arid), .S_AXI_ARADDR(s_araddr),
        .S_AXI_ARLEN(s_arlen), .S_AXI_ARSIZE(s_arsize),
        .S_AXI_ARBURST(s_arburst), .S_AXI_ARLOCK(s_arlock),
        .S_AXI_ARCACHE(s_arcache), .S_AXI_ARPROT(s_arprot),
        .S_AXI_ARQOS(s_arqos), .S_AXI_ARVALID(s_arvalid),
        .S_AXI_ARREADY(s_arready), .S_AXI_RID(s_rid),
        .S_AXI_RDATA(s_rdata), .S_AXI_RRESP(s_rresp),
        .S_AXI_RLAST(s_rlast), .S_AXI_RVALID(s_rvalid),
        .S_AXI_RREADY(s_rready), .M_AXI_ARID(m_arid),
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

    task automatic issue_pair(
        input logic [ID_WIDTH-1:0] local_id,
        input logic [31:0] addr0,
        input logic [31:0] addr1,
        output logic [ID_WIDTH-1:0] slot0,
        output logic [ID_WIDTH-1:0] slot1
    );
        begin
            @(negedge clk);
            s_arid[0] = local_id;
            s_arid[1] = local_id;
            s_araddr[0] = addr0;
            s_araddr[1] = addr1;
            s_arvalid = 2'b11;
            @(posedge clk);
            check_bit("pair first grant hart0", 1'b1, s_arready[0]);
            check_word("pair first address", addr0, m_araddr);
            slot0 = m_arid;
            @(negedge clk);
            s_arvalid[0] = 1'b0;
            @(posedge clk);
            check_bit("pair second grant hart1", 1'b1, s_arready[1]);
            check_word("pair second address", addr1, m_araddr);
            slot1 = m_arid;
            check_bit("pair slots differ", 1'b1, slot0 != slot1);
            @(negedge clk);
            s_arvalid = '0;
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
            check_bit("response routed to owner", 1'b1, s_rvalid[owner]);
            check_bit("response hidden from peer", 1'b0, s_rvalid[1-owner]);
            check_id("response restores local ID", local_id, s_rid[owner]);
            check_word("response preserves data", data, s_rdata[owner]);
            @(posedge clk);
            check_bit("response backpressure path", 1'b1, m_rready);
            @(negedge clk);
            m_rvalid = 1'b0;
        end
    endtask

    logic [ID_WIDTH-1:0] slot00, slot01, slot10, slot11;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        s_arid = '0;
        s_araddr = '0;
        s_arlen = '0;
        s_arsize = '{default: 3'd2};
        s_arburst = '{default: 2'b01};
        s_arlock = '0;
        s_arcache = '0;
        s_arprot = '0;
        s_arqos = '0;
        s_arvalid = '0;
        s_rready = '1;
        m_arready = 1'b1;
        m_rid = '0;
        m_rdata = '0;
        m_rresp = 2'b00;
        m_rlast = 1'b1;
        m_rvalid = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        issue_pair(2'd0, 32'h0000_1000, 32'h0000_2000,
                   slot00, slot01);
        issue_pair(2'd1, 32'h0000_1010, 32'h0000_2010,
                   slot10, slot11);
        check_bit("four outstanding slots unique", 1'b1,
                  (slot00 != slot01) && (slot00 != slot10) &&
                  (slot00 != slot11) && (slot01 != slot10) &&
                  (slot01 != slot11) && (slot10 != slot11));

        return_read(1, slot11, 2'd1, 32'h2010_2010);
        return_read(1, slot01, 2'd0, 32'h2000_2000);
        return_read(0, slot10, 2'd1, 32'h1010_1010);
        return_read(0, slot00, 2'd0, 32'h1000_1000);

        if (fail_count == 0) begin
            $display("COV_CASE_PASS module=axi_dual_read_arbiter pass=%0d fail=0",
                     pass_count);
            $finish;
        end else begin
            $fatal(1,
                   "COV_CASE_FAIL module=axi_dual_read_arbiter pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
    end

    initial begin
        #50us;
        $fatal(1, "COV_CASE_TIMEOUT module=axi_dual_read_arbiter");
    end
endmodule
