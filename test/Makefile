PROJECT_ROOT := ..

TB := tb_exu_lsu_cache.sv
VEXE := Vtb_exu_lsu_cache
TB_OUTSTANDING := tb_exu_lsu_cache_outstanding.sv
VEXE_OUTSTANDING := Vtb_exu_lsu_cache_outstanding
M_DIR := obj_dir
M_DIR_OUTSTANDING := obj_dir_outstanding

TB_IF := exu_lsu_stream_if.sv
TB_AXI_IF := axi_lite_if.sv
TB_SRAM := axi_lite_sram.sv

LSU_DUT := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/core/exu_lsu.sv
CACHE_DUT := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/axi_lite_wb_cache_4way.sv
CACHE_CTRL := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/axi_lite_wb_cache_ctrl.sv
CACHE_FETCH := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/axi_lite_cache_fetch.sv
CACHE_PDRAM_ASYNC := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/gnrl_ram_pseudo_dual_async.sv
CACHE_RAM_AXI := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/gnrl_ram_pseudo_dual_axi.sv
CACHE_PDRAM_CTRL := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/pdram_axi_controller.sv
CACHE_PDRAM_RAM := $(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/utils/gnrl_ram_pseudo_dual.sv

INCLUDES := \
	-I. \
	-I$(PROJECT_ROOT)/deps/hardware-level/src/alkaid/rtl/core

VERILATOR_FLAGS := -sv -Wall --trace --timing \
	-Wno-fatal \
	-Wno-INITIALDLY \
	-Wno-UNUSEDSIGNAL -Wno-UNUSED

SRCS := \
	$(TB) \
	$(TB_IF) \
	$(TB_AXI_IF) \
	$(TB_SRAM) \
	$(LSU_DUT) \
	$(CACHE_DUT) \
	$(CACHE_CTRL) \
	$(CACHE_FETCH) \
	$(CACHE_PDRAM_ASYNC) \
	$(CACHE_RAM_AXI) \
	$(CACHE_PDRAM_CTRL) \
	$(CACHE_PDRAM_RAM)

SRCS_OUTSTANDING := \
	$(TB_OUTSTANDING) \
	$(TB_IF) \
	$(TB_AXI_IF) \
	$(TB_SRAM) \
	$(LSU_DUT) \
	$(CACHE_DUT) \
	$(CACHE_CTRL) \
	$(CACHE_FETCH) \
	$(CACHE_PDRAM_ASYNC) \
	$(CACHE_RAM_AXI) \
	$(CACHE_PDRAM_CTRL) \
	$(CACHE_PDRAM_RAM)

all: run

build: $(SRCS)
	verilator $(VERILATOR_FLAGS) $(INCLUDES) --top-module tb_exu_lsu_cache --Mdir $(M_DIR) --binary $(SRCS) -o $(VEXE)

build_outstanding: $(SRCS_OUTSTANDING)
	verilator $(VERILATOR_FLAGS) $(INCLUDES) --top-module tb_exu_lsu_cache_outstanding --Mdir $(M_DIR_OUTSTANDING) --binary $(SRCS_OUTSTANDING) -o $(VEXE_OUTSTANDING)

run: build
	./$(M_DIR)/$(VEXE)

run_outstanding: build_outstanding
	./$(M_DIR_OUTSTANDING)/$(VEXE_OUTSTANDING)

wave: run
	gtkwave wave_exu_lsu_cache.vcd

clean:
	rm -rf obj_dir obj_dir_outstanding *.vcd

.PHONY: all build build_outstanding run run_outstanding clean wave
