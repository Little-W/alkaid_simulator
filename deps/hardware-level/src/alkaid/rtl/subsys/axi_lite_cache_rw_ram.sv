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

// 本模块为 DCache 提供单端口写入和同步读取的数据阵列，使命中数据在 AR 握手后一拍返回
module axi_lite_cache_rw_ram #(
    parameter int SET_COUNT = 64,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int INDEX_WIDTH = $clog2(SET_COUNT)
) (
    input  wire clk,
    input  wire read_enable_i,
    input  wire [INDEX_WIDTH-1:0] read_index_i,
    output wire [C_AXI_DATA_WIDTH-1:0] read_data_o,
    input  wire write_enable_i,
    input  wire [INDEX_WIDTH-1:0] write_index_i,
    input  wire [C_AXI_DATA_WIDTH-1:0] write_data_i,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] write_strb_i
);
    // 一维 1K×32 阵列对应一个 BRAM 读端口和一个 BRAM 写端口
    (* ram_style = "block" *)
    logic [C_AXI_DATA_WIDTH-1:0] data_q [0:SET_COUNT-1];
    logic [C_AXI_DATA_WIDTH-1:0] read_data_q;

    assign read_data_o = read_data_q;

    always_ff @(posedge clk) begin
        if (read_enable_i) begin
            read_data_q <= data_q[read_index_i];
        end
        if (write_enable_i) begin
            for (int byte_lane = 0; byte_lane < C_AXI_DATA_WIDTH / 8;
                 byte_lane = byte_lane + 1) begin
                if (write_strb_i[byte_lane]) begin
                    data_q[write_index_i][byte_lane*8 +: 8] <=
                        write_data_i[byte_lane*8 +: 8];
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 1024) || (C_AXI_DATA_WIDTH < 8)) begin
            $fatal(1, "Unsupported read-write cache data geometry");
        end
    end
`endif
endmodule
