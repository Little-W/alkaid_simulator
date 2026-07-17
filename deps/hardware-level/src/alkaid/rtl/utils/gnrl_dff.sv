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

// 带使能信号的D触发器
module gnrl_dfflr #(
    parameter DW = 32
) (

    input clk,
    input rst_n,

    input           lden,  // 使能信号
    input  [DW-1:0] dnxt,  // 下一个数据
    output [DW-1:0] qout   // 输出数据
);

    reg [DW-1:0] qout_r;

    always_ff @(posedge clk or negedge rst_n) begin : DFFLR_PROC
        if (!rst_n) qout_r <= {DW{1'b0}};  // 复位时输出0
        else if (lden) qout_r <= #1 dnxt;  // 使能时更新数据
    end

    assign qout = qout_r;

endmodule

// Resettable state with an explicit D-input hold mux.  Use this for narrow
// control state whose late hold decision would otherwise be wired directly to
// many FPGA CE pins.  Keeping the mux in ordinary logic allows synthesis and
// placement to duplicate the final hold cone next to each consumer.
module gnrl_dfflr_dmux #(
    parameter DW = 32
) (

    input clk,
    input rst_n,

    input           lden,
    input  [DW-1:0] dnxt,
    output [DW-1:0] qout
);

    (* extract_enable = "no" *) reg [DW-1:0] qout_r;

    always_ff @(posedge clk or negedge rst_n) begin : DFFLR_DMUX_PROC
        if (!rst_n) qout_r <= {DW{1'b0}};
        else qout_r <= #1 (lden ? dnxt : qout_r);
    end

    assign qout = qout_r;

endmodule

// 带使能、无复位的D触发器，适合由valid位保护的流水线payload
module gnrl_dffl #(
    parameter DW = 32
) (

    input clk,

    input           lden,
    input  [DW-1:0] dnxt,
    output [DW-1:0] qout
);

    reg [DW-1:0] qout_r;

    always_ff @(posedge clk) begin : DFFL_PROC
        if (lden) qout_r <= #1 dnxt;
    end

    assign qout = qout_r;

endmodule

// Unreset payload state with an explicit D-input hold mux.  This is the
// payload counterpart of gnrl_dfflr_dmux: a late backpressure decision stays
// in ordinary, locally duplicable data logic instead of being broadcast to a
// bank of dedicated CE/set/reset pins.  The value is protected by a separate
// resettable valid bit, just like gnrl_dffl.
module gnrl_dffl_dmux #(
    parameter DW = 32
) (

    input clk,

    input           lden,
    input  [DW-1:0] dnxt,
    output [DW-1:0] qout
);

    (* extract_enable = "no" *) reg [DW-1:0] qout_r;

    always_ff @(posedge clk) begin : DFFL_DMUX_PROC
        qout_r <= #1 (lden ? dnxt : qout_r);
    end

    assign qout = qout_r;

endmodule

// 无使能信号的D触发器
module gnrl_dff #(
    parameter DW = 32
) (

    input clk,
    input rst_n,

    input  [DW-1:0] dnxt,  // 下一个数据
    output [DW-1:0] qout   // 输出数据
);

    reg [DW-1:0] qout_r;

    always_ff @(posedge clk or negedge rst_n) begin : DFF_PROC
        if (!rst_n) qout_r <= {DW{1'b0}};  // 复位时输出0
        else qout_r <= #1 dnxt;            // 正常情况下更新数据
    end

    assign qout = qout_r;

endmodule
