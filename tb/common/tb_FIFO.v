`timescale 1ns / 1ps

module tb_FIFO;
localparam integer WIDTH = 8;
localparam integer DEPTH = 16;
reg clk = 0;
reg rst_n = 0;
reg wr_en = 0;
reg [WIDTH-1:0] wr_data = 8'd0;
reg rd_en = 0;
wire full;
wire empty;
wire [WIDTH-1:0] rd_data;
FIFO#(
 .DEPTH(DEPTH),
 .WIDTH(WIDTH)
)u_FIFO
(
 .clk(clk),
 .rst_n(rst_n),
 .wr_en(wr_en),    
 .wr_data(wr_data),
 .full(full),      
 .rd_en(rd_en),
 .rd_data(rd_data),
 .empty(empty)      
);
always #5 clk<=~clk;
task send;
input [7:0] data;
begin
@(negedge clk);
wr_data=data;
wr_en=1; 
@(negedge clk);
wr_en=0;
end
endtask
integer errors = 0;
task got;
input [7:0] expect;
begin
@(negedge clk);
if (rd_data!=expect)begin
errors = errors+1;
$display("FAIL:got %02h expect %02h",rd_data,expect);
end
else begin
$display("OASS %02h",rd_data);
rd_en=1;
@(negedge clk);
rd_en=0;
end
end
endtask
integer i;
initial begin
rst_n=0;
#25
rst_n=1;
for (i=0;i<18;i=i+1)
send(i[7:0]);
for (i=0;i<16;i=i+1)
got(i[7:0]);
if (errors==0)$display("ALL PASSED");
else $display("%0d FAILED",errors);
$finish;
@(negedge clk);
rd_en=1;
@(negedge clk);
rd_en=0;
end

endmodule

