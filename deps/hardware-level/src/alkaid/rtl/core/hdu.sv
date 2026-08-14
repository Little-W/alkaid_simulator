/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 冒险检测单元 - 乱序发射记分牌
// 记分牌保存尚未提交的目的寄存器和提交编号，为当前指令选择可靠旁路来源
// 编号区分同名目的寄存器的先后次序，防止较早结果影响较新的数据相关性判断
// 本模块仅存储控制信息，不缓存完整结果，以较小面积支持发射停顿决策
module hdu #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    // 独立记分牌可在结果来源有效脉冲后保留结果数据组写回归属集成核心则将每次 LSU 完成寄存至 WBU，
    // 并于下一拍经提交寄存位置提供相同数值
    parameter bit LSU_BYPASS_COMMITS_NEXT_CYCLE = 1'b0
) (
    input wire clk,
    input wire rst_n,

    // 查询指令信息
    input wire                          rd_we_valid,  // 实际发射/分配有效
    // 下一份译码地址仅在 ID 数据项推进时采样；当前拍冒险使用下方寄存的依赖编号
    input wire                          id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    // 若 ID 保持期间较早等待指令完成分配，这些对齐的相等位会把归属转至新分配的提交编号
    input wire                          held_rs1_alloc_match_i,
    input wire                          held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire                          rd_we,
    input wire                          rs1_re,
    input wire                          rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire                          inst_valid_i,
    input wire                          is_mem_inst_i,
    input wire                          is_mem_store_i,
    input wire                          bjp_cond_compare_i,
    input wire                          full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire                          lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   lsu_load_bypass_id_i,
    input wire                          mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   mul_bypass_id_i,

    // 实际发射/分配指令信息
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire                          alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,

    // 长指令完成信号
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 控制信号
    input wire flush_pop_i,

    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,

    // 乱序发射队列使用的显式相关信息
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,

    // 供 WBU 使用的 P3 传输编号架构有效状态；带寄存配置维持既有行为
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    // P3 写回查询选中传输编号所保存的目的寄存器该接口只传递传输编号、有效状态和目的寄存器地址；
    // 带寄存配置继续使用结果来源携带的写地址
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);

    localparam int FIFO_DEPTH = 4;
    localparam int REG_COUNT = (1 << `REG_ADDR_WIDTH);

    // 每个槽位保存一条未完成写回的最小信息，目的寄存器和提交号用于相关性查询
    reg [FIFO_DEPTH-1:0] fifo_valid;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr [0:FIFO_DEPTH-1];
    // 分配后仅需保留三类条件直接保存这些条件，而不保留三位 EXU 编码并在 RAW、WAW 与顺序忙碌组合锥中分别译码
    reg [FIFO_DEPTH-1:0] fifo_is_alu;
    reg [FIFO_DEPTH-1:0] fifo_waw_block;
    reg [FIFO_DEPTH-1:0] fifo_ordered;

    // 四项 CAM 记分牌寻找最新结果来源，并在每次分配时更新各槽的“最新”位除重复比较逻辑外，
    // 还会让当前冒险决定驱动整个 HDU 内分散状态的 CE 引脚现在每个查询端口各保留一份小型异步 LUTRAM，
    // 直接记录相同关系记录项无需清除；fifo_valid 与下方地址检查会使完成或回滚后的陈旧写回归属无害
    (* ram_style = "distributed" *)
    // 每个源寄存器各有一份最近分配表，使两个源操作数可并行查询
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs1 [0:REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs2 [0:REG_COUNT-1];

    // 已接收分配决定较晚，因为它包含当前指令的 RAW/WAW 检查将该决定保存为窄本地分配有效位，
    // 不直接驱动三份写回归属 LUTRAM 的写使能延迟 RAM 写入前的一拍，该有效位作为各读端口的最新写回归属转发项；
    // 这样保持原有沿语义，且每拍仍可接受新的分配
    // 新分配请求先转换为本地分配有效位，下一拍写入最近分配表以降低发射扇出
    reg                        owner_alloc_valid_q;
    reg [ `REG_ADDR_WIDTH-1:0] owner_alloc_addr_q;
    reg [`COMMIT_ID_WIDTH-1:0] owner_alloc_id_q;

    // 依赖编号和有效位与可见 ID 数据项对齐将已编码结果来源编号与其有效状态分离：退休仅清除一位有效状态，
    // 编号只在 ID 推进或保持操作数匹配已接收分配时变化，从而使提交/回滚修复不进入四个编号 D 输入
    reg [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_q;
    reg [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_q;
    reg                        rs1_dep_live_q;
    reg                        rs2_dep_live_q;

    reg       prev_fifo_push_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id;

    reg                          alu_alloc_bank;
    reg [FIFO_DEPTH-1:0]         alu_bank_owner_oh [0:1];
    reg [FIFO_DEPTH-1:0]         lsu_bank_owner_oh;
    reg [FIFO_DEPTH-1:0]         mul_bank_owner_oh;

    reg [FIFO_DEPTH-1:0] fifo_valid_n;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr_n [0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] fifo_is_alu_n;
    reg [FIFO_DEPTH-1:0] fifo_waw_block_n;
    reg [FIFO_DEPTH-1:0] fifo_ordered_n;
    reg prev_fifo_push_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id_n;
    reg alu_alloc_bank_n;
    reg [FIFO_DEPTH-1:0] alu_bank_owner_oh_n [0:1];
    reg [FIFO_DEPTH-1:0] lsu_bank_owner_oh_n;
    reg [FIFO_DEPTH-1:0] mul_bank_owner_oh_n;

    integer owner_init_i;

    function automatic [FIFO_DEPTH-1:0] id_to_onehot(
        input [`COMMIT_ID_WIDTH-1:0] id
    );
        begin
            id_to_onehot = {{(FIFO_DEPTH-1){1'b0}}, 1'b1} << id;
        end
    endfunction

    function automatic [`COMMIT_ID_WIDTH-1:0] onehot_to_id(
        input [FIFO_DEPTH-1:0] value
    );
        begin
            // rs*_dep_oh_q 复位为零，每次更新不是独热分配就是位清除以两个或门表达该不变量，
            // 无需保留不可达多热值的优先级行为零值始终由 rs*_raw_base 屏蔽，依赖编号明确输出零
            onehot_to_id = {value[2] | value[3],
                            value[1] | value[3]};
        end
    endfunction
    initial begin
    // 最近分配表在仿真启动时置零，硬件实现依靠有效槽位过滤未定义表项
        for (owner_init_i = 0; owner_init_i < REG_COUNT;
             owner_init_i = owner_init_i + 1) begin
            latest_owner_rs1[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
            latest_owner_rs2[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
        end
    end

    // flush 与最近一次入队同时出现时，必须撤销该槽位而不能遗留伪相关性
    wire rollback_last_push = flush_pop_i && prev_fifo_push_valid;

    wire [FIFO_DEPTH-1:0] slot_free;
    genvar slot_i;
    // 空闲槽位按位并行计算，分配器可在同拍取得是否还有记分牌容量
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : free_slot_gen
            assign slot_free[slot_i] = !fifo_valid[slot_i];
        end
    endgenerate

    wire fifo_full_now = ~(|slot_free);
    // fifo_valid 在原 fifo_full_r 保存 &fifo_valid_n 的同一沿安装，因此原寄存器每沿后均是该四位归约的精确副本
    // 直接使用本地占用状态，使较晚的当前指令冒险判断远离另一处时序端点
    assign fifo_full_o = fifo_full_now;
    assign commit_id_o =
        slot_free[0] ? `COMMIT_ID_WIDTH'd0 :
        slot_free[1] ? `COMMIT_ID_WIDTH'd1 :
        slot_free[2] ? `COMMIT_ID_WIDTH'd2 :
        slot_free[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0;

    wire is_alu_inst = (ex_info_bus == `EX_INFO_ALU);
    wire is_mul_inst = (ex_info_bus == `EX_INFO_MUL);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);

    // owner_alloc_q 是已接收写回归属尚未写入三份持久 LUTRAM 时的一拍转发项将其复用于前瞻依赖编号和有效位加载，
    // 不新增当前地址写回归属匹配影子项本沿接收的分配独立叠加，故下一份 ID 数据项已可看到它
    // 跳转修正会在该沿删除最新分配，不能让一拍写回归属转发状态在后续依赖查询中重新出现被取消的结果来源
    wire owner_alloc_rollback_match =
        rollback_last_push && (prev_fifo_push_id == owner_alloc_id_q);
    wire owner_alloc_live_q =
        owner_alloc_valid_q && !owner_alloc_rollback_match;
    wire next_rs1_owner_forward = owner_alloc_live_q &&
        (owner_alloc_addr_q == next_rs1_addr_i);
    wire next_rs2_owner_forward = owner_alloc_live_q &&
        (owner_alloc_addr_q == next_rs2_addr_i);
    wire [`COMMIT_ID_WIDTH-1:0] next_rs1_base_id =
        next_rs1_owner_forward ? owner_alloc_id_q :
        latest_owner_rs1[next_rs1_addr_i];
    wire [`COMMIT_ID_WIDTH-1:0] next_rs2_base_id =
        next_rs2_owner_forward ? owner_alloc_id_q :
        latest_owner_rs2[next_rs2_addr_i];

    wire next_rs1_base_live = fifo_valid[next_rs1_base_id] &&
        !(commit_valid_i && (commit_id_i == next_rs1_base_id)) &&
        !(rollback_last_push && (prev_fifo_push_id == next_rs1_base_id)) &&
        (fifo_rd_addr[next_rs1_base_id] == next_rs1_addr_i);
    wire next_rs2_base_live = fifo_valid[next_rs2_base_id] &&
        !(commit_valid_i && (commit_id_i == next_rs2_base_id)) &&
        !(rollback_last_push && (prev_fifo_push_id == next_rs2_base_id)) &&
        (fifo_rd_addr[next_rs2_base_id] == next_rs2_addr_i);

    wire sidecar_alloc_valid = rd_we_valid && alloc_rd_we_i;
    wire [FIFO_DEPTH-1:0] alloc_slot_oh = id_to_onehot(commit_id_o);
    wire next_rs1_alloc_match = sidecar_alloc_valid &&
        (alloc_rd_addr_i == next_rs1_addr_i);
    wire next_rs2_alloc_match = sidecar_alloc_valid &&
        (alloc_rd_addr_i == next_rs2_addr_i);
    wire [`COMMIT_ID_WIDTH-1:0] next_rs1_dep_id =
        next_rs1_alloc_match ? commit_id_o : next_rs1_base_id;
    wire [`COMMIT_ID_WIDTH-1:0] next_rs2_dep_id =
        next_rs2_alloc_match ? commit_id_o : next_rs2_base_id;
    wire next_rs1_dep_live = next_rs1_alloc_match || next_rs1_base_live;
    wire next_rs2_dep_live = next_rs2_alloc_match || next_rs2_base_live;

    wire [FIFO_DEPTH-1:0] commit_oh = commit_valid_i ?
        id_to_onehot(commit_id_i) : {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] rollback_oh = rollback_last_push ?
        id_to_onehot(prev_fifo_push_id) : {FIFO_DEPTH{1'b0}};
    // 延迟 LSU 结果在 EXU 本地旁路数据组捕获，并在同拍经 WBU 提交该沿保持其依赖可见，
    // 使发射模块捕获真实完成值而非陈旧寄存器堆读取值
    wire lsu_bypass_commit_same =
        lsu_load_bypass_i && commit_valid_i &&
        (lsu_load_bypass_id_i == commit_id_i);
    wire [FIFO_DEPTH-1:0] held_commit_kill_oh =
        lsu_bypass_commit_same ? {FIFO_DEPTH{1'b0}} : commit_oh;
    // 移除译码 ID 数据项寄存器后，next_rs*_addr_i 是活动指令地址而非一拍前瞻地址该配置直接查询写回归属表；
    // owner_alloc_q 提供前一沿接收的结果来源，同时刻意避开当前指令分配，以防自冒险
    wire [FIFO_DEPTH-1:0] direct_rs1_dep_oh =
        next_rs1_base_live ? id_to_onehot(next_rs1_base_id) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] direct_rs2_dep_oh =
        next_rs2_base_live ? id_to_onehot(next_rs2_base_id) :
        {FIFO_DEPTH{1'b0}};
    wire rs1_dep_visible_live;
    wire rs2_dep_visible_live;
    wire [FIFO_DEPTH-1:0] registered_rs1_dep_oh =
        rs1_dep_visible_live ? id_to_onehot(rs1_dep_id_q) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] registered_rs2_dep_oh =
        rs2_dep_visible_live ? id_to_onehot(rs2_dep_id_q) :
        {FIFO_DEPTH{1'b0}};
    wire [FIFO_DEPTH-1:0] rs1_query_oh =
        (PIPELINE_STAGES == 4) ? direct_rs1_dep_oh :
        registered_rs1_dep_oh;
    wire [FIFO_DEPTH-1:0] rs2_query_oh =
        (PIPELINE_STAGES == 4) ? direct_rs2_dep_oh :
        registered_rs2_dep_oh;
    wire [FIFO_DEPTH-1:0] rs1_live_oh =
        rs1_query_oh & ~held_commit_kill_oh;
    wire [FIFO_DEPTH-1:0] rs2_live_oh =
        rs2_query_oh & ~held_commit_kill_oh;
    // 带寄存配置已保留编码编号，直接用于 LSU/MUL 比较及数据项选择，
    // 无需把重建的独热查询重新译码为同样两位直连 P4 配置保持原有独热编码器
    wire [`COMMIT_ID_WIDTH-1:0] rs1_latest_id =
        (PIPELINE_STAGES == 4) ? onehot_to_id(direct_rs1_dep_oh) :
        rs1_dep_id_q;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_latest_id =
        (PIPELINE_STAGES == 4) ? onehot_to_id(direct_rs2_dep_oh) :
        rs2_dep_id_q;
    // 同拍提交保持立即可见，与异步查询一致回滚状态仅在沿变化，并由下方依赖编号和有效位更新反映
    wire rs1_latest_live = |rs1_live_oh;
    wire rs2_latest_live = |rs2_live_oh;

    // 译码保证 x0 的读写使能为低，避免在冒险组合锥重建相同五位非零比较
    wire rs1_raw_base = rs1_re && rs1_latest_live;
    wire rs2_raw_base = rs2_re && rs2_latest_live;

    wire [FIFO_DEPTH-1:0] alu_owner_oh =
        alu_bank_owner_oh[0] | alu_bank_owner_oh[1];
    wire rs1_alu_bank_bypass = rs1_raw_base &&
                               (|(rs1_live_oh & alu_owner_oh));
    wire rs2_alu_bank_bypass = rs2_raw_base &&
                               (|(rs2_live_oh & alu_owner_oh));
    // 依赖编号用于附带输出及 FIFO 数据项选择编码，并复用于两个临时外部旁路编号，
    // 不再把每个外部编号译为四位后重建两组四路交集持久数据组仍保留独热状态，可省去重复的写回归属编号比较
    wire rs1_lsu_live_bypass = rs1_raw_base && lsu_load_bypass_i &&
                               (rs1_latest_id == lsu_load_bypass_id_i);
    wire rs2_lsu_live_bypass = rs2_raw_base && lsu_load_bypass_i &&
                               (rs2_latest_id == lsu_load_bypass_id_i);
    wire rs1_lsu_bank_bypass = rs1_lsu_live_bypass ||
                               (rs1_raw_base &&
                                (|(rs1_live_oh & lsu_bank_owner_oh)));
    wire rs2_lsu_bank_bypass = rs2_lsu_live_bypass ||
                               (rs2_raw_base &&
                                (|(rs2_live_oh & lsu_bank_owner_oh)));
    wire rs1_mul_live_bypass = rs1_raw_base && mul_bypass_i &&
                               (rs1_latest_id == mul_bypass_id_i);
    wire rs2_mul_live_bypass = rs2_raw_base && mul_bypass_i &&
                               (rs2_latest_id == mul_bypass_id_i);
    wire rs1_mul_bank_bypass = rs1_mul_live_bypass ||
                               (rs1_raw_base &&
                                (|(rs1_live_oh & mul_bank_owner_oh)));
    wire rs2_mul_bank_bypass = rs2_mul_live_bypass ||
                               (rs2_raw_base &&
                                (|(rs2_live_oh & mul_bank_owner_oh)));
    // 当前拍 AGU 释放仅服务固定延迟 ALU 结果来源；LSU 地址序列使用等待槽寄存的 AGU 转发
    // 结果来源类别和依赖编号在转发地址有效前已稳定，独立导出该较早选择，
    // 使发射模块可投机选择匹配的并行热表查询；真实发射就绪仍由有效位资格化
    wire rs1_agu_forward_candidate =
        is_mem_inst_i && rs1_re && rs1_raw_base &&
        fifo_is_alu[rs1_latest_id];
    wire rs1_agu_forward = rs1_agu_forward_candidate &&
                           agu_forward_valid_i[rs1_latest_id];

    assign rs1_dep_valid_o = rs1_raw_base;
    assign rs2_dep_valid_o = rs2_raw_base;
    assign rs1_dep_id_o    = rs1_raw_base ? rs1_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};
    assign rs2_dep_id_o    = rs2_raw_base ? rs2_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};

    // 发射模块关闭 BJP 的早期 ALU 旁路，因此该遗留扫描不参与功能使用
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;

    // WAW 仅阻塞位于 DIV/CSR 或 BJP 之后的目的寄存器此类目的寄存器已有有效写回归属时不会被替代：同一条件会阻止新的分配
    // 因此四槽并行扫描对全部可达状态均等价于最新写回归属查询RAW 继续使用已寄存的依赖编号和有效位，
    // 但不为稀疏 WAW 查询单独增加第三份写回归属 LUTRAM 及 rd 地址、依赖编号和有效位
    wire [FIFO_DEPTH-1:0] rd_waw_block_vec;
    genvar waw_i;
    // WAW 扫描逐槽比较当前目的寄存器，任何仍有效且地址相同的条目都会阻止新分配
    generate
        for (waw_i = 0; waw_i < FIFO_DEPTH; waw_i = waw_i + 1) begin : waw_scan_gen
            assign rd_waw_block_vec[waw_i] =
                rd_we &&
                fifo_valid[waw_i] &&
                !(commit_valid_i && (commit_id_i == waw_i)) &&
                (fifo_rd_addr[waw_i] == rd_addr) &&
                fifo_waw_block[waw_i];
        end
    endgenerate
    assign waw_hazard_o = |rd_waw_block_vec;

    // JALR 目标送入取指地址路径，因此其 RAW 依赖不使用 EXU 旁路；条件分支仍使用 ALU 比较旁路
    wire alu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_alu_bank_bypass;
    wire alu_src_op2 = (is_alu_inst || is_mul_inst ||
                        bjp_cond_compare_i || is_mem_store_i) &&
                       rs2_alu_bank_bypass;
    wire lsu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_lsu_bank_bypass;
    wire lsu_src_op2 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mul_inst || is_mem_store_i) &&
                       rs2_lsu_bank_bypass;
    // MUL 至分支对 CoreMark 价值较低，却会把 MUL 数据组数据放入分支跳转修正控制路径；
    // MUL 旁路仅保留给 ALU、MUL 和存储
    wire mul_src_op1 = (is_alu_inst || is_mul_inst) && rs1_mul_bank_bypass;
    wire mul_src_op2 = (is_alu_inst || is_mul_inst || is_mem_store_i) &&
                       rs2_mul_bank_bypass;

    wire rs1_exu_bypass_ready = alu_src_op1 || lsu_src_op1 || mul_src_op1;
    wire rs2_exu_bypass_ready = alu_src_op2 || lsu_src_op2 || mul_src_op2;
    // PIPELINE_STAGES=3 时 hdu_select 选择 hdu_stage3_compact，故该带寄存实现仅服务四级及以上配置
    wire rs1_dep_ready = rs1_exu_bypass_ready || rs1_agu_forward;
    wire rs2_dep_ready = rs2_exu_bypass_ready;

    assign rs1_dep_blocked_o = rs1_raw_base && !rs1_dep_ready;
    assign rs2_dep_blocked_o = rs2_raw_base && !rs2_dep_ready;
    assign raw_hazard_o = inst_valid_i && (rs1_dep_blocked_o ||
                                           rs2_dep_blocked_o);
    assign agu_forward_op1_o = rs1_agu_forward;
    assign agu_forward_candidate_op1_o = rs1_agu_forward_candidate;

    wire alu_bank_op1 = rs1_alu_bank_bypass &&
                        (|(rs1_live_oh & alu_bank_owner_oh[1]));
    wire alu_bank_op2 = rs2_alu_bank_bypass &&
                        (|(rs2_live_oh & alu_bank_owner_oh[1]));
    assign bypass_src_op1_o = {
        lsu_src_op1 || mul_src_op1,
        !lsu_src_op1 && (mul_src_op1 || alu_src_op1)
    };
    assign bypass_src_op2_o = {
        lsu_src_op2 || mul_src_op2,
        !lsu_src_op2 && (mul_src_op2 || alu_src_op2)
    };
    assign bypass_bank_op1_o =
        (lsu_src_op1 || mul_src_op1) ? 1'b0 :
        alu_bank_op1;
    assign bypass_bank_op2_o =
        (lsu_src_op2 || mul_src_op2) ? 1'b0 :
        alu_bank_op2;
    assign alu_result_bank_o = alu_alloc_bank;

    wire [FIFO_DEPTH-1:0] ordered_busy_vec;
    wire [FIFO_DEPTH-1:0] busy_valid_vec;
    genvar busy_i;
    // 忙碌向量区分可旁路的 ALU 和必须保持顺序的长操作，用于结构停顿判断
    generate
        for (busy_i = 0; busy_i < FIFO_DEPTH; busy_i = busy_i + 1) begin : busy_vec_gen
            assign busy_valid_vec[busy_i] =
                fifo_valid[busy_i] &&
                !(commit_valid_i && (commit_id_i == busy_i));
            assign ordered_busy_vec[busy_i] =
                busy_valid_vec[busy_i] && fifo_ordered[busy_i];
        end
    endgenerate

    wire alloc_is_alu = (alloc_ex_info_bus_i == `EX_INFO_ALU);
    wire alloc_waw_block = alloc_ex_info_bus_i[1] ||
                           (alloc_ex_info_bus_i == `EX_INFO_BJP);
    wire alloc_ordered =
        (alloc_ex_info_bus_i[2] && !alloc_ex_info_bus_i[0]) ||
        (!alloc_ex_info_bus_i[2] && alloc_ex_info_bus_i[1] &&
         alloc_ex_info_bus_i[0]);

    wire alloc_alu_raw = rd_we_valid &&
                         !fifo_full_now &&
                         ((alloc_ex_info_bus_i == `EX_INFO_ALU) ||
                         (alloc_ex_info_bus_i == `EX_INFO_BJP)) &&
                         alloc_rd_we_i;

    integer state_i;
    integer seq_i;

    // 组合下一状态同时处理提交、回滚、分配和旁路写回归属更新
    always_comb begin
        fifo_valid_n = fifo_valid;
        fifo_is_alu_n = fifo_is_alu;
        fifo_waw_block_n = fifo_waw_block;
        fifo_ordered_n = fifo_ordered;
        prev_fifo_push_valid_n = prev_fifo_push_valid;
        prev_fifo_push_id_n = prev_fifo_push_id;
        alu_alloc_bank_n = alu_alloc_bank;
        alu_bank_owner_oh_n[0] = alu_bank_owner_oh[0];
        alu_bank_owner_oh_n[1] = alu_bank_owner_oh[1];
        lsu_bank_owner_oh_n = lsu_bank_owner_oh;
        mul_bank_owner_oh_n = mul_bank_owner_oh;

        for (state_i = 0; state_i < FIFO_DEPTH; state_i = state_i + 1) begin
            fifo_rd_addr_n[state_i] = fifo_rd_addr[state_i];
        end

        if (commit_valid_i) begin
            fifo_valid_n[commit_id_i] = 1'b0;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~commit_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~commit_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~commit_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~commit_oh;
            if (prev_fifo_push_valid && (prev_fifo_push_id == commit_id_i)) begin
                prev_fifo_push_valid_n = 1'b0;
            end
        end

        if (rollback_last_push) begin
            fifo_valid_n[prev_fifo_push_id] = 1'b0;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~rollback_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~rollback_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~rollback_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~rollback_oh;
            prev_fifo_push_valid_n = 1'b0;
        end

        // 数据项写入不使用较晚的当前指令接收组合锥FIFO 未满时 commit_id_o 指向空槽，
        // 故预写安全：已接收分配经 fifo_valid 使这些位生效，否则它们保持无效
        if (!fifo_full_now) begin
            // 无条件保存原始目的寄存器无写入和 x0 分配不会更新 latest_owner，且每个依赖查询独立对 x0 作资格控制；
            // 对这个原本不可见数据项进行规范化只会在所有 FIFO 地址位前增加较晚写使能与刷新选择
            fifo_rd_addr_n[commit_id_o] = alloc_rd_addr_i;
            fifo_is_alu_n[commit_id_o] = alloc_is_alu;
            // WAW 只需保存 fifo_rd_we 附带的阻塞状态将 WAW 阻塞资格合入保存的类别位，
            // 可移除四个目的寄存器地址触发器和一项扫描输入，且不改变 RAW 写回归属/地址语义
            fifo_waw_block_n[commit_id_o] =
                alloc_rd_we_i && alloc_waw_block;
            fifo_ordered_n[commit_id_o] = alloc_ordered;
        end

        if (rd_we_valid) begin
            fifo_valid_n[commit_id_o] = 1'b1;
            alu_bank_owner_oh_n[0] = alu_bank_owner_oh_n[0] & ~alloc_slot_oh;
            alu_bank_owner_oh_n[1] = alu_bank_owner_oh_n[1] & ~alloc_slot_oh;
            lsu_bank_owner_oh_n = lsu_bank_owner_oh_n & ~alloc_slot_oh;
            mul_bank_owner_oh_n = mul_bank_owner_oh_n & ~alloc_slot_oh;
            prev_fifo_push_valid_n = 1'b1;
            prev_fifo_push_id_n = commit_id_o;
        end

        if (alloc_alu_raw) begin
            alu_bank_owner_oh_n[alu_alloc_bank] = alloc_slot_oh;
            alu_alloc_bank_n = ~alu_alloc_bank;
        end

        // 集成核心中 WBU 无条件接收 LSU 完成完成拍接收端直接使用 lsu_load_bypass_i，
        // 下一拍相同数值由寄存 WBU 提交接口提供因此第三份一拍 LSU 写回归属副本不能更早提供操作数，
        // 却会把完成有效组合锥反馈进宽记分牌状态独立或替代写回集成保持能力参数关闭，即可保留原有写回归属跟踪
        if (!LSU_BYPASS_COMMITS_NEXT_CYCLE &&
            lsu_load_bypass_i &&
            !(commit_valid_i && (commit_id_i == lsu_load_bypass_id_i))) begin
            lsu_bank_owner_oh_n = id_to_onehot(lsu_load_bypass_id_i);
        end

        if (mul_bypass_i &&
            !(commit_valid_i && (commit_id_i == mul_bypass_id_i))) begin
            mul_bank_owner_oh_n = id_to_onehot(mul_bypass_id_i);
        end

    end

    // 有效位和写回归属信息在同一时钟沿更新，避免下游看到不配对的提交编号
    // 主记分牌寄存器在同一时钟沿接收组合下一状态，提交和回滚不会留下过期槽位
    always_ff @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            alu_bank_owner_oh[0] <= {FIFO_DEPTH{1'b0}};
            alu_bank_owner_oh[1] <= {FIFO_DEPTH{1'b0}};
            lsu_bank_owner_oh <= {FIFO_DEPTH{1'b0}};
            mul_bank_owner_oh <= {FIFO_DEPTH{1'b0}};
            alu_alloc_bank <= 1'b0;
        end else begin
            fifo_valid <= fifo_valid_n;
            prev_fifo_push_valid <= prev_fifo_push_valid_n;
            alu_bank_owner_oh[0] <= alu_bank_owner_oh_n[0];
            alu_bank_owner_oh[1] <= alu_bank_owner_oh_n[1];
            lsu_bank_owner_oh <= lsu_bank_owner_oh_n;
            mul_bank_owner_oh <= mul_bank_owner_oh_n;
            alu_alloc_bank <= alu_alloc_bank_n;
        end
    end

    // 最近分配有效状态先在本地寄存，再写入两个源寄存器查询表以降低分配信号扇出
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            owner_alloc_valid_q <= 1'b0;
        end else begin
            // x0 写入不会改变可见通用寄存器，因为全部依赖检查均对查询地址作 ZeroReg 资格控制owner_valid 写入逻辑捕获原始有效位，
            // 使地址零比较器远离该时序端点；可能的 owner[0] 写入无害
            owner_alloc_valid_q <= rd_we_valid && alloc_rd_we_i;
        end
    end

    // owner_alloc_valid_q 为低时转发数据项被忽略将其移出异步复位控制集合：只复位有效位在功能上等价，
    // 并避免对地址及提交编号寄存器推断混合置位/复位
    // 写回归属表只在有效分配状态出现时更新，x0 由后续比较条件自动排除
    always_ff @(posedge clk) begin
        if (rst_n) begin
            owner_alloc_addr_q <= alloc_rd_addr_i;
            owner_alloc_id_q <= commit_id_o;
        end
    end

    // 不变量：有效时，每个编码的依赖编号和有效位表示比可见 ID 指令更早的唯一最新已分配结果来源推进时重新加载两字段；
    // ID 保持时退休仅清除有效状态，匹配分配安装新编号且优先于同拍清除，与独热编码的依赖编号和有效位语义一致
    wire rs1_dep_retire =
        (commit_valid_i && (commit_id_i == rs1_dep_id_q)) ||
        (rollback_last_push && (prev_fifo_push_id == rs1_dep_id_q));
    wire rs2_dep_retire =
        (commit_valid_i && (commit_id_i == rs2_dep_id_q)) ||
        (rollback_last_push && (prev_fifo_push_id == rs2_dep_id_q));

    // P5 增强预测模式使用可见性旁寄存器，其余配置保持原有直接依赖判断
    generate
        if ((PIPELINE_STAGES == 5) &&
            ENABLE_BPU_ENHANCED) begin : gen_p5_perf_sticky_retire
            // 完成与回滚不进入有效状态 CE 组合锥掩码保持置位，直至可见数据项替换编号或保持分配安装更新结果来源
            reg rs1_dep_retire_q;
            reg rs2_dep_retire_q;

            assign rs1_dep_visible_live =
                rs1_dep_live_q && !rs1_dep_retire_q;
            assign rs2_dep_visible_live =
                rs2_dep_live_q && !rs2_dep_retire_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    rs1_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
                    rs2_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
                    rs1_dep_live_q <= 1'b0;
                    rs2_dep_live_q <= 1'b0;
                    rs1_dep_retire_q <= 1'b0;
                    rs2_dep_retire_q <= 1'b0;
                end else if (id_payload_advance_i) begin
                    rs1_dep_id_q <= next_rs1_dep_id;
                    rs2_dep_id_q <= next_rs2_dep_id;
                    rs1_dep_live_q <= next_rs1_dep_live;
                    rs2_dep_live_q <= next_rs2_dep_live;
                    rs1_dep_retire_q <= 1'b0;
                    rs2_dep_retire_q <= 1'b0;
                end else begin
                    if (sidecar_alloc_valid && held_rs1_alloc_match_i) begin
                        rs1_dep_id_q <= commit_id_o;
                        rs1_dep_live_q <= 1'b1;
                        rs1_dep_retire_q <= 1'b0;
                    end else begin
                        rs1_dep_retire_q <=
                            rs1_dep_retire_q || rs1_dep_retire;
                    end
                    if (sidecar_alloc_valid && held_rs2_alloc_match_i) begin
                        rs2_dep_id_q <= commit_id_o;
                        rs2_dep_live_q <= 1'b1;
                        rs2_dep_retire_q <= 1'b0;
                    end else begin
                        rs2_dep_retire_q <=
                            rs2_dep_retire_q || rs2_dep_retire;
                    end
                end
            end
        end else begin : gen_default_dependency_sidecars
            assign rs1_dep_visible_live = rs1_dep_live_q;
            assign rs2_dep_visible_live = rs2_dep_live_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    rs1_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
                    rs2_dep_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
                    rs1_dep_live_q <= 1'b0;
                    rs2_dep_live_q <= 1'b0;
                end else if (id_payload_advance_i) begin
                    rs1_dep_id_q <= next_rs1_dep_id;
                    rs2_dep_id_q <= next_rs2_dep_id;
                    rs1_dep_live_q <= next_rs1_dep_live;
                    rs2_dep_live_q <= next_rs2_dep_live;
                end else begin
                    if (rs1_dep_retire) begin
                        rs1_dep_live_q <= 1'b0;
                    end
                    if (rs2_dep_retire) begin
                        rs2_dep_live_q <= 1'b0;
                    end

                    // 已接收当前指令总会释放 ID因此 ID 保持时的分配只能来自较早等待指令，
                    // 其已寄存相等位在此抵达
                    if (sidecar_alloc_valid && held_rs1_alloc_match_i) begin
                        rs1_dep_id_q <= commit_id_o;
                        rs1_dep_live_q <= 1'b1;
                    end
                    if (sidecar_alloc_valid && held_rs2_alloc_match_i) begin
                        rs2_dep_id_q <= commit_id_o;
                        rs2_dep_live_q <= 1'b1;
                    end
                end
            end
        end
    endgenerate

    // 每个槽位的顺序年龄位随分配推进，供提交选择器寻找最早完成项
    always_ff @(posedge clk) begin
        prev_fifo_push_id <= prev_fifo_push_id_n;
        fifo_is_alu <= fifo_is_alu_n;
        fifo_waw_block <= fifo_waw_block_n;
        fifo_ordered <= fifo_ordered_n;
        for (seq_i = 0; seq_i < FIFO_DEPTH; seq_i = seq_i + 1) begin
            fifo_rd_addr[seq_i] <= fifo_rd_addr_n[seq_i];
        end
    end

    // 采用普通时序块，因为上方分布式写回归属存储器还包含仿真初始化尽管 initial 块只建立上电内容，
    // always_ff 仍不允许第二个过程写入者
    always @(posedge clk) begin
        if (owner_alloc_live_q) begin
            latest_owner_rs1[owner_alloc_addr_q] <= owner_alloc_id_q;
            latest_owner_rs2[owner_alloc_addr_q] <= owner_alloc_id_q;
        end
    end

    wire scoreboard_busy = |fifo_valid;
    wire ordered_busy = |ordered_busy_vec;

    assign long_inst_atom_lock_o = scoreboard_busy;
    assign non_alu_busy_o = ordered_busy;
    assign waw_blocked_o = inst_valid_i && waw_hazard_o;
    assign struct_hazard_o = inst_valid_i && rd_we && fifo_full_o;
    assign barrier_hazard_o =
        inst_valid_i &&
        ((is_bjp_inst && ordered_busy) ||
         (full_barrier_i && scoreboard_busy) ||
         (is_mem_store_i && ordered_busy) ||
         (is_csr_inst && ordered_busy));
    assign hazard_blocked_o = raw_hazard_o || waw_blocked_o ||
                              struct_hazard_o || barrier_hazard_o;
    assign stage3_arch_live_o = {(1 << `COMMIT_ID_WIDTH){1'b0}};
    assign stage3_tag_valid_o = 1'b0;
    assign stage3_tag_waddr_o = `ZeroReg;

endmodule

// 配置选择器保留在本源文件中，使封装 IP 文件列表无需额外包含 RTL 成员
// 带寄存配置使用上方完整旁路感知记分牌；直连三级配置使用下方紧凑写回归属记分牌
// 选择器根据两源寄存器依赖编号和可用结果类型生成旁路编码
module hdu_select #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter bit LSU_BYPASS_COMMITS_NEXT_CYCLE = 1'b0
) (
    input wire clk,
    input wire rst_n,
    input wire rd_we_valid,
    input wire id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    input wire held_rs1_alloc_match_i,
    input wire held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire rd_we,
    input wire rs1_re,
    input wire rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire inst_valid_i,
    input wire is_mem_inst_i,
    input wire is_mem_store_i,
    input wire bjp_cond_compare_i,
    input wire full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i,
    input wire mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i,
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire flush_pop_i,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);
    // P3 使用紧凑选择规则，其他流水配置可保留完整旁路来源编码
    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage
            hdu_stage3_compact u_hdu (.*);
        end else begin : gen_registered
            hdu #(
                .PIPELINE_STAGES(PIPELINE_STAGES),
                .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
                .LSU_BYPASS_COMMITS_NEXT_CYCLE(
                    LSU_BYPASS_COMMITS_NEXT_CYCLE)
            ) u_hdu (.*);
        end
    endgenerate
endmodule

// 直连 IF/EX/WB 配置使用四个传输编号编号在 WBU 报告响应前保持占用；架构有效状态独立保存，
// 刷新后的响应可安全清空而不更新 GPRP3 没有通用旁路网络，RAW 与 WAW 使用四项目的寄存器 CAM 而非写回归属 RAM
// P3 紧凑冒险单元以小型 CAM 保存未完成目的寄存器和固定传输编号
module hdu_stage3_compact (
    input wire clk,
    input wire rst_n,
    input wire rd_we_valid,
    input wire id_payload_advance_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_rs2_addr_i,
    input wire held_rs1_alloc_match_i,
    input wire held_rs2_alloc_match_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr_i,
    input wire rd_we,
    input wire rs1_re,
    input wire rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire inst_valid_i,
    input wire is_mem_inst_i,
    input wire is_mem_store_i,
    input wire bjp_cond_compare_i,
    input wire full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i,
    input wire mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i,
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire flush_pop_i,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire agu_forward_candidate_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,
    output wire                        stage3_tag_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o
);
    localparam int FIFO_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [FIFO_DEPTH-1:0] slot_valid;
    reg [`REG_ADDR_WIDTH-1:0] slot_rd_addr [0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] slot_ordered;
    reg [FIFO_DEPTH-1:0] arch_live;

    wire [FIFO_DEPTH-1:0] free_slots = ~slot_valid;
    assign fifo_full_o = ~(|free_slots);
    assign commit_id_o =
        free_slots[0] ? `COMMIT_ID_WIDTH'd0 :
        free_slots[1] ? `COMMIT_ID_WIDTH'd1 :
        free_slots[2] ? `COMMIT_ID_WIDTH'd2 :
        free_slots[3] ? `COMMIT_ID_WIDTH'd3 :
                        `COMMIT_ID_WIDTH'd0;

    // 传输编号在完成清空其槽前不能复用WBU 从同一编号表取得架构目的寄存器，
    // 因而在此比较第二份结果来源携带地址既冗余，又会让全部五位地址进入完成组合锥
    // 被取消编号仍保持有效至该匹配将其清空，架构有效状态在下方独立保存
    wire commit_slot_match =
        commit_valid_i && slot_valid[commit_id_i];
    wire [FIFO_DEPTH-1:0] commit_slot_oh = commit_slot_match ?
        ({{(FIFO_DEPTH-1){1'b0}}, 1'b1} << commit_id_i) :
        {FIFO_DEPTH{1'b0}};

    // 完成结果在本拍对 GPR 读端口可见，因此仅从 RAW/WAW 查询移除该完成编号
    // 下方 WBU 有效状态输出不能使用该掩码值：WBU 仍须在此沿写入完成的有效结果
    wire [FIFO_DEPTH-1:0] query_live_slots =
        arch_live & ~commit_slot_oh & {FIFO_DEPTH{!flush_pop_i}};
    wire [FIFO_DEPTH-1:0] rs1_cam_match;
    wire [FIFO_DEPTH-1:0] rs2_cam_match;
    wire [FIFO_DEPTH-1:0] rd_cam_match;
    genvar cam_slot;
    // CAM 每槽并行比较两源寄存器，避免读取端使用可变索引的宽表结构
    generate
        for (cam_slot = 0; cam_slot < FIFO_DEPTH;
             cam_slot = cam_slot + 1) begin : gen_destination_cam
            assign rs1_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rs1_re &&
                (rs1_addr_i != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rs1_addr_i);
            assign rs2_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rs2_re &&
                (rs2_addr_i != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rs2_addr_i);
            assign rd_cam_match[cam_slot] =
                query_live_slots[cam_slot] && rd_we &&
                (rd_addr != `ZeroReg) &&
                (slot_rd_addr[cam_slot] == rd_addr);
        end
    endgenerate

    wire rs1_raw = |rs1_cam_match;
    wire rs2_raw = |rs2_cam_match;

    assign rs1_dep_valid_o = rs1_raw;
    assign rs2_dep_valid_o = rs2_raw;
    // 完整 WAW 阻塞使每个有效目的寄存器唯一；保留静态优先级编码器作为 CAM 结果的防御性规范化
    assign rs1_dep_id_o = !rs1_raw ? {`COMMIT_ID_WIDTH{1'b0}} :
                          rs1_cam_match[0] ? `COMMIT_ID_WIDTH'd0 :
                          rs1_cam_match[1] ? `COMMIT_ID_WIDTH'd1 :
                          rs1_cam_match[2] ? `COMMIT_ID_WIDTH'd2 :
                          rs1_cam_match[3] ? `COMMIT_ID_WIDTH'd3 :
                                              {`COMMIT_ID_WIDTH{1'b0}};
    assign rs2_dep_id_o = !rs2_raw ? {`COMMIT_ID_WIDTH{1'b0}} :
                          rs2_cam_match[0] ? `COMMIT_ID_WIDTH'd0 :
                          rs2_cam_match[1] ? `COMMIT_ID_WIDTH'd1 :
                          rs2_cam_match[2] ? `COMMIT_ID_WIDTH'd2 :
                          rs2_cam_match[3] ? `COMMIT_ID_WIDTH'd3 :
                                              {`COMMIT_ID_WIDTH{1'b0}};
    assign rs1_dep_blocked_o = rs1_raw;
    assign rs2_dep_blocked_o = rs2_raw;
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;
    assign raw_hazard_o =
        inst_valid_i && (rs1_dep_blocked_o || rs2_dep_blocked_o);

    // 三级配置不会将当前依赖直接回送 EXU等待槽由已寄存写回或结果来源显式旁路脉冲唤醒，
    // 因此全部当前 EXU 旁路选择器均为常量
    assign bypass_src_op1_o = {`BYPASS_SRC_WIDTH{1'b0}};
    assign bypass_src_op2_o = {`BYPASS_SRC_WIDTH{1'b0}};
    assign bypass_bank_op1_o = 1'b0;
    assign bypass_bank_op2_o = 1'b0;

    assign agu_forward_candidate_op1_o = 1'b0;
    assign agu_forward_op1_o = 1'b0;

    assign waw_hazard_o = |rd_cam_match;
    assign waw_blocked_o = inst_valid_i && waw_hazard_o;

    wire [FIFO_DEPTH-1:0] ordered_live_slots = query_live_slots;
    wire scoreboard_busy = |slot_valid;
    wire ordered_busy = |(ordered_live_slots & slot_ordered);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);

    assign long_inst_atom_lock_o = scoreboard_busy;
    assign non_alu_busy_o = ordered_busy;
    assign struct_hazard_o = inst_valid_i && rd_we && fifo_full_o;
    assign barrier_hazard_o =
        inst_valid_i &&
        ((is_bjp_inst && ordered_busy) ||
         (full_barrier_i && scoreboard_busy) ||
         (is_mem_store_i && ordered_busy) ||
         (is_csr_inst && ordered_busy));
    assign hazard_blocked_o =
        raw_hazard_o || waw_blocked_o ||
        struct_hazard_o || barrier_hazard_o;

    wire alloc_ordered =
        (alloc_ex_info_bus_i[2] && !alloc_ex_info_bus_i[0]) ||
        (!alloc_ex_info_bus_i[2] && alloc_ex_info_bus_i[1] &&
         alloc_ex_info_bus_i[0]);
    wire alloc_fire = rd_we_valid && alloc_rd_we_i &&
        (alloc_rd_addr_i != `ZeroReg) && !fifo_full_o;

    // P3 等待 WBU，而不选择旁路结果数据组
    assign alu_result_bank_o = 1'b0;
    // 该表用于传输查询而非架构有效状态查询：flush 清除 arch_live，却刻意保持 slot_valid 至观察到被取消响应并清空编号
    // 对读取作资格控制可保护从未分配槽的未初始化数据项位
    wire stage3_tag_lookup_hit =
        stage3_tag_query_valid_i && slot_valid[stage3_tag_query_id_i];
    assign stage3_tag_valid_o = stage3_tag_lookup_hit;
    assign stage3_tag_waddr_o = stage3_tag_lookup_hit ?
        slot_rd_addr[stage3_tag_query_id_i] : `ZeroReg;
    // stage3_arch_live_o 不得屏蔽同拍完成WBU 观察该向量以决定完成结果是否可写入通用寄存器
    assign stage3_arch_live_o =
        arch_live & {FIFO_DEPTH{!flush_pop_i}};

    // CAM 状态机处理分配、提交和 flush；传输编号释放后，槽位才能被后续指令复用
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slot_valid <= {FIFO_DEPTH{1'b0}};
            arch_live <= {FIFO_DEPTH{1'b0}};
            slot_ordered <= {FIFO_DEPTH{1'b0}};
        end else begin
            if (commit_slot_match) begin
                slot_valid[commit_id_i] <= 1'b0;
                arch_live[commit_id_i] <= 1'b0;
                slot_ordered[commit_id_i] <= 1'b0;
            end

            if (alloc_fire) begin
                slot_valid[commit_id_o] <= 1'b1;
                arch_live[commit_id_o] <= 1'b1;
                slot_rd_addr[commit_id_o] <= alloc_rd_addr_i;
                slot_ordered[commit_id_o] <= alloc_ordered;
            end

            // flush 不会释放传输编号：其响应仍抵达 WBU，且必须退休保留编号仅架构有效状态消失，
            // 从而抑制 RAW/WAW 及 GPR 写入
            if (flush_pop_i)
                arch_live <= {FIFO_DEPTH{1'b0}};
        end
    end

endmodule
