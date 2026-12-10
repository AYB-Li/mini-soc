`timescale 1ns / 1ps

module UART (
input wire clk,
input wire rst_n,
input tx_start,
input [7:0] tx_data,
input wire [31:0] div_bit,
output wire tx_busy,
output wire [7:0] rx_data,
output wire rx_valid,
output wire frame_err,
output tx,
input rx
);
UART_tx u_tx
(
.clk(clk),
.rst_n(rst_n),
.tx_start(tx_start),
.tx_data(tx_data),
.tx_busy(tx_busy),
.tx(tx),
.div_bit(div_bit)
);
assign rx=tx;
UART_RX u_rx
(
.clk(clk),
.rst_n(rst_n),
.rx(rx),
.rx_valid(rx_valid),
.rx_data(rx_data),
.frame_err(frame_err),
.div_bit(div_bit)
);

endmodule
