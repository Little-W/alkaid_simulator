# High-Intensity Hazard Verification Suite + RISCV-DV Random Regression Makefile (Alkaid P8)

CROSS_COMPILE ?= riscv64-unknown-elf-
CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size
PYTHON  := python3

DV_DIR    := $(CURDIR)
SW_DIR    := $(abspath $(DV_DIR)/../sw)
BUILD_DIR := $(DV_DIR)/build
SIM_BIN   := $(abspath $(DV_DIR)/../obj_dir/Vp8_core_top)

LINK_LD    := $(SW_DIR)/link.ld
ARCH_FLAGS := -march=rv64imac_zicsr_zifencei -mabi=lp64 -mcmodel=medany
LDFLAGS    := $(ARCH_FLAGS) -nostdlib -nostartfiles -Wl,--gc-sections -T $(LINK_LD)

SEEDS     := 0 1 2 3 4 5 6 7 8 9
RAND_BINS := $(foreach s,$(SEEDS),$(BUILD_DIR)/rand_seed_$(s).bin)
RAND_SRCS := $(foreach s,$(SEEDS),$(BUILD_DIR)/rand_seed_$(s).S)

HAZARD_ELF  := $(BUILD_DIR)/hazard_stress.elf
HAZARD_BIN  := $(BUILD_DIR)/hazard_stress.bin
HAZARD_DUMP := $(BUILD_DIR)/hazard_stress.dump

.PHONY: all hazard rand run clean
.PRECIOUS: $(BUILD_DIR)/rand_seed_%.S $(BUILD_DIR)/rand_seed_%.o $(BUILD_DIR)/rand_seed_%.elf

all: hazard rand

hazard: $(HAZARD_BIN) $(HAZARD_DUMP)

rand: $(RAND_BINS)

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

# --- Directed High-Intensity Hazard Stress Suite ---
$(BUILD_DIR)/hazard_stress.o: $(DV_DIR)/hazard_stress.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(HAZARD_ELF): $(BUILD_DIR)/hazard_stress.o $(LINK_LD)
	$(CC) $(LDFLAGS) $< -o $@
	@$(SIZE) $@

$(HAZARD_BIN): $(HAZARD_ELF)
	$(OBJCOPY) -O binary $< $@

$(HAZARD_DUMP): $(HAZARD_ELF)
	$(OBJDUMP) -d -M numeric,no-aliases $< > $@

# --- RISCV-DV-Style Random RV64IMAC Seeds (0..9) ---
$(BUILD_DIR)/rand_seed_%.S: $(DV_DIR)/gen_riscv_dv.py | $(BUILD_DIR)
	$(PYTHON) $(DV_DIR)/gen_riscv_dv.py --seed $* --out $@

$(BUILD_DIR)/rand_seed_%.o: $(BUILD_DIR)/rand_seed_%.S | $(BUILD_DIR)
	$(CC) $(ARCH_FLAGS) -c $< -o $@

$(BUILD_DIR)/rand_seed_%.elf: $(BUILD_DIR)/rand_seed_%.o $(LINK_LD)
	$(CC) $(LDFLAGS) $< -o $@

$(BUILD_DIR)/rand_seed_%.bin: $(BUILD_DIR)/rand_seed_%.elf
	$(OBJCOPY) -O binary $< $@

# --- Run All DV Tests on Vp8_core_top ---
run: all
	@pass=0; fail=0; \
	for bin in $(HAZARD_BIN) $(RAND_BINS); do \
		name=$$(basename $$bin); \
		echo "=== Running $$name ==="; \
		if $(SIM_BIN) --bin $$bin --max-cycles 500000; then \
			pass=$$((pass + 1)); \
		else \
			echo ">>> FAILED: $$name"; \
			fail=$$((fail + 1)); \
		fi; \
	done; \
	echo "========================================="; \
	echo "DV Regression Summary: PASS=$$pass FAIL=$$fail TOTAL=$$((pass + fail))"; \
	echo "========================================="; \
	test $$fail -eq 0

clean:
	rm -rf $(BUILD_DIR)
