# ============================================================================
# Makefile for Alkaid Sv39 Coalesced Multi-Page TLB & PTW Standalone Unit TB
# ============================================================================

RTL_DIR   := ../../deps/hardware-level/src/alkaid/rtl/mmu
RTL_SRCS  := \
	$(RTL_DIR)/mmu_l1_tlb.sv \
	$(RTL_DIR)/mmu_l2_stlb.sv \
	$(RTL_DIR)/mmu_ptw.sv \
	$(RTL_DIR)/mmu_top.sv

VERILATOR ?= verilator
CXXFLAGS  := -O2 -std=c++17 -Wall -Wextra

.PHONY: all lint build run clean

all: lint run

lint:
	$(VERILATOR) --lint-only --no-timing -Wall -I$(RTL_DIR) --top-module mmu_top $(RTL_SRCS)
	$(VERILATOR) --lint-only --no-timing -Wall -GENABLE_TLB_COALESCING=0 -I$(RTL_DIR) --top-module mmu_top $(RTL_SRCS)

obj_dir_coal1/Vmmu_top: $(RTL_SRCS) $(RTL_DIR)/mmu_pkg.svh tb_mmu_unit.cpp
	$(VERILATOR) --cc --exe --build --no-timing -Wall -j 0 \
		-Mdir obj_dir_coal1 \
		-GENABLE_TLB_COALESCING=1 \
		-I$(RTL_DIR) \
		--top-module mmu_top \
		-CFLAGS "$(CXXFLAGS) -DCOALESCING_MODE=1" \
		$(RTL_SRCS) tb_mmu_unit.cpp

obj_dir_coal0/Vmmu_top: $(RTL_SRCS) $(RTL_DIR)/mmu_pkg.svh tb_mmu_unit.cpp
	$(VERILATOR) --cc --exe --build --no-timing -Wall -j 0 \
		-Mdir obj_dir_coal0 \
		-GENABLE_TLB_COALESCING=0 \
		-I$(RTL_DIR) \
		--top-module mmu_top \
		-CFLAGS "$(CXXFLAGS) -DCOALESCING_MODE=0" \
		$(RTL_SRCS) tb_mmu_unit.cpp

build: obj_dir_coal1/Vmmu_top obj_dir_coal0/Vmmu_top

run: build
	@echo "================================================================="
	@echo " Running Sv39 MMU Unit Tests (ENABLE_TLB_COALESCING = 1)"
	@echo "================================================================="
	./obj_dir_coal1/Vmmu_top
	@echo ""
	@echo "================================================================="
	@echo " Running Sv39 MMU A/B Baseline (ENABLE_TLB_COALESCING = 0)"
	@echo "================================================================="
	./obj_dir_coal0/Vmmu_top

clean:
	rm -rf obj_dir_coal1 obj_dir_coal0
