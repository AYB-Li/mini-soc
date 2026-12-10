`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/12/09 11:53:47
// Design Name: 
// Module Name: async_fifo
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module async_fifo #(
    parameter DW = 8,        // 数据位宽
    parameter AW = 4         // 深度 = 2^AW，AW>=2
)(
    // ---- 写时钟域 ----
    input  wire           wr_clk,
    input  wire           wr_rst_n,
    input  wire           wr_en,
    input  wire [DW-1:0]  wr_data,
    output wire           full,
    // ---- 读时钟域 ----
    input  wire           rd_clk,
    input  wire           rd_rst_n,
    input  wire           rd_en,
    output reg  [DW-1:0]  rd_data,
    output wire           empty
);

// ---------- 指针：比地址多一位（低位=地址，最高位=圈数）----------
// 两指针完全相同=空；低位同、最高位不同=满。
reg [AW:0] wr_bin,  wr_gray;    // 写指针：二进制本域用，格雷码跨域用
reg [AW:0] rd_bin,  rd_gray;    // 读指针：同上

wire [AW-1:0] wr_addr = wr_bin[AW-1:0];
wire [AW-1:0] rd_addr = rd_bin[AW-1:0];

// ---------- [FIX2] 真实读写使能：全模块唯一的裁决点 ----------
wire wr_do = wr_en && !full;
wire rd_do = rd_en && !empty;

// ---------- [FIX1] next指针：真的发生读写才前进 ----------
wire [AW:0] wr_bin_next   = wr_bin + wr_do;
wire [AW:0] wr_gray_next = wr_bin_next ^ (wr_bin_next >> 1);
wire [AW:0] rd_bin_next   = rd_bin + rd_do;
wire [AW:0] rd_gray_next = rd_bin_next ^ (rd_bin_next >> 1);

// ---------- 双口RAM：数据零跨域 ----------
reg [DW-1:0] mem [0:(1<<AW)-1];

always @(posedge wr_clk)
    if (wr_do)
        mem[wr_addr] <= wr_data;

// ---------- 跨域通道1：读指针格雷码 → 写时钟域（供算满）----------
reg [AW:0] rd_g_w1, rd_g_w2;
always @(posedge wr_clk or negedge wr_rst_n) begin
    if (!wr_rst_n) begin
        rd_g_w1 <= {(AW+1){1'b0}};
        rd_g_w2 <= {(AW+1){1'b0}};
    end
    else begin
        rd_g_w1 <= rd_gray;
        rd_g_w2 <= rd_g_w1;
    end
end

// ---------- 跨域通道2：写指针格雷码 → 读时钟域（供算空）----------
reg [AW:0] wr_g_r1, wr_g_r2;
always @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) begin
        wr_g_r1 <= {(AW+1){1'b0}};
        wr_g_r2 <= {(AW+1){1'b0}};
    end
    else begin
        wr_g_r1 <= wr_gray;
        wr_g_r2 <= wr_g_r1;
    end
end

// ---------- 满判断（写时钟域）----------
// 二进制满="低位同、最高位不同"，映射到格雷码后为
// "最高两位均相反、其余相同"，故比较高两位取反。
// 用next指针算：写满那一拍full同步拉高，不早不晚
wire full_next = (wr_gray_next == {~rd_g_w2[AW:AW-1], rd_g_w2[AW-2:0]});

reg full_r;
always @(posedge wr_clk or negedge wr_rst_n) begin
    if (!wr_rst_n) begin
        wr_bin  <= {(AW+1){1'b0}};
        wr_gray <= {(AW+1){1'b0}};
        full_r  <= 1'b0;
    end
    else begin
        full_r <= full_next;
        if (wr_do) begin
            wr_bin  <= wr_bin_next;
            wr_gray <= wr_gray_next;
        end
    end
end
assign full = full_r;

// ---------- 空判断（读时钟域）----------
// 空 = 指针完全相同；格雷码与二进制一一对应，直接比
wire empty_next = (rd_gray_next == wr_g_r2);

reg empty_r;
always @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) begin
        rd_bin  <= {(AW+1){1'b0}};
        rd_gray <= {(AW+1){1'b0}};
        empty_r <= 1'b1;              // 复位即空
    end
    else begin
        empty_r <= empty_next;
        if (rd_do) begin
            rd_data <= mem[rd_addr];  // 打一拍输出：下一拍有效
            rd_bin  <= rd_bin_next;
            rd_gray <= rd_gray_next;
        end
    end
end
assign empty = empty_r;

endmodule
