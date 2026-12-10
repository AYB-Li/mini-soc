`timescale 1ns / 1ps

module i2c_regs #(
    parameter DEFAULT_DIV = 500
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
    // 与 i2c_master 核心
    output reg         start,        // 一拍脉冲
    output reg         rw,
    output reg  [6:0]  addr,
    output reg  [7:0]  tx_data,
    input  wire        busy,
    input  wire        done,         // 一拍脉冲
    input  wire        ack_err_in,   // 与done同拍
    input  wire [7:0]  rx_data_in,
    // 分频
    output wire [31:0] div_value
);

localparam A_STATUS = 8'h04,
           A_CTRL   = 8'h08,
           A_TXDATA = 8'h0C,
           A_RXDATA = 8'h10,
           A_DIV    = 8'h14;

wire access = psel && penable;
wire wr_hit = access && pwrite;
wire rd_hit = access && !pwrite;

assign pready = 1'b1;

reg [31:0] div_reg;
reg        ctrl_rw;
reg [6:0]  ctrl_addr;
reg [7:0]  rx_reg;
reg        rx_valid;     // done时置位，读RXDATA清
reg        ack_err;      // done时锁存，读STATUS清（延后一拍）
reg        ovf_flag;     // busy写TXDATA丢弃置位，读STATUS清（延后一拍）

assign div_value = div_reg;

// ---------- 读STATUS清标志：延后一拍（继承uart修复） ----------
reg rd_status_d1;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rd_status_d1 <= 1'b0;
    else        rd_status_d1 <= rd_hit && (paddr == A_STATUS);
end

// ---------- 写 + 事务控制 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        div_reg   <= DEFAULT_DIV;
        ctrl_rw   <= 1'b0;
        ctrl_addr <= 7'd0;
        start     <= 1'b0;
        rw        <= 1'b0;
        addr      <= 7'd0;
        tx_data   <= 8'd0;
        rx_reg    <= 8'd0;
        rx_valid  <= 1'b0;
        ack_err   <= 1'b0;
        ovf_flag  <= 1'b0;
    end
    else begin
        start <= 1'b0;               // 默认赋值：单拍

        // ---- 写CTRL：存地址和方向，不触发 ----
        if (wr_hit && paddr == A_CTRL) begin
            ctrl_rw   <= pwdata[0];
            ctrl_addr <= pwdata[7:1];
        end

        // ---- 写TXDATA：锁存CTRL并触发一帧 ----
        if (wr_hit && paddr == A_TXDATA) begin
            if (!busy && !start) begin
                // !start守卫：上一帧的start脉冲同拍不重叠
                start   <= 1'b1;
                rw      <= ctrl_rw;
                addr    <= ctrl_addr;
                tx_data <= pwdata[7:0];
            end
            else
                ovf_flag <= 1'b1;    // busy丢弃
        end

        // ---- 写DIV ----
        if (wr_hit && paddr == A_DIV)
            div_reg <= pwdata;

        // ---- done：收货+锁存错误（置位优先）----
        if (done) begin
            rx_valid <= 1'b1;
            rx_reg   <= rx_data_in;  // 写事务收到的是回声，软件可读可不读
            ack_err  <= ack_err_in;
        end
        else if (rd_hit && paddr == A_RXDATA)
            rx_valid <= 1'b0;        // 读RXDATA清有效位

        // ---- 读清延后一拍，置位优先 ----
        if (rd_status_d1) begin
            if (!(wr_hit && paddr == A_TXDATA && (busy || start)))
                ovf_flag <= 1'b0;
            if (!done)
                ack_err <= 1'b0;
        end
    end
end

// ---------- 读镜子 ----------
assign prdata = (paddr == A_DIV)    ? div_reg :
                (paddr == A_CTRL)   ? {24'd0, ctrl_addr, ctrl_rw} :
                (paddr == A_RXDATA) ? {24'd0, rx_reg} :
                (paddr == A_STATUS) ? {28'd0, ovf_flag, ack_err,
                                       rx_valid, busy} :
                32'd0;

endmodule
 
