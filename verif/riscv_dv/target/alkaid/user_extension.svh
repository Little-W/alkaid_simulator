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
