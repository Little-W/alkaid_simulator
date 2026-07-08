`include "defines.svh"

module jyd_perip_apb #(
    parameter int COUNTER_TICKS_PER_MS = 100000
) (
    input  wire                            HCLK,
    input  wire                            HRESETn,
    input  wire                            CNTCLK,
    input  wire [`APB_SLAVE_ADDR_WIDTH-1:0] PADDR,
    input  wire [31:0]                     PWDATA,
    input  wire                            PWRITE,
    input  wire [`APB_DEV_COUNT-1:0]       PSEL,
    input  wire                            PENABLE,
    output wire [31:0]                     PRDATA [`APB_DEV_COUNT],
    output wire [`APB_DEV_COUNT-1:0]       PREADY,
    output wire [`APB_DEV_COUNT-1:0]       PSLVERR,
    input  wire [63:0]                     virtual_sw_input,
    input  wire [7:0]                      virtual_key_input,
    output wire [39:0]                     virtual_seg_output,
    output wire [31:0]                     virtual_seg_raw_output,
    output wire [31:0]                     virtual_counter_ms_output,
    output wire [31:0]                     virtual_led_output
);

    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] SW0_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00000);
    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] SW1_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00004);
    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] KEY_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00010);
    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] SEG_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00020);
    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] LED_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00040);
    localparam logic [`APB_SLAVE_ADDR_WIDTH-1:0] CNT_ADDR =
        `APB_SLAVE_ADDR_WIDTH'(20'h00050);

    logic [31:0] led_q;
    logic [31:0] seg_wdata_q;
    logic [31:0] cnt_ms_q;
    logic [31:0] prdata_q;
    logic [$clog2(COUNTER_TICKS_PER_MS)-1:0] cnt_tick_q;
    logic counter_start_q;
    wire apb_access = |PSEL && PENABLE;
    wire apb_write = apb_access && PWRITE;

    assign PREADY = {`APB_DEV_COUNT{1'b1}};
    assign PSLVERR = {`APB_DEV_COUNT{1'b0}};
    assign virtual_led_output = led_q;
    assign virtual_seg_raw_output = seg_wdata_q;
    assign virtual_counter_ms_output = cnt_ms_q;

    generate
        for (genvar prdata_i = 0; prdata_i < `APB_DEV_COUNT; prdata_i++) begin : gen_prdata
            assign PRDATA[prdata_i] = prdata_q;
        end
    endgenerate

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            led_q <= 32'b0;
            seg_wdata_q <= 32'b0;
            counter_start_q <= 1'b0;
        end else if (apb_write) begin
            unique case (PADDR)
                LED_ADDR: led_q <= PWDATA;
                SEG_ADDR: seg_wdata_q <= PWDATA;
                CNT_ADDR: begin
                    if (PWDATA == 32'h8000_0000) begin
                        counter_start_q <= 1'b1;
                    end else if (PWDATA == 32'hffff_ffff) begin
                        counter_start_q <= 1'b0;
                    end
                end
                default: begin
                end
            endcase
        end
    end

    always_ff @(posedge CNTCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            cnt_tick_q <= '0;
            cnt_ms_q <= 32'b0;
        end else if (!counter_start_q) begin
            cnt_tick_q <= '0;
        end else if (cnt_tick_q == COUNTER_TICKS_PER_MS - 1) begin
            cnt_tick_q <= '0;
            cnt_ms_q <= cnt_ms_q + 32'd1;
        end else begin
            cnt_tick_q <= cnt_tick_q + 1'b1;
        end
    end

    always_comb begin
        if (!PWRITE) begin
            unique case (PADDR)
                SW0_ADDR: prdata_q = virtual_sw_input[31:0];
                SW1_ADDR: prdata_q = virtual_sw_input[63:32];
                KEY_ADDR: prdata_q = {24'b0, virtual_key_input};
                SEG_ADDR: prdata_q = seg_wdata_q;
                CNT_ADDR: prdata_q = cnt_ms_q;
                default:  prdata_q = 32'hdead_beef;
            endcase
        end else begin
            prdata_q = 32'b0;
        end
    end

    jyd_display_seg u_jyd_display_seg (
        .clk (HCLK),
        .rst (!HRESETn),
        .s   (seg_wdata_q),
        .seg1(virtual_seg_output[6:0]),
        .seg2(virtual_seg_output[16:10]),
        .seg3(virtual_seg_output[26:20]),
        .seg4(virtual_seg_output[36:30]),
        .ans ({virtual_seg_output[39:38],
               virtual_seg_output[29:28],
               virtual_seg_output[19:18],
               virtual_seg_output[9:8]})
    );

    assign virtual_seg_output[7]  = 1'b0;
    assign virtual_seg_output[17] = 1'b0;
    assign virtual_seg_output[27] = 1'b0;
    assign virtual_seg_output[37] = 1'b0;

endmodule

module jyd_display_seg (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] s,
    output logic [6:0]  seg1,
    output logic [6:0]  seg2,
    output logic [6:0]  seg3,
    output logic [6:0]  seg4,
    output logic [7:0]  ans
);
    logic [4:0] count;
    logic [3:0] digit1;
    logic [3:0] digit2;
    logic [3:0] digit3;
    logic [3:0] digit4;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            count <= 5'b0;
        end else begin
            count <= count + 1'b1;
        end
    end

    always_comb begin
        if (count[4] == 1'b0) begin
            ans = 8'b10101010;
            digit1 = s[7:4];
            digit2 = s[15:12];
            digit3 = s[23:20];
            digit4 = s[31:28];
        end else begin
            ans = 8'b01010101;
            digit1 = s[3:0];
            digit2 = s[11:8];
            digit3 = s[19:16];
            digit4 = s[27:24];
        end
    end

    jyd_seg7 u_seg1(.din(digit1), .dout(seg1));
    jyd_seg7 u_seg2(.din(digit2), .dout(seg2));
    jyd_seg7 u_seg3(.din(digit3), .dout(seg3));
    jyd_seg7 u_seg4(.din(digit4), .dout(seg4));
endmodule

module jyd_seg7 (
    input  logic [3:0] din,
    output logic [6:0] dout
);
    always_comb begin
        unique case (din)
            4'h0: dout = 7'b011_1111;
            4'h1: dout = 7'b000_0110;
            4'h2: dout = 7'b101_1011;
            4'h3: dout = 7'h4f;
            4'h4: dout = 7'h66;
            4'h5: dout = 7'h6d;
            4'h6: dout = 7'h7d;
            4'h7: dout = 7'h07;
            4'h8: dout = 7'h7f;
            4'h9: dout = 7'h6f;
            4'ha: dout = 7'h77;
            4'hb: dout = 7'h7c;
            4'hc: dout = 7'h39;
            4'hd: dout = 7'h5e;
            4'he: dout = 7'h79;
            4'hf: dout = 7'h71;
            default: dout = 7'h00;
        endcase
    end
endmodule
