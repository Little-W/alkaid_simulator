`include "defines.svh"

/*
 * 压缩指令字流整理器
 *
 * AXI 取指每次返回 32 位，而 RVC 指令可以是 16 位本模块保存尚未消费的高半字，
 * 并在下一次取数时把跨字的 32 位指令拼接完整flush 会丢弃暂存半字，避免跳转后
 * 错误地使用旧地址的数据
 *
 * 只保留一个半字寄存器即可覆盖所有对齐组合，面积很小；对于跨字 32 位指令，允许
 * 下一字立即到达，减少取指级停顿
 */
module ifu_c_stream (
    input  wire                        clk,
    input  wire                        rst_n,
    input  wire                        flush_i,
    input  wire                        stall_i,
    input  wire [`INST_DATA_WIDTH-1:0] fetch_inst_i,
    input  wire [`INST_ADDR_WIDTH-1:0] fetch_addr_i,
    input  wire                        fetch_valid_i,
    output wire                        fetch_stall_o,
    output wire [`INST_DATA_WIDTH-1:0] inst_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire                        inst_len_2_o,
    output wire                        inst_valid_o
);
    // upper_* 保存前一取指字未消费的高半字及其程序计数器
    reg                        upper_valid;
    reg [15:0]                 upper_half;
    reg [`INST_ADDR_WIDTH-1:0] upper_pc;

    // RVC 规定低两位为 11 的半字表示该位置起始的是 32 位指令
    wire pending_is_32 = upper_half[1:0] == 2'b11;
    wire fetch_starts_upper = fetch_addr_i[1];
    wire [15:0] fetch_low_half = fetch_inst_i[15:0];
    wire [15:0] fetch_high_half = fetch_inst_i[31:16];
    wire fetch_low_is_32 = fetch_low_half[1:0] == 2'b11;
    wire fetch_high_is_32 = fetch_high_half[1:0] == 2'b11;

    // 跨字指令按小端半字顺序拼接，低地址半字放在结果低位
    wire [31:0] pending_full_inst = {fetch_low_half, upper_half};
    wire [31:0] direct_full_inst = fetch_inst_i;

    wire [31:0] pending_compressed_inst = {16'b0, upper_half};
    wire [31:0] fetch_upper_compressed_inst = {16'b0, fetch_high_half};
    wire [31:0] fetch_low_compressed_inst = {16'b0, fetch_low_half};

    wire output_pending_compressed =
        upper_valid && !pending_is_32;
    wire output_pending_full =
        upper_valid && pending_is_32 && fetch_valid_i;
    wire output_fetch_upper_compressed =
        !upper_valid && fetch_valid_i && fetch_starts_upper && !fetch_high_is_32;
    wire output_fetch_low_compressed =
        !upper_valid && fetch_valid_i && !fetch_starts_upper && !fetch_low_is_32;
    wire output_fetch_low_full =
        !upper_valid && fetch_valid_i && !fetch_starts_upper && fetch_low_is_32;

    // 只有下游可接收时才使输出有效，保证 stall 期间指令和地址保持一致
    assign inst_valid_o =
        !stall_i &&
        (output_pending_compressed || output_pending_full ||
         output_fetch_upper_compressed || output_fetch_low_compressed ||
         output_fetch_low_full);

    // 优先处理跨字完整指令，其余情况直接选择当前字中的压缩或普通指令
    assign inst_o =
        output_pending_full ? pending_full_inst :
        output_fetch_low_full ? direct_full_inst :
        output_pending_compressed ? pending_compressed_inst :
        output_fetch_upper_compressed ? fetch_upper_compressed_inst :
        fetch_low_compressed_inst;

    // 暂存半字对应的地址必须随数据一起保存，不能使用新的取指地址代替
    assign inst_addr_o =
        upper_valid ? upper_pc :
        fetch_addr_i;

    assign inst_len_2_o =
        output_pending_compressed || output_fetch_upper_compressed ||
        output_fetch_low_compressed;

    // 输出暂存的 16 位指令或 IF/ID stall 时保持当前 AXI 字不变
    // 暂存的 32 位指令需要下一取指字的低半字，因此允许新数据继续进入
    assign fetch_stall_o =
        stall_i ||
        (upper_valid && !pending_is_32);

    // 以下三个条件分别描述：低半字压缩后留下高半字、从高半字起始的普通指令、
    // 以及跨字普通指令完成后留下新字的高半字
    wire accept_fetch = fetch_valid_i && !fetch_stall_o;
    wire save_upper_from_low_compressed =
        accept_fetch && !upper_valid && !fetch_starts_upper && !fetch_low_is_32;
    wire save_upper_from_upper_full =
        accept_fetch && !upper_valid && fetch_starts_upper && fetch_high_is_32;
    wire save_upper_from_pending_full =
        accept_fetch && upper_valid && pending_is_32;

    // 有效位状态机只管理半字是否待用；数据本身在下一时序块更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            upper_valid <= 1'b0;
        end else if (flush_i) begin
            // 跳转或异常后，旧取指路径的残留半字不能继续发射
            upper_valid <= 1'b0;
        end else if (!stall_i) begin
            if (output_pending_compressed) begin
                upper_valid <= 1'b0;
            end else if (save_upper_from_low_compressed) begin
                upper_valid <= 1'b1;
            end else if (save_upper_from_upper_full) begin
                upper_valid <= 1'b1;
            end else if (save_upper_from_pending_full) begin
                upper_valid <= 1'b1;
            end else if (output_fetch_low_full || output_fetch_upper_compressed) begin
                upper_valid <= 1'b0;
            end
        end
    end

    // 在接受新取指字时保存高半字和准确 PC，组合输出无需额外大寄存器
    always_ff @(posedge clk) begin
        if (!stall_i) begin
            if (save_upper_from_low_compressed) begin
                // 当前低半字已发射为压缩指令，高半字等待下一拍使用
                upper_half <= fetch_high_half;
                upper_pc <= fetch_addr_i + `INST_ADDR_WIDTH'd2;
            end else if (save_upper_from_upper_full) begin
                // 高半字起始普通指令，需要保留到下一字低半字到来
                upper_half <= fetch_high_half;
                upper_pc <= fetch_addr_i;
            end else if (save_upper_from_pending_full) begin
                // 前一半字已与当前低半字拼接，新高半字成为下一条候选指令
                upper_half <= fetch_high_half;
                upper_pc <= upper_pc + `INST_ADDR_WIDTH'd4;
            end
        end
    end
endmodule
