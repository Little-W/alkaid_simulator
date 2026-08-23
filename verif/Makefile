SHELL := /bin/bash
.SHELLFLAGS := -e -o pipefail -c
.DEFAULT_GOAL := all

VERIF_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
ROOT := $(abspath $(VERIF_DIR)/..)
CASE_MANAGER := python3 $(VERIF_DIR)/scripts/verif_case_manager.py
REGRESSION_MANAGER := python3 $(VERIF_DIR)/scripts/verif_regression.py
REGRESSION_PLAN_MANAGER := python3 $(VERIF_DIR)/scripts/regression_task_plan.py
REGRESSION_OUTPUT_MANAGER := python3 $(VERIF_DIR)/scripts/run_regression.py
BUG_REGRESSION_MANAGER := python3 $(VERIF_DIR)/scripts/run_bug_regression_gate.py

PIPELINE_STAGES ?= 5
REGRESSION_STAGES ?= 3 4 5
VERIF_BUILD_ROOT ?= $(ROOT)/build/verif
PARALLEL_JOBS ?= $(shell nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)
REGRESSION_VERBOSE ?= 0
REGRESSION_RESUME ?= 0
REGRESSION_LOG ?= $(ROOT)/build/verif/run_regression.log
REGRESSION_TASK_PLAN ?= $(ROOT)/build/verif/run_regression-task-plan.json
REGRESSION_STATE ?= $(ROOT)/build/verif/run_regression-state.json
REGRESSION_COV_LOG ?= $(ROOT)/build/verif/run_regression_cov.log
REGRESSION_COV_TASK_PLAN ?= $(ROOT)/build/verif/run_regression_cov-task-plan.json
REGRESSION_COV_STATE ?= $(ROOT)/build/verif/run_regression_cov-state.json
REGRESSION_COV_MIN_LOG ?= $(ROOT)/build/verif/run_regression_cov_min.log
REGRESSION_COV_MIN_TASK_PLAN ?= $(ROOT)/build/verif/run_regression_cov_min-task-plan.json
REGRESSION_COV_MIN_STATE ?= $(ROOT)/build/verif/run_regression_cov_min-state.json
RUN_CASE_SELECTORS := $(filter-out run_case,$(MAKECMDGOALS))
RUN_CASE_ARGS = $(foreach selector,$(RUN_CASE_SELECTORS),--case "$(selector)")
VERBOSE_OPTION = $(if $(filter 1 true yes,$(REGRESSION_VERBOSE)),--verbose,)
RESUME_OPTION = $(if $(filter 1 true yes,$(REGRESSION_RESUME)),--resume,)

GLOBAL_TARGETS := \
	all module-coverage unit-regress unit-coverage \
	coverage-directed-regress coverage-directed-coverage non-dead-line-coverage \
	riscv-dv-system-coverage \
	program-limit program-limit-pipelines \
	program-asm program-asm-pipelines \
	program-isa program-isa-pipelines \
	program-sort-matrix program-sort-pipelines \
	program-boundary-matrix program-boundary-pipelines \
	program-compiler-matrix program-compiler-matrix-pipelines \
	module-system-coverage module-system-merge-existing \
	module-system-waiver-refresh module-system-coverage-verdi \
	pipeline-module-coverage pipeline-system-coverage \
	pipeline-soc-reference-coverage pipeline-multi-collection \
	pipeline-collection \
	merge_profile_multi merge_all_vdb merge-soc-existing merge-all-existing \
	merge_soc merge_all \
	merge-all-verdi merge-soc-verdi merge-soc-raw-verdi clean-generated

VERDI_PROFILE_TARGETS := \
	merge-p3-soc-raw-verdi merge-p3-soc-verdi \
	merge-p4-soc-raw-verdi merge-p4-soc-verdi \
	merge-p5-soc-raw-verdi merge-p5-soc-verdi

.PHONY: list_case run_case run_regression run_regression_cov run_regression_cov_min \
	bug-regression-list bug-regression-rtl bug-regression-program \
	bug-regression-system bug-regression-targeted bug-regression-gate \
	$(GLOBAL_TARGETS) $(VERDI_PROFILE_TARGETS)

list_case:
	@$(CASE_MANAGER) list

run_case:
	@if [[ -z "$(strip $(RUN_CASE_SELECTORS))" ]]; then \
		echo "ERROR: 请在 run_case 后填写用例编号或名称；可先执行 list_case。" >&2; \
		exit 2; \
	fi
	@$(CASE_MANAGER) run $(RUN_CASE_ARGS) \
		--build-root "$(VERIF_BUILD_ROOT)" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

bug-regression-list:
	@$(BUG_REGRESSION_MANAGER) --list

bug-regression-rtl:
	@$(BUG_REGRESSION_MANAGER) --group rtl \
		--build-root "$(VERIF_BUILD_ROOT)/bug-regression" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

bug-regression-program:
	@$(BUG_REGRESSION_MANAGER) --group program \
		--build-root "$(VERIF_BUILD_ROOT)/bug-regression" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

bug-regression-system:
	@$(BUG_REGRESSION_MANAGER) --group system \
		--build-root "$(VERIF_BUILD_ROOT)/bug-regression" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

bug-regression-targeted:
	@$(BUG_REGRESSION_MANAGER) --group rtl --group program \
		--build-root "$(VERIF_BUILD_ROOT)/bug-regression" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

bug-regression-gate:
	@$(BUG_REGRESSION_MANAGER) --group all \
		--build-root "$(VERIF_BUILD_ROOT)/bug-regression" \
		--jobs "$(PARALLEL_JOBS)" \
		$(if $(filter 1 true yes,$(RUN_CASE_VERBOSE)),--verbose,) \
		$(if $(filter 1 true yes,$(RUN_CASE_DRY_RUN)),--dry-run,)

# run_case 后面的附加内容表示用例选择值，不会被构建程序解释为其它目标。
ifneq ($(filter run_case,$(MAKECMDGOALS)),)
.DEFAULT:
	@:
endif

$(GLOBAL_TARGETS):
	@$(REGRESSION_MANAGER) $@ \
		--pipeline-stages "$(PIPELINE_STAGES)" \
		--stages "$(REGRESSION_STAGES)" \
		--build-root "$(VERIF_BUILD_ROOT)" \
		--jobs "$(PARALLEL_JOBS)" \
		$(VERBOSE_OPTION)

merge-p3-soc-raw-verdi:
	@$(REGRESSION_MANAGER) merge-soc-raw-verdi --pipeline-stages 3 \
		--build-root "$(ROOT)/build/verif/pipelines/p3"

merge-p3-soc-verdi:
	@$(REGRESSION_MANAGER) merge-soc-verdi --pipeline-stages 3 \
		--build-root "$(ROOT)/build/verif/pipelines/p3"

merge-p4-soc-raw-verdi:
	@$(REGRESSION_MANAGER) merge-soc-raw-verdi --pipeline-stages 4 \
		--build-root "$(ROOT)/build/verif/pipelines/p4"

merge-p4-soc-verdi:
	@$(REGRESSION_MANAGER) merge-soc-verdi --pipeline-stages 4 \
		--build-root "$(ROOT)/build/verif/pipelines/p4"

merge-p5-soc-raw-verdi:
	@$(REGRESSION_MANAGER) merge-soc-raw-verdi --pipeline-stages 5 \
		--build-root "$(ROOT)/build/verif/pipelines/p5"

merge-p5-soc-verdi:
	@$(REGRESSION_MANAGER) merge-soc-verdi --pipeline-stages 5 \
		--build-root "$(ROOT)/build/verif/pipelines/p5"

run_regression:
	@$(REGRESSION_PLAN_MANAGER) \
		--output "$(REGRESSION_TASK_PLAN)" \
		--stages "$(REGRESSION_STAGES)"
	@REGRESSION_TASK_EVENTS=1 $(REGRESSION_OUTPUT_MANAGER) \
		--log "$(REGRESSION_LOG)" \
		--plan "$(REGRESSION_TASK_PLAN)" \
		--state "$(REGRESSION_STATE)" \
		$(RESUME_OPTION) \
		$(VERBOSE_OPTION) -- \
		$(REGRESSION_MANAGER) run-regression \
			--stages "$(REGRESSION_STAGES)" \
			--jobs "$(PARALLEL_JOBS)" \
			$(VERBOSE_OPTION)

run_regression_cov:
	@$(REGRESSION_PLAN_MANAGER) \
		--output "$(REGRESSION_COV_TASK_PLAN)" \
		--stages "$(REGRESSION_STAGES)" \
		--coverage
	@REGRESSION_TASK_EVENTS=1 $(REGRESSION_OUTPUT_MANAGER) \
		--log "$(REGRESSION_COV_LOG)" \
		--plan "$(REGRESSION_COV_TASK_PLAN)" \
		--state "$(REGRESSION_COV_STATE)" \
		$(RESUME_OPTION) \
		$(VERBOSE_OPTION) -- \
		$(REGRESSION_MANAGER) run-regression-cov \
			--stages "$(REGRESSION_STAGES)" \
			--jobs "$(PARALLEL_JOBS)" \
			$(VERBOSE_OPTION)

run_regression_cov_min:
	@$(REGRESSION_PLAN_MANAGER) \
		--output "$(REGRESSION_COV_MIN_TASK_PLAN)" \
		--stages "$(REGRESSION_STAGES)" \
		--coverage-min
	@resume_option=""; \
	if [[ -f "$(REGRESSION_COV_MIN_STATE)" ]]; then resume_option="--resume"; fi; \
	REGRESSION_TASK_EVENTS=1 $(REGRESSION_OUTPUT_MANAGER) \
		--log "$(REGRESSION_COV_MIN_LOG)" \
		--plan "$(REGRESSION_COV_MIN_TASK_PLAN)" \
		--state "$(REGRESSION_COV_MIN_STATE)" \
		$$resume_option \
		$(VERBOSE_OPTION) -- \
		$(REGRESSION_MANAGER) run-regression-cov-min \
			--stages "$(REGRESSION_STAGES)" \
			--jobs "$(PARALLEL_JOBS)" \
			$(VERBOSE_OPTION)
