#!/usr/bin/env python3
"""验证回归任务计划以及结构化续跑状态。"""

from __future__ import annotations

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest


ROOT = Path(__file__).resolve().parents[3]
SCRIPTS = ROOT / "verif/scripts"
sys.path.insert(0, str(SCRIPTS))

import regression_task_plan  # noqa: E402
import verif_regression  # noqa: E402


class RegressionControlTest(unittest.TestCase):
    def test_passing_rtl_manifest_requires_current_input_digest(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            vdb = directory / "test.vdb"
            vdb.mkdir()
            manifest_path = directory / "manifest.json"
            manifest_path.write_text(
                json.dumps(
                    {
                        "schema": "alkaid.rtl-case-result.v1",
                        "status": "PASS",
                        "case_id": "module/example",
                        "profile": 5,
                        "input_sha256": "a" * 64,
                        "outputs": {"test_vdb": str(vdb)},
                    }
                ),
                encoding="utf-8",
            )
            self.assertIsNotNone(
                verif_regression.read_passing_rtl_manifest(
                    manifest_path,
                    case_id="module/example",
                    profile=5,
                    input_digest="a" * 64,
                )
            )
            self.assertIsNone(
                verif_regression.read_passing_rtl_manifest(
                    manifest_path,
                    case_id="module/example",
                    profile=5,
                    input_digest="b" * 64,
                )
            )

    def test_interrupt_terminates_regression_child(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            plan_path = directory / "plan.json"
            state_path = directory / "state.json"
            log_path = directory / "run.log"
            child_path = directory / "child.py"
            marker_path = directory / "child.pid"
            plan_path.write_text(
                json.dumps(
                    {
                        "schema": "alkaid.regression-task-plan.v1",
                        "profiles": [3],
                        "input_digest": "a" * 64,
                        "plan_digest": "b" * 64,
                        "tasks": [
                            {
                                "id": "p3/program/wait",
                                "category": "program",
                                "label": "wait",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            child_path.write_text(
                textwrap.dedent(
                    """
                    import os
                    from pathlib import Path
                    import sys
                    import time

                    Path(sys.argv[1]).write_text(str(os.getpid()))
                    time.sleep(60)
                    """
                ),
                encoding="utf-8",
            )
            process = subprocess.Popen(
                [
                    sys.executable,
                    str(SCRIPTS / "run_regression.py"),
                    "--log",
                    str(log_path),
                    "--state",
                    str(state_path),
                    "--plan",
                    str(plan_path),
                    "--",
                    sys.executable,
                    str(child_path),
                    str(marker_path),
                ],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
            for _ in range(100):
                if marker_path.is_file():
                    break
                time.sleep(0.05)
            self.assertTrue(marker_path.is_file())
            child_pid = int(marker_path.read_text(encoding="utf-8"))
            process.send_signal(signal.SIGINT)
            output, _ = process.communicate(timeout=15)
            self.assertEqual(process.returncode, 130, output)
            self.assertIn("regression interrupted", output)
            with self.assertRaises(ProcessLookupError):
                os.kill(child_pid, 0)

    def test_coverage_plan_adds_only_collection_and_merge_tasks(self) -> None:
        basic = regression_task_plan.build_profile_tasks(
            3, include_coverage=False
        )
        coverage = regression_task_plan.build_profile_tasks(
            3, include_coverage=True
        )
        memory_tasks = [
            task for task in basic if task["category"] == "memory"
        ]
        self.assertEqual(len(memory_tasks), 9)
        extra = [task["id"] for task in coverage[len(basic) :]]
        self.assertEqual(
            extra,
            ["p3/soc/reference", "p3/merge/soc", "p3/merge/multi"],
        )

    def test_coverage_min_plan_keeps_one_random_iteration(self) -> None:
        tasks = regression_task_plan.build_profile_tasks(
            3,
            include_coverage=True,
            coverage_min=True,
        )
        identifiers = [task["id"] for task in tasks]
        self.assertEqual(len(tasks), 179)
        self.assertIn(
            "p3/system/riscv_dv/rv32_arithmetic_basic_0", identifiers
        )
        self.assertNotIn(
            "p3/system/riscv_dv/rv32_arithmetic_basic_1", identifiers
        )
        self.assertFalse(
            any("/program/sort/" in identifier for identifier in identifiers)
        )
        self.assertFalse(
            any(
                "/program/boundary/O" in identifier
                for identifier in identifiers
            )
        )
        self.assertIn(
            "p3/program/boundary/extra/alu_branch_edges", identifiers
        )

    def test_coverage_min_program_manifests_exclude_compiler_matrices(self) -> None:
        build_root = Path("/tmp/alkaid-regression-control-p5-min")
        manifests = verif_regression.program_manifests(
            build_root,
            5,
            coverage_min=True,
        )
        relative = [str(path.relative_to(build_root)) for path in manifests]
        self.assertEqual(len(relative), 9)
        self.assertFalse(any(path.startswith("programs/sort/") for path in relative))
        self.assertFalse(
            any(
                path.startswith("programs/boundary/O")
                for path in relative
            )
        )
        self.assertIn(
            "programs/boundary/x0_load_commit_id/manifest.json",
            relative,
        )
        self.assertIn(
            "programs/asm/rv32_misaligned/manifest.json",
            relative,
        )
        self.assertIn(
            "programs/boundary/extra_bitmanip/manifest.json",
            relative,
        )

    def test_coverage_min_riscv_dv_uses_one_iteration(self) -> None:
        captured: list[str] = []
        original = verif_regression.run_command

        def capture(command: list[str], **_kwargs: object) -> None:
            captured.extend(command)

        verif_regression.run_command = capture
        try:
            verif_regression.run_riscv_dv(
                5,
                Path("/tmp/alkaid-regression-control-p5-min"),
                False,
                iterations=1,
            )
        finally:
            verif_regression.run_command = original
        option_index = captured.index("--iterations")
        self.assertEqual(captured[option_index + 1], "1")

    def test_bitmanip_assembly_uses_enabled_compiler_architecture(self) -> None:
        command = verif_regression.program_command(
            profile=3,
            build_root=Path("/tmp/alkaid-regression-control-p3-bitmanip"),
            suite_kind="asm_bitmanip",
            compile_only=True,
        )
        option_index = command.index("--arch")
        self.assertEqual(
            command[option_index + 1],
            "rv32im_zicsr_zifencei_zba_zbb_zbs_zbc",
        )

    def test_profile_merge_receives_memory_result_manifest(self) -> None:
        captured: list[str] = []
        original = verif_regression.run_command

        def capture(command: list[str], **_kwargs: object) -> None:
            captured.extend(command)

        verif_regression.run_command = capture
        try:
            build_root = Path("/tmp/alkaid-regression-control-p3")
            verif_regression.merge_profile(3, build_root, "multi", False)
        finally:
            verif_regression.run_command = original
        option_index = captured.index("--memory-manifest")
        self.assertEqual(
            captured[option_index + 1],
            str(build_root / "coverage/memory_path_cases/manifest.json"),
        )

    def test_coverage_min_profile_merge_uses_independent_output(self) -> None:
        captured: list[str] = []
        original = verif_regression.run_command

        def capture(command: list[str], **_kwargs: object) -> None:
            captured.extend(command)

        verif_regression.run_command = capture
        try:
            build_root = Path("/tmp/alkaid-regression-control-p5-min")
            verif_regression.merge_profile(
                5,
                build_root,
                "multi",
                False,
                coverage_min=True,
            )
        finally:
            verif_regression.run_command = original
        output_index = captured.index("--output")
        self.assertEqual(
            captured[output_index + 1],
            str(build_root / "coverage/module_system_min"),
        )
        self.assertIn("--coverage-min", captured)
        self.assertIn("--require-coverage-min-programs", captured)
        self.assertNotIn("--require-complete-program-matrix", captured)

    def test_coverage_min_cross_profile_merge_uses_independent_roots(self) -> None:
        captured: list[str] = []
        original = verif_regression.run_command

        def capture(command: list[str], **_kwargs: object) -> None:
            captured.extend(command)

        verif_regression.run_command = capture
        try:
            verif_regression.merge_all(False, coverage_min=True)
        finally:
            verif_regression.run_command = original
        self.assertIn("--coverage-min", captured)
        self.assertIn(
            str(ROOT / "build/verif/coverage/merge_all_min"), captured
        )
        for profile in (3, 4, 5):
            self.assertIn(
                str(ROOT / f"build/verif/pipelines_cov_min/p{profile}"),
                captured,
            )

    def test_resume_keeps_leaf_pass_and_repeats_merge(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            plan_path = directory / "plan.json"
            state_path = directory / "state.json"
            log_path = directory / "run.log"
            child_path = directory / "child.py"
            tasks = [
                {"id": "p3/program/example", "category": "program", "label": "leaf"},
                {"id": "p3/merge/multi", "category": "merge", "label": "merge"},
            ]
            plan_path.write_text(
                json.dumps(
                    {
                        "schema": "alkaid.regression-task-plan.v1",
                        "profiles": [3],
                        "input_digest": "1" * 64,
                        "plan_digest": "2" * 64,
                        "tasks": tasks,
                    }
                ),
                encoding="utf-8",
            )
            child_path.write_text(
                textwrap.dedent(
                    """
                    import json
                    from pathlib import Path
                    import sys

                    tasks = ("p3/program/example", "p3/merge/multi")
                    state_path = Path(sys.argv[1])
                    state = json.loads(state_path.read_text(encoding="utf-8"))
                    passed = set(state["passed_tasks"])
                    for task_id in tasks:
                        if task_id in passed:
                            continue
                        print(f"REGRESSION_TASK_RUN: {task_id}", flush=True)
                        print(f"REGRESSION_TASK_PASS: {task_id}", flush=True)
                    """
                ),
                encoding="utf-8",
            )
            base_command = [
                sys.executable,
                str(SCRIPTS / "run_regression.py"),
                "--log",
                str(log_path),
                "--state",
                str(state_path),
                "--plan",
                str(plan_path),
            ]
            first = subprocess.run(
                [
                    *base_command,
                    "--",
                    sys.executable,
                    str(child_path),
                    str(state_path),
                ],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(first.returncode, 0, first.stdout)
            self.assertIn("REGRESSION_PROGRESS", first.stdout)

            second = subprocess.run(
                [
                    *base_command,
                    "--resume",
                    "--",
                    sys.executable,
                    str(child_path),
                    str(state_path),
                ],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(second.returncode, 0, second.stdout)
            self.assertNotIn("PASS: p3/program/example", second.stdout)
            self.assertIn("PASS: p3/merge/multi", second.stdout)
            state = json.loads(state_path.read_text(encoding="utf-8"))
            self.assertEqual(state["passed_tasks"], [task["id"] for task in tasks])

    def test_resume_repeats_failed_task_and_skips_passed_task(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            plan_path = directory / "plan.json"
            state_path = directory / "state.json"
            log_path = directory / "run.log"
            child_path = directory / "child.py"
            attempt_path = directory / "attempted"
            tasks = [
                {"id": "p3/program/passed", "category": "program", "label": "passed"},
                {"id": "p3/program/retry", "category": "program", "label": "retry"},
            ]
            plan_path.write_text(
                json.dumps(
                    {
                        "schema": "alkaid.regression-task-plan.v1",
                        "profiles": [3],
                        "input_digest": "3" * 64,
                        "plan_digest": "4" * 64,
                        "tasks": tasks,
                    }
                ),
                encoding="utf-8",
            )
            child_path.write_text(
                textwrap.dedent(
                    """
                    import json
                    from pathlib import Path
                    import sys

                    state_path = Path(sys.argv[1])
                    attempt_path = Path(sys.argv[2])
                    passed = set(json.loads(state_path.read_text())["passed_tasks"])
                    first = "p3/program/passed"
                    retry = "p3/program/retry"
                    if first not in passed:
                        print(f"REGRESSION_TASK_RUN: {first}", flush=True)
                        print(f"REGRESSION_TASK_PASS: {first}", flush=True)
                    if retry not in passed:
                        print(f"REGRESSION_TASK_RUN: {retry}", flush=True)
                        if not attempt_path.exists():
                            attempt_path.write_text("failed")
                            print(f"REGRESSION_TASK_FAIL: {retry}", flush=True)
                            raise SystemExit(1)
                        print(f"REGRESSION_TASK_PASS: {retry}", flush=True)
                    """
                ),
                encoding="utf-8",
            )
            base_command = [
                sys.executable,
                str(SCRIPTS / "run_regression.py"),
                "--log",
                str(log_path),
                "--state",
                str(state_path),
                "--plan",
                str(plan_path),
            ]
            child_command = [
                "--",
                sys.executable,
                str(child_path),
                str(state_path),
                str(attempt_path),
            ]
            first = subprocess.run(
                [*base_command, *child_command],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertNotEqual(first.returncode, 0)
            state = json.loads(state_path.read_text(encoding="utf-8"))
            self.assertEqual(state["passed_tasks"], ["p3/program/passed"])
            self.assertEqual(state["failed_tasks"], ["p3/program/retry"])

            second = subprocess.run(
                [*base_command, "--resume", *child_command],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(second.returncode, 0, second.stdout)
            self.assertNotIn("PASS: p3/program/passed", second.stdout)
            self.assertIn("PASS: p3/program/retry", second.stdout)
            state = json.loads(state_path.read_text(encoding="utf-8"))
            self.assertEqual(state["passed_tasks"], [task["id"] for task in tasks])
            self.assertTrue(state["complete"])

    def test_child_failure_does_not_mark_completed_state_as_pass(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            plan_path = directory / "plan.json"
            state_path = directory / "state.json"
            log_path = directory / "run.log"
            child_path = directory / "child.py"
            plan_path.write_text(
                json.dumps(
                    {
                        "schema": "alkaid.regression-task-plan.v1",
                        "profiles": [3],
                        "input_digest": "5" * 64,
                        "plan_digest": "6" * 64,
                        "tasks": [
                            {
                                "id": "p3/program/example",
                                "category": "program",
                                "label": "example",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            child_path.write_text(
                textwrap.dedent(
                    """
                    print("REGRESSION_TASK_RUN: p3/program/example", flush=True)
                    print("REGRESSION_TASK_PASS: p3/program/example", flush=True)
                    raise SystemExit(7)
                    """
                ),
                encoding="utf-8",
            )
            result = subprocess.run(
                [
                    sys.executable,
                    str(SCRIPTS / "run_regression.py"),
                    "--log",
                    str(log_path),
                    "--state",
                    str(state_path),
                    "--plan",
                    str(plan_path),
                    "--",
                    sys.executable,
                    str(child_path),
                ],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(result.returncode, 7, result.stdout)
            self.assertIn("FAIL done=1/1 pass=1 fail=0", result.stdout)
            self.assertNotIn("PASS 1/1", result.stdout)
            state = json.loads(state_path.read_text(encoding="utf-8"))
            self.assertFalse(state["complete"])


if __name__ == "__main__":
    unittest.main()
