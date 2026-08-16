SHELL := /bin/bash
.SHELLFLAGS := -e -o pipefail -c
.DEFAULT_GOAL := all

VERIF_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
ROOT := $(abspath $(VERIF_DIR)/..)
CASE_MANAGER := python3 $(VERIF_DIR)/scripts/verif_case_manager.py
REGRESSION_MANAGER := python3 $(VERIF_DIR)/scripts/verif_regression.py
PIPELINE_PLAN_MANAGER := python3 $(VERIF_DIR)/scripts/pipeline_task_plan.py
PIPELINE_OUTPUT_MANAGER := python3 $(VERIF_DIR)/scripts/run_pipeline_coverage.py

PIPELINE_STAGES ?= 5
PIPELINE_COVERAGE_STAGES ?= 3 4 5
VERIF_BUILD_ROOT ?= $(ROOT)/build/verif
PARALLEL_JOBS ?= $(shell nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)
PIPELINE_VERBOSE ?= 0
PIPELINE_LOG ?= $(ROOT)/build/verif/pipeline-coverage.log
PIPELINE_TASK_PLAN ?= $(ROOT)/build/verif/pipeline-coverage-task-plan.json
RUN_CASE_SELECTORS := $(filter-out run_case,$(MAKECMDGOALS))
RUN_CASE_ARGS = $(foreach selector,$(RUN_CASE_SELECTORS),--case "$(selector)")
VERBOSE_OPTION = $(if $(filter 1 true yes,$(PIPELINE_VERBOSE)),--verbose,)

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
	merge_soc merge_all pipeline-coverage-merge \
	merge-all-verdi merge-soc-verdi merge-soc-raw-verdi clean-generated

.PHONY: list_case run_case pipeline-coverage $(GLOBAL_TARGETS)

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

# run_case 后面的附加内容表示用例选择值，不会被构建程序解释为其它目标。
ifneq ($(filter run_case,$(MAKECMDGOALS)),)
.DEFAULT:
	@:
endif

$(GLOBAL_TARGETS):
	@$(REGRESSION_MANAGER) $@ \
		--pipeline-stages "$(PIPELINE_STAGES)" \
		--stages "$(PIPELINE_COVERAGE_STAGES)" \
		--build-root "$(VERIF_BUILD_ROOT)" \
		--jobs "$(PARALLEL_JOBS)" \
		$(VERBOSE_OPTION)

pipeline-coverage:
	@$(PIPELINE_PLAN_MANAGER) \
		--output "$(PIPELINE_TASK_PLAN)" \
		--stages "$(PIPELINE_COVERAGE_STAGES)"
	@PIPELINE_TASK_EVENTS=1 $(PIPELINE_OUTPUT_MANAGER) \
		--log "$(PIPELINE_LOG)" \
		--plan "$(PIPELINE_TASK_PLAN)" \
		$(VERBOSE_OPTION) -- \
		$(REGRESSION_MANAGER) pipeline-coverage-run \
			--stages "$(PIPELINE_COVERAGE_STAGES)" \
			--jobs "$(PARALLEL_JOBS)" \
			$(VERBOSE_OPTION)
