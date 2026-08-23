#!/usr/bin/env python3
"""验证片上系统覆盖率排除目标以及各项代码覆盖指标的源码位置。"""

from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
SCRIPTS = ROOT / "verif/scripts"
sys.path.insert(0, str(SCRIPTS))

import generate_soc_line_waivers as waivers  # noqa: E402


class CoveragePolicyTest(unittest.TestCase):
    def test_soc_waiver_targets_match_current_rtl_statements(self) -> None:
        """每个允许排除的行都必须仍然表示已说明的参数关闭功能。"""

        expected_statements = {
            "exu_mul": {
                321: "buffer_req_valid <= 1'b1;",
                322: "buffer_sel_op1   <= 1'b1;",
                323: "buffer_sel_op2   <= 1'b1;",
                324: "buffer_sel_meta  <= 1'b1;",
                325: "buffer_ticket_valid <= stage3_ticket_valid_i;",
                326: "end else if (buffer_send) begin",
                327: "buffer_req_valid <= 1'b0;",
                328: "buffer_sel_op1   <= 1'b0;",
                329: "buffer_sel_op2   <= 1'b0;",
                330: "buffer_sel_meta  <= 1'b0;",
                331: "buffer_ticket_valid <= 1'b0;",
                338: "waddr_buffer        <= reg_waddr_i;",
                339: "multiplicand_buffer <= current_reg1_rdata_mux;",
                340: "multiplier_buffer   <= current_reg2_rdata_mux;",
                341: "commit_id_buffer    <= commit_id_i;",
                342: "mul_op_buffer       <= {mul_op_mulhu_i, mul_op_mulhsu_i, mul_op_mulh_i, mul_op_mul_i};",
                343: "buffer_fast_low     <= current_fast_low_op;",
                293: "area_wait_valid <= 1'b1;",
                299: "area_wait_waddr        <= reg_waddr_i;",
                300: "area_wait_multiplicand <= current_reg1_rdata_mux;",
                301: "area_wait_multiplier   <= current_reg2_rdata_mux;",
                302: "area_wait_commit_id    <= commit_id_i;",
                303: "area_wait_mul_op       <= current_mul_op_data;",
            },
            "exu_alu": {
                569: "`ALU_RESULT_CLZ: word_res32 = word_clz_res;",
                570: "`ALU_RESULT_CTZ: word_res32 = word_ctz_res;",
                571: "`ALU_RESULT_CPOP: word_res32 = word_cpop_res;",
                572: "`ALU_RESULT_ROL: word_res32 = word_rol_res;",
                573: "`ALU_RESULT_ROR: word_res32 = word_ror_res;",
                652: "`ALU_RESULT_CLZ: normal_bitcount_res = clz_res;",
                653: "`ALU_RESULT_CTZ: normal_bitcount_res = ctz_res;",
                665: "`ALU_RESULT_ANDN: normal_rare_res = andn_res;",
                666: "`ALU_RESULT_SEXT_H: normal_rare_res = sext_h_res;",
                667: "`ALU_RESULT_ZEXT_H: normal_rare_res = zext_h_res;",
                668: "`ALU_RESULT_BSET: normal_rare_res = bset_res;",
                669: "`ALU_RESULT_BEXT: normal_rare_res = bext_res;",
                670: "`ALU_RESULT_BCLR: normal_rare_res = bclr_res;",
                671: "`ALU_RESULT_BINV: normal_rare_res = binv_res;",
                672: "`ALU_RESULT_ORN: normal_rare_res = orn_res;",
                673: "`ALU_RESULT_XNOR: normal_rare_res = xnor_res;",
                674: "`ALU_RESULT_SEXT_B: normal_rare_res = sext_b_res;",
                675: "`ALU_RESULT_ORC_B: normal_rare_res = orc_b_res;",
                676: "`ALU_RESULT_REV8: normal_rare_res = rev8_res;",
                677: "`ALU_RESULT_ROL: normal_rare_res = rol_res;",
                678: "`ALU_RESULT_ROR: normal_rare_res = ror_res;",
                710: "normal_res = normal_bitcount_res;",
            },
            "clint": {
                467: "if (trap_pending_q) begin",
                468: "int_jump_o <= (PIPELINE_STAGES == 3);",
                469: "if (int_req && csr_mtvec[0]) begin",
                470: "int_addr_o <= {csr_mtvec[`INST_ADDR_WIDTH-1:2], 2'b00} +",
                471: "{{(`INST_ADDR_WIDTH-6){1'b0}}, cause[3:0], 2'b00};",
                472: "end else begin",
                473: "int_addr_o <= csr_mtvec;",
                474: "end",
                475: "end else begin",
                476: "int_jump_o <= (PIPELINE_STAGES == 3);",
                477: "int_addr_o <= csr_mepc;",
            },
            "clint_swi": {
                278: "if (bus_wstrb_high[cmp_lo_byte]) begin",
                279: "mtimecmp_hi[write_hart][cmp_lo_byte*8+:8] <=",
                280: "bus_wdata_high[cmp_lo_byte*8+:8];",
                299: "if (bus_wstrb_high[i]) mtime_hi[i*8+:8] <= bus_wdata_high[i*8+:8];",
            },
            "exu_lsu": {
                987: "split_load_ticket_valid_q <= response_ticket_valid;",
                995: "split_load_first_data_q  <= split_read_hold_data;",
                996: "split_load_second_data_q <= M_AXI_RDATA[23:0];",
                997: "split_load_index_q       <= response_split_index;",
                998: "split_load_type_q        <= response_load_type;",
                999: "split_load_rd_addr_q     <= response_rd_addr;",
                1000: "split_load_commit_id_q   <= response_commit_id;",
                1700: "current_reg_wdata = hot_load_data;",
                1702: "current_reg_wdata = split_load_result;",
            },
        }
        rtl_paths = {
            "exu_alu": ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/exu_alu.sv",
            "exu_lsu": ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/exu_lsu.sv",
            "exu_mul": ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/exu_mul.sv",
            "clint": ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/clint.sv",
            "clint_swi": ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/clint_swi.sv",
        }
        expected_source_targets = {
            (module_name, line_number)
            for module_name, statements in expected_statements.items()
            for line_number in statements
        }
        expected_object_targets = expected_source_targets - {
            ("exu_lsu", line_number) for line_number in range(996, 1001)
        }
        self.assertEqual(
            set(waivers.waiver_source_targets_for_pipeline(5)),
            expected_source_targets,
        )
        self.assertEqual(
            set(waivers.waiver_targets_for_pipeline(5)),
            expected_object_targets,
        )
        for module_name, statements in expected_statements.items():
            source_lines = rtl_paths[module_name].read_text(
                encoding="utf-8"
            ).splitlines()
            for line_number, statement in statements.items():
                self.assertEqual(
                    " ".join(source_lines[line_number - 1].split()),
                    " ".join(statement.split()),
                    f"{module_name}:{line_number}",
                )

        dispatch_source = (
            ROOT
            / "deps/hardware-level/src/alkaid/rtl/core/dispatch_pipe.sv"
        ).read_text(encoding="utf-8").splitlines()
        self.assertEqual(
            " ".join(dispatch_source[729].split()),
            "payload_d.alu_result_sel[0] = alu_result_sel_lsb_i;",
        )

        split_load_description = waivers.describe_target(
            "exu_lsu", 995, waivers.waiver_groups_for_pipeline(5)
        )
        self.assertEqual(
            split_load_description["source_lines"], list(range(995, 1001))
        )
        self.assertEqual(split_load_description["object_lines"], [995])

    def test_every_metric_selects_only_the_requested_source_line(self) -> None:
        """存在覆盖对象时，每项指标都必须选择同一个模块和源码行。"""

        target = {("example_module", 37)}
        source = ROOT / "deps/hardware-level/src/alkaid/rtl/core/exu_alu.sv"
        source_targets = {(str(source.resolve()), 37)}
        records = {
            "cond": 'Condition 1 "11" "condition"',
            "branch": 'Branch 1 "12" "branch"',
            "fsm": 'Fsm state_q "13"',
            "tgl": 'Toggle value_q "reg value_q"',
            "assert": 'Assert 1 "14" "assertion"',
        }
        with tempfile.TemporaryDirectory() as directory_text:
            directory = Path(directory_text)
            line_template = directory / "fullexclude_module.line"
            line_template.write_text(
                "\n".join(
                    [
                        "// Format Version: 2",
                        '// CHECKSUM: "1 2"',
                        '// ANNOTATION: "ModuleName: example_module"',
                        "// MODULE: example_module",
                        "// ANNOTATION: "
                        f'"FileName: {source.resolve()}, LineNumber: 37"',
                        '// Block 1 "10" "statement"',
                        "",
                    ]
                ),
                encoding="utf-8",
            )
            line_result = waivers.generate_elfile(
                line_template, target, directory / "selected.line.el"
            )
            metric_results = {"line": line_result}
            for metric, object_record in records.items():
                template = directory / f"fullexclude_module.{metric}"
                template.write_text(
                    "\n".join(
                        [
                            "// Format Version: 2",
                            '// CHECKSUM: "1 2"',
                            '// ANNOTATION: "ModuleName: example_module"',
                            "// MODULE: example_module",
                            "// ANNOTATION: "
                            f'"FileName: {source.resolve()}, LineNumber: 37"',
                            f"// {object_record}",
                            "",
                        ]
                    ),
                    encoding="utf-8",
                )
                output = directory / f"selected.{metric}.el"
                result = waivers.generate_metric_elfile(
                    template,
                    target,
                    source_targets,
                    metric,
                    output,
                )
                self.assertIsNotNone(result)
                assert result is not None
                self.assertEqual(result["matched_target_count"], 1)
                self.assertEqual(
                    result["targets"],
                    [{"module": "example_module", "line": 37}],
                )
                self.assertTrue(output.is_file())
                metric_results[metric] = result
            waivers.verify_metric_target_scope(metric_results, target)

    def test_partial_line_is_a_waiver_candidate(self) -> None:
        """部分命中的源码行仍可能含有当前配置不能执行的对象。"""

        with tempfile.TemporaryDirectory() as directory_text:
            report = Path(directory_text) / "modinfo.txt"
            report.write_text(
                "\n".join(
                    [
                        "Line Coverage for Module : example_module",
                        "             Line No.   Total   Covered  Percent",
                        "TOTAL                        3        2   66.67",
                        "ALWAYS                      37        3        2   66.67",
                        "37        1/2     ==>       statement",
                        "38        1/1                 statement",
                        "39        0/1     ==>       statement",
                        "",
                    ]
                ),
                encoding="utf-8",
            )
            targets, _ = waivers.read_uncovered_lines(report)
            self.assertEqual(
                targets,
                {("example_module", 37), ("example_module", 39)},
            )


if __name__ == "__main__":
    unittest.main()
