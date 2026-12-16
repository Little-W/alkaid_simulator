SHELL := /bin/bash

REPO_ROOT := $(abspath ../..)
P8_DIR    := $(REPO_ROOT)/deps/hardware-level/src/alkaid/rtl/core/p8
SW_BUILD  := $(abspath sw/build)

VERILATOR ?= verilator
OBJ_DIR   := $(abspath obj_dir)
SIM_BIN   := $(OBJ_DIR)/Vp8_core_top
TB_SRC    := $(abspath tb_p8_core.cpp)

# Order p8_pkg.sv first, then all remaining P8 modules
P8_PKG    := $(P8_DIR)/p8_pkg.sv
P8_SRCS   := $(P8_PKG) $(filter-out $(P8_PKG) $(P8_DIR)/p8_soc_wrapper.sv, $(sort $(wildcard $(P8_DIR)/*.sv)))

VFLAGS := --cc --exe --build -j 0 \
          -O3 --x-assign 0 --x-initial unique \
          --trace \
          -Wno-DECLFILENAME \
          -I$(P8_DIR) \
          --top-module p8_core_top \
          --Mdir $(OBJ_DIR) \
          -CFLAGS "-O3 -std=c++17"

.PHONY: all build run-smoke run-coremark clean

all: build

build: $(SIM_BIN)

$(SIM_BIN): $(P8_SRCS) $(TB_SRC)
	$(VERILATOR) $(VFLAGS) $(P8_SRCS) $(TB_SRC)

run-smoke: $(SIM_BIN)
	$(SIM_BIN) --bin $(SW_BUILD)/smoke_rv64imac.bin --max-cycles 200000

run-coremark: $(SIM_BIN)
	$(SIM_BIN) --bin $(SW_BUILD)/coremark_p8.bin --max-cycles 2000000

clean:
	rm -rf $(OBJ_DIR) *.vcd
