package alkaid_riscv_dv_test_pkg;
  import uvm_pkg::*;
  import riscv_instr_pkg::*;
  import riscv_instr_test_pkg::*;

  // Install the smaller Alkaid memory configuration before the upstream base
  // test creates its riscv_instr_gen_config object in build_phase.
  class alkaid_riscv_instr_base_test extends riscv_instr_base_test;
    `uvm_component_utils(alkaid_riscv_instr_base_test)

    function new(string name = "alkaid_riscv_instr_base_test",
                 uvm_component parent = null);
      super.new(name, parent);
      riscv_instr_gen_config::type_id::set_type_override(
          alkaid_instr_gen_config::get_type());
    endfunction
  endclass

  class alkaid_riscv_rand_instr_test extends riscv_rand_instr_test;
    `uvm_component_utils(alkaid_riscv_rand_instr_test)

    function new(string name = "alkaid_riscv_rand_instr_test",
                 uvm_component parent = null);
      super.new(name, parent);
      riscv_instr_gen_config::type_id::set_type_override(
          alkaid_instr_gen_config::get_type());
    endfunction
  endclass

  // LSU stress is intentionally RV32I-only.  Long-latency M operations are
  // covered by the arithmetic suite and by the dedicated module UVM tests;
  // excluding them here isolates load/store ordering and byte-lane behavior.
  class alkaid_riscv_load_store_test extends riscv_instr_base_test;
    `uvm_component_utils(alkaid_riscv_load_store_test)

    function new(string name = "alkaid_riscv_load_store_test",
                 uvm_component parent = null);
      super.new(name, parent);
      riscv_instr_gen_config::type_id::set_type_override(
          alkaid_instr_gen_config::get_type());
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      riscv_instr_pkg::unsupported_instr = '{
        MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU
      };
    endfunction
  endclass

  // Keep the Spike/RTL architectural signature deterministic.  Cycle, time
  // and retired-instruction counters are implemented and are covered by
  // directed CSR tests, but their read values necessarily differ between an
  // instruction-set simulator and a cycle-accurate RTL implementation.
  class alkaid_riscv_csr_stable_test
      extends alkaid_riscv_instr_base_test;
    `uvm_component_utils(alkaid_riscv_csr_stable_test)

    function new(string name = "alkaid_riscv_csr_stable_test",
                 uvm_component parent = null);
      super.new(name, parent);
      // Keep this differential stream focused on CSR architectural state.
      // P3 intentionally uses a compact interlocked writeback path; mixing
      // long-latency M operations into the CSR stream obscures CSR failures
      // with unrelated producer-order stress.  M extension behavior is
      // covered independently by the arithmetic suite and MUL/DIV tests.
      riscv_instr_pkg::unsupported_instr = '{
        MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU
      };
    endfunction

    virtual function void apply_directed_instr();
      for (int i = riscv_csr_instr::include_reg.size() - 1;
           i >= 0; i--) begin
        if (riscv_csr_instr::include_reg[i] inside {
              CYCLE, TIME, INSTRET,
              CYCLEH, TIMEH, INSTRETH,
              MCYCLE, MINSTRET, MCYCLEH, MINSTRETH
            }) begin
          riscv_csr_instr::include_reg.delete(i);
        end
      end
      asm_gen.add_directed_instr_stream(
          "alkaid_csr_line_coverage_stream", 1);
    endfunction
  endclass
endpackage
