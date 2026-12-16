# ============================================================================
# Alkaid P8 RV32IMAC + Sv32 Verilator Verification Makefile
#
# Builds & runs p8_soc_wrapper (default) with:
#   -DXLEN=32 -DBUS_DATA_WIDTH=$(BUS_DATA_WIDTH) -DALKAID_ENABLE_MMU_SV32
# Supports BUS_DATA_WIDTH=32 (default), 64, or 128 in isolated obj_dirs.
# ============================================================================

SHELL := /bin/bash

REPO_ROOT := $(abspath ../..)
RTL_DIR   := $(REPO_ROOT)/deps/hardware-level/src/alkaid/rtl
P8_DIR    := $(RTL_DIR)/core/p8
SW_DIR    := $(abspath sw)
SW_BUILD  := $(SW_DIR)/build

VERILATOR      ?= verilator
VERILATOR_JOBS ?= $(shell nproc 2>/dev/null || echo 4)

# Top module & decoupled AXI4 data bus width (32 | 64 | 128)
TOP_MODULE     ?= p8_soc_wrapper
BUS_DATA_WIDTH ?= 32
ENABLE_ZEXT    ?= 0
ZEXT_DEFS      := $(if $(filter 1,$(ENABLE_ZEXT)),-DALKAID_ENABLE_ZBA=1 -DALKAID_ENABLE_ZBB=1 -DALKAID_ENABLE_ZBS=1 -DALKAID_ENABLE_ZBC=1 -DALKAID_ENABLE_ZICOND=1,)
OBJ_DIR        := $(abspath obj_dir_$(TOP_MODULE)_axi$(BUS_DATA_WIDTH)$(if $(filter 1,$(ENABLE_ZEXT)),_zext,))
SIM_BIN        := $(OBJ_DIR)/V$(TOP_MODULE)

TB_SRC         := $(abspath tb_p8_rv32.cpp)

# RV32IMAC + Sv32 feature defines
RV32_DEFINES := \
	-DXLEN=32 \
	-DBUS_DATA_WIDTH=$(BUS_DATA_WIDTH) \
	-DALKAID_ENABLE_MMU_SV32 \
	-DALKAID_ENABLE_A \
	-DALKAID_ENABLE_C \
	-DALKAID_ENABLE_SUPERVISOR \
	-DALKAID_ENABLE_P8

# Top-level parameter overrides
TOP_PARAMS :=
ifeq ($(TOP_MODULE),p8_soc_wrapper)
TOP_PARAMS += -GXLEN=32 -GP_AXI_DATA_W=$(BUS_DATA_WIDTH)
endif

# Order p8_pkg.sv first, then remaining P8 modules
P8_PKG       := $(P8_DIR)/p8_pkg.sv
P8_CORE_SRCS := $(P8_PKG) $(filter-out $(P8_PKG) $(P8_DIR)/p8_soc_wrapper.sv, $(sort $(wildcard $(P8_DIR)/*.sv)))
P8_SOC_SRCS  := $(P8_PKG) $(filter-out $(P8_PKG), $(sort $(wildcard $(P8_DIR)/*.sv))) \
                $(sort $(wildcard $(RTL_DIR)/mmu/*.sv $(RTL_DIR)/mmu/*.v))

INCDIRS := \
	-I$(P8_DIR) \
	-I$(RTL_DIR)/core \
	-I$(RTL_DIR)/mmu \
	-I$(RTL_DIR)/utils

ifeq ($(TOP_MODULE),p8_soc_wrapper)
RTL_SRCS := $(P8_SOC_SRCS)
else
RTL_SRCS := $(P8_CORE_SRCS)
endif

VFLAGS := --cc --exe --build -j $(VERILATOR_JOBS) \
          --sv \
          -O3 --x-assign 0 --x-initial unique \
          --trace \
          -Wno-DECLFILENAME \
          $(RV32_DEFINES) \
          $(ZEXT_DEFS) \
          $(TOP_PARAMS) \
          $(INCDIRS) \
          --top-module $(TOP_MODULE) \
          --Mdir $(OBJ_DIR) \
          -CFLAGS "-O3 -std=c++17 -DXLEN=32 -DBUS_DATA_WIDTH=$(BUS_DATA_WIDTH)"

SMOKE_MAX_CYCLES ?= 200000
SV32_MAX_CYCLES  ?= 400000

.PHONY: all sw build build-core build-soc run-smoke run-sv32 run-zext run-all clean clean-all

all: sw build

sw:
	$(MAKE) -C $(SW_DIR) all

build: $(SIM_BIN)

build-core:
	$(MAKE) TOP_MODULE=p8_core_top build

build-soc:
	$(MAKE) TOP_MODULE=p8_soc_wrapper build

$(SIM_BIN): $(RTL_SRCS) $(TB_SRC)
	$(VERILATOR) $(VFLAGS) $(RTL_SRCS) $(TB_SRC)

run-smoke: sw $(SIM_BIN)
	$(SIM_BIN) --bin $(SW_BUILD)/smoke_rv32imac.bin --max-cycles $(SMOKE_MAX_CYCLES)

run-sv32: sw $(SIM_BIN)
	$(SIM_BIN) --bin $(SW_BUILD)/test_sv32_mmu.bin --max-cycles $(SV32_MAX_CYCLES)

run-zext: $(SIM_BIN)
	$(MAKE) -C $(SW_DIR) zext
	$(SIM_BIN) --bin $(SW_BUILD)/test_zext_rv32.bin --max-cycles $(SMOKE_MAX_CYCLES)

run-all: run-smoke run-sv32

clean:
	rm -rf obj_dir_* *.vcd

clean-all: clean
	$(MAKE) -C $(SW_DIR) clean
