`ifndef ALKAID_TVIP_AXI_FULL_RAM_PKG_SV
`define ALKAID_TVIP_AXI_FULL_RAM_PKG_SV

package alkaid_tvip_axi_full_ram_pkg;
  import uvm_pkg::*;
  import tue_pkg::*;
  import tvip_axi_types_pkg::*;
  import tvip_axi_pkg::*;

  `include "uvm_macros.svh"
  `include "tue_macros.svh"

  class alkaid_axi_full_configuration extends tue_configuration;
    rand tvip_axi_configuration axi_cfg;

    constraint c_axi4_ram {
      axi_cfg.protocol               == TVIP_AXI4;
      axi_cfg.id_width               == 2;
      axi_cfg.address_width          == 32;
      axi_cfg.data_width             == 32;
      axi_cfg.max_burst_length       == 16;
      axi_cfg.qos_range[0]           == 0;
      axi_cfg.qos_range[1]           == 15;
      axi_cfg.response_ordering      == TVIP_AXI_IN_ORDER;
      axi_cfg.outstanding_responses  == 4;
      axi_cfg.enable_response_interleaving == 0;
    }

    function new(string name = "alkaid_axi_full_configuration");
      super.new(name);
      axi_cfg = tvip_axi_configuration::type_id::create("axi_cfg");
    endfunction

    `uvm_object_utils_begin(alkaid_axi_full_configuration)
      `uvm_field_object(axi_cfg, UVM_DEFAULT)
    `uvm_object_utils_end
  endclass

  class alkaid_axi_full_outstanding_sequence extends tvip_axi_master_sequence_base;
    function new(string name = "alkaid_axi_full_outstanding_sequence");
      super.new(name);
      set_automatic_phase_objection(1);
    endfunction

    task body();
      tvip_axi_master_item writes[$];
      tvip_axi_master_item reads[$];
      tvip_axi_item response;

      // These four bursts are issued before waiting for any B response.  The
      // AXI RAM must accept their descriptors and retain distinct IDs.
      for (int i = 0; i < 4; ++i) begin
        tvip_axi_master_item write_item;
        `tue_do_with(write_item, {
          access_type  == TVIP_AXI_WRITE_ACCESS;
          id           == i;
          address      == (32'h0000_0040 + (i * 32));
          burst_size   == 4;
          burst_length == 4;
          burst_type   == TVIP_AXI_INCREMENTING_BURST;
          need_response == 1;
        })
        writes.push_back(write_item);
      end
      foreach (writes[i]) writes[i].wait_for_done();

      for (int i = 0; i < 4; ++i) begin
        tvip_axi_master_item read_item;
        `tue_do_with(read_item, {
          access_type  == TVIP_AXI_READ_ACCESS;
          id           == i;
          address      == writes[i].address;
          burst_size   == writes[i].burst_size;
          burst_length == writes[i].burst_length;
          burst_type   == TVIP_AXI_INCREMENTING_BURST;
          need_response == 1;
        })
        reads.push_back(read_item);
      end

      foreach (reads[i]) begin
        get_response(response, reads[i].get_transaction_id());
        for (int beat = 0; beat < writes[i].burst_length; ++beat) begin
          for (int byte_index = 0; byte_index < 4; ++byte_index) begin
            if (writes[i].strobe[beat][byte_index] &&
                (writes[i].data[beat][8*byte_index+:8] !=
                 response.data[beat][8*byte_index+:8])) begin
              `uvm_error("AXI_FULL_DATA", $sformatf(
                "id=%0d beat=%0d byte=%0d write=%02x read=%02x",
                i, beat, byte_index,
                writes[i].data[beat][8*byte_index+:8],
                response.data[beat][8*byte_index+:8]))
            end
          end
        end
      end
    endtask

    `uvm_object_utils(alkaid_axi_full_outstanding_sequence)
  endclass

  class alkaid_axi_full_ram_test extends tue_test #(
    .CONFIGURATION(alkaid_axi_full_configuration)
  );
    tvip_axi_master_agent master_agent;

    function new(string name = "alkaid_axi_full_ram_test", uvm_component parent = null);
      super.new(name, parent);
    endfunction

    function void create_configuration();
      super.create_configuration();
      if (!uvm_config_db #(tvip_axi_vif)::get(null, "", "vif", configuration.axi_cfg.vif)) begin
        `uvm_fatal(get_name(), "missing AXI VIP virtual interface")
      end
      if (!configuration.randomize()) begin
        `uvm_fatal(get_name(), "AXI VIP configuration randomization failed")
      end
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      master_agent = tvip_axi_master_agent::type_id::create("master_agent", this);
      master_agent.set_configuration(configuration.axi_cfg);
    endfunction

    function void end_of_elaboration_phase(uvm_phase phase);
      super.end_of_elaboration_phase(phase);
      uvm_config_db #(uvm_object_wrapper)::set(
        master_agent.sequencer, "main_phase", "default_sequence",
        alkaid_axi_full_outstanding_sequence::type_id::get()
      );
    endfunction

    `uvm_component_utils(alkaid_axi_full_ram_test)
  endclass
endpackage

`endif
