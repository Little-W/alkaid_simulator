#!/usr/bin/env bash
# Run the six P3/P4/P5 CoreMark profiles at one normalized 100 MHz clock.
set -Eeuo pipefail

usage() {
    cat <<'EOF'
Usage: scripts/coremark_matrix.sh [options]

Options:
  --source-root DIR     Repository root (default: current git worktree)
  --output-root DIR     Result directory (default: build/coremark_matrix/<rev>_rv32_100m)
  --xlen N              RISC-V width, 32 or 64 (default: 32)
  --rv32                Shorthand for --xlen 32
  --rv64                Shorthand for --xlen 64
  --timeout SEC         Per-profile host timeout (default: 600)
  --only PROFILE        Run one profile instead of all six
  --force               Archive an existing profile result and rerun it
  --skip-complete       Reuse a profile whose CoreMark output is complete
  -h, --help            Show this help

The profiles use PIPELINE_TARGET_CLK_MHZ=100 and the BSP default
SYSTEM_CLOCK=100000000UL. Results include raw output, timed branch statistics,
the instruction count (INSTS), IPC, and normalized Iterations/MHz
(Iterations/Sec divided by 100). The run writes summary.md and summary.csv
under the selected output directory.
EOF
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 2
}

source_root=""
output_root=""
xlen="${COREMARK_MATRIX_XLEN:-32}"
timeout_seconds="${COREMARK_MATRIX_TIMEOUT_SEC:-600}"
only_profile=""
force=0
skip_complete=0

while (($#)); do
    case "$1" in
        --source-root)
            [[ $# -ge 2 ]] || die "--source-root needs a directory"
            source_root=$2
            shift 2
            ;;
        --output-root)
            [[ $# -ge 2 ]] || die "--output-root needs a directory"
            output_root=$2
            shift 2
            ;;
        --xlen|--rv)
            [[ $# -ge 2 ]] || die "$1 needs 32 or 64"
            xlen=$2
            shift 2
            ;;
        --rv32)
            xlen=32
            shift
            ;;
        --rv64)
            xlen=64
            shift
            ;;
        --timeout)
            [[ $# -ge 2 ]] || die "--timeout needs seconds"
            timeout_seconds=$2
            shift 2
            ;;
        --only)
            [[ $# -ge 2 ]] || die "--only needs a profile"
            only_profile=$2
            shift 2
            ;;
        --force)
            force=1
            shift
            ;;
        --skip-complete)
            skip_complete=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option '$1'"
            ;;
    esac
done

[[ "$timeout_seconds" =~ ^[1-9][0-9]*$ ]] || die "invalid --timeout '$timeout_seconds'"
case "$xlen" in
    32|64) ;;
    *) die "invalid XLEN '$xlen'; use 32 or 64" ;;
esac

if [[ -z "$source_root" ]]; then
    source_root=$(git rev-parse --show-toplevel)
fi
source_root=$(cd "$source_root" && pwd -P)
git -C "$source_root" rev-parse --verify HEAD >/dev/null || die "not a git worktree: $source_root"
revision=$(git -C "$source_root" rev-parse HEAD)
short_revision=$(git -C "$source_root" rev-parse --short=8 HEAD)

if [[ -z "$output_root" ]]; then
    output_root="$source_root/build/coremark_matrix/${short_revision}_rv${xlen}_100m"
fi
mkdir -p "$output_root"
output_root=$(cd "$output_root" && pwd -P)
timestamp=$(date -u +%Y%m%dT%H%M%SZ)
summary_csv="$output_root/summary.csv"
summary_md="$output_root/summary.md"

case "$only_profile" in
    ""|p3_default|p3_perf|p4_default|p4_perf|p5_default|p5_perf) ;;
    *) die "unknown profile '$only_profile'" ;;
esac

profile_args() {
    local profile=$1
    local stages=${profile:1:1}
    local mode=${profile#p${stages}_}
    local isa=0 misaligned=0 hot=0 csr=0 enhanced=0 tage=0 hot_depth=2
    if [[ "$mode" == perf ]]; then
        isa=1
        misaligned=1
        hot=1
        csr=1
        enhanced=1
        tage=1
        hot_depth=64
    fi
    PROFILE_ARGS=(
        "XLEN=$xlen"
        "PIPELINE_STAGES=$stages"
        "PIPELINE_TARGET_CLK_MHZ=100"
        "ENABLE_ZBA=$isa" "ENABLE_ZBB=$isa" "ENABLE_ZBS=$isa" "ENABLE_ZBC=$isa"
        "ENABLE_C=0" "ENABLE_A=0" "ENABLE_MISALIGNED_DATA=$misaligned"
        "ENABLE_LSU_HOT_CACHE=$hot" "LSU_HOT_CACHE_DEPTH=$hot_depth" "LSU_HOT_CACHE_WAYS=1"
        "ENABLE_CSR_READ_PREDECODE=$csr"
        "M0_AXI_PINGPONG_STAGES=0" "M1_AXI_PINGPONG_STAGES=0"
        "M0_AXI_PINGPONG_FALL_THROUGH=0"
        "ENABLE_ICACHE=0" "ICACHE_ENTRIES=64" "ICACHE_WAYS=1"
        "ICACHE_OUTSTANDING_DEPTH=2" "ICACHE_PREFETCH=0"
        "ENABLE_DCACHE=0" "DCACHE_ENTRIES=64" "DCACHE_WAYS=2"
        "DCACHE_OUTSTANDING_DEPTH=2"
        "DTCM_REGISTER_RDATA=0" "INIT_ITCM=0" "INIT_DTCM=0"
        "BPU_BHT_ENTRIES=32" "ENABLE_BPU_LOOP_PRED=1" "BPU_LOOP_ENTRIES=8"
        "BPU_LOOP_TAG_WIDTH=10" "BPU_LOOP_COUNT_WIDTH=5"
        "ENABLE_BPU_CORR_PRED=1" "BPU_CORR_HISTORY_ENTRIES=32" "BPU_CORR_HISTORY_BITS=2"
        "BPU_CORR_PHT_ENTRIES=128" "BPU_JALR_ENTRIES=8" "BPU_RAS_DEPTH=2"
        "ENABLE_BPU_ENHANCED=$enhanced" "ENABLE_BPU_TAGE=$tage"
        "BPU_BTB_SETS=128" "BPU_GSHARE_ENTRIES=256" "BPU_GHR_BITS=2"
        "BPU_ENH_RAS_DEPTH=2" "BPU_TAGE_TABLES=4" "BPU_TAGE_ENTRIES=128"
        "BPU_TAGE_TAG_WIDTH=7" "BPU_TAGE_HIST0=4" "BPU_TAGE_HIST1=8"
        "BPU_TAGE_HIST2=12" "BPU_TAGE_HIST3=16"
    )
}

is_complete() {
    local log=$1
    [[ -s "$log" ]] || return 1
    grep -q 'Program finished' "$log" || return 1
    grep -q 'crclist' "$log" || return 1
    grep -q 'crcmatrix' "$log" || return 1
    grep -q 'crcstate' "$log" || return 1
    grep -q 'crcfinal' "$log" || return 1
    grep -q 'Iterations/Sec' "$log" || return 1
    if ! grep -q 'TIMED_BRANCH_SNAPSHOT' "$log"; then
        [[ -f "${log%/*}/coremark_branch_stats.log" ]] || return 1
        grep -q 'TIMED_BRANCH_SNAPSHOT' "${log%/*}/coremark_branch_stats.log" || return 1
    fi
}

field_from_log() {
    local log=$1 pattern=$2
    [[ -f "$log" ]] || return 0
    sed -n "s|.*${pattern}[[:space:]]*:[[:space:]]*||p" "$log" | tail -1 | tr -d '\r'
}

numeric_field_from_log() {
    local log=$1 pattern=$2
    [[ -f "$log" ]] || return 0
    sed -n "s|.*${pattern}[[:space:]]*:[[:space:]]*\([0-9][0-9]*\(\.[0-9][0-9]*\)\?\)[[:space:]]*$|\1|p" \
        "$log" | tail -1 | tr -d '\r'
}

metric_field_from_log() {
    local log=$1 field=$2
    [[ -f "$log" ]] || return 0
    sed -n "s|.*PERF_METRIC:.*${field}=\([0-9][0-9]*\(\.[0-9][0-9]*\)\?\).*|\1|p" \
        "$log" | tail -1 | tr -d '\r'
}

branch_accuracy_from_log() {
    local log=$1
    [[ -f "$log" ]] || return 0
    sed -n 's|.*TIMED_BRANCH_SNAPSHOT:.*accuracy=\([0-9][0-9]*\.[0-9][0-9]*\)%.*|\1|p' "$log" | tail -1
}

crc_from_log() {
    local log=$1
    [[ -f "$log" ]] || return 0
    {
        grep 'crclist' "$log" 2>/dev/null || :
        grep 'crcmatrix' "$log" 2>/dev/null || :
        grep 'crcstate' "$log" 2>/dev/null || :
        grep 'crcfinal' "$log" 2>/dev/null || :
    } | sed -n 's|.*0x\([0-9a-fA-F][0-9a-fA-F]*\).*|\1|p' | paste -sd/ -
}

normalize_iterations() {
    local value=$1
    awk -v value="$value" 'BEGIN { if (value == "" || value == "NA") print "NA"; else printf "%.8f", value / 100.0 }'
}

terminate_process_tree() {
    local root=$1 signal=$2 child
    for child in $(pgrep -P "$root" 2>/dev/null || true); do
        terminate_process_tree "$child" "$signal"
    done
    kill -s "$signal" "$root" 2>/dev/null || true
}

write_summary_header() {
    printf 'profile,xlen,status,exit_code,revision,total_ticks,total_seconds,insts,ipc,iterations_sec,iterations_per_mhz,branch_accuracy,crc,raw_log,branch_log\n' > "$summary_csv"
    cat > "$summary_md" <<EOF
# CoreMark 100 MHz Matrix

- Revision: \`$revision\`
- Source: \`$source_root\`
- XLEN: \`$xlen\`
- Clock: \`PIPELINE_TARGET_CLK_MHZ=100\`, \`SYSTEM_CLOCK=100000000UL\`
- Workload: CoreMark 2K performance run, \`ITERATIONS=1\`
- Normalization: \`Iterations/MHz = Iterations/Sec / 100\`
- INSTS and IPC: extracted from the \`PERF_METRIC\` line; \`NA\` means the run ended before the metric was emitted.

| Profile | XLEN | Status | Total ticks | Total time (s) | INSTS | IPC | Iterations/Sec | Iterations/MHz | Branch accuracy | CRC | Raw log |
|---|---:|---|---:|---:|---:|---:|---:|---:|---:|---|---|
EOF
}

record_profile() {
    local profile=$1 status=$2 exit_code=$3 profile_dir=$4
    local raw_log="$profile_dir/coremark_raw_full.log"
    local branch_log="$profile_dir/coremark_branch_stats.log"
    local ticks seconds iterations normalized accuracy crc insts ipc
    ticks=$(numeric_field_from_log "$raw_log" 'Total ticks')
    seconds=$(numeric_field_from_log "$raw_log" 'Total time (secs)')
    iterations=$(field_from_log "$raw_log" 'Iterations/Sec')
    normalized=$(normalize_iterations "$iterations")
    insts=$(metric_field_from_log "$raw_log" 'INSTS')
    ipc=$(metric_field_from_log "$raw_log" 'IPC')
    accuracy=$(branch_accuracy_from_log "$raw_log")
    if [[ -z "$accuracy" && -s "$branch_log" ]]; then
        accuracy=$(branch_accuracy_from_log "$branch_log")
    fi
    [[ -n "$accuracy" ]] || accuracy=NA
    crc=$(crc_from_log "$raw_log")
    [[ -n "$crc" ]] || crc=NA
    if grep -q 'TIMED_BRANCH_' "$raw_log" 2>/dev/null; then
        grep 'TIMED_BRANCH_' "$raw_log" > "$branch_log"
    fi
    [[ -n "$ticks" ]] || ticks=NA
    [[ -n "$seconds" ]] || seconds=NA
    [[ -n "$iterations" ]] || iterations=NA
    [[ -n "$insts" ]] || insts=NA
    [[ -n "$ipc" ]] || ipc=NA
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$profile" "$xlen" "$status" "$exit_code" "$revision" "$ticks" "$seconds" "$insts" "$ipc" \
        "$iterations" "$normalized" "$accuracy" "$crc" "$raw_log" "$branch_log" >> "$summary_csv"
    printf '| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s%% | `%s` | `%s` |\n' \
        "$profile" "$xlen" "$status" "$ticks" "$seconds" "$insts" "$ipc" "$iterations" \
        "$normalized" "$accuracy" "$crc" "$raw_log" >> "$summary_md"
}

run_profile() {
    local profile=$1
    local profile_dir="$output_root/$profile"
    local raw_log="$profile_dir/coremark_raw_full.log"
    local make_log="$profile_dir/coremark_make.log"
    local run_exit=0 run_pid=0 deadline=0 started=0 complete_seen=0 child_exit=0 process_state

    if [[ "$skip_complete" -eq 1 ]] && is_complete "$raw_log"; then
        printf '[%s] reusing complete result\n' "$profile"
        record_profile "$profile" PASS_REUSED 0 "$profile_dir"
        return 0
    fi
    if [[ -e "$profile_dir" || -L "$profile_dir" ]]; then
        if [[ "$force" -eq 1 ]]; then
            mkdir -p "$output_root/.previous"
            mv "$profile_dir" "$output_root/.previous/${profile}.${timestamp}"
            printf '[%s] archived old output\n' "$profile"
        else
            printf '[%s] output exists; use --force or --skip-complete\n' "$profile" >&2
            record_profile "$profile" EXISTING 2 "$profile_dir"
            return 1
        fi
    fi
    mkdir -p "$profile_dir"
    profile_args "$profile"
    printf '[%s] building and running RV%s CoreMark at 100 MHz\n' "$profile" "$xlen"
    # CoreMark prints its final result but the performance testbench may keep
    # spinning because it intentionally has no automatic $finish. Run each
    # profile as a tracked process tree and stop it as soon as the result is
    # complete; the timeout remains a guard for compile/runtime hangs.
    timeout --foreground "${timeout_seconds}s" \
        make -C "$source_root" coremark \
        SIM_ROOT_DIR="$source_root" BUILD_DIR="$profile_dir" \
        DUMPWAVE=0 SIM_TOOL=verilator5 PC_WRITE_TOHOST=0 BRANCH_STATS=1 \
        TEST_PLUSARGS="+branch_stats_live +coremark_metric_on_pc +rv64_mul_dbg" "${PROFILE_ARGS[@]}" \
        > "$raw_log" 2>&1 &
    run_pid=$!
    started=$SECONDS
    deadline=$((started + timeout_seconds + 2))
    while kill -0 "$run_pid" 2>/dev/null; do
        process_state=$(ps -o stat= -p "$run_pid" 2>/dev/null || true)
        [[ "$process_state" == *Z* ]] && break
        if is_complete "$raw_log"; then
            complete_seen=1
            terminate_process_tree "$run_pid" TERM
            for _ in 1 2 3 4 5; do
                kill -0 "$run_pid" 2>/dev/null || break
                sleep 0.2
            done
            terminate_process_tree "$run_pid" KILL
            break
        fi
        if (( SECONDS >= deadline )); then
            run_exit=124
            terminate_process_tree "$run_pid" TERM
            break
        fi
        sleep 0.25
    done
    set +e
    wait "$run_pid"
    child_exit=$?
    set -e
    if (( complete_seen )); then
        # 124 documents that the simulator was intentionally stopped after
        # printing a valid result, rather than reporting a functional failure.
        run_exit=124
    elif (( run_exit == 0 )); then
        run_exit=$child_exit
    fi
    cp -f "$raw_log" "$make_log"
    if is_complete "$raw_log"; then
        record_profile "$profile" PASS "$run_exit" "$profile_dir"
        return 0
    fi
    record_profile "$profile" FAIL "$run_exit" "$profile_dir"
    return 1
}

write_summary_header
overall=0
for profile in p3_default p3_perf p4_default p4_perf p5_default p5_perf; do
    [[ -z "$only_profile" || "$only_profile" == "$profile" ]] || continue
    if ! run_profile "$profile"; then
        overall=1
    fi
done

printf '\nSummary CSV: %s\nSummary Markdown: %s\n' "$summary_csv" "$summary_md"
exit "$overall"
