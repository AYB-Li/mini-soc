`timescale 1ns / 1ps

module spi_slave #(
    parameter WIDTH = 8
)(
    input  wire             clk,        // 系统时钟，须远快于sclk（DIV>=4）
    input  wire             rst_n,
    input  wire             sclk,
    input  wire             cs_n,
    input  wire             mosi,
    output wire             miso,
    input  wire [WIDTH-1:0] tx_data,    // 预装发送字节，cs下降沿装载
    output reg  [WIDTH-1:0] rx_data,
    output reg              rx_valid    // 一拍脉冲
);

// ---------- 三线同步器 ----------
reg sclk_1, sclk_2, sclk_3;
reg cs_1,   cs_2,   cs_3;
reg mosi_1, mosi_2;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        {sclk_1, sclk_2, sclk_3} <= 3'b000;
        {cs_1, cs_2, cs_3}       <= 3'b111;
        {mosi_1, mosi_2}         <= 2'b00;
    end
    else begin
        sclk_1 <= sclk;  sclk_2 <= sclk_1;  sclk_3 <= sclk_2;
        cs_1   <= cs_n;  cs_2   <= cs_1;    cs_3   <= cs_2;
        mosi_1 <= mosi;  mosi_2 <= mosi_1;
    end
end

// ---------- 沿检测：第2级 vs 第3级 ----------
wire sclk_rise = (sclk_2 == 1'b1) && (sclk_3 == 1'b0);
wire sclk_fall = (sclk_2 == 1'b0) && (sclk_3 == 1'b1);
wire cs_fall   = (cs_2   == 1'b0) && (cs_3   == 1'b1);
wire cs_active = (cs_2   == 1'b0);

// ---------- 发送：移位寄存器 + 三态出口 ----------
reg [WIDTH-1:0] tx_shift;
assign miso = cs_active ? tx_shift[WIDTH-1] : 1'bz;

// ---------- 接收：移位寄存器 + 位计数 ----------
reg [WIDTH-1:0] rx_shift;
reg [4:0]       bit_cnt;   // 手算位宽：WIDTH=8时数0..8，5位够（替代$clog2）

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        tx_shift <= {WIDTH{1'b0}};
        rx_shift <= {WIDTH{1'b0}};
        rx_data  <= {WIDTH{1'b0}};
        rx_valid <= 1'b0;
        bit_cnt  <= 5'd0;
    end
    else begin
        rx_valid <= 1'b0;

        if (cs_fall) begin
            tx_shift <= tx_data;
            bit_cnt  <= 5'd0;
        end
        else if (!cs_active) begin
            bit_cnt <= 5'd0;
        end
        else begin
            if (sclk_rise) begin
                rx_shift <= {rx_shift[WIDTH-2:0], mosi_2};
                bit_cnt  <= bit_cnt + 1'b1;
                if (bit_cnt == WIDTH-1) begin
                    rx_data  <= {rx_shift[WIDTH-2:0], mosi_2};
                    rx_valid <= 1'b1;
                end
            end
            if (sclk_fall) begin
                tx_shift <= {tx_shift[WIDTH-2:0], 1'b0};
            end
        end
    end
end

endmodule
