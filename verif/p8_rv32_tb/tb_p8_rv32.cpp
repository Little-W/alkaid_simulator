// ============================================================================
// Alkaid P8 RV32IMAC + Sv32 SoC Wrapper Verilator Testbench
//
// Drives Vp8_soc_wrapper end-to-end (p8_core_top + mmu_top Sv32 + p8_mem_bridge)
// with configurable AXI4 bus data width (BUS_DATA_WIDTH = 32, 64, or 128),
// decoupled from XLEN = 32.
//
// Memory Map:
//   0x0001_0000 .. 0x0001_0FFF : BootROM trampoline -> jumps to entry (0x8000_0000)
//   0x1000_0000                : UART TX (byte write prints char to stdout)
//   0x1000_0005                : UART LSR (read returns 0x60 = TX empty/ready)
//   0x1000_0008                : tohost (write 1 = PASS; 0xDEAD = trap; else FAIL)
//   0x8000_0000 .. 0x83FF_FFFF : 64 MB simulated DRAM (flat .bin loaded at base)
// ============================================================================

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <type_traits>
#include <vector>

#include "verilated.h"
#include "verilated_vcd_c.h"
#include "Vp8_soc_wrapper.h"
#include "Vp8_soc_wrapper___024root.h"

#ifndef BUS_DATA_WIDTH
#define BUS_DATA_WIDTH 32
#endif

static_assert(BUS_DATA_WIDTH == 32 || BUS_DATA_WIDTH == 64 || BUS_DATA_WIDTH == 128,
              "BUS_DATA_WIDTH must be 32, 64, or 128");

namespace {

constexpr int      BUS_BYTES     = BUS_DATA_WIDTH / 8;
constexpr uint64_t BUS_ALIGN_MSK = static_cast<uint64_t>(BUS_BYTES) - 1ULL;

constexpr uint64_t BOOTROM_BASE  = 0x00010000ULL;
constexpr uint64_t BOOTROM_SIZE  = 4096ULL;
constexpr uint64_t BOOTROM_END   = BOOTROM_BASE + BOOTROM_SIZE;

constexpr uint64_t MMIO_BASE     = 0x10000000ULL;
constexpr uint64_t MMIO_END      = 0x10001000ULL;
constexpr uint64_t UART_TX_ADDR  = 0x10000000ULL;
constexpr uint64_t UART_LSR_ADDR = 0x10000005ULL;
constexpr uint64_t TOHOST_ADDR   = 0x10000008ULL;

constexpr uint64_t RAM_BASE      = 0x80000000ULL;
constexpr uint64_t RAM_SIZE      = 64ULL * 1024ULL * 1024ULL; // 64 MB
constexpr uint64_t RAM_END       = RAM_BASE + RAM_SIZE;

// ----------------------------------------------------------------------------
// Width-Agnostic AXI Data Beat Helpers (32-bit, 64-bit, 128-bit VlWide<4>)
// ----------------------------------------------------------------------------
struct AxiDataBeat {
    uint8_t bytes[16] = {0};
};

template <typename T>
inline void zero_axi_data(T& port) {
    port = 0;
}

inline void zero_axi_data(VlWide<4>& port) {
    port[0] = 0;
    port[1] = 0;
    port[2] = 0;
    port[3] = 0;
}

inline void drive_axi_data(uint32_t& port, const AxiDataBeat& beat) {
    uint32_t v = 0;
    std::memcpy(&v, beat.bytes, 4);
    port = v;
}

inline void drive_axi_data(uint64_t& port, const AxiDataBeat& beat) {
    uint64_t v = 0;
    std::memcpy(&v, beat.bytes, 8);
    port = v;
}

inline void drive_axi_data(VlWide<4>& port, const AxiDataBeat& beat) {
    for (int i = 0; i < 4; ++i) {
        uint32_t w = 0;
        std::memcpy(&w, beat.bytes + i * 4, 4);
        port[i] = w;
    }
}

inline AxiDataBeat sample_axi_data(uint32_t port) {
    AxiDataBeat beat;
    std::memcpy(beat.bytes, &port, 4);
    return beat;
}

inline AxiDataBeat sample_axi_data(uint64_t port) {
    AxiDataBeat beat;
    std::memcpy(beat.bytes, &port, 8);
    return beat;
}

inline AxiDataBeat sample_axi_data(const VlWide<4>& port) {
    AxiDataBeat beat;
    for (int i = 0; i < 4; ++i) {
        uint32_t w = port[i];
        std::memcpy(beat.bytes + i * 4, &w, 4);
    }
    return beat;
}

std::string format_beat_hex(const AxiDataBeat& beat) {
    char buf[40];
    int pos = 0;
    for (int i = BUS_BYTES - 1; i >= 0; --i) {
        pos += std::snprintf(buf + pos, sizeof(buf) - pos, "%02x", beat.bytes[i]);
    }
    return std::string(buf);
}

// ----------------------------------------------------------------------------
// Optional Internal Observability via C++17 SFINAE (safe with/without --trace)
// ----------------------------------------------------------------------------
template <typename T, typename = void>
struct has_cycle_count : std::false_type {};
template <typename T>
struct has_cycle_count<T, std::void_t<decltype(std::declval<T*>()->p8_soc_wrapper__DOT__p8_o_cycle_count)>>
    : std::true_type {};

template <typename T, typename = void>
struct has_instret_count : std::false_type {};
template <typename T>
struct has_instret_count<T, std::void_t<decltype(std::declval<T*>()->p8_soc_wrapper__DOT__p8_o_instret_count)>>
    : std::true_type {};

template <typename T, typename = void>
struct has_commit_obs : std::false_type {};
template <typename T>
struct has_commit_obs<T, std::void_t<
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__p8_o_commit_count),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_commit_valid0),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_commit_pc0)>>
    : std::true_type {};

template <typename T, typename = void>
struct has_trap_obs : std::false_type {};
template <typename T>
struct has_trap_obs<T, std::void_t<
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_trap_valid),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_mcause),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_mepc),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_scause),
    decltype(std::declval<T*>()->p8_soc_wrapper__DOT__dbg_sepc)>>
    : std::true_type {};

template <typename RootT>
bool read_core_cycle_count(const RootT* r, uint64_t& out) {
    if constexpr (has_cycle_count<RootT>::value) {
        out = static_cast<uint64_t>(r->p8_soc_wrapper__DOT__p8_o_cycle_count);
        return true;
    } else {
        (void)r;
        out = 0;
        return false;
    }
}

template <typename RootT>
bool read_core_instret_count(const RootT* r, uint64_t& out) {
    if constexpr (has_instret_count<RootT>::value) {
        out = static_cast<uint64_t>(r->p8_soc_wrapper__DOT__p8_o_instret_count);
        return true;
    } else {
        (void)r;
        out = 0;
        return false;
    }
}

template <typename RootT>
bool read_core_commit(const RootT* r, uint32_t& cnt, bool& valid0, uint32_t& pc0) {
    if constexpr (has_commit_obs<RootT>::value) {
        cnt    = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__p8_o_commit_count);
        valid0 = (r->p8_soc_wrapper__DOT__dbg_commit_valid0 != 0);
        pc0    = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__dbg_commit_pc0);
        return true;
    } else {
        (void)r;
        cnt    = 0;
        valid0 = false;
        pc0    = 0;
        return false;
    }
}

template <typename RootT>
bool read_core_trap(const RootT* r, bool& valid, uint32_t& mcause, uint32_t& mepc,
                    uint32_t& scause, uint32_t& sepc) {
    if constexpr (has_trap_obs<RootT>::value) {
        valid  = (r->p8_soc_wrapper__DOT__dbg_trap_valid != 0);
        mcause = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__dbg_mcause);
        mepc   = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__dbg_mepc);
        scause = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__dbg_scause);
        sepc   = static_cast<uint32_t>(r->p8_soc_wrapper__DOT__dbg_sepc);
        return true;
    } else {
        (void)r;
        valid  = false;
        mcause = 0;
        mepc   = 0;
        scause = 0;
        sepc   = 0;
        return false;
    }
}

// ----------------------------------------------------------------------------
// AXI4 Slave Channel FSMs (supports FIXED, INCR, WRAP; narrow & full bursts)
// ----------------------------------------------------------------------------
uint64_t calc_axi_beat_addr(uint64_t base_addr, uint32_t len, uint32_t size,
                            uint32_t burst, uint32_t beat) {
    uint64_t stride = 1ULL << size;
    if (burst == 0) {
        // FIXED
        return base_addr;
    } else if (burst == 2) {
        // WRAP
        uint64_t total_bytes = stride * (static_cast<uint64_t>(len) + 1ULL);
        uint64_t wrap_mask   = total_bytes - 1ULL;
        uint64_t aligned     = base_addr & ~wrap_mask;
        uint64_t start_beat  = base_addr & ~(stride - 1ULL);
        return aligned | ((start_beat + static_cast<uint64_t>(beat) * stride) & wrap_mask);
    } else {
        // INCR
        if (beat == 0) {
            return base_addr;
        }
        return (base_addr & ~(stride - 1ULL)) + static_cast<uint64_t>(beat) * stride;
    }
}

struct AxiReadChannel {
    bool        active    = false;
    int         latency   = 1;
    int         countdown = 0;
    uint32_t    id        = 0;
    uint64_t    base_addr = 0;
    uint32_t    len       = 0;
    uint32_t    size      = 2;
    uint32_t    burst     = 1;
    uint32_t    beat      = 0;

    bool        rvalid    = false;
    AxiDataBeat rdata     = {};
    bool        rlast     = false;
    uint8_t     rresp     = 0;

    uint64_t beat_addr() const {
        return calc_axi_beat_addr(base_addr, len, size, burst, beat);
    }
};

struct AxiWriteChannel {
    bool     aw_active = false;
    uint32_t id        = 0;
    uint64_t base_addr = 0;
    uint32_t len       = 0;
    uint32_t size      = 2;
    uint32_t burst     = 1;
    uint32_t beat      = 0;

    bool     bvalid    = false;
    uint32_t bid       = 0;
    uint8_t  bresp     = 0;

    uint64_t beat_addr() const {
        return calc_axi_beat_addr(base_addr, len, size, burst, beat);
    }
};

// ----------------------------------------------------------------------------
// Memory & MMIO Model
// ----------------------------------------------------------------------------
struct SimMemory {
    std::vector<uint8_t> bootrom;
    std::vector<uint8_t> ram;

    bool        tohost_written = false;
    uint32_t    tohost_val     = 0;
    std::string uart_buf;

    explicit SimMemory(uint32_t entry_addr)
        : bootrom(BOOTROM_SIZE, 0), ram(RAM_SIZE, 0) {
        init_bootrom(entry_addr);
    }

    void init_bootrom(uint32_t entry_addr) {
        // Fill BootROM with RV32I NOP (addi x0, x0, 0 = 0x00000013)
        constexpr uint32_t RV32_NOP = 0x00000013U;
        for (uint64_t off = 0; off < BOOTROM_SIZE; off += 4) {
            std::memcpy(&bootrom[off], &RV32_NOP, 4);
        }
        // 2-instruction trampoline to entry_addr:
        //   lui  t0, %hi(entry_addr)   (handles sign-extension of lo[11])
        //   jalr zero, t0, %lo(entry_addr)
        uint32_t hi    = (entry_addr + 0x800U) & 0xFFFFF000U;
        uint32_t lo    = entry_addr & 0xFFFU;
        uint32_t insn0 = hi | (5U << 7) | 0x37U;
        uint32_t insn1 = (lo << 20) | (5U << 15) | 0x67U;
        std::memcpy(&bootrom[0], &insn0, 4);
        std::memcpy(&bootrom[4], &insn1, 4);
    }

    uint8_t read_byte(uint64_t addr) const {
        if (addr >= RAM_BASE && addr < RAM_END) {
            return ram[addr - RAM_BASE];
        }
        if (addr >= BOOTROM_BASE && addr < BOOTROM_END) {
            return bootrom[addr - BOOTROM_BASE];
        }
        if (addr == UART_LSR_ADDR) {
            return 0x60U; // NS16550A LSR: THRE | TEMT
        }
        return 0U;
    }

    AxiDataBeat read_beat(uint64_t beat_addr) const {
        AxiDataBeat beat;
        uint64_t bus_base = beat_addr & ~BUS_ALIGN_MSK;
        // Fast path for DRAM
        if (bus_base >= RAM_BASE && (bus_base + BUS_BYTES) <= RAM_END) {
            std::memcpy(beat.bytes, &ram[bus_base - RAM_BASE], BUS_BYTES);
            return beat;
        }
        // Fast path for BootROM
        if (bus_base >= BOOTROM_BASE && (bus_base + BUS_BYTES) <= BOOTROM_END) {
            std::memcpy(beat.bytes, &bootrom[bus_base - BOOTROM_BASE], BUS_BYTES);
            return beat;
        }
        // General byte-wise fallback (MMIO / boundary)
        for (int b = 0; b < BUS_BYTES; ++b) {
            beat.bytes[b] = read_byte(bus_base + static_cast<uint64_t>(b));
        }
        return beat;
    }

    void write_beat(uint64_t beat_addr, const AxiDataBeat& beat, uint32_t wstrb) {
        uint64_t bus_base = beat_addr & ~BUS_ALIGN_MSK;

        // Fast path: full DRAM beat
        if (bus_base >= RAM_BASE && (bus_base + BUS_BYTES) <= RAM_END) {
            uint64_t off = bus_base - RAM_BASE;
            for (int b = 0; b < BUS_BYTES; ++b) {
                if ((wstrb >> b) & 1U) {
                    ram[off + b] = beat.bytes[b];
                }
            }
            return;
        }

        // MMIO region: handle lane-by-lane so 32-bit, 64-bit, and 128-bit
        // buses all decode UART_TX (0x1000_0000) and TOHOST (0x1000_0008)
        // accurately even when both fall inside the same 16-byte beat.
        if (bus_base >= MMIO_BASE && bus_base < MMIO_END) {
            bool     saw_tohost_byte = false;
            uint32_t tohost_accum    = 0;

            for (int b = 0; b < BUS_BYTES; ++b) {
                if (!((wstrb >> b) & 1U)) {
                    continue;
                }
                uint64_t byte_addr = bus_base + static_cast<uint64_t>(b);
                if (byte_addr == UART_TX_ADDR) {
                    char c = static_cast<char>(beat.bytes[b]);
                    uart_buf.push_back(c);
                    std::fputc(c, stdout);
                    std::fflush(stdout);
                } else if (byte_addr >= TOHOST_ADDR && byte_addr < (TOHOST_ADDR + 4ULL)) {
                    uint32_t shift = static_cast<uint32_t>((byte_addr - TOHOST_ADDR) * 8ULL);
                    tohost_accum |= static_cast<uint32_t>(beat.bytes[b]) << shift;
                    saw_tohost_byte = true;
                }
            }

            if (saw_tohost_byte) {
                tohost_written = true;
                tohost_val     = tohost_accum;
            }
            return;
        }

        std::fprintf(stderr,
                     "[TB WARN] Out-of-range write addr=0x%08llx bus_base=0x%08llx "
                     "wdata=0x%s wstrb=0x%0*x\n",
                     static_cast<unsigned long long>(beat_addr),
                     static_cast<unsigned long long>(bus_base),
                     format_beat_hex(beat).c_str(),
                     BUS_BYTES / 4,
                     static_cast<unsigned>(wstrb));
    }
};

void print_usage(const char* prog) {
    std::fprintf(stderr,
        "Usage: %s --bin <path> [options]\n"
        "Options:\n"
        "  --bin <path>        Flat binary loaded at 0x%08llx (required)\n"
        "  --entry <addr>      BootROM jump target address (default: 0x%08llx)\n"
        "  --max-cycles <N>    Maximum simulation cycles (default: 500000)\n"
        "  --watchdog <N>      Hang watchdog threshold in cycles (default: 10000)\n"
        "  --trace <vcd>       Dump VCD waveform to file\n"
        "  --trace-from <N>    Start VCD dumping at cycle N (default: 0)\n"
        "  --trace-traps       Log trap events to stderr (when observable)\n"
        "  --verbose           Log AXI transactions and commits to stderr\n"
        "  -h, --help          Show this help\n",
        prog,
        static_cast<unsigned long long>(RAM_BASE),
        static_cast<unsigned long long>(RAM_BASE));
}

} // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string bin_path;
    std::string trace_path;
    uint32_t    entry_addr     = static_cast<uint32_t>(RAM_BASE);
    uint64_t    trace_from     = 0;
    uint64_t    max_cycles     = 500000ULL;
    uint64_t    watchdog_limit = 10000ULL;
    bool        trace_traps    = false;
    bool        verbose        = false;

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--bin" && i + 1 < argc) {
            bin_path = argv[++i];
        } else if (arg == "--entry" && i + 1 < argc) {
            entry_addr = static_cast<uint32_t>(std::strtoul(argv[++i], nullptr, 0));
        } else if (arg == "--max-cycles" && i + 1 < argc) {
            max_cycles = std::strtoull(argv[++i], nullptr, 0);
        } else if (arg == "--watchdog" && i + 1 < argc) {
            watchdog_limit = std::strtoull(argv[++i], nullptr, 0);
        } else if (arg == "--trace" && i + 1 < argc) {
            trace_path = argv[++i];
        } else if (arg == "--trace-from" && i + 1 < argc) {
            trace_from = std::strtoull(argv[++i], nullptr, 0);
        } else if (arg == "--trace-traps") {
            trace_traps = true;
        } else if (arg == "--verbose") {
            verbose = true;
        } else if (arg == "-h" || arg == "--help") {
            print_usage(argv[0]);
            return 0;
        } else if (arg[0] != '+') {
            std::fprintf(stderr, "Unknown argument: %s\n", arg.c_str());
            print_usage(argv[0]);
            return 1;
        }
    }

    if (bin_path.empty()) {
        std::fprintf(stderr, "ERROR: --bin <path> is required\n");
        print_usage(argv[0]);
        return 1;
    }

    // Allocate BootROM + 64 MB DRAM and load flat binary at 0x8000_0000
    SimMemory mem(entry_addr);
    {
        std::ifstream fin(bin_path, std::ios::binary | std::ios::ate);
        if (!fin) {
            std::fprintf(stderr, "ERROR: Failed to open binary: %s\n", bin_path.c_str());
            return 1;
        }
        std::streamsize sz = fin.tellg();
        if (sz <= 0 || static_cast<uint64_t>(sz) > RAM_SIZE) {
            std::fprintf(stderr, "ERROR: Invalid binary size: %lld bytes\n",
                         static_cast<long long>(sz));
            return 1;
        }
        fin.seekg(0, std::ios::beg);
        if (!fin.read(reinterpret_cast<char*>(mem.ram.data()), sz)) {
            std::fprintf(stderr, "ERROR: Failed to read binary: %s\n", bin_path.c_str());
            return 1;
        }
        std::fprintf(stderr,
                     "[TB] P8 RV32 (BUS_DATA_WIDTH=%d): Loaded %lld bytes from %s -> 0x%08llx (entry=0x%08x)\n",
                     BUS_DATA_WIDTH,
                     static_cast<long long>(sz),
                     bin_path.c_str(),
                     static_cast<unsigned long long>(RAM_BASE),
                     entry_addr);
    }

    auto* dut = new Vp8_soc_wrapper;
    VerilatedVcdC* tfp = nullptr;
    if (!trace_path.empty()) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        dut->trace(tfp, 99);
        tfp->open(trace_path.c_str());
        std::fprintf(stderr, "[TB] VCD trace enabled: %s (from cycle %llu)\n",
                     trace_path.c_str(), static_cast<unsigned long long>(trace_from));
    }

    // Initialize all DUT inputs
    dut->clk                = 0;
    dut->rst_n              = 0;
    dut->boot_sel_i         = 1; // Boot from BootROM (0x0001_0000) -> jumps to entry_addr

    // Legacy P5 CLINT sideband inputs (tied off)
    dut->clint_int_addr_i   = 0;
    dut->clint_int_jump_i   = 0;
    dut->clint_int_assert_i = 0;
    dut->clint_we_i         = 0;
    dut->clint_waddr_i      = 0;
    dut->clint_raddr_i      = 0;
    dut->clint_data_i       = 0;
    dut->irq_sources        = 0;
    dut->clint_priv_we_i    = 0;
    dut->clint_priv_next_i  = 0;

    // Timer and interrupt inputs
    dut->mtime_i            = 0;
    dut->meip_i             = 0;
    dut->mtip_i             = 0;
    dut->msip_i             = 0;
    dut->seip_i             = 0;

    // M0 AXI4 Read-Only Instruction Slave inputs
    dut->M0_AXI_ARREADY     = 0;
    dut->M0_AXI_RID         = 0;
    zero_axi_data(dut->M0_AXI_RDATA);
    dut->M0_AXI_RRESP       = 0;
    dut->M0_AXI_RLAST       = 0;
    dut->M0_AXI_RVALID      = 0;

    // M1 AXI4 Read/Write Data Slave inputs
    dut->M1_AXI_AWREADY     = 0;
    dut->M1_AXI_WREADY      = 0;
    dut->M1_AXI_BID         = 0;
    dut->M1_AXI_BRESP       = 0;
    dut->M1_AXI_BVALID      = 0;
    dut->M1_AXI_ARREADY     = 0;
    dut->M1_AXI_RID         = 0;
    zero_axi_data(dut->M1_AXI_RDATA);
    dut->M1_AXI_RRESP       = 0;
    dut->M1_AXI_RLAST       = 0;
    dut->M1_AXI_RVALID      = 0;

    // Direct ITCM/DTCM inputs (tied off)
    dut->itcm_gnt_i         = 0;
    zero_axi_data(dut->itcm_rdata_i);
    dut->itcm_rvalid_i      = 0;
    zero_axi_data(dut->dtcm_rdata_i);
    dut->dtcm_rvalid_i      = 0;
    dut->dtcm_gnt_i         = 0;
    dut->dtcm_axi_rd_busy_i = 0;

    // JTAG Debug Module inputs (tied off)
    dut->dbg_halt_req_i     = 0;
    dut->dbg_resume_req_i   = 0;
    dut->dbg_resethaltreq_i = 0;
    dut->dbg_gpr_we_i       = 0;
    dut->dbg_gpr_addr_i     = 0;
    dut->dbg_gpr_wdata_i    = 0;
    dut->dbg_csr_we_i       = 0;
    dut->dbg_csr_addr_i     = 0;
    dut->dbg_csr_wdata_i    = 0;
    dut->dbg_progbuf_run_i  = 0;
    dut->dbg_progbuf0_i     = 0;
    dut->dbg_progbuf1_i     = 0;
    dut->dbg_progbuf2_i     = 0;
    dut->dbg_progbuf3_i     = 0;

    AxiReadChannel  m0_rd;
    AxiReadChannel  m1_rd;
    AxiWriteChannel m1_wr;
    m0_rd.latency = 1;
    m1_rd.latency = 1;

    uint64_t sim_time = 0;
    auto tick_reset = [&]() {
        dut->clk = 0;
        dut->eval();
        if (tfp && trace_from == 0) tfp->dump(sim_time);
        sim_time++;
        dut->clk = 1;
        dut->eval();
        if (tfp && trace_from == 0) tfp->dump(sim_time);
        sim_time++;
    };

    // Hold active-low reset for 10 cycles
    for (int i = 0; i < 10; ++i) {
        tick_reset();
    }
    dut->rst_n = 1;

    int      tohost_drain_cnt = 0;
    uint64_t no_progress_cyc  = 0;
    uint32_t last_pcs[16]     = {0};
    uint64_t pc_ring_idx      = 0;
    uint64_t total_commits_tb = 0;

    auto     t_start   = std::chrono::steady_clock::now();
    int      exit_code = 0;
    uint64_t sim_cycle = 0;

    for (sim_cycle = 0; sim_cycle < max_cycles; ++sim_cycle) {
        // --------------------------------------------------------------------
        // Phase 1: Drive slave outputs & mtime on clk=0 and evaluate comb logic
        // --------------------------------------------------------------------
        dut->clk     = 0;
        dut->mtime_i = sim_cycle;

        dut->M0_AXI_ARREADY = (!m0_rd.active) ? 1 : 0;
        dut->M0_AXI_RVALID  = m0_rd.rvalid ? 1 : 0;
        dut->M0_AXI_RID     = m0_rd.id;
        drive_axi_data(dut->M0_AXI_RDATA, m0_rd.rdata);
        dut->M0_AXI_RRESP   = m0_rd.rresp;
        dut->M0_AXI_RLAST   = m0_rd.rlast ? 1 : 0;

        dut->M1_AXI_ARREADY = (!m1_rd.active) ? 1 : 0;
        dut->M1_AXI_RVALID  = m1_rd.rvalid ? 1 : 0;
        dut->M1_AXI_RID     = m1_rd.id;
        drive_axi_data(dut->M1_AXI_RDATA, m1_rd.rdata);
        dut->M1_AXI_RRESP   = m1_rd.rresp;
        dut->M1_AXI_RLAST   = m1_rd.rlast ? 1 : 0;

        dut->M1_AXI_AWREADY = (!m1_wr.aw_active && !m1_wr.bvalid) ? 1 : 0;
        dut->M1_AXI_WREADY  = (m1_wr.aw_active  && !m1_wr.bvalid) ? 1 : 0;
        dut->M1_AXI_BVALID  = m1_wr.bvalid ? 1 : 0;
        dut->M1_AXI_BID     = m1_wr.bid;
        dut->M1_AXI_BRESP   = m1_wr.bresp;

        dut->eval();
        if (tfp && sim_cycle >= trace_from) tfp->dump(sim_time);
        sim_time++;

        // --------------------------------------------------------------------
        // Phase 2: Sample AXI handshakes & optional commit/trap observability
        // --------------------------------------------------------------------
        bool m0_ar_hs = (dut->M0_AXI_ARVALID != 0) && (dut->M0_AXI_ARREADY != 0);
        bool m0_r_hs  = (dut->M0_AXI_RVALID  != 0) && (dut->M0_AXI_RREADY  != 0);

        bool m1_ar_hs = (dut->M1_AXI_ARVALID != 0) && (dut->M1_AXI_ARREADY != 0);
        bool m1_r_hs  = (dut->M1_AXI_RVALID  != 0) && (dut->M1_AXI_RREADY  != 0);

        bool m1_aw_hs = (dut->M1_AXI_AWVALID != 0) && (dut->M1_AXI_AWREADY != 0);
        bool m1_w_hs  = (dut->M1_AXI_WVALID  != 0) && (dut->M1_AXI_WREADY  != 0);
        bool m1_b_hs  = (dut->M1_AXI_BVALID  != 0) && (dut->M1_AXI_BREADY  != 0);

        uint32_t m0_arid    = dut->M0_AXI_ARID;
        uint64_t m0_araddr  = static_cast<uint64_t>(dut->M0_AXI_ARADDR);
        uint32_t m0_arlen   = dut->M0_AXI_ARLEN;
        uint32_t m0_arsize  = dut->M0_AXI_ARSIZE;
        uint32_t m0_arburst = dut->M0_AXI_ARBURST;

        uint32_t m1_arid    = dut->M1_AXI_ARID;
        uint64_t m1_araddr  = static_cast<uint64_t>(dut->M1_AXI_ARADDR);
        uint32_t m1_arlen   = dut->M1_AXI_ARLEN;
        uint32_t m1_arsize  = dut->M1_AXI_ARSIZE;
        uint32_t m1_arburst = dut->M1_AXI_ARBURST;

        uint32_t m1_awid    = dut->M1_AXI_AWID;
        uint64_t m1_awaddr  = static_cast<uint64_t>(dut->M1_AXI_AWADDR);
        uint32_t m1_awlen   = dut->M1_AXI_AWLEN;
        uint32_t m1_awsize  = dut->M1_AXI_AWSIZE;
        uint32_t m1_awburst = dut->M1_AXI_AWBURST;

        AxiDataBeat m1_wdata = sample_axi_data(dut->M1_AXI_WDATA);
        uint32_t    m1_wstrb = static_cast<uint32_t>(dut->M1_AXI_WSTRB);
        bool        m1_wlast = (dut->M1_AXI_WLAST != 0);

        uint32_t c_cnt    = 0;
        bool     c_valid0 = false;
        uint32_t c_pc0    = 0;
        bool     has_cobs = read_core_commit(dut->rootp, c_cnt, c_valid0, c_pc0);

        bool     trap_v   = false;
        uint32_t mcause   = 0, mepc = 0, scause = 0, sepc = 0;
        if (trace_traps && read_core_trap(dut->rootp, trap_v, mcause, mepc, scause, sepc) && trap_v) {
            std::fprintf(stderr,
                         "[CYC %llu] TRAP priv=%u mcause=0x%08x mepc=0x%08x scause=0x%08x sepc=0x%08x\n",
                         static_cast<unsigned long long>(sim_cycle),
                         static_cast<unsigned>(dut->cur_priv_o),
                         mcause, mepc, scause, sepc);
        }

        // --------------------------------------------------------------------
        // Phase 3: Rising clock edge (DUT registers update)
        // --------------------------------------------------------------------
        dut->clk = 1;
        dut->eval();
        if (tfp && sim_cycle >= trace_from) tfp->dump(sim_time);
        sim_time++;

        // --------------------------------------------------------------------
        // Phase 4: Update watchdog & AXI4 slave FSMs
        // --------------------------------------------------------------------
        if (has_cobs) {
            if (c_cnt > 0) {
                no_progress_cyc = 0;
                total_commits_tb += c_cnt;
                if (c_valid0) {
                    last_pcs[pc_ring_idx++ & 15] = c_pc0;
                }
                if (verbose) {
                    std::fprintf(stderr, "[CYC %llu] COMMIT cnt=%u pc0=0x%08x priv=%u satp=0x%08x\n",
                                 static_cast<unsigned long long>(sim_cycle),
                                 c_cnt, c_pc0,
                                 static_cast<unsigned>(dut->cur_priv_o),
                                 static_cast<unsigned>(dut->csr_satp_o));
                }
            } else {
                no_progress_cyc++;
            }
        } else {
            if (m0_ar_hs || m0_r_hs || m1_ar_hs || m1_r_hs || m1_aw_hs || m1_w_hs || m1_b_hs) {
                no_progress_cyc = 0;
            } else {
                no_progress_cyc++;
            }
        }

        // Advance M0 Read Slave (Instruction Fetch)
        if (m0_rd.active) {
            if (m0_rd.rvalid) {
                if (m0_r_hs) {
                    if (m0_rd.rlast) {
                        m0_rd.active = false;
                        m0_rd.rvalid = false;
                        m0_rd.rlast  = false;
                    } else {
                        m0_rd.beat++;
                        m0_rd.rdata = mem.read_beat(m0_rd.beat_addr());
                        m0_rd.rlast = (m0_rd.beat == m0_rd.len);
                    }
                }
            } else {
                if (m0_rd.countdown > 0) {
                    m0_rd.countdown--;
                }
                if (m0_rd.countdown == 0) {
                    m0_rd.rvalid = true;
                    m0_rd.rdata  = mem.read_beat(m0_rd.beat_addr());
                    m0_rd.rlast  = (m0_rd.beat == m0_rd.len);
                    m0_rd.rresp  = 0;
                }
            }
        } else if (m0_ar_hs) {
            m0_rd.active    = true;
            m0_rd.id        = m0_arid;
            m0_rd.base_addr = m0_araddr;
            m0_rd.len       = m0_arlen;
            m0_rd.size      = m0_arsize;
            m0_rd.burst     = m0_arburst;
            m0_rd.beat      = 0;
            m0_rd.countdown = m0_rd.latency;
            m0_rd.rvalid    = false;
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] M0 AR id=%u addr=0x%08llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m0_arid, static_cast<unsigned long long>(m0_araddr),
                             m0_arlen, m0_arsize, m0_arburst);
            }
        }

        // Advance M1 Read Slave (Data / PTW / MMIO)
        if (m1_rd.active) {
            if (m1_rd.rvalid) {
                if (m1_r_hs) {
                    if (m1_rd.rlast) {
                        m1_rd.active = false;
                        m1_rd.rvalid = false;
                        m1_rd.rlast  = false;
                    } else {
                        m1_rd.beat++;
                        m1_rd.rdata = mem.read_beat(m1_rd.beat_addr());
                        m1_rd.rlast = (m1_rd.beat == m1_rd.len);
                    }
                }
            } else {
                if (m1_rd.countdown > 0) {
                    m1_rd.countdown--;
                }
                if (m1_rd.countdown == 0) {
                    m1_rd.rvalid = true;
                    m1_rd.rdata  = mem.read_beat(m1_rd.beat_addr());
                    m1_rd.rlast  = (m1_rd.beat == m1_rd.len);
                    m1_rd.rresp  = 0;
                }
            }
        } else if (m1_ar_hs) {
            m1_rd.active    = true;
            m1_rd.id        = m1_arid;
            m1_rd.base_addr = m1_araddr;
            m1_rd.len       = m1_arlen;
            m1_rd.size      = m1_arsize;
            m1_rd.burst     = m1_arburst;
            m1_rd.beat      = 0;
            m1_rd.countdown = m1_rd.latency;
            m1_rd.rvalid    = false;
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] M1 AR id=%u addr=0x%08llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m1_arid, static_cast<unsigned long long>(m1_araddr),
                             m1_arlen, m1_arsize, m1_arburst);
            }
        }

        // Advance M1 Write Slave (Data / MMIO)
        if (m1_wr.bvalid && m1_b_hs) {
            m1_wr.bvalid = false;
        }
        if (m1_aw_hs) {
            m1_wr.aw_active = true;
            m1_wr.id        = m1_awid;
            m1_wr.base_addr = m1_awaddr;
            m1_wr.len       = m1_awlen;
            m1_wr.size      = m1_awsize;
            m1_wr.burst     = m1_awburst;
            m1_wr.beat      = 0;
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] M1 AW id=%u addr=0x%08llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m1_awid, static_cast<unsigned long long>(m1_awaddr),
                             m1_awlen, m1_awsize, m1_awburst);
            }
        }
        if (m1_w_hs) {
            uint64_t baddr = m1_wr.beat_addr();
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] M1 W  addr=0x%08llx data=0x%s strb=0x%0*x last=%d\n",
                             static_cast<unsigned long long>(sim_cycle),
                             static_cast<unsigned long long>(baddr),
                             format_beat_hex(m1_wdata).c_str(),
                             BUS_BYTES / 4,
                             static_cast<unsigned>(m1_wstrb),
                             m1_wlast ? 1 : 0);
            }
            mem.write_beat(baddr, m1_wdata, m1_wstrb);
            m1_wr.beat++;
            if (m1_wlast || m1_wr.beat > m1_wr.len) {
                m1_wr.aw_active = false;
                m1_wr.bvalid    = true;
                m1_wr.bid       = m1_wr.id;
                m1_wr.bresp     = 0;
            }
        }

        // Drain 2 cycles after tohost write so AXI B-response completes cleanly
        if (mem.tohost_written) {
            tohost_drain_cnt++;
            if (tohost_drain_cnt >= 2) {
                break;
            }
        }

        // Watchdog hang check
        if (watchdog_limit > 0 && no_progress_cyc >= watchdog_limit) {
            std::fprintf(stderr, "\n==================== HANG DETECTED ====================\n");
            std::fprintf(stderr, "sim_cycle=%llu  no_progress_cycles=%llu  BUS_DATA_WIDTH=%d\n",
                         static_cast<unsigned long long>(sim_cycle),
                         static_cast<unsigned long long>(no_progress_cyc),
                         BUS_DATA_WIDTH);
            std::fprintf(stderr, "cur_priv=%u  satp=0x%08x\n",
                         static_cast<unsigned>(dut->cur_priv_o),
                         static_cast<unsigned>(dut->csr_satp_o));
            if (has_cobs) {
                std::fprintf(stderr, "Last 16 committed PC0s (oldest -> newest):\n");
                uint64_t count = (pc_ring_idx < 16) ? pc_ring_idx : 16;
                uint64_t start = (pc_ring_idx < 16) ? 0 : (pc_ring_idx - 16);
                for (uint64_t k = 0; k < count; ++k) {
                    std::fprintf(stderr, "  [%2llu] 0x%08x\n",
                                 static_cast<unsigned long long>(k),
                                 last_pcs[(start + k) & 15]);
                }
            }
            std::fprintf(stderr, "AXI M0: AR(v=%d r=%d addr=0x%08llx len=%u sz=%u) R(v=%d r=%d last=%d beat=%u/%u)\n",
                         dut->M0_AXI_ARVALID, dut->M0_AXI_ARREADY,
                         static_cast<unsigned long long>(dut->M0_AXI_ARADDR),
                         dut->M0_AXI_ARLEN, dut->M0_AXI_ARSIZE,
                         dut->M0_AXI_RVALID, dut->M0_AXI_RREADY, dut->M0_AXI_RLAST,
                         m0_rd.beat, m0_rd.len);
            std::fprintf(stderr, "AXI M1: AR(v=%d r=%d addr=0x%08llx len=%u sz=%u) R(v=%d r=%d last=%d beat=%u/%u)\n",
                         dut->M1_AXI_ARVALID, dut->M1_AXI_ARREADY,
                         static_cast<unsigned long long>(dut->M1_AXI_ARADDR),
                         dut->M1_AXI_ARLEN, dut->M1_AXI_ARSIZE,
                         dut->M1_AXI_RVALID, dut->M1_AXI_RREADY, dut->M1_AXI_RLAST,
                         m1_rd.beat, m1_rd.len);
            std::fprintf(stderr, "        AW(v=%d r=%d addr=0x%08llx len=%u sz=%u) W(v=%d r=%d last=%d) B(v=%d r=%d)\n",
                         dut->M1_AXI_AWVALID, dut->M1_AXI_AWREADY,
                         static_cast<unsigned long long>(dut->M1_AXI_AWADDR),
                         dut->M1_AXI_AWLEN, dut->M1_AXI_AWSIZE,
                         dut->M1_AXI_WVALID, dut->M1_AXI_WREADY, dut->M1_AXI_WLAST,
                         dut->M1_AXI_BVALID, dut->M1_AXI_BREADY);
            std::fprintf(stderr, "=======================================================\n");
            exit_code = 2;
            break;
        }
    }

    auto   t_end    = std::chrono::steady_clock::now();
    double wall_sec = std::chrono::duration<double>(t_end - t_start).count();

    uint64_t core_cyc  = 0;
    uint64_t core_inst = 0;
    bool     has_cyc   = read_core_cycle_count(dut->rootp, core_cyc);
    bool     has_inst  = read_core_instret_count(dut->rootp, core_inst);
    if (!has_cyc) {
        core_cyc = sim_cycle;
    }
    if (!has_inst && total_commits_tb > 0) {
        core_inst = total_commits_tb;
        has_inst  = true;
    }

    if (mem.tohost_written) {
        if (mem.tohost_val == 1U) {
            std::fprintf(stderr, "\n[TB] PASS (tohost=0x1, BUS_DATA_WIDTH=%d)\n", BUS_DATA_WIDTH);
            exit_code = 0;
        } else if (mem.tohost_val == 0xDEADU) {
            std::fprintf(stderr, "\n[TB] FAIL: UNEXPECTED TRAP (tohost=0xDEAD, BUS_DATA_WIDTH=%d)\n",
                         BUS_DATA_WIDTH);
            exit_code = 3;
        } else {
            std::fprintf(stderr, "\n[TB] FAIL (tohost=0x%x, test_id=%u, BUS_DATA_WIDTH=%d)\n",
                         mem.tohost_val, mem.tohost_val >> 1, BUS_DATA_WIDTH);
            exit_code = 1;
        }
    } else if (exit_code == 0) {
        std::fprintf(stderr, "\n[TB] TIMEOUT after %llu cycles (no tohost write, BUS_DATA_WIDTH=%d)\n",
                     static_cast<unsigned long long>(sim_cycle), BUS_DATA_WIDTH);
        exit_code = 4;
    }

    if (has_inst) {
        double ipc = (core_cyc > 0) ? (static_cast<double>(core_inst) / static_cast<double>(core_cyc)) : 0.0;
        std::fprintf(stderr,
                     "[TB] Stats: sim_cycles=%llu  core_cycles=%llu  instret=%llu  IPC=%.4f  wall=%.3fs\n",
                     static_cast<unsigned long long>(sim_cycle),
                     static_cast<unsigned long long>(core_cyc),
                     static_cast<unsigned long long>(core_inst),
                     ipc,
                     wall_sec);
    } else {
        std::fprintf(stderr,
                     "[TB] Stats: sim_cycles=%llu  instret=N/A  IPC=N/A  wall=%.3fs\n",
                     static_cast<unsigned long long>(sim_cycle),
                     wall_sec);
    }

    if (tfp) {
        tfp->close();
        delete tfp;
    }
    delete dut;
    return exit_code;
}
