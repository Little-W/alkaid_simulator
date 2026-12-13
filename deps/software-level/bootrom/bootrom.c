#include <stdint.h>

#define REG32(addr) (*(volatile uint32_t *)(uintptr_t)(addr))

/* GPIO0 pin mux register: bits [30:22] = 1 muxes SPI onto gpio0[22:30] */
#define GPIO0_BASE      0x84006000u
#define GPIO0_IOFCFG    (GPIO0_BASE + 0x1Cu)
#define GPIO0_SPI_MASK  0x7FC00000u

/* APB SPI Master registers */
#define SPI_BASE        0x84001000u
#define SPI_STATUS      (SPI_BASE + 0x00u)
#define SPI_CLKDIV      (SPI_BASE + 0x04u)
#define SPI_SPICMD      (SPI_BASE + 0x08u)
#define SPI_SPIADR      (SPI_BASE + 0x0Cu)
#define SPI_SPILEN      (SPI_BASE + 0x10u)
#define SPI_SPIDUM      (SPI_BASE + 0x14u)
#define SPI_RXFIFO      (SPI_BASE + 0x20u)

/* Micron MT25Q / N25Q SPI / QPI NOR Flash commands (MSB-aligned in SPICMD) */
#define SPI_CMD_READ_111    0x03000000u  /* 0x03 Standard Read (1-1-1, 24-bit addr, 0 dummy) */
#define SPI_CMD_RDSR        0x05000000u  /* 0x05 Read Status Register (bit0 = WIP) */
#define SPI_CMD_ENTER_QPI   0x35000000u  /* 0x35 Micron Enter 4-4-4 Quad I/O Mode */
#define SPI_CMD_RESET_EN    0x66000000u  /* 0x66 Reset Enable */
#define SPI_CMD_RESET       0x99000000u  /* 0x99 Reset Memory */
#define SPI_CMD_FAST_RD_QPI 0xEB000000u  /* 0xEB Quad I/O Fast Read (4-4-4, 24-bit addr, 10 dummy) */
#define SPI_CMD_EXIT_QPI    0xF5000000u  /* 0xF5 Micron Reset (Exit) 4-4-4 Quad I/O Mode */

#define SPI_START_RD_CS0    0x0101u      /* csreg=1<<8 | spi_rd=1  (1-1-1 read) */
#define SPI_START_WR_CS0    0x0102u      /* csreg=1<<8 | spi_wr=1  (1-1-1 write/cmd) */
#define SPI_START_QRD_CS0   0x0104u      /* csreg=1<<8 | spi_qrd=1 (4-4-4 QPI read) */
#define SPI_START_QWR_CS0   0x0108u      /* csreg=1<<8 | spi_qwr=1 (4-4-4 QPI write/cmd) */
#define SPI_SWRST           0x0010u      /* spi_swrst */

/*
 * Enable Micron 4-4-4 QPI fast boot (0x35 -> 0xEB with 10 dummy cycles -> 0xF5)
 * by default. Override with -DBOOTROM_USE_QPI=0 for legacy 1-1-1 0x03 boot.
 */
#ifndef BOOTROM_USE_QPI
#define BOOTROM_USE_QPI 1
#endif

/* Micron MT25Q / N25Q factory default dummy cycles for 0xEB Quad I/O Fast Read */
#ifndef BOOTROM_QPI_DUMMY_CYCLES
#define BOOTROM_QPI_DUMMY_CYCLES 10u
#endif

/*
 * Configurable Flash image base offset.
 * Default 0x000000u for simulation; override at compile time (e.g., 0x00600000u
 * on FPGA boards where the lower 6 MB stores the bitstream).
 */
#ifndef BOOTROM_FLASH_BASE_ADDR
#define BOOTROM_FLASH_BASE_ADDR 0x000000u
#endif

/*
 * CLKDIV = 2 => SCK half-period = 3 HCLK cycles (SCK = HCLK / 6).
 * apb_gpio synchronizes gpio0_in_i through a 2-FF synchronizer (r_gpio_sync0 ->
 * r_gpio_sync1) before feeding spi_sdi[3:0], so a 3-cycle half-period ensures
 * IO[3:0] driven on negedge SCK settles before spi_master_rx samples on spi_rise.
 */
#define SPI_BOOT_CLKDIV     2u

/* ALKB Flash image magic: 'A','L','K','B' -> 0x414C4B42 */
#define ALKB_MAGIC          0x414C4B42u
#define SPI_CHUNK_WORDS     8u           /* 32 bytes per transfer (RXFIFO depth = 10) */

static inline uint32_t bswap32(uint32_t x) {
    return ((x & 0x000000FFu) << 24) |
           ((x & 0x0000FF00u) << 8)  |
           ((x & 0x00FF0000u) >> 8)  |
           ((x & 0xFF000000u) >> 24);
}

static void spi_wait_idle(void) {
    while ((REG32(SPI_STATUS) & 0x1u) == 0u) {
    }
}

/* Send a 1-byte command with no address and no data (start_cmd = WR_CS0 or QWR_CS0) */
static void spi_send_cmd_only(uint32_t cmd_msb, uint32_t start_cmd) {
    spi_wait_idle();
    REG32(SPI_SPICMD) = cmd_msb;
    REG32(SPI_SPIADR) = 0u;
    REG32(SPI_SPILEN) = 8u; /* cmd_len=8, addr_len=0, data_len=0 */
    REG32(SPI_STATUS) = start_cmd;
    spi_wait_idle();
}

/* Read 8-bit Flash Status Register via 1-1-1 0x05 (WIP = bit 0) */
static uint8_t spi_read_status(void) {
    spi_wait_idle();
    REG32(SPI_SPICMD) = SPI_CMD_RDSR;
    REG32(SPI_SPIADR) = 0u;
    REG32(SPI_SPILEN) = (8u << 16) | 8u; /* data_len=8, addr_len=0, cmd_len=8 */
    REG32(SPI_SPIDUM) = 0u;
    REG32(SPI_STATUS) = SPI_START_RD_CS0;

    while (((REG32(SPI_STATUS) >> 16) & 0x1Fu) == 0u) {
    }
    uint8_t sr = (uint8_t)(REG32(SPI_RXFIFO) & 0xFFu);
    spi_wait_idle();
    return sr;
}

static void spi_wait_flash_ready(void) {
    while ((spi_read_status() & 0x01u) != 0u) {
    }
}

/* Read nwords (1..SPI_CHUNK_WORDS) from Flash at (BOOTROM_FLASH_BASE_ADDR + flash_off) */
static void spi_read_words(uint32_t flash_off, uint32_t *dst_words, uint32_t nwords) {
    uint32_t flash_addr = (BOOTROM_FLASH_BASE_ADDR + flash_off) & 0x00FFFFFFu;
    uint32_t nbits = nwords << 5; /* nwords * 32 bits */

    spi_wait_idle();
#if BOOTROM_USE_QPI
    REG32(SPI_SPICMD) = SPI_CMD_FAST_RD_QPI;
    REG32(SPI_SPIADR) = flash_addr << 8;
    REG32(SPI_SPILEN) = (nbits << 16) | (24u << 8) | 8u;
    REG32(SPI_SPIDUM) = BOOTROM_QPI_DUMMY_CYCLES;
    REG32(SPI_STATUS) = SPI_START_QRD_CS0;
#else
    REG32(SPI_SPICMD) = SPI_CMD_READ_111;
    REG32(SPI_SPIADR) = flash_addr << 8;
    REG32(SPI_SPILEN) = (nbits << 16) | (24u << 8) | 8u;
    REG32(SPI_SPIDUM) = 0u;
    REG32(SPI_STATUS) = SPI_START_RD_CS0;
#endif

    for (uint32_t i = 0u; i < nwords; ++i) {
        while (((REG32(SPI_STATUS) >> 16) & 0x1Fu) == 0u) {
        }
        dst_words[i] = bswap32(REG32(SPI_RXFIFO));
    }
    spi_wait_idle();
}

static void spi_read_to_mem(uint32_t flash_off, uint32_t dst_addr, uint32_t size) {
    uint32_t buf[SPI_CHUNK_WORDS];

    while (size > 0u) {
        uint32_t chunk = (size > (SPI_CHUNK_WORDS * 4u)) ? (SPI_CHUNK_WORDS * 4u) : size;
        uint32_t nwords = (chunk + 3u) >> 2;

        spi_read_words(flash_off, buf, nwords);

        if ((dst_addr & 3u) == 0u) {
            volatile uint32_t *dst32 = (volatile uint32_t *)(uintptr_t)dst_addr;
            uint32_t full_words = chunk >> 2;
            for (uint32_t i = 0u; i < full_words; ++i) {
                dst32[i] = buf[i];
            }
            uint32_t rem = chunk & 3u;
            if (rem != 0u) {
                volatile uint8_t *dst8 = (volatile uint8_t *)(uintptr_t)(dst_addr + (full_words << 2));
                uint32_t tail = buf[full_words];
                for (uint32_t b = 0u; b < rem; ++b) {
                    dst8[b] = (uint8_t)(tail >> (b << 3));
                }
            }
        } else {
            volatile uint8_t *dst8 = (volatile uint8_t *)(uintptr_t)dst_addr;
            for (uint32_t b = 0u; b < chunk; ++b) {
                dst8[b] = (uint8_t)(buf[b >> 2] >> ((b & 3u) << 3));
            }
        }

        flash_off += chunk;
        dst_addr  += chunk;
        size      -= chunk;
    }
}

void bootrom_main(void) {
    uint32_t hdr[8];
    uint32_t desc[4];

    /* 1. Enable SPI pin mux on GPIO0[22:30] and configure SPI controller */
    REG32(GPIO0_IOFCFG) = GPIO0_SPI_MASK;
    REG32(SPI_STATUS)   = SPI_SWRST;
    REG32(SPI_CLKDIV)   = SPI_BOOT_CLKDIV;
    REG32(SPI_SPIDUM)   = 0u;

    /*
     * 2. Reset Micron SPI NOR Flash cleanly regardless of prior mode:
     *    issue 0x66->0x99 in 4-4-4 QPI first (recovers if left in QPI across warm reset),
     *    then issue 0x66->0x99 in 1-1-1 Extended SPI and poll WIP ready (0x05).
     */
    spi_send_cmd_only(SPI_CMD_RESET_EN, SPI_START_QWR_CS0);
    spi_send_cmd_only(SPI_CMD_RESET,    SPI_START_QWR_CS0);
    spi_send_cmd_only(SPI_CMD_RESET_EN, SPI_START_WR_CS0);
    spi_send_cmd_only(SPI_CMD_RESET,    SPI_START_WR_CS0);
    spi_wait_flash_ready();

#if BOOTROM_USE_QPI
    /* 3. Switch Micron Flash to 4-4-4 QPI mode (0x35) for 4x faster cold-boot loading */
    spi_send_cmd_only(SPI_CMD_ENTER_QPI, SPI_START_WR_CS0);
#endif

    /* 4. Read 32-byte ALKB header at Flash base offset */
    spi_read_words(0x0u, hdr, 8u);

    uint32_t magic     = hdr[0];
    uint32_t entry_pc  = hdr[2];
    uint32_t seg_count = hdr[3];

    /* 5. Verify magic */
    if (magic != ALKB_MAGIC) {
        for (;;) {
        }
    }

    /* 6. Load each segment described at offset 0x20 + 16*i */
    for (uint32_t i = 0u; i < seg_count; ++i) {
        spi_read_words(0x20u + (i << 4), desc, 4u);
        uint32_t flash_off = desc[0];
        uint32_t dst_addr  = desc[1];
        uint32_t load_size = desc[2];
        if (load_size != 0u) {
            spi_read_to_mem(flash_off, dst_addr, load_size);
        }
    }

#if BOOTROM_USE_QPI
    /* 7. Exit 4-4-4 QPI mode (0xF5) so user drivers find Flash in standard 1-1-1 mode */
    spi_send_cmd_only(SPI_CMD_EXIT_QPI, SPI_START_QWR_CS0);
    REG32(SPI_SPIDUM) = 0u;
#endif

    /* 8. Synchronize instruction & data streams, then jump to entry_pc */
    __asm__ volatile ("fence" ::: "memory");
    __asm__ volatile ("fence.i" ::: "memory");

    void (*entry_fn)(void) = (void (*)(void))(uintptr_t)entry_pc;
    entry_fn();

    for (;;) {
    }
}
