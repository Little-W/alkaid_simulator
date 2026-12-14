#include "Vsoc_linux_unit_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

static int g_pass = 0;
static int g_fail = 0;

#define CHECK(cond, msg, ...)                                                    \
    do {                                                                         \
        if (cond) {                                                              \
            g_pass++;                                                            \
        } else {                                                                 \
            g_fail++;                                                            \
            std::fprintf(stderr, "[FAIL] %s:%d: " msg "\n", __FILE__, __LINE__,  \
                         ##__VA_ARGS__);                                         \
        }                                                                        \
    } while (0)

struct Harness {
    Vsoc_linux_unit_top* dut;
    std::string captured_tx;

    explicit Harness(Vsoc_linux_unit_top* d) : dut(d) {}

    void step() {
        dut->clk = 0;
        dut->eval();
        dut->clk = 1;
        dut->eval();
        if (dut->uart_sim_tx_valid) {
            captured_tx.push_back(static_cast<char>(dut->uart_sim_tx_data));
        }
    }

    void reset() {
        dut->rst_n = 0;
        dut->plic_awvalid = 0;
        dut->plic_wvalid  = 0;
        dut->plic_bready  = 0;
        dut->plic_arvalid = 0;
        dut->plic_rready  = 0;
        dut->plic_irq_sources = 0;

        dut->rom_awvalid = 0;
        dut->rom_wvalid  = 0;
        dut->rom_bready  = 0;
        dut->rom_arvalid = 0;
        dut->rom_rready  = 0;

        dut->uart_paddr        = 0;
        dut->uart_pwdata       = 0;
        dut->uart_pwrite       = 0;
        dut->uart_psel         = 0;
        dut->uart_penable      = 0;
        dut->uart_sim_rx_valid = 0;
        dut->uart_sim_rx_data  = 0;

        for (int i = 0; i < 4; ++i) step();
        dut->rst_n = 1;
        step();
    }

    // ---- PLIC 32-bit AXI4 read/write over 64-bit bus ----
    void plic_write32(uint32_t addr, uint32_t val, uint8_t id = 1) {
        bool hi = (addr & 0x4) != 0;
        dut->plic_awid    = id;
        dut->plic_awaddr  = addr;
        dut->plic_awlen   = 0;
        dut->plic_awsize  = 2;
        dut->plic_awburst = 1;
        dut->plic_awvalid = 1;
        dut->plic_wdata   = hi ? (static_cast<uint64_t>(val) << 32) : static_cast<uint64_t>(val);
        dut->plic_wstrb   = hi ? 0xF0 : 0x0F;
        dut->plic_wlast   = 1;
        dut->plic_wvalid  = 1;
        dut->plic_bready  = 1;

        int guard = 0;
        bool aw_done = false, w_done = false;
        while ((!aw_done || !w_done) && guard++ < 50) {
            dut->clk = 0;
            dut->eval();
            bool aw_ok = dut->plic_awvalid && dut->plic_awready;
            bool w_ok  = dut->plic_wvalid && dut->plic_wready;
            dut->clk = 1;
            dut->eval();
            if (aw_ok) { aw_done = true; dut->plic_awvalid = 0; }
            if (w_ok)  { w_done  = true; dut->plic_wvalid  = 0; }
        }
        guard = 0;
        while (!dut->plic_bvalid && guard++ < 50) step();
        CHECK(dut->plic_bvalid && dut->plic_bid == id && dut->plic_bresp == 0,
              "PLIC write32 B channel addr=0x%x", addr);
        step();
        dut->plic_bready = 0;
    }

    uint32_t plic_read32(uint32_t addr, uint8_t id = 2) {
        bool hi = (addr & 0x4) != 0;
        dut->plic_arid    = id;
        dut->plic_araddr  = addr;
        dut->plic_arlen   = 0;
        dut->plic_arsize  = 2;
        dut->plic_arburst = 1;
        dut->plic_arvalid = 1;
        dut->plic_rready  = 1;

        int guard = 0;
        while (guard++ < 50) {
            dut->clk = 0;
            dut->eval();
            bool ar_ok = dut->plic_arvalid && dut->plic_arready;
            dut->clk = 1;
            dut->eval();
            if (ar_ok) { dut->plic_arvalid = 0; break; }
        }
        guard = 0;
        while (!dut->plic_rvalid && guard++ < 50) step();
        uint64_t raw = dut->plic_rdata;
        CHECK(dut->plic_rvalid && dut->plic_rlast && dut->plic_rid == id && dut->plic_rresp == 0,
              "PLIC read32 R channel addr=0x%x", addr);
        step();
        dut->plic_rready = 0;
        return static_cast<uint32_t>(hi ? (raw >> 32) : (raw & 0xFFFFFFFFULL));
    }

    // ---- BootROM 64-bit AXI4 single/burst read & write ----
    std::vector<uint64_t> rom_read_burst64(uint32_t addr, uint8_t len, uint8_t id = 3) {
        std::vector<uint64_t> out;
        dut->rom_arid    = id;
        dut->rom_araddr  = addr;
        dut->rom_arlen   = len;
        dut->rom_arsize  = 3;
        dut->rom_arburst = 1; // INCR
        dut->rom_arvalid = 1;
        dut->rom_rready  = 1;

        int guard = 0;
        while (guard++ < 50) {
            dut->clk = 0;
            dut->eval();
            bool ar_ok = dut->rom_arvalid && dut->rom_arready;
            dut->clk = 1;
            dut->eval();
            if (ar_ok) { dut->rom_arvalid = 0; break; }
        }
        for (int beat = 0; beat <= len; ++beat) {
            guard = 0;
            while (!dut->rom_rvalid && guard++ < 50) step();
            out.push_back(dut->rom_rdata);
            bool expect_last = (beat == len);
            CHECK(dut->rom_rid == id && dut->rom_rresp == 0 && (dut->rom_rlast == expect_last),
                  "BootROM beat %d/%d rid=%d rlast=%d", beat, len, dut->rom_rid, dut->rom_rlast);
            step();
        }
        dut->rom_rready = 0;
        return out;
    }

    uint8_t rom_write64(uint32_t addr, uint64_t val, uint8_t id = 1) {
        dut->rom_awid    = id;
        dut->rom_awaddr  = addr;
        dut->rom_awlen   = 0;
        dut->rom_awsize  = 3;
        dut->rom_awburst = 1;
        dut->rom_awvalid = 1;
        dut->rom_wdata   = val;
        dut->rom_wstrb   = 0xFF;
        dut->rom_wlast   = 1;
        dut->rom_wvalid  = 1;
        dut->rom_bready  = 1;

        int guard = 0;
        bool aw_done = false, w_done = false;
        while ((!aw_done || !w_done) && guard++ < 50) {
            dut->clk = 0;
            dut->eval();
            bool aw_ok = dut->rom_awvalid && dut->rom_awready;
            bool w_ok  = dut->rom_wvalid && dut->rom_wready;
            dut->clk = 1;
            dut->eval();
            if (aw_ok) { aw_done = true; dut->rom_awvalid = 0; }
            if (w_ok)  { w_done  = true; dut->rom_wvalid  = 0; }
        }
        guard = 0;
        while (!dut->rom_bvalid && guard++ < 50) step();
        uint8_t bresp = dut->rom_bresp;
        CHECK(dut->rom_bid == id, "BootROM write BID mismatch");
        step();
        dut->rom_bready = 0;
        return bresp;
    }

    // ---- UART APB read/write ----
    void uart_write(uint32_t addr, uint32_t data) {
        dut->uart_paddr   = addr;
        dut->uart_pwdata  = data;
        dut->uart_pwrite  = 1;
        dut->uart_psel    = 1;
        dut->uart_penable = 0;
        step();
        dut->uart_penable = 1;
        step();
        dut->uart_psel    = 0;
        dut->uart_penable = 0;
        dut->uart_pwrite  = 0;
    }

    uint32_t uart_read(uint32_t addr) {
        dut->uart_paddr   = addr;
        dut->uart_pwrite  = 0;
        dut->uart_psel    = 1;
        dut->uart_penable = 0;
        step();
        dut->uart_penable = 1;
        dut->clk = 0;
        dut->eval();
        uint32_t val = dut->uart_prdata;
        dut->clk = 1;
        dut->eval();
        if (dut->uart_sim_tx_valid) {
            captured_tx.push_back(static_cast<char>(dut->uart_sim_tx_data));
        }
        dut->uart_psel    = 0;
        dut->uart_penable = 0;
        return val;
    }

    void uart_inject_rx(uint8_t byte) {
        dut->uart_sim_rx_valid = 1;
        dut->uart_sim_rx_data  = byte;
        int guard = 0;
        while (!dut->uart_sim_rx_ready && guard++ < 50) step();
        CHECK(dut->uart_sim_rx_ready, "UART RX inject ready timeout");
        step();
        dut->uart_sim_rx_valid = 0;
    }
};

static void test_plic(Harness& h) {
    std::printf("--- Testing plic_sifive ---\n");
    // Set priorities: IRQ 1 = 2, IRQ 2 = 5, IRQ 10 = 5 (tie with IRQ 2 -> ID 2 wins)
    h.plic_write32(0x000004, 2);
    h.plic_write32(0x000008, 5);
    h.plic_write32(0x000028, 5);
    CHECK(h.plic_read32(0x000004) == 2, "PLIC prio[1]");
    CHECK(h.plic_read32(0x000008) == 5, "PLIC prio[2]");
    CHECK(h.plic_read32(0x000028) == 5, "PLIC prio[10]");

    // Enable IRQ 1, 2, 10 on Context 0 (M-mode); IRQ 1, 10 on Context 1 (S-mode)
    h.plic_write32(0x002000, (1u << 1) | (1u << 2) | (1u << 10));
    h.plic_write32(0x002080, (1u << 1) | (1u << 10));
    CHECK(h.plic_read32(0x002000) == ((1u << 1) | (1u << 2) | (1u << 10)), "PLIC enable C0");
    CHECK(h.plic_read32(0x002080) == ((1u << 1) | (1u << 10)), "PLIC enable C1");

    // Thresholds: C0 = 0, C1 = 3 (so IRQ 1 prio=2 is masked on C1, IRQ 10 prio=5 passes)
    h.plic_write32(0x200000, 0);
    h.plic_write32(0x201000, 3);
    CHECK(h.plic_read32(0x200000) == 0, "PLIC thresh C0");
    CHECK(h.plic_read32(0x201000) == 3, "PLIC thresh C1");

    // Assert IRQ 1 (bit 0 of [31:1] -> bit 1 in PLIC) and IRQ 2 and IRQ 10
    h.dut->plic_irq_sources = (1u << (1 - 1)) | (1u << (2 - 1)) | (1u << (10 - 1));
    h.step();
    h.step(); // 1-cycle input sync + 1-cycle gateway pending

    uint32_t pend = h.plic_read32(0x001000);
    CHECK(pend == ((1u << 1) | (1u << 2) | (1u << 10)), "PLIC pending=0x%x", pend);
    CHECK(h.dut->plic_meip == 1, "PLIC meip should assert");
    CHECK(h.dut->plic_seip == 1, "PLIC seip should assert (IRQ 10 > thresh 3)");

    // C0 claim -> highest priority is 5 (IRQ 2 and IRQ 10), lowest ID = 2 wins
    uint32_t claim0 = h.plic_read32(0x200004);
    CHECK(claim0 == 2, "PLIC C0 claim expected 2, got %u", claim0);

    // C1 claim -> IRQ 10 (prio 5 > thresh 3; IRQ 1 prio 2 <= thresh 3)
    uint32_t claim1 = h.plic_read32(0x201004);
    CHECK(claim1 == 10, "PLIC C1 claim expected 10, got %u", claim1);
    h.step();
    CHECK(h.dut->plic_seip == 0, "PLIC seip should deassert after claiming IRQ 10");
    CHECK(h.dut->plic_meip == 1, "PLIC meip should remain asserted for IRQ 1");

    // C0 claim again -> IRQ 1
    uint32_t claim0_next = h.plic_read32(0x200004);
    CHECK(claim0_next == 1, "PLIC C0 second claim expected 1, got %u", claim0_next);
    h.step();
    CHECK(h.dut->plic_meip == 0, "PLIC meip should deassert when all pending claimed");

    // Deassert external IRQ 1 & 2, keep IRQ 10 high, then complete all
    h.dut->plic_irq_sources = (1u << (10 - 1));
    h.step();
    h.plic_write32(0x200004, 1);
    h.plic_write32(0x200004, 2);
    h.plic_write32(0x201004, 10);
    h.step();
    h.step();
    CHECK(h.dut->plic_seip == 1, "PLIC seip should re-assert for level-high IRQ 10 after complete");

    // Clear IRQ 10, claim & complete -> clean idle
    h.dut->plic_irq_sources = 0;
    h.step();
    CHECK(h.plic_read32(0x201004) == 10, "PLIC C1 re-claim IRQ 10");
    h.plic_write32(0x201004, 10);
    h.step();
    CHECK(h.dut->plic_meip == 0 && h.dut->plic_seip == 0, "PLIC idle after clearing all IRQs");
}

static void test_bootrom(Harness& h) {
    std::printf("--- Testing linux_bootrom_axi ---\n");
    auto burst = h.rom_read_burst64(0x000, 3, 2);
    CHECK(burst.size() == 4, "BootROM burst length");
    CHECK(burst[0] == 0x000015B7F1402573ULL, "BootROM word0=0x%016llx",
          static_cast<unsigned long long>(burst[0]));
    CHECK(burst[1] == 0x0145959387F5859BULL, "BootROM word1=0x%016llx",
          static_cast<unsigned long long>(burst[1]));
    CHECK(burst[2] == 0x01F292930010029BULL, "BootROM word2=0x%016llx",
          static_cast<unsigned long long>(burst[2]));
    CHECK(burst[3] == 0x0000001300028067ULL, "BootROM word3=0x%016llx",
          static_cast<unsigned long long>(burst[3]));

    // Check padding NOPs at 0x020
    auto pad = h.rom_read_burst64(0x020, 0, 1);
    CHECK(pad[0] == 0x0000001300000013ULL, "BootROM NOP pad=0x%016llx",
          static_cast<unsigned long long>(pad[0]));

    // Write protection: must return SLVERR (2'b10 = 2) and not alter ROM
    uint8_t bresp = h.rom_write64(0x000, 0xDEADBEEFCAFEBABEULL, 3);
    CHECK(bresp == 2, "BootROM write BRESP expected SLVERR(2), got %u", bresp);
    auto verify = h.rom_read_burst64(0x000, 0, 1);
    CHECK(verify[0] == 0x000015B7F1402573ULL, "BootROM immutable after write");
}

static void test_uart(Harness& h) {
    std::printf("--- Testing ns16550a_uart_apb ---\n");
    // 1. DLAB=1 -> DLL/DLM write & readback
    h.uart_write(0x0C, 0x83); // LCR = 8N1 + DLAB=1
    h.uart_write(0x00, 0x36); // DLL
    h.uart_write(0x04, 0x01); // DLM
    CHECK(h.uart_read(0x00) == 0x36, "UART DLL readback");
    CHECK(h.uart_read(0x04) == 0x01, "UART DLM readback");
    h.uart_write(0x0C, 0x03); // LCR = 8N1, DLAB=0
    CHECK(h.uart_read(0x0C) == 0x03, "UART LCR readback");
    CHECK(h.uart_read(0x04) == 0x00, "UART IER distinct from DLM");

    // 2. SCR scratch register
    h.uart_write(0x1C, 0xA5);
    CHECK(h.uart_read(0x1C) == 0xA5, "UART SCR readback");

    // 3. FCR enable FIFO -> IIR[7:6] == 2'b11 (NS16550A detection)
    h.uart_write(0x08, 0x07); // FIFO enable + clear RX/TX
    uint32_t iir = h.uart_read(0x08);
    CHECK(iir == 0xC1, "UART IIR idle with FIFO enabled expected 0xC1, got 0x%02x", iir);

    // 4. Loopback mode (MCR[4]=1)
    h.uart_write(0x10, 0x1F); // Loopback + OUT2/OUT1/RTS/DTR
    h.uart_write(0x00, 0x5A);
    h.step();
    CHECK((h.uart_read(0x14) & 0x01) == 0x01, "UART LSR.DR set in loopback");
    CHECK(h.uart_read(0x00) == 0x5A, "UART RBR loopback byte");
    CHECK((h.uart_read(0x18) & 0xF0) == 0xF0, "UART MSR loopback reflects MCR");
    h.uart_write(0x10, 0x00); // Exit loopback

    // 5. Normal TX + sim_tx capture + LSR THRE/TEMT
    h.captured_tx.clear();
    const char* msg = "Alkaid\n";
    for (const char* p = msg; *p; ++p) {
        CHECK((h.uart_read(0x14) & 0x60) == 0x60, "UART LSR THRE|TEMT ready");
        h.uart_write(0x00, static_cast<uint8_t>(*p));
        h.step();
        h.step();
    }
    CHECK(h.captured_tx == "Alkaid\n", "UART sim_tx captured='%s'", h.captured_tx.c_str());

    // 6. THRE interrupt behavior
    h.uart_write(0x04, 0x02); // Enable ETBEI (THRE)
    h.step();
    CHECK(h.dut->uart_irq_o == 1, "UART THRE irq asserted");
    CHECK(h.uart_read(0x08) == 0xC2, "UART IIR == 0xC2 (THRE)");
    h.step();
    CHECK(h.dut->uart_irq_o == 0, "UART THRE irq cleared after IIR read");
    h.uart_write(0x00, 'X');
    h.step();
    h.step();
    CHECK(h.dut->uart_irq_o == 1 && h.uart_read(0x08) == 0xC2,
          "UART THRE re-asserts after TX drain");
    h.uart_write(0x04, 0x00); // Disable THRE

    // 7. RX injection + CTI (timeout) + RDA (trigger level=4)
    h.uart_write(0x08, 0x47); // FIFO enable, trigger=4 bytes, clear FIFOs
    h.uart_write(0x04, 0x01); // Enable ERBFI (RDA/CTI)
    h.uart_inject_rx('u');
    // Below trigger=4 -> initially no RDA, then CTI fires after RX_TIMEOUT_CYC=16
    for (int c = 0; c < 20; ++c) h.step();
    CHECK(h.dut->uart_irq_o == 1, "UART CTI irq asserted on partial RX");
    CHECK(h.uart_read(0x08) == 0xCC, "UART IIR == 0xCC (CTI)");
    CHECK(h.uart_read(0x00) == 'u', "UART RBR reads 'u'");
    h.step();
    CHECK(h.dut->uart_irq_o == 0, "UART irq cleared after draining RX");

    const char* rx_cmd = "ls\n!";
    for (int i = 0; i < 4; ++i) h.uart_inject_rx(static_cast<uint8_t>(rx_cmd[i]));
    h.step();
    CHECK(h.dut->uart_irq_o == 1, "UART RDA irq asserted at trigger=4");
    CHECK(h.uart_read(0x08) == 0xC4, "UART IIR == 0xC4 (RDA)");
    std::string rx_out;
    while (h.uart_read(0x14) & 0x01) {
        rx_out.push_back(static_cast<char>(h.uart_read(0x00)));
    }
    CHECK(rx_out == "ls\n!", "UART RX FIFO drained='%s'", rx_out.c_str());
    h.step();
    CHECK(h.dut->uart_irq_o == 0, "UART irq deasserted after empty RX");
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    auto* dut = new Vsoc_linux_unit_top;
    Harness h(dut);
    h.reset();

    test_plic(h);
    test_bootrom(h);
    test_uart(h);

    dut->final();
    delete dut;

    std::printf("========================================\n");
    std::printf("SOC LINUX UNIT TB: PASS=%d FAIL=%d\n", g_pass, g_fail);
    std::printf("========================================\n");
    return (g_fail == 0) ? 0 : 1;
}
