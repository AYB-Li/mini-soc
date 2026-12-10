`timescale 1ns / 1ps

module tb_UART;
reg [31:0] div_bit = 32'd96;
reg clk = 0;
reg rst_n = 0;
reg tx_start = 0;
reg [7:0] tx_data = 8'd0;
 wire tx_busy;
 wire [7:0] rx_data;
 wire rx_valid;
 wire frame_err;
wire tx;
wire rx;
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
always #5 clk<=~clk;
initial begin
rst_n=0;
#25 rst_n=1;
end
task send_byte;
input [7:0] data;
begin
@(negedge clk);
wait(tx_busy==0);
@(negedge clk);
tx_data=data;
tx_start=1;
@(negedge clk)
tx_start=0;
end
endtask
localparam integer BIT=960;
integer errors = 0;
reg [8:0] captured;
task send_and_check;
input [7:0] data;
begin
captured=9'h1FF;
send_byte(data);
fork 
begin
@(posedge rx_valid);
captured = {1'b0,rx_data};
end
#(BIT*20);
join_any
disable fork;
if(captured==9'h1FF)begin
errors = errors+1;
$display("FAIL %02h: no rx_valid",data);
end
else if(captured[7:0]!==data||frame_err==1)begin
errors = errors + 1;
$display("FAIL %02h: got %02h err=%b",data,captured[7:0],frame_err);
end
else
$display("PASS %02h",data);
end
endtask
integer k;
initial begin
 #30;
 for (k=0;k<256;k=k+1)
 send_and_check(k[7:0]);
 if (errors == 0)
 $display("ALL PASSED");
 else 
 $display("%0d FAILED",errors);
 $finish;
end
initial begin 
 #20_000_000;
 $display("TIMEOUT");
 $finish;
end
endmodule
