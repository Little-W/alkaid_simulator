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

// 写回单元 - 负责寄存器写回逻辑和仲裁优先级
// 写回级选择唯一有效的执行结果，并更新通用寄存器和 CSR
// 提交编号用于滤除已经取消的指令，避免错误路径结果写入架构状态
// 候选数据保留来源选择号，控制仲裁无需复制宽数据比较逻辑
module wbu #(
    parameter int PIPELINE_STAGES = 5,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0
) (
    input wire clk,
    input wire rst_n,

    // 发射侧分配信息，用于写回侧WAW最新值过滤
    input wire                        alloc_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0] alloc_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] alloc_commit_id_i,
    // 跳转修正可能在本模块的延迟写回归属表更新前取消最新分配
    input wire                        alloc_rollback_i,
    input wire [`COMMIT_ID_WIDTH-1:0] alloc_rollback_commit_id_i,
    // P5 的原始 CLINT 事件可能与刚捕获分配的延迟写回归属表写入同拍出现
    // 在该提交编号进入三份写回归属查询表前，仅抑制这一项分配
    input wire                        alloc_prewrite_inhibit_i,
    input wire [`COMMIT_ID_WIDTH-1:0]
                                      alloc_prewrite_inhibit_commit_id_i,
    // P3 的固定传输编号有效位阻止已取消响应更新通用寄存器
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_i,
    // P3 专用编号表查询接口只使用已选来源的传输编号
    // HDU 保存传输编号与目的寄存器的对应关系，完成项无需携带来源侧的五位地址
    input wire                         stage3_tag_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_i,
    output wire                        stage3_tag_query_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] stage3_tag_query_id_o,

    // 来自EXU的ALU数据
    input  wire [ `REG_DATA_WIDTH-1:0] alu_reg_wdata_i,
    input  wire                        alu_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id_i,  // ALU指令ID
    input  wire                        alu_ticket_valid_i,
    output wire                        alu_ready_o,      // ALU握手信号

    // 来自EXU的乘法数据
    input  wire [ `REG_DATA_WIDTH-1:0] mul_reg_wdata_i,
    input  wire                        mul_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] mul_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_i,  // 乘法指令ID
    input  wire                        mul_ticket_valid_i,
    output wire                        mul_ready_o,      // MUL握手信号

    // 来自EXU的除法数据
    input  wire [ `REG_DATA_WIDTH-1:0] div_reg_wdata_i,
    input  wire                        div_reg_we_i,
    input  wire [ `REG_ADDR_WIDTH-1:0] div_reg_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_i,  // 除法指令ID
    input  wire                        div_ticket_valid_i,
    output wire                        div_ready_o,      // DIV握手信号

    // 来自EXU的CSR数据
    input  wire [ `REG_DATA_WIDTH-1:0] csr_wdata_i,
    input  wire                        csr_we_i,
    input  wire [ `BUS_ADDR_WIDTH-1:0] csr_waddr_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] csr_commit_id_i,  // CSR指令ID
    output wire                        csr_ready_o,      // CSR握手信号

    // CSR寄存器写数据输入
    input wire [`REG_DATA_WIDTH-1:0] csr_reg_wdata_i,
    input wire [`REG_ADDR_WIDTH-1:0] csr_reg_waddr_i,  // 保留寄存器写地址输入
    input wire                       csr_reg_we_i,     // csr写回使能输入
    input wire                       csr_ticket_valid_i,

    // 来自EXU的lsu/LSU数据
    input wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata_i,
    input wire                        lsu_reg_we_i,
    input wire                        lsu_reg_hot_we_i,
    input wire [ `REG_ADDR_WIDTH-1:0] lsu_pending_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_pending_commit_id_i,
    input wire                        lsu_pending_ticket_valid_i,
    input wire [ `REG_ADDR_WIDTH-1:0] lsu_hot_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] lsu_hot_commit_id_i,
    input wire                        lsu_hot_ticket_valid_i,

    // 长指令完成信号（对接hazard_detection）
    output wire                        commit_valid_o,  // 指令完成有效信号
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,     // 完成指令ID

    // 寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    // 已寄存的写回来源和数据组
    // 发射级并行评估各数据组的热表命中结果，地址和标签查找完成后才使用该选择号
    output wire [2:0]                 reg_wdata_src_sel_o,
    output wire [7:0][`REG_DATA_WIDTH-1:0] reg_wdata_candidates_o,

    // CSR寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o
);

    // P3 使用专用紧凑写回实现；更深流水使用缓冲和写回归属表处理多源完成
    generate
        if (PIPELINE_STAGES == 3) begin : gen_three_stage_wbu
            // P3 没有独立的深写回队列，因此按固定优先级选择当前完成结果
            wire lsu_active = lsu_reg_we_i;
            wire mul_active = mul_reg_we_i;
            wire div_active = div_reg_we_i;
            wire csr_reg_active = csr_reg_we_i;
            wire alu_active = alu_reg_we_i;

            // 直接执行路径可能与较早 LSU/MUL 结果同拍产生 ALU 结果
            // 单项 ALU 暂存避免该常见冲突阻塞 EX，并使 P3 仅保存一组数据和传输编号
            // 目的寄存器仍只由 HDU 编号表保存，因此 RV32 暂存不需要冗余 rd 字段
            // 单项 ALU 暂存器吸收 ALU 与较早长操作同拍完成的冲突，目的寄存器由编号表查出
            logic [`REG_DATA_WIDTH-1:0] alu_skid_wdata_q;
            logic [`COMMIT_ID_WIDTH-1:0] alu_skid_commit_id_q;
            logic alu_skid_valid_q;
            wire alu_skid_empty = !alu_skid_valid_q;
            wire alu_skid_full = alu_skid_valid_q;
            wire alu_skid_push;
            wire alu_skid_pop;

            wire non_alu_active =
                lsu_active || mul_active || div_active || csr_reg_active;
            assign alu_skid_pop = !non_alu_active && !alu_skid_empty;
            wire alu_direct_select =
                alu_active && !non_alu_active && alu_skid_empty;
            assign alu_skid_push =
                // P3 暂存槽只接收发射时获得有效 HDU 传输编号的结果
                // 已取消或写 x0 的 ALU 数据项仍遵循正常 ready 协议，但排空时不会
                // 被误认为属于新请求的传输编号
                alu_active && alu_ticket_valid_i && !alu_direct_select &&
                (!alu_skid_full || alu_skid_pop);

            // 同拍排空和重新装入会在同一时钟沿替换暂存响应，维持每拍一项的写回排空率
            assign mul_ready_o = !lsu_active;
            assign div_ready_o = !lsu_active && !mul_active;
            assign csr_ready_o =
                !lsu_active && !mul_active && !div_active;
            assign alu_ready_o = !alu_skid_full || alu_skid_pop;

            // 数据项不复位；有效位是唯一可见状态，清零 34 个数据项触发器会增加
            // P3 面积配置不需要的复位控制逻辑
            // 暂存数据仅在新 ALU 结果入槽时写入，取出时不需要额外清零数据位
            always_ff @(posedge clk) begin
                if (alu_skid_push) begin
                    alu_skid_wdata_q <= alu_reg_wdata_i;
                    alu_skid_commit_id_q <= alu_commit_id_i;
                end
            end

            // 暂存有效位状态机在入槽、出槽和复位之间维护唯一未提交 ALU 结果
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    alu_skid_valid_q <= 1'b0;
                end else if (alu_skid_push) begin
                    alu_skid_valid_q <= 1'b1;
                end else if (alu_skid_pop) begin
                    alu_skid_valid_q <= 1'b0;
                end
            end

            // selected_* 是本拍唯一可提交项，数据、提交号和传输编号必须同步选择
            logic [`REG_DATA_WIDTH-1:0] selected_wdata;
            logic [`COMMIT_ID_WIDTH-1:0] selected_commit_id;
            logic selected_valid;
            logic selected_ticket_valid;

            // 访存结果优先于其他完成项，保证较早等待的外部读响应不会被饿死
            always_comb begin
                selected_wdata = `ZeroWord;
                selected_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
                selected_valid = 1'b0;
                selected_ticket_valid = 1'b0;

                if (lsu_active) begin
                    selected_wdata = lsu_reg_wdata_i;
                    selected_commit_id = lsu_reg_hot_we_i ?
                        lsu_hot_commit_id_i : lsu_pending_commit_id_i;
                    selected_valid = 1'b1;
                    selected_ticket_valid = lsu_reg_hot_we_i ?
                        lsu_hot_ticket_valid_i :
                        lsu_pending_ticket_valid_i;
                end else if (mul_active) begin
                    selected_wdata = mul_reg_wdata_i;
                    selected_commit_id = mul_commit_id_i;
                    selected_valid = 1'b1;
                    selected_ticket_valid = mul_ticket_valid_i;
                end else if (div_active) begin
                    selected_wdata = div_reg_wdata_i;
                    selected_commit_id = div_commit_id_i;
                    selected_valid = 1'b1;
                    selected_ticket_valid = div_ticket_valid_i;
                end else if (csr_reg_active) begin
                    selected_wdata = csr_reg_wdata_i;
                    selected_commit_id = csr_commit_id_i;
                    selected_valid = 1'b1;
                    selected_ticket_valid = csr_ticket_valid_i;
                end else if (!alu_skid_empty) begin
                    selected_wdata = alu_skid_wdata_q;
                    selected_commit_id = alu_skid_commit_id_q;
                    selected_valid = 1'b1;
                    selected_ticket_valid = 1'b1;
                end else if (alu_active) begin
                    selected_wdata = alu_reg_wdata_i;
                    selected_commit_id = alu_commit_id_i;
                    selected_valid = 1'b1;
                    selected_ticket_valid = alu_ticket_valid_i;
                end
            end

            // ALU 结果可能与发射级分配编号同拍到达 WBU，此时数据项尚未进入 HDU 表，
            // 因而该情况使用本地分配地址其他暂存响应均按紧凑提交编号查询 HDU 表，
            // P3 暂存槽不再需要来源侧目的地址数据项
            // 同拍分配的结果尚未写入 HDU 表，需要临时使用分配端目的寄存器
            wire selected_same_cycle_alloc =
                selected_valid && selected_ticket_valid && alloc_valid_i &&
                (alloc_commit_id_i == selected_commit_id);
            // `selected_ticket_valid` 表示结果来源在发射时已获得传输编号，既覆盖从未分配的
            // rd=x0，也覆盖提交编号已给出后被取消的请求HDU 表再确认暂存项的
            // HDU 表再确认暂存项的传输编号与目的寄存器地址是否匹配
            wire selected_wb_eligible = selected_valid &&
                                        (selected_same_cycle_alloc ||
                                         selected_ticket_valid);
            wire selected_transport_valid = selected_same_cycle_alloc ||
                (selected_valid && selected_ticket_valid &&
                 stage3_tag_valid_i);
            wire [`REG_ADDR_WIDTH-1:0] selected_waddr =
                selected_same_cycle_alloc ? alloc_waddr_i :
                stage3_tag_waddr_i;

            assign stage3_tag_query_valid_o = selected_valid &&
                                              selected_ticket_valid &&
                                              !selected_same_cycle_alloc;
            assign stage3_tag_query_id_o = selected_commit_id;

            // P3 HDU 阻止所有有效 WAW，因此传输编号的架构有效性足以判断结果是否仍可写回
            // 已接收分配项覆盖时钟沿后 arch_live 尚未可见的单周期结果传输有效性
            // 仍单独保留，使已取消响应也能报告完成并释放 HDU 保存的传输编号
            wire selected_stage3_live =
                selected_same_cycle_alloc ? 1'b1 :
                (selected_transport_valid &&
                 stage3_arch_live_i[selected_commit_id]);
            wire selected_publish = selected_valid && selected_wb_eligible &&
                                    selected_transport_valid;

            logic [`REG_DATA_WIDTH-1:0] reg_wdata_q;
            logic [`REG_ADDR_WIDTH-1:0] reg_waddr_q;
            logic [`COMMIT_ID_WIDTH-1:0] commit_id_q;
            logic reg_we_q;
            logic commit_valid_q;
            logic csr_we_q;
            logic [`REG_DATA_WIDTH-1:0] csr_wdata_q;
            logic [`BUS_ADDR_WIDTH-1:0] csr_waddr_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    reg_we_q <= 1'b0;
                    commit_valid_q <= 1'b0;
                    csr_we_q <= 1'b0;
                end else begin
                    reg_we_q <= selected_publish && selected_stage3_live;
                    // 只有真实来源响应携带发射时的有效资格并拥有选中的传输编号，才允许发布完成
                    // flush 后响应仍向 HDU 报告完成，但 arch_live 会独立禁止通用寄存器写入
                    commit_valid_q <= selected_publish;
                    // CSR 状态拥有独立架构写端口，可与长指令完成项并行更新
                    csr_we_q <= csr_we_i;
                end
            end

            // 写回数据项与提交号一起寄存，下一拍寄存器文件只看到稳定的一条提交记录
            always_ff @(posedge clk) begin
                reg_wdata_q <= selected_wdata;
                reg_waddr_q <= selected_waddr;
                commit_id_q <= selected_commit_id;
                csr_wdata_q <= csr_wdata_i;
                csr_waddr_q <= csr_waddr_i;
            end

            assign reg_wdata_o = reg_wdata_q;
            assign reg_we_o = reg_we_q;
            assign reg_waddr_o = reg_waddr_q;
            assign commit_valid_o = commit_valid_q;
            assign commit_id_o = commit_id_q;
            assign reg_wdata_src_sel_o = 3'd1;
            assign reg_wdata_candidates_o[0] = `ZeroWord;
            assign reg_wdata_candidates_o[1] = reg_wdata_q;
            assign reg_wdata_candidates_o[2] = `ZeroWord;
            assign reg_wdata_candidates_o[3] = `ZeroWord;
            assign reg_wdata_candidates_o[4] = `ZeroWord;
            assign reg_wdata_candidates_o[5] = `ZeroWord;
            assign reg_wdata_candidates_o[6] = `ZeroWord;
            assign reg_wdata_candidates_o[7] = `ZeroWord;
            assign csr_wdata_o = csr_wdata_q;
            assign csr_we_o = csr_we_q;
            assign csr_waddr_o = csr_waddr_q;

        end else begin : gen_registered_wbu

    assign stage3_tag_query_valid_o = 1'b0;
    assign stage3_tag_query_id_o = {`COMMIT_ID_WIDTH{1'b0}};

    // 较深流水使用小型结果缓冲，吸收 ALU 与多周期单元同拍完成的冲突
    localparam int unsigned MUL_FIFO_DEPTH = 1;
    localparam int unsigned ALU_FIFO_DEPTH = 2;
    localparam int unsigned WB_REG_COUNT = (1 << `REG_ADDR_WIDTH);

    // 乘法缓冲深度为一，乘法器的 ready 协议保证不会覆盖未提交结果
    wire [`REG_DATA_WIDTH-1:0] mul_fifo_wdata;
    wire [`REG_ADDR_WIDTH-1:0] mul_fifo_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] mul_fifo_commit_id;
    wire mul_fifo_push, mul_fifo_pop;
    wire mul_fifo_full, mul_fifo_empty;

    reg_wb_fifo #(.FIFO_DEPTH(MUL_FIFO_DEPTH)) mul_fifo_inst (
        .clk(clk),
        .rst_n(rst_n),
        .wdata_i(mul_reg_wdata_i),
        .waddr_i(mul_reg_waddr_i),
        .commit_id_i(mul_commit_id_i),
        .push(mul_fifo_push),
        .pop(mul_fifo_pop),
        .wdata_o(mul_fifo_wdata),
        .waddr_o(mul_fifo_waddr),
        .commit_id_o(mul_fifo_commit_id),
        .full(mul_fifo_full),
        .empty(mul_fifo_empty),
        .count()
    );

    // ALU 缓冲比乘法多一项，以处理连续单周期算术结果与访存响应竞争
    wire [`REG_DATA_WIDTH-1:0] alu_fifo_wdata;
    wire [`REG_ADDR_WIDTH-1:0] alu_fifo_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] alu_fifo_commit_id;
    wire alu_fifo_push, alu_fifo_pop;
    wire alu_fifo_full, alu_fifo_empty;

    reg_wb_fifo #(.FIFO_DEPTH(ALU_FIFO_DEPTH)) alu_fifo_inst (
        .clk(clk),
        .rst_n(rst_n),
        .wdata_i(alu_reg_wdata_i),
        .waddr_i(alu_reg_waddr_i),
        .commit_id_i(alu_commit_id_i),
        .push(alu_fifo_push),
        .pop(alu_fifo_pop),
        .wdata_o(alu_fifo_wdata),
        .waddr_o(alu_fifo_waddr),
        .commit_id_o(alu_fifo_commit_id),
        .full(alu_fifo_full),
        .empty(alu_fifo_empty),
        .count()
    );

    // 写回仲裁优先级固定为 LSU、缓冲结果、直接结果，便于验证提交顺序
    // 优先级: LSU > MUL FIFO > ALU FIFO > ALU > MUL > DIV > CSR
    wire lsu_active = lsu_reg_we_i;
    wire mul_active = mul_reg_we_i;
    wire div_active = div_reg_we_i;
    wire csr_reg_active = csr_reg_we_i;
    wire alu_active = alu_reg_we_i;

    // 任一缓冲非空时，新的直接 ALU/MUL 结果必须排在已保存结果之后
    wire any_fifo_valid = !mul_fifo_empty || !alu_fifo_empty;

    // 四项 WAW 过滤器镜像四个未完成记分牌槽，并在每次分配时比较所有已存目的寄存器
    // 这不仅保存了冗余状态，还使较晚的发射决定驱动每个槽位有效触发器的使能
    //
    // WBU 在该处采用反向记录：每个通用寄存器地址保存最近一次分配的提交编号完成项仅在
    // 自身提交编号与该地址记录相同时写入通用寄存器未完成时提交编号不会复用，过期表项
    // 无需显式清除或单独保存有效位表不复位，可推导为小型分布式 RAM 而非全局使能触发器组
    // 最近写回归属表按目的寄存器记录最近一次分配的提交号，写回时据此过滤已被覆盖的较早结果
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner [0:WB_REG_COUNT-1];

    // AXI RVALID 不参与两份 LSU 写回归属查询的地址普通或原子完成项使用响应前
    // 已稳定的挂起 LSU 目的寄存器、commit_id 和有效状态，零延迟热表完成项使用当前热表目的寄存器、commit_id 和有效状态两者持续并行查询，
    // 晚到的结果有效位和类别只在两个一位命中结果间选择物理分离的小表避免端口共享
    // 重新形成 RVALID、目的寄存器和 commit_id 选择、LUTRAM 与比较的长组合路径
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner_lsu_pending [0:WB_REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] wb_reg_owner_lsu_hot [0:WB_REG_COUNT-1];

    // 分配接收是较晚的发射决定，因此先在 WBU 保存为窄分配有效位，而不直接驱动全核三份
    // 写回归属 LUTRAM 的写使能表在下一拍使用该有效位；写入前该有效位就是对应地址的最新
    // 写回归属旁路项，因此完成过滤的可见时刻保持不变：分配同拍的较早结果仍看到
    // 时钟沿前的写回归属；从下一拍起最新分配生效，即使延迟 LUTRAM 写入尚未发生
    // 连续分配安全，因为有效位始终表示最近采样的分配，而 RAM 中保留更早分配
    // 延迟分配状态保存写表所需的窄字段，并在写入前接受回滚或异常抑制
    reg                        wb_alloc_valid_q;
    reg [ `REG_ADDR_WIDTH-1:0] wb_alloc_waddr_q;
    reg [`COMMIT_ID_WIDTH-1:0] wb_alloc_commit_id_q;
    wire wb_alloc_rollback_match =
        alloc_rollback_i &&
        (alloc_rollback_commit_id_i == wb_alloc_commit_id_q);
    wire wb_alloc_prewrite_inhibit_match;
        if ((PIPELINE_STAGES == 5) &&
            ENABLE_BPU_ENHANCED) begin : gen_p5_perf_prewrite_inhibit
            assign wb_alloc_prewrite_inhibit_match =
                alloc_prewrite_inhibit_i &&
                (alloc_prewrite_inhibit_commit_id_i ==
                 wb_alloc_commit_id_q);
        end else begin : gen_default_prewrite_inhibit
            assign wb_alloc_prewrite_inhibit_match = 1'b0;
        end
    // 回滚或预写抑制会撤销尚未写入写回归属表的分配有效状态
    wire wb_alloc_live_q = wb_alloc_valid_q &&
                           !wb_alloc_rollback_match &&
                           !wb_alloc_prewrite_inhibit_match;

    // 写回归属查询优先使用同拍或上一拍的分配有效状态，再回退到分布式 RAM 的已存内容
    wire lsu_pending_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == lsu_pending_reg_waddr_i);
    wire lsu_pending_owner_forward =
        wb_alloc_live_q &&
        (wb_alloc_waddr_q == lsu_pending_reg_waddr_i);
    wire lsu_pending_owner_match =
        (lsu_pending_reg_waddr_i != `ZeroReg) &&
        (lsu_pending_owner_forward_now ?
            (alloc_commit_id_i == lsu_pending_commit_id_i) :
         lsu_pending_owner_forward ?
            (wb_alloc_commit_id_q == lsu_pending_commit_id_i) :
            (wb_reg_owner_lsu_pending[lsu_pending_reg_waddr_i] ==
             lsu_pending_commit_id_i));
    wire lsu_hot_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == lsu_hot_reg_waddr_i);
    wire lsu_hot_owner_forward =
        wb_alloc_live_q &&
        (wb_alloc_waddr_q == lsu_hot_reg_waddr_i);
    wire lsu_hot_owner_match =
        (lsu_hot_reg_waddr_i != `ZeroReg) &&
        (lsu_hot_owner_forward_now ?
            (alloc_commit_id_i == lsu_hot_commit_id_i) :
         lsu_hot_owner_forward ?
            (wb_alloc_commit_id_q == lsu_hot_commit_id_i) :
            (wb_reg_owner_lsu_hot[lsu_hot_reg_waddr_i] ==
             lsu_hot_commit_id_i));
    wire lsu_owner_match =
        lsu_reg_hot_we_i ? lsu_hot_owner_match : lsu_pending_owner_match;

    // ready 信号在 FIFO 未满时有效，使结果来源可以继续发送数据
    assign mul_ready_o = !mul_fifo_full;
    assign alu_ready_o = !alu_fifo_full;

    // 非 LSU 仲裁候选不等待较晚的 LSU 有效位即可完整形成实际接收和出队仍保持
    // LSU 优先级，但候选结果数据、目的寄存器和 commit_id 及其写回归属查询与 LSU 路径并行稳定，避免形成
    // RVALID、非 LSU 选择、共享写回归属 RAM 的同样长组合路径
    wire non_lsu_mul_fifo_sel = !mul_fifo_empty;
    wire non_lsu_alu_fifo_sel = mul_fifo_empty && !alu_fifo_empty;
    wire non_lsu_alu_sel = !any_fifo_valid && alu_active;
    wire non_lsu_mul_sel = !any_fifo_valid && !alu_active && mul_active;
    wire non_lsu_div_sel = !any_fifo_valid && !alu_active && !mul_active &&
                           div_active;
    wire non_lsu_csr_sel = !any_fifo_valid && !alu_active && !mul_active &&
                           !div_active && csr_reg_active;

    // LSU 仍保持最终仲裁优先级这些限定使能保持已有 FIFO 出队和结果来源的 ready 行为
    wire mul_fifo_en = non_lsu_mul_fifo_sel && !lsu_active;
    wire alu_fifo_en = non_lsu_alu_fifo_sel && !lsu_active;
    wire alu_en = non_lsu_alu_sel && !lsu_active;
    wire mul_en = non_lsu_mul_sel && !lsu_active;
    wire div_en = non_lsu_div_sel && !lsu_active;
    wire csr_en = non_lsu_csr_sel && !lsu_active;

    assign div_ready_o = !div_active || div_en;
    assign csr_ready_o = !csr_reg_active || csr_en;

    // FIFO操作控制
    assign mul_fifo_push = mul_active && mul_ready_o && (lsu_active || alu_active || any_fifo_valid);
    assign mul_fifo_pop = mul_fifo_en;

    assign alu_fifo_push = alu_active && alu_ready_o && (lsu_active || any_fifo_valid);
    assign alu_fifo_pop = alu_fifo_en;

    // 来源编码与候选数据阵列一一对应，最终写回多路选择器只依据该窄编码工作
    localparam logic [2:0] WB_SRC_NONE     = 3'd0;
    localparam logic [2:0] WB_SRC_LSU      = 3'd1;
    localparam logic [2:0] WB_SRC_MUL_FIFO = 3'd2;
    localparam logic [2:0] WB_SRC_ALU_FIFO = 3'd3;
    localparam logic [2:0] WB_SRC_MUL      = 3'd4;
    localparam logic [2:0] WB_SRC_DIV      = 3'd5;
    localparam logic [2:0] WB_SRC_ALU      = 3'd6;
    localparam logic [2:0] WB_SRC_CSR      = 3'd7;

    // === 写地址/提交号/来源选择 ===
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_r;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_r;
    logic reg_we_r;
    logic commit_valid_sel;
    logic [2:0] wb_src_sel_r;
    logic [`REG_ADDR_WIDTH-1:0] non_lsu_reg_waddr;
    logic [`COMMIT_ID_WIDTH-1:0] non_lsu_commit_id;
    logic non_lsu_valid;
    logic [2:0] non_lsu_src_sel;
    wire commit_valid_r;

    // 非访存候选先独立计算，写回归属表 RAM 可与 LSU 候选的查询并行进行
    always_comb begin
        non_lsu_reg_waddr = {`REG_ADDR_WIDTH{1'b0}};
        non_lsu_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
        non_lsu_valid = 1'b0;
        non_lsu_src_sel = WB_SRC_NONE;

        if (non_lsu_mul_fifo_sel) begin
            non_lsu_reg_waddr = mul_fifo_waddr;
            non_lsu_commit_id = mul_fifo_commit_id;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_MUL_FIFO;
        end else if (non_lsu_alu_fifo_sel) begin
            non_lsu_reg_waddr = alu_fifo_waddr;
            non_lsu_commit_id = alu_fifo_commit_id;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_ALU_FIFO;
        end else if (non_lsu_alu_sel) begin
            non_lsu_reg_waddr = alu_reg_waddr_i;
            non_lsu_commit_id = alu_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_ALU;
        end else if (non_lsu_mul_sel) begin
            non_lsu_reg_waddr = mul_reg_waddr_i;
            non_lsu_commit_id = mul_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_MUL;
        end else if (non_lsu_div_sel) begin
            non_lsu_reg_waddr = div_reg_waddr_i;
            non_lsu_commit_id = div_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_DIV;
        end else if (non_lsu_csr_sel) begin
            non_lsu_reg_waddr = csr_reg_waddr_i;
            non_lsu_commit_id = csr_commit_id_i;
            non_lsu_valid = 1'b1;
            non_lsu_src_sel = WB_SRC_CSR;
        end
    end

    // 非访存完成项的写回归属判断与 LSU 判断并行进行，最后仲裁不再访问 RAM
    wire non_lsu_owner_forward_now =
        (PIPELINE_STAGES == 3) && alloc_valid_i &&
        (alloc_waddr_i == non_lsu_reg_waddr);
    wire non_lsu_owner_forward =
        wb_alloc_live_q && (wb_alloc_waddr_q == non_lsu_reg_waddr);
    wire non_lsu_owner_match =
        non_lsu_valid && (non_lsu_reg_waddr != `ZeroReg) &&
        (non_lsu_owner_forward_now ?
            (alloc_commit_id_i == non_lsu_commit_id) :
         non_lsu_owner_forward ?
            (wb_alloc_commit_id_q == non_lsu_commit_id) :
            (wb_reg_owner[non_lsu_reg_waddr] == non_lsu_commit_id));

    // 最终选择只在两个已完成的候选之间进行，避免将晚到的 LSU 有效位送入 RAM 地址
    always_comb begin
        // 此 always_comb 块刻意作为唯一的 LSU 与非 LSU 控制选择点，两侧的写回归属 RAM 读取和比较
        // 均已完成
        reg_waddr_r = non_lsu_reg_waddr;
        commit_id_r = non_lsu_commit_id;
        reg_we_r = non_lsu_owner_match;
        commit_valid_sel = non_lsu_valid;
        wb_src_sel_r = non_lsu_src_sel;

        if (lsu_active) begin
            reg_waddr_r = lsu_reg_hot_we_i ?
                          lsu_hot_reg_waddr_i : lsu_pending_reg_waddr_i;
            commit_id_r = lsu_reg_hot_we_i ?
                          lsu_hot_commit_id_i : lsu_pending_commit_id_i;
            reg_we_r = lsu_owner_match;
            commit_valid_sel = 1'b1;
            wb_src_sel_r = WB_SRC_LSU;
        end
    end

    assign commit_valid_r = commit_valid_sel;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_alloc_valid_q <= 1'b0;
        end else begin
            // 捕获原始完成有效位和数据项x0 比较不放在该时序点，因为每次完成匹配都已限定
            // 非零目的寄存器，owner[0] 在架构上不可观察
            wb_alloc_valid_q <= alloc_valid_i;
        end
    end

    // wb_alloc_valid_q 限定两个数据项字段，因此它们无需复位值拆分数据项寄存器可消除
    // Vivado 的混合置位复位告警，且不增加时序或架构状态
    // 写回归属表写入使用已确认的分配有效状态，同一目的寄存器始终覆盖为最新提交号
    always_ff @(posedge clk) begin
        if (rst_n) begin
            wb_alloc_waddr_q <= alloc_waddr_i;
            wb_alloc_commit_id_q <= alloc_commit_id_i;
        end
    end

    always_ff @(posedge clk) begin
        if (wb_alloc_live_q) begin
            wb_reg_owner[wb_alloc_waddr_q] <= wb_alloc_commit_id_q;
            wb_reg_owner_lsu_pending[wb_alloc_waddr_q] <=
                wb_alloc_commit_id_q;
            wb_reg_owner_lsu_hot[wb_alloc_waddr_q] <=
                wb_alloc_commit_id_q;
        end
    end


    // 写回输出再寄存一拍，使寄存器文件端口只接收稳定的地址、数据和写使能
    reg [2:0] wb_src_sel_ff;
    reg [`REG_DATA_WIDTH-1:0] lsu_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] mul_fifo_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] alu_fifo_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] mul_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] div_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] alu_wdata_ff;
    reg [`REG_DATA_WIDTH-1:0] csr_reg_wdata_ff;
    reg [`REG_ADDR_WIDTH-1:0] reg_waddr_ff;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_ff;
    reg reg_we_ff;
    reg commit_valid_ff;
    // 架构写数据选择完全用可移植 RTL 表示选择号与数据组同时寄存，因此该多路选择
    // 不会增加流水级，Vivado 可为目标器件选择合适的 LUT/MUXF 结构
    logic [`REG_DATA_WIDTH-1:0] reg_wdata_mux;

    // csr输出打一拍
    reg csr_we_ff;
    reg [`REG_DATA_WIDTH-1:0] csr_wdata_ff;
    reg [`BUS_ADDR_WIDTH-1:0] csr_waddr_ff;

    // 输出控制寄存器统一打拍写使能、提交有效和来源编号，避免数据选择器参与控制反馈
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            reg_we_ff       <= 1'b0;
            commit_valid_ff <= 1'b0;
            csr_we_ff       <= 1'b0;
            wb_src_sel_ff   <= WB_SRC_NONE;
        end else begin
            reg_we_ff       <= reg_we_r;
            commit_valid_ff <= commit_valid_r;
            csr_we_ff       <= csr_reg_active ? (csr_en && csr_we_i) : csr_we_i;
            wb_src_sel_ff   <= wb_src_sel_r;
        end
    end

    // P5 的关键路径落在该数据项组推导出的 FDSE 置位端该配置增加架构复位，使 Vivado
    // 将 LSU 值保持在普通 D 端数据组只在有效 LSU 写回选择号下可观察，因此复位值
    // 不增加延迟或可见状态
    if (PIPELINE_STAGES == 5) begin : gen_p5_lsu_wdata_dinput
        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                lsu_wdata_ff <= {`REG_DATA_WIDTH{1'b0}};
            end else begin
                lsu_wdata_ff <= lsu_reg_wdata_i;
            end
        end
    end else begin : gen_standard_lsu_wdata
        always_ff @(posedge clk) begin
            lsu_wdata_ff <= lsu_reg_wdata_i;
        end
    end

    always_ff @(posedge clk) begin
        mul_fifo_wdata_ff <= mul_fifo_wdata;
        alu_fifo_wdata_ff <= alu_fifo_wdata;
        mul_wdata_ff      <= mul_reg_wdata_i;
        div_wdata_ff      <= div_reg_wdata_i;
        alu_wdata_ff      <= alu_reg_wdata_i;
        csr_reg_wdata_ff  <= csr_reg_wdata_i;
        reg_waddr_ff      <= reg_waddr_r;
        commit_id_ff      <= commit_id_r;
        csr_wdata_ff      <= csr_wdata_i;
        csr_waddr_ff      <= csr_waddr_i;
    end

    // 最后一层数据选择只依据已寄存来源编号，候选数据不参与前级仲裁
    always_comb begin
        unique case (wb_src_sel_ff)
            WB_SRC_LSU:      reg_wdata_mux = lsu_wdata_ff;
            WB_SRC_MUL_FIFO: reg_wdata_mux = mul_fifo_wdata_ff;
            WB_SRC_ALU_FIFO: reg_wdata_mux = alu_fifo_wdata_ff;
            WB_SRC_MUL:      reg_wdata_mux = mul_wdata_ff;
            WB_SRC_DIV:      reg_wdata_mux = div_wdata_ff;
            WB_SRC_ALU:      reg_wdata_mux = alu_wdata_ff;
            WB_SRC_CSR:      reg_wdata_mux = csr_reg_wdata_ff;
            default:         reg_wdata_mux = `ZeroWord;
        endcase
    end

    // 输出到寄存器文件的流水寄存器信号
    assign reg_we_o      = reg_we_ff;
    assign reg_wdata_o   = reg_wdata_mux;
    assign reg_waddr_o   = reg_waddr_ff;
    assign reg_wdata_src_sel_o = wb_src_sel_ff;
    assign reg_wdata_candidates_o[WB_SRC_NONE] = `ZeroWord;
    assign reg_wdata_candidates_o[WB_SRC_LSU] = lsu_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_MUL_FIFO] = mul_fifo_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_ALU_FIFO] = alu_fifo_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_MUL] = mul_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_DIV] = div_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_ALU] = alu_wdata_ff;
    assign reg_wdata_candidates_o[WB_SRC_CSR] = csr_reg_wdata_ff;

    // CSR寄存器写回信号打一拍输出
    assign csr_we_o      = csr_we_ff;
    assign csr_wdata_o   = csr_wdata_ff;
    assign csr_waddr_o   = csr_waddr_ff;

    // 长指令完成的流水寄存器输出信号
    assign commit_valid_o = commit_valid_ff;
    assign commit_id_o    = commit_id_ff;

        end
    endgenerate

endmodule
