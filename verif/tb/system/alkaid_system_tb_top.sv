`timescale 1ns/1ps

`ifndef PIPELINE_STAGES
`define PIPELINE_STAGES 5
`endif

module alkaid_system_tb_top;
    typedef enum int {
        FOCUS_SYSTEM,
        FOCUS_IFU,
        FOCUS_IDU,
        FOCUS_DISPATCH,
        FOCUS_ALU,
        FOCUS_MULDIV,
        FOCUS_LSU,
        FOCUS_CSR_CLINT,
        FOCUS_WBU
    } alkaid_focus_e;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic tck_i = 1'b0;
    logic tms_i = 1'b0;
    logic tdi_i = 1'b0;
    logic uart_rx = 1'b1;
    wire tdo_o;
    wire dump_en;
    wire uart_tx;

    wire commit_valid =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.commit_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id =
        u_tb.alkaid_soc_top_0.u_core.u_wbu.commit_id_o;
    wire [31:0] commit_pc = u_tb.commit_probe_fifo[commit_id].inst_addr;
    wire [31:0] commit_inst = u_tb.commit_probe_fifo[commit_id].inst;
    wire gpr_we = u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_we_o;
    wire [4:0] gpr_rd = u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_waddr_o;
    wire [31:0] gpr_wdata = u_tb.alkaid_soc_top_0.u_core.u_wbu.reg_wdata_o;
    wire if_valid = u_tb.if_inst_valid;
    wire dispatch_valid =
        u_tb.alkaid_soc_top_0.u_core.u_dispatch.issue_accept;
    wire [31:0] issue_inst =
        u_tb.alkaid_soc_top_0.u_core.u_dispatch.issue_inst;
    wire exu_alu_active = u_tb.alkaid_soc_top_0.u_core.u_exu.req_alu_i;
    wire exu_mul_active = u_tb.alkaid_soc_top_0.u_core.u_exu.req_mul_i;
    wire exu_div_active = u_tb.alkaid_soc_top_0.u_core.u_exu.req_div_i;
    wire exu_lsu_active = u_tb.alkaid_soc_top_0.u_core.u_exu.req_mem_i;
    wire tohost_done =
        u_tb.riscv_dv_tohost_en &&
        u_tb.riscv_dv_have_aw &&
        u_tb.riscv_dv_have_w &&
        (u_tb.riscv_dv_pair_addr == u_tb.riscv_dv_tohost_addr) &&
        (|u_tb.riscv_dv_pair_strb);
    wire [31:0] tohost_data = u_tb.riscv_dv_pair_data;

    alkaid_focus_e focus = FOCUS_SYSTEM;
    string focus_name = "alkaid_core_system_test";
    int unsigned retired;
    int unsigned gpr_writes;
    int unsigned family_hits[11];
    int unsigned muldiv_hits;
    int unsigned branch_hits;
    int unsigned load_hits;
    int unsigned store_hits;
    int unsigned commit_unknown_reports = 0;
    bit completed;
    bit commit_dbg;

    always #10 clk = ~clk;

    initial begin
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
    end

    tb_top u_tb(
        .clk(clk),
        .rst_n(rst_n),
        .tck_i(tck_i),
        .tms_i(tms_i),
        .tdi_i(tdi_i),
        .tdo_o(tdo_o),
        .dump_en(dump_en),
        .uart_tx(uart_tx),
        .uart_rx(uart_rx)
    );

`ifndef VERILATOR
    covergroup retire_cg with function sample(
        bit [6:0] opcode, bit [2:0] funct3, bit [6:0] funct7,
        bit [4:0] rd, bit write_enable);
        option.per_instance = 1;
        cp_opcode: coverpoint opcode {
            bins lui = {7'h37};
            bins auipc = {7'h17};
            bins jal = {7'h6f};
            bins jalr = {7'h67};
            bins branch = {7'h63};
            bins load = {7'h03};
            bins store = {7'h23};
            bins op_imm = {7'h13};
            bins op = {7'h33};
            bins misc_mem = {7'h0f};
            bins system = {7'h73};
        }
        cp_branch_funct3: coverpoint funct3 iff (opcode == 7'h63) {
            bins beq = {0};
            bins bne = {1};
            bins blt = {4};
            bins bge = {5};
            bins bltu = {6};
            bins bgeu = {7};
        }
        cp_load_funct3: coverpoint funct3 iff (opcode == 7'h03) {
            bins lb = {0};
            bins lh = {1};
            bins lw = {2};
            bins lbu = {4};
            bins lhu = {5};
        }
        cp_store_funct3: coverpoint funct3 iff (opcode == 7'h23) {
            bins sb = {0};
            bins sh = {1};
            bins sw = {2};
        }
        cp_alu_funct3: coverpoint funct3
            iff ((opcode == 7'h13) || (opcode == 7'h33)) {
            bins add_sub = {0};
            bins shift_left = {1};
            bins set_less = {2};
            bins set_less_unsigned = {3};
            bins xor_operation = {4};
            bins shift_right = {5};
            bins or_operation = {6};
            bins and_operation = {7};
        }
        cp_system_funct3: coverpoint funct3 iff (opcode == 7'h73) {
            bins trap = {0};
            bins csrrw = {1};
            bins csrrs = {2};
            bins csrrc = {3};
            bins csrrwi = {5};
            bins csrrsi = {6};
            bins csrrci = {7};
        }
        cp_funct7: coverpoint funct7 {
            bins base = {7'h00};
            bins sub_sra = {7'h20};
            bins muldiv = {7'h01};
            bins other = default;
        }
        cp_rd: coverpoint rd {
            bins x0 = {0};
            bins caller_low = {[1:7]};
            bins callee_low = {[8:9]};
            bins caller_mid = {[10:17]};
            bins callee_high = {[18:27]};
            bins caller_high = {[28:31]};
        }
        cp_write_enable: coverpoint write_enable;
    endgroup

    covergroup stage_cg with function sample(
        bit fetch_active, bit dispatch_active, bit alu_active,
        bit mul_active, bit div_active, bit lsu_active);
        option.per_instance = 1;
        cp_fetch: coverpoint fetch_active;
        cp_dispatch: coverpoint dispatch_active;
        cp_alu: coverpoint alu_active;
        cp_mul: coverpoint mul_active;
        cp_div: coverpoint div_active;
        cp_lsu: coverpoint lsu_active;
    endgroup

    covergroup pipeline_cg with function sample(int stage_count);
        option.per_instance = 1;
        cp_profile: coverpoint stage_count {
            bins active_profile = {`PIPELINE_STAGES};
            illegal_bins unsupported_profile = default;
        }
    endgroup

    retire_cg retire_coverage = new;
    stage_cg stage_coverage = new;
    pipeline_cg pipeline_coverage = new;
`endif

    function automatic int opcode_family(input logic [6:0] opcode);
        case (opcode)
            7'h37: return 0;
            7'h17: return 1;
            7'h6f: return 2;
            7'h67: return 3;
            7'h63: return 4;
            7'h03: return 5;
            7'h23: return 6;
            7'h13: return 7;
            7'h33: return 8;
            7'h0f: return 9;
            7'h73: return 10;
            default: return -1;
        endcase
    endfunction

    function automatic bit opcode_writes_rd(input logic [6:0] opcode);
        case (opcode)
            7'h37, 7'h17, 7'h6f, 7'h67,
            7'h03, 7'h13, 7'h33, 7'h73: return 1'b1;
            default: return 1'b0;
        endcase
    endfunction

    function automatic bit focus_passes();
        case (focus)
            FOCUS_IFU: return retired != 0;
            FOCUS_IDU: return (family_hits[7] + family_hits[8]) != 0;
            FOCUS_DISPATCH: return gpr_writes >= 8;
            FOCUS_ALU:
                return (family_hits[7] + family_hits[8]) > muldiv_hits;
            FOCUS_MULDIV: return muldiv_hits != 0;
            FOCUS_LSU: return (load_hits != 0) && (store_hits != 0);
            FOCUS_CSR_CLINT: return family_hits[10] != 0;
            FOCUS_WBU: return gpr_writes != 0;
            default: return retired >= 16;
        endcase
    endfunction

    initial begin
        commit_dbg = $test$plusargs("commit_dbg");
        if (!$value$plusargs("SYSTEM_FOCUS=%s", focus_name)) begin
            focus_name = "alkaid_core_system_test";
        end
        case (focus_name)
            "alkaid_ifu_test": focus = FOCUS_IFU;
            "alkaid_idu_test": focus = FOCUS_IDU;
            "alkaid_dispatch_test": focus = FOCUS_DISPATCH;
            "alkaid_alu_test": focus = FOCUS_ALU;
            "alkaid_muldiv_test": focus = FOCUS_MULDIV;
            "alkaid_lsu_test": focus = FOCUS_LSU;
            "alkaid_csr_clint_test": focus = FOCUS_CSR_CLINT;
            "alkaid_wbu_test": focus = FOCUS_WBU;
            "alkaid_core_system_test": focus = FOCUS_SYSTEM;
            default: $fatal(1, "SYSTEM_CHECK_FAIL unknown focus=%s", focus_name);
        endcase
`ifndef VERILATOR
        pipeline_coverage.sample(`PIPELINE_STAGES);
`endif
    end

    property p_commit_known;
        @(posedge clk) disable iff (!rst_n)
            commit_valid |->
                !$isunknown(commit_pc) &&
                !$isunknown(commit_inst) &&
                !$isunknown(gpr_we) &&
                (!gpr_we ||
                 (!$isunknown(gpr_rd) && !$isunknown(gpr_wdata)));
    endproperty

    property p_pc_aligned;
        @(posedge clk) disable iff (!rst_n)
            commit_valid |-> (`HAS_C ? (commit_pc[0] == 1'b0) :
                                       (commit_pc[1:0] == 2'b00));
    endproperty

    property p_x0_not_written;
        @(posedge clk) disable iff (!rst_n)
            commit_valid && gpr_we |-> (gpr_rd != 5'd0);
    endproperty

    a_commit_known: assert property (p_commit_known) else begin
        if (commit_unknown_reports < 8) begin
            $error(
                "SYSTEM_COMMIT_UNKNOWN id=%0d pc=%h inst=%h gpr_we=%b rd=%h data=%h known=%b%b%b%b%b",
                commit_id, commit_pc, commit_inst, gpr_we, gpr_rd, gpr_wdata,
                !$isunknown(commit_pc), !$isunknown(commit_inst),
                !$isunknown(gpr_we), !$isunknown(gpr_rd),
                !$isunknown(gpr_wdata));
        end
        commit_unknown_reports++;
    end
    a_pc_aligned: assert property (p_pc_aligned);
    a_x0_not_written: assert property (p_x0_not_written);

    always @(posedge clk) begin
        int family;
        if (rst_n && !completed) begin
            // 仅在显式启用调试参数时记录提交信息，默认回归仍保持简洁输出。
            if (commit_dbg && commit_valid) begin
                $display(
                    "COMMIT_DBG id=%0d pc=0x%08x inst=0x%08x we=%0d rd=x%0d data=0x%08x",
                    commit_id, commit_pc, commit_inst, gpr_we, gpr_rd,
                    gpr_wdata);
            end
`ifndef VERILATOR
            stage_coverage.sample(
                if_valid, dispatch_valid, exu_alu_active,
                exu_mul_active, exu_div_active, exu_lsu_active);
`endif
            if (dispatch_valid) begin
                family = opcode_family(issue_inst[6:0]);
                if (family >= 0) family_hits[family]++;
                if ((issue_inst[6:0] == 7'h33) &&
                    (issue_inst[31:25] == 7'h01)) muldiv_hits++;
                if (issue_inst[6:0] == 7'h63) branch_hits++;
                if (issue_inst[6:0] == 7'h03) load_hits++;
                if (issue_inst[6:0] == 7'h23) store_hits++;
`ifndef VERILATOR
                retire_coverage.sample(
                    issue_inst[6:0], issue_inst[14:12], issue_inst[31:25],
                    issue_inst[11:7],
                    opcode_writes_rd(issue_inst[6:0]) &&
                        (issue_inst[11:7] != 5'd0));
`endif
            end
            if (commit_valid) begin
                retired++;
                if (gpr_we) gpr_writes++;
            end
            if (tohost_done) begin
                completed <= 1'b1;
                if (tohost_data != 32'd1) begin
                    $fatal(1,
                        "SYSTEM_CHECK_FAIL focus=%s tohost=%08x",
                        focus_name, tohost_data);
                end
                if (!focus_passes()) begin
                    $fatal(1,
                        "SYSTEM_CHECK_FAIL focus=%s retired=%0d writes=%0d muldiv=%0d load=%0d store=%0d",
                        focus_name, retired, gpr_writes, muldiv_hits,
                        load_hits, store_hits);
                end
`ifndef VERILATOR
                $display(
                    "SYSTEM_CHECK_PASS focus=%s pipeline=%0d retired=%0d writes=%0d functional=%.2f stage=%.2f profile=%.2f",
                    focus_name, `PIPELINE_STAGES, retired, gpr_writes,
                    retire_coverage.get_inst_coverage(),
                    stage_coverage.get_inst_coverage(),
                    pipeline_coverage.get_inst_coverage());
`else
                $display(
                    "SYSTEM_CHECK_PASS focus=%s pipeline=%0d retired=%0d writes=%0d",
                    focus_name, `PIPELINE_STAGES, retired, gpr_writes);
`endif
                u_tb.print_timed_region_metrics();
                #1;
                $finish;
            end
        end
    end
endmodule
