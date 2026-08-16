#=======================================================================
# Makefile for riscv-tests/isa
#-----------------------------------------------------------------------

XLEN ?= 32

include $(SIM_ROOT_DIR)/make.conf
# include $(SOTFWARE_MAKEFILES_DIR)/Makefile.conf
src_dir := $(ISA_TEST_DIR)/test_src/
OUT_DIR = $(BUILD_DIR)/test_compiled

include $(src_dir)/rv64ui/Makefrag
include $(src_dir)/rv64um/Makefrag
include $(src_dir)/rv64mi/Makefrag
include $(src_dir)/rv64si/Makefrag
include $(src_dir)/rv64uc/Makefrag
include $(src_dir)/rv64ua/Makefrag
include $(src_dir)/rv64uzba/Makefrag
include $(src_dir)/rv64uzbb/Makefrag
include $(src_dir)/rv64uzbs/Makefrag
include $(src_dir)/rv64uzbc/Makefrag
include $(src_dir)/rv32ui/Makefrag
include $(src_dir)/rv32um/Makefrag
include $(src_dir)/rv32mi/Makefrag
include $(src_dir)/rv32si/Makefrag
include $(src_dir)/rv32uc/Makefrag
include $(src_dir)/rv32ua/Makefrag
include $(src_dir)/rv32uzba/Makefrag
include $(src_dir)/rv32uzbb/Makefrag
include $(src_dir)/rv32uzbs/Makefrag
include $(src_dir)/rv32uzbc/Makefrag

RISCV_GCC_FLAGS ?= -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles
RV32_ISA_ARCH := rv32im$(if $(filter 1,$(ENABLE_A)),a,)$(if $(filter 1,$(ENABLE_C)),c,)$(if $(filter 1,$(ENABLE_ZBA)),_zba,)$(if $(filter 1,$(ENABLE_ZBB)),_zbb,)$(if $(filter 1,$(ENABLE_ZBC)),_zbc,)$(if $(filter 1,$(ENABLE_ZBS)),_zbs,)_zicsr
RV32_ISA_OPEN_ARCH := $(RV32_ISA_ARCH)_zifencei
RV64_ISA_ARCH := rv64im$(if $(filter 1,$(ENABLE_A)),a,)$(if $(filter 1,$(ENABLE_C)),c,)$(if $(filter 1,$(ENABLE_ZBA)),_zba,)$(if $(filter 1,$(ENABLE_ZBB)),_zbb,)$(if $(filter 1,$(ENABLE_ZBC)),_zbc,)$(if $(filter 1,$(ENABLE_ZBS)),_zbs,)_zicsr
RV64_ISA_OPEN_ARCH := $(RV64_ISA_ARCH)_zifencei

vpath %.S $(src_dir)
vpath %.c $(src_dir)

default: compile_test_src

#------------------------------------------------------------
# Build assembly tests

%.dump: % %.bin
	$(OBJDUMP) --disassemble-all $(OUT_DIR)/$< > $(OUT_DIR)/$@
	$(OBJCOPY) -O verilog $(OUT_DIR)/$<   $(OUT_DIR)/$<.verilog

%.bin: %
	$(OBJCOPY) -O binary $(OUT_DIR)/$< $(OUT_DIR)/$@

%.mem: %.bin
	hexdump -v -e '1/4 "%08x\n"' $(OUT_DIR)/$< > $(OUT_DIR)/$@

define compile_template

$$($(1)_p_tests): $(1)-p-%: $(1)/%.S
	$$(CC) $(2) $$(RISCV_GCC_FLAGS) -I $(ISA_TEST_DIR)/test_libs -I $(SOTFWARE_TEST_DIR)/common_libs  -T $(ISA_TEST_DIR)/test_libs/link.ld $$< -o $(OUT_DIR)/$$@
$(1)_tests += $$($(1)_p_tests)

$(1)_tests_dump = $$(addsuffix .dump, $$($(1)_tests))

$(1): $$($(1)_tests_dump)

.PHONY: $(1)

tests += $$($(1)_tests)

endef

ifeq ($(strip $(USE_OPEN_GNU_GCC)),1)
ifeq ($(XLEN),64)
$(eval $(call compile_template,rv64ui,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
$(eval $(call compile_template,rv64um,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
$(eval $(call compile_template,rv64mi,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
ifeq ($(ENABLE_C),1)
$(eval $(call compile_template,rv64uc,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_A),1)
$(eval $(call compile_template,rv64ua,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBA),1)
$(eval $(call compile_template,rv64uzba,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBB),1)
$(eval $(call compile_template,rv64uzbb,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBS),1)
$(eval $(call compile_template,rv64uzbs,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBC),1)
$(eval $(call compile_template,rv64uzbc,-march=$(RV64_ISA_OPEN_ARCH) -mabi=lp64))
endif
else
$(eval $(call compile_template,rv32ui,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
$(eval $(call compile_template,rv32um,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
$(eval $(call compile_template,rv32mi,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
ifeq ($(ENABLE_C),1)
$(eval $(call compile_template,rv32uc,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_A),1)
$(eval $(call compile_template,rv32ua,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBA),1)
$(eval $(call compile_template,rv32uzba,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBB),1)
$(eval $(call compile_template,rv32uzbb,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBS),1)
$(eval $(call compile_template,rv32uzbs,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBC),1)
$(eval $(call compile_template,rv32uzbc,-march=$(RV32_ISA_OPEN_ARCH) -mabi=ilp32))
endif
endif
else
ifeq ($(XLEN),64)
$(eval $(call compile_template,rv64ui,-march=$(RV64_ISA_ARCH) -mabi=lp64))
$(eval $(call compile_template,rv64um,-march=$(RV64_ISA_ARCH) -mabi=lp64))
$(eval $(call compile_template,rv64mi,-march=$(RV64_ISA_ARCH) -mabi=lp64))
ifeq ($(ENABLE_C),1)
$(eval $(call compile_template,rv64uc,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_A),1)
$(eval $(call compile_template,rv64ua,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBA),1)
$(eval $(call compile_template,rv64uzba,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBB),1)
$(eval $(call compile_template,rv64uzbb,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBS),1)
$(eval $(call compile_template,rv64uzbs,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
ifeq ($(ENABLE_ZBC),1)
$(eval $(call compile_template,rv64uzbc,-march=$(RV64_ISA_ARCH) -mabi=lp64))
endif
else
$(eval $(call compile_template,rv32ui,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
$(eval $(call compile_template,rv32um,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
$(eval $(call compile_template,rv32mi,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
ifeq ($(ENABLE_C),1)
$(eval $(call compile_template,rv32uc,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_A),1)
$(eval $(call compile_template,rv32ua,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBA),1)
$(eval $(call compile_template,rv32uzba,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBB),1)
$(eval $(call compile_template,rv32uzbb,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBS),1)
$(eval $(call compile_template,rv32uzbs,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
ifeq ($(ENABLE_ZBC),1)
$(eval $(call compile_template,rv32uzbc,-march=$(RV32_ISA_ARCH) -mabi=ilp32))
endif
endif
endif

tests_verilog = $(addsuffix .verilog, $(tests))
tests_dump = $(addsuffix .dump, $(tests))
tests_hex = $(addsuffix .hex, $(tests))
tests_bin = $(addsuffix .bin, $(tests))
tests_mem = $(addsuffix .mem, $(tests))

$(OUT_DIR):
	mkdir -p $(OUT_DIR)

compile_test_src: $(OUT_DIR) $(tests_dump) $(tests_bin) $(tests_mem)
