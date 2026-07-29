`include "defines.svh"

interface alkaid_unit_if(input logic clk);
    logic rst_n;

    logic [31:0] mul_a;
    logic [31:0] mul_b;
    logic        mul_operand_capture;
    logic        mul_valid_in;
    logic        mul_ctrl_ready;
    logic [3:0]  mul_op;
    logic [4:0]  mul_rd_in;
    logic [`COMMIT_ID_WIDTH-1:0] mul_cid_in;
    logic [31:0] mul_result;
    logic        mul_valid_out;
    logic [4:0]  mul_rd_out;
    logic [`COMMIT_ID_WIDTH-1:0] mul_cid_out;
    logic        mul_ready;
    logic        mul_fast_ready;
    logic        mul_slow_ready;

    logic [31:0] div_a;
    logic [31:0] div_b;
    logic        div_start;
    logic        div_ctrl_ready;
    logic [4:0]  div_op;
    logic [31:0] div_result;
    logic        div_busy;
    logic        div_valid;

    logic        gpr_we;
    logic [4:0]  gpr_waddr;
    logic [31:0] gpr_wdata;
    logic [4:0]  gpr_raddr1;
    logic [4:0]  gpr_raddr2;
    logic [31:0] gpr_rdata1;
    logic [31:0] gpr_rdata1_raw;
    logic [31:0] gpr_rdata2;

    logic                        agu_op_mem;
    logic [`DECINFO_WIDTH-1:0]   agu_info;
    logic [31:0]                 agu_addr_in;
    logic                        agu_lb;
    logic                        agu_lh;
    logic                        agu_lw;
    logic                        agu_lbu;
    logic                        agu_lhu;
    logic                        agu_lwu;
    logic                        agu_ld;
    logic                        agu_load;
    logic                        agu_store;
    logic [31:0]                 agu_addr_out;
    logic [3:0]                  agu_wmask;
    logic                        agu_misaligned_load;
    logic                        agu_misaligned_store;

    logic [15:0] rvc_in;
    logic [31:0] rvc_out;

    logic       hot_lookup_cacheable;
    logic [2:0] hot_lookup_idx;
    logic [3:0] hot_lookup_tag;
    logic       hot_stored_valid0;
    logic [3:0] hot_stored_tag0;
    logic       hot_stored_valid1;
    logic [3:0] hot_stored_tag1;
    logic       hot_pending_valid;
    logic       hot_pending_clear;
    logic       hot_pending_full;
    logic [2:0] hot_pending_idx;
    logic [3:0] hot_pending_tag;
    logic       hot_pending_way;
    logic       hot_match0;
    logic       hot_match1;

    logic [7:0] plic_pri [7:0];
    logic [7:0] plic_valid;
    logic [2:0] plic_id;
    logic       plic_out_valid;
endinterface
