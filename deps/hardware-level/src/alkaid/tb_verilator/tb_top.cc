#include "Vtb_top.h"
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif
#include <cerrno>
#include <iostream>
#include <mutex>
#include <poll.h>
#include <queue>
#include <string>
#include <thread>
#include <atomic>
#include <unistd.h>

#ifdef JTAGVPI
#include "jtagServer.h"
#endif

vluint64_t tick = 0;

#ifdef ENABLE_UART_SIM
// UART RX仿真相关变量
std::queue<uint8_t> uart_rx_queue;
std::mutex uart_rx_mutex;
std::atomic<bool> uart_input_stop{false};

// UART协议相关参数
constexpr double UART_BAUD = 115200.0;
constexpr double CLK_FREQ = 100000000.0; // 100MHz
constexpr long UART_BIT_TICKS = static_cast<long>(CLK_FREQ / UART_BAUD + 0.5); // 四舍五入为整数

// UART RX状态机
struct UartRxState {
    bool active = false;
    uint16_t frame = 0;
    int bit_idx = 0;
    long tick_cnt = 0;
};

UartRxState uart_rx_state;

struct UartTxState {
    bool active = false;
    uint8_t data = 0;
    int bit_idx = 0;
    long tick_cnt = 0;
};

UartTxState uart_tx_state;

// 串口输入监听线程
void uart_input_thread() {
    pollfd stdin_pollfd{STDIN_FILENO, POLLIN | POLLHUP | POLLERR, 0};

    while (!uart_input_stop.load(std::memory_order_relaxed)) {
        int poll_rc = poll(&stdin_pollfd, 1, 50);
        if (poll_rc < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (poll_rc == 0) continue;
        if (stdin_pollfd.revents & (POLLHUP | POLLERR | POLLNVAL)) break;
        if (stdin_pollfd.revents & POLLIN) {
            uint8_t ch = 0;
            ssize_t read_rc = read(STDIN_FILENO, &ch, 1);
            if (read_rc <= 0) {
                if (read_rc < 0 && errno == EINTR) continue;
                break;
            }
            std::lock_guard<std::mutex> lock(uart_rx_mutex);
            uart_rx_queue.push(ch);
        }
    }
}
#endif // ENABLE_UART_SIM

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vtb_top *soc = new Vtb_top;

    // check if trace is enabled
    int trace_en = 0;
    for (int i = 0; i < argc; i++)
    {
        if (strcmp(argv[i], "-t") == 0)
            trace_en = 1;
        if (strcmp(argv[i], "--trace") == 0)
            trace_en = 1;
    }

    if (trace_en)
    {
        std::cout << "Trace is enabled.\n";
    }
    else
    {
        std::cout << "Trace is disabled.\n";
    }
#if !VM_TRACE
    if (trace_en)
    {
        std::cout << "Trace requested, but this build was compiled without waveform tracing.\n";
        trace_en = 0;
    }
#endif
#ifdef JTAGVPI
        VerilatorJtagServer* jtag = new VerilatorJtagServer(10);
        jtag->init_jtag_server(5555, false);
    #endif
#if VM_TRACE
    VerilatedVcdC* tfp = new VerilatedVcdC;
    if (trace_en)
    {
        Verilated::traceEverOn(true);
        soc->trace(tfp, 99); // Trace 99 levels of hierarchy
        tfp->open("tb_top.vcd");
    }
#endif

    soc->clk = 0;
    soc->rst_n = 0;
    soc->eval();
#if VM_TRACE
    if (!Verilated::gotFinish() && trace_en && soc->dump_en) {
        tfp->dump(tick);
    }
#endif
    tick++;

    // enough time to reset
    for (int i = 0; i < 100 && !Verilated::gotFinish(); i++)
    {
        soc->clk = !soc->clk;
        soc->eval();
        if (Verilated::gotFinish()) break;
#if VM_TRACE
        if (trace_en && soc->dump_en)
        {
            tfp->dump(tick);
            tick++;
            tfp->dump(tick); // 第二次时间尺度更新
            tick++;
        }
#endif
    }

    soc->rst_n = 1;
    soc->eval();

    for (int i = 0; i < 50000 && !Verilated::gotFinish(); i++)
    {
        soc->clk = !soc->clk;
        soc->eval();
        if (Verilated::gotFinish()) break;
#if VM_TRACE
        if (trace_en && soc->dump_en)
        {
            tfp->dump(tick);
            tick++;
            tfp->dump(tick); // 第二次时间尺度更新
            tick++;
        }
#endif
    }

#ifdef ENABLE_UART_SIM
    // 启动串口输入监听线程
    std::thread uart_thread(uart_input_thread);

    soc->uart_rx = 1; // 空闲为高电平
    bool prev_clk = soc->clk;
    uint8_t prev_uart_tx = 1;
#endif

    while (!Verilated::gotFinish())
    {
        soc->clk = !soc->clk;
        soc->eval();
        if (Verilated::gotFinish()) break;

#ifdef ENABLE_UART_SIM
        // 仅在时钟上升沿处理UART RX
        if (prev_clk == 0 && soc->clk == 1) {
            // UART RX驱动逻辑
            if (!uart_rx_state.active) {
                std::unique_lock<std::mutex> lock(uart_rx_mutex);
                if (!uart_rx_queue.empty()) {
                    uint8_t data = uart_rx_queue.front();
                    uart_rx_queue.pop();
                    lock.unlock();

                    // 构造UART帧：1起始位(0)+8数据位+1停止位(1)
                    uart_rx_state.frame = (1 << 9) | (data << 1) | 0;
                    uart_rx_state.bit_idx = 0;
                    uart_rx_state.tick_cnt = 0;
                    uart_rx_state.active = true;
                } else {
                    lock.unlock();
                }
            }

            if (uart_rx_state.active) {
                if (uart_rx_state.tick_cnt == 0) {
                    // 发送当前bit
                    soc->uart_rx = (uart_rx_state.frame >> uart_rx_state.bit_idx) & 0x1;
                }
                uart_rx_state.tick_cnt++;
                if (uart_rx_state.tick_cnt >= UART_BIT_TICKS) {
                    uart_rx_state.tick_cnt = 0;
                    uart_rx_state.bit_idx++;
                    if (uart_rx_state.bit_idx >= 10) {
                        uart_rx_state.active = false;
                        soc->uart_rx = 1; // 停止位后回到高电平
                    }
                }
            }

            // UART TX解码，便于在宿主终端直接看到程序输出
            uint8_t uart_tx = soc->uart_tx;
            if (!uart_tx_state.active) {
                if (prev_uart_tx == 1 && uart_tx == 0) {
                    uart_tx_state.active = true;
                    uart_tx_state.data = 0;
                    uart_tx_state.bit_idx = 0;
                    uart_tx_state.tick_cnt = UART_BIT_TICKS + UART_BIT_TICKS / 2;
                }
            } else {
                uart_tx_state.tick_cnt--;
                if (uart_tx_state.tick_cnt <= 0) {
                    if (uart_tx_state.bit_idx < 8) {
                        uart_tx_state.data |= (uart_tx & 0x1) << uart_tx_state.bit_idx;
                        uart_tx_state.bit_idx++;
                        uart_tx_state.tick_cnt = UART_BIT_TICKS;
                    } else {
                        std::cout << static_cast<char>(uart_tx_state.data) << std::flush;
                        uart_tx_state.active = false;
                    }
                }
            }
            prev_uart_tx = uart_tx;
        }
        prev_clk = soc->clk;
#endif // ENABLE_UART_SIM

#ifdef JTAGVPI
        jtag->doJTAG(tick, &soc->tms_i, &soc->tdi_i, &soc->tck_i, soc->tdo_o);
#endif
#if VM_TRACE
        if (trace_en && soc->dump_en)
        {
            tfp->dump(tick);
            tick++;
            tfp->dump(tick); // 第二次时间尺度更新
            tick++;
        }
#endif
    }

#ifdef ENABLE_UART_SIM
    uart_input_stop.store(true, std::memory_order_relaxed);
    if (uart_thread.joinable()) uart_thread.join();
#endif

    #if VM_TRACE
    if (trace_en)
    {
        tfp->close();
    }
    delete tfp;
    #endif
    delete soc;

    return 0;
}
