include $(SIM_ROOT_DIR)/make.conf

DUMPWAVE     := 1
TEST_ALL := 0
SMIC130LL    := 0
GATE_SIM     := 0
GATE_SDF     := 0
GATE_NOTIME     := 0
VSRC_DIR     := ${HARDWARE_SRC_DIR}/${CORE}/rtl
VTB_DIR      := ${BUILD_DIR}/${CORE}_tb/tb
JTAG_DIR 	 := ${HARDWARE_SRC_DIR}/${CORE}/jtag_vpi
TEST_NAME     := $(notdir $(patsubst %.dump,%,${TEST_PROGRAM}))

TRUE_SIM_TOOL := $(shell echo ${SIM_TOOL} | grep -o '[^0-9]*')
VERILATOR_CXX_OPT ?= -O0
VERILATOR_OPT_FLG := $(subst -,,$(VERILATOR_CXX_OPT))
# Verilator has two independent parallel phases: RTL elaboration and the
# generated C++ build.  Keep one overridable job count for both, defaulting to
# the number of CPUs visible to the host and falling back to a serial build on
# minimal systems without nproc/getconf.
VERILATOR_DEFAULT_JOBS := $(shell nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
VERILATOR_COMPILE_JOBS ?= $(VERILATOR_DEFAULT_JOBS)
ifeq ($(TRUE_SIM_TOOL),verilator)
ifneq ($(shell test "$(VERILATOR_COMPILE_JOBS)" -ge 1 2>/dev/null && echo yes),yes)
$(error VERILATOR_COMPILE_JOBS must be a positive integer, got '$(VERILATOR_COMPILE_JOBS)')
endif
endif

#To-ADD: to add the simulatoin tool options
ifeq ($(TRUE_SIM_TOOL),verilator)
VERILATOR_BUILD_DIR := ${BUILD_DIR}/verilator_build
SIM_OPTIONS   := --Mdir ${VERILATOR_BUILD_DIR} 
SIM_OPTIONS   += --cc +incdir+${VSRC_DIR}/core  -CFLAGS -I${VSRC_DIR}/core +incdir+${VSRC_DIR}/mmu -CFLAGS -I${VSRC_DIR}/mmu +incdir+${VSRC_DIR}/perips/ -CFLAGS -I${VSRC_DIR}/perips
SIM_OPTIONS   += +incdir+${VSRC_DIR}/perips/apb_i2c/ -CFLAGS -I${VSRC_DIR}/perips/apb_i2c/
SIM_OPTIONS   += +incdir+${VSRC_DIR}/utils/ -CFLAGS -I${VSRC_DIR}/utils/
SIM_OPTIONS   += --exe --trace --trace-structs --trace-params --trace-max-array 1024
SIM_OPTIONS   += +define+XLEN=${XLEN}
SIM_OPTIONS   += +define+PIPELINE_STAGES=${PIPELINE_STAGES}
ifeq ($(PIPELINE_STAGES),8)
SIM_OPTIONS   += +incdir+${VSRC_DIR}/core +incdir+${VSRC_DIR}/mmu/p8
SIM_OPTIONS   += +define+P8_NUM_ALU=${P8_NUM_ALU}
SIM_OPTIONS   += +define+P8_NUM_AGU=${P8_NUM_AGU}
SIM_OPTIONS   += +define+P8_ICQ_DEPTH=${P8_ICQ_DEPTH}
SIM_OPTIONS   += +define+P8_ROB_DEPTH=${P8_ROB_DEPTH}
SIM_OPTIONS   += +define+P8_L1I_SETS=${P8_L1I_SETS}
SIM_OPTIONS   += +define+P8_L1I_WAYS=${P8_L1I_WAYS}
SIM_OPTIONS   += +define+P8_L1D_SETS=${P8_L1D_SETS}
SIM_OPTIONS   += +define+P8_L1D_WAYS=${P8_L1D_WAYS}
SIM_OPTIONS   += +define+P8_L1D_BANKS=${P8_L1D_BANKS}
SIM_OPTIONS   += +define+P8_SBUF_DEPTH=${P8_SBUF_DEPTH}
SIM_OPTIONS   += +define+P8_MSHR_DEPTH=${P8_MSHR_DEPTH}
endif
SIM_OPTIONS   += +define+ENABLE_ZBA=${ENABLE_ZBA}
SIM_OPTIONS   += +define+ENABLE_ZBB=${ENABLE_ZBB}
SIM_OPTIONS   += +define+ENABLE_ZBS=${ENABLE_ZBS}
SIM_OPTIONS   += +define+ENABLE_ZBC=${ENABLE_ZBC}
SIM_OPTIONS   += +define+ENABLE_C=${ENABLE_C}
SIM_OPTIONS   += +define+ENABLE_A=${ENABLE_A}
SIM_OPTIONS   += +define+ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA}
SIM_OPTIONS   += +define+ENABLE_LSU_HOT_CACHE=${ENABLE_LSU_HOT_CACHE}
SIM_OPTIONS   += +define+LSU_HOT_CACHE_DEPTH=${LSU_HOT_CACHE_DEPTH}
SIM_OPTIONS   += +define+LSU_HOT_CACHE_WAYS=${LSU_HOT_CACHE_WAYS}
SIM_OPTIONS   += +define+ENABLE_CSR_READ_PREDECODE=${ENABLE_CSR_READ_PREDECODE}
SIM_OPTIONS   += +define+ENABLE_NPU_AXI=${ENABLE_NPU_AXI}
SIM_OPTIONS   += +define+ENABLE_JTAG_DM=${ENABLE_JTAG_DM}
SIM_OPTIONS   += +define+SOC_FLASH_APP_OFFSET=${SOC_FLASH_APP_OFFSET_DEC}
SIM_OPTIONS   += +define+AXI_PINGPONG_MASTER_STAGES=${AXI_PINGPONG_MASTER_STAGES}
SIM_OPTIONS   += +define+AXI_PINGPONG_SLAVE_STAGES=${AXI_PINGPONG_SLAVE_STAGES}
SIM_OPTIONS   += +define+ENABLE_ICACHE=${ENABLE_ICACHE}
SIM_OPTIONS   += +define+ICACHE_ENTRIES=${ICACHE_ENTRIES}
SIM_OPTIONS   += +define+ICACHE_WAYS=${ICACHE_WAYS}
SIM_OPTIONS   += +define+ICACHE_OUTSTANDING_DEPTH=${ICACHE_OUTSTANDING_DEPTH}
SIM_OPTIONS   += +define+ICACHE_PREFETCH=${ICACHE_PREFETCH}
SIM_OPTIONS   += +define+ENABLE_DCACHE=${ENABLE_DCACHE}
SIM_OPTIONS   += +define+DCACHE_ENTRIES=${DCACHE_ENTRIES}
SIM_OPTIONS   += +define+DCACHE_WAYS=${DCACHE_WAYS}
SIM_OPTIONS   += +define+DCACHE_OUTSTANDING_DEPTH=${DCACHE_OUTSTANDING_DEPTH}
SIM_OPTIONS   += +define+DCACHE_PREFETCH=${DCACHE_PREFETCH}
SIM_OPTIONS   += +define+INIT_ITCM=${INIT_ITCM}
SIM_OPTIONS   += +define+INIT_DTCM=${INIT_DTCM}
SIM_OPTIONS   += +define+DTCM_REGISTER_RDATA=${DTCM_REGISTER_RDATA}
SIM_OPTIONS   += +define+BPU_BHT_ENTRIES=${BPU_BHT_ENTRIES}
SIM_OPTIONS   += +define+ENABLE_BPU_LOOP_PRED=${ENABLE_BPU_LOOP_PRED}
SIM_OPTIONS   += +define+BPU_LOOP_ENTRIES=${BPU_LOOP_ENTRIES}
SIM_OPTIONS   += +define+BPU_LOOP_TAG_WIDTH=${BPU_LOOP_TAG_WIDTH}
SIM_OPTIONS   += +define+BPU_LOOP_COUNT_WIDTH=${BPU_LOOP_COUNT_WIDTH}
SIM_OPTIONS   += +define+ENABLE_BPU_CORR_PRED=${ENABLE_BPU_CORR_PRED}
SIM_OPTIONS   += +define+BPU_CORR_HISTORY_ENTRIES=${BPU_CORR_HISTORY_ENTRIES}
SIM_OPTIONS   += +define+BPU_CORR_HISTORY_BITS=${BPU_CORR_HISTORY_BITS}
SIM_OPTIONS   += +define+BPU_CORR_PHT_ENTRIES=${BPU_CORR_PHT_ENTRIES}
SIM_OPTIONS   += +define+BPU_JALR_ENTRIES=${BPU_JALR_ENTRIES}
SIM_OPTIONS   += +define+BPU_RAS_DEPTH=${BPU_RAS_DEPTH}
SIM_OPTIONS   += +define+ENABLE_BPU_ENHANCED=${ENABLE_BPU_ENHANCED}
SIM_OPTIONS   += +define+ENABLE_BPU_TAGE=${ENABLE_BPU_TAGE}
SIM_OPTIONS   += +define+BPU_BTB_SETS=${BPU_BTB_SETS}
SIM_OPTIONS   += +define+BPU_GSHARE_ENTRIES=${BPU_GSHARE_ENTRIES}
SIM_OPTIONS   += +define+BPU_GHR_BITS=${BPU_GHR_BITS}
SIM_OPTIONS   += +define+BPU_ENH_RAS_DEPTH=${BPU_ENH_RAS_DEPTH}
SIM_OPTIONS   += +define+BPU_TAGE_TABLES=${BPU_TAGE_TABLES}
SIM_OPTIONS   += +define+BPU_TAGE_ENTRIES=${BPU_TAGE_ENTRIES}
SIM_OPTIONS   += +define+BPU_TAGE_TAG_WIDTH=${BPU_TAGE_TAG_WIDTH}
SIM_OPTIONS   += +define+BPU_TAGE_HIST0=${BPU_TAGE_HIST0}
SIM_OPTIONS   += +define+BPU_TAGE_HIST1=${BPU_TAGE_HIST1}
SIM_OPTIONS   += +define+BPU_TAGE_HIST2=${BPU_TAGE_HIST2}
SIM_OPTIONS   += +define+BPU_TAGE_HIST3=${BPU_TAGE_HIST3}
ifeq ($(XLEN),64)
SIM_OPTIONS   += +define+ALKAID_RV64
endif
ifeq ($(ENABLE_C),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_C
endif
ifeq ($(ENABLE_A),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_A
endif
ifeq ($(ENABLE_MISALIGNED_DATA),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_MISALIGNED_DATA
endif
ifeq ($(ENABLE_ZBA),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBA
endif
ifeq ($(ENABLE_ZBB),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBB
endif
ifeq ($(ENABLE_ZBS),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBS
endif
ifeq ($(ENABLE_ZBC),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBC
endif
ifeq ($(JYD_PLATFORM),1)
SIM_OPTIONS   += +define+JYD_PLATFORM
endif
SIM_OPTIONS   += +define+ENABLE_LINUX=${ENABLE_LINUX}
SIM_OPTIONS   += +define+ENABLE_SUPERVISOR=${ENABLE_SUPERVISOR}
SIM_OPTIONS   += +define+ENABLE_MMU_SV39=${ENABLE_MMU_SV39}
SIM_OPTIONS   += +define+ENABLE_TLB_COALESCING=${ENABLE_TLB_COALESCING}
SIM_OPTIONS   += +define+MMU_L1_ITLB_ENTRIES=${MMU_L1_ITLB_ENTRIES}
SIM_OPTIONS   += +define+MMU_L1_DTLB_ENTRIES=${MMU_L1_DTLB_ENTRIES}
SIM_OPTIONS   += +define+MMU_L2_STLB_SETS=${MMU_L2_STLB_SETS}
SIM_OPTIONS   += +define+MMU_L2_STLB_WAYS=${MMU_L2_STLB_WAYS}
SIM_OPTIONS   += +define+MMU_L2_SUPER_ENTRIES=${MMU_L2_SUPER_ENTRIES}
SIM_OPTIONS   += +define+MMU_REGISTER_DTLB_RESP=${MMU_REGISTER_DTLB_RESP}
SIM_OPTIONS   += +define+ENABLE_CORE_L1_CACHE=${ENABLE_CORE_L1_CACHE}
SIM_OPTIONS   += +define+CORE_ICACHE_NUM_SETS=${CORE_ICACHE_NUM_SETS}
SIM_OPTIONS   += +define+CORE_ICACHE_LINE_WORDS=${CORE_ICACHE_LINE_WORDS}
SIM_OPTIONS   += +define+CORE_DCACHE_NUM_SETS=${CORE_DCACHE_NUM_SETS}
SIM_OPTIONS   += +define+CORE_DCACHE_LINE_WORDS=${CORE_DCACHE_LINE_WORDS}
SIM_OPTIONS   += +define+CORE_DCACHE_WBUF_DEPTH=${CORE_DCACHE_WBUF_DEPTH}
SIM_OPTIONS   += +define+ENABLE_MULW_FAST_PATH=${ENABLE_MULW_FAST_PATH}
SIM_OPTIONS   += +define+ENABLE_LINUX_SOC=${ENABLE_LINUX_SOC}
SIM_OPTIONS   += +define+DDR_LINUX_ADDR_WIDTH=${DDR_LINUX_ADDR_WIDTH}
ifeq ($(ENABLE_LINUX),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_LINUX
endif
ifeq ($(ENABLE_SUPERVISOR),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_SUPERVISOR
endif
ifeq ($(ENABLE_MMU_SV39),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_MMU_SV39
endif
ifeq ($(ENABLE_LINUX_SOC),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_LINUX_SOC
endif
SIM_OPTIONS   += -CFLAGS "-Wall -DTOPLEVEL_NAME=tb_top -g ${VERILATOR_CXX_OPT}" -LDFLAGS "-pthread -lutil -lelf"
SIM_OPTIONS   += -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-UNOPTFLAT -Wno-TIMESCALEMOD -Wno-fatal

# 仅当 ENABLE_UART_SIM=1 时追加
ifeq ($(ENABLE_UART_SIM),1)
SIM_OPTIONS   += +define+ENABLE_UART_SIM
SIM_OPTIONS   += -CFLAGS -DENABLE_UART_SIM
endif

ifeq ($(SIM_TOOL),verilator5)
SIM_OPTIONS   += $(if $(shell ${VERILATOR_BIN_DIR}/verilator --help 2>&1 | grep -o -- --verilate-jobs),--verilate-jobs ${VERILATOR_COMPILE_JOBS},)
SIM_OPTIONS   += --no-timing
endif
SIM_OPTIONS_BACK := --top-module tb_top --exe
SIM_OPTIONS_BACK   += ${SIM_OPTIONS_COMMON}
VTB_DIR      := ${BUILD_DIR}/${CORE}_tb/tb_verilator
VERILATOR_CC_FILE := ${VTB_DIR}/tb_top.cc
endif

ifeq ($(TRUE_SIM_TOOL),vcs)
SIM_OPTIONS   := +v2k -sverilog -q +lint=all,noSVA-NSVU,noVCDE,noUI,noSVA-CE,noSVA-DIU  -debug_access+all -full64 -timescale=1ns/10ps
SIM_OPTIONS   += +define+XLEN=${XLEN}
SIM_OPTIONS   += +define+PIPELINE_STAGES=${PIPELINE_STAGES}
ifeq ($(PIPELINE_STAGES),8)
SIM_OPTIONS   += +incdir+${VSRC_DIR}/core +incdir+${VSRC_DIR}/mmu/p8
SIM_OPTIONS   += +define+P8_NUM_ALU=${P8_NUM_ALU}
SIM_OPTIONS   += +define+P8_NUM_AGU=${P8_NUM_AGU}
SIM_OPTIONS   += +define+P8_ICQ_DEPTH=${P8_ICQ_DEPTH}
SIM_OPTIONS   += +define+P8_ROB_DEPTH=${P8_ROB_DEPTH}
SIM_OPTIONS   += +define+P8_L1I_SETS=${P8_L1I_SETS}
SIM_OPTIONS   += +define+P8_L1I_WAYS=${P8_L1I_WAYS}
SIM_OPTIONS   += +define+P8_L1D_SETS=${P8_L1D_SETS}
SIM_OPTIONS   += +define+P8_L1D_WAYS=${P8_L1D_WAYS}
SIM_OPTIONS   += +define+P8_L1D_BANKS=${P8_L1D_BANKS}
SIM_OPTIONS   += +define+P8_SBUF_DEPTH=${P8_SBUF_DEPTH}
SIM_OPTIONS   += +define+P8_MSHR_DEPTH=${P8_MSHR_DEPTH}
endif
SIM_OPTIONS   += +define+ENABLE_ZBA=${ENABLE_ZBA}
SIM_OPTIONS   += +define+ENABLE_ZBB=${ENABLE_ZBB}
SIM_OPTIONS   += +define+ENABLE_ZBS=${ENABLE_ZBS}
SIM_OPTIONS   += +define+ENABLE_ZBC=${ENABLE_ZBC}
SIM_OPTIONS   += +define+ENABLE_C=${ENABLE_C}
SIM_OPTIONS   += +define+ENABLE_A=${ENABLE_A}
SIM_OPTIONS   += +define+ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA}
SIM_OPTIONS   += +define+ENABLE_LSU_HOT_CACHE=${ENABLE_LSU_HOT_CACHE}
SIM_OPTIONS   += +define+LSU_HOT_CACHE_DEPTH=${LSU_HOT_CACHE_DEPTH}
SIM_OPTIONS   += +define+LSU_HOT_CACHE_WAYS=${LSU_HOT_CACHE_WAYS}
SIM_OPTIONS   += +define+ENABLE_CSR_READ_PREDECODE=${ENABLE_CSR_READ_PREDECODE}
SIM_OPTIONS   += +define+ENABLE_NPU_AXI=${ENABLE_NPU_AXI}
SIM_OPTIONS   += +define+ENABLE_JTAG_DM=${ENABLE_JTAG_DM}
SIM_OPTIONS   += +define+SOC_FLASH_APP_OFFSET=${SOC_FLASH_APP_OFFSET_DEC}
SIM_OPTIONS   += +define+AXI_PINGPONG_MASTER_STAGES=${AXI_PINGPONG_MASTER_STAGES}
SIM_OPTIONS   += +define+AXI_PINGPONG_SLAVE_STAGES=${AXI_PINGPONG_SLAVE_STAGES}
SIM_OPTIONS   += +define+ENABLE_ICACHE=${ENABLE_ICACHE}
SIM_OPTIONS   += +define+ICACHE_ENTRIES=${ICACHE_ENTRIES}
SIM_OPTIONS   += +define+ICACHE_WAYS=${ICACHE_WAYS}
SIM_OPTIONS   += +define+ICACHE_OUTSTANDING_DEPTH=${ICACHE_OUTSTANDING_DEPTH}
SIM_OPTIONS   += +define+ICACHE_PREFETCH=${ICACHE_PREFETCH}
SIM_OPTIONS   += +define+ENABLE_DCACHE=${ENABLE_DCACHE}
SIM_OPTIONS   += +define+DCACHE_ENTRIES=${DCACHE_ENTRIES}
SIM_OPTIONS   += +define+DCACHE_WAYS=${DCACHE_WAYS}
SIM_OPTIONS   += +define+DCACHE_OUTSTANDING_DEPTH=${DCACHE_OUTSTANDING_DEPTH}
SIM_OPTIONS   += +define+DCACHE_PREFETCH=${DCACHE_PREFETCH}
SIM_OPTIONS   += +define+INIT_ITCM=${INIT_ITCM}
SIM_OPTIONS   += +define+INIT_DTCM=${INIT_DTCM}
SIM_OPTIONS   += +define+DTCM_REGISTER_RDATA=${DTCM_REGISTER_RDATA}
SIM_OPTIONS   += +define+BPU_BHT_ENTRIES=${BPU_BHT_ENTRIES}
SIM_OPTIONS   += +define+ENABLE_BPU_LOOP_PRED=${ENABLE_BPU_LOOP_PRED}
SIM_OPTIONS   += +define+BPU_LOOP_ENTRIES=${BPU_LOOP_ENTRIES}
SIM_OPTIONS   += +define+BPU_LOOP_TAG_WIDTH=${BPU_LOOP_TAG_WIDTH}
SIM_OPTIONS   += +define+BPU_LOOP_COUNT_WIDTH=${BPU_LOOP_COUNT_WIDTH}
SIM_OPTIONS   += +define+ENABLE_BPU_CORR_PRED=${ENABLE_BPU_CORR_PRED}
SIM_OPTIONS   += +define+BPU_CORR_HISTORY_ENTRIES=${BPU_CORR_HISTORY_ENTRIES}
SIM_OPTIONS   += +define+BPU_CORR_HISTORY_BITS=${BPU_CORR_HISTORY_BITS}
SIM_OPTIONS   += +define+BPU_CORR_PHT_ENTRIES=${BPU_CORR_PHT_ENTRIES}
SIM_OPTIONS   += +define+BPU_JALR_ENTRIES=${BPU_JALR_ENTRIES}
SIM_OPTIONS   += +define+BPU_RAS_DEPTH=${BPU_RAS_DEPTH}
SIM_OPTIONS   += +define+ENABLE_BPU_ENHANCED=${ENABLE_BPU_ENHANCED}
SIM_OPTIONS   += +define+ENABLE_BPU_TAGE=${ENABLE_BPU_TAGE}
SIM_OPTIONS   += +define+BPU_BTB_SETS=${BPU_BTB_SETS}
SIM_OPTIONS   += +define+BPU_GSHARE_ENTRIES=${BPU_GSHARE_ENTRIES}
SIM_OPTIONS   += +define+BPU_GHR_BITS=${BPU_GHR_BITS}
SIM_OPTIONS   += +define+BPU_ENH_RAS_DEPTH=${BPU_ENH_RAS_DEPTH}
SIM_OPTIONS   += +define+BPU_TAGE_TABLES=${BPU_TAGE_TABLES}
SIM_OPTIONS   += +define+BPU_TAGE_ENTRIES=${BPU_TAGE_ENTRIES}
SIM_OPTIONS   += +define+BPU_TAGE_TAG_WIDTH=${BPU_TAGE_TAG_WIDTH}
SIM_OPTIONS   += +define+BPU_TAGE_HIST0=${BPU_TAGE_HIST0}
SIM_OPTIONS   += +define+BPU_TAGE_HIST1=${BPU_TAGE_HIST1}
SIM_OPTIONS   += +define+BPU_TAGE_HIST2=${BPU_TAGE_HIST2}
SIM_OPTIONS   += +define+BPU_TAGE_HIST3=${BPU_TAGE_HIST3}
ifeq ($(XLEN),64)
SIM_OPTIONS   += +define+ALKAID_RV64
endif
ifeq ($(ENABLE_C),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_C
endif
ifeq ($(ENABLE_A),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_A
endif
ifeq ($(ENABLE_MISALIGNED_DATA),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_MISALIGNED_DATA
endif
ifeq ($(ENABLE_ZBA),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBA
endif
ifeq ($(ENABLE_ZBB),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBB
endif
ifeq ($(ENABLE_ZBS),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBS
endif
ifeq ($(ENABLE_ZBC),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_ZBC
endif
ifeq ($(JYD_PLATFORM),1)
SIM_OPTIONS   += +define+JYD_PLATFORM
endif
SIM_OPTIONS   += +define+ENABLE_LINUX=${ENABLE_LINUX}
SIM_OPTIONS   += +define+ENABLE_SUPERVISOR=${ENABLE_SUPERVISOR}
SIM_OPTIONS   += +define+ENABLE_MMU_SV39=${ENABLE_MMU_SV39}
SIM_OPTIONS   += +define+ENABLE_TLB_COALESCING=${ENABLE_TLB_COALESCING}
SIM_OPTIONS   += +define+MMU_L1_ITLB_ENTRIES=${MMU_L1_ITLB_ENTRIES}
SIM_OPTIONS   += +define+MMU_L1_DTLB_ENTRIES=${MMU_L1_DTLB_ENTRIES}
SIM_OPTIONS   += +define+MMU_L2_STLB_SETS=${MMU_L2_STLB_SETS}
SIM_OPTIONS   += +define+MMU_L2_STLB_WAYS=${MMU_L2_STLB_WAYS}
SIM_OPTIONS   += +define+MMU_L2_SUPER_ENTRIES=${MMU_L2_SUPER_ENTRIES}
SIM_OPTIONS   += +define+MMU_REGISTER_DTLB_RESP=${MMU_REGISTER_DTLB_RESP}
SIM_OPTIONS   += +define+ENABLE_CORE_L1_CACHE=${ENABLE_CORE_L1_CACHE}
SIM_OPTIONS   += +define+CORE_ICACHE_NUM_SETS=${CORE_ICACHE_NUM_SETS}
SIM_OPTIONS   += +define+CORE_ICACHE_LINE_WORDS=${CORE_ICACHE_LINE_WORDS}
SIM_OPTIONS   += +define+CORE_DCACHE_NUM_SETS=${CORE_DCACHE_NUM_SETS}
SIM_OPTIONS   += +define+CORE_DCACHE_LINE_WORDS=${CORE_DCACHE_LINE_WORDS}
SIM_OPTIONS   += +define+CORE_DCACHE_WBUF_DEPTH=${CORE_DCACHE_WBUF_DEPTH}
SIM_OPTIONS   += +define+ENABLE_MULW_FAST_PATH=${ENABLE_MULW_FAST_PATH}
SIM_OPTIONS   += +define+ENABLE_LINUX_SOC=${ENABLE_LINUX_SOC}
SIM_OPTIONS   += +define+DDR_LINUX_ADDR_WIDTH=${DDR_LINUX_ADDR_WIDTH}
ifeq ($(ENABLE_LINUX),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_LINUX
endif
ifeq ($(ENABLE_SUPERVISOR),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_SUPERVISOR
endif
ifeq ($(ENABLE_MMU_SV39),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_MMU_SV39
endif
ifeq ($(ENABLE_LINUX_SOC),1)
SIM_OPTIONS   += +define+ALKAID_ENABLE_LINUX_SOC
endif
SIM_OPTIONS   += +incdir+"${VSRC_DIR}/core/"+"${VSRC_DIR}/mmu/"+"${VSRC_DIR}/perips/"+"${VSRC_DIR}/perips/apb_i2c/"+"${VSRC_DIR}/utils/"
SIM_OPTIONS   += ${SIM_OPTIONS_COMMON}
ifeq ($(ENABLE_UART_SIM),1)
SIM_OPTIONS   += +define+ENABLE_UART_SIM
endif
endif
ifeq ($(TRUE_SIM_TOOL),iverilog)
SIM_OPTIONS   := -o vvp.exec -I "${VSRC_DIR}/core/" -I "${VSRC_DIR}/mmu/" -I "${VSRC_DIR}/perips/" -I "${VSRC_DIR}/perips/apb_i2c/" -I "${VSRC_DIR}/utils/" -D DISABLE_SV_ASSERTION=1 -D XLEN=${XLEN} -D PIPELINE_STAGES=${PIPELINE_STAGES} -D ENABLE_ZBA=${ENABLE_ZBA} -D ENABLE_ZBB=${ENABLE_ZBB} -D ENABLE_ZBS=${ENABLE_ZBS} -D ENABLE_ZBC=${ENABLE_ZBC} -D ENABLE_C=${ENABLE_C} -D ENABLE_A=${ENABLE_A} -D ENABLE_MISALIGNED_DATA=${ENABLE_MISALIGNED_DATA} -D ENABLE_LSU_HOT_CACHE=${ENABLE_LSU_HOT_CACHE} -D LSU_HOT_CACHE_DEPTH=${LSU_HOT_CACHE_DEPTH} -D LSU_HOT_CACHE_WAYS=${LSU_HOT_CACHE_WAYS} -D ENABLE_CSR_READ_PREDECODE=${ENABLE_CSR_READ_PREDECODE} -D ENABLE_NPU_AXI=${ENABLE_NPU_AXI} -D ENABLE_JTAG_DM=${ENABLE_JTAG_DM} -D SOC_FLASH_APP_OFFSET=${SOC_FLASH_APP_OFFSET_DEC} -D AXI_PINGPONG_MASTER_STAGES=${AXI_PINGPONG_MASTER_STAGES} -D AXI_PINGPONG_SLAVE_STAGES=${AXI_PINGPONG_SLAVE_STAGES} -D ENABLE_ICACHE=${ENABLE_ICACHE} -D ICACHE_ENTRIES=${ICACHE_ENTRIES} -D ICACHE_WAYS=${ICACHE_WAYS} -D ICACHE_OUTSTANDING_DEPTH=${ICACHE_OUTSTANDING_DEPTH} -D ICACHE_PREFETCH=${ICACHE_PREFETCH} -D ENABLE_DCACHE=${ENABLE_DCACHE} -D DCACHE_ENTRIES=${DCACHE_ENTRIES} -D DCACHE_WAYS=${DCACHE_WAYS} -D DCACHE_OUTSTANDING_DEPTH=${DCACHE_OUTSTANDING_DEPTH} -D DCACHE_PREFETCH=${DCACHE_PREFETCH} -D INIT_ITCM=${INIT_ITCM} -D INIT_DTCM=${INIT_DTCM} -D DTCM_REGISTER_RDATA=${DTCM_REGISTER_RDATA} -g2005-sv
SIM_OPTIONS   += -D BPU_BHT_ENTRIES=${BPU_BHT_ENTRIES}
SIM_OPTIONS   += -D ENABLE_BPU_LOOP_PRED=${ENABLE_BPU_LOOP_PRED}
SIM_OPTIONS   += -D BPU_LOOP_ENTRIES=${BPU_LOOP_ENTRIES}
SIM_OPTIONS   += -D BPU_LOOP_TAG_WIDTH=${BPU_LOOP_TAG_WIDTH}
SIM_OPTIONS   += -D BPU_LOOP_COUNT_WIDTH=${BPU_LOOP_COUNT_WIDTH}
SIM_OPTIONS   += -D ENABLE_BPU_CORR_PRED=${ENABLE_BPU_CORR_PRED}
SIM_OPTIONS   += -D BPU_CORR_HISTORY_ENTRIES=${BPU_CORR_HISTORY_ENTRIES}
SIM_OPTIONS   += -D BPU_CORR_HISTORY_BITS=${BPU_CORR_HISTORY_BITS}
SIM_OPTIONS   += -D BPU_CORR_PHT_ENTRIES=${BPU_CORR_PHT_ENTRIES}
SIM_OPTIONS   += -D BPU_JALR_ENTRIES=${BPU_JALR_ENTRIES}
SIM_OPTIONS   += -D BPU_RAS_DEPTH=${BPU_RAS_DEPTH}
SIM_OPTIONS   += -D ENABLE_BPU_ENHANCED=${ENABLE_BPU_ENHANCED}
SIM_OPTIONS   += -D ENABLE_BPU_TAGE=${ENABLE_BPU_TAGE}
SIM_OPTIONS   += -D BPU_BTB_SETS=${BPU_BTB_SETS}
SIM_OPTIONS   += -D BPU_GSHARE_ENTRIES=${BPU_GSHARE_ENTRIES}
SIM_OPTIONS   += -D BPU_GHR_BITS=${BPU_GHR_BITS}
SIM_OPTIONS   += -D BPU_ENH_RAS_DEPTH=${BPU_ENH_RAS_DEPTH}
SIM_OPTIONS   += -D BPU_TAGE_TABLES=${BPU_TAGE_TABLES}
SIM_OPTIONS   += -D BPU_TAGE_ENTRIES=${BPU_TAGE_ENTRIES}
SIM_OPTIONS   += -D BPU_TAGE_TAG_WIDTH=${BPU_TAGE_TAG_WIDTH}
SIM_OPTIONS   += -D BPU_TAGE_HIST0=${BPU_TAGE_HIST0}
SIM_OPTIONS   += -D BPU_TAGE_HIST1=${BPU_TAGE_HIST1}
SIM_OPTIONS   += -D BPU_TAGE_HIST2=${BPU_TAGE_HIST2}
SIM_OPTIONS   += -D BPU_TAGE_HIST3=${BPU_TAGE_HIST3}
SIM_OPTIONS   += ${SIM_OPTIONS_COMMON}
ifeq ($(XLEN),64)
SIM_OPTIONS   += -D ALKAID_RV64=1
endif
ifeq ($(ENABLE_C),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_C=1
endif
ifeq ($(ENABLE_A),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_A=1
endif
ifeq ($(ENABLE_MISALIGNED_DATA),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_MISALIGNED_DATA=1
endif
ifeq ($(ENABLE_ZBA),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_ZBA=1
endif
ifeq ($(ENABLE_ZBB),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_ZBB=1
endif
ifeq ($(ENABLE_ZBS),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_ZBS=1
endif
ifeq ($(ENABLE_ZBC),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_ZBC=1
endif
ifeq ($(JYD_PLATFORM),1)
SIM_OPTIONS   += -D JYD_PLATFORM=1
endif
ifeq ($(PIPELINE_STAGES),8)
SIM_OPTIONS   += -I "${VSRC_DIR}/core/p8/" -D P8_NUM_ALU=${P8_NUM_ALU} -D P8_NUM_AGU=${P8_NUM_AGU} -D P8_ICQ_DEPTH=${P8_ICQ_DEPTH} -D P8_ROB_DEPTH=${P8_ROB_DEPTH} -D P8_L1I_SETS=${P8_L1I_SETS} -D P8_L1I_WAYS=${P8_L1I_WAYS} -D P8_L1D_SETS=${P8_L1D_SETS} -D P8_L1D_WAYS=${P8_L1D_WAYS} -D P8_L1D_BANKS=${P8_L1D_BANKS} -D P8_SBUF_DEPTH=${P8_SBUF_DEPTH} -D P8_MSHR_DEPTH=${P8_MSHR_DEPTH}
endif
SIM_OPTIONS   += -D ENABLE_LINUX=${ENABLE_LINUX} -D ENABLE_SUPERVISOR=${ENABLE_SUPERVISOR} -D ENABLE_MMU_SV39=${ENABLE_MMU_SV39} -D ENABLE_TLB_COALESCING=${ENABLE_TLB_COALESCING} -D MMU_L1_ITLB_ENTRIES=${MMU_L1_ITLB_ENTRIES} -D MMU_L1_DTLB_ENTRIES=${MMU_L1_DTLB_ENTRIES} -D MMU_L2_STLB_SETS=${MMU_L2_STLB_SETS} -D MMU_L2_STLB_WAYS=${MMU_L2_STLB_WAYS} -D MMU_L2_SUPER_ENTRIES=${MMU_L2_SUPER_ENTRIES} -D MMU_REGISTER_DTLB_RESP=${MMU_REGISTER_DTLB_RESP} -D ENABLE_CORE_L1_CACHE=${ENABLE_CORE_L1_CACHE} -D CORE_ICACHE_NUM_SETS=${CORE_ICACHE_NUM_SETS} -D CORE_ICACHE_LINE_WORDS=${CORE_ICACHE_LINE_WORDS} -D CORE_DCACHE_NUM_SETS=${CORE_DCACHE_NUM_SETS} -D CORE_DCACHE_LINE_WORDS=${CORE_DCACHE_LINE_WORDS} -D CORE_DCACHE_WBUF_DEPTH=${CORE_DCACHE_WBUF_DEPTH} -D ENABLE_MULW_FAST_PATH=${ENABLE_MULW_FAST_PATH} -D ENABLE_LINUX_SOC=${ENABLE_LINUX_SOC} -D DDR_LINUX_ADDR_WIDTH=${DDR_LINUX_ADDR_WIDTH}
ifeq ($(ENABLE_LINUX),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_LINUX=1
endif
ifeq ($(ENABLE_SUPERVISOR),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_SUPERVISOR=1
endif
ifeq ($(ENABLE_MMU_SV39),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_MMU_SV39=1
endif
ifeq ($(ENABLE_LINUX_SOC),1)
SIM_OPTIONS   += -D ALKAID_ENABLE_LINUX_SOC=1
endif
ifeq ($(ENABLE_UART_SIM),1)
SIM_OPTIONS   += -D ENABLE_UART_SIM
endif
endif

ifeq ($(PC_WRITE_TOHOST),1)
# Pass the completion monitor as a simulator define as well as maintaining
# the legacy source-edit path below.  The latter depends on a comment anchor
# that is not present in all copied testbenches.
ifeq ($(TRUE_SIM_TOOL),iverilog)
SIM_OPTIONS += -D ENABLE_PC_WRITE_TOHOST
else
SIM_OPTIONS += +define+ENABLE_PC_WRITE_TOHOST
endif
endif

RTL_P8_PKG_FILES	:= $(wildcard ${VSRC_DIR}/core/p8/*_pkg.sv)
RTL_P8_SRC_FILES	:= $(filter-out ${RTL_P8_PKG_FILES},$(wildcard ${VSRC_DIR}/core/p8/*.v ${VSRC_DIR}/core/p8/*.sv))
RTL_BASE_V_FILES	:= $(filter-out ${VSRC_DIR}/core/p8/%,$(wildcard ${VSRC_DIR}/*/*.v ${VSRC_DIR}/*/*/*.v ${VSRC_DIR}/*/*.sv ${VSRC_DIR}/*/*/*.sv))
ifeq ($(PIPELINE_STAGES),8)
RTL_V_FILES		:= ${RTL_P8_PKG_FILES} ${RTL_P8_SRC_FILES} ${RTL_BASE_V_FILES}
else
RTL_V_FILES		:= ${RTL_BASE_V_FILES}
endif
TB_V_FILES		:= $(wildcard ${VTB_DIR}/*.v ${VTB_DIR}/*.sv)

ifeq ($(SMIC130LL),1)
SIM_OPTIONS   += +define+SMIC130_LL
endif
ifeq ($(GATE_SIM),1)
SIM_OPTIONS   += +define+GATE_SIM  +lint=noIWU,noOUDPE,noPCUDPE
endif
ifeq ($(GATE_SDF),1)
SIM_OPTIONS   += +define+GATE_SDF
endif
ifeq ($(GATE_NOTIME),1)
SIM_OPTIONS   += +nospecify +notimingcheck
endif
ifeq ($(GATE_SDF_MAX),1)
SIM_OPTIONS   += +define+SIM_MAX
endif
ifeq ($(GATE_SDF_MIN),1)
SIM_OPTIONS   += +define+SIM_MIN
endif

#To-ADD: to add the simulatoin executable
ifeq ($(TRUE_SIM_TOOL),verilator)



ifeq ($(wildcard $(VERILATOR_BIN_DIR)),)
	ifeq ($(ARCH),x86_64)
	ifeq ($(SIM_TOOL),verilator4)
		shell := $(shell  rm x86_64_verilator-4.228.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/x86_64_verilator-4.228.tar.xz || rm x86_64_verilator-4.228.tar.xz)
		shell := $(shell rm -rf $(VERILATOR_ROOT_DIR))
		shell := $(shell sudo mkdir -p $(VERILATOR_ROOT_DIR) && sudo chmod 777 $(VERILATOR_ROOT_DIR) && mv x86_64_verilator-4.228.tar.xz $(VERILATOR_ROOT_DIR))
		shell := $(shell cd $(VERILATOR_ROOT_DIR) && tar -xvf x86_64_verilator-4.228.tar.xz && rm x86_64_verilator-4.228.tar.xz)
		shell := $(shell cp -f ${SIM_ROOT_DIR}/deps/tools/update_pkgconfig.sh $(VERILATOR_ROOT_DIR) && cd $(VERILATOR_ROOT_DIR) && sh update_pkgconfig.sh)
	else
		shell := $(shell rm x86_64_verilator-5.016.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/x86_64_verilator-5.016.tar.xz || rm x86_64_verilator-5.016.tar.xz)
		shell := $(shell rm -rf $(VERILATOR_ROOT_DIR))
		shell := $(shell sudo mkdir -p $(VERILATOR_ROOT_DIR) && sudo chmod 777 $(VERILATOR_ROOT_DIR) && mv x86_64_verilator-5.016.tar.xz $(VERILATOR_ROOT_DIR))
		shell := $(shell cd $(VERILATOR_ROOT_DIR) && tar -xvf x86_64_verilator-5.016.tar.xz && rm x86_64_verilator-5.016.tar.xz)
		shell := $(shell cp -f ${SIM_ROOT_DIR}/deps/tools/update_pkgconfig.sh $(VERILATOR_ROOT_DIR) && cd $(VERILATOR_ROOT_DIR) && sh update_pkgconfig.sh)
	endif
	else ifeq ($(ARCH),aarch64)
	ifeq ($(SIM_TOOL),verilator4)
		shell := $(shell rm arm64_verilator-4.228.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/arm64_verilator-4.228.tar.xz || rm arm64_verilator-4.228.tar.xz)
		shell := $(shell rm -rf $(VERILATOR_ROOT_DIR))
		shell := $(shell sudo mkdir -p $(VERILATOR_ROOT_DIR) && sudo chmod 777 $(VERILATOR_ROOT_DIR) && mv arm64_verilator-4.228.tar.xz $(VERILATOR_ROOT_DIR))
		shell := $(shell cd $(VERILATOR_ROOT_DIR) && tar -xvf arm64_verilator-4.228.tar.xz && rm arm64_verilator-4.228.tar.xz)
		shell := $(shell cp -f ${SIM_ROOT_DIR}/deps/tools/update_pkgconfig.sh $(VERILATOR_ROOT_DIR) && cd $(VERILATOR_ROOT_DIR) && sh update_pkgconfig.sh)
	else
		shell := $(shell rm arm64_verilator-5.016.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/arm64_verilator-5.016.tar.xz || rm arm64_verilator-5.016.tar.xz)
		shell := $(shell rm -rf $(VERILATOR_ROOT_DIR))
		shell := $(shell sudo mkdir -p $(VERILATOR_ROOT_DIR) && sudo chmod 777 $(VERILATOR_ROOT_DIR) && mv arm64_verilator-5.016.tar.xz $(VERILATOR_ROOT_DIR))
		shell := $(shell cd $(VERILATOR_ROOT_DIR) && tar -xvf arm64_verilator-5.016.tar.xz && rm arm64_verilator-5.016.tar.xz)
		shell := $(shell cp -f ${SIM_ROOT_DIR}/deps/tools/update_pkgconfig.sh $(VERILATOR_ROOT_DIR) && cd $(VERILATOR_ROOT_DIR) && sh update_pkgconfig.sh)
	endif
	else
		$(error Unsupported architecture: $(ARCH))
	endif
endif

SIM_TOOL_EXEC  := ${VERILATOR_ROOT_DIR}/bin/verilator
CPU_EXEC_DIR := ${BUILD_DIR}/alkaid_exec_verilator
ifeq ($(ARCH),x86_64)
VERILATOR_COMPILE_CMD := make -f Vtb_top.mk -C ${VERILATOR_BUILD_DIR} -j${VERILATOR_COMPILE_JOBS} VK_PCH_I_FAST= VK_PCH_I_SLOW=
else ifeq ($(ARCH),aarch64)
VERILATOR_COMPILE_CMD := make -f Vtb_top.mk -C ${VERILATOR_BUILD_DIR} -j${VERILATOR_COMPILE_JOBS} VK_PCH_I_FAST= VK_PCH_I_SLOW=
endif
SIM_EXEC := ${CPU_EXEC_DIR}/Vtb_top

ifeq ($(DUMPWAVE),1)
SIM_CMD := ${SIM_EXEC}  -t +itcm_init=${PROGRAM} ${TEST_PLUSARGS} $${done_arg}
else
SIM_CMD := ${SIM_EXEC}  +itcm_init=${PROGRAM} ${TEST_PLUSARGS} $${done_arg}
endif
ifeq ($(DUMPWAVE),1)
DEBUG_CMD := ${SIM_EXEC}  -t +itcm_init=${PROGRAM}
else
DEBUG_CMD := ${SIM_EXEC}  +itcm_init=${PROGRAM}
endif

ifeq ($(DUMPWAVE),1)
TEST_CMD := ${SIM_EXEC}  -t +itcm_init=${TEST_PROGRAM} | tee ${TEST_NAME}.log
else
TEST_CMD := ${SIM_EXEC} +itcm_init=${TEST_PROGRAM} | tee ${TEST_NAME}.log
endif

EXEC_POST_PROC := @cp -f ${BUILD_DIR}/verilator_build/Vtb_top ${CPU_EXEC_DIR}

endif

ifeq ($(TRUE_SIM_TOOL),vcs)
SIM_EXEC      := ${VCS_DIR}/simv +ntb_random_seed_automatic
endif
ifeq ($(TRUE_SIM_TOOL),iverilog)
CPU_EXEC_DIR := ${BUILD_DIR}/alkaid_exec_iverilog
SIM_EXEC      := ${IVERILOG_DIR}/vvp ${CPU_EXEC_DIR}/vvp.exec -lxt2
SIM_TOOL_EXEC := ${IVERILOG_DIR}/iverilog
SIM_CMD := ${SIM_EXEC} +dumpwave=${DUMPWAVE} +itcm_init=${PROGRAM} ${TEST_PLUSARGS} $${done_arg} 2>&1 | tee ${SIM_OUT_DIR}/run.log
TEST_CMD := mkdir -p ${TEST_RUNDIR} && cd ${TEST_RUNDIR} && ${SIM_EXEC} +dumpwave=${DUMPWAVE} +itcm_init=${TEST_PROGRAM} ${TEST_PLUSARGS} 2>&1 | tee ${TEST_NAME}.log
EXEC_POST_PROC := @cp -f ${BUILD_DIR}/vvp.exec ${CPU_EXEC_DIR}

ifeq ($(wildcard $(IVERILOG_DIR)),)

	ifeq ($(ARCH),x86_64)
		shell := $(shell rm iverilog12.0_x86_64.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/iverilog12.0_x86_64.tar.xz || rm iverilog12.0_x86_64.tar.xz)
		shell := $(shell rm -rf $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL))
		shell := $(shell mkdir -p $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && mv iverilog12.0_x86_64.tar.xz $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && cd $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && tar -xvf iverilog12.0_x86_64.tar.xz && rm iverilog12.0_x86_64.tar.xz)
	else ifeq ($(ARCH),aarch64)
		shell := $(shell rm iverilog12.0_arm64.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/iverilog12.0_arm64.tar.xz || rm iverilog12.0_arm64.tar.xz)
		shell := $(shell rm -rf $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL))
		shell := $(shell mkdir -p $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && mv iverilog12.0_arm64.tar.xz $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && cd $(HARDWARE_TOOLS_DIR)/$(SIM_TOOL) && tar -xvf iverilog12.0_arm64.tar.xz && rm iverilog12.0_arm64.tar.xz)
	else
		$(error Unsupported architecture: $(ARCH))
	endif
endif
endif

#To-ADD: to add RISC-V toolchain download support
ARCH := $(shell uname -m)
ifeq ($(ARCH),x86_64)
	ifeq ($(wildcard $(CC)),)
		ifeq ($(USE_OPEN_GNU_GCC),0)
		shell := $(shell rm x86_64-riscv-gnu-toolchain.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/x86_64-riscv-gnu-toolchain.tar.xz || rm x86_64-riscv-gnu-toolchain.tar.xz)
		shell := $(shell rm -rf ${SOFTWARE_TOOLS_DIR}/gcc)
		shell := $(shell mkdir -p ${SOFTWARE_TOOLS_DIR}/gcc && mv x86_64-riscv-gnu-toolchain.tar.xz ${SOFTWARE_TOOLS_DIR}/gcc && cd ${SOFTWARE_TOOLS_DIR}/gcc && tar -xvf x86_64-riscv-gnu-toolchain.tar.xz && rm x86_64-riscv-gnu-toolchain.tar.xz)
		else
		shell := $(shell rm -f riscv64-elf-ubuntu-22.04-gcc.tar.xz && wget -O riscv64-elf-ubuntu-22.04-gcc.tar.xz https://github.com/riscv-collab/riscv-gnu-toolchain/releases/download/2026.10.29/riscv64-elf-ubuntu-22.04-gcc.tar.xz && echo '610f6b108f7a59bfd7f12fddece90e7cd5faccdd951558375fd52628777b5325  riscv64-elf-ubuntu-22.04-gcc.tar.xz' | sha256sum -c - && rm -rf ${SOFTWARE_TOOLS_DIR}/gcc_open && mkdir -p ${SOFTWARE_TOOLS_DIR}/gcc_open && tar -xJf riscv64-elf-ubuntu-22.04-gcc.tar.xz -C ${SOFTWARE_TOOLS_DIR}/gcc_open && mv ${SOFTWARE_TOOLS_DIR}/gcc_open/riscv/* ${SOFTWARE_TOOLS_DIR}/gcc_open/ && rm -rf ${SOFTWARE_TOOLS_DIR}/gcc_open/riscv && rm riscv64-elf-ubuntu-22.04-gcc.tar.xz)
		endif
	endif
	ifeq ($(shell ${OPENOCD} --version 2>/dev/null | grep -F gacff23f),)
	shell := $(shell rm -f openocd-0.12.0-dev-x86_64-lin.tar.gz && wget -O openocd-0.12.0-dev-x86_64-lin.tar.gz https://github.com/raspberrypi/pico-sdk-tools/releases/download/v2.3.1-0/openocd-0.12.0%2Bdev-x86_64-lin.tar.gz && echo '7b2ad4bb310356c7e50c17d0a813f7f803765ea4a0610a2191909767835f3b0d  openocd-0.12.0-dev-x86_64-lin.tar.gz' | sha256sum -c - && rm -rf ${SOFTWARE_TOOLS_DIR}/openocd && mkdir -p ${SOFTWARE_TOOLS_DIR}/openocd && tar -xzf openocd-0.12.0-dev-x86_64-lin.tar.gz -C ${SOFTWARE_TOOLS_DIR}/openocd && mkdir -p ${SOFTWARE_TOOLS_DIR}/openocd/bin && ln -sfn ../openocd ${SOFTWARE_TOOLS_DIR}/openocd/bin/openocd && rm openocd-0.12.0-dev-x86_64-lin.tar.gz)
	endif
	ifeq ($(wildcard $(QEMU_EXEC)),)
	shell := $(shell rm openocd-12.0_x86_64.tar.xz)
	shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/x86_64_qemu-riscv.tar.xz || rm openocd-12.0_x86_64.tar.xz)
	shell := $(shell rm -rf ${SOFTWARE_TOOLS_DIR}/qemu)
	shell := $(shell mkdir -p ${SOFTWARE_TOOLS_DIR}/qemu && mv x86_64_qemu-riscv.tar.xz ${SOFTWARE_TOOLS_DIR}/qemu && cd ${SOFTWARE_TOOLS_DIR}/qemu && tar -xvf x86_64_qemu-riscv.tar.xz && rm x86_64_qemu-riscv.tar.xz)
	endif

else ifeq ($(ARCH),aarch64)

	ifeq ($(wildcard $(CC)),)
		ifeq ($(USE_OPEN_GNU_GCC),0)
		shell := $(shell rm arm64-riscv-gnu-toolchain.tar.xz)
		shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/arm64-riscv-gnu-toolchain.tar.xz || rm arm64-riscv-gnu-toolchain.tar.xz)
		shell := $(shell rm -rf ${SOFTWARE_TOOLS_DIR}/gcc)
		shell := $(shell mkdir -p ${SOFTWARE_TOOLS_DIR}/gcc && mv arm64-riscv-gnu-toolchain.tar.xz ${SOFTWARE_TOOLS_DIR}/gcc && cd ${SOFTWARE_TOOLS_DIR}/gcc && tar -xvf arm64-riscv-gnu-toolchain.tar.xz && rm arm64-riscv-gnu-toolchain.tar.xz)
		else
		shell := $(shell rm arm64-open_riscv-gnu-toolchain.tar.xz)
		shell := $(shell wget https://github.com/Little-W/riscv-gnu-toolchain/releases/download/2026.06.19/riscv-elf-ubuntu-22.04-gcc-nightly.tar.xz)
		shell := $(shell rm -rf ${SOFTWARE_TOOLS_DIR}/gcc_open)
		shell := $(shell mkdir -p ${SOFTWARE_TOOLS_DIR}/gcc_open && mv arm64-open_riscv-gnu-toolchain.tar.xz ${SOFTWARE_TOOLS_DIR}/gcc_open && cd ${SOFTWARE_TOOLS_DIR}/gcc_open && tar -xvf arm64-open_riscv-gnu-toolchain.tar.xz && rm arm64-open_riscv-gnu-toolchain.tar.xz && mv riscv/* ${SOFTWARE_TOOLS_DIR}/gcc_open && rm -rf riscv)
		endif
	endif
	ifeq ($(shell ${OPENOCD} --version 2>/dev/null | grep -F gacff23f),)
	shell := $(shell rm -f openocd-0.12.0-dev-aarch64-lin.tar.gz && wget -O openocd-0.12.0-dev-aarch64-lin.tar.gz https://github.com/raspberrypi/pico-sdk-tools/releases/download/v2.3.1-0/openocd-0.12.0%2Bdev-aarch64-lin.tar.gz && echo '7b2d56d74ca27485bfc5a72fd59ac6684877a41e09abddcc18475cc9291adff5  openocd-0.12.0-dev-aarch64-lin.tar.gz' | sha256sum -c - && rm -rf ${SOFTWARE_TOOLS_DIR}/openocd && mkdir -p ${SOFTWARE_TOOLS_DIR}/openocd && tar -xzf openocd-0.12.0-dev-aarch64-lin.tar.gz -C ${SOFTWARE_TOOLS_DIR}/openocd && mkdir -p ${SOFTWARE_TOOLS_DIR}/openocd/bin && ln -sfn ../openocd ${SOFTWARE_TOOLS_DIR}/openocd/bin/openocd && rm openocd-0.12.0-dev-aarch64-lin.tar.gz)
	endif
	ifeq ($(wildcard $(QEMU_EXEC)),)
	shell := $(shell rm arm64_qemu-riscv.tar.xz)
	shell := $(shell wget https://bitbucket.org/little-w/e203_simulator/downloads/arm64_qemu-riscv.tar.xz || rm arm64_qemu-riscv.tar.xz)
	shell := $(shell rm -rf ${SOFTWARE_TOOLS_DIR}/qemu)
	shell := $(shell mkdir -p ${SOFTWARE_TOOLS_DIR}/qemu && mv arm64_qemu-riscv.tar.xz ${SOFTWARE_TOOLS_DIR}/qemu && cd ${SOFTWARE_TOOLS_DIR}/qemu && tar -xvf arm64_qemu-riscv.tar.xz && rm arm64_qemu-riscv.tar.xz)
	endif

else
    $(error Unsupported architecture: $(ARCH))
endif

#To-ADD: to add the waveform toolSIM_TOOL_EXEC
ifeq ($(TRUE_SIM_TOOL),vcs)
WAV_TOOL := verdi
endif
ifeq ($(TRUE_SIM_TOOL),iverilog)
WAV_TOOL := gtkwave
endif
ifeq ($(TRUE_SIM_TOOL),verilator)
WAV_TOOL := gtkwave
endif
#To-ADD: to add the waveform tool options
ifeq ($(WAV_TOOL),verdi)
WAV_OPTIONS   := +v2k -sverilog
endif
ifeq ($(WAV_TOOL),gtkwave)
WAV_OPTIONS   :=
endif

ifeq ($(SMIC130LL),1)
WAV_OPTIONS   += +define+SMIC130_LL
endif
ifeq ($(GATE_SIM),1)
WAV_OPTIONS   += +define+GATE_SIM
endif
ifeq ($(GATE_SDF),1)
WAV_OPTIONS   += +define+GATE_SDF
endif


#To-ADD: to add the include dir
ifeq ($(WAV_TOOL),verdi)
WAV_INC      := +incdir+"${VSRC_DIR}/core/"+"${VSRC_DIR}/mmu/"+"${VSRC_DIR}/perips/"+"${VSRC_DIR}/perips/apb_i2c/"+"${VSRC_DIR}/utils/"
endif
ifeq ($(WAV_TOOL),gtkwave)
WAV_INC      :=
endif

#To-ADD: to add RTL and TB files
ifeq ($(WAV_TOOL),verdi)
WAV_RTL      := ${RTL_V_FILES} ${TB_V_FILES}
endif
ifeq ($(WAV_TOOL),gtkwave)
WAV_RTL      :=
endif

#To-ADD: to add the waveform file
ifeq ($(WAV_TOOL),verdi)
WAV_FILE      := -ssf ${TEST_RUNDIR}/tb_top.fsdb
endif
ifeq ($(WAV_TOOL),gtkwave)
TEST_WAV_FILE      := ${TEST_RUNDIR}/tb_top.vcd
SIM_WAV_FILE 	   := ${SIM_OUT_DIR}/tb_top.vcd
endif

# 支持PC_WRITE_TOHOST参数，控制tb_top.sv中的宏定义
PC_WRITE_TOHOST ?= 0
# Keep the cache key below NAME_MAX (255 bytes).  It must still encode every
# compile-time feature, otherwise different configurations can incorrectly
# reuse a Verilator executable.
BPU_COMPILE_FLG := b$(BPU_BHT_ENTRIES)-$(ENABLE_BPU_LOOP_PRED)-$(BPU_LOOP_ENTRIES)-$(BPU_LOOP_TAG_WIDTH)-$(BPU_LOOP_COUNT_WIDTH)-$(ENABLE_BPU_CORR_PRED)-$(BPU_CORR_HISTORY_ENTRIES)-$(BPU_CORR_HISTORY_BITS)-$(BPU_CORR_PHT_ENTRIES)-$(BPU_JALR_ENTRIES)-$(BPU_RAS_DEPTH)-$(ENABLE_BPU_ENHANCED)-$(ENABLE_BPU_TAGE)-$(BPU_BTB_SETS)-$(BPU_GSHARE_ENTRIES)-$(BPU_GHR_BITS)-$(BPU_ENH_RAS_DEPTH)-$(BPU_TAGE_TABLES)-$(BPU_TAGE_ENTRIES)-$(BPU_TAGE_TAG_WIDTH)-$(BPU_TAGE_HIST0)-$(BPU_TAGE_HIST1)-$(BPU_TAGE_HIST2)-$(BPU_TAGE_HIST3)
COMPILE_FLG := compile_npu$(ENABLE_NPU_AXI)_$(SIM_TOOL)_x$(XLEN)_p$(PIPELINE_STAGES)_z$(ENABLE_ZBA)$(ENABLE_ZBB)$(ENABLE_ZBS)$(ENABLE_ZBC)_ca$(ENABLE_C)$(ENABLE_A)_m$(ENABLE_MISALIGNED_DATA)_h$(ENABLE_LSU_HOT_CACHE)-$(LSU_HOT_CACHE_DEPTH)-$(LSU_HOT_CACHE_WAYS)_csr$(ENABLE_CSR_READ_PREDECODE)_pp$(AXI_PINGPONG_MASTER_STAGES)-$(AXI_PINGPONG_SLAVE_STAGES)_ic$(ENABLE_ICACHE)-$(ICACHE_ENTRIES)-$(ICACHE_WAYS)-$(ICACHE_OUTSTANDING_DEPTH)-$(ICACHE_PREFETCH)_dc$(ENABLE_DCACHE)-$(DCACHE_ENTRIES)-$(DCACHE_WAYS)-$(DCACHE_OUTSTANDING_DEPTH)-$(DCACHE_PREFETCH)_i$(INIT_ITCM)$(INIT_DTCM)-$(DTCM_REGISTER_RDATA)_$(BPU_COMPILE_FLG)_q$(PC_WRITE_TOHOST)_u$(ENABLE_UART_SIM)_j$(JYD_PLATFORM)_$(OS_COMPILE_FLG)$(P8_COMPILE_FLG)_o$(VERILATOR_OPT_FLG).flg

define enable_pc_write_tohost
	@sed -i '/^`define ENABLE_PC_WRITE_TOHOST$$/d' ${VTB_DIR}/tb_top.sv
	@sed -i '/^\/\/ ToHost程序地址,用于监控测试是否结束$$/a\`define ENABLE_PC_WRITE_TOHOST' ${VTB_DIR}/tb_top.sv
endef

define disable_pc_write_tohost
	@sed -i '/^`define ENABLE_PC_WRITE_TOHOST$$/d' ${VTB_DIR}/tb_top.sv
endef

all: run

$(COMPILE_FLG): ${RTL_V_FILES} ${TB_V_FILES}
	@-rm -rf compile*.flg
	@rm -rf ${CPU_EXEC_DIR}
	@mkdir -p ${CPU_EXEC_DIR}
	@sed -i '/^`define verilator4$$/d;/^`define verilator5$$/d;/^`define vcs$$/d;/^`define iverilog$$/d' ${VTB_DIR}/tb_top.sv
	@sed -i '1i\`define ${SIM_TOOL}\'  ${VTB_DIR}/tb_top.sv
ifeq ($(PC_WRITE_TOHOST),1)
	$(enable_pc_write_tohost)
else
	$(disable_pc_write_tohost)
endif
	${SIM_TOOL_EXEC} ${SIM_OPTIONS}  ${RTL_V_FILES} ${TB_V_FILES} ${VERILATOR_CC_FILE} ${SIM_OPTIONS_BACK}
	${VERILATOR_COMPILE_CMD}
	${EXEC_POST_PROC}
	@touch $(COMPILE_FLG)

compile:
	@if [ "$$(ls -t compile*.flg 2>/dev/null | head -n 1)" != "$(COMPILE_FLG)" ]; then \
		rm -f $(COMPILE_FLG); \
	fi
	@$(MAKE) $(COMPILE_FLG)

wave:
	gvim -p ${PROGRAM}.dump &
	${WAV_TOOL} ${WAV_OPTIONS} ${WAV_INC} ${WAV_RTL} ${SIM_WAV_FILE}  &

run:
	@rm -rf ${SIM_OUT_DIR}
	@mkdir ${SIM_OUT_DIR}
	@done_arg=""; \
	if [ -z "$(filter +program_done_pc=%,$(TEST_PLUSARGS))" ] && [ -f "${PROGRAM}.dump" ]; then \
		done_pc=$$(awk '$$2 == "<__alkaid_program_done>:" { print $$1; exit }' "${PROGRAM}.dump"); \
		if [ -n "$$done_pc" ]; then \
			done_arg="+program_done_pc=$$done_pc"; \
			echo "Program completion address: 0x$$done_pc"; \
		fi; \
	fi; \
	cd ${SIM_OUT_DIR}; ${SIM_CMD}

test:
	@if [ ! -e ${TEST_RUNDIR} ] ;	\
	then 	\
		mkdir ${TEST_RUNDIR} ;	\
	fi
	echo ${TEST_CMD}
	cd ${TEST_RUNDIR};${TEST_CMD}
	@if [ ${DUMPWAVE} -eq 1 ];	\
	then	\
		gvim -p ${TEST_PROGRAM}.dump & ${WAV_TOOL} ${WAV_OPTIONS} ${WAV_INC} ${WAV_RTL} ${TEST_WAV_FILE} &   \
	fi

debug_env:
	$(eval SIM_OPTIONS  += +incdir+${JTAG_DIR} -CFLAGS -I${JTAG_DIR})
	$(eval VERILATOR_CC_FILE  += ${JTAG_DIR}/jtag_common.c)
	$(eval VERILATOR_CC_FILE  += ${JTAG_DIR}/jtagServer.cpp)
	$(eval SIM_OPTIONS_BACK  += -DJTAGVPI=1 -CFLAGS -DJTAGVPI=1 -Dalkaid_CFG_ITCM_ADDR_WIDTH=20)


debug_sim: debug_env compile
	@rm -rf ${SIM_OUT_DIR}
	@mkdir ${SIM_OUT_DIR}
	@cd ${SIM_OUT_DIR};${DEBUG_CMD}

debug_openocd: 
	${OPENOCD} -s ${JTAG_DIR} -f hbird-alkaid.cfg

debug_gdb:
	gvim -p ${PROGRAM}.dump &
	${GDB} -ex "set remotetimeout 14000" -ex "target extended-remote localhost:3333"  -ex "info reg" ${PROGRAM}.elf

.PHONY: run
