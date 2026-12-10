`include "defines.svh"

// ============================================================================
// 模块名称: plic
// 功能描述: 平台级中断控制器核心（Platform-Level Interrupt Controller）
//           管理外部中断源的使能、8 位优先级、中断向量表（vectable）与参数表
//           （objtable），并通过流水优先级仲裁器输出最高优先级中断请求。
// ============================================================================
module plic #(
    parameter logic [`PLIC_AXI_ADDR_WIDTH-1:0] PLIC_INT_VECTABLE_ADDR = `PLIC_INT_VECTABLE_ADDR,
    parameter logic [`PLIC_AXI_ADDR_WIDTH-1:0] PLIC_INT_OBJS_ADDR     = `PLIC_INT_OBJS_ADDR
) (
    input  logic                            clk,
    input  logic                            rst_n,

    // 寄存器写端口
    input  logic [`PLIC_AXI_ADDR_WIDTH-1:0] waddr,      // 写地址
    input  logic [`PLIC_AXI_DATA_WIDTH-1:0] wdata,      // 写数据
    input  logic [3:0]                      wstrb,      // 写字节使能
    input  logic                            wen,        // 写使能

    // 寄存器读端口
    input  logic [`PLIC_AXI_ADDR_WIDTH-1:0] raddr,      // 读地址
    output logic [`PLIC_AXI_DATA_WIDTH-1:0] rdata,      // 读数据

    // 外部中断源输入
    input  logic [`PLIC_NUM_SOURCES-1:0]    irq_sources,

    // 有效中断输出
    output logic                            irq_valid
);

    localparam int IRQ_ID_WIDTH = $clog2(`PLIC_NUM_SOURCES);

    // 中断使能、优先级、向量表与参数表寄存器
    logic [`PLIC_NUM_SOURCES-1:0] int_en;
    logic [7:0]                   int_pri  [`PLIC_NUM_SOURCES-1:0];
    logic [31:0]                  vectable [`PLIC_NUM_SOURCES-1:0];
    logic [31:0]                  objtable [`PLIC_NUM_SOURCES-1:0];

    // 当前选中中断入口地址与参数寄存器（两级打拍）
    logic [31:0]                  mvec;
    logic [31:0]                  mvec_next;
    logic [31:0]                  marg;
    logic [31:0]                  marg_next;

    // 仲裁器互联信号
    logic [`PLIC_NUM_SOURCES-1:0] valid_mask;
    logic [IRQ_ID_WIDTH-1:0]      irq_id_next;
    logic                         irq_valid_next;
    logic [IRQ_ID_WIDTH-1:0]      irq_id;
    logic [IRQ_ID_WIDTH-1:0]      arbiter_max_id;
    logic                         arbiter_max_valid;

    plic_priority_arbiter #(
        .PLIC_NUM_SOURCES(`PLIC_NUM_SOURCES)
    ) u_plic_priority_arbiter (
        .clk               (clk),
        .rst_n             (rst_n),
        .pri_in            (int_pri),
        .valid_in          (valid_mask),
        .find_max_id_out   (arbiter_max_id),
        .find_max_valid_out(arbiter_max_valid)
    );

    // 外部中断输入打一拍同步，避免异步变化直接进入优先级仲裁树
    logic [`PLIC_NUM_SOURCES-1:0] irq_sources_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            irq_sources_r <= {`PLIC_NUM_SOURCES{1'b0}};
        end else begin
            irq_sources_r <= irq_sources;
        end
    end

    always_comb begin
        valid_mask     = irq_sources_r & int_en;
        irq_valid_next = arbiter_max_valid;
        irq_id_next    = arbiter_max_id;
    end

    // 仲裁输出与 mvec/marg 打拍更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            irq_id    <= {IRQ_ID_WIDTH{1'b0}};
            irq_valid <= 1'b0;
            mvec      <= 32'd0;
            marg      <= 32'd0;
            mvec_next <= 32'd0;
            marg_next <= 32'd0;
        end else begin
            irq_id    <= irq_id_next;
            irq_valid <= irq_valid_next;
            if (irq_valid_next) begin
                mvec_next <= vectable[irq_id_next];
                marg_next <= objtable[irq_id_next];
            end
            mvec <= mvec_next;
            marg <= marg_next;
        end
    end

    // 寄存器写操作
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            int_en <= {`PLIC_NUM_SOURCES{1'b0}};
            for (int i = 0; i < `PLIC_NUM_SOURCES; i = i + 1) begin
                int_pri[i]  <= 8'd0;
                vectable[i] <= 32'd0;
                objtable[i] <= 32'd0;
            end
        end else if (wen) begin
            if (waddr == `PLIC_INT_EN_ADDR) begin
                for (int i = 0; i < `PLIC_NUM_SOURCES; i = i + 1) begin
                    if (wstrb[i/8] && (i < 32)) begin
                        int_en[i] <= wdata[i];
                    end
                end
            end else if ((waddr >= `PLIC_INT_PRI_ADDR) &&
                         (waddr < (`PLIC_INT_PRI_ADDR + `PLIC_AXI_ADDR_WIDTH'(`PLIC_NUM_SOURCES)))) begin
                for (int i = 0; i < 4; i = i + 1) begin
                    if (wstrb[i]) begin
                        if ((int'(waddr) - int'(`PLIC_INT_PRI_ADDR) + i) < `PLIC_NUM_SOURCES) begin
                            int_pri[int'(waddr) - int'(`PLIC_INT_PRI_ADDR) + i] <= wdata[i*8+:8];
                        end
                    end
                end
            end else if ((waddr[`PLIC_AXI_ADDR_WIDTH-1:2] >= PLIC_INT_VECTABLE_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2]) &&
                         (waddr[`PLIC_AXI_ADDR_WIDTH-1:2] < (PLIC_INT_VECTABLE_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2] + (`PLIC_AXI_ADDR_WIDTH-2)'(`PLIC_NUM_SOURCES)))) begin
                vectable[waddr[5:2]] <= wdata;
            end else if ((waddr[`PLIC_AXI_ADDR_WIDTH-1:2] >= PLIC_INT_OBJS_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2]) &&
                         (waddr[`PLIC_AXI_ADDR_WIDTH-1:2] < (PLIC_INT_OBJS_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2] + (`PLIC_AXI_ADDR_WIDTH-2)'(`PLIC_NUM_SOURCES)))) begin
                objtable[waddr[5:2]] <= wdata;
            end
        end
    end

    // 寄存器组合读操作
    always_comb begin
        rdata = 32'd0;
        if (raddr == `PLIC_INT_EN_ADDR) begin
            rdata = {{(32 - `PLIC_NUM_SOURCES){1'b0}}, int_en};
        end else if ((raddr >= `PLIC_INT_PRI_ADDR) &&
                     (raddr < (`PLIC_INT_PRI_ADDR + `PLIC_AXI_ADDR_WIDTH'(`PLIC_NUM_SOURCES)))) begin
            for (int i = 0; i < 4; i = i + 1) begin
                if ((int'(raddr) - int'(`PLIC_INT_PRI_ADDR) + i) < `PLIC_NUM_SOURCES) begin
                    rdata[i*8+:8] = int_pri[int'(raddr) - int'(`PLIC_INT_PRI_ADDR) + i];
                end
            end
        end else if (raddr == `PLIC_INT_VECTABLE_ADDR) begin
            rdata = {{(32 - IRQ_ID_WIDTH){1'b0}}, irq_id};
        end else if (raddr == `PLIC_INT_MVEC_ADDR) begin
            rdata = mvec;
        end else if (raddr == `PLIC_INT_MARG_ADDR) begin
            rdata = marg;
        end else if ((raddr[`PLIC_AXI_ADDR_WIDTH-1:2] >= PLIC_INT_VECTABLE_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2]) &&
                     (raddr[`PLIC_AXI_ADDR_WIDTH-1:2] < (PLIC_INT_VECTABLE_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2] + (`PLIC_AXI_ADDR_WIDTH-2)'(`PLIC_NUM_SOURCES)))) begin
            rdata = vectable[raddr[5:2]];
        end else if ((raddr[`PLIC_AXI_ADDR_WIDTH-1:2] >= PLIC_INT_OBJS_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2]) &&
                     (raddr[`PLIC_AXI_ADDR_WIDTH-1:2] < (PLIC_INT_OBJS_ADDR[`PLIC_AXI_ADDR_WIDTH-1:2] + (`PLIC_AXI_ADDR_WIDTH-2)'(`PLIC_NUM_SOURCES)))) begin
            rdata = objtable[raddr[5:2]];
        end
    end

endmodule
