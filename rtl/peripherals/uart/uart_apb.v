`timescale 1ns / 1ps

module uart_apb (
    input  wire        clk,
    input  wire        rst_n,
    // APB 从接口
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    // 串口对外
    output wire        tx,
    input  wire        rx
);

// ---------- 内部连线 ----------
wire        tx_start;
wire [7:0]  tx_data;
wire        tx_busy;

wire [7:0]  rx_data;
wire        rx_valid;
wire        frame_err;

wire        fifo_wr_en;
wire [7:0]  fifo_wr_data;
wire        fifo_full;
wire        fifo_empty;
wire        fifo_rd_en;
wire [7:0]  fifo_rd_data;
wire        rx_overflow;

wire [31:0] baud_value;  

// ---------- 唯一的三句逻辑 ----------
assign fifo_wr_en   = rx_valid && !frame_err;          // 好帧才进队
assign fifo_wr_data = rx_data;
assign rx_overflow  = rx_valid && fifo_full && !frame_err;  // 满了还来货，记账

// ---------- 三个例化 ----------
UART  u_uart (
    .clk       (clk),
    .rst_n     (rst_n),
    .tx_start  (tx_start),
    .tx_data   (tx_data),
    .tx_busy   (tx_busy),
    .rx        (rx),
    .rx_data   (rx_data),
    .rx_valid  (rx_valid),
    .frame_err (frame_err),
    .tx        (tx),
    .div_bit(baud_value)
);

FIFO #(
    .DEPTH (16),
    .WIDTH (8)
) u_fifo (
    .clk     (clk),
    .rst_n   (rst_n),
    .wr_en   (fifo_wr_en),
    .wr_data (fifo_wr_data),
    .full    (fifo_full),
    .rd_en   (fifo_rd_en),
    .rd_data (fifo_rd_data),
    .empty   (fifo_empty)
);

uart_regs u_regs (
    .clk          (clk),
    .rst_n        (rst_n),
    .psel         (psel),
    .penable      (penable),
    .pwrite       (pwrite),
    .paddr        (paddr),
    .pwdata       (pwdata),
    .prdata       (prdata),
    .pready       (pready),
    .tx_start     (tx_start),
    .tx_data      (tx_data),
    .tx_busy      (tx_busy),
    .rd_en        (fifo_rd_en),
    .fifo_rd_data (fifo_rd_data),
    .fifo_empty   (fifo_empty),
    .frame_err    (frame_err),
    .rx_overflow  (rx_overflow),
    .baud_value   (baud_value)
);

endmodule