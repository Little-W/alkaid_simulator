# Standalone Bare-Metal RV32IMAC + Sv32 Verification Firmware Makefile (Alkaid P8)

CROSS_COMPILE ?= riscv64-unknown-elf-
ENABLE_ZEXT   ?= 0

CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size

SW_DIR    := $(CURDIR)
BUILD_DIR := $(SW_DIR)/build

ZEXT_ARCH      := $(if $(filter 1,$(ENABLE_ZEXT)),_zba_zbb_zbc_zbs_zicond,)
ZEXT_TEST_ARCH := -march=rv32imac_zicsr_zba_zbb_zbc_zbs -mabi=ilp32 -mcmodel=medlow
ARCH_FLAGS     := -march=rv32imac_zicsr$(ZEXT_ARCH) -mabi=ilp32 -mcmodel=medlow
LDFLAGS        := $(ARCH_FLAGS) -nostdlib -nostartfiles -Wl,--gc-sections -T $(SW_DIR)/link.ld

SMOKE_ELF  := $(BUILD_DIR)/smoke_rv32imac.elf
SMOKE_BIN  := $(BUILD_DIR)/smoke_rv32imac.bin
SMOKE_DUMP := $(BUILD_DIR)/smoke_rv32imac.dump

SV32_ELF   := $(BUILD_DIR)/test_sv32_mmu.elf
SV32_BIN   := $(BUILD_DIR)/test_sv32_mmu.bin
SV32_DUMP  := $(BUILD_DIR)/test_sv32_mmu.dump

ZEXT_ELF   := $(BUILD_DIR)/test_zext_rv32.elf
ZEXT_BIN   := $(BUILD_DIR)/test_zext_rv32.bin
ZEXT_DUMP  := $(BUILD_DIR)/test_zext_rv32.dump

.PHONY: all smoke sv32 zext verify verify-no-fp verify-isa clean

all: smoke sv32 verify

smoke: $(SMOKE_BIN) $(SMOKE_DUMP)

sv32: $(SV32_BIN) $(SV32_DUMP)

zext: $(ZEXT_BIN) $(ZEXT_DUMP)

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

# --- RV32IMAC ISA Smoke Test ---
$(BUILD_DIR)/smoke_rv32imac.o: $(SW_DIR)/smoke_rv32imac.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(SMOKE_ELF): $(BUILD_DIR)/smoke_rv32imac.o $(SW_DIR)/link.ld
	$(CC) $(LDFLAGS) $(BUILD_DIR)/smoke_rv32imac.o -o $@
	$(SIZE) $@

$(SMOKE_BIN): $(SMOKE_ELF)
	$(OBJCOPY) -O binary $< $@

$(SMOKE_DUMP): $(SMOKE_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- Sv32 MMU & Privilege Test ---
$(BUILD_DIR)/test_sv32_mmu.o: $(SW_DIR)/test_sv32_mmu.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(SV32_ELF): $(BUILD_DIR)/test_sv32_mmu.o $(SW_DIR)/link.ld
	$(CC) $(LDFLAGS) $(BUILD_DIR)/test_sv32_mmu.o -o $@
	$(SIZE) $@

$(SV32_BIN): $(SV32_ELF)
	$(OBJCOPY) -O binary $< $@

$(SV32_DUMP): $(SV32_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- Z-Extension ISA Test (34 instructions) ---
$(BUILD_DIR)/test_zext_rv32.o: $(SW_DIR)/test_zext_rv32.S | $(BUILD_DIR)
	$(CC) $(ZEXT_TEST_ARCH) -c $< -o $@

$(ZEXT_ELF): $(BUILD_DIR)/test_zext_rv32.o $(SW_DIR)/link.ld
	$(CC) $(ZEXT_TEST_ARCH) -nostdlib -nostartfiles -Wl,--gc-sections -T $(SW_DIR)/link.ld $< -o $@
	$(SIZE) $@

$(ZEXT_BIN): $(ZEXT_ELF)
	$(OBJCOPY) -O binary $< $@

$(ZEXT_DUMP): $(ZEXT_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- Verification Checks ---
verify: verify-no-fp verify-isa

verify-no-fp: $(SMOKE_DUMP) $(SV32_DUMP)
	@for f in $(SMOKE_DUMP) $(SV32_DUMP); do \
		if grep -E '^[[:space:]]*[0-9a-f]+:[[:space:]]+[0-9a-f]+[[:space:]]+(c\.)?(flw|fld|fsw|fsd|fadd|fsub|fmul|fdiv|fsqrt|fmadd|fmsub|fnmadd|fnmsub|fsgnj|fmin|fmax|fcvt|fmv|feq|flt|fle|fclass)' $$f; then \
			echo "ERROR: Floating-point instructions found in $$f!"; \
			exit 1; \
		else \
			echo "OK: Zero FP instructions in $$f"; \
		fi; \
	done

verify-isa: $(SMOKE_DUMP) $(SV32_DUMP)
	@grep -qE '\bc\.jal\b' $(SMOKE_DUMP) || (echo "ERROR: c.jal missing from $(SMOKE_DUMP)" && exit 1)
	@grep -qE '\bmulh\b' $(SMOKE_DUMP) || (echo "ERROR: mulh missing from $(SMOKE_DUMP)" && exit 1)
	@grep -qE '\blr\.w\b' $(SMOKE_DUMP) || (echo "ERROR: lr.w missing from $(SMOKE_DUMP)" && exit 1)
	@grep -qE '\bsc\.w\b' $(SMOKE_DUMP) || (echo "ERROR: sc.w missing from $(SMOKE_DUMP)" && exit 1)
	@grep -qE 'csrrw.*satp|csrw.*satp' $(SV32_DUMP) || (echo "ERROR: satp write missing from $(SV32_DUMP)" && exit 1)
	@grep -qE '\bsfence\.vma\b' $(SV32_DUMP) || (echo "ERROR: sfence.vma missing from $(SV32_DUMP)" && exit 1)
	@echo "OK: Required RV32IMAC + Sv32 instructions verified in disassemblies"

clean:
	rm -rf $(BUILD_DIR)
