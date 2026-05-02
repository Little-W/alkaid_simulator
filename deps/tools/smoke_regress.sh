#!/usr/bin/env bash

set -euo pipefail

SIM_ROOT_DIR="${SIM_ROOT_DIR:-$(pwd)}"
MAKE_BIN="${MAKE_BIN:-make}"
SMOKE_TESTCASE="${SMOKE_TESTCASE:-ui,um,mi}"
COREMARK_ITERATIONS="${COREMARK_ITERATIONS:-1}"
COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE:-aggressive}"
COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE:-cycle}"
COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ:-1}"
COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS:-1}"
COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS:-}"
DUMPWAVE="${DUMPWAVE:-0}"
KEEP_ARTIFACTS="${KEEP_ARTIFACTS:-1}"
SMOKE_RUN_INSTRET="${SMOKE_RUN_INSTRET:-1}"
REUSE_BUILD_DIRS="${REUSE_BUILD_DIRS:-1}"
CACHE_ROOT="${CACHE_ROOT:-/tmp/alkaid_cache/smoke_regress}"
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
            "${SMOKE_TESTCASE}" \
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

run_step() {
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

    printf '%s|%s\n' "${label}" "${log_file}"
}

run_coremark_step() {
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

    printf '%s|%s\n' "${label}" "${log_file}"
}

echo "Smoke regression"
echo "SIM_ROOT_DIR=${SIM_ROOT_DIR}"
echo "SMOKE_TESTCASE=${SMOKE_TESTCASE}"
echo "COREMARK_ITERATIONS=${COREMARK_ITERATIONS}"
echo "DUMPWAVE=${DUMPWAVE}"
echo "REUSE_BUILD_DIRS=${REUSE_BUILD_DIRS}"
echo "CACHE_ROOT=${CACHE_ROOT}"
echo "PARALLEL_XLEN_GROUPS=${PARALLEL_XLEN_GROUPS}"
echo "PURGE_CACHE=${PURGE_CACHE}"
echo

results_isa32_file="$(mktemp /tmp/smoke_regress_isa32_XXXXXX.txt)"
results_isa64_file="$(mktemp /tmp/smoke_regress_isa64_XXXXXX.txt)"
RESULT_FILES+=("${results_isa32_file}" "${results_isa64_file}")

if [[ "${PARALLEL_XLEN_GROUPS}" == "1" ]]; then
    run_step "isa-rv32" "isa-rv32" XLEN=32 DUMPWAVE="${DUMPWAVE}" TESTCASE="${SMOKE_TESTCASE}" test_all >"${results_isa32_file}" &
    pid_isa32=$!
    run_step "isa-rv64" "isa-rv64" XLEN=64 DUMPWAVE="${DUMPWAVE}" TESTCASE="${SMOKE_TESTCASE}" test_all >"${results_isa64_file}" &
    pid_isa64=$!
    wait "${pid_isa32}"
    wait "${pid_isa64}"
else
    run_step "isa-rv32" "isa-rv32" XLEN=32 DUMPWAVE="${DUMPWAVE}" TESTCASE="${SMOKE_TESTCASE}" test_all >"${results_isa32_file}"
    run_step "isa-rv64" "isa-rv64" XLEN=64 DUMPWAVE="${DUMPWAVE}" TESTCASE="${SMOKE_TESTCASE}" test_all >"${results_isa64_file}"
fi

mapfile -t results < <(cat "${results_isa32_file}" "${results_isa64_file}")

coremark_log="$(mktemp /tmp/coremark_check_XXXXXX.log)"
{
    echo "[run] coremark-check"
    echo "[dir] /tmp (internal compare artifacts)"
    env COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE}" COREMARK_TIMING_MODE="${COREMARK_TIMING_MODE}" COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" DUMPWAVE="${DUMPWAVE}" "${MAKE_BIN}" -C "${SIM_ROOT_DIR}" coremark_check
} >"${coremark_log}" 2>&1

instret_log=""
if [[ "${SMOKE_RUN_INSTRET}" == "1" ]]; then
    instret_row="$(
        run_coremark_step "coremark-rv64-instret" \
            "instret-rv64" \
            XLEN=64 \
            DUMPWAVE="${DUMPWAVE}" \
            COREMARK_ITERATIONS="${COREMARK_ITERATIONS}" \
            COREMARK_RV64_PROFILE="${COREMARK_RV64_PROFILE}" \
            COREMARK_TIMING_MODE=instret \
            COREMARK_USE_RV64_FAST_CYCLE_READ="${COREMARK_USE_RV64_FAST_CYCLE_READ}" \
            COREMARK_TIMING_DISABLE_INTERRUPTS="${COREMARK_TIMING_DISABLE_INTERRUPTS}" \
            COREMARK_EXTRA_CCFLAGS="${COREMARK_EXTRA_CCFLAGS}" \
            coremark
    )"
    IFS='|' read -r _instret_label instret_log <<<"${instret_row}"
fi

printf '%-16s %s\n' "step" "log"
printf '%-16s %s\n' "----" "---"
for row in "${results[@]}"; do
    IFS='|' read -r label log_file <<<"${row}"
    printf '%-16s %s\n' "${label}" "${log_file}"
done
printf '%-16s %s\n' "coremark-check" "${coremark_log}"
if [[ -n "${instret_log}" ]]; then
    printf '%-16s %s\n' "instret-rv64" "${instret_log}"
fi
