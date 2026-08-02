/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

// Optional, write-through DTCM cache for an AXI-Lite master ingress.  It is
// deliberately outside the core and only caches the configured DTCM window;
// every other address remains a protocol-preserving AXI-Lite pass-through.
//
// Reads are single-outstanding while the cache is enabled.  Hits complete from
// a registered response; misses return through the same response register and
// fill only after a successful downstream response.  Writes keep AXI-Lite AW
// and W independent, are always write-through, and update a cache line only
// after the matching B response.  Read/write serialization is intentional: it
// makes load/store ordering deterministic without a wide same-cycle cache
// bypass path.
module axi_lite_dcache #(
    parameter bit ENABLE_CACHE          = 1'b0,
    parameter int CACHE_ENTRIES         = 64,
    parameter int C_AXI_DATA_WIDTH      = 32,
    parameter int C_AXI_ADDR_WIDTH      = 32,
    parameter int DTCM_ADDR_WIDTH       = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] DTCM_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,

    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [                 2:0]     S_AXI_AWPROT,
    input  wire                           S_AXI_AWVALID,
    output wire                           S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                           S_AXI_WVALID,
    output wire                           S_AXI_WREADY,
    output wire [                 1:0]     S_AXI_BRESP,
    output wire                           S_AXI_BVALID,
    input  wire                           S_AXI_BREADY,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [                 2:0]     S_AXI_ARPROT,
    input  wire                           S_AXI_ARVALID,
    output wire                           S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [                 1:0]     S_AXI_RRESP,
    output wire                           S_AXI_RVALID,
    input  wire                           S_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [                 2:0]     M_AXI_AWPROT,
    output wire                           M_AXI_AWVALID,
    input  wire                           M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                           M_AXI_WVALID,
    input  wire                           M_AXI_WREADY,
    input  wire [                 1:0]     M_AXI_BRESP,
    input  wire                           M_AXI_BVALID,
    output wire                           M_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [                 2:0]     M_AXI_ARPROT,
    output wire                           M_AXI_ARVALID,
    input  wire                           M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [                 1:0]     M_AXI_RRESP,
    input  wire                           M_AXI_RVALID,
    output wire                           M_AXI_RREADY
);
    generate
        if (!ENABLE_CACHE) begin : gen_bypass
            assign M_AXI_AWADDR  = S_AXI_AWADDR;
            assign M_AXI_AWPROT  = S_AXI_AWPROT;
            assign M_AXI_AWVALID = S_AXI_AWVALID;
            assign S_AXI_AWREADY = M_AXI_AWREADY;
            assign M_AXI_WDATA   = S_AXI_WDATA;
            assign M_AXI_WSTRB   = S_AXI_WSTRB;
            assign M_AXI_WVALID  = S_AXI_WVALID;
            assign S_AXI_WREADY  = M_AXI_WREADY;
            assign S_AXI_BRESP   = M_AXI_BRESP;
            assign S_AXI_BVALID  = M_AXI_BVALID;
            assign M_AXI_BREADY  = S_AXI_BREADY;
            assign M_AXI_ARADDR  = S_AXI_ARADDR;
            assign M_AXI_ARPROT  = S_AXI_ARPROT;
            assign M_AXI_ARVALID = S_AXI_ARVALID;
            assign S_AXI_ARREADY = M_AXI_ARREADY;
            assign S_AXI_RDATA   = M_AXI_RDATA;
            assign S_AXI_RRESP   = M_AXI_RRESP;
            assign S_AXI_RVALID  = M_AXI_RVALID;
            assign M_AXI_RREADY  = S_AXI_RREADY;
        end else begin : gen_cache
            localparam int BYTE_LANES = C_AXI_DATA_WIDTH / 8;
            localparam int BYTE_BITS = $clog2(BYTE_LANES);
            localparam int INDEX_WIDTH = $clog2(CACHE_ENTRIES);
            localparam int TAG_WIDTH =
                DTCM_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;
            logic [C_AXI_DATA_WIDTH-1:0] cache_data_q
                [0:CACHE_ENTRIES-1];
            logic [TAG_WIDTH-1:0] cache_tag_q
                [0:CACHE_ENTRIES-1];
            logic [CACHE_ENTRIES-1:0] cache_valid_q;

            function automatic logic is_dtcm_addr(
                input logic [C_AXI_ADDR_WIDTH-1:0] addr
            );
                begin
                    is_dtcm_addr =
                        addr[C_AXI_ADDR_WIDTH-1:DTCM_ADDR_WIDTH] ==
                        DTCM_BASE_ADDR[C_AXI_ADDR_WIDTH-1:DTCM_ADDR_WIDTH];
                end
            endfunction

            function automatic [C_AXI_DATA_WIDTH-1:0] merge_write_data(
                input [C_AXI_DATA_WIDTH-1:0] old_data,
                input [C_AXI_DATA_WIDTH-1:0] new_data,
                input [BYTE_LANES-1:0]       strb
            );
                integer lane;
                begin
                    merge_write_data = old_data;
                    for (lane = 0; lane < BYTE_LANES; lane = lane + 1) begin
                        if (strb[lane]) begin
                            merge_write_data[lane*8 +: 8] =
                                new_data[lane*8 +: 8];
                        end
                    end
                end
            endfunction

            wire request_cacheable = is_dtcm_addr(S_AXI_ARADDR);
            wire [INDEX_WIDTH-1:0] request_index =
                S_AXI_ARADDR[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
            wire [TAG_WIDTH-1:0] request_tag =
                S_AXI_ARADDR[DTCM_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
            wire request_hit = request_cacheable &&
                               cache_valid_q[request_index] &&
                               (cache_tag_q[request_index] == request_tag);

            logic response_valid_q;
            logic [C_AXI_DATA_WIDTH-1:0] response_data_q;
            logic [1:0] response_resp_q;
            logic miss_pending_q;
            logic miss_cacheable_q;
            logic [INDEX_WIDTH-1:0] miss_index_q;
            logic [TAG_WIDTH-1:0] miss_tag_q;

            wire response_pop = response_valid_q && S_AXI_RREADY;
            wire response_room = !response_valid_q || S_AXI_RREADY;
            // The current LSU can accept an address and retire an earlier
            // response in adjacent cycles, but it must not see both handshakes
            // in the same cycle.  Keep the cache response as an explicit
            // transaction boundary: a popped response is cleared first and a
            // new AR is accepted on the following cycle.  This also makes the
            // optional cache safe for masters that do not implement an
            // AR/R same-cycle overlap.
            wire request_start_room = !response_valid_q;

            // Track AW and W at their actual downstream handshakes.  The
            // legacy M1 fabric retains one target selector for the write and
            // response paths, therefore the ingress deliberately permits one
            // ordered AXI-Lite write at a time.  AW and W still remain fully
            // independent, including legal W-before-AW traffic.
            logic [C_AXI_ADDR_WIDTH-1:0] aw_addr_q;
            logic [C_AXI_DATA_WIDTH-1:0] w_data_q;
            logic [BYTE_LANES-1:0] w_strb_q;
            logic aw_meta_valid_q;
            logic w_meta_valid_q;

            wire aw_meta_valid = aw_meta_valid_q;
            wire w_meta_valid = w_meta_valid_q;
            wire aw_meta_space = !aw_meta_valid;
            wire w_meta_space = !w_meta_valid;
            wire read_busy = miss_pending_q || response_valid_q;

            assign M_AXI_AWADDR  = S_AXI_AWADDR;
            assign M_AXI_AWPROT  = S_AXI_AWPROT;
            assign M_AXI_AWVALID =
                S_AXI_AWVALID && aw_meta_space && !read_busy;
            assign S_AXI_AWREADY =
                M_AXI_AWREADY && aw_meta_space && !read_busy;
            assign M_AXI_WDATA   = S_AXI_WDATA;
            assign M_AXI_WSTRB   = S_AXI_WSTRB;
            assign M_AXI_WVALID  =
                S_AXI_WVALID && w_meta_space && !read_busy;
            assign S_AXI_WREADY  =
                M_AXI_WREADY && w_meta_space && !read_busy;

            wire aw_push = M_AXI_AWVALID && M_AXI_AWREADY;
            wire w_push = M_AXI_WVALID && M_AXI_WREADY;

            assign S_AXI_BRESP = M_AXI_BRESP;
            assign S_AXI_BVALID =
                M_AXI_BVALID && aw_meta_valid && w_meta_valid;
            assign M_AXI_BREADY =
                S_AXI_BREADY && aw_meta_valid && w_meta_valid;
            wire write_response = M_AXI_BVALID && M_AXI_BREADY;

            // Do not accept a read while an AXI-Lite write may still be
            // observed downstream, and vice versa.  This prevents a miss fill
            // from racing a same-address write without adding a cache-data
            // bypass to the write path.
            wire write_busy = aw_meta_valid || w_meta_valid ||
                              S_AXI_AWVALID || S_AXI_WVALID;
            wire request_can_start =
                !miss_pending_q && request_start_room && !write_busy;
            wire miss_request =
                S_AXI_ARVALID && request_can_start && !request_hit;

            assign M_AXI_ARADDR  = S_AXI_ARADDR;
            assign M_AXI_ARPROT  = S_AXI_ARPROT;
            assign M_AXI_ARVALID = miss_request;
            assign S_AXI_ARREADY = request_can_start &&
                                   (request_hit || M_AXI_ARREADY);
            wire read_accept = S_AXI_ARVALID && S_AXI_ARREADY;
            wire miss_issue = read_accept && !request_hit;
            wire hit_accept = read_accept && request_hit;

            assign M_AXI_RREADY = miss_pending_q && response_room;
            wire miss_response = M_AXI_RVALID && M_AXI_RREADY;

            assign S_AXI_RDATA = response_data_q;
            assign S_AXI_RRESP = response_resp_q;
            assign S_AXI_RVALID = response_valid_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    response_valid_q <= 1'b0;
                    response_data_q  <= '0;
                    response_resp_q  <= 2'b00;
                end else begin
                    if (response_pop) begin
                        response_valid_q <= 1'b0;
                    end
                    if (hit_accept) begin
                        response_valid_q <= 1'b1;
                        response_data_q  <= cache_data_q[request_index];
                        response_resp_q  <= 2'b00;
                    end
                    if (miss_response) begin
                        response_valid_q <= 1'b1;
                        response_data_q  <= M_AXI_RDATA;
                        response_resp_q  <= M_AXI_RRESP;
                    end
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    miss_pending_q   <= 1'b0;
                    miss_cacheable_q <= 1'b0;
                    miss_index_q     <= '0;
                    miss_tag_q       <= '0;
                end else begin
                    if (miss_response) begin
                        miss_pending_q <= 1'b0;
                    end
                    if (miss_issue) begin
                        miss_pending_q   <= 1'b1;
                        miss_cacheable_q <= request_cacheable;
                        miss_index_q     <= request_index;
                        miss_tag_q       <= request_tag;
                    end
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    aw_meta_valid_q <= 1'b0;
                    w_meta_valid_q  <= 1'b0;
                    aw_addr_q        <= '0;
                    w_data_q         <= '0;
                    w_strb_q         <= '0;
                end else begin
                    if (write_response) begin
                        aw_meta_valid_q <= 1'b0;
                        w_meta_valid_q  <= 1'b0;
                    end
                    if (aw_push) begin
                        aw_meta_valid_q <= 1'b1;
                        aw_addr_q       <= S_AXI_AWADDR;
                    end
                    if (w_push) begin
                        w_meta_valid_q <= 1'b1;
                        w_data_q       <= S_AXI_WDATA;
                        w_strb_q       <= S_AXI_WSTRB;
                    end
                end
            end

            wire [C_AXI_ADDR_WIDTH-1:0] write_addr = aw_addr_q;
            wire [C_AXI_DATA_WIDTH-1:0] write_data = w_data_q;
            wire [BYTE_LANES-1:0] write_strb = w_strb_q;
            wire write_cacheable = is_dtcm_addr(write_addr);
            wire [INDEX_WIDTH-1:0] write_index =
                write_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
            wire [TAG_WIDTH-1:0] write_tag =
                write_addr[DTCM_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
            wire write_line_match = cache_valid_q[write_index] &&
                                    (cache_tag_q[write_index] == write_tag);

            // Valid has reset; tag/data arrays intentionally do not.  This
            // lets synthesis infer compact memory while reset still prevents
            // uninitialised entries from becoming observable cache hits.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    cache_valid_q <= '0;
                end else begin
                    if (miss_response && miss_cacheable_q &&
                        (M_AXI_RRESP == 2'b00)) begin
                        cache_valid_q[miss_index_q] <= 1'b1;
                    end
                    if (write_response && write_cacheable) begin
                        if (M_AXI_BRESP != 2'b00) begin
                            if (write_line_match) begin
                                cache_valid_q[write_index] <= 1'b0;
                            end
                        end else if (&write_strb) begin
                            cache_valid_q[write_index] <= 1'b1;
                        end else if (!write_line_match) begin
                            cache_valid_q[write_index] <= 1'b0;
                        end
                    end
                end
            end

            always_ff @(posedge clk) begin
                if (miss_response && miss_cacheable_q &&
                    (M_AXI_RRESP == 2'b00)) begin
                    cache_tag_q[miss_index_q] <= miss_tag_q;
                    cache_data_q[miss_index_q] <= M_AXI_RDATA;
                end
                if (write_response && write_cacheable &&
                    (M_AXI_BRESP == 2'b00)) begin
                    if (&write_strb) begin
                        cache_tag_q[write_index] <= write_tag;
                        cache_data_q[write_index] <= write_data;
                    end else if (write_line_match) begin
                        cache_data_q[write_index] <= merge_write_data(
                            cache_data_q[write_index], write_data, write_strb
                        );
                    end
                end
            end

`ifndef SYNTHESIS
            initial begin
                if (C_AXI_DATA_WIDTH < 8 ||
                    (C_AXI_DATA_WIDTH & (C_AXI_DATA_WIDTH - 1)) != 0) begin
                    $fatal(1, "Dcache data width must be a power of two >= 8");
                end
                if (CACHE_ENTRIES < 2 ||
                    (CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) begin
                    $fatal(1, "Dcache CACHE_ENTRIES must be a power of two >= 2");
                end
                if (DTCM_ADDR_WIDTH >= C_AXI_ADDR_WIDTH || TAG_WIDTH < 1) begin
                    $fatal(1, "Dcache address geometry leaves no valid tag");
                end
            end

            always_ff @(posedge clk) begin
                if (rst_n) begin
                    assert (!(write_response &&
                              (!aw_meta_valid || !w_meta_valid)));
                    assert (!(miss_response && !miss_pending_q));
                    assert (!(read_accept && write_busy));
                end
            end
`endif
        end
    endgenerate
endmodule
