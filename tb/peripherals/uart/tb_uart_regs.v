`timescale 1ns / 1ps

module tb_uart_regs;

logic clk = 0, rst_n = 0;
logic psel = 0, penable = 0, pwrite = 0;
logic [7:0]  paddr = 0;
logic [31:0] pwdata = 0;
wire  [31:0] prdata;
wire pready, tx_start, rd_en;
wire [7:0]  tx_data;
wire [31:0] baud_value;

// tb 假扮的外部世界
logic        tx_busy = 0;
logic        frame_err = 0;
logic        rx_overflow = 0;
logic        fifo_empty;
logic [7:0]  fifo_rd_data;

always #5 clk = ~clk;

uart_regs #(.DEFAULT_DIV(160)) u_dut (.*);

// ---------- tb 内置 FIFO 行为模型：响应 rd_en ----------
logic [7:0] mem [0:15];
int j = 0, k = 0;                       // 写指针/读指针

assign fifo_empty   = (j == k);
assign fifo_rd_data = mem[k[3:0]];

always @(posedge clk) begin
    if (rst_n && rd_en && !fifo_empty)
        k = k + 1;                      // rd_en 弹出队头
end

task automatic fifo_push(input logic [7:0] d);
    mem[j[3:0]] = d;
    j = j + 1;
endtask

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

localparam logic [7:0] STATUS = 8'h04, TXDATA = 8'h08,
                       RXDATA = 8'h0C, BAUD   = 8'h10;

int errors = 0;

task automatic check(input logic [31:0] got, input logic [31:0] exp,
                     input string msg);
    if (got !== exp) begin
        errors++;
        $display("FAIL: %s got=%08h expect=%08h", msg, got, exp);
    end
endtask

// ---------- 事件计数监视：tx_start / rd_en 各脉冲了几次 ----------
int start_cnt = 0, rden_cnt = 0;
always @(posedge clk) begin
    if (rst_n) begin
        if (tx_start) start_cnt++;
        if (rd_en)    rden_cnt++;
    end
end

initial begin
    logic [31:0] rd;
    $display("=== TB_UART_REGS V1 ===");
    #25; @(negedge clk) rst_n = 1; #100;

    // 1 复位值
    apb_read(STATUS, rd);  check(rd, 0,   "reset STATUS");
    apb_read(BAUD,   rd);  check(rd, 160, "reset BAUD");
    apb_read(RXDATA, rd);  check(rd, 0,   "empty RXDATA");
    if (baud_value !== 32'd160) begin
        errors++; $display("FAIL: baud_value output");
    end

    // 2 BAUD写读 + 输出跟随
    apb_write(BAUD, 32'd320);
    apb_read(BAUD, rd);    check(rd, 320, "BAUD readback");
    if (baud_value !== 32'd320) begin
        errors++; $display("FAIL: baud_value not following");
    end
    apb_write(BAUD, 32'd160);

    // 3 空闲写TXDATA：tx_start恰好一拍、数据正确
    start_cnt = 0;
    apb_write(TXDATA, 32'hA5);
    repeat (4) @(negedge clk);
    if (start_cnt != 1) begin
        errors++; $display("FAIL: tx_start pulses=%0d expect 1", start_cnt);
    end
    if (tx_data !== 8'hA5) begin
        errors++; $display("FAIL: tx_data=%02h", tx_data);
    end

    // 4 busy丢弃 + ovf置位 + 读清延后一拍
    @(negedge clk) tx_busy = 1;         // 手动摆忙
    start_cnt = 0;
    apb_write(TXDATA, 32'h55);          // 应丢弃
    repeat (2) @(negedge clk);
    if (start_cnt != 0) begin
        errors++; $display("FAIL: tx_start fired while busy");
    end
    apb_read(STATUS, rd);               // 第一次读：应看到ovf=1
    check(rd, 32'h9, "busy STATUS (ovf+busy)");
    apb_read(STATUS, rd);               // 第二次读：ovf已清
    check(rd, 32'h1, "busy STATUS after clear");
    @(negedge clk) tx_busy = 0;
    apb_read(STATUS, rd);  check(rd, 0, "idle STATUS");

    // 5 frame_err锁存 + 读清
    @(negedge clk) frame_err = 1;
    @(negedge clk) frame_err = 0;       // 一拍脉冲
    repeat (2) @(negedge clk);
    apb_read(STATUS, rd);  check(rd, 32'h4, "err_flag set");
    apb_read(STATUS, rd);  check(rd, 32'h0, "err_flag cleared");

    // 6 rx_overflow置位（FIFO满丢弃事件）
    @(negedge clk) rx_overflow = 1;
    @(negedge clk) rx_overflow = 0;
    repeat (2) @(negedge clk);
    apb_read(STATUS, rd);  check(rd, 32'h8, "rx_overflow set");
    apb_read(STATUS, rd);  check(rd, 32'h0, "rx_overflow cleared");
     // 7 读清延后一拍的核心验证：ACCESS期间prdata必须稳定
    @(negedge clk) frame_err = 1;
    @(negedge clk) frame_err = 0;
    repeat (2) @(negedge clk);
    begin
        logic [31:0] at_edge, after_edge;
        @(negedge clk); psel=1; pwrite=0; paddr=STATUS; penable=0;
        @(negedge clk); penable=1;
        @(posedge clk); #1; at_edge = prdata;    // 交割沿后立刻看
        @(negedge clk); after_edge = prdata;     // 半拍后再看
        psel=0; penable=0; #1;
        if (at_edge !== 32'h4 || after_edge !== 32'h4) begin
            errors++;
            $display("FAIL: prdata unstable during ACCESS: %08h -> %08h",
                     at_edge, after_edge);
        end
    end
    apb_read(STATUS, rd);  check(rd, 0, "cleared after ACCESS");

     // 8 rd_en地址守卫：读STATUS不得弹出FIFO
    fifo_push(8'h3C);
    fifo_push(8'hC3);
    rden_cnt = 0;
    repeat (5) begin
        apb_read(STATUS, rd);
    end
    repeat (2) @(negedge clk);          
    if (rden_cnt != 0) begin
        errors++; $display("FAIL: STATUS read popped FIFO (%0d)", rden_cnt);
    end
    apb_read(STATUS, rd);
    if (rd[1] !== 1'b1) begin errors++; $display("FAIL: FIFO nonempty flag"); end

    // 9 读RXDATA：数据对、顺序对、弹出恰好一次
    rden_cnt = 0;
    apb_read(RXDATA, rd);  check(rd, 32'h3C, "fifo first byte");
    repeat (2) @(negedge clk);         
    if (rden_cnt != 1) begin
        errors++; $display("FAIL: rd_en pulses=%0d expect 1", rden_cnt);
    end
    apb_read(RXDATA, rd);  check(rd, 32'hC3, "fifo second byte");
    apb_read(STATUS, rd);
    if (rd[1] !== 1'b0) begin errors++; $display("FAIL: FIFO should be empty"); end

    // 10 空读：返回0且不弹
    rden_cnt = 0;
    apb_read(RXDATA, rd);  check(rd, 0, "empty read zero");
    repeat (2) @(negedge clk);         
    if (rden_cnt != 0) begin
        errors++; $display("FAIL: rd_en fired on empty FIFO");
    end

    // 11 非法地址
    apb_read(8'h14, rd);   check(rd, 0, "undef read");
    apb_write(8'h14, 32'hDEADBEEF);
    apb_read(BAUD, rd);    check(rd, 160, "undef write side-effect");

    if (errors == 0) $display("ALL PASSED (11 groups)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #100_000;
    $display("TIMEOUT");
    $finish;
end

endmodule
