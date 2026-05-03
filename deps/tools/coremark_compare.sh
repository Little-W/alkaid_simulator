#!/usr/bin/env bash

set -euo pipefail

SIM_ROOT_DIR="${SIM_ROOT_DIR:-$(pwd)}"
MAKE_BIN="${MAKE_BIN:-make}"
COREMARK_ITERATIONS="${COREMARK_ITERATIONS:-1}"
COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE:-aggressive}"
COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE:-cycle}"
COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ:-1}"
COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS:-1}"
COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS:-}"
DUMPWAVE="${DUMPWAVE:-0}"
KEEP_ARTIFACTS="${KEEP_ARTIFACTS:-1}"
COREMARK_ENFORCE_RV64_NOT_WORSE="${COREMARK_ENFORCE_RV64_NOT_WORSE:-0}"
REUSE_BUILD_DIRS="${REUSE_BUILD_DIRS:-1}"
CACHE_ROOT="${CACHE_ROOT:-/tmp/alkaid_cache/coremark_compare}"
PARALLEL_XLEN_GROUPS="${PARALLEL_XLEN_GROUPS:-1}"
PURGE_CACHE="${PURGE_CACHE:-0}"

declare -a TMP_DIRS=()
declare -a RESULT_FILES=()

cleanup() {
    if [[ "${KEEP_ARTIFACTS}" != "1" ]]; then
        rm -rf "${TMP_DIRS[@]}"
    fi
    rm -f "${RESULT_FILES[@]}"
}
trap cleanup EXIT

if [[ "${REUSE_BUILD_DIRS}" == "1" && "${PURGE_CACHE}" == "1" ]]; then
    rm -rf "${CACHE_ROOT}"
fi

sanitize_name() {
    printf '%s' "$1" | tr '/ :=' '____'
}

build_cache_key() {
    local env_args=("$@")
    local joined
    joined="$(
        printf '%s\n' \
            "${COREMARK_ITERATIONS}" \
            "${COREMARK_RV64_PROFILE}" \
            "${COREMARK_TIMING_MODE}" \
            "${COREMARK_USE_RV64_FAST_CYCLE_READ}" \
            "${COREMARK_TIMING_DISABLE_INTERRUPTS}" \
            "${COREMARK_EXTRA_CCFLAGS}" \
            "${DUMPWAVE}" \
            "${env_args[@]}" \
            | sha1sum | awk '{print $1}'
    )"
    printf '%s' "${joined}"
}

prepare_build_dir() {
    local group="$1"
    shift
    if [[ "${REUSE_BUILD_DIRS}" == "1" ]]; then
        local key
        key="$(build_cache_key "$@")"
        local dir="${CACHE_ROOT}/build/$(sanitize_name "${group}")-${key}"
        mkdir -p "${dir}"
        printf '%s' "${dir}"
    else
        local dir
        dir="$(mktemp -d "/tmp/${group// /_}_XXXXXX")"
        TMP_DIRS+=("${dir}")
        printf '%s' "${dir}"
    fi
}

prepare_case_dir() {
    local label="$1"
    if [[ "${REUSE_BUILD_DIRS}" == "1" ]]; then
        local dir="${CACHE_ROOT}/cases/$(sanitize_name "${label}")"
        mkdir -p "${dir}"
        printf '%s' "${dir}"
    else
        local dir
        dir="$(mktemp -d "/tmp/${label// /_}_case_XXXXXX")"
        TMP_DIRS+=("${dir}")
        printf '%s' "${dir}"
    fi
}

run_case() {
    local label="$1"
    local build_group="$2"
    shift 2
    local target="${@: -1}"
    local env_args=("${@:1:$(($# - 1))}")

    local build_dir
    build_dir="$(prepare_build_dir "${build_group}" "${env_args[@]}")"
    local case_dir
    case_dir="$(prepare_case_dir "${label}")"
    local log_file="${case_dir}/run.log"

    {
        echo "[run] ${label}"
        echo "[dir] ${build_dir}"
        env "${env_args[@]}" "${MAKE_BIN}" BUILD_DIR="${build_dir}" -C "${SIM_ROOT_DIR}" "${target}"
    } >"${log_file}" 2>&1

    local score
    score="$(
        LC_ALL=C tr -d '\000\r' <"${log_file}" \
            | sed -n 's/^Iterations\/Sec[[:space:]]*:[[:space:]]*\([0-9.][0-9.]*\)$/\1/p' \
            | tail -1
    )"
    if [[ -z "${score}" ]]; then
        echo "Failed to parse Iterations/Sec for ${label}. Log: ${log_file}" >&2
        tail -n 80 "${log_file}" >&2
        return 1
    fi

    printf '%s|%s|%s\n' "${label}" "${score}" "${log_file}"
}

run_group() {
    local xlen="$1"
    local build_group="$2"

    if [[ "${xlen}" == "32" ]]; then
        run_case "baremetal-rv32" "${build_group}" XLEN=32 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" coremark
        run_case "nano-rv32" "${build_group}" XLEN=32 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" COREMARK_AUTORUN=1 COREMARK_AUTORUN_EXIT=1 rt_thread_nano
        run_case "rtthread-rv32" "${build_group}" XLEN=32 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" COREMARK_AUTORUN=1 COREMARK_AUTORUN_EXIT=1 rt_thread_coremark
    else
        run_case "baremetal-rv64" "${build_group}" XLEN=64 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" coremark
        run_case "nano-rv64" "${build_group}" XLEN=64 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" COREMARK_AUTORUN=1 COREMARK_AUTORUN_EXIT=1 rt_thread_nano
        run_case "rtthread-rv64" "${build_group}" XLEN=64 DUMPWAVE="${DUMPWAVE}" COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" COREMARK_AUTORUN=1 COREMARK_AUTORUN_EXIT=1 rt_thread_coremark
    fi
}

echo "CoreMark compare"
echo "SIM_ROOT_DIR=${SIM_ROOT_DIR}"
echo "COREMARK_ITERATIONS=${COREMARK_ITERATIONS}"
echo "COREMARK_RV64_PROFILE=${COREMARK_RV64_PROFILE}"
echo "COREMARK_TIMING_MODE=${COREMARK_TIMING_MODE}"
echo "COREMARK_USE_RV64_FAST_CYCLE_READ=${COREMARK_USE_RV64_FAST_CYCLE_READ}"
echo "COREMARK_TIMING_DISABLE_INTERRUPTS=${COREMARK_TIMING_DISABLE_INTERRUPTS}"
echo "DUMPWAVE=${DUMPWAVE}"
echo "REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS}"
echo "CACHE_ROOT=${CACHE_ROOT}"
echo "PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS}"
echo "PURGE_CACHE=${PURGE_CACHE}"
echo

results_rv32_file="$(mktemp /tmp/coremark_compare_rv32_XXXXXX.txt)"
results_rv64_file="$(mktemp /tmp/coremark_compare_rv64_XXXXXX.txt)"
RESULT_FILES+=("${results_rv32_file}" "${results_rv64_file}")

if [[ "${PARALLEL_XLEN_GROUPS}" == "1" ]]; then
    run_group 32 "rv32-shared" >"${results_rv32_file}" &
    pid_rv32=$!
    run_group 64 "rv64-shared" >"${results_rv64_file}" &
    pid_rv64=$!
    wait "${pid_rv32}"
    wait "${pid_rv64}"
else
    run_group 32 "rv32-shared" >"${results_rv32_file}"
    run_group 64 "rv64-shared" >"${results_rv64_file}"
fi

mapfile -t results < <(cat "${results_rv32_file}" "${results_rv64_file}")

for expected in baremetal-rv32 baremetal-rv64 nano-rv32 nano-rv64 rtthread-rv32 rtthread-rv64; do
    found=0
    for row in "${results[@]}"; do
        IFS='|' read -r label _score _log_file <<<"${row}"
        if [[ "${label}" == "${expected}" ]]; then
            found=1
            break
        fi
    done
    if [[ "${found}" != "1" ]]; then
        echo "Missing CoreMark result for ${expected}" >&2
        exit 1
    fi
done

printf '%-16s %-14s %s\n' "case" "iter/sec" "log"
printf '%-16s %-14s %s\n' "----" "--------" "---"
for row in "${results[@]}"; do
    IFS='|' read -r label score log_file <<<"${row}"
    printf '%-16s %-14s %s\n' "${label}" "${score}" "${log_file}"
done

echo
printf '%-12s %-12s %-12s %-10s\n' "path" "rv32" "rv64" "delta%"
printf '%-12s %-12s %-12s %-10s\n' "----" "----" "----" "------"

enforce_failed=0
for path in baremetal nano rtthread; do
    rv32_score=""
    rv64_score=""
    for row in "${results[@]}"; do
        IFS='|' read -r label score _log_file <<<"${row}"
        if [[ "${label}" == "${path}-rv32" ]]; then
            rv32_score="${score}"
        elif [[ "${label}" == "${path}-rv64" ]]; then
            rv64_score="${score}"
        fi
    done

    delta="$(
        awk -v a="${rv32_score}" -v b="${rv64_score}" \
            'BEGIN { if (a == 0) { print "nan" } else { printf "%.3f", ((b - a) / a) * 100.0 } }'
    )"
    printf '%-12s %-12s %-12s %-10s\n' "${path}" "${rv32_score}" "${rv64_score}" "${delta}"

    if [[ "${COREMARK_ENFORCE_RV64_NOT_WORSE}" == "1" ]]; then
        if ! awk -v a="${rv32_score}" -v b="${rv64_score}" 'BEGIN { exit !(b + 1e-9 >= a) }'; then
            enforce_failed=1
        fi
    fi
done

if [[ "${COREMARK_ENFORCE_RV64_NOT_WORSE}" == "1" && "${enforce_failed}" == "1" ]]; then
    echo
    echo "rv64 performance regression detected" >&2
    exit 1
fi
