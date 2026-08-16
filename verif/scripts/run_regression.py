#!/usr/bin/env python3
"""运行完整回归，并提供简洁终端输出、续跑状态和完整日志。"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
from typing import Any


SUMMARY_RE = re.compile(
    r"(?:\bFAIL(?=[:\s]|$))|(?:Error-|error:)|make\[[0-9]+\].*\*\*\*",
    re.IGNORECASE,
)
TASK_EVENT_RE = re.compile(
    r"^\s*REGRESSION_TASK_(RUN|PASS|FAIL):\s+"
    r"([A-Za-z0-9][A-Za-z0-9_.\-/]*)(?:\s+(.*?))?\s*$",
    re.IGNORECASE,
)
HEX_DIGEST_RE = re.compile(r"^[0-9a-f]{64}$")


class RegressionFrontendError(RuntimeError):
    """表示任务计划或续跑状态不能用于当前回归。"""


@dataclass(frozen=True)
class TaskPlan:
    """保存任务顺序和用于核对续跑状态的摘要。"""

    identifiers: tuple[str, ...]
    categories: dict[str, str]
    plan_digest: str
    input_digest: str
    profiles: tuple[int, ...]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--plan", type=Path, required=True)
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.command[:1] == ["--"]:
        args.command = args.command[1:]
    if not args.command:
        parser.error("a child command is required after --")
    return args


def timestamp() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def terminate_process_group(process: subprocess.Popen[str]) -> None:
    """终止回归协调程序及其仍在运行的仿真子进程。"""

    if process.poll() is not None:
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        process.wait(timeout=10)
        return
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        return
    process.wait(timeout=10)


def load_task_plan(path: Path) -> TaskPlan:
    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RegressionFrontendError(
            f"cannot read regression task plan {path}: {error}"
        ) from error
    if (
        not isinstance(contents, dict)
        or contents.get("schema") != "alkaid.regression-task-plan.v1"
    ):
        raise RegressionFrontendError(
            f"regression task plan {path} has an unsupported schema"
        )
    tasks = contents.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise RegressionFrontendError(f"regression task plan {path} has no tasks")
    identifiers: list[str] = []
    categories: dict[str, str] = {}
    for task in tasks:
        task_id = task.get("id") if isinstance(task, dict) else None
        category = task.get("category") if isinstance(task, dict) else None
        if not isinstance(task_id, str) or not TASK_EVENT_RE.fullmatch(
            f"REGRESSION_TASK_PASS: {task_id}"
        ):
            raise RegressionFrontendError(
                f"regression task plan {path} has invalid task ID {task_id!r}"
            )
        if not isinstance(category, str) or not category:
            raise RegressionFrontendError(
                f"regression task plan {path} has invalid category for {task_id!r}"
            )
        identifiers.append(task_id)
        categories[task_id] = category
    duplicates = sorted(
        task_id for task_id in set(identifiers) if identifiers.count(task_id) > 1
    )
    if duplicates:
        raise RegressionFrontendError(
            "regression task plan has duplicate tasks: " + ", ".join(duplicates)
        )
    plan_digest = contents.get("plan_digest")
    input_digest = contents.get("input_digest")
    profiles = contents.get("profiles")
    if not isinstance(plan_digest, str) or not HEX_DIGEST_RE.fullmatch(plan_digest):
        raise RegressionFrontendError("regression task plan has no valid plan digest")
    if not isinstance(input_digest, str) or not HEX_DIGEST_RE.fullmatch(input_digest):
        raise RegressionFrontendError("regression task plan has no valid input digest")
    if (
        not isinstance(profiles, list)
        or not profiles
        or any(profile not in (3, 4, 5) for profile in profiles)
    ):
        raise RegressionFrontendError("regression task plan has invalid profiles")
    return TaskPlan(
        identifiers=tuple(identifiers),
        categories=categories,
        plan_digest=plan_digest,
        input_digest=input_digest,
        profiles=tuple(profiles),
    )


def atomic_write_json(path: Path, contents: dict[str, Any]) -> None:
    """在同一目录中完成状态文件替换，避免中断留下不完整内容。"""

    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    with temporary.open("w", encoding="utf-8") as output:
        json.dump(contents, output, indent=2, ensure_ascii=False)
        output.write("\n")
        output.flush()
        os.fsync(output.fileno())
    os.replace(temporary, path)


def fresh_state(plan: TaskPlan) -> dict[str, Any]:
    return {
        "schema": "alkaid.regression-state.v1",
        "created_at": timestamp(),
        "updated_at": timestamp(),
        "plan_digest": plan.plan_digest,
        "input_digest": plan.input_digest,
        "profiles": list(plan.profiles),
        "passed_tasks": [],
        "failed_tasks": [],
        "complete": False,
    }


def load_state(
    path: Path, plan: TaskPlan, *, allow_input_change: bool = False
) -> dict[str, Any]:
    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RegressionFrontendError(
            f"cannot read regression state {path}: {error}"
        ) from error
    if (
        not isinstance(contents, dict)
        or contents.get("schema") != "alkaid.regression-state.v1"
    ):
        raise RegressionFrontendError(
            f"regression state {path} has an unsupported schema"
        )
    plan_changed = contents.get("plan_digest") != plan.plan_digest
    if plan_changed and not allow_input_change:
        raise RegressionFrontendError(
            "regression inputs or selected profiles changed; start without "
            "REGRESSION_RESUME=1"
        )
    passed = contents.get("passed_tasks")
    failed = contents.get("failed_tasks")
    if not isinstance(passed, list) or any(not isinstance(item, str) for item in passed):
        raise RegressionFrontendError("regression state has invalid passed_tasks")
    if not isinstance(failed, list) or any(not isinstance(item, str) for item in failed):
        raise RegressionFrontendError("regression state has invalid failed_tasks")
    stored_profiles = contents.get("profiles")
    if stored_profiles != list(plan.profiles):
        raise RegressionFrontendError(
            "regression profiles changed; start without REGRESSION_RESUME=1"
        )
    unknown = sorted((set(passed) | set(failed)).difference(plan.identifiers))
    if unknown:
        raise RegressionFrontendError(
            "regression state contains unknown tasks: " + summarize(unknown)
        )
    if plan_changed:
        print(
            "WARNING: regression inputs changed; preserving known task status "
            "and rerunning unfinished tasks.",
            file=sys.stderr,
        )
    return contents


def summarize(task_ids: list[str], limit: int = 8) -> str:
    head = ",".join(task_ids[:limit])
    return f"{head},...(+{len(task_ids) - limit})" if len(task_ids) > limit else head


def show_progress(
    done: int,
    total: int,
    *,
    passed: int,
    failed: int,
    active: int,
    final: bool = False,
    final_failed: bool = False,
) -> None:
    filled = min(20, 20 * done // max(1, total))
    bar = "#" * filled + "." * (20 - filled)
    if final and not final_failed and done == total and failed == 0:
        label = f"PASS {done}/{total}"
    elif final:
        label = f"FAIL done={done}/{total} pass={passed} fail={failed}"
    else:
        label = (
            f"done={done}/{total} pass={passed} fail={failed} active={active}"
        )
    print(f"\rREGRESSION_PROGRESS [{bar}] {label}", end="", flush=True)


def main() -> int:
    args = parse_args()
    plan_path = args.plan.resolve()
    state_path = args.state.resolve()
    log_path = args.log.resolve()
    try:
        plan = load_task_plan(plan_path)
        state = (
            load_state(state_path, plan, allow_input_change=True)
            if args.resume
            else fresh_state(plan)
        )
    except RegressionFrontendError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 2

    planned = set(plan.identifiers)
    passed_tasks = {
        task_id
        for task_id in state.get("passed_tasks", [])
        if plan.categories.get(task_id) != "merge"
    }
    failed_tasks: set[str] = set()
    task_status = {task_id: "PASS" for task_id in passed_tasks}
    running_tasks: set[str] = set()
    unexpected_tasks: set[str] = set()
    progress_visible = False

    def persist(*, complete: bool = False) -> None:
        state["updated_at"] = timestamp()
        state["passed_tasks"] = [
            task_id for task_id in plan.identifiers if task_id in passed_tasks
        ]
        state["failed_tasks"] = [
            task_id for task_id in plan.identifiers if task_id in failed_tasks
        ]
        state["complete"] = complete and len(passed_tasks) == len(plan.identifiers)
        atomic_write_json(state_path, state)

    def clear_progress() -> None:
        nonlocal progress_visible
        if progress_visible:
            print("\r" + " " * 160 + "\r", end="", flush=True)
            progress_visible = False

    def update_progress() -> None:
        nonlocal progress_visible
        show_progress(
            len(task_status),
            len(plan.identifiers),
            passed=sum(status == "PASS" for status in task_status.values()),
            failed=sum(status == "FAIL" for status in task_status.values()),
            active=len(running_tasks),
        )
        progress_visible = True

    def emit(line: str) -> None:
        clear_progress()
        print(line.rstrip(), flush=True)
        update_progress()

    persist()
    update_progress()
    environment = os.environ.copy()
    if args.resume:
        environment["REGRESSION_RESUME"] = "1"
        environment["REGRESSION_RESUME_STATE"] = str(state_path)
    else:
        environment.pop("REGRESSION_RESUME", None)
        environment.pop("REGRESSION_RESUME_STATE", None)

    log_path.parent.mkdir(parents=True, exist_ok=True)
    mode = "a" if args.resume else "w"
    with log_path.open(mode, encoding="utf-8") as log:
        log.write(
            f"\n+ regression resume={int(args.resume)} command="
            + " ".join(args.command)
            + "\n"
        )
        log.flush()
        process = subprocess.Popen(
            args.command,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            env=environment,
            start_new_session=True,
        )
        assert process.stdout is not None
        interrupted = False
        try:
            for line in process.stdout:
                log.write(line)
                log.flush()
                event = TASK_EVENT_RE.match(line)
                if event:
                    status = event.group(1).upper()
                    task_id = event.group(2)
                    detail = event.group(3) or ""
                    if task_id not in planned:
                        unexpected_tasks.add(task_id)
                        if not args.verbose:
                            emit(f"FAIL: unexpected regression task {task_id}")
                        continue
                    if status == "RUN":
                        if task_id in passed_tasks:
                            passed_tasks.remove(task_id)
                            task_status.pop(task_id, None)
                            persist()
                        running_tasks.add(task_id)
                        if not args.verbose:
                            update_progress()
                        continue
                    running_tasks.discard(task_id)
                    task_status[task_id] = status
                    if status == "PASS":
                        passed_tasks.add(task_id)
                        failed_tasks.discard(task_id)
                    else:
                        failed_tasks.add(task_id)
                        passed_tasks.discard(task_id)
                    persist()
                    if args.verbose:
                        print(line, end="", flush=True)
                    else:
                        suffix = f" {detail}" if detail else ""
                        emit(f"{status}: {task_id}{suffix}")
                    continue
                if args.verbose:
                    print(line, end="", flush=True)
                elif SUMMARY_RE.search(line):
                    emit(line)
            return_code = process.wait()
        except KeyboardInterrupt:
            interrupted = True
            terminate_process_group(process)
            return_code = 130
            log.write("FAIL: regression interrupted by user\n")
            log.flush()
        except BaseException:
            terminate_process_group(process)
            raise

    clear_progress()
    missing_tasks = [
        task_id for task_id in plan.identifiers if task_id not in task_status
    ]
    failed_now = [
        task_id for task_id in plan.identifiers if task_status.get(task_id) == "FAIL"
    ]
    final_failed = bool(return_code or missing_tasks or failed_now or unexpected_tasks)
    show_progress(
        len(task_status),
        len(plan.identifiers),
        passed=sum(status == "PASS" for status in task_status.values()),
        failed=sum(status == "FAIL" for status in task_status.values()),
        active=0,
        final=True,
        final_failed=final_failed,
    )
    print()
    if interrupted:
        print("FAIL: regression interrupted; unfinished tasks remain available for resume")
    if return_code:
        print(f"FAIL: regression command exited with status {return_code}; log={log_path}")
    if failed_now:
        print(f"FAIL: failed_tasks={summarize(failed_now)}")
    if missing_tasks:
        print(f"FAIL: missing_tasks={summarize(missing_tasks)}")
    if unexpected_tasks:
        print(f"FAIL: unexpected_tasks={summarize(sorted(unexpected_tasks))}")
    if not final_failed:
        print(
            f"PASS: regression completed; tasks={len(plan.identifiers)}/"
            f"{len(plan.identifiers)}; log={log_path}; state={state_path}"
        )
    persist(complete=not final_failed)
    return return_code or int(final_failed)


if __name__ == "__main__":
    raise SystemExit(main())
