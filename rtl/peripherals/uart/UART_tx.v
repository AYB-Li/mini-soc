`timescale 1ns / 1ps

module UART_tx(
input wire clk,
input wire rst_n,
input tx_start,
input [7:0] tx_data,
input [31:0] div_bit,
output reg tx,
output reg tx_busy
);
reg tick;
localparam IDLE=2'b0;
localparam START = 2'd1;
localparam DATA = 2'd2;
localparam STOP = 2'd3;
reg [1:0] state;
reg [7:0] tx_shift_register;
reg [2:0] bit_cnt;
reg [31:0] cnt;
wire clr = (state==IDLE);
always@(posedge clk or negedge rst_n)begin
    if (!rst_n)begin         
    cnt<=32'b0;
    tick<=1'b0;
    end
    
    else if (clr)begin
    cnt<=32'd0;
    tick<=1'b0;
    end
    
    else begin 
    if (cnt==div_bit-1)begin       
    cnt<=32'b0;
    tick<=1'b1;
    end
    else begin                 
    cnt<=cnt+32'b1;
    tick<=1'b0;
     end
    end
    end

always @(posedge clk or negedge rst_n)begin
if (!rst_n)begin
state<=IDLE;
tx<=1'b1;
tx_busy<=1'b0;
tx_shift_register<=8'b0;
bit_cnt<=3'b0;
end
else begin
case (state)
IDLE:begin
bit_cnt<=3'd0;
tx<=1'b1;
tx_busy<=1'b0;
if(tx_start)begin
tx_shift_register<=tx_data;
tx_busy<=1'b1;
state<=START;
end
end 
START:begin
tx<=1'b0;
if(tick)begin
tx<=tx_shift_register[0];
tx_shift_register<=tx_shift_register>>1;
bit_cnt<=bit_cnt+1'b1;
state<=DATA;
end
end
DATA:begin
if(tick)begin
tx<=tx_shift_register[0];
tx_shift_register<=tx_shift_register>>1;
bit_cnt<=bit_cnt+1'b1;
if(bit_cnt==3'd7)begin
state<=STOP;
bit_cnt<=3'd0;
end
end
end
STOP:begin
    if(tick)begin
    tx<=1'b1;
        if (bit_cnt==3'd0)begin
            bit_cnt<=3'd1;     // 数一个位时间
        end
        else begin
            tx_busy<=1'b0;
            state<=IDLE;
        end
    end
end
default:state<=IDLE;
endcase
end
end

endmodule
