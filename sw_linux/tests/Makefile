# Alkaid Linux SoC Phase 1 / Phase 2 / Phase 3 Test Suite Makefile
CROSS_COMPILE ?= riscv64-unknown-elf-
CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump

ARCH    := rv64imac_zicsr_zifencei
ABI     := lp64
CFLAGS  := -march=$(ARCH) -mabi=$(ABI) -mcmodel=medany -static -nostdlib -nostartfiles -O2 -I.
EXTRA_CFLAGS ?=

BUILD   := build

BARE_TESTS  := test_priv_msu test_sv39_tlb
SMODE_TESTS := test_sbi_smode

ALL_ELFS := $(addprefix $(BUILD)/,$(addsuffix .elf,$(BARE_TESTS) $(SMODE_TESTS)))
ALL_BINS := $(addprefix $(BUILD)/,$(addsuffix .bin,$(BARE_TESTS) $(SMODE_TESTS)))
ALL_DUMPS := $(addprefix $(BUILD)/,$(addsuffix .dump,$(BARE_TESTS) $(SMODE_TESTS)))

.PHONY: all clean qemu-test

all: $(BUILD) $(ALL_ELFS) $(ALL_BINS) $(ALL_DUMPS)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/test_priv_msu.elf: test_priv_msu.S test_macros.h link_linux_soc.ld | $(BUILD)
	$(CC) $(CFLAGS) $(EXTRA_CFLAGS) -T link_linux_soc.ld $< -o $@

$(BUILD)/test_sv39_tlb.elf: test_sv39_tlb.S test_macros.h link_linux_soc.ld | $(BUILD)
	$(CC) $(CFLAGS) $(EXTRA_CFLAGS) -T link_linux_soc.ld $< -o $@

$(BUILD)/test_sbi_smode.elf: test_sbi_smode.S test_macros.h link_smode.ld | $(BUILD)
	$(CC) $(CFLAGS) $(EXTRA_CFLAGS) -T link_smode.ld $< -o $@

$(BUILD)/%.bin: $(BUILD)/%.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/%.dump: $(BUILD)/%.elf
	$(OBJDUMP) -d -M numeric $< > $@

clean:
	rm -rf $(BUILD)
