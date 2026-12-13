#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <vector>
#include "Vtb_jtag_dm.h"
#include "verilated.h"

// DMI 寄存器地址
static constexpr uint8_t DM_DATA0      = 0x04;
static constexpr uint8_t DM_DMCONTROL  = 0x10;
static constexpr uint8_t DM_DMSTATUS   = 0x11;
static constexpr uint8_t DM_HARTINFO   = 0x12;
static constexpr uint8_t DM_ABSTRACTCS = 0x16;
static constexpr uint8_t DM_COMMAND    = 0x17;
static constexpr uint8_t DM_PROGBUF0   = 0x20;
static constexpr uint8_t DM_PROGBUF1   = 0x21;
static constexpr uint8_t DM_PROGBUF2   = 0x22;
static constexpr uint8_t DM_PROGBUF3   = 0x23;
static constexpr uint8_t DM_SBCS       = 0x38;
static constexpr uint8_t DM_SBADDRESS0 = 0x39;
static constexpr uint8_t DM_SBDATA0    = 0x3C;

// JTAG IR 编码
static constexpr uint8_t IR_IDCODE     = 0x01;
static constexpr uint8_t IR_DTMCS      = 0x10;
static constexpr uint8_t IR_DMI        = 0x11;

// BootROM 尾部下载入口与 DTCM 邮箱地址
static constexpr uint32_t BOOTROM_DL_ENTRY = 0x00010F80u;
static constexpr uint32_t DL_MBOX_BASE     = 0x09003F00u;
static constexpr uint32_t DL_MBOX_MAGIC    = 0x444C4D42u;
static constexpr uint32_t TOHOST_ADDR      = 0x80004080u;

class JtagHost {
public:
    explicit JtagHost(Vtb_jtag_dm *dut) : dut_(dut), cycles_(0) {}

    void step_sys(int n = 1) {
        for (int i = 0; i < n; ++i) {
            dut_->clk = 0;
            dut_->eval();
            dut_->clk = 1;
            dut_->eval();
            ++cycles_;
        }
    }

    uint64_t cycles() const { return cycles_; }

    // 1 个 JTAG TCK 周期（8 个系统时钟周期，满足过采样建立保持要求）
    uint8_t jtag_tick(uint8_t tms, uint8_t tdi) {
        dut_->jtag_tms_i = tms & 1u;
        dut_->jtag_tdi_i = tdi & 1u;
        dut_->jtag_tck_i = 0;
        step_sys(4);
        uint8_t tdo = dut_->jtag_tdo_o & 1u;
        dut_->jtag_tck_i = 1;
        step_sys(4);
        return tdo;
    }

    void reset_tap() {
        dut_->jtag_trst_n_i = 1;
        for (int i = 0; i < 6; ++i) jtag_tick(1, 0);
        jtag_tick(0, 0); // Run-Test/Idle
        cur_ir_ = IR_IDCODE;
    }

    void write_ir(uint8_t ir) {
        if (cur_ir_ == ir) return;
        jtag_tick(1, 0); // Select-DR-Scan
        jtag_tick(1, 0); // Select-IR-Scan
        jtag_tick(0, 0); // Capture-IR
        jtag_tick(0, 0); // Shift-IR
        for (int i = 0; i < 5; ++i) {
            uint8_t bit = (ir >> i) & 1u;
            jtag_tick(i == 4 ? 1 : 0, bit); // 最后一位跳 Exit1-IR
        }
        jtag_tick(1, 0); // Update-IR
        jtag_tick(0, 0); // Run-Test/Idle
        cur_ir_ = ir;
    }

    uint64_t scan_dr(int width, uint64_t wdata) {
        jtag_tick(1, 0); // Select-DR-Scan
        jtag_tick(0, 0); // Capture-DR
        jtag_tick(0, 0); // Shift-DR
        uint64_t rdata = 0;
        for (int i = 0; i < width; ++i) {
            uint8_t tdi = (wdata >> i) & 1u;
            uint8_t tdo = jtag_tick(i == (width - 1) ? 1 : 0, tdi);
            rdata |= (uint64_t(tdo) << i);
        }
        jtag_tick(1, 0); // Update-DR
        jtag_tick(0, 0); // Run-Test/Idle
        // 留出 2 个空闲周期让 DMI 事务完成
        step_sys(4);
        return rdata;
    }

    uint32_t read_idcode() {
        write_ir(IR_IDCODE);
        return static_cast<uint32_t>(scan_dr(32, 0));
    }

    uint32_t read_dtmcs() {
        write_ir(IR_DTMCS);
        return static_cast<uint32_t>(scan_dr(32, 0));
    }

    void dmi_write(uint8_t addr, uint32_t data) {
        write_ir(IR_DMI);
        uint64_t req = (uint64_t(addr & 0x7Fu) << 34) | (uint64_t(data) << 2) | 2ULL;
        scan_dr(41, req);
        // 读回检查 op == 0
        uint64_t rsp = scan_dr(41, 0);
        if ((rsp & 3ULL) != 0ULL) {
            std::fprintf(stderr, "ERROR: dmi_write(0x%02x, 0x%08x) op=%llu\n",
                         addr, data, static_cast<unsigned long long>(rsp & 3ULL));
            std::exit(1);
        }
    }

    uint32_t dmi_read(uint8_t addr) {
        write_ir(IR_DMI);
        uint64_t req = (uint64_t(addr & 0x7Fu) << 34) | 1ULL;
        scan_dr(41, req);
        uint64_t rsp = scan_dr(41, 0);
        if ((rsp & 3ULL) != 0ULL) {
            std::fprintf(stderr, "ERROR: dmi_read(0x%02x) op=%llu\n",
                         addr, static_cast<unsigned long long>(rsp & 3ULL));
            std::exit(1);
        }
        return static_cast<uint32_t>((rsp >> 2) & 0xFFFFFFFFULL);
    }

    void dm_halt() {
        dmi_write(DM_DMCONTROL, (1u << 31) | 1u); // haltreq=1, dmactive=1
        for (int i = 0; i < 200; ++i) {
            uint32_t st = dmi_read(DM_DMSTATUS);
            if ((st & (1u << 9)) != 0u) {
                dmi_write(DM_DMCONTROL, 1u); // 清除 haltreq，保持 dmactive=1
                return;
            }
            step_sys(20);
        }
        std::fprintf(stderr, "ERROR: timeout waiting for core halt\n");
        std::exit(1);
    }

    void dm_resume() {
        dmi_write(DM_DMCONTROL, (1u << 30) | 1u); // resumereq=1, dmactive=1
        for (int i = 0; i < 200; ++i) {
            uint32_t st = dmi_read(DM_DMSTATUS);
            if ((st & (1u << 17)) != 0u) {
                dmi_write(DM_DMCONTROL, 1u);
                return;
            }
            step_sys(10);
        }
        std::fprintf(stderr, "ERROR: timeout waiting for core resumeack\n");
        std::exit(1);
    }

    void dm_wait_halted(int max_polls = 4000, int sys_step = 200) {
        for (int i = 0; i < max_polls; ++i) {
            uint32_t st = dmi_read(DM_DMSTATUS);
            if ((st & (1u << 9)) != 0u) return;
            step_sys(sys_step);
        }
        std::fprintf(stderr, "ERROR: timeout waiting for core to hit ebreak/step halt\n");
        std::exit(1);
    }

    void dm_wait_abstract() {
        for (int i = 0; i < 200; ++i) {
            uint32_t acs = dmi_read(DM_ABSTRACTCS);
            if ((acs & (1u << 12)) == 0u) {
                uint32_t err = (acs >> 8) & 7u;
                if (err != 0u) {
                    std::fprintf(stderr, "ERROR: abstract cmderr=%u\n", err);
                    std::exit(1);
                }
                return;
            }
            step_sys(10);
        }
        std::fprintf(stderr, "ERROR: abstract command timeout\n");
        std::exit(1);
    }

    uint32_t dm_read_reg(uint16_t regno) {
        uint32_t cmd = (2u << 20) | (1u << 17) | (0u << 16) | regno;
        dmi_write(DM_COMMAND, cmd);
        dm_wait_abstract();
        return dmi_read(DM_DATA0);
    }

    void dm_write_reg(uint16_t regno, uint32_t val) {
        dmi_write(DM_DATA0, val);
        uint32_t cmd = (2u << 20) | (1u << 17) | (1u << 16) | regno;
        dmi_write(DM_COMMAND, cmd);
        dm_wait_abstract();
    }

    void dm_exec_progbuf(uint32_t i0, uint32_t i1, uint32_t i2, uint32_t i3) {
        dmi_write(DM_PROGBUF0, i0);
        dmi_write(DM_PROGBUF1, i1);
        dmi_write(DM_PROGBUF2, i2);
        dmi_write(DM_PROGBUF3, i3);
        uint32_t cmd = (2u << 20) | (1u << 18); // postexec=1, transfer=0
        dmi_write(DM_COMMAND, cmd);
        dm_wait_abstract();
    }

    void dm_wait_sba() {
        for (int i = 0; i < 200; ++i) {
            uint32_t sbcs = dmi_read(DM_SBCS);
            if ((sbcs & (1u << 21)) == 0u) {
                if (((sbcs >> 12) & 7u) != 0u || (sbcs & (1u << 22))) {
                    std::fprintf(stderr, "ERROR: SBA error sbcs=0x%08x\n", sbcs);
                    std::exit(1);
                }
                return;
            }
            step_sys(8);
        }
        std::fprintf(stderr, "ERROR: SBA timeout\n");
        std::exit(1);
    }

    void sba_write(uint32_t addr, uint32_t val, uint32_t access_size = 2) {
        // sbaccess=access_size, sbreadonaddr=0, sbautoincrement=0, sbreadondata=0
        dmi_write(DM_SBCS, (access_size << 17));
        dmi_write(DM_SBADDRESS0, addr);
        dmi_write(DM_SBDATA0, val);
        dm_wait_sba();
    }

    uint32_t sba_read(uint32_t addr, uint32_t access_size = 2) {
        // sbaccess=access_size, sbreadonaddr=1
        dmi_write(DM_SBCS, (1u << 20) | (access_size << 17));
        dmi_write(DM_SBADDRESS0, addr);
        dm_wait_sba();
        return dmi_read(DM_SBDATA0);
    }

    void sba_write_burst32(uint32_t base_addr, const std::vector<uint32_t> &words) {
        // sbaccess=2(32-bit), sbautoincrement=1
        dmi_write(DM_SBCS, (2u << 17) | (1u << 16));
        dmi_write(DM_SBADDRESS0, base_addr);
        for (uint32_t w : words) {
            dmi_write(DM_SBDATA0, w);
            dm_wait_sba();
        }
    }

    void run_dl_cmd(uint32_t cmd, uint32_t flash_addr, uint32_t mem_addr, uint32_t length,
                    uint32_t *out_status, uint32_t *out_result) {
        sba_write(DL_MBOX_BASE + 0x00, DL_MBOX_MAGIC);
        sba_write(DL_MBOX_BASE + 0x04, cmd);
        sba_write(DL_MBOX_BASE + 0x08, flash_addr);
        sba_write(DL_MBOX_BASE + 0x0C, mem_addr);
        sba_write(DL_MBOX_BASE + 0x10, length);
        sba_write(DL_MBOX_BASE + 0x14, 0u);
        sba_write(DL_MBOX_BASE + 0x18, 0u);

        dm_write_reg(0x07B1, BOOTROM_DL_ENTRY); // dpc = 0x0001_0F80
        // 确保 dcsr.ebreakm=1, step=0
        uint32_t dcsr = dm_read_reg(0x07B0);
        dcsr = (dcsr | (1u << 15)) & ~(1u << 2);
        dm_write_reg(0x07B0, dcsr);

        dm_resume();
        dm_wait_halted(8000, 300);

        *out_status = sba_read(DL_MBOX_BASE + 0x14);
        *out_result = sba_read(DL_MBOX_BASE + 0x18);
    }

private:
    Vtb_jtag_dm *dut_;
    uint64_t cycles_;
    uint8_t cur_ir_ = 0xFF;
};

static void check(bool cond, const char *msg) {
    if (!cond) {
        std::fprintf(stderr, "FAIL: %s\n", msg);
        std::exit(1);
    }
    std::printf("PASS: %s\n", msg);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);

    const char *flash_bin_path = "/tmp/alkaid_tcm_build/p4_app/flash_image.bin";
    for (int i = 1; i < argc; ++i) {
        if (std::strncmp(argv[i], "+dl_bin=", 8) == 0) {
            flash_bin_path = argv[i] + 8;
        }
    }

    auto *dut = new Vtb_jtag_dm;
    dut->clk           = 0;
    dut->rst_n         = 0;
    dut->jtag_tck_i    = 0;
    dut->jtag_tms_i    = 1;
    dut->jtag_tdi_i    = 0;
    dut->jtag_trst_n_i = 0;

    JtagHost jtag(dut);
    jtag.step_sys(20);
    dut->rst_n         = 1;
    dut->jtag_trst_n_i = 1;
    jtag.step_sys(200);

    // =========================================================================
    // Test 1: JTAG TAP IDCODE / DTMCS / DMSTATUS
    // =========================================================================
    jtag.reset_tap();
    uint32_t idcode = jtag.read_idcode();
    std::printf("[T1] IDCODE = 0x%08x\n", idcode);
    check(idcode == 0x1E200A6Du, "JTAG IDCODE == 0x1E200A6D");

    uint32_t dtmcs = jtag.read_dtmcs();
    std::printf("[T1] DTMCS  = 0x%08x\n", dtmcs);
    check((dtmcs & 0xFu) == 1u && ((dtmcs >> 4) & 0x3Fu) == 7u, "DTMCS version=1, abits=7");

    jtag.dmi_write(DM_DMCONTROL, 1u); // dmactive=1
    uint32_t dmstatus = jtag.dmi_read(DM_DMSTATUS);
    std::printf("[T1] DMSTATUS = 0x%08x\n", dmstatus);
    check((dmstatus & 0xFu) == 2u && ((dmstatus >> 7) & 1u) == 1u && ((dmstatus >> 22) & 1u) == 1u,
          "DMSTATUS version=2(v0.13), authenticated=1, impebreak=1");

    // =========================================================================
    // Test 2: Halt & Abstract Command (GPR + CSR R/W)
    // =========================================================================
    jtag.dm_halt();
    uint32_t dpc_init = jtag.dm_read_reg(0x07B1);
    std::printf("[T2] Core halted at dpc=0x%08x\n", dpc_init);
    check((dpc_init & 0xFFFFF000u) == 0x00010000u, "Core halted inside BootROM (0x0001_0xxx)");

    jtag.dm_write_reg(0x1005, 0x12345678u);
    jtag.dm_write_reg(0x100A, 0xA5A55A5Au);
    check(jtag.dm_read_reg(0x1005) == 0x12345678u && jtag.dm_read_reg(0x100A) == 0xA5A55A5Au,
          "Abstract GPR x5/x10 write & readback");

    jtag.dm_write_reg(0x0340, 0xDEAD0001u); // mscratch
    jtag.dm_write_reg(0x07B2, 0xBEEF0002u); // dscratch0
    check(jtag.dm_read_reg(0x0340) == 0xDEAD0001u && jtag.dm_read_reg(0x07B2) == 0xBEEF0002u,
          "Abstract CSR mscratch(0x340) & dscratch0(0x7B2) write & readback");

    // =========================================================================
    // Test 3: System Bus Access (SBA) Master R/W across SRAM / DTCM / ITCM / BootROM
    // =========================================================================
    jtag.sba_write(0x80002000u, 0x11223344u, 2);
    jtag.sba_write(0x09001000u, 0x55667788u, 2);
    jtag.sba_write(0x08001000u, 0x99AABBCCu, 2);
    check(jtag.sba_read(0x80002000u, 2) == 0x11223344u &&
          jtag.sba_read(0x09001000u, 2) == 0x55667788u &&
          jtag.sba_read(0x08001000u, 2) == 0x99AABBCCu,
          "SBA 32-bit R/W to SRAM, DTCM, and ITCM");

    // 8-bit & 16-bit narrow SBA accesses
    jtag.sba_write(0x80002001u, 0xEEu, 0);
    jtag.sba_write(0x80002002u, 0xDDCCu, 1);
    check(jtag.sba_read(0x80002000u, 2) == 0xDDCCEE44u &&
          jtag.sba_read(0x80002001u, 0) == 0xEEu &&
          jtag.sba_read(0x80002002u, 1) == 0xDDCCu,
          "SBA 8-bit & 16-bit narrow R/W");

    uint32_t rom_word0 = jtag.sba_read(0x00010000u, 2);
    check(rom_word0 != 0u && rom_word0 != 0xFFFFFFFFu, "SBA read BootROM[0x00010000]");

    // =========================================================================
    // Test 4: Program Buffer (progbuf0..3 + postexec)
    // =========================================================================
    jtag.dm_write_reg(0x1005, 0x80002100u); // x5 = 0x80002100
    jtag.dm_write_reg(0x1006, 0xCAFEBABEu); // x6 = 0xCAFEBABE
    // progbuf0: addi x6, x6, 1      (0x00130313)
    // progbuf1: sw   x6, 0(x5)      (0x0062a023)
    // progbuf2: ebreak              (0x00100073)
    jtag.dm_exec_progbuf(0x00130313u, 0x0062a023u, 0x00100073u, 0x00000013u);
    uint32_t x6_after = jtag.dm_read_reg(0x1006);
    uint32_t mem_after = jtag.sba_read(0x80002100u, 2);
    std::printf("[T4] Progbuf x6=0x%08x, MEM[0x80002100]=0x%08x\n", x6_after, mem_after);
    check(x6_after == 0xCAFEBABFu && mem_after == 0xCAFEBABFu,
          "Program Buffer execution (addi + sw + ebreak)");

    // =========================================================================
    // Test 5: Single-Step (dcsr.step=1)
    // =========================================================================
    // 在 ITCM 0x0800_0100 写入 3 条指令：addi x7,x0,10; addi x7,x7,20; addi x7,x7,30
    jtag.sba_write(0x08000100u, 0x00a00393u); // addi x7, x0, 10
    jtag.sba_write(0x08000104u, 0x01438393u); // addi x7, x7, 20
    jtag.sba_write(0x08000108u, 0x01e38393u); // addi x7, x7, 30
    jtag.dm_write_reg(0x1007, 0u);
    jtag.dm_write_reg(0x07B1, 0x08000100u);
    uint32_t dcsr_step = jtag.dm_read_reg(0x07B0) | (1u << 2);
    jtag.dm_write_reg(0x07B0, dcsr_step);

    const uint32_t exp_x7[3]  = {10u, 30u, 60u};
    const uint32_t exp_dpc[3] = {0x08000104u, 0x08000108u, 0x0800010Cu};
    for (int s = 0; s < 3; ++s) {
        jtag.dm_resume();
        jtag.dm_wait_halted(200, 10);
        uint32_t got_x7  = jtag.dm_read_reg(0x1007);
        uint32_t got_dpc = jtag.dm_read_reg(0x07B1);
        uint32_t cause   = (jtag.dm_read_reg(0x07B0) >> 6) & 7u;
        std::printf("[T5] Step %d: dpc=0x%08x x7=%u cause=%u\n", s + 1, got_dpc, got_x7, cause);
        check(got_x7 == exp_x7[s] && got_dpc == exp_dpc[s] && cause == 4u,
              "Single-step dpc/x7/cause==4");
    }
    // 关闭 step
    jtag.dm_write_reg(0x07B0, dcsr_step & ~(1u << 2));

    // =========================================================================
    // Test 6: End-to-End JTAG-to-Flash Download via BootROM Tail (0x0001_0F80)
    //         + Micron MT25Q 4-4-4 QPI Cold Boot
    // =========================================================================
    std::ifstream ifs(flash_bin_path, std::ios::binary);
    check(ifs.good(), "Open ALKB flash_image.bin");
    std::vector<uint8_t> img((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    uint32_t img_len = static_cast<uint32_t>(img.size());
    std::printf("[T6] Loaded %s (%u bytes)\n", flash_bin_path, img_len);

    // 将镜像按 32-bit 字通过 SBA burst 写入 SRAM 暂存区 0x8000_1000
    std::vector<uint32_t> img_words((img_len + 3u) / 4u, 0xFFFFFFFFu);
    std::memcpy(img_words.data(), img.data(), img_len);
    jtag.sba_write_burst32(0x80001000u, img_words);
    check(jtag.sba_read(0x80001000u) == 0x414C4B42u, "SBA burst uploaded ALKB magic to SRAM");

    uint32_t st = 0, res = 0;

    // 6a. Read Micron JEDEC ID (0x9F -> 0x0020BA18)
    jtag.run_dl_cmd(4u, 0u, 0u, 0u, &st, &res);
    std::printf("[T6a] READ_JEDEC: status=%u result=0x%08x\n", st, res);
    check(st == 2u && res == 0x0020BA18u, "BootROM download mode READ_JEDEC == 0x0020BA18 (Micron MT25QL128ABA)");

    // 6b. Erase 4KB Subsector at 0x000000
    jtag.run_dl_cmd(1u, 0x000000u, 0u, 4096u, &st, &res);
    std::printf("[T6b] ERASE_4K: status=%u result=%u\n", st, res);
    check(st == 2u && res == 4096u, "BootROM download mode ERASE_4K (0x20)");

    // 6c. Program ALKB image from SRAM 0x8000_1000 to Flash 0x000000
    jtag.run_dl_cmd(2u, 0x000000u, 0x80001000u, img_len, &st, &res);
    std::printf("[T6c] PROGRAM: status=%u result=%u\n", st, res);
    check(st == 2u && res == img_len, "BootROM download mode PROGRAM (0x02)");

    // 6d. Verify Flash contents against SRAM 0x8000_1000
    jtag.run_dl_cmd(3u, 0x000000u, 0x80001000u, img_len, &st, &res);
    std::printf("[T6d] VERIFY: status=%u result=%u\n", st, res);
    check(st == 2u && res == img_len, "BootROM download mode VERIFY (0x03) bit-exact match");

    // 6e. 清零 SRAM 暂存区和 tohost，触发 ndmreset 让 SoC 从刚刚烧录的 Micron Flash 冷启动！
    jtag.sba_write(0x80001000u, 0u);
    jtag.sba_write(TOHOST_ADDR, 0u);
    uint64_t boot_start_cyc = jtag.cycles();
    jtag.dmi_write(DM_DMCONTROL, (1u << 1) | 1u); // ndmreset=1, dmactive=1
    jtag.step_sys(30);
    jtag.dmi_write(DM_DMCONTROL, 1u);             // ndmreset=0, dmactive=1 -> SoC 冷启动！

    // 轮询 tohost (0x8000_4080) 直到程序从 Micron Flash 4-4-4 QPI 冷启动并执行通过
    bool boot_ok = false;
    uint32_t tohost_val = 0;
    for (int poll = 0; poll < 400; ++poll) {
        jtag.step_sys(500);
        tohost_val = jtag.sba_read(TOHOST_ADDR);
        if (tohost_val != 0u) {
            boot_ok = (tohost_val == 1u);
            break;
        }
    }
    uint64_t boot_cycles = jtag.cycles() - boot_start_cyc;
    std::printf("[T6e] Cold boot from JTAG-programmed Flash: tohost=0x%08x (~%llu cycles)\n",
                tohost_val, static_cast<unsigned long long>(boot_cycles));
    check(boot_ok, "Cold boot from JTAG-programmed Micron Flash -> tohost == 1");

    std::printf("JTAG_DM_AND_FLASH_DOWNLOAD_ALL_PASS\n");
    delete dut;
    return 0;
}
