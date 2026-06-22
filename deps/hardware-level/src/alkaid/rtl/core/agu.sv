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
    input  wire [`REG_DATA_WIDTH-1:0] dec_imm_i,
    input  wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input  wire [`REG_DATA_WIDTH-1:0] mem_op1_bypass_i,
    input  wire [`REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input  wire [`REG_DATA_WIDTH-1:0] alu_result_bypass_i,
    input  wire        mem_pass_op1_i,
    input  wire        mem_pass_op2_i,
    output wire        mem_op_lb_o,
    output wire        mem_op_lh_o,
    output wire        mem_op_lw_o,
    output wire        mem_op_lbu_o,
    output wire        mem_op_lhu_o,
    output wire        mem_op_lwu_o,
    output wire        mem_op_ld_o,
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
    wire mem_op_lwu = `IS_RV64 ? mem_info[`DECINFO_MEM_LWU] : 1'b0;
    wire mem_op_ld = `IS_RV64 ? mem_info[`DECINFO_MEM_LD] : 1'b0;
    wire mem_op_sb = mem_info[`DECINFO_MEM_SB];
    wire mem_op_sh = mem_info[`DECINFO_MEM_SH];
    wire mem_op_sw = mem_info[`DECINFO_MEM_SW];
    wire mem_op_sd = `IS_RV64 ? mem_info[`DECINFO_MEM_SD] : 1'b0;

    assign mem_op_lb_o    = mem_op_lb;
    assign mem_op_lh_o    = mem_op_lh;
    assign mem_op_lw_o    = mem_op_lw;
    assign mem_op_lbu_o   = mem_op_lbu;
    assign mem_op_lhu_o   = mem_op_lhu;
    assign mem_op_lwu_o   = mem_op_lwu;
    assign mem_op_ld_o    = mem_op_ld;
    assign mem_op_load_o  = mem_info[`DECINFO_MEM_OP_LOAD];
    assign mem_op_store_o = mem_info[`DECINFO_MEM_OP_STORE];

    wire [`REG_DATA_WIDTH-1:0] rs2_rdata =
        mem_pass_op2_i ? alu_result_bypass_i : rs2_rdata_i;

    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_late =
        mem_op1_bypass_i[`BUS_ADDR_WIDTH-1:0] +
        dec_imm_i[`BUS_ADDR_WIDTH-1:0];
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr =
        mem_pass_op1_i ? mem_addr_late : mem_addr_i;
    wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index = mem_addr[BUS_BYTE_IDX_WIDTH-1:0];
    wire        valid_op = op_mem;

    // 存储操作的掩码和数据计算
    logic [(`BUS_DATA_WIDTH/8)-1:0] sb_mask;
    logic [(`BUS_DATA_WIDTH/8)-1:0] sh_mask;
    logic [(`BUS_DATA_WIDTH/8)-1:0] sw_mask;
    logic [(`BUS_DATA_WIDTH/8)-1:0] sd_mask;

    generate
        if (`IS_RV64) begin : gen_rv64_store_masks
            always_comb begin
                sd_mask = 8'b1111_1111;

                unique case (mem_addr_index)
                    3'd0: begin
                        sb_mask = 8'b0000_0001;
                        sh_mask = 8'b0000_0011;
                        sw_mask = 8'b0000_1111;
                    end
                    3'd1: begin
                        sb_mask = 8'b0000_0010;
                        sh_mask = 8'b0000_0110;
                        sw_mask = 8'b0001_1110;
                    end
                    3'd2: begin
                        sb_mask = 8'b0000_0100;
                        sh_mask = 8'b0000_1100;
                        sw_mask = 8'b0011_1100;
                    end
                    3'd3: begin
                        sb_mask = 8'b0000_1000;
                        sh_mask = 8'b0001_1000;
                        sw_mask = 8'b0111_1000;
                    end
                    3'd4: begin
                        sb_mask = 8'b0001_0000;
                        sh_mask = 8'b0011_0000;
                        sw_mask = 8'b1111_0000;
                    end
                    3'd5: begin
                        sb_mask = 8'b0010_0000;
                        sh_mask = 8'b0110_0000;
                        sw_mask = 8'b1110_0000;
                    end
                    3'd6: begin
                        sb_mask = 8'b0100_0000;
                        sh_mask = 8'b1100_0000;
                        sw_mask = 8'b1100_0000;
                    end
                    3'd7: begin
                        sb_mask = 8'b1000_0000;
                        sh_mask = 8'b1000_0000;
                        sw_mask = 8'b1000_0000;
                    end
                    default: begin
                        sb_mask = 8'b0000_0000;
                        sh_mask = 8'b0000_0000;
                        sw_mask = 8'b0000_0000;
                    end
                endcase
            end
        end else begin : gen_rv32_store_masks
            always_comb begin
                sw_mask = 4'b1111;
                sd_mask = 4'b0000;

                unique case (mem_addr_index)
                    2'd0: begin
                        sb_mask = 4'b0001;
                        sh_mask = 4'b0011;
                    end
                    2'd1: begin
                        sb_mask = 4'b0010;
                        sh_mask = 4'b0110;
                    end
                    2'd2: begin
                        sb_mask = 4'b0100;
                        sh_mask = 4'b1100;
                    end
                    2'd3: begin
                        sb_mask = 4'b1000;
                        sh_mask = 4'b1000;
                    end
                    default: begin
                        sb_mask = 4'b0000;
                        sh_mask = 4'b0000;
                    end
                endcase
            end
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] sb_data = {BUS_BYTES{rs2_rdata[7:0]}};
    wire [`REG_DATA_WIDTH-1:0] sh_data = {(BUS_BYTES/2){rs2_rdata[15:0]}};
    wire [`REG_DATA_WIDTH-1:0] sw_data = {(BUS_BYTES/4){rs2_rdata[31:0]}};
    wire [`REG_DATA_WIDTH-1:0] sd_data =
        `IS_RV64 ? rs2_rdata : {`REG_DATA_WIDTH{1'b0}};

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
        (mem_op_sw && (mem_addr_o[1:0] != 2'b00)) ||
        (mem_op_sd && (mem_addr_o[2:0] != 3'b000)) ||
        (mem_op_sh && (mem_addr_o[0] != 1'b0))
    );

endmodule
