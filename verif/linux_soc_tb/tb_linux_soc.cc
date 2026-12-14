// ============================================================================
// 文件名称: tb_linux_soc.cc
// 功能描述: Alkaid Linux 最小 SoC Verilator C++ 仿真驱动
//           支持加载 OpenSBI / Linux Image / DTB / Bare-metal Raw 镜像，
//           实时打印 NS16550A UART TX 输出、按触发串或周期延迟注入 RX 命令、
//           终端直连交互模式 (--interactive)、checkpoint 保存/恢复、
//           可选 tohost 退出监测，并在退出时汇总 MMU/TLB 性能计数器。
// ============================================================================

#include <cerrno>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <string>

#include <fcntl.h>
#include <termios.h>
#include <unistd.h>

#include "Vtb_linux_soc.h"
#include "Vtb_linux_soc__Dpi.h"
#include "svdpi.h"
#include "verilated.h"
#ifdef ALKAID_ENABLE_SAVABLE
#include "verilated_save.h"
#endif

namespace {

constexpr uint64_t kOpensbiLoadAddr = 0x80000000ULL;
constexpr uint64_t kKernelLoadAddr  = 0x80200000ULL;
constexpr uint64_t kDtbLoadAddr     = 0x87F00000ULL;

// 全局终端状态与信号退出标志，保证异常退出时恢复宿主终端模式
bool                  g_tty_modified   = false;
struct termios        g_orig_termios   = {};
int                   g_orig_stdin_fl  = -1;
volatile sig_atomic_t g_signal_stop    = 0;

void restore_host_terminal() {
    if (g_tty_modified) {
        tcsetattr(STDIN_FILENO, TCSANOW, &g_orig_termios);
        g_tty_modified = false;
    }
    if (g_orig_stdin_fl >= 0) {
        fcntl(STDIN_FILENO, F_SETFL, g_orig_stdin_fl);
        g_orig_stdin_fl = -1;
    }
}

void handle_exit_signal(int /*sig*/) {
    g_signal_stop = 1;
}

class HostTerminalGuard {
public:
    explicit HostTerminalGuard(bool enable) : enabled_(enable) {
        if (!enabled_) return;

        g_orig_stdin_fl = fcntl(STDIN_FILENO, F_GETFL, 0);
        if (g_orig_stdin_fl >= 0) {
            fcntl(STDIN_FILENO, F_SETFL, g_orig_stdin_fl | O_NONBLOCK);
        }

        if (isatty(STDIN_FILENO) && tcgetattr(STDIN_FILENO, &g_orig_termios) == 0) {
            struct termios raw = g_orig_termios;
            // 关闭行缓冲、本地回显与信号拦截，保留 OPOST 以便 stderr 与串口输出正常换行
            raw.c_iflag &= static_cast<tcflag_t>(~(IXON | IXOFF | IXANY | ICRNL | INLCR | IGNCR));
            raw.c_lflag &= static_cast<tcflag_t>(~(ICANON | ECHO | ECHOE | ECHOK | ECHONL | ISIG | IEXTEN));
            // 配合 O_NONBLOCK 必须设置 VMIN=1/VTIME=0：若 VMIN=0 且无按键，Linux TTY read() 会直接返回 0
            // 而不是 -1(EAGAIN)，导致主循环误判 EOF 并在第 0 拍永久关闭 stdin 轮询
            raw.c_cc[VMIN]  = 1;
            raw.c_cc[VTIME] = 0;
            if (tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0) {
                g_tty_modified = true;
            }
        }

        std::atexit(restore_host_terminal);
        std::signal(SIGTERM, handle_exit_signal);
        std::signal(SIGHUP, handle_exit_signal);
    }

    ~HostTerminalGuard() {
        if (enabled_) {
            restore_host_terminal();
        }
    }

    HostTerminalGuard(const HostTerminalGuard&)            = delete;
    HostTerminalGuard& operator=(const HostTerminalGuard&) = delete;

private:
    bool enabled_ = false;
};

struct SimConfig {
    std::string opensbi_path;
    std::string kernel_path;
    std::string dtb_path;
    std::string raw_path;
    std::string rx_script;
    std::string rx_trigger    = "~ #";
    std::string exit_on_str;
    uint64_t    rx_delay      = 1000;
    uint64_t    max_cycles    = 50000000ULL;
    bool        max_cycles_set = false;
    bool        interactive   = false;
    bool        has_tohost    = false;
    uint64_t    tohost_addr   = 0;
    uint64_t    tohost_poll   = 1024;
    uint64_t    reset_cycles  = 16;
    uint64_t    trace_pc      = 0;
    bool        trace_traps   = false;
    uint64_t    heartbeat     = 0;
    std::string save_file;
    std::string save_on_str;
    uint64_t    save_at       = 0;
    std::string restore_file;
};

struct PerfCounters {
    uint64_t cycles          = 0;
    uint64_t itlb_hit        = 0;
    uint64_t itlb_miss       = 0;
    uint64_t dtlb_hit        = 0;
    uint64_t dtlb_miss       = 0;
    uint64_t stlb_hit        = 0;
    uint64_t stlb_miss       = 0;
    uint64_t ptw_req         = 0;
    uint64_t coalesced_fills = 0;
};

std::string unescape_string(const std::string& raw) {
    std::string out;
    out.reserve(raw.size());
    for (size_t i = 0; i < raw.size(); ++i) {
        if (raw[i] == '\\' && i + 1 < raw.size()) {
            char next = raw[++i];
            switch (next) {
                case 'n':  out.push_back('\n'); break;
                case 'r':  out.push_back('\r'); break;
                case 't':  out.push_back('\t'); break;
                case '\\': out.push_back('\\'); break;
                default:   out.push_back(next); break;
            }
        } else {
            out.push_back(raw[i]);
        }
    }
    return out;
}

void print_usage(const char* prog) {
    std::fprintf(stderr,
        "Usage: %s [options]\n"
        "  --opensbi <bin>        Load OpenSBI fw_jump.bin at 0x80000000\n"
        "  --kernel <bin>         Load Linux Image or S-mode payload at 0x80200000\n"
        "  --dtb <bin>            Load DTB at 0x87F00000\n"
        "  --raw <bin>            Load raw/bare-metal binary at 0x80000000\n"
        "  --interactive, -i      Attach host terminal directly to simulated UART (Ctrl-A X or Ctrl-] to exit)\n"
        "  --rx-script <str>      UART RX input script (supports \\n, \\r, \\t)\n"
        "  --rx-trigger <str>     TX substring that starts RX injection (default: \"~ #\"; \"\" for cycle delay)\n"
        "  --rx-delay <cycles>    Cycles to wait after trigger/reset before RX injection (default: 1000)\n"
        "  --max-cycles <N>       Maximum simulation cycles (default: 50000000; 0 = unlimited)\n"
        "  --tohost-addr <hex>    Poll DDR physical address for non-zero HTIF tohost exit\n"
        "  --tohost-poll <N>      Cycles between tohost polls (default: 1024)\n"
        "  --exit-on-str <str>    Stop simulation once UART TX emits this substring\n"
        "  --save-file <path>     Save Verilator checkpoint to <path>\n"
        "  --save-on-str <str>    Trigger checkpoint save once UART TX emits <str>\n"
        "  --save-at <cycle>      Trigger checkpoint save at exact cycle count\n"
        "  --restore-file <path>  Restore simulation state from checkpoint <path>\n"
        "  --help                 Show this help message\n",
        prog);
}

bool parse_args(int argc, char** argv, SimConfig& cfg) {
    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        auto need_val = [&](const char* opt) -> const char* {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "Error: %s requires an argument\n", opt);
                return nullptr;
            }
            return argv[++i];
        };

        if (arg == "--opensbi") {
            const char* v = need_val("--opensbi");
            if (!v) return false;
            cfg.opensbi_path = v;
        } else if (arg == "--kernel") {
            const char* v = need_val("--kernel");
            if (!v) return false;
            cfg.kernel_path = v;
        } else if (arg == "--dtb") {
            const char* v = need_val("--dtb");
            if (!v) return false;
            cfg.dtb_path = v;
        } else if (arg == "--raw") {
            const char* v = need_val("--raw");
            if (!v) return false;
            cfg.raw_path = v;
        } else if (arg == "--interactive" || arg == "-i") {
            cfg.interactive = true;
        } else if (arg == "--rx-script") {
            const char* v = need_val("--rx-script");
            if (!v) return false;
            cfg.rx_script = unescape_string(v);
        } else if (arg == "--rx-trigger") {
            const char* v = need_val("--rx-trigger");
            if (!v) return false;
            cfg.rx_trigger = unescape_string(v);
        } else if (arg == "--rx-delay") {
            const char* v = need_val("--rx-delay");
            if (!v) return false;
            cfg.rx_delay = std::strtoull(v, nullptr, 0);
        } else if (arg == "--max-cycles") {
            const char* v = need_val("--max-cycles");
            if (!v) return false;
            cfg.max_cycles     = std::strtoull(v, nullptr, 0);
            cfg.max_cycles_set = true;
        } else if (arg == "--tohost-addr") {
            const char* v = need_val("--tohost-addr");
            if (!v) return false;
            cfg.has_tohost  = true;
            cfg.tohost_addr = std::strtoull(v, nullptr, 16);
        } else if (arg == "--tohost-poll") {
            const char* v = need_val("--tohost-poll");
            if (!v) return false;
            cfg.tohost_poll = std::strtoull(v, nullptr, 0);
            if (cfg.tohost_poll == 0) cfg.tohost_poll = 1;
        } else if (arg == "--trace-pc") {
            const char* v = need_val("--trace-pc");
            if (!v) return false;
            cfg.trace_pc = std::strtoull(v, nullptr, 0);
        } else if (arg == "--trace-traps") {
            cfg.trace_traps = true;
        } else if (arg == "--heartbeat") {
            const char* v = need_val("--heartbeat");
            if (!v) return false;
            cfg.heartbeat = std::strtoull(v, nullptr, 0);
        } else if (arg == "--exit-on-str") {
            const char* v = need_val("--exit-on-str");
            if (!v) return false;
            cfg.exit_on_str = unescape_string(v);
        } else if (arg == "--save-file") {
            const char* v = need_val("--save-file");
            if (!v) return false;
            cfg.save_file = v;
        } else if (arg == "--save-on-str") {
            const char* v = need_val("--save-on-str");
            if (!v) return false;
            cfg.save_on_str = unescape_string(v);
        } else if (arg == "--save-at") {
            const char* v = need_val("--save-at");
            if (!v) return false;
            cfg.save_at = std::strtoull(v, nullptr, 0);
        } else if (arg == "--restore-file") {
            const char* v = need_val("--restore-file");
            if (!v) return false;
            cfg.restore_file = v;
        } else if (arg == "--help" || arg == "-h") {
            print_usage(argv[0]);
            std::exit(0);
        } else {
            std::fprintf(stderr, "Error: unknown option '%s'\n", arg.c_str());
            print_usage(argv[0]);
            return false;
        }
    }

    // 交互模式下若未显式指定 --max-cycles，则默认不限周期（0 = unlimited）
    if (cfg.interactive && !cfg.max_cycles_set) {
        cfg.max_cycles = 0;
    }
    return true;
}

double hit_rate_pct(uint64_t hits, uint64_t misses) {
    uint64_t total = hits + misses;
    return (total == 0) ? 0.0 : (100.0 * static_cast<double>(hits) / static_cast<double>(total));
}

void print_perf_summary(const PerfCounters& perf, const char* stop_reason, uint64_t tohost_val, bool has_tohost_exit) {
    std::fprintf(stderr, "\n========== Alkaid Linux SoC Simulation Summary ==========\n");
    std::fprintf(stderr, "Stop reason       : %s\n", stop_reason);
    if (has_tohost_exit) {
        std::fprintf(stderr, "Tohost value      : 0x%016llx (%s)\n",
                     static_cast<unsigned long long>(tohost_val),
                     (tohost_val == 1ULL) ? "PASS" : "FAIL/CODE");
    }
    std::fprintf(stderr, "Total cycles      : %llu\n", static_cast<unsigned long long>(perf.cycles));
    std::fprintf(stderr, "ITLB hit / miss   : %llu / %llu (%.2f%% hit)\n",
                 static_cast<unsigned long long>(perf.itlb_hit),
                 static_cast<unsigned long long>(perf.itlb_miss),
                 hit_rate_pct(perf.itlb_hit, perf.itlb_miss));
    std::fprintf(stderr, "DTLB hit / miss   : %llu / %llu (%.2f%% hit)\n",
                 static_cast<unsigned long long>(perf.dtlb_hit),
                 static_cast<unsigned long long>(perf.dtlb_miss),
                 hit_rate_pct(perf.dtlb_hit, perf.dtlb_miss));
    std::fprintf(stderr, "STLB hit / miss   : %llu / %llu (%.2f%% hit)\n",
                 static_cast<unsigned long long>(perf.stlb_hit),
                 static_cast<unsigned long long>(perf.stlb_miss),
                 hit_rate_pct(perf.stlb_hit, perf.stlb_miss));
    std::fprintf(stderr, "PTW requests      : %llu\n", static_cast<unsigned long long>(perf.ptw_req));
    std::fprintf(stderr, "Coalesced fills   : %llu\n", static_cast<unsigned long long>(perf.coalesced_fills));
    std::fprintf(stderr, "=========================================================\n");
    std::fflush(stderr);
}

}  // namespace

#ifdef ALKAID_ENABLE_SAVABLE
void save_checkpoint(const std::string& path, Vtb_linux_soc* top, const PerfCounters& perf, uint64_t cyc) {
    VerilatedSave os;
    os.open(path.c_str());
    os << *top;
    os << cyc << perf.cycles << perf.itlb_hit << perf.itlb_miss
       << perf.dtlb_hit << perf.dtlb_miss << perf.stlb_hit << perf.stlb_miss
       << perf.ptw_req << perf.coalesced_fills;
    os.close();
    std::fprintf(stderr, "[linux_soc_tb] Saved checkpoint '%s' at cyc=%llu\n",
                 path.c_str(), static_cast<unsigned long long>(cyc));
    std::fflush(stderr);
}

bool restore_checkpoint(const std::string& path, Vtb_linux_soc* top, PerfCounters& perf, uint64_t& cyc_out) {
    VerilatedRestore os;
    os.open(path.c_str());
    if (!os.isOpen()) {
        std::fprintf(stderr, "Error: failed to open checkpoint '%s'\n", path.c_str());
        return false;
    }
    os >> *top;
    os >> cyc_out >> perf.cycles >> perf.itlb_hit >> perf.itlb_miss
       >> perf.dtlb_hit >> perf.dtlb_miss >> perf.stlb_hit >> perf.stlb_miss
       >> perf.ptw_req >> perf.coalesced_fills;
    os.close();
    std::fprintf(stderr, "[linux_soc_tb] Restored checkpoint '%s' at cyc=%llu\n",
                 path.c_str(), static_cast<unsigned long long>(cyc_out));
    std::fflush(stderr);
    return true;
}
#endif

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    SimConfig cfg;
    if (!parse_args(argc, argv, cfg)) {
        return 2;
    }

    if (cfg.restore_file.empty() && cfg.opensbi_path.empty() && cfg.raw_path.empty()) {
        std::fprintf(stderr, "Error: must specify --opensbi <bin>, --raw <bin>, or --restore-file <path>\n");
        print_usage(argv[0]);
        return 2;
    }

    auto* top = new Vtb_linux_soc();
    top->clk                 = 0;
    top->rst_n               = 0;
    top->sim_uart_rx_valid_i = 0;
    top->sim_uart_rx_data_i  = 0;
    top->eval();

    // 绑定 DPI 作用域并向 128MB 内存模型加载镜像
    svScope scope = svGetScopeFromName("TOP.tb_linux_soc");
    if (!scope) {
        std::fprintf(stderr, "Error: failed to locate DPI scope TOP.tb_linux_soc\n");
        delete top;
        return 1;
    }
    svSetScope(scope);

    PerfCounters perf;
    uint64_t start_cyc = 0;
    bool restored = false;
    if (!cfg.restore_file.empty()) {
#ifdef ALKAID_ENABLE_SAVABLE
        if (!restore_checkpoint(cfg.restore_file, top, perf, start_cyc)) {
            delete top;
            return 1;
        }
        restored = true;
#else
        std::fprintf(stderr, "Error: simulator built without ENABLE_SAVABLE=1\n");
        delete top;
        return 1;
#endif
    }
    if (!restored && !cfg.raw_path.empty()) {
        std::fprintf(stderr, "[linux_soc_tb] Loading raw binary '%s' -> 0x%08llx\n",
                     cfg.raw_path.c_str(), static_cast<unsigned long long>(kOpensbiLoadAddr));
        tb_load_binary(cfg.raw_path.c_str(), kOpensbiLoadAddr);
    }
    if (!restored && !cfg.opensbi_path.empty()) {
        std::fprintf(stderr, "[linux_soc_tb] Loading OpenSBI    '%s' -> 0x%08llx\n",
                     cfg.opensbi_path.c_str(), static_cast<unsigned long long>(kOpensbiLoadAddr));
        tb_load_binary(cfg.opensbi_path.c_str(), kOpensbiLoadAddr);
    }
    if (!restored && !cfg.kernel_path.empty()) {
        std::fprintf(stderr, "[linux_soc_tb] Loading kernel     '%s' -> 0x%08llx\n",
                     cfg.kernel_path.c_str(), static_cast<unsigned long long>(kKernelLoadAddr));
        tb_load_binary(cfg.kernel_path.c_str(), kKernelLoadAddr);
    }
    if (!restored && !cfg.dtb_path.empty()) {
        std::fprintf(stderr, "[linux_soc_tb] Loading DTB        '%s' -> 0x%08llx\n",
                     cfg.dtb_path.c_str(), static_cast<unsigned long long>(kDtbLoadAddr));
        tb_load_binary(cfg.dtb_path.c_str(), kDtbLoadAddr);
    }
    if (cfg.interactive) {
        std::fprintf(stderr,
                     "[linux_soc_tb] Interactive terminal enabled "
                     "(press Ctrl-A X or Ctrl-] to exit, Ctrl-A A to send Ctrl-A)\n");
    }
    std::fflush(stderr);

    // 复位序列
    for (uint64_t i = 0; !restored && i < cfg.reset_cycles; ++i) {
        top->clk = 0;
        top->eval();
        top->clk = 1;
        top->eval();
    }
    if (!restored) top->rst_n = 1;

    HostTerminalGuard tty_guard(cfg.interactive);

    std::string tx_tail;
    bool ckpt_saved = false;
    constexpr size_t kTxTailLimit = 4096;

    bool     rx_triggered     = cfg.rx_trigger.empty();
    uint64_t rx_trigger_cycle = 0;
    size_t   rx_idx           = 0;

    std::deque<uint8_t> interactive_rx_q;
    bool                esc_ctrl_a   = false;
    bool                stdin_closed = false;

    const char* stop_reason     = "max_cycles";
    bool        has_tohost_exit = false;
    uint64_t    tohost_val      = 0;
    int         exit_code       = 0;

    uint64_t zero_valid_streak = 0;

    for (uint64_t cyc = start_cyc; (cfg.max_cycles == 0) || (cyc < cfg.max_cycles); ++cyc) {
        if (g_signal_stop) {
            stop_reason = "signal_exit";
            break;
        }

        // 交互模式每 256 周期非阻塞轮询一次宿主 stdin，几乎零性能开销
        if (cfg.interactive && !stdin_closed && ((cyc & 0xFFULL) == 0ULL)) {
            uint8_t buf[64];
            ssize_t n = ::read(STDIN_FILENO, buf, sizeof(buf));
            if (n > 0) {
                bool user_exit = false;
                for (ssize_t bi = 0; bi < n; ++bi) {
                    uint8_t b = buf[bi];
                    if (esc_ctrl_a) {
                        esc_ctrl_a = false;
                        if (b == 'x' || b == 'X') {
                            user_exit = true;
                            break;
                        } else if (b == 'a' || b == 'A') {
                            interactive_rx_q.push_back(0x01);
                        } else if (b == 'h' || b == 'H') {
                            std::fprintf(stderr,
                                         "\r\n[linux_soc_tb] Help: Ctrl-A X / Ctrl-] = exit, "
                                         "Ctrl-A A = send Ctrl-A\r\n");
                            std::fflush(stderr);
                        } else {
                            interactive_rx_q.push_back(0x01);
                            interactive_rx_q.push_back(b);
                        }
                    } else if (b == 0x01) {
                        // Ctrl-A 转义前缀（与 QEMU -nographic 习惯一致）
                        esc_ctrl_a = true;
                    } else if (b == 0x1D) {
                        // Ctrl-] 立即退出仿真
                        user_exit = true;
                        break;
                    } else {
                        interactive_rx_q.push_back(b);
                    }
                }
                if (user_exit) {
                    stop_reason = "user_exit";
                    break;
                }
            } else if (n == 0) {
                // 仅在非 TTY（如管道/重定向文件）遇到真实 EOF 时停止轮询，防止 TTY 0 字节返回误关交互输入
                if (!g_tty_modified) {
                    stdin_closed = true;
                }
            } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
                stdin_closed = true;
            }
        }

        // 驱动 UART RX 旁路注入（在上升沿前建立输入）
        bool from_interactive = false;
        bool can_inject_script = (!cfg.rx_script.empty()) &&
                                 (rx_idx < cfg.rx_script.size()) &&
                                 rx_triggered &&
                                 (cyc >= rx_trigger_cycle + cfg.rx_delay);

        if (cfg.interactive && !interactive_rx_q.empty()) {
            top->sim_uart_rx_valid_i = 1;
            top->sim_uart_rx_data_i  = interactive_rx_q.front();
            from_interactive         = true;
        } else if (can_inject_script) {
            top->sim_uart_rx_valid_i = 1;
            top->sim_uart_rx_data_i  = static_cast<uint8_t>(cfg.rx_script[rx_idx]);
        } else {
            top->sim_uart_rx_valid_i = 0;
            top->sim_uart_rx_data_i  = 0;
        }

        // 下降沿
        top->clk = 0;
        top->eval();

        // 在上升沿前采样 ready 以确认本次 RX 握手是否将被接收
        bool rx_fire = (top->sim_uart_rx_valid_i != 0) && (top->sim_uart_rx_ready_o != 0);

        // 上升沿
        top->clk = 1;
        top->eval();

        ++perf.cycles;
        if (rx_fire) {
            if (from_interactive) {
                interactive_rx_q.pop_front();
            } else {
                ++rx_idx;
            }
        }

        if (cfg.trace_pc > 0 && cyc < cfg.trace_pc && top->dbg_inst_valid_o) {
            std::fprintf(stderr, "[PC cyc=%llu priv=%u] pc=0x%016llx ifu_pc=0x%016llx fe=0x%010llx mcause=0x%llx mepc=0x%llx inst=0x%08x satp=0x%016llx\n",
                         static_cast<unsigned long long>(cyc),
                         static_cast<unsigned>(top->dbg_priv_o),
                         static_cast<unsigned long long>(top->dbg_pc_o),
                         static_cast<unsigned long long>(top->dbg_ifu_pc_o),
                         static_cast<unsigned long long>(top->dbg_fe_stat_o),
                         static_cast<unsigned long long>(top->dbg_mcause_o),
                         static_cast<unsigned long long>(top->dbg_mepc_o),
                         static_cast<unsigned>(top->dbg_inst_o),
                         static_cast<unsigned long long>(top->dbg_satp_o));
        }

        if (top->dbg_inst_valid_o) {
            zero_valid_streak = 0;
        } else {
            ++zero_valid_streak;
        }
        // 非交互模式下检测 200k 周期无指令退休的死锁（交互模式允许 Linux 空闲等待按键）
        if (!cfg.interactive && zero_valid_streak == 200000ULL) {
            std::fprintf(stderr, "[DEADLOCK cyc=%llu priv=%u] pc=0x%016llx ifu_pc=0x%016llx fe=0x%010llx mcause=0x%llx mepc=0x%llx mtval=0x%llx scause=0x%llx sepc=0x%llx stval=0x%llx satp=0x%016llx uart=0x%06x plic=0x%02x\n",
                         static_cast<unsigned long long>(cyc + 1),
                         static_cast<unsigned>(top->dbg_priv_o),
                         static_cast<unsigned long long>(top->dbg_pc_o),
                         static_cast<unsigned long long>(top->dbg_ifu_pc_o),
                         static_cast<unsigned long long>(top->dbg_fe_stat_o),
                         static_cast<unsigned long long>(top->dbg_mcause_o),
                         static_cast<unsigned long long>(top->dbg_mepc_o),
                         static_cast<unsigned long long>(top->dbg_mtval_o),
                         static_cast<unsigned long long>(top->dbg_scause_o),
                         static_cast<unsigned long long>(top->dbg_sepc_o),
                         static_cast<unsigned long long>(top->dbg_stval_o),
                         static_cast<unsigned long long>(top->dbg_satp_o),
                         static_cast<unsigned>(top->dbg_uart_stat_o),
                         static_cast<unsigned>(top->dbg_plic_stat_o));
            std::fflush(stderr);
            stop_reason = "deadlock_200k";
            break;
        }
        if (cfg.heartbeat > 0 && ((cyc + 1) % cfg.heartbeat == 0)) {
            std::fprintf(stderr, "[HB cyc=%llu priv=%u] pc=0x%016llx ifu_pc=0x%016llx fe=0x%010llx mcause=0x%llx mepc=0x%llx inst=0x%08x valid=%u satp=0x%016llx scause=0x%llx sepc=0x%llx stval=0x%llx uart=0x%06x plic=0x%02x\n",
                         static_cast<unsigned long long>(cyc + 1),
                         static_cast<unsigned>(top->dbg_priv_o),
                         static_cast<unsigned long long>(top->dbg_pc_o),
                         static_cast<unsigned long long>(top->dbg_ifu_pc_o),
                         static_cast<unsigned long long>(top->dbg_fe_stat_o),
                         static_cast<unsigned long long>(top->dbg_mcause_o),
                         static_cast<unsigned long long>(top->dbg_mepc_o),
                         static_cast<unsigned>(top->dbg_inst_o),
                         static_cast<unsigned>(top->dbg_inst_valid_o),
                         static_cast<unsigned long long>(top->dbg_satp_o),
                         static_cast<unsigned long long>(top->dbg_scause_o),
                         static_cast<unsigned long long>(top->dbg_sepc_o),
                         static_cast<unsigned long long>(top->dbg_stval_o),
                         static_cast<unsigned>(top->dbg_uart_stat_o),
                         static_cast<unsigned>(top->dbg_plic_stat_o));
            std::fflush(stderr);
        }

        if (cfg.trace_traps && top->dbg_trap_o) {
            std::fprintf(stderr,
                         "[TRAP cyc=%llu priv=%u] pc=0x%016llx mcause=0x%016llx mepc=0x%016llx mtval=0x%016llx "
                         "scause=0x%016llx sepc=0x%016llx stval=0x%016llx uart=0x%06x plic=0x%02x\n",
                         static_cast<unsigned long long>(cyc),
                         static_cast<unsigned>(top->dbg_priv_o),
                         static_cast<unsigned long long>(top->dbg_pc_o),
                         static_cast<unsigned long long>(top->dbg_mcause_o),
                         static_cast<unsigned long long>(top->dbg_mepc_o),
                         static_cast<unsigned long long>(top->dbg_mtval_o),
                         static_cast<unsigned long long>(top->dbg_scause_o),
                         static_cast<unsigned long long>(top->dbg_sepc_o),
                         static_cast<unsigned long long>(top->dbg_stval_o),
                         static_cast<unsigned>(top->dbg_uart_stat_o),
                         static_cast<unsigned>(top->dbg_plic_stat_o));
        }

        // 实时打印 UART TX 字节
        if (top->sim_uart_tx_valid_o) {
            char ch = static_cast<char>(top->sim_uart_tx_data_o);
            std::putchar(ch);
            std::fflush(stdout);

            tx_tail.push_back(ch);
            if (tx_tail.size() > kTxTailLimit) {
                tx_tail.erase(0, tx_tail.size() - kTxTailLimit);
            }

            if (!rx_triggered && !cfg.rx_trigger.empty()) {
                if (tx_tail.find(cfg.rx_trigger) != std::string::npos) {
                    rx_triggered     = true;
                    rx_trigger_cycle = cyc;
                }
            }

            if (!ckpt_saved && !cfg.save_file.empty() && !cfg.save_on_str.empty()) {
                if (tx_tail.find(cfg.save_on_str) != std::string::npos) {
#ifdef ALKAID_ENABLE_SAVABLE
                    save_checkpoint(cfg.save_file, top, perf, cyc + 1);
                    ckpt_saved = true;
#endif
                }
            }

            if (!cfg.exit_on_str.empty()) {
                if (tx_tail.find(cfg.exit_on_str) != std::string::npos) {
                    stop_reason = "exit_on_str_matched";
                    break;
                }
            }
        }

        // 累计 MMU / TLB 性能计数脉冲
        perf.itlb_hit        += top->perf_itlb_hit_o;
        perf.itlb_miss       += top->perf_itlb_miss_o;
        perf.dtlb_hit        += top->perf_dtlb_hit_o;
        perf.dtlb_miss       += top->perf_dtlb_miss_o;
        perf.stlb_hit        += top->perf_stlb_hit_o;
        perf.stlb_miss       += top->perf_stlb_miss_o;
        perf.ptw_req         += top->perf_ptw_req_o;
        perf.coalesced_fills += top->perf_coalesced_fills_o;

        if (!ckpt_saved && !cfg.save_file.empty() && cfg.save_at > 0 && (cyc + 1) == cfg.save_at) {
#ifdef ALKAID_ENABLE_SAVABLE
            save_checkpoint(cfg.save_file, top, perf, cyc + 1);
            ckpt_saved = true;
#endif
        }

        // 可选 tohost 轮询退出
        if (cfg.has_tohost && ((cyc + 1) % cfg.tohost_poll == 0)) {
            uint64_t v = tb_read_word64(cfg.tohost_addr);
            if (v != 0) {
                has_tohost_exit = true;
                tohost_val      = v;
                stop_reason     = "tohost_exit";
                exit_code       = (v == 1ULL) ? 0 : 1;
                break;
            }
        }
    }

    restore_host_terminal();
    print_perf_summary(perf, stop_reason, tohost_val, has_tohost_exit);

    top->final();
    delete top;
    return exit_code;
}
