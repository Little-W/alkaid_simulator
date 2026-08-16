#!/usr/bin/env bash
# Run the six independent A200T Vivado matrix profiles and summarize results.
set -Eeuo pipefail

usage() {
    cat <<'EOF'
Usage: vivado_a200t_matrix_export.sh [options]

Options:
  --source-root DIR   RTL/Makefile root (default: current git worktree)
  --output-root DIR   matrix output root (default: build/vivado_a200t_matrix/<rev>_matrix)
  --seed-ip DIR       clean packaged IP repository used as each profile seed
  --bitgen-tcl FILE   Tcl used to write a bitstream after impl_1
  --vivado FILE       Vivado executable
  --max-threads N     Vivado thread limit (default: 1)
  --only PROFILE      run only one profile (p3_default, p3_perf, p4_default,
                      p4_perf, p5_default, or p5_perf)
  --force             archive an existing profile output and rerun it
  --skip-complete     reuse a profile with reports and a bitstream
  -h, --help          show this help

The script intentionally runs profiles serially. Six independent outputs are
created below output-root; no XPR, IP cache, DCP, report, or bitstream is shared.
The final status is written to summary.csv and summary.md.
EOF
}

die() { printf 'ERROR: %s\n' "$*" >&2; exit 2; }

source_root=""
output_root=""
seed_ip=""
bitgen_tcl=""
vivado_bin="${VIVADO_CMD:-/home/yusen/opt/Xilinx/Vivado/2024.2/bin/vivado}"
max_threads="${VIVADO_MAX_THREADS:-1}"
bd_tcl="${ALKAID_SOC_BD_TCL:-/home/etc/FPGA/jichuangsai/alkaid_soc/alkaid_soc_t1.tcl}"
only_profile=""
force=0
skip_complete=0

while (($#)); do
    case "$1" in
        --source-root) [[ $# -ge 2 ]] || die "--source-root needs a directory"; source_root=$2; shift 2 ;;
        --output-root) [[ $# -ge 2 ]] || die "--output-root needs a directory"; output_root=$2; shift 2 ;;
        --seed-ip) [[ $# -ge 2 ]] || die "--seed-ip needs a directory"; seed_ip=$2; shift 2 ;;
        --bitgen-tcl) [[ $# -ge 2 ]] || die "--bitgen-tcl needs a file"; bitgen_tcl=$2; shift 2 ;;
        --vivado) [[ $# -ge 2 ]] || die "--vivado needs an executable"; vivado_bin=$2; shift 2 ;;
        --max-threads) [[ $# -ge 2 ]] || die "--max-threads needs an integer"; max_threads=$2; shift 2 ;;
        --only|--profile) [[ $# -ge 2 ]] || die "$1 needs a profile"; only_profile=$2; shift 2 ;;
        --force) force=1; shift ;;
        --skip-complete) skip_complete=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option '$1'" ;;
    esac
done

[[ "$max_threads" =~ ^[1-9][0-9]*$ ]] || die "invalid --max-threads '$max_threads'"
case "$only_profile" in
    ""|p3_default|p3_perf|p4_default|p4_perf|p5_default|p5_perf) ;;
    *) die "unknown profile '$only_profile' (use --help for valid profiles)" ;;
esac
[[ -x "$vivado_bin" ]] || die "Vivado executable is unavailable: $vivado_bin"

if [[ -z "$source_root" ]]; then
    source_root=$(git rev-parse --show-toplevel)
fi
source_root=$(cd "$source_root" && pwd -P)
git -C "$source_root" rev-parse --verify HEAD >/dev/null || die "not a git worktree: $source_root"
revision=$(git -C "$source_root" rev-parse HEAD)
short_revision=$(git -C "$source_root" rev-parse --short=8 HEAD)

worktrees=()
while IFS= read -r wt; do
    [[ -n "$wt" ]] && worktrees+=("$wt")
done < <(git -C "$source_root" worktree list --porcelain | awk '$1 == "worktree" {print $2}')
worktrees+=("$source_root")

if [[ -z "$seed_ip" ]]; then
    for wt in "${worktrees[@]}"; do
        candidate="$wt/build/p5_vivado_export_20260814/default/ip_soc"
        if [[ -f "$candidate/component.xml" ]]; then
            seed_ip=$candidate
            break
        fi
    done
fi
[[ -f "$seed_ip/component.xml" ]] || die "cannot find a seed IP; pass --seed-ip DIR"
seed_ip=$(cd "$seed_ip" && pwd -P)

if [[ -z "$bitgen_tcl" ]]; then
    for wt in "${worktrees[@]}"; do
        candidate="$wt/build/vivado_a200t_matrix/87f14c38_perf_export/write_bitstream_after_impl.tcl"
        if [[ -f "$candidate" ]]; then
            bitgen_tcl=$candidate
            break
        fi
    done
fi
[[ -f "$bitgen_tcl" ]] || die "cannot find write_bitstream Tcl; pass --bitgen-tcl FILE"
bitgen_tcl=$(cd "$(dirname "$bitgen_tcl")" && pwd -P)/$(basename "$bitgen_tcl")

if [[ -z "$output_root" ]]; then
    output_root="$source_root/build/vivado_a200t_matrix/${short_revision}_matrix"
fi
output_root=$(mkdir -p "$output_root" && cd "$output_root" && pwd -P)
summary_csv="$output_root/summary.csv"
summary_md="$output_root/summary.md"
run_timestamp=$(date -u +%Y%m%dT%H%M%SZ)

ensure_toolchain_link() {
    local expected="$source_root/deps/software-level/bin/gcc_open/bin/riscv64-unknown-elf-gcc"
    [[ -x "$expected" ]] && return 0
    local wt candidate
    for wt in "${worktrees[@]}"; do
        candidate="$wt/deps/software-level/bin"
        if [[ -x "$candidate/gcc_open/bin/riscv64-unknown-elf-gcc" ]]; then
            mkdir -p "$source_root/deps/software-level"
            if [[ -e "$source_root/deps/software-level/bin" || -L "$source_root/deps/software-level/bin" ]]; then
                [[ "$source_root/deps/software-level/bin" -ef "$candidate" ]] && return 0
                die "toolchain path exists but is not usable: $source_root/deps/software-level/bin"
            fi
            ln -s "$candidate" "$source_root/deps/software-level/bin"
            printf 'Linked toolchain: %s -> %s\n' "$source_root/deps/software-level/bin" "$candidate"
            return 0
        fi
    done
    die "riscv64-unknown-elf-gcc is unavailable; pass a worktree with deps/software-level/bin"
}

ensure_toolchain_link

profile_args() {
    local mode=$1 stages=$2 clock=$3
    local isa=0 misaligned=0 hot=0 csr=0 enhanced=0 tage=0 hot_depth=2 hot_ways=1
    local place_directive=ExtraTimingOpt
    local post_route_phys_opt_directive=AggressiveExplore
    local synth_min_wns=-0.500
    if [[ "$mode" == perf ]]; then
        isa=1; misaligned=1; hot=1; csr=1; enhanced=1; tage=1; hot_depth=64
    fi
    # P5 PERF has a validated timing-closure recipe that differs from the
    # generic matrix profiles.  ExtraNetDelay_high gives the placer useful
    # slack on the long core nets, while the final Explore phys_opt pass is
    # deliberately kept lightweight after route.  Keep synthesis area-first
    # for every profile and require the tighter P5 PERF synthesis target.
    if [[ "$mode" == perf && "$stages" == 5 ]]; then
        place_directive=ExtraNetDelay_high
        post_route_phys_opt_directive=Explore
        synth_min_wns=-0.200
    fi
    PROFILE_ARGS=(
        "XLEN=32" "PIPELINE_STAGES=$stages" "PIPELINE_TARGET_CLK_MHZ=$clock"
        "ENABLE_ZBA=$isa" "ENABLE_ZBB=$isa" "ENABLE_ZBS=$isa" "ENABLE_ZBC=$isa"
        "ENABLE_C=0" "ENABLE_A=0" "ENABLE_MISALIGNED_DATA=$misaligned"
        "ENABLE_LSU_HOT_CACHE=$hot" "LSU_HOT_CACHE_DEPTH=$hot_depth" "LSU_HOT_CACHE_WAYS=$hot_ways"
        "ENABLE_CSR_READ_PREDECODE=$csr"
        "M0_AXI_PINGPONG_STAGES=0" "M1_AXI_PINGPONG_STAGES=0"
        "M0_AXI_PINGPONG_FALL_THROUGH=0" "M1_AXI_PINGPONG_FALL_THROUGH=0"
        "ENABLE_ICACHE=0" "ICACHE_ENTRIES=64" "ICACHE_WAYS=1" "ICACHE_OUTSTANDING_DEPTH=2" "ICACHE_PREFETCH=0"
        "ENABLE_DCACHE=0" "DCACHE_ENTRIES=64" "DCACHE_WAYS=2" "DCACHE_OUTSTANDING_DEPTH=2"
        "INIT_ITCM=1" "INIT_DTCM=1"
        "BPU_BHT_ENTRIES=32" "ENABLE_BPU_LOOP_PRED=1" "BPU_LOOP_ENTRIES=8"
        "BPU_LOOP_TAG_WIDTH=10" "BPU_LOOP_COUNT_WIDTH=5"
        "ENABLE_BPU_CORR_PRED=1" "BPU_CORR_HISTORY_ENTRIES=32" "BPU_CORR_HISTORY_BITS=2"
        "BPU_CORR_PHT_ENTRIES=128" "BPU_JALR_ENTRIES=8" "BPU_RAS_DEPTH=2"
        "ENABLE_BPU_ENHANCED=$enhanced" "ENABLE_BPU_TAGE=$tage"
        "BPU_BTB_SETS=128" "BPU_GSHARE_ENTRIES=256" "BPU_GHR_BITS=2" "BPU_ENH_RAS_DEPTH=2"
        "BPU_TAGE_TABLES=4" "BPU_TAGE_ENTRIES=128" "BPU_TAGE_TAG_WIDTH=7"
        "BPU_TAGE_HIST0=4" "BPU_TAGE_HIST1=8" "BPU_TAGE_HIST2=12" "BPU_TAGE_HIST3=16"
        "ENABLE_PERIP_TIMER=0" "ENABLE_PERIP_SPI=0" "ENABLE_PERIP_I2C0=0" "ENABLE_PERIP_I2C1=0"
        "ENABLE_PERIP_UART0=1" "ENABLE_PERIP_UART1=0" "ENABLE_PERIP_GPIO0=1" "ENABLE_PERIP_GPIO1=0"
        "VIVADO_SYN_DIRECTIVE=AreaOptimized_high" "VIVADO_SYN_STRATEGY=Flow_AreaOptimized_high"
        "VIVADO_OPT_DIRECTIVE=ExploreArea" "VIVADO_PLACE_DIRECTIVE=$place_directive"
        "VIVADO_PHYS_OPT_DIRECTIVE=AggressiveExplore" "VIVADO_ROUTE_DIRECTIVE=Explore"
        "VIVADO_POST_ROUTE_PHYS_OPT_DIRECTIVE=$post_route_phys_opt_directive" "VIVADO_MAX_THREADS=$max_threads"
        "ALKAID_SOC_SYNTH_MIN_WNS=$synth_min_wns" "ALKAID_SOC_IMPL_MIN_WNS=0.000"
    )
}

common_args() {
    local out=$1 project=$2 ip=$3 mem=$4
    COMMON_ARGS=(
        "SIM_ROOT_DIR=$source_root" "BUILD_DIR=$out"
        "ALKAID_SOC_DIR=$project" "ALKAID_SOC_XPR=$project/rv_test.xpr"
        "ALKAID_IP_REPO_DIR=$ip" "ALKAID_IP_SRC_DIR=$ip/src"
        "ALKAID_RTL_SRC_DIR=$source_root/deps/hardware-level/src/alkaid/rtl"
        "ALKAID_SOC_BD_TCL=$bd_tcl"
        "ALKAID_SOC_PART=xc7a200tfbg484-3" "ALKAID_SOC_INPUT_CLK_MHZ=50.000"
        "ALKAID_SOC_SYNTH_RUN_DIR=$project/rv_test.runs/synth_1"
        "ALKAID_SOC_IP_SYNTH_RUN_DIR=$project/rv_test.runs/alkaid_soc_t1_alkaid_soc_0_0_synth_1"
        "ALKAID_SOC_IMPL_RUN_DIR=$project/rv_test.runs/impl_1"
        "ALKAID_SOC_SYNTH_REPORT_DIR=$out/alkaid_synth_reports"
        "ALKAID_SOC_IMPL_REPORT_DIR=$out/alkaid_impl_reports"
        "ALKAID_VIVADO_HOME=$out/vivado_home"
        "VIVADO_BOOT_PROGRAM=rtthread-nano" "VIVADO_RTTHREAD_NANO_MEM_DIR=$mem"
    )
}

timing_field() {
    local report=$1 field=$2
    [[ -f "$report" ]] || { printf 'NA'; return; }
    awk -v field="$field" '
        /^[[:space:]]+[+-]?[0-9]+(\.[0-9]+)?[[:space:]]/ {
            if (field == 1) print $1;
            else if (field == 2) print $2;
            else if (field == 3) print $5;
            else if (field == 4) print $6;
            exit
        }' "$report" | head -1 | sed 's/[[:space:]]//g' | awk '{if ($0 == "") print "NA"; else print}'
}

area_field() {
    local report=$1 pattern=$2
    [[ -f "$report" ]] || { printf 'NA'; return; }
    awk -F'|' -v pattern="$pattern" '$0 ~ pattern {gsub(/[[:space:]]/, "", $3); print $3; exit}' "$report" | awk '{if ($0 == "") print "NA"; else print}'
}

write_summary_header() {
    printf 'profile,status,revision,synth_wns_ns,synth_tns_ns,synth_whs_ns,synth_ths_ns,impl_wns_ns,impl_tns_ns,impl_whs_ns,impl_ths_ns,synth_lut,synth_ff,synth_dsp,impl_lut,impl_ff,impl_dsp,bitstream_bytes,bitstream_sha256,report_dir,bitstream\n' > "$summary_csv"
    cat > "$summary_md" <<EOF
# Vivado A200T Matrix Export

- Revision: \`$revision\`
- Source: \`$source_root\`
- Output root: \`$output_root\`
- Vivado: \`$vivado_bin\`
- Profiles run serially with \`VIVADO_MAX_THREADS=$max_threads\`.

| Profile | Status | Synth WNS/TNS/WHS | Impl WNS/TNS/WHS | Synth LUT/FF/DSP | Impl LUT/FF/DSP | Bitstream |
|---|---|---:|---:|---:|---:|---|
EOF
}

collect_profile() {
    local profile=$1 status=$2 out="$output_root/$1"
    local sr="$out/alkaid_synth_reports/timing_summary.rpt" ir="$out/alkaid_impl_reports/timing_summary.rpt"
    local su="$out/alkaid_synth_reports/u_core_util.rpt" iu="$out/alkaid_impl_reports/u_core_util.rpt"
    local bit; bit=$(find "$out/bitstreams" -maxdepth 1 -type f -name '*.bit' -print -quit 2>/dev/null || true)
    local sw sn sh st iw inn ih it sl sf sd il inf id bs bh
    sw=$(timing_field "$sr" 1); sn=$(timing_field "$sr" 2); sh=$(timing_field "$sr" 3); st=$(timing_field "$sr" 4)
    iw=$(timing_field "$ir" 1); inn=$(timing_field "$ir" 2); ih=$(timing_field "$ir" 3); it=$(timing_field "$ir" 4)
    sl=$(area_field "$su" 'Slice LUTs'); sf=$(area_field "$su" 'Slice Registers'); sd=$(area_field "$su" 'DSPs')
    il=$(area_field "$iu" 'Slice LUTs'); inf=$(area_field "$iu" 'Slice Registers'); id=$(area_field "$iu" 'DSPs')
    bs=NA; bh=NA
    if [[ -n "$bit" && -f "$bit" ]]; then bs=$(stat -c '%s' "$bit"); bh=$(sha256sum "$bit" | awk '{print $1}'); fi
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$profile" "$status" "$revision" "$sw" "$sn" "$sh" "$st" "$iw" "$inn" "$ih" "$it" "$sl" "$sf" "$sd" "$il" "$inf" "$id" "$bs" "$bh" "$out" "${bit:-NA}" >> "$summary_csv"
    printf '| %s | %s | %s / %s / %s | %s / %s / %s | %s / %s / %s | %s / %s / %s | %s |\n' "$profile" "$status" "$sw" "$sn" "$sh" "$iw" "$inn" "$ih" "$sl" "$sf" "$sd" "$il" "$inf" "$id" "${bit:-NA}" >> "$summary_md"
}

run_profile() {
    local profile=$1 mode=$2 stages=$3 clock=$4
    local out="$output_root/$profile" project="$output_root/$profile/alkaid_soc" ip="$output_root/$profile/ip_soc" mem="$output_root/$profile/rt_thread_nano_vivado_mem"
    local logdir="$out/logs"
    if [[ "$skip_complete" -eq 1 && -f "$out/alkaid_synth_reports/timing_summary.rpt" && -f "$out/alkaid_impl_reports/timing_summary.rpt" && -n "$(find "$out/bitstreams" -maxdepth 1 -type f -name '*.bit' -print -quit 2>/dev/null || true)" ]]; then
        printf '[%s] reuse complete output\n' "$profile"
        return 0
    fi
    if [[ -e "$out" || -L "$out" ]]; then
        if [[ "$force" -eq 1 ]]; then
            local archive="$output_root/.previous/${profile}.${run_timestamp}"
            mkdir -p "$(dirname "$archive")"
            mv "$out" "$archive"
            printf '[%s] archived old output at %s\n' "$profile" "$archive"
        else
            printf '[%s] output exists; use --force or --skip-complete\n' "$profile" >&2
            return 1
        fi
    fi
    mkdir -p "$out" "$logdir"
    cp -a "$seed_ip" "$ip"
    profile_args "$mode" "$stages" "$clock"
    common_args "$out" "$project" "$ip" "$mem"
    printf '[%s] syncing memory and RTL\n' "$profile"
    if ! make -C "$source_root" vivado_alkaid_soc_sync_rtl "${COMMON_ARGS[@]}" "${PROFILE_ARGS[@]}" > "$logdir/${profile}_sync.log" 2>&1; then
        printf '[%s] sync failed; see %s\n' "$profile" "$logdir/${profile}_sync.log" >&2
        return 1
    fi
    printf '[%s] creating project\n' "$profile"
    if ! make -C "$source_root" vivado_alkaid_soc_create_project "${COMMON_ARGS[@]}" "${PROFILE_ARGS[@]}" "PIPELINE_STAGES=$stages" "PIPELINE_TARGET_CLK_MHZ=$clock" > "$logdir/${profile}_create_project.log" 2>&1; then
        printf '[%s] project creation failed; see %s\n' "$profile" "$logdir/${profile}_create_project.log" >&2
        return 1
    fi
    printf '[%s] running synthesis, implementation, and reports\n' "$profile"
    if ! make -C "$source_root" vivado_alkaid_soc_impl "${COMMON_ARGS[@]}" "${PROFILE_ARGS[@]}" "PIPELINE_STAGES=$stages" "PIPELINE_TARGET_CLK_MHZ=$clock" > "$logdir/${profile}_impl.log" 2>&1; then
        printf '[%s] implementation gate failed; reports, if present, are retained\n' "$profile" >&2
        return 1
    fi
    mkdir -p "$out/bitstreams"
    local bit="$out/bitstreams/alkaid_soc_t1_wrapper.${short_revision}.${profile}.bit"
    printf '[%s] writing bitstream\n' "$profile"
    if ! HOME="$out/vivado_home" VIVADO_MAX_THREADS="$max_threads" "$vivado_bin" -mode batch -nojournal -nolog -source "$bitgen_tcl" -tclargs "$project/rv_test.xpr" "$bit" > "$logdir/${profile}_bitgen.log" 2>&1; then
        printf '[%s] bitstream generation failed; see %s\n' "$profile" "$logdir/${profile}_bitgen.log" >&2
        return 1
    fi
    [[ -s "$bit" ]] || { printf '[%s] bitstream is empty\n' "$profile" >&2; return 1; }
    return 0
}

write_summary_header
overall=0
for spec in \
    'p3_default default 3 50' 'p3_perf perf 3 50' \
    'p4_default default 4 100' 'p4_perf perf 4 100' \
    'p5_default default 5 150' 'p5_perf perf 5 150'; do
    read -r profile mode stages clock <<< "$spec"
    [[ -z "$only_profile" || "$only_profile" == "$profile" ]] || continue
    if run_profile "$profile" "$mode" "$stages" "$clock"; then
        collect_profile "$profile" PASS
    else
        overall=1
        collect_profile "$profile" FAIL
    fi
done

printf '\nSummary CSV: %s\nSummary Markdown: %s\n' "$summary_csv" "$summary_md"
exit "$overall"
