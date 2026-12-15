ROOT_DIR     := $(abspath ../..)
COREMARK_DIR := $(ROOT_DIR)/deps/software-level/test/coremark
BUILD_DIR    := $(CURDIR)/build
SRC_STAGE    := $(BUILD_DIR)/src
CROSS        ?= $(shell command -v riscv64-unknown-elf-gcc >/dev/null 2>&1 && echo riscv64-unknown-elf- || echo riscv64-linux-gnu-)
CC           := $(CROSS)gcc

ITERATIONS   ?= 1
CPU_FREQ_HZ  ?= 100000000ULL

CFLAGS := -march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany -O3 \
          -ffreestanding -nostdlib -static -Wl,--build-id=none \
          -fno-common -funroll-loops -finline-functions --param max-inline-insns-auto=20 \
          -falign-functions=4 -falign-jumps=4 -falign-loops=4 \
          -I$(CURDIR) -I$(SRC_STAGE) \
          -DITERATIONS=$(ITERATIONS) -DCPU_FREQ_HZ=$(CPU_FREQ_HZ) \
          -DFLAGS_STR="\"-O3 -march=rv64imac_zicsr -mabi=lp64\""

STAGE_SRCS := $(SRC_STAGE)/core_list_join.c \
              $(SRC_STAGE)/core_main.c \
              $(SRC_STAGE)/core_matrix.c \
              $(SRC_STAGE)/core_state.c \
              $(SRC_STAGE)/core_util.c

TARGET := $(BUILD_DIR)/coremark_linux

.PHONY: all clean

all: $(TARGET)

$(SRC_STAGE)/.stamped: $(COREMARK_DIR)/coremark.h $(CURDIR)/core_portme.h
	@mkdir -p $(SRC_STAGE)
	cp $(COREMARK_DIR)/core_list_join.c $(COREMARK_DIR)/core_main.c \
	   $(COREMARK_DIR)/core_matrix.c $(COREMARK_DIR)/core_state.c \
	   $(COREMARK_DIR)/core_util.c $(COREMARK_DIR)/coremark.h $(SRC_STAGE)/
	sed -i -e '/sys_defs\.h/d' -e '/#define ee_printf xprintf/d' $(SRC_STAGE)/coremark.h
	cp $(CURDIR)/core_portme.h $(SRC_STAGE)/core_portme.h
	@touch $@

$(TARGET): $(SRC_STAGE)/.stamped $(CURDIR)/core_portme.c $(CURDIR)/Makefile
	@mkdir -p $(BUILD_DIR)
	$(CC) $(CFLAGS) $(STAGE_SRCS) $(CURDIR)/core_portme.c -lgcc -o $@
	gzip -9 -c $@ | base64 -w 76 > $(BUILD_DIR)/coremark_linux.gz.b64

clean:
	rm -rf $(BUILD_DIR)
