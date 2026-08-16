int fail_count;
int pass_count;

task automatic check_bit(
    input string name, input logic expected, input logic actual);
    if (actual === expected) begin
        pass_count++;
        $display("COV_PASS %s expected=%0b actual=%0b",
                 name, expected, actual);
    end else begin
        fail_count++;
        $error("COV_FAIL %s expected=%0b actual=%0b",
               name, expected, actual);
    end
endtask

task automatic check32(
    input string name, input logic [31:0] expected,
    input logic [31:0] actual);
    if (actual === expected) begin
        pass_count++;
        $display("COV_PASS %s expected=%08x actual=%08x",
                 name, expected, actual);
    end else begin
        fail_count++;
        $error("COV_FAIL %s expected=%08x actual=%08x",
               name, expected, actual);
    end
endtask

// 每个模块用例使用同一结束标记，便于主机脚本逐个检查日志。
task automatic finish_case(input string module_name);
    if (fail_count != 0) begin
        $fatal(1, "COV_CASE_FAIL module=%s pass=%0d fail=%0d",
               module_name, pass_count, fail_count);
    end
    $display("COV_CASE_PASS module=%s pass=%0d fail=%0d",
             module_name, pass_count, fail_count);
    $finish;
endtask
