#!/usr/bin/env python3
"""Unit fixtures for the CoreMark gate; these are not benchmark measurements."""

from decimal import Decimal
import importlib.util
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("coremark_gate", ROOT / "scripts/coremark_rv64_cache_gate.py")
GATE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(GATE)


class CoreMarkGateTest(unittest.TestCase):
    # Deliberately minimal parser fixture, kept only in test code. Never emitted
    # by the runner or copied into build/results as purported measured data.
    raw = """
Total ticks      : 314855
Total time (secs): 0.003146
Iterations/Sec   : 317.839707
Iterations       : 1
ERROR! Must execute for at least 10 secs for a valid result!
TIMED_BRANCH_SNAPSHOT: correct=47072 accuracy=91.8729%
[0]crclist       : 0xe714
[0]crcmatrix     : 0x1fd7
[0]crcstate      : 0x8e3a
[0]crcfinal      : 0xe714
[INFO] Program finished. You may now check all results above.
"""
    stats = "\nCACHE_RW_STATS: entries=4096 ways=2 requests=10000 hits=9800 miss=200 bypass=100 replace=2 seq1=3\n"

    def test_floor_passes_without_cache_stats(self):
        result = GATE.parse_output(self.raw)
        self.assertEqual([], GATE.validate(result))
        self.assertEqual("3.17839707", result["iterations_per_mhz"])

    def test_sub_decimal_floor_regression_fails(self):
        result = GATE.parse_output(self.raw.replace("317.839707", "317.839706999"))
        self.assertTrue(any("below" in item for item in GATE.validate(result)))

    def test_testbench_estimate_is_not_score(self):
        result = GATE.parse_output(self.raw + "\nCOREMARK_CYCLE_ESTIMATE: ITERATIONS_PER_SEC_AT_100MHZ=9999\n")
        self.assertEqual("317.839707", result["iterations_sec"])

    def test_crc_failure(self):
        result = GATE.parse_output(self.raw.replace("0x8e3a", "0x0000"))
        self.assertTrue(any("CRC mismatch" in item for item in GATE.validate(result)))

    def test_completion_missing(self):
        result = GATE.parse_output(self.raw.replace("[INFO] Program finished.", "interrupted"))
        self.assertTrue(any("completion" in item for item in GATE.validate(result)))

    def test_branch_evidence_missing(self):
        result = GATE.parse_output(self.raw.replace("TIMED_BRANCH_SNAPSHOT:", "OTHER:"))
        self.assertTrue(any("branch" in item for item in GATE.validate(result)))

    def test_short_simulation_does_not_become_qualified(self):
        result = GATE.parse_output(self.raw)
        self.assertTrue(result["qualification_warning"])
        self.assertFalse(result["official_qualified_result"])

    def test_optional_cache_requires_counters(self):
        errors = GATE.validate(GATE.parse_output(self.raw), Decimal(98))
        self.assertTrue(any("statistics record" in item for item in errors))

    def test_cache_threshold_and_bypass_exclusion(self):
        result = GATE.parse_output(self.raw + self.stats)
        self.assertEqual([], GATE.validate(result, Decimal(98)))
        self.assertEqual("98", result["dcache_stats"][0]["hit_percent"])
        self.assertTrue(any("below 99" in item for item in GATE.validate(result, Decimal(99))))

    def test_cache_accounting_must_match(self):
        result = GATE.parse_output(self.raw + self.stats.replace("hits=9800", "hits=9900"))
        self.assertTrue(any("do not sum" in item for item in GATE.validate(result)))


if __name__ == "__main__":
    unittest.main()
