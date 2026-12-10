`timescale 1ns / 1ps

module FIFO#(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)
(
    input  wire             clk,
    input  wire             rst_n,
    input  wire             wr_en,     // 塞一个
    input  wire [WIDTH-1:0] wr_data,
    output wire             full,      // 满了（16个）
    input  wire             rd_en,     // 取一个
    output wire [WIDTH-1:0] rd_data,   // 队头字节
    output wire             empty      // 空了
);
reg [WIDTH-1:0] register [0:DEPTH-1];
reg [4:0] j,k;
always @(posedge clk or negedge rst_n)begin
if (!rst_n)begin
j<=5'd0;
k<=5'd0;
end
else begin
if(wr_en&&!full) begin
register[j[3:0]]<=wr_data;
j<=j+1'b1;
end
if(rd_en&&!empty)
k<=k+1'b1;
end
end
assign rd_data=register[k[3:0]];
assign full=(j[4]!=k[4])&&(j[3:0]==k[3:0]);
assign empty=(j==k);

endmodule
