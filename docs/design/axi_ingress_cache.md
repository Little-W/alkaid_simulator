# AXI ingress ping-pong and Dcache

`axi_interconnect` owns the optional transport/cache boundaries for the two
core AXI-Lite masters.  They are disabled by default, so the P3/P4/P5 default
profiles retain their existing direct M0/M1 behavior.

```text
M0 IFU -> optional read ping-pong ----------------------> interconnect fabric
M1 LSU -> optional Dcache -> optional full ping-pong --> interconnect fabric
```

The ping-pong implementation is a two-entry elastic stage per enabled level.
It buffers each AXI-Lite channel independently: M0 buffers AR/R; M1 buffers
AW/W/B/AR/R.  In particular, M1 does not assume that AW and W arrive in the
same cycle.

| Parameter | Default | Meaning |
| --- | ---: | --- |
| `M0_AXI_PINGPONG_STAGES` | 0 | M0 two-entry stages; valid values are 0, 1, 2. |
| `M1_AXI_PINGPONG_STAGES` | 0 | M1 two-entry stages; valid values are 0, 1, 2. |
| `ENABLE_DCACHE` | 0 | Enables the external M1 Dcache only. |
| `DCACHE_ENTRIES` | 64 | Direct-mapped Dcache entries; power of two, 2 to 1024. |

`ENABLE_DCACHE` is intentionally unrelated to `ENABLE_LSU_HOT_CACHE`.
The latter remains the existing core-local L0/hot-cache mechanism, while the
new Dcache is an interconnect-side, DTCM-only, AXI-Lite interposer.

When enabled, the Dcache is write-through and direct mapped.  It registers hit
responses, permits one read and one ordered AXI-Lite write at a time, and
serializes cache reads with writes so a miss fill cannot race a same-address
store.  It caches only the interconnect's
resolved DMEM/DTCM address window; IMEM, MMIO, CLINT, PLIC and debug accesses
remain uncached AXI-Lite traffic.  Partial stores update an existing matching
line after a successful B response; a partial-store miss invalidates rather
than allocating unknown bytes.

The cache assumes all DMEM writes flow through M1.  A future DMA/debug master
that writes DMEM must either use a cache-invalidate hook or keep this cache
disabled.

M1 ping-pong or Dcache makes DTCM read return time elastic.  In either case
`alkaid_soc_top` disables the core's fixed one-cycle DTCM load-lookahead token,
so dependent instructions wait for the regular LSU completion path.  This is
a functional safety rule, not a timing constraint.

Example functional smoke configuration:

```sh
make coremark DUMPWAVE=0 XLEN=32 PIPELINE_STAGES=5 \
  M0_AXI_PINGPONG_STAGES=1 M1_AXI_PINGPONG_STAGES=1 \
  ENABLE_DCACHE=1 DCACHE_ENTRIES=64 \
  RT_NANO_AUTORUN_COREMARK=1
```

Any timing decision still requires an OOC/full-routed implementation using the
actual selected parameters; the cache and ping-pong switches are not enabled
by any pipeline profile automatically.

## Vivado IP migration

Projects packaged from the retired P6 RTL can still contain
`BUS_PIPE_STAGES`, `ENABLE_ICACHE`, and `ICACHE_ENTRIES` metadata.  These
parameters no longer exist in `alkaid_soc_top`; leaving them behind makes
Vivado regenerate a wrapper with invalid parameter overrides after source
sync.  `vivado_alkaid_soc_sync_ip.tcl` explicitly removes only those retired
P6 fields, then registers the M0/M1 ping-pong and Dcache parameters.  Existing
`ENABLE_DCACHE` and `DCACHE_ENTRIES` fields are retained and updated to the
new M1-ingress Dcache semantics.
