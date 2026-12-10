`timescale 1ns / 1ps

module UART_RX(
input wire clk,
input wire rst_n,
input wire rx,
input wire [31:0] div_bit,
output reg [7:0] rx_data,
output reg rx_valid,
output reg frame_err
);
reg tick;
reg clr;
wire [31:0] div_tick={4'd0,div_bit[31:4]};
    reg [31:0] cnt;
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
    if (cnt==div_tick-1)begin       
    cnt<=32'b0;
    tick<=1'b1;
    end
    else begin                 
    cnt<=cnt+32'b1;
    tick<=1'b0;
     end
    end
    end
    reg rx_1;
    reg rx_2;
    reg rx_2_1;
   
    always @(posedge clk or negedge rst_n)begin
    if (!rst_n)begin
    rx_1<=1'd1;
    rx_2<=1'd1;
    rx_2_1<=1'd1;
    end
    else begin
    rx_1<=rx;
    rx_2<=rx_1;
    rx_2_1<=rx_2;
    end
    end
localparam IDLE = 3'd0;
localparam EXAM = 3'd1;
localparam WAIT = 3'd2;
localparam REC = 3'd3;
localparam STOP = 3'd4;
localparam RESTART = 3'd5;
reg [2:0] state;
reg [7:0] counter_1;
reg [15:0] counter_2;
reg [15:0] counter_3;
reg [7:0] counter_4;
reg [2:0] i;
always @(posedge clk or negedge rst_n)begin
if (!rst_n)begin
state<=IDLE;
rx_valid<=0;
frame_err<=0;
counter_1<=8'd0;
counter_2<=16'd0;
counter_3<=16'd0;
counter_4<=8'd0;
i<=3'd0;
clr<=0;
end
else begin        
case (state)
IDLE:begin
i<=0;
clr<=0;
rx_valid<=0;
frame_err<=0;
if (rx_2_1==1'b1&&rx_2==1'b0)begin
state<=EXAM;
clr<=1;
counter_1<=8'b1000_0000;
end
end
EXAM:begin         
i<=0;
clr<=0;
rx_valid<=0;
frame_err<=0;
if(tick&&!rx_2)begin
if(counter_1[0]==1'd1)begin
state<=REC;
counter_2<=16'b1000_0000_0000_0000;
end
else
counter_1<=counter_1>>1;
end
else if(tick&&rx_2)
state<=IDLE;
end
REC:begin
if(tick&&counter_2[0]==1'd1)begin
rx_data[i]<=rx_2;
i<=i+3'd1;
counter_2<=16'b1000_0000_0000_0000;
if (i==3'd7)begin
state<=STOP;
counter_3<=16'b1000_0000_0000_0000;
end
end
else if(tick)
counter_2<=counter_2>>1;
end
STOP:begin
if(tick&&counter_3[0]==1'd1)begin
if(!rx_2)begin
frame_err<=1;
state<=RESTART;
counter_4<=8'b1000_0000;
end
else begin
frame_err<=0;
state<=IDLE;
rx_valid<=1;
end
end
else if(tick)
counter_3<=counter_3>>1;
end
RESTART:begin
rx_valid<=0;
frame_err<=0;
if(tick&&counter_4[0]==1'd1)begin
state<=EXAM;
counter_1<=8'b1000_0000;
end
else if(tick)
counter_4<=counter_4>>1;
end
default:state<=IDLE;
endcase
end
end
endmodule

