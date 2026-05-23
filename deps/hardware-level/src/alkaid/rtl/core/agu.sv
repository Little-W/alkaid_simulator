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

module agu (
    input  wire        op_mem,
    input  wire [`DECINFO_WIDTH-1:0] mem_info,
    input  wire [`REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input  wire [`REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input  wire [`REG_DATA_WIDTH-1:0] dec_imm_i,
    output wire        mem_op_lb_o,
    output wire        mem_op_lh_o,
    output wire        mem_op_lw_o,
    output wire        mem_op_lbu_o,
    output wire        mem_op_lhu_o,
    output wire        mem_op_lwu_o,
    output wire        mem_op_ld_o,
    output wire        mem_op_sb_o,
    output wire        mem_op_sh_o,
    output wire        mem_op_sw_o,
    output wire        mem_op_sd_o,
    output wire        mem_op_load_o,
    output wire        mem_op_store_o,
    output wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire [`REG_DATA_WIDTH-1:0] mem_wdata_o,
    output wire        misaligned_load_o,
    output wire        misaligned_store_o
);

    localparam int BUS_BYTES = `BUS_DATA_WIDTH / 8;
    localparam int BUS_BYTE_IDX_WIDTH = $clog2(BUS_BYTES);

    // mem op类型信号
    wire mem_op_lb = mem_info[`DECINFO_MEM_LB];
    wire mem_op_lh = mem_info[`DECINFO_MEM_LH];
    wire mem_op_lw = mem_info[`DECINFO_MEM_LW];
    wire mem_op_lbu = mem_info[`DECINFO_MEM_LBU];
    wire mem_op_lhu = mem_info[`DECINFO_MEM_LHU];
    wire mem_op_lwu = mem_info[`DECINFO_MEM_LWU];
    wire mem_op_ld = mem_info[`DECINFO_MEM_LD];
    wire mem_op_sb = mem_info[`DECINFO_MEM_SB];
    wire mem_op_sh = mem_info[`DECINFO_MEM_SH];
    wire mem_op_sw = mem_info[`DECINFO_MEM_SW];
    wire mem_op_sd = mem_info[`DECINFO_MEM_SD];

    assign mem_op_lb_o    = mem_op_lb;
    assign mem_op_lh_o    = mem_op_lh;
    assign mem_op_lw_o    = mem_op_lw;
    assign mem_op_lbu_o   = mem_op_lbu;
    assign mem_op_lhu_o   = mem_op_lhu;
    assign mem_op_lwu_o   = mem_op_lwu;
    assign mem_op_ld_o    = mem_op_ld;
    assign mem_op_sb_o    = mem_op_sb;
    assign mem_op_sh_o    = mem_op_sh;
    assign mem_op_sw_o    = mem_op_sw;
    assign mem_op_sd_o    = mem_op_sd;
    assign mem_op_load_o  = mem_info[`DECINFO_MEM_OP_LOAD];
    assign mem_op_store_o = mem_info[`DECINFO_MEM_OP_STORE];

    // 直接计算内存地址
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr = rs1_rdata_i + dec_imm_i;
    wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index = mem_addr[BUS_BYTE_IDX_WIDTH-1:0];
    wire        valid_op = op_mem;

    // 存储操作的掩码和数据计算
    wire [(`BUS_DATA_WIDTH/8)-1:0] sb_mask = {{(BUS_BYTES-1){1'b0}}, 1'b1} << mem_addr_index;
    wire [(`BUS_DATA_WIDTH/8)-1:0] sh_mask = {{(BUS_BYTES-2){1'b0}}, 2'b11} << mem_addr_index;
    wire [(`BUS_DATA_WIDTH/8)-1:0] sw_mask = ({BUS_BYTES{1'b1}} >> (BUS_BYTES - 4)) << mem_addr_index;
    wire [(`BUS_DATA_WIDTH/8)-1:0] sd_mask = {BUS_BYTES{1'b1}};

    wire [`REG_DATA_WIDTH-1:0] sb_data = {{(`REG_DATA_WIDTH-8){1'b0}}, rs2_rdata_i[7:0]} << (mem_addr_index * 8);
    wire [`REG_DATA_WIDTH-1:0] sh_data = {{(`REG_DATA_WIDTH-16){1'b0}}, rs2_rdata_i[15:0]} << (mem_addr_index * 8);
    wire [`REG_DATA_WIDTH-1:0] sw_data = ({`REG_DATA_WIDTH{1'b0}} | rs2_rdata_i[31:0]) << (mem_addr_index * 8);
    wire [`REG_DATA_WIDTH-1:0] sd_data = rs2_rdata_i;

    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask;
    wire [`REG_DATA_WIDTH-1:0] mem_wdata;
    assign mem_wmask = ({BUS_BYTES{valid_op & mem_op_sb}} & sb_mask) |
                       ({BUS_BYTES{valid_op & mem_op_sh}} & sh_mask) |
                       ({BUS_BYTES{valid_op & mem_op_sw}} & sw_mask) |
                       ({BUS_BYTES{valid_op & mem_op_sd}} & sd_mask);
    assign mem_wdata = ({`REG_DATA_WIDTH{valid_op & mem_op_sb}} & sb_data) |
                       ({`REG_DATA_WIDTH{valid_op & mem_op_sh}} & sh_data) |
                       ({`REG_DATA_WIDTH{valid_op & mem_op_sw}} & sw_data) |
                       ({`REG_DATA_WIDTH{valid_op & mem_op_sd}} & sd_data);

    assign mem_addr_o = mem_addr;
    assign mem_wmask_o = mem_wmask;
    assign mem_wdata_o = mem_wdata;

    // 地址对齐检测逻辑
    assign misaligned_load_o  = mem_op_load_o  & (
        (mem_op_lw_o  && (mem_addr_o[1:0] != 2'b00)) ||
        (mem_op_lwu_o && (mem_addr_o[1:0] != 2'b00)) ||
        (mem_op_ld_o  && (mem_addr_o[2:0] != 3'b000)) ||
        ((mem_op_lh_o | mem_op_lhu_o) && (mem_addr_o[0] != 1'b0))
    );

    assign misaligned_store_o = mem_op_store_o & (
        (mem_op_sw_o && (mem_addr_o[1:0] != 2'b00)) ||
        (mem_op_sd_o && (mem_addr_o[2:0] != 3'b000)) ||
        (mem_op_sh_o && (mem_addr_o[0] != 1'b0))
    );

endmodule
