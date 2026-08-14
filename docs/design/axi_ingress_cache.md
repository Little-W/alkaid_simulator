# AXI ingress ping-pong, Icache and Dcache

`axi_interconnect` owns the optional transport/cache boundaries for the two
core AXI-Lite masters.  They are disabled by default, so the P3/P4/P5 default
profiles retain their existing direct M0/M1 behavior.

```text
M0 IFU -> optional read-only Icache -> optional read ping-pong --> fabric
M1 LSU -> optional write-through Dcache -> optional full ping-pong --> fabric
```

The ping-pong implementation is a two-entry elastic stage per enabled level.
By default it registers only forward requests: M0 buffers AR, while M1
buffers AW/W/AR. B and R remain direct (`RESPONSE_STAGES=0`), avoiding an
extra response cycle and a response-READY feedback dependency. M1 still does
not assume that AW and W arrive in the same cycle.

| Parameter | Default | Meaning |
| --- | ---: | --- |
| `M0_AXI_PINGPONG_STAGES` | 0 | M0 two-entry stages; valid values are 0, 1, 2. |
| `M1_AXI_PINGPONG_STAGES` | 0 | M1 two-entry stages; valid values are 0, 1, 2. |
| `ENABLE_ICACHE` | 0 | Enables the read-only external M0 Icache. |
| `ICACHE_ENTRIES` | 64 | Direct-mapped Icache entries; power of two, 2 to 1024. |
| `ENABLE_DCACHE` | 0 | Enables the external M1 Dcache only. |
| `DCACHE_ENTRIES` | 64 | Direct-mapped Dcache entries; power of two, 2 to 1024. |

The four feature controls are intentionally orthogonal: a non-zero
`M0_AXI_PINGPONG_STAGES` enables only the IFU/M0 ingress buffer; a non-zero
`M1_AXI_PINGPONG_STAGES` enables only the LSU/M1 ingress buffer;
`ENABLE_ICACHE` and `ENABLE_DCACHE` select the two caches independently.  A
stage value of `1` is the single two-entry buffer inherited from the older P6
ingress design; `0` is a pure bypass.  No pipeline profile enables any of
these features implicitly.

`axi_lite_cache` is the common implementation. `READ_ONLY=1` is used by the
M0 Icache: its write channels are transparent and never change cache state.
`READ_ONLY=0` is used by the M1 Dcache. Both switches are intentionally
unrelated to `ENABLE_LSU_HOT_CACHE`, which remains the existing core-local
L0/hot-cache mechanism.

Both caches are direct mapped and register local-hit responses. The Icache
caches only M0 accesses in the resolved IMEM/ITCM window. A M1 write address
handshake to ITCM invalidates all Icache lines before the write data becomes
visible; an outstanding Icache miss still returns to its requester, but cannot
refill after that invalidation. The Dcache caches only the resolved
DMEM/DTCM address window; IMEM, MMIO, CLINT, PLIC and debug accesses remain
uncached AXI-Lite traffic. It is write-through, permits one read and one
ordered AXI-Lite write at a time, and serializes cache reads with writes so a
miss fill cannot race a same-address store. Partial stores update an existing
matching line after a successful B response; a partial-store miss invalidates
rather than allocating unknown bytes.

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
  ENABLE_ICACHE=1 ICACHE_ENTRIES=64 \
  M0_AXI_PINGPONG_STAGES=1 M1_AXI_PINGPONG_STAGES=1 \
  ENABLE_DCACHE=1 DCACHE_ENTRIES=64 \
  RT_NANO_AUTORUN_COREMARK=1
```

Any timing decision still requires an OOC/full-routed implementation using the
actual selected parameters; the cache and ping-pong switches are not enabled
by any pipeline profile automatically.

## Vivado IP migration

Projects packaged from retired P6 RTL can still contain the obsolete
`BUS_PIPE_STAGES` metadata. It no longer exists in `alkaid_soc_top` and is
removed during source sync. `ENABLE_ICACHE`, `ICACHE_ENTRIES`,
`ENABLE_DCACHE`, and `DCACHE_ENTRIES` are current P3/P4/P5 parameters; the
sync script retains or registers them in component.xml and XGUI before
regenerating the wrapper.
