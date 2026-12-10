`timescale 1ns / 1ps

module spi_regs #(
    parameter DEFAULT_DIV = 4
)(
    input  wire        clk,
    input  wire        rst_n,
    // APB 从机接口
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    // 与 spi_master 核心
    output reg         start,        // 一拍脉冲
    output reg  [7:0]  tx_data,
    input  wire        busy,
    input  wire        done,         // 一拍脉冲
    input  wire [7:0]  rx_data_in
);

localparam A_STATUS = 8'h04,
           A_TXDATA = 8'h08,
           A_RXDATA = 8'h0C,
           A_DIV    = 8'h10;

wire access = psel && penable;
wire wr_hit = access && pwrite;
wire rd_hit = access && !pwrite;

assign pready = 1'b1;

reg [31:0] div_reg;
reg [7:0]  rx_reg;
reg        rx_valid;     // done置位，读RXDATA清
reg        ovf_flag;     // busy写TXDATA丢弃置位，读STATUS清（延后一拍）

// ---------- 读STATUS清ovf：延后一拍 ----------
reg rd_status_d1;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rd_status_d1 <= 1'b0;
    else        rd_status_d1 <= rd_hit && (paddr == A_STATUS);
end

// ---------- 写 + 事务控制 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        div_reg  <= DEFAULT_DIV;
        start    <= 1'b0;
        tx_data  <= 8'd0;
        rx_reg   <= 8'd0;
        rx_valid <= 1'b0;
        ovf_flag <= 1'b0;
    end
    else begin
        start <= 1'b0;               // 默认赋值：单拍

        // ---- 写TXDATA：触发一帧 ----
        if (wr_hit && paddr == A_TXDATA) begin
            if (!busy && !start) begin
                start   <= 1'b1;
                tx_data <= pwdata[7:0];
            end
            else
                ovf_flag <= 1'b1;    // busy丢弃
        end

        // ---- 写DIV ----
        if (wr_hit && paddr == A_DIV)
            div_reg <= pwdata;

        // ---- done：收货（置位优先）----
        if (done) begin
            rx_valid <= 1'b1;
            rx_reg   <= rx_data_in;
        end
        else if (rd_hit && paddr == A_RXDATA)
            rx_valid <= 1'b0;

        // ---- 读清延后一拍，置位优先 ----
        if (rd_status_d1) begin
            if (!(wr_hit && paddr == A_TXDATA && (busy || start)))
                ovf_flag <= 1'b0;
        end
    end
end

// ---------- 读镜子 ----------
assign prdata = (paddr == A_DIV)    ? div_reg :
                (paddr == A_RXDATA) ? {24'd0, rx_reg} :
                (paddr == A_STATUS) ? {29'd0, ovf_flag, rx_valid,busy} :
                32'd0;

endmodule

