#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <chrono>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>
#include <unordered_map>
#include <algorithm>

#include "verilated.h"
#include "verilated_vcd_c.h"
#include "Vp8_core_top.h"
#include "Vp8_core_top___024root.h"

namespace {

constexpr uint64_t RAM_BASE    = 0x80000000ULL;
constexpr uint64_t RAM_SIZE    = 2ULL * 1024ULL * 1024ULL; // 2 MB
constexpr uint64_t RAM_END     = RAM_BASE + RAM_SIZE;
constexpr uint64_t UART_TX_ADDR = 0x10000000ULL;
constexpr uint64_t TOHOST_ADDR  = 0x10000008ULL;

struct AxiReadChannel {
    bool     active    = false;
    int      latency   = 1; // cycles after AR handshake before first R beat
    int      countdown = 0;
    uint32_t id        = 0;
    uint64_t base_addr = 0;
    uint32_t len       = 0;
    uint32_t size      = 3;
    uint32_t burst     = 1;
    uint32_t beat      = 0;
    bool     rvalid    = false;
    uint64_t rdata     = 0;
    bool     rlast     = false;
    uint8_t  rresp     = 0;

    uint64_t beat_addr() const {
        uint64_t stride = 1ULL << size;
        if (burst == 0) {
            // FIXED
            return base_addr;
        } else if (burst == 2) {
            // WRAP
            uint64_t total_bytes = stride * (static_cast<uint64_t>(len) + 1ULL);
            uint64_t wrap_mask   = total_bytes - 1ULL;
            uint64_t aligned     = base_addr & ~wrap_mask;
            return aligned | ((base_addr + static_cast<uint64_t>(beat) * stride) & wrap_mask);
        } else {
            // INCR
            return (base_addr & ~(stride - 1ULL)) + static_cast<uint64_t>(beat) * stride;
        }
    }
};

struct AxiWriteChannel {
    bool     aw_active = false;
    uint32_t id        = 0;
    uint64_t base_addr = 0;
    uint32_t len       = 0;
    uint32_t size      = 3;
    uint32_t burst     = 1;
    uint32_t beat      = 0;

    bool     bvalid    = false;
    uint32_t bid       = 0;
    uint8_t  bresp     = 0;

    uint64_t beat_addr() const {
        uint64_t stride = 1ULL << size;
        if (burst == 0) {
            return base_addr;
        } else if (burst == 2) {
            uint64_t total_bytes = stride * (static_cast<uint64_t>(len) + 1ULL);
            uint64_t wrap_mask   = total_bytes - 1ULL;
            uint64_t aligned     = base_addr & ~wrap_mask;
            return aligned | ((base_addr + static_cast<uint64_t>(beat) * stride) & wrap_mask);
        } else {
            return (base_addr & ~(stride - 1ULL)) + static_cast<uint64_t>(beat) * stride;
        }
    }
};

uint64_t read_ram_dword(const std::vector<uint8_t>& ram, uint64_t addr) {
    uint64_t aligned = addr & ~7ULL;
    if (aligned >= RAM_BASE && (aligned + 8ULL) <= RAM_END) {
        uint64_t off = aligned - RAM_BASE;
        uint64_t val = 0;
        std::memcpy(&val, &ram[off], 8);
        return val;
    }
    return 0ULL;
}

void write_ram_or_mmio(
    std::vector<uint8_t>& ram,
    uint64_t addr,
    uint64_t wdata,
    uint8_t  wstrb,
    bool&    tohost_written,
    uint64_t& tohost_val,
    std::string& uart_buf
) {
    uint64_t aligned = addr & ~7ULL;
    if (aligned == UART_TX_ADDR) {
        if (wstrb & 0x1) {
            char c = static_cast<char>(wdata & 0xFFULL);
            uart_buf.push_back(c);
            std::fputc(c, stdout);
            std::fflush(stdout);
        }
        return;
    }
    if (aligned == TOHOST_ADDR) {
        if (wstrb != 0) {
            tohost_written = true;
            tohost_val     = wdata;
        }
        return;
    }
    if (aligned >= RAM_BASE && (aligned + 8ULL) <= RAM_END) {
        uint64_t off = aligned - RAM_BASE;
        for (int b = 0; b < 8; ++b) {
            if ((wstrb >> b) & 1U) {
                ram[off + b] = static_cast<uint8_t>((wdata >> (8 * b)) & 0xFFULL);
            }
        }
        return;
    }
    std::fprintf(stderr, "[TB WARN] Out-of-range write addr=0x%016llx wdata=0x%016llx wstrb=0x%02x\n",
                 static_cast<unsigned long long>(addr),
                 static_cast<unsigned long long>(wdata),
                 static_cast<unsigned>(wstrb));
}

void print_usage(const char* prog) {
    std::fprintf(stderr,
        "Usage: %s --bin <path> [--max-cycles N] [--watchdog N] [--trace <vcd>] [--verbose]\n",
        prog);
}

} // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string bin_path;
    std::string trace_path;
    uint64_t    trace_from = 0;
    uint64_t max_cycles     = 2000000ULL;
    uint64_t watchdog_limit = 3000ULL;
    bool     verbose        = false;
    bool     prof           = false;

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--bin" && i + 1 < argc) {
            bin_path = argv[++i];
        } else if (arg == "--max-cycles" && i + 1 < argc) {
            max_cycles = std::strtoull(argv[++i], nullptr, 0);
        } else if (arg == "--watchdog" && i + 1 < argc) {
            watchdog_limit = std::strtoull(argv[++i], nullptr, 0);
        } else if (arg == "--trace-from" && i + 1 < argc) {
            trace_from = std::stoull(argv[++i]);
        }
        else if (arg == "--trace" && i + 1 < argc) {
            trace_path = argv[++i];
        } else if (arg == "--verbose") {
            verbose = true;
        } else if (arg == "--prof") {
            prof = true;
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

    // Allocate 2 MB RAM and load binary at 0x8000_0000
    std::vector<uint8_t> ram(RAM_SIZE, 0);
    {
        std::ifstream fin(bin_path, std::ios::binary | std::ios::ate);
        if (!fin) {
            std::fprintf(stderr, "ERROR: Failed to open binary: %s\n", bin_path.c_str());
            return 1;
        }
        std::streamsize sz = fin.tellg();
        if (sz <= 0 || static_cast<uint64_t>(sz) > RAM_SIZE) {
            std::fprintf(stderr, "ERROR: Invalid binary size: %lld bytes\n", static_cast<long long>(sz));
            return 1;
        }
        fin.seekg(0, std::ios::beg);
        if (!fin.read(reinterpret_cast<char*>(ram.data()), sz)) {
            std::fprintf(stderr, "ERROR: Failed to read binary: %s\n", bin_path.c_str());
            return 1;
        }
        std::fprintf(stderr, "[TB] Loaded %lld bytes from %s to 0x%08llx\n",
                     static_cast<long long>(sz), bin_path.c_str(),
                     static_cast<unsigned long long>(RAM_BASE));
    }

    auto* dut = new Vp8_core_top;
    VerilatedVcdC* tfp = nullptr;
    if (!trace_path.empty()) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        dut->trace(tfp, 99);
        tfp->open(trace_path.c_str());
        std::fprintf(stderr, "[TB] VCD trace enabled: %s\n", trace_path.c_str());
    }

    // Initialize inputs
    dut->clk          = 0;
    dut->rst_n        = 0;
    dut->i_reset_pc   = RAM_BASE;
    dut->i_irq_mtip   = 0;
    dut->i_irq_msip   = 0;
    dut->i_irq_meip   = 0;
    dut->i_irq_seip   = 0;

    dut->i_m0_axi_arready = 0;
    dut->i_m0_axi_rid     = 0;
    dut->i_m0_axi_rdata   = 0;
    dut->i_m0_axi_rresp   = 0;
    dut->i_m0_axi_rlast   = 0;
    dut->i_m0_axi_rvalid  = 0;

    dut->i_m1_axi_awready = 0;
    dut->i_m1_axi_wready  = 0;
    dut->i_m1_axi_bid     = 0;
    dut->i_m1_axi_bresp   = 0;
    dut->i_m1_axi_bvalid  = 0;
    dut->i_m1_axi_arready = 0;
    dut->i_m1_axi_rid     = 0;
    dut->i_m1_axi_rdata   = 0;
    dut->i_m1_axi_rresp   = 0;
    dut->i_m1_axi_rlast   = 0;
    dut->i_m1_axi_rvalid  = 0;

    AxiReadChannel  m0_rd;
    AxiReadChannel  m1_rd;
    AxiWriteChannel m1_wr;
    m0_rd.latency = 1; // 2-cycle read response latency
    m1_rd.latency = 1;

    uint64_t sim_time = 0;
    auto tick_reset = [&]() {
        dut->clk = 0;
        dut->eval();
        if (tfp && trace_from == 0) tfp->dump(sim_time); sim_time++;
        dut->clk = 1;
        dut->eval();
        if (tfp && trace_from == 0) tfp->dump(sim_time); sim_time++;
    };

    // Hold reset for 10 cycles
    for (int i = 0; i < 10; ++i) {
        tick_reset();
    }
    dut->rst_n = 1;

    bool     tohost_written   = false;
    uint64_t tohost_val       = 0;
    int      tohost_drain_cnt = 0;
    uint64_t no_commit_cycles = 0;
    uint64_t last_pcs[16]     = {0};
    uint64_t pc_ring_idx      = 0;
    uint64_t total_commits_tb = 0;
    std::string uart_buf;

    auto t_start = std::chrono::steady_clock::now();
    int exit_code = 0;
    uint64_t prof_fb_empty = 0, prof_icq_empty = 0, prof_icq_full = 0, prof_mshr_busy = 0;
    uint64_t prof_br_upd = 0, prof_br_mispred = 0, prof_bank_rpl = 0;
    uint64_t prof_cond_upd = 0, prof_cond_mis = 0, prof_cond_t = 0, prof_cond_mis_t = 0;
    uint64_t prof_jal_upd = 0, prof_jal_mis = 0;
    uint64_t prof_jalr_upd = 0, prof_jalr_mis = 0;
    uint64_t prof_call_upd = 0, prof_call_mis = 0;
    uint64_t prof_ret_upd = 0, prof_ret_mis = 0;
    struct BrStat { uint64_t upd=0, mis=0, tkn=0; int kind=0; };
    std::unordered_map<uint64_t, BrStat> br_pc_map;
    uint64_t prof_c0 = 0, prof_c1 = 0, prof_c2 = 0, prof_c3 = 0;
    uint64_t prof_rob_full = 0, prof_alu0_nr = 0, prof_alu1_nr = 0, prof_md_nr = 0;
    uint64_t prof_mem_rpl = 0, prof_agu1_rpl = 0;
    uint64_t prof_iss0 = 0, prof_iss1 = 0, prof_iss2 = 0, prof_iss3 = 0;
    uint64_t prof_win0_stall = 0;
    uint64_t sim_cycle = 0;

    for (sim_cycle = 0; sim_cycle < max_cycles; ++sim_cycle) {
        // --------------------------------------------------------------------
        // Phase 1: Drive slave outputs on clk=0 and evaluate combinational logic
        // --------------------------------------------------------------------
        dut->clk = 0;

        dut->i_m0_axi_arready = (!m0_rd.active) ? 1 : 0;
        dut->i_m0_axi_rvalid  = m0_rd.rvalid ? 1 : 0;
        dut->i_m0_axi_rid     = m0_rd.id;
        dut->i_m0_axi_rdata   = m0_rd.rdata;
        dut->i_m0_axi_rresp   = m0_rd.rresp;
        dut->i_m0_axi_rlast   = m0_rd.rlast ? 1 : 0;

        dut->i_m1_axi_arready = (!m1_rd.active) ? 1 : 0;
        dut->i_m1_axi_rvalid  = m1_rd.rvalid ? 1 : 0;
        dut->i_m1_axi_rid     = m1_rd.id;
        dut->i_m1_axi_rdata   = m1_rd.rdata;
        dut->i_m1_axi_rresp   = m1_rd.rresp;
        dut->i_m1_axi_rlast   = m1_rd.rlast ? 1 : 0;

        dut->i_m1_axi_awready = (!m1_wr.aw_active && !m1_wr.bvalid) ? 1 : 0;
        dut->i_m1_axi_wready  = (m1_wr.aw_active  && !m1_wr.bvalid) ? 1 : 0;
        dut->i_m1_axi_bvalid  = m1_wr.bvalid ? 1 : 0;
        dut->i_m1_axi_bid     = m1_wr.bid;
        dut->i_m1_axi_bresp   = m1_wr.bresp;

        dut->eval();
        if (tfp && sim_cycle >= trace_from) tfp->dump(sim_time); sim_time++;

        // --------------------------------------------------------------------
        // Phase 2: Sample handshakes right before rising clock edge
        // --------------------------------------------------------------------
        bool m0_ar_hs = dut->o_m0_axi_arvalid && dut->i_m0_axi_arready;
        bool m0_r_hs  = dut->i_m0_axi_rvalid  && dut->o_m0_axi_rready;

        bool m1_ar_hs = dut->o_m1_axi_arvalid && dut->i_m1_axi_arready;
        bool m1_r_hs  = dut->i_m1_axi_rvalid  && dut->o_m1_axi_rready;

        bool m1_aw_hs = dut->o_m1_axi_awvalid && dut->i_m1_axi_awready;
        bool m1_w_hs  = dut->o_m1_axi_wvalid  && dut->i_m1_axi_wready;
        bool m1_b_hs  = dut->i_m1_axi_bvalid  && dut->o_m1_axi_bready;

        uint32_t m0_arid    = dut->o_m0_axi_arid;
        uint64_t m0_araddr  = dut->o_m0_axi_araddr;
        uint32_t m0_arlen   = dut->o_m0_axi_arlen;
        uint32_t m0_arsize  = dut->o_m0_axi_arsize;
        uint32_t m0_arburst = dut->o_m0_axi_arburst;

        uint32_t m1_arid    = dut->o_m1_axi_arid;
        uint64_t m1_araddr  = dut->o_m1_axi_araddr;
        uint32_t m1_arlen   = dut->o_m1_axi_arlen;
        uint32_t m1_arsize  = dut->o_m1_axi_arsize;
        uint32_t m1_arburst = dut->o_m1_axi_arburst;

        uint32_t m1_awid    = dut->o_m1_axi_awid;
        uint64_t m1_awaddr  = dut->o_m1_axi_awaddr;
        uint32_t m1_awlen   = dut->o_m1_axi_awlen;
        uint32_t m1_awsize  = dut->o_m1_axi_awsize;
        uint32_t m1_awburst = dut->o_m1_axi_awburst;

        uint64_t m1_wdata   = dut->o_m1_axi_wdata;
        uint8_t  m1_wstrb   = dut->o_m1_axi_wstrb;
        bool     m1_wlast   = dut->o_m1_axi_wlast != 0;

        // Sample commit observability before posedge
        uint32_t c_cnt   = dut->o_commit_count;
        uint32_t c_valid = dut->o_commit_valid;
        if (prof) {
            auto* r = dut->rootp;
            if (r->p8_core_top__DOT__u_if1_if2__DOT__fb_count_q == 0) prof_fb_empty++;
            if (r->p8_core_top__DOT__u_icq_issue__DOT__live_cnt_q == 0) prof_icq_empty++;
            if (r->p8_core_top__DOT__u_icq_issue__DOT__occ_q == 24) prof_icq_full++;
            // if (r->p8_core_top__DOT__mem_o_mshr_busy) prof_mshr_busy++;
            if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_valid_q) {
                prof_br_upd++;
                bool mis = r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_mispred_q;
                bool tkn = r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_taken_q;
                if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_is_cond_q) {
                    prof_cond_upd++;
                    if (tkn) prof_cond_t++;
                    if (mis) { prof_cond_mis++; if (tkn) prof_cond_mis_t++; }
                } else if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_is_jal_q) {
                    prof_jal_upd++;
                    if (mis) prof_jal_mis++;
                } else if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_is_jalr_q) {
                    prof_jalr_upd++;
                    if (mis) prof_jalr_mis++;
                    if (r->p8_core_top__DOT__if_i_btb_upd_is_call) { prof_call_upd++; if (mis) prof_call_mis++; }
                    if (r->p8_core_top__DOT__if_i_btb_upd_is_ret)  { prof_ret_upd++;  if (mis) prof_ret_mis++; }
                }
            }
            if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_valid_q) {
                uint64_t bpc = r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_pc_q;
                auto& st = br_pc_map[bpc];
                st.upd++;
                if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_mispred_q) st.mis++;
                if (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_taken_q) st.tkn++;
                st.kind = r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_is_cond_q ? 0 :
                          (r->p8_core_top__DOT__u_ex1_cluster__DOT__btb_upd_is_jal_q ? 1 : 2);
            }
            if (r->p8_core_top__DOT__u_commit_wb__DOT__br_rollback_fire) prof_br_mispred++;
            if (r->p8_core_top__DOT__u_ex1_cluster__DOT__agu1_bank_replay_q) prof_bank_rpl++;
            if (r->p8_core_top__DOT__u_commit_wb__DOT__count_q == 32) prof_rob_full++;
            if (!(r->p8_core_top__DOT__icq_i_alu_ready & 1)) prof_alu0_nr++;
            if (!(r->p8_core_top__DOT__icq_i_alu_ready & 2)) prof_alu1_nr++;
            // if (!r->p8_core_top__DOT__icq_i_muldiv_ready) prof_md_nr++;
            if (r->p8_core_top__DOT__mem_rpl_busy) prof_mem_rpl++;
            if (r->p8_core_top__DOT__agu1_rpl_valid_q) prof_agu1_rpl++;
            int ic = (r->p8_core_top__DOT__u_icq_issue__DOT__cand0 ? 1 : 0)
                   + __builtin_popcount(r->p8_core_top__DOT__u_icq_issue__DOT__iss_hi & 0x7);
            if (ic == 0) prof_iss0++; else if (ic == 1) prof_iss1++; else if (ic == 2) prof_iss2++; else prof_iss3++;
            if ((r->p8_core_top__DOT__u_icq_issue__DOT__win_valid & 1) && !r->p8_core_top__DOT__u_icq_issue__DOT__cand0) prof_win0_stall++;
            int cv = __builtin_popcount(c_valid & 0x7);
            if (cv == 0) prof_c0++; else if (cv == 1) prof_c1++; else if (cv == 2) prof_c2++; else prof_c3++;
        }
        uint64_t c_pc0   = dut->o_commit_pc0;
        uint64_t c_pc1   = dut->o_commit_pc1;
        uint64_t c_pc2   = dut->o_commit_pc2;

        // --------------------------------------------------------------------
        // Phase 3: Rising clock edge (DUT registers update)
        // --------------------------------------------------------------------
        dut->clk = 1;
        dut->eval();
        if (tfp && sim_cycle >= trace_from) tfp->dump(sim_time); sim_time++;

        // --------------------------------------------------------------------
        // Phase 4: Update commit watchdog & slave FSMs
        // --------------------------------------------------------------------
        if (c_cnt > 0) {
            no_commit_cycles = 0;
            total_commits_tb += c_cnt;
            if (c_valid & 0x1) { last_pcs[pc_ring_idx++ & 15] = c_pc0; }
            if (c_valid & 0x2) { last_pcs[pc_ring_idx++ & 15] = c_pc1; }
            if (c_valid & 0x4) { last_pcs[pc_ring_idx++ & 15] = c_pc2; }
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] COMMIT cnt=%u valid=0x%x pc0=0x%llx pc1=0x%llx pc2=0x%llx\n",
                             static_cast<unsigned long long>(sim_cycle),
                             c_cnt, c_valid,
                             static_cast<unsigned long long>(c_pc0),
                             static_cast<unsigned long long>(c_pc1),
                             static_cast<unsigned long long>(c_pc2));
            }
        } else {
            no_commit_cycles++;
        }

        // Advance M0 Read Slave
        if (m0_rd.active) {
            if (m0_rd.rvalid) {
                if (m0_r_hs) {
                    if (m0_rd.rlast) {
                        m0_rd.active = false;
                        m0_rd.rvalid = false;
                        m0_rd.rlast  = false;
                    } else {
                        m0_rd.beat++;
                        m0_rd.rdata = read_ram_dword(ram, m0_rd.beat_addr());
                        m0_rd.rlast = (m0_rd.beat == m0_rd.len);
                    }
                }
            } else {
                if (m0_rd.countdown > 0) {
                    m0_rd.countdown--;
                }
                if (m0_rd.countdown == 0) {
                    m0_rd.rvalid = true;
                    m0_rd.rdata  = read_ram_dword(ram, m0_rd.beat_addr());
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
                std::fprintf(stderr, "[CYC %llu] M0 AR id=%u addr=0x%llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m0_arid, static_cast<unsigned long long>(m0_araddr),
                             m0_arlen, m0_arsize, m0_arburst);
            }
        }

        // Advance M1 Read Slave
        if (m1_rd.active) {
            if (m1_rd.rvalid) {
                if (m1_r_hs) {
                    if (m1_rd.rlast) {
                        m1_rd.active = false;
                        m1_rd.rvalid = false;
                        m1_rd.rlast  = false;
                    } else {
                        m1_rd.beat++;
                        m1_rd.rdata = read_ram_dword(ram, m1_rd.beat_addr());
                        m1_rd.rlast = (m1_rd.beat == m1_rd.len);
                    }
                }
            } else {
                if (m1_rd.countdown > 0) {
                    m1_rd.countdown--;
                }
                if (m1_rd.countdown == 0) {
                    m1_rd.rvalid = true;
                    m1_rd.rdata  = read_ram_dword(ram, m1_rd.beat_addr());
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
                std::fprintf(stderr, "[CYC %llu] M1 AR id=%u addr=0x%llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m1_arid, static_cast<unsigned long long>(m1_araddr),
                             m1_arlen, m1_arsize, m1_arburst);
            }
        }

        // Advance M1 Write Slave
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
                std::fprintf(stderr, "[CYC %llu] M1 AW id=%u addr=0x%llx len=%u size=%u burst=%u\n",
                             static_cast<unsigned long long>(sim_cycle),
                             m1_awid, static_cast<unsigned long long>(m1_awaddr),
                             m1_awlen, m1_awsize, m1_awburst);
            }
        }
        if (m1_w_hs) {
            uint64_t baddr = m1_wr.beat_addr();
            if (verbose) {
                std::fprintf(stderr, "[CYC %llu] M1 W  addr=0x%llx data=0x%016llx strb=0x%02x last=%d\n",
                             static_cast<unsigned long long>(sim_cycle),
                             static_cast<unsigned long long>(baddr),
                             static_cast<unsigned long long>(m1_wdata),
                             static_cast<unsigned>(m1_wstrb),
                             m1_wlast ? 1 : 0);
            }
            write_ram_or_mmio(ram, baddr, m1_wdata, m1_wstrb, tohost_written, tohost_val, uart_buf);
            m1_wr.beat++;
            if (m1_wlast || m1_wr.beat > m1_wr.len) {
                m1_wr.aw_active = false;
                m1_wr.bvalid    = true;
                m1_wr.bid       = m1_wr.id;
                m1_wr.bresp     = 0;
            }
        }

        // Check tohost completion (allow 2 cycles for B-response to complete cleanly)
        if (tohost_written) {
            tohost_drain_cnt++;
            if (tohost_drain_cnt >= 2) {
                break;
            }
        }

        // Strict Hang Watchdog
        if (no_commit_cycles >= watchdog_limit) {
            std::fprintf(stderr, "\n==================== HANG DETECTED ====================\n");
            std::fprintf(stderr, "sim_cycle       = %llu (no_commit_cycles = %llu)\n",
                         static_cast<unsigned long long>(sim_cycle),
                         static_cast<unsigned long long>(no_commit_cycles));
            std::fprintf(stderr, "o_cycle_count   = %llu\n",
                         static_cast<unsigned long long>(dut->o_cycle_count));
            std::fprintf(stderr, "o_instret_count = %llu (tb_commits = %llu)\n",
                         static_cast<unsigned long long>(dut->o_instret_count),
                         static_cast<unsigned long long>(total_commits_tb));
            std::fprintf(stderr, "Last 16 committed PCs (oldest -> newest):\n");
            uint64_t count = (pc_ring_idx < 16) ? pc_ring_idx : 16;
            uint64_t start = (pc_ring_idx < 16) ? 0 : (pc_ring_idx - 16);
            for (uint64_t k = 0; k < count; ++k) {
                std::fprintf(stderr, "  [%2llu] 0x%016llx\n",
                             static_cast<unsigned long long>(k),
                             static_cast<unsigned long long>(last_pcs[(start + k) & 15]));
            }
            std::fprintf(stderr, "AXI M0 (Inst Read):\n");
            std::fprintf(stderr, "  AR: valid=%d ready=%d id=%u addr=0x%016llx len=%u size=%u burst=%u\n",
                         dut->o_m0_axi_arvalid, dut->i_m0_axi_arready, dut->o_m0_axi_arid,
                         static_cast<unsigned long long>(dut->o_m0_axi_araddr),
                         dut->o_m0_axi_arlen, dut->o_m0_axi_arsize, dut->o_m0_axi_arburst);
            std::fprintf(stderr, "  R : valid=%d ready=%d last=%d active=%d beat=%u/%u\n",
                         dut->i_m0_axi_rvalid, dut->o_m0_axi_rready, dut->i_m0_axi_rlast,
                         m0_rd.active ? 1 : 0, m0_rd.beat, m0_rd.len);
            std::fprintf(stderr, "AXI M1 (Data Read/Write):\n");
            std::fprintf(stderr, "  AR: valid=%d ready=%d id=%u addr=0x%016llx len=%u size=%u burst=%u\n",
                         dut->o_m1_axi_arvalid, dut->i_m1_axi_arready, dut->o_m1_axi_arid,
                         static_cast<unsigned long long>(dut->o_m1_axi_araddr),
                         dut->o_m1_axi_arlen, dut->o_m1_axi_arsize, dut->o_m1_axi_arburst);
            std::fprintf(stderr, "  R : valid=%d ready=%d last=%d active=%d beat=%u/%u\n",
                         dut->i_m1_axi_rvalid, dut->o_m1_axi_rready, dut->i_m1_axi_rlast,
                         m1_rd.active ? 1 : 0, m1_rd.beat, m1_rd.len);
            std::fprintf(stderr, "  AW: valid=%d ready=%d id=%u addr=0x%016llx len=%u size=%u\n",
                         dut->o_m1_axi_awvalid, dut->i_m1_axi_awready, dut->o_m1_axi_awid,
                         static_cast<unsigned long long>(dut->o_m1_axi_awaddr),
                         dut->o_m1_axi_awlen, dut->o_m1_axi_awsize);
            std::fprintf(stderr, "  W : valid=%d ready=%d last=%d strb=0x%02x data=0x%016llx\n",
                         dut->o_m1_axi_wvalid, dut->i_m1_axi_wready, dut->o_m1_axi_wlast,
                         dut->o_m1_axi_wstrb, static_cast<unsigned long long>(dut->o_m1_axi_wdata));
            std::fprintf(stderr, "  B : valid=%d ready=%d id=%u\n",
                         dut->i_m1_axi_bvalid, dut->o_m1_axi_bready, dut->i_m1_axi_bid);
            std::fprintf(stderr, "=======================================================\n");
            exit_code = 2;
            break;
        }
    }

    auto t_end = std::chrono::steady_clock::now();
    double wall_sec = std::chrono::duration<double>(t_end - t_start).count();

    uint64_t cyc  = dut->o_cycle_count;
    uint64_t inst = dut->o_instret_count;
    double   ipc  = (cyc > 0) ? (static_cast<double>(inst) / static_cast<double>(cyc)) : 0.0;

    if (tohost_written) {
        if (tohost_val == 1ULL) {
            std::fprintf(stderr, "\n[TB] PASS (tohost=0x1)\n");
            exit_code = 0;
        } else if (tohost_val == 0xDEADULL) {
            std::fprintf(stderr, "\n[TB] FAIL: UNEXPECTED TRAP (tohost=0xDEAD)\n");
            exit_code = 3;
        } else {
            std::fprintf(stderr, "\n[TB] FAIL (tohost=0x%llx, code=%llu)\n",
                         static_cast<unsigned long long>(tohost_val),
                         static_cast<unsigned long long>(tohost_val >> 1));
            exit_code = 1;
        }
    } else if (exit_code == 0) {
        std::fprintf(stderr, "\n[TB] TIMEOUT after %llu cycles (no tohost write)\n",
                     static_cast<unsigned long long>(sim_cycle));
        exit_code = 4;
    }

    std::fprintf(stderr,
        "[TB] Stats: sim_cycles=%llu  o_cycle_count=%llu  o_instret_count=%llu  IPC=%.4f  wall=%.3fs\n",
        static_cast<unsigned long long>(sim_cycle),
        static_cast<unsigned long long>(cyc),
        static_cast<unsigned long long>(inst),
        ipc,
        wall_sec);

    if (prof && cyc > 0) {
        std::fprintf(stderr,
            "[PROF] cyc=%llu fb_empty=%llu(%.1f%%) icq_empty=%llu(%.1f%%) icq_full=%llu(%.1f%%) mshr_busy=%llu(%.1f%%)\n"
            "[PROF] br_upd=%llu br_mispred=%llu(%.1f%%) bank_replay=%llu | commit 0/1/2/3 = %llu/%llu/%llu/%llu\n",
            (unsigned long long)cyc,
            (unsigned long long)prof_fb_empty, 100.0 * prof_fb_empty / cyc,
            (unsigned long long)prof_icq_empty, 100.0 * prof_icq_empty / cyc,
            (unsigned long long)prof_icq_full, 100.0 * prof_icq_full / cyc,
            (unsigned long long)prof_mshr_busy, 100.0 * prof_mshr_busy / cyc,
            (unsigned long long)prof_br_upd, (unsigned long long)prof_br_mispred,
            prof_br_upd ? (100.0 * prof_br_mispred / prof_br_upd) : 0.0,
            (unsigned long long)prof_bank_rpl,
            (unsigned long long)prof_c0, (unsigned long long)prof_c1,
            (unsigned long long)prof_c2, (unsigned long long)prof_c3);
        std::fprintf(stderr,
            "[PROF-PIPE] rob_full=%llu(%.1f%%) alu0_nr=%llu(%.1f%%) alu1_nr=%llu(%.1f%%) md_nr=%llu(%.1f%%) mem_rpl=%llu(%.1f%%) agu1_rpl=%llu(%.1f%%) win0_stall=%llu(%.1f%%) | iss 0/1/2/3 = %llu/%llu/%llu/%llu\n",
            (unsigned long long)prof_rob_full, 100.0 * prof_rob_full / cyc,
            (unsigned long long)prof_alu0_nr, 100.0 * prof_alu0_nr / cyc,
            (unsigned long long)prof_alu1_nr, 100.0 * prof_alu1_nr / cyc,
            (unsigned long long)prof_md_nr, 100.0 * prof_md_nr / cyc,
            (unsigned long long)prof_mem_rpl, 100.0 * prof_mem_rpl / cyc,
            (unsigned long long)prof_agu1_rpl, 100.0 * prof_agu1_rpl / cyc,
            (unsigned long long)prof_win0_stall, 100.0 * prof_win0_stall / cyc,
            (unsigned long long)prof_iss0, (unsigned long long)prof_iss1,
            (unsigned long long)prof_iss2, (unsigned long long)prof_iss3);
        std::fprintf(stderr,
            "[PROF-BR] cond=%llu(mis=%llu, actualT=%llu, mis_when_T=%llu) jal=%llu(mis=%llu) jalr=%llu(mis=%llu) [call=%llu/%llu ret=%llu/%llu]\n",
            (unsigned long long)prof_cond_upd, (unsigned long long)prof_cond_mis,
            (unsigned long long)prof_cond_t, (unsigned long long)prof_cond_mis_t,
            (unsigned long long)prof_jal_upd, (unsigned long long)prof_jal_mis,
            (unsigned long long)prof_jalr_upd, (unsigned long long)prof_jalr_mis,
            (unsigned long long)prof_call_mis, (unsigned long long)prof_call_upd,
            (unsigned long long)prof_ret_mis, (unsigned long long)prof_ret_upd);
        std::vector<std::pair<uint64_t, BrStat>> vec(br_pc_map.begin(), br_pc_map.end());
        std::sort(vec.begin(), vec.end(), [](const auto& a, const auto& b){ return a.second.mis > b.second.mis; });
        std::fprintf(stderr, "[PROF-BR-TOP15] unique_br_pcs=%zu\n", vec.size());
        for (size_t i = 0; i < std::min<size_t>(15, vec.size()); ++i) {
            const char* kstr = vec[i].second.kind == 0 ? "COND" : (vec[i].second.kind == 1 ? "JAL " : "JALR");
            std::fprintf(stderr, "  #%02zu pc=0x%08llx %s upd=%llu mis=%llu tkn=%llu\n",
                i+1, (unsigned long long)vec[i].first, kstr,
                (unsigned long long)vec[i].second.upd, (unsigned long long)vec[i].second.mis,
                (unsigned long long)vec[i].second.tkn);
        }
    }
    if (tfp) {
        tfp->close();
        delete tfp;
    }
    delete dut;
    return exit_code;
}
