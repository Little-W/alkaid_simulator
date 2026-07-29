// Alkaid-specific riscv-dv generator configuration.
//
// The upstream defaults allocate more than 100 KiB of data pages and stacks.
// The default Alkaid RTL configuration has a 64 KiB DTCM, so keep all generated
// writable sections comfortably inside that physical memory.
class alkaid_instr_gen_config extends riscv_instr_gen_config;
  `uvm_object_utils(alkaid_instr_gen_config)

  function new(string name = "alkaid_instr_gen_config");
    super.new(name);
    mem_region = '{
      '{name:"region_0", size_in_bytes:4096,  xwr:3'b111},
      '{name:"region_1", size_in_bytes:16384, xwr:3'b111}
    };
    amo_region = '{
      '{name:"amo_0", size_in_bytes:64, xwr:3'b111}
    };
    s_mem_region = '{
      '{name:"s_region_0", size_in_bytes:2048, xwr:3'b111},
      '{name:"s_region_1", size_in_bytes:2048, xwr:3'b111}
    };
    stack_len = 2048;
    kernel_stack_len = 1024;
  endfunction
endclass

// Exercise writable machine CSRs whose storage-enable paths are otherwise
// difficult to hit with a stable Spike/RTL differential test.  Writing zero
// through x0 avoids introducing counter or interrupt side effects while still
// proving that the architectural CSR instruction reaches each implemented
// register's write-enable path.
class alkaid_csr_line_coverage_stream extends riscv_directed_instr_stream;
  `uvm_object_utils(alkaid_csr_line_coverage_stream)
  `uvm_object_new

  function automatic riscv_csr_instr make_csr_write(
      string name, privileged_reg_t csr);
    riscv_csr_instr instr;
    instr = riscv_csr_instr::type_id::create(name);
    instr.instr_name = CSRRW;
    instr.category = CSR;
    instr.group = RV32I;
    instr.format = R_FORMAT;
    instr.csr = csr;
    instr.rd = ZERO;
    instr.rs1 = ZERO;
    instr.write_csr = 1'b1;
    return instr;
  endfunction

  function void post_randomize();
    instr_list.push_back(make_csr_write(
        "write_mcountinhibit", MCOUNTINHIBIT));
    instr_list.push_back(make_csr_write("write_mtval", MTVAL));
    instr_list.push_back(make_csr_write("write_mip", MIP));
    super.post_randomize();
  endfunction
endclass
