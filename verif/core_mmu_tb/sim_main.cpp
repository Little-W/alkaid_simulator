#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

#include "Vcore_mmu_tb_top.h"
#include "verilated.h"

static constexpr uint64_t RAM_BASE = 0x80000000ULL;
static constexpr uint64_t RAM_SIZE = 128ULL * 1024ULL * 1024ULL; // 128 MB

struct AxiReadCh {
    bool active = false;
    uint8_t id = 0;
    uint64_t addr = 0;
    uint32_t beats_left = 0;
    uint32_t step = 8;
};

struct AxiWriteCh {
    bool active = false;
    bool bvalid = false;
    uint8_t id = 0;
    uint64_t addr = 0;
    uint32_t step = 8;
};

static uint64_t read_mem64(const std::vector<uint8_t>& ram, uint64_t addr, uint8_t& resp) {
    if (addr >= RAM_BASE && (addr - RAM_BASE) + 8 <= RAM_SIZE) {
        uint64_t off = (addr - RAM_BASE) & ~7ULL;
        uint64_t v = 0;
        std::memcpy(&v, ram.data() + off, 8);
        resp = 0; // OKAY
        return v;
    }
    if ((addr & ~0xFFFULL) == 0x10000000ULL) {
        // Minimal NS16550A stub (LSR = 0x60)
        resp = 0;
        return 0x0000006000000060ULL;
    }
    resp = 2; // SLVERR
    return 0;
}

static void write_mem64(std::vector<uint8_t>& ram, uint64_t addr, uint64_t wdata, uint8_t wstrb, uint8_t& resp) {
    if (addr >= RAM_BASE && (addr - RAM_BASE) + 8 <= RAM_SIZE) {
        uint64_t off = (addr - RAM_BASE) & ~7ULL;
        for (int b = 0; b < 8; ++b) {
            if (wstrb & (1u << b)) {
                ram[off + b] = static_cast<uint8_t>((wdata >> (b * 8)) & 0xFFu);
            }
        }
        resp = 0; // OKAY
        return;
    }
    if ((addr & ~0xFFFULL) == 0x10000000ULL) {
        resp = 0;
        return;
    }
    resp = 2; // SLVERR
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string bin_path;
    uint64_t tohost_addr = 0x80001000ULL;
    uint64_t bench_addr = 0;
    uint64_t entry_addr = RAM_BASE;
    uint64_t max_cycles = 2000000ULL;
    bool trace_pc = false;

    for (int i = 1; i < argc; ++i) {
        std::string arg(argv[i]);
        if (arg.rfind("--bin=", 0) == 0) {
            bin_path = arg.substr(6);
        } else if (arg.rfind("--tohost=", 0) == 0) {
            tohost_addr = std::stoull(arg.substr(9), nullptr, 0);
        } else if (arg.rfind("--bench=", 0) == 0) {
            bench_addr = std::stoull(arg.substr(8), nullptr, 0);
        } else if (arg.rfind("--entry=", 0) == 0) {
            entry_addr = std::stoull(arg.substr(8), nullptr, 0);
        } else if (arg.rfind("--max-cycles=", 0) == 0) {
            max_cycles = std::stoull(arg.substr(13), nullptr, 0);
        } else if (arg == "--trace") {
            trace_pc = true;
        }
    }

    if (bin_path.empty()) {
        std::fprintf(stderr, "Usage: %s --bin=<file.bin> [--tohost=0x80001000] [--bench=0x...] [--max-cycles=N] [--trace]\n", argv[0]);
        return 2;
    }

    std::vector<uint8_t> ram(RAM_SIZE, 0);
    {
        std::ifstream ifs(bin_path, std::ios::binary);
        if (!ifs) {
            std::fprintf(stderr, "ERROR: cannot open %s\n", bin_path.c_str());
            return 2;
        }
        ifs.seekg(0, std::ios::end);
        std::streamsize sz = ifs.tellg();
        ifs.seekg(0, std::ios::beg);
        if (sz <= 0 || static_cast<uint64_t>(sz) > RAM_SIZE) {
            std::fprintf(stderr, "ERROR: invalid binary size %lld\n", (long long)sz);
            return 2;
        }
        ifs.read(reinterpret_cast<char*>(ram.data()), sz);
    }
    if (entry_addr != RAM_BASE && entry_addr > RAM_BASE && (entry_addr - RAM_BASE) < 0x100000ULL) {
        // Patch a JAL x0, (entry_addr - RAM_BASE) trampoline at RAM_BASE (overwrites unused .note.gnu.build-id)
        uint32_t imm = static_cast<uint32_t>(entry_addr - RAM_BASE);
        uint32_t jal = 0x6Fu
            | (((imm >> 20) & 0x1u) << 31)
            | (((imm >> 1)  & 0x3FFu) << 21)
            | (((imm >> 11) & 0x1u) << 20)
            | (((imm >> 12) & 0xFFu) << 12);
        std::memcpy(ram.data(), &jal, 4);
    }

    Vcore_mmu_tb_top top;
    AxiReadCh m0_rd, m1_rd;
    AxiWriteCh m1_wr;

    // Performance counters
    uint64_t c_itlb_hit = 0, c_itlb_miss = 0;
    uint64_t c_dtlb_hit = 0, c_dtlb_miss = 0;
    uint64_t c_stlb_hit = 0, c_stlb_miss = 0;
    uint64_t c_ptw_req = 0, c_coal_fills = 0;

    auto drive_axi_outputs = [&]() {
        // M0 read channel
        top.M0_AXI_ARREADY = m0_rd.active ? 0 : 1;
        if (m0_rd.active) {
            uint8_t resp = 0;
            uint64_t rdata = read_mem64(ram, m0_rd.addr, resp);
            top.M0_AXI_RVALID = 1;
            top.M0_AXI_RID    = m0_rd.id;
            top.M0_AXI_RDATA  = rdata;
            top.M0_AXI_RRESP  = resp;
            top.M0_AXI_RLAST  = (m0_rd.beats_left == 1) ? 1 : 0;
        } else {
            top.M0_AXI_RVALID = 0;
            top.M0_AXI_RID    = 0;
            top.M0_AXI_RDATA  = 0;
            top.M0_AXI_RRESP  = 0;
            top.M0_AXI_RLAST  = 0;
        }

        // MEM1 read channel
        top.MEM1_AXI_ARREADY = m1_rd.active ? 0 : 1;
        if (m1_rd.active) {
            uint8_t resp = 0;
            uint64_t rdata = read_mem64(ram, m1_rd.addr, resp);
            top.MEM1_AXI_RVALID = 1;
            top.MEM1_AXI_RID    = m1_rd.id;
            top.MEM1_AXI_RDATA  = rdata;
            top.MEM1_AXI_RRESP  = resp;
            top.MEM1_AXI_RLAST  = (m1_rd.beats_left == 1) ? 1 : 0;
        } else {
            top.MEM1_AXI_RVALID = 0;
            top.MEM1_AXI_RID    = 0;
            top.MEM1_AXI_RDATA  = 0;
            top.MEM1_AXI_RRESP  = 0;
            top.MEM1_AXI_RLAST  = 0;
        }

        // MEM1 write channel
        top.MEM1_AXI_AWREADY = (!m1_wr.active && !m1_wr.bvalid) ? 1 : 0;
        top.MEM1_AXI_WREADY  = (m1_wr.active && !m1_wr.bvalid) ? 1 : 0;
        top.MEM1_AXI_BVALID  = m1_wr.bvalid ? 1 : 0;
        top.MEM1_AXI_BID     = m1_wr.id;
        top.MEM1_AXI_BRESP   = 0;
    };

    // Reset sequence
    top.clk = 0;
    top.rst_n = 0;
    drive_axi_outputs();
    for (int i = 0; i < 10; ++i) {
        top.clk = 0; top.eval();
        top.clk = 1; top.eval();
    }
    top.rst_n = 1;

    uint64_t cycle = 0;
    uint64_t tohost_val = 0;

    for (cycle = 1; cycle <= max_cycles; ++cycle) {
        // Falling edge / pre-posedge setup
        top.clk = 0;
        drive_axi_outputs();
        top.eval();

        // Sample AXI handshakes before posedge
        bool m0_ar_hs = top.M0_AXI_ARVALID && top.M0_AXI_ARREADY;
        bool m0_r_hs  = top.M0_AXI_RVALID  && top.M0_AXI_RREADY;
        uint8_t  m0_arid   = top.M0_AXI_ARID;
        uint64_t m0_araddr = top.M0_AXI_ARADDR;
        uint8_t  m0_arlen  = top.M0_AXI_ARLEN;
        uint8_t  m0_arsize = top.M0_AXI_ARSIZE;

        bool m1_ar_hs = top.MEM1_AXI_ARVALID && top.MEM1_AXI_ARREADY;
        bool m1_r_hs  = top.MEM1_AXI_RVALID  && top.MEM1_AXI_RREADY;
        uint8_t  m1_arid   = top.MEM1_AXI_ARID;
        uint64_t m1_araddr = top.MEM1_AXI_ARADDR;
        uint8_t  m1_arlen  = top.MEM1_AXI_ARLEN;
        uint8_t  m1_arsize = top.MEM1_AXI_ARSIZE;

        bool m1_aw_hs = top.MEM1_AXI_AWVALID && top.MEM1_AXI_AWREADY;
        bool m1_w_hs  = top.MEM1_AXI_WVALID  && top.MEM1_AXI_WREADY;
        bool m1_b_hs  = top.MEM1_AXI_BVALID  && top.MEM1_AXI_BREADY;
        uint8_t  m1_awid   = top.MEM1_AXI_AWID;
        uint64_t m1_awaddr = top.MEM1_AXI_AWADDR;
        uint8_t  m1_awsize = top.MEM1_AXI_AWSIZE;
        uint64_t m1_wdata  = top.MEM1_AXI_WDATA;
        uint8_t  m1_wstrb  = top.MEM1_AXI_WSTRB;
        bool     m1_wlast  = top.MEM1_AXI_WLAST != 0;

        // Rising edge
        top.clk = 1;
        top.eval();

        // Count perf pulses
        if (top.perf_itlb_hit_o)        c_itlb_hit++;
        if (top.perf_itlb_miss_o)       c_itlb_miss++;
        if (top.perf_dtlb_hit_o)        c_dtlb_hit++;
        if (top.perf_dtlb_miss_o)       c_dtlb_miss++;
        if (top.perf_stlb_hit_o)        c_stlb_hit++;
        if (top.perf_stlb_miss_o)       c_stlb_miss++;
        if (top.perf_ptw_req_o)         c_ptw_req++;
        if (top.perf_coalesced_fills_o) c_coal_fills++;

        if (trace_pc && top.dbg_inst_valid_o && cycle <= 2000) {
            std::printf("[cyc=%llu] PC=0x%016llx priv=%u satp=0x%016llx\n",
                (unsigned long long)cycle,
                (unsigned long long)top.dbg_pc_o,
                (unsigned)top.dbg_priv_o,
                (unsigned long long)top.dbg_satp_o);
        }

        // Update M0 read FSM
        if (m0_r_hs) {
            if (m0_rd.beats_left <= 1) {
                m0_rd.active = false;
            } else {
                m0_rd.beats_left--;
                m0_rd.addr += m0_rd.step;
            }
        }
        if (m0_ar_hs) {
            m0_rd.active     = true;
            m0_rd.id         = m0_arid;
            m0_rd.addr       = m0_araddr;
            m0_rd.beats_left = static_cast<uint32_t>(m0_arlen) + 1u;
            m0_rd.step       = 1u << m0_arsize;
        }

        // Update MEM1 read FSM
        if (m1_r_hs) {
            if (m1_rd.beats_left <= 1) {
                m1_rd.active = false;
            } else {
                m1_rd.beats_left--;
                m1_rd.addr += m1_rd.step;
            }
        }
        if (m1_ar_hs) {
            m1_rd.active     = true;
            m1_rd.id         = m1_arid;
            m1_rd.addr       = m1_araddr;
            m1_rd.beats_left = static_cast<uint32_t>(m1_arlen) + 1u;
            m1_rd.step       = 1u << m1_arsize;
        }

        // Update MEM1 write FSM
        if (m1_b_hs) {
            m1_wr.bvalid = false;
        }
        if (m1_aw_hs) {
            m1_wr.active = true;
            m1_wr.id     = m1_awid;
            m1_wr.addr   = m1_awaddr;
            m1_wr.step   = 1u << m1_awsize;
        }
        if (m1_w_hs) {
            uint8_t resp = 0;
            write_mem64(ram, m1_wr.addr, m1_wdata, m1_wstrb, resp);
            m1_wr.addr += m1_wr.step;
            if (m1_wlast) {
                m1_wr.active = false;
                m1_wr.bvalid = true;
            }
        }

        // Check tohost in RAM
        if (tohost_addr >= RAM_BASE && (tohost_addr - RAM_BASE) + 8 <= RAM_SIZE) {
            std::memcpy(&tohost_val, ram.data() + (tohost_addr - RAM_BASE), 8);
            if (tohost_val != 0) {
                break;
            }
        }
    }

    uint64_t bench_cycles = 0;
    if (bench_addr >= RAM_BASE && (bench_addr - RAM_BASE) + 8 <= RAM_SIZE) {
        std::memcpy(&bench_cycles, ram.data() + (bench_addr - RAM_BASE), 8);
    }

    if (tohost_val == 1) {
        std::printf("PASS cycles=%llu tohost=1", (unsigned long long)cycle);
        if (bench_addr != 0) {
            std::printf(" bench_cycles=%llu", (unsigned long long)bench_cycles);
        }
        std::printf(" itlb_hit=%llu itlb_miss=%llu dtlb_hit=%llu dtlb_miss=%llu stlb_hit=%llu stlb_miss=%llu ptw_req=%llu coalesced_fills=%llu\n",
            (unsigned long long)c_itlb_hit, (unsigned long long)c_itlb_miss,
            (unsigned long long)c_dtlb_hit, (unsigned long long)c_dtlb_miss,
            (unsigned long long)c_stlb_hit, (unsigned long long)c_stlb_miss,
            (unsigned long long)c_ptw_req,  (unsigned long long)c_coal_fills);
        return 0;
    } else if (tohost_val != 0) {
        std::printf("FAIL cycles=%llu tohost=0x%llx code=%llu pc=0x%016llx priv=%u\n",
            (unsigned long long)cycle,
            (unsigned long long)tohost_val,
            (unsigned long long)(tohost_val >> 1),
            (unsigned long long)top.dbg_pc_o,
            (unsigned)top.dbg_priv_o);
        return 1;
    } else {
        std::printf("TIMEOUT cycles=%llu pc=0x%016llx priv=%u satp=0x%016llx\n",
            (unsigned long long)cycle,
            (unsigned long long)top.dbg_pc_o,
            (unsigned)top.dbg_priv_o,
            (unsigned long long)top.dbg_satp_o);
        return 1;
    }
}
