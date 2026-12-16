# Standalone Bare-Metal RV64IMAC Verification Firmware Makefile (Alkaid P8)

CROSS_COMPILE ?= riscv64-unknown-elf-
ENABLE_ZEXT   ?= 0
OPT_LEVEL     ?= -O3

CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size

SW_DIR       := $(CURDIR)
REPO_ROOT    := $(abspath $(SW_DIR)/../../..)
COREMARK_DIR := $(REPO_ROOT)/deps/software-level/test/coremark
BUILD_DIR    := $(SW_DIR)/build

PICOLIBC_INC := /usr/lib/picolibc/riscv64-unknown-elf/include
PICOLIBC_OPT := $(if $(and $(filter riscv64-unknown-elf-,$(CROSS_COMPILE)),$(wildcard $(PICOLIBC_INC)/stdint.h)),-isystem $(PICOLIBC_INC),)
LIBGCC       := $(shell $(CC) -march=rv64imac -mabi=lp64 -print-libgcc-file-name)

ZEXT_ARCH    := $(if $(filter 1,$(ENABLE_ZEXT)),_zba_zbb_zbc_zbs_zicond,)
ZEXT_TEST_ARCH := -march=rv64imac_zicsr_zba_zbb_zbc_zbs -mabi=lp64 -mcmodel=medany
ARCH_FLAGS   := -march=rv64imac_zicsr$(ZEXT_ARCH) -mabi=lp64 -mcmodel=medany
LDFLAGS      := $(ARCH_FLAGS) -nostdlib -nostartfiles -Wl,--gc-sections -T $(SW_DIR)/link.ld
LDLIBS       := $(LIBGCC)

# CoreMark compiler flags (pure integer RV64IMAC[Z*], ITERATIONS=1)
COREMARK_CFLAGS := $(ARCH_FLAGS) $(OPT_LEVEL) -funroll-loops -finline-functions \
                   -ffreestanding -fno-builtin -fno-common -ffunction-sections -fdata-sections \
                   -DITERATIONS=1 -DPERFORMANCE_RUN=1 \
                   -I$(SW_DIR)/coremark_p8 -I$(COREMARK_DIR) $(PICOLIBC_OPT) \
                   -include $(SW_DIR)/coremark_p8/core_portme.h

COREMARK_SRCS := \
	$(COREMARK_DIR)/core_list_join.c \
	$(COREMARK_DIR)/core_main.c \
	$(COREMARK_DIR)/core_matrix.c \
	$(COREMARK_DIR)/core_state.c \
	$(COREMARK_DIR)/core_util.c

COREMARK_OBJS := \
	$(BUILD_DIR)/crt0.o \
	$(BUILD_DIR)/core_portme.o \
	$(patsubst $(COREMARK_DIR)/%.c,$(BUILD_DIR)/%.o,$(COREMARK_SRCS))

SMOKE_ELF    := $(BUILD_DIR)/smoke_rv64imac.elf
SMOKE_BIN    := $(BUILD_DIR)/smoke_rv64imac.bin
SMOKE_DUMP   := $(BUILD_DIR)/smoke_rv64imac.dump

ZEXT_ELF     := $(BUILD_DIR)/test_zext_rv64.elf
ZEXT_BIN     := $(BUILD_DIR)/test_zext_rv64.bin
ZEXT_DUMP    := $(BUILD_DIR)/test_zext_rv64.dump

COREMARK_ELF  := $(BUILD_DIR)/coremark_p8.elf
COREMARK_BIN  := $(BUILD_DIR)/coremark_p8.bin
COREMARK_DUMP := $(BUILD_DIR)/coremark_p8.dump

.PHONY: all smoke zext coremark verify-no-fp clean

all: smoke coremark verify-no-fp

smoke: $(SMOKE_BIN) $(SMOKE_DUMP)

zext: $(ZEXT_BIN) $(ZEXT_DUMP)

coremark: $(COREMARK_BIN) $(COREMARK_DUMP)

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

# --- ISA Smoke Test ---
$(BUILD_DIR)/smoke_rv64imac.o: $(SW_DIR)/smoke_rv64imac.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(SMOKE_ELF): $(BUILD_DIR)/smoke_rv64imac.o $(SW_DIR)/link.ld
	$(CC) $(LDFLAGS) $(BUILD_DIR)/smoke_rv64imac.o -o $@
	$(SIZE) $@

$(SMOKE_BIN): $(SMOKE_ELF)
	$(OBJCOPY) -O binary $< $@

$(SMOKE_DUMP): $(SMOKE_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- Z-Extension ISA Test (45 instructions) ---
$(BUILD_DIR)/test_zext_rv64.o: $(SW_DIR)/test_zext_rv64.S | $(BUILD_DIR)
	$(CC) $(ZEXT_TEST_ARCH) -c $< -o $@

$(ZEXT_ELF): $(BUILD_DIR)/test_zext_rv64.o $(SW_DIR)/link.ld
	$(CC) $(ZEXT_TEST_ARCH) -nostdlib -nostartfiles -Wl,--gc-sections -T $(SW_DIR)/link.ld $< -o $@
	$(SIZE) $@

$(ZEXT_BIN): $(ZEXT_ELF)
	$(OBJCOPY) -O binary $< $@

$(ZEXT_DUMP): $(ZEXT_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- CoreMark P8 (ITERATIONS=1) ---
$(BUILD_DIR)/crt0.o: $(SW_DIR)/crt0.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(BUILD_DIR)/core_portme.o: $(SW_DIR)/coremark_p8/core_portme.c $(SW_DIR)/coremark_p8/core_portme.h | $(BUILD_DIR)
	$(CC) $(COREMARK_CFLAGS) -c $< -o $@

$(BUILD_DIR)/%.o: $(COREMARK_DIR)/%.c $(SW_DIR)/coremark_p8/core_portme.h | $(BUILD_DIR)
	$(CC) $(COREMARK_CFLAGS) -c $< -o $@

$(COREMARK_ELF): $(COREMARK_OBJS) $(SW_DIR)/link.ld
	$(CC) $(LDFLAGS) $(COREMARK_OBJS) $(LDLIBS) -o $@
	$(SIZE) $@

$(COREMARK_BIN): $(COREMARK_ELF)
	$(OBJCOPY) -O binary $< $@

$(COREMARK_DUMP): $(COREMARK_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- Verify zero FP instructions in both binaries ---
verify-no-fp: $(SMOKE_DUMP) $(COREMARK_DUMP)
	@for f in $(SMOKE_DUMP) $(COREMARK_DUMP); do \
		if grep -E '^[[:space:]]*[0-9a-f]+:[[:space:]]+[0-9a-f]+[[:space:]]+(c\.)?(flw|fld|fsw|fsd|fadd|fsub|fmul|fdiv|fsqrt|fmadd|fmsub|fnmadd|fnmsub|fsgnj|fmin|fmax|fcvt|fmv|feq|flt|fle|fclass)' $$f; then \
			echo "ERROR: Floating-point instructions found in $$f!"; \
			exit 1; \
		else \
			echo "OK: Zero FP instructions in $$f"; \
		fi; \
	done

clean:
	rm -rf $(BUILD_DIR)
