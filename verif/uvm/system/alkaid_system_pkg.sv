`include "uvm_macros.svh"

`ifndef PIPELINE_STAGES
`define PIPELINE_STAGES 5
`endif

package alkaid_system_pkg;
    import uvm_pkg::*;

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

    class alkaid_system_test extends uvm_test;
        `uvm_component_utils(alkaid_system_test)

        virtual alkaid_retire_if vif;
        alkaid_focus_e focus = FOCUS_SYSTEM;
        int unsigned retired;
        int unsigned gpr_writes;
        int unsigned family_hits[11];
        int unsigned muldiv_hits;
        int unsigned branch_hits;
        int unsigned load_hits;
        int unsigned store_hits;

        covergroup retire_cg with function sample(
            bit [6:0] opcode, bit [2:0] funct3, bit [6:0] funct7,
            bit [4:0] rd, bit gpr_we);
            option.per_instance = 1;
            cp_opcode: coverpoint opcode {
                bins lui      = {7'h37};
                bins auipc    = {7'h17};
                bins jal      = {7'h6f};
                bins jalr     = {7'h67};
                bins branch   = {7'h63};
                bins load     = {7'h03};
                bins store    = {7'h23};
                bins op_imm   = {7'h13};
                bins op       = {7'h33};
                bins misc_mem = {7'h0f};
                bins system   = {7'h73};
            }
            // Opcode-qualified legal encodings avoid creating unreachable
            // cross bins (for example LUI x every funct3 value).
            cp_branch_funct3: coverpoint funct3 iff (opcode == 7'h63) {
                bins beq  = {0};
                bins bne  = {1};
                bins blt  = {4};
                bins bge  = {5};
                bins bltu = {6};
                bins bgeu = {7};
            }
            cp_load_funct3: coverpoint funct3 iff (opcode == 7'h03) {
                bins lb  = {0};
                bins lh  = {1};
                bins lw  = {2};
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
                bins op_add_sub = {0};
                bins op_shift_left = {1};
                bins op_set_less = {2};
                bins op_set_less_unsigned = {3};
                bins op_xor = {4};
                bins op_shift_right = {5};
                bins op_or = {6};
                bins op_and = {7};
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
            cp_we: coverpoint gpr_we;
        endgroup

        covergroup stage_cg with function sample(
            bit if_valid, bit dispatch_valid, bit alu_active,
            bit mul_active, bit div_active, bit lsu_active);
            option.per_instance = 1;
            cp_if: coverpoint if_valid;
            cp_dispatch: coverpoint dispatch_valid;
            cp_alu: coverpoint alu_active;
            cp_mul: coverpoint mul_active;
            cp_div: coverpoint div_active;
            cp_lsu: coverpoint lsu_active;
            cx_frontend: cross cp_if, cp_dispatch;
        endgroup

        // The profile is an elaboration-time choice.  Keeping it in a
        // covergroup makes the p3/p4/p5 matrix auditable after URG merge.
        covergroup pipeline_cg with function sample(int stage);
            option.per_instance = 1;
            cp_profile: coverpoint stage {
                bins p3 = {3};
                bins p4 = {4};
                bins p5 = {5};
            }
        endgroup

        function new(string name = "alkaid_system_test",
                     uvm_component parent = null);
            super.new(name, parent);
            retire_cg = new;
            stage_cg = new;
            pipeline_cg = new;
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual alkaid_retire_if)::get(
                    this, "", "vif", vif)) begin
                `uvm_fatal("NOVIF", "alkaid_retire_if was not configured")
            end
        endfunction

        function int opcode_family(bit [6:0] opcode);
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

        function bit opcode_writes_rd(bit [6:0] opcode);
            case (opcode)
                7'h37, 7'h17, 7'h6f, 7'h67,
                7'h03, 7'h13, 7'h33, 7'h73: return 1'b1;
                default: return 1'b0;
            endcase
        endfunction

        function void check_focus();
            case (focus)
                FOCUS_IFU: begin
                    if (retired == 0) `uvm_error("IFUFOCUS", "no instruction retired")
                end
                FOCUS_IDU: begin
                    if ((family_hits[7] + family_hits[8]) == 0)
                        `uvm_error("IDUFOCUS", "no decoded ALU instruction observed")
                end
                FOCUS_DISPATCH: begin
                    if (gpr_writes < 8)
                        `uvm_error("DISPATCHFOCUS", "insufficient dependency/writeback traffic")
                end
                FOCUS_ALU: begin
                    if ((family_hits[7] + family_hits[8] - muldiv_hits) == 0)
                        `uvm_error("ALUFOCUS", "no integer ALU operation observed")
                end
                FOCUS_MULDIV: begin
                    if (muldiv_hits == 0)
                        `uvm_error("MULDIVFOCUS", "no M-extension instruction observed")
                end
                FOCUS_LSU: begin
                    if ((load_hits == 0) || (store_hits == 0))
                        `uvm_error("LSUFOCUS", "load and store traffic were not both observed")
                end
                FOCUS_CSR_CLINT: begin
                    if (family_hits[10] == 0)
                        `uvm_error("CSRFOCUS", "no SYSTEM/CSR instruction observed")
                end
                FOCUS_WBU: begin
                    if (gpr_writes == 0)
                        `uvm_error("WBUFOCUS", "no GPR writeback observed")
                end
                default: begin
                    if (retired < 16)
                        `uvm_error("SYSTEMFOCUS", "system test retired too few instructions")
                end
            endcase
        endfunction

        task run_phase(uvm_phase phase);
            int family;
            bit done = 0;
            phase.raise_objection(this);
            pipeline_cg.sample(`PIPELINE_STAGES);
            while (!done) begin
                @(posedge vif.clk);
                if (vif.rst_n) begin
                    stage_cg.sample(
                        vif.if_valid, vif.dispatch_valid,
                        vif.exu_alu_active, vif.exu_mul_active,
                        vif.exu_div_active, vif.exu_lsu_active);
                    // Sample the accepted dispatch instruction rather than
                    // writeback. Branches, stores, fences and writes to x0 do
                    // not all create WBU events, but are still architecturally
                    // relevant instruction families.
                    if (vif.dispatch_valid) begin
                        family = opcode_family(vif.issue_inst[6:0]);
                        if (family >= 0) family_hits[family]++;
                        if ((vif.issue_inst[6:0] == 7'h33) &&
                            (vif.issue_inst[31:25] == 7'h01)) muldiv_hits++;
                        if (vif.issue_inst[6:0] == 7'h63) branch_hits++;
                        if (vif.issue_inst[6:0] == 7'h03) load_hits++;
                        if (vif.issue_inst[6:0] == 7'h23) store_hits++;
                        retire_cg.sample(
                            vif.issue_inst[6:0], vif.issue_inst[14:12],
                            vif.issue_inst[31:25], vif.issue_inst[11:7],
                            opcode_writes_rd(vif.issue_inst[6:0]) &&
                                (vif.issue_inst[11:7] != 5'd0));
                    end
                    if (vif.commit_valid) begin
                        retired++;
                        if (vif.gpr_we) gpr_writes++;
                    end
                    if (vif.tohost_done) begin
                        done = 1;
                        if (vif.tohost_data != 32'd1)
                            `uvm_error("TOHOST",
                                       $sformatf("program failed with tohost=%08x",
                                                 vif.tohost_data))
                    end
                end
            end
            check_focus();
            `uvm_info("SYSTEM_SUMMARY",
                      $sformatf(
                          "focus=%0d pipeline=%0d retired=%0d writes=%0d func_cov=%.2f%% stage_cov=%.2f%% pipeline_cov=%.2f%%",
                          focus, `PIPELINE_STAGES, retired, gpr_writes,
                          retire_cg.get_inst_coverage(),
                          stage_cg.get_inst_coverage(),
                          pipeline_cg.get_inst_coverage()),
                      UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    `define ALKAID_FOCUS_TEST(TEST_CLASS, FOCUS_VALUE) \
        class TEST_CLASS extends alkaid_system_test; \
            `uvm_component_utils(TEST_CLASS) \
            function new(string name = `"TEST_CLASS`", \
                         uvm_component parent = null); \
                super.new(name, parent); \
                focus = FOCUS_VALUE; \
            endfunction \
        endclass

    `ALKAID_FOCUS_TEST(alkaid_ifu_test, FOCUS_IFU)
    `ALKAID_FOCUS_TEST(alkaid_idu_test, FOCUS_IDU)
    `ALKAID_FOCUS_TEST(alkaid_dispatch_test, FOCUS_DISPATCH)
    `ALKAID_FOCUS_TEST(alkaid_alu_test, FOCUS_ALU)
    `ALKAID_FOCUS_TEST(alkaid_muldiv_test, FOCUS_MULDIV)
    `ALKAID_FOCUS_TEST(alkaid_lsu_test, FOCUS_LSU)
    `ALKAID_FOCUS_TEST(alkaid_csr_clint_test, FOCUS_CSR_CLINT)
    `ALKAID_FOCUS_TEST(alkaid_wbu_test, FOCUS_WBU)
    `ALKAID_FOCUS_TEST(alkaid_core_system_test, FOCUS_SYSTEM)

    `undef ALKAID_FOCUS_TEST
endpackage
