`timescale 1ns / 1ps

module tb_spi_regs;

reg clk;
reg rst_n;
reg psel;
reg penable;
reg pwrite;
reg [7:0]  paddr;
reg [31:0] pwdata;
wire [31:0] prdata;
wire pready;

wire       start;
wire [7:0] tx_data;

reg        busy_m;
reg        done_m;
reg [7:0]  rxd_m;
reg [7:0]  resp_data;
integer    cnt;

integer errors;
integer start_cnt;
integer done_cnt;
reg [7:0] txd_cap;
reg [31:0] rd;
integer g;
integer prev;

spi_regs #(.DEFAULT_DIV(4)) u_dut (
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite),
    .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready),
    .start(start), .tx_data(tx_data),
    .busy(busy_m), .done(done_m), .rx_data_in(rxd_m)
);

always #5 clk = ~clk;

// ---------- tb假扮spi核心：start后忙11拍，done交货 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        busy_m <= 0; done_m <= 0; rxd_m <= 0; cnt <= 0;
    end
    else begin
        done_m <= 0;
        if (start == 1 && busy_m == 0) begin
            busy_m <= 1; cnt <= 10;
        end
        else if (busy_m == 1) begin
            if (cnt == 0) begin
                busy_m <= 0; done_m <= 1; rxd_m <= resp_data;
            end
            else cnt <= cnt - 1;
        end
    end
end

// ---------- 监视：start脉冲计数+锁存tx_data，done计数 ----------
always @(posedge clk) begin
    if (rst_n == 1 && start == 1) begin
        start_cnt <= start_cnt + 1;
        txd_cap   <= tx_data;
    end
    if (rst_n == 1 && done_m == 1)
        done_cnt <= done_cnt + 1;
end

task apb_write;
    input [7:0] a;
    input [31:0] d;
    begin
        @(negedge clk); psel=1; pwrite=1; paddr=a; pwdata=d; penable=0;
        @(negedge clk); penable=1;
        @(negedge clk); psel=0; penable=0; pwrite=0;
        #1;
    end
endtask

task apb_read;
    input [7:0] a;
    output [31:0] d;
    begin
        @(negedge clk); psel=1; pwrite=0; paddr=a; penable=0;
        @(negedge clk); penable=1;
        @(negedge clk); d = prdata; psel=0; penable=0;
        #1;
    end
endtask

task check;
    input [31:0] got;
    input [31:0] exp;
    input [8*24-1:0] msg;
    begin
        if (got !== exp) begin
            errors = errors + 1;
            $display("FAIL %0s got=%08h expect=%08h", msg, got, exp);
        end
    end
endtask

task wait_done;
    begin
        prev = done_cnt;
        g = 0;
        while (done_cnt == prev && g < 200) begin
            @(posedge clk); g = g + 1;
        end
        if (done_cnt == prev) begin
            errors = errors + 1;
            $display("FAIL done timeout");
        end
        @(negedge clk); #1;
    end
endtask

initial begin
    clk=0; rst_n=0; psel=0; penable=0; pwrite=0; paddr=0; pwdata=0;
    errors=0; start_cnt=0; done_cnt=0;
    resp_data=8'h3C;
    $display("TB_SPI_REGS V1");
    #25; @(negedge clk); rst_n=1; #100;

    // 1 复位值
    apb_read(8'h04, rd); check(rd, 0,   "reset STATUS");
    apb_read(8'h10, rd); check(rd, 32'd4, "reset DIV");

    // 2 写TXDATA触发：start恰一拍，tx_data一致
    start_cnt = 0;
    apb_write(8'h08, 32'hA5);
    repeat (3) @(negedge clk);
    if (start_cnt != 1) begin
        errors = errors + 1;
        $display("FAIL start pulses %0d expect 1", start_cnt);
    end
    if (txd_cap !== 8'hA5) begin
        errors = errors + 1;
        $display("FAIL trigger tx=%02h expect a5", txd_cap);
    end

    // 3 busy中写TXDATA：不触发+ovf置位；done后STATUS=rxv+ovf
    apb_write(8'h08, 32'h55);              // busy窗口内
    repeat (2) @(negedge clk);
    if (start_cnt != 1) begin
        errors = errors + 1;
        $display("FAIL busy write triggered start");
    end
    wait_done;
    apb_read(8'h04, rd);                   // bit2 ovf=1, bit1 rxv=1
    check(rd, 32'h6, "STATUS done+ovf");
    apb_read(8'h04, rd);                   // ovf读清，rxv保留
    check(rd, 32'h2, "STATUS ovf cleared");
    apb_read(8'h0C, rd);                   // RXDATA=3C，读清rxv
    check(rd, 32'h3C, "RXDATA");
    apb_read(8'h04, rd);
    check(rd, 32'h0, "STATUS after rx read");

    // 4 DIV写读回
    apb_write(8'h10, 32'd8);
    apb_read(8'h10, rd); check(rd, 32'd8, "DIV readback");
    apb_write(8'h10, 32'd4);

    // 5 非法地址
    apb_read(8'h1C, rd);  check(rd, 0, "undef read");
    start_cnt = 0;                          // 清基准
    apb_write(8'h1C, 32'hDEADBEEF);
    apb_read(8'h10, rd);  check(rd, 32'd4, "undef write side-effect");
    repeat (2) @(negedge clk);
    if (start_cnt != 0) begin
        errors = errors + 1;
        $display("FAIL undef write triggered start");
    end
  // 6 总账：全程只成功触发一帧
    if (done_cnt != 1) begin
        errors = errors + 1;
        $display("FAIL done count %0d expect 1", done_cnt);
    end

    if (errors == 0) $display("ALL PASSED (6 groups)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #500000;
    $display("TIMEOUT");
    $finish;
end

endmodule
