`timescale 1ns / 1ps

module tb_uart_apb;

logic clk = 0, rst_n = 0;
logic psel = 0, penable = 0, pwrite = 0;
logic [7:0]  paddr = 0;
logic [31:0] pwdata = 0;
wire  [31:0] prdata;
wire pready, tx, rx;

assign rx = tx;
always #5 clk = ~clk;

uart_apb #(.CLK_FREQ(32'd16000), .crossover_rate(100)) u_dut (.*);

localparam logic [7:0] STATUS = 8'h04, TXDATA = 8'h08,
                       RXDATA = 8'h0C, BAUD   = 8'h10;

int errors = 0;

task automatic apb_write(input logic [7:0] a, input logic [31:0] d);
    @(negedge clk); psel=1; pwrite=1; paddr=a; pwdata=d; penable=0;
    @(negedge clk); penable=1;
    @(negedge clk); psel=0; penable=0; pwrite=0;
    #1;
endtask

task automatic apb_read(input logic [7:0] a, output logic [31:0] d);
    @(negedge clk); psel=1; pwrite=0; paddr=a; penable=0;
    @(negedge clk); penable=1;
    @(negedge clk); d = prdata; psel=0; penable=0;
    #1;
endtask

// 等发送器空闲（spec：busy时写TXDATA被丢弃）
task automatic wait_idle(input int max_poll = 800);
    logic [31:0] st;
    int g;
    st = 1;
    for (g = 0; st[0] === 1'b1 && g < max_poll; g++)
        apb_read(STATUS, st);
    if (st[0] !== 1'b0) begin
        errors++;
        $display("FAIL: busy never cleared");
    end
endtask

// 等FIFO有货
task automatic wait_data(input int max_poll = 1200);
    logic [31:0] st;
    int g;
    st = 0;
    for (g = 0; g < max_poll; g++) begin
        apb_read(STATUS, st);
        if (st[1] === 1'b1) return;
    end
    errors++;
    $display("FAIL: data never arrived");
endtask

task automatic loopback(input logic [7:0] data, input int max_poll = 600);
    logic [31:0] got;
    wait_idle();
    apb_write(TXDATA, data);
    wait_data(max_poll);
    apb_read(RXDATA, got);
    if (got[7:0] !== data) begin
        errors++;
        $display("FAIL: got %02h expect %02h", got[7:0], data);
    end
endtask

task automatic check(input logic [31:0] got, input logic [31:0] exp,
                     input string msg);
    if (got !== exp) begin
        errors++;
        $display("FAIL: %s got=%08h expect=%08h", msg, got, exp);
    end
endtask

initial begin
    logic [31:0] rd;
    $display("=== TB VERSION FINAL-2 ===");
    #25; @(negedge clk) rst_n = 1; #100;

    // 用例1+7+8：复位值、空读、非法地址（趁FIFO还空）
    apb_read(STATUS, rd);  check(rd, 0,   "reset STATUS");
    apb_read(BAUD,   rd);  check(rd, 160, "reset BAUD");
    apb_read(RXDATA, rd);  check(rd, 0,   "empty RXDATA");
    apb_read(8'h14,  rd);  check(rd, 0,   "undef read");
    apb_write(8'h14, 32'hDEADBEEF);
    apb_read(BAUD,   rd);  check(rd, 160, "undef write side-effect");

    // 用例2：BAUD写读
    apb_write(BAUD, 160);
    apb_read(BAUD, rd);    check(rd, 160, "BAUD readback");

    // 用例3+4：单字节与六字节
    loopback(8'hA5); loopback(8'h55); loopback(8'h00);
    loopback(8'hFF); loopback(8'h01); loopback(8'h80);

    // 用例6：busy连写--丢弃+溢出置位+读清+确认没入队
    wait_idle();
    apb_write(TXDATA, 8'hA5);       // 第一笔，接受
    apb_write(TXDATA, 8'h55);       // busy中，应丢弃+置ovf
    apb_read(STATUS, rd);           // 立刻查（这次读同时清ovf）
    if (rd[3] !== 1'b1) begin
        errors++;
        $display("FAIL: ovf not set, STATUS=%08h", rd);
    end
    apb_read(STATUS, rd);
    if (rd[3] !== 1'b0) begin errors++; $display("FAIL: ovf not cleared"); end
    wait_data();                    // 等第一帧的A5到达
    apb_read(RXDATA, rd);           // 取走A5
    if (rd[7:0] !== 8'hA5) begin
        errors++;
        $display("FAIL: case6 got %02h expect a5", rd[7:0]);
    end
    apb_read(STATUS, rd);           // 队列必须已空：55确实被丢弃
    if (rd[1] !== 1'b0) begin errors++; $display("FAIL: extra byte in FIFO"); end

    // 用例5前清场断言：队列必须干净
    apb_read(STATUS, rd);
    if (rd[1] !== 1'b0) begin errors++; $display("FAIL: FIFO not empty before sweep"); end

    // 用例5：256穷举
    for (int i = 0; i < 256; i++) loopback(i[7:0]);

    // 用例9：改波特率后闭环仍通
    wait_idle();
    apb_write(BAUD, 320);
    apb_read(BAUD, rd);    check(rd, 320, "BAUD 320");
    loopback(8'h5A, 1200);
    wait_idle(1500);                // 320波特率一帧32µs
    apb_write(BAUD, 160);

    // 汇总
    if (errors == 0) $display("ALL PASSED (9 groups, 264 loopback bytes)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #20_000_000;
    $display("TIMEOUT");
    $finish;
end

endmodule
