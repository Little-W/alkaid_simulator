#!/usr/bin/env python3
"""Tests for the repaired-defect must-pass regression runner."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
SCRIPTS = ROOT / "verif/scripts"
sys.path.insert(0, str(SCRIPTS))

import run_bug_regression_gate  # noqa: E402


class BugRegressionGateTest(unittest.TestCase):
    def test_default_manifest_has_stable_unique_selectors(self) -> None:
        manifest = run_bug_regression_gate.load_manifest(
            run_bug_regression_gate.DEFAULT_MANIFEST
        )
        selectors = run_bug_regression_gate.selectors_for_groups(
            manifest, ["all"]
        )
        names = [selector for selector, _ in selectors]
        self.assertEqual(len(names), 45)
        self.assertEqual(len(names), len(set(names)))
        self.assertIn(
            "p5/module/directed/clint_resolved_branch_irq", names
        )
        self.assertIn(
            "p5/system/multicore/rtthread_coremark_fair_compare", names
        )

    def test_unknown_group_is_rejected(self) -> None:
        manifest = run_bug_regression_gate.load_manifest(
            run_bug_regression_gate.DEFAULT_MANIFEST
        )
        with self.assertRaises(run_bug_regression_gate.GateConfigurationError):
            run_bug_regression_gate.selectors_for_groups(
                manifest, ["missing"]
            )

    def test_duplicate_selector_is_rejected(self) -> None:
        manifest = {
            "schema": run_bug_regression_gate.EXPECTED_SCHEMA,
            "groups": {
                "first": {
                    "cases": [{"id": "module/example", "profiles": [5]}]
                },
                "second": {
                    "cases": [{"id": "module/example", "profiles": [5]}]
                },
            },
        }
        with self.assertRaises(run_bug_regression_gate.GateConfigurationError):
            run_bug_regression_gate.selectors_for_groups(manifest, ["all"])

    def test_wrong_schema_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory_text:
            path = Path(directory_text) / "gate.json"
            path.write_text(json.dumps({"schema": "wrong"}), encoding="utf-8")
            with self.assertRaises(
                run_bug_regression_gate.GateConfigurationError
            ):
                run_bug_regression_gate.load_manifest(path)


if __name__ == "__main__":
    unittest.main()
