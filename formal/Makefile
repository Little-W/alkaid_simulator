SBY ?= sby
SBY_FLAGS ?= -f

TARGETS := gpr exu_bypass_bank exu_alu exu_bru hdu agu exu_csr_unit ifu_ifetch dispatch_logic rvc_decompressor mul div reg_wb_fifo wbu csr idu_decode ifu_axi_master sbpu ctrl inst_reserve_stack ifu_c_stream clint_swi exu_lsu

.PHONY: all prove cover clean $(TARGETS) $(addsuffix _prove,$(TARGETS)) $(addsuffix _cover,$(TARGETS))

all: prove

prove: $(addsuffix _prove,$(TARGETS))

cover: $(addsuffix _cover,$(TARGETS))

$(TARGETS): %: %_prove %_cover

define SBY_TARGET
$1_prove:
	$(SBY) $(SBY_FLAGS) $1.sby prove

$1_cover:
	$(SBY) $(SBY_FLAGS) $1.sby cover
endef

$(foreach target,$(TARGETS),$(eval $(call SBY_TARGET,$(target))))

clean:
	rm -rf *_prove *_cover $(TARGETS)
