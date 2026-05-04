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

`include "defines.svh"

// 伪双端口RAM模块 - 支持读写分离
module gnrl_ram_pseudo_dual #(
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数
    parameter INIT_MEM = 1,     // 是否初始化内存，1表示初始化，0表示不初始化
    parameter INIT_FILE = "prog.mem"  // 初始化文件路径
) (
    input wire clk,
    input wire rst_n,

    // 写端口
    input wire                  we_i,       // write enable
    input wire [(DATA_WIDTH/8)-1:0] we_mask_i,  // 字节写入掩码 (byte write enable)
    input wire [ADDR_WIDTH-1:0] waddr_i,    // write addr
    input wire [DATA_WIDTH-1:0] data_i,     // write data

    // 读端口
    input  wire [ADDR_WIDTH-1:0] raddr_i,   // read addr
    output reg  [DATA_WIDTH-1:0] data_o     // read data
);

    // 字节地址到字地址转换的偏移量
    localparam ADDR_OFFSET = $clog2(DATA_WIDTH / 8);

    // 自动计算深度 = 2^(ADDR_WIDTH - ADDR_OFFSET)，因为是按字寻址
    localparam DEPTH = (1 << (ADDR_WIDTH - ADDR_OFFSET));

    // 从字节地址计算出字地址
    wire [ADDR_WIDTH-ADDR_OFFSET-1:0] rword_addr;
    wire [ADDR_WIDTH-ADDR_OFFSET-1:0] wword_addr;
    assign rword_addr = raddr_i[ADDR_WIDTH-1:ADDR_OFFSET];
    assign wword_addr = waddr_i[ADDR_WIDTH-1:ADDR_OFFSET];

`ifdef ALKAID_XILINX_XPM
    localparam INIT_FILE_XPM = (INIT_MEM != 0) ? INIT_FILE : "none";

    wire [DATA_WIDTH-1:0] xpm_data_o;
    wire [(DATA_WIDTH/8)-1:0] xpm_we = we_i ? we_mask_i : {(DATA_WIDTH/8){1'b0}};

    xpm_memory_sdpram #(
        .ADDR_WIDTH_A          (ADDR_WIDTH - ADDR_OFFSET),
        .ADDR_WIDTH_B          (ADDR_WIDTH - ADDR_OFFSET),
        .AUTO_SLEEP_TIME       (0),
        .BYTE_WRITE_WIDTH_A    (8),
        .CASCADE_HEIGHT        (0),
        .CLOCKING_MODE         ("common_clock"),
        .ECC_MODE              ("no_ecc"),
        .MEMORY_INIT_FILE      (INIT_FILE_XPM),
        .MEMORY_INIT_PARAM     ("0"),
        .MEMORY_OPTIMIZATION   ("true"),
        .MEMORY_PRIMITIVE      ("block"),
        .MEMORY_SIZE           (DEPTH * DATA_WIDTH),
        .MESSAGE_CONTROL       (0),
        .READ_DATA_WIDTH_B     (DATA_WIDTH),
        .READ_LATENCY_B        (1),
        .READ_RESET_VALUE_B    ("0"),
        .RST_MODE_B            ("SYNC"),
        .SIM_ASSERT_CHK        (0),
        .USE_EMBEDDED_CONSTRAINT(0),
        .USE_MEM_INIT          (1),
        .USE_MEM_INIT_MMI      (0),
        .WAKEUP_TIME           ("disable_sleep"),
        .WRITE_DATA_WIDTH_A    (DATA_WIDTH),
        .WRITE_MODE_B          ("read_first")
    ) xpm_ram_inst (
        .dbiterrb      (),
        .doutb         (xpm_data_o),
        .sbiterrb      (),
        .addra         (wword_addr),
        .addrb         (rword_addr),
        .clka          (clk),
        .clkb          (clk),
        .dina          (data_i),
        .ena           (1'b1),
        .enb           (1'b1),
        .injectdbiterra(1'b0),
        .injectsbiterra(1'b0),
        .regceb        (1'b1),
        .rstb          (1'b0),
        .sleep         (1'b0),
        .wea           (xpm_we)
    );

    always @(*) begin
        data_o = xpm_data_o;
    end

`else
    // 使用计算出的深度定义存储器
    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem_r[0:DEPTH-1];

    initial begin
        if (INIT_MEM) begin
            $readmemh(INIT_FILE, mem_r);
        end
    end

    // 写入逻辑
    always @(posedge clk) begin
        if (we_i == 1'b1) begin
            for (int byte_idx = 0; byte_idx < DATA_WIDTH / 8; byte_idx++) begin
                if (we_mask_i[byte_idx]) begin
                    mem_r[wword_addr][(byte_idx*8)+:8] <= data_i[(byte_idx*8)+:8];
                end
            end
        end
    end

    // 同步读取逻辑
    always @(posedge clk) begin
        if (!rst_n) begin
            data_o <= {DATA_WIDTH{1'b0}};
        end else begin
            if (we_i && (wword_addr == rword_addr)) begin
                data_o <= mem_r[rword_addr];
                for (int byte_idx = 0; byte_idx < DATA_WIDTH / 8; byte_idx++) begin
                    if (we_mask_i[byte_idx]) begin
                        data_o[(byte_idx*8)+:8] <= data_i[(byte_idx*8)+:8];
                    end
                end
            end else begin
                data_o <= mem_r[rword_addr];
            end
        end
    end

`endif

endmodule
