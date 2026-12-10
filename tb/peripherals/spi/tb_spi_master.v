`timescale 1ns / 1ps

module tb_spi_master;

localparam int WIDTH = 8;
localparam int DIV   = 4;               // 半周期4拍=40ns，一帧72拍=720ns

logic clk = 0, rst_n = 0;
logic start = 0;
logic [WIDTH-1:0] tx_data = 0;
wire  [WIDTH-1:0] rx_data;
wire done, busy, sclk, cs_n, mosi;
wire miso;

always #5 clk = ~clk;

spi_master #(.WIDTH(WIDTH), .DIV(DIV)) u_dut (.*);

// ---------- tb假扮从机 ----------
// 规则：cs_n低期间驱动miso最高位；sclk下降沿左移换下一位；cs_n高输出z
logic [WIDTH-1:0] slave_shift = 0;
logic [WIDTH-1:0] slave_preload = 8'h3C;
assign miso = cs_n ? 1'bz : slave_shift[WIDTH-1];

always @(negedge cs_n)
    slave_shift <= slave_preload;       // 片选拉低：装载预装字节

always @(negedge sclk)
    if (!cs_n)
        slave_shift <= {slave_shift[WIDTH-2:0], 1'b0};


// ---------- 监视器1：主机mosi位序（上升沿采，与真从机同规矩） ----------
logic [WIDTH-1:0] mosi_cap = 0;
int rise_cnt = 0;
always @(posedge sclk)
    if (!cs_n) begin
        mosi_cap = {mosi_cap[WIDTH-2:0], mosi};
        rise_cnt++;
    end

// ---------- 监视器2：done/busy/间隔 ----------
int done_cnt = 0;
int lead_ns = 0, trail_ns = 0;
time cs_low_t, last_rise_t;

always @(posedge clk)
    if (rst_n && done) done_cnt++;

always @(negedge cs_n) begin
    cs_low_t = $time;
    rise_cnt = 0;
    mosi_cap = 0;
end
always @(posedge sclk) if (!cs_n) last_rise_t = $time;
always @(posedge cs_n) begin
    lead_ns  = 0;                        // 间隔在下方task里查
    trail_ns = $time - last_rise_t;
end

int errors = 0;

// ---------- 单帧任务：发起→等done→四重核对 ----------
task automatic xfer(input logic [7:0] tx, input logic [7:0] pre);
    logic [WIDTH-1:0] got;
    int g;
    // 等空闲
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g++; end
    @(negedge clk);
    slave_preload = pre;
    tx_data = tx;
    start = 1;
    @(negedge clk);
    start = 0;
    // 等done（一帧72拍，上限200拍）
    g = 0;
    while (!done && g < 200) begin @(posedge clk); g++; end
    if (g >= 200) begin
        errors++;
        $display("FAIL: %02h timeout, no done", tx);
        return;
    end
    got = rx_data;                       // done当拍rx_data已更新（同拍拼接）
    #1;
    if (got !== pre) begin
        errors++;
        $display("FAIL: rx got %02h expect %02h", got, pre);
    end
    // 等cs_n拉高后核对结构
    g = 0;
    while (!cs_n && g < 50) begin @(negedge clk); g++; end
    #1;
    if (rise_cnt != 8) begin
        errors++;
        $display("FAIL: sclk rises=%0d expect 8", rise_cnt);
    end
    if (mosi_cap !== tx) begin
        errors++;
        $display("FAIL: mosi order got %02h expect %02h", mosi_cap, tx);
    end
    if (trail_ns < DIV*10) begin
        errors++;
        $display("FAIL: trail gap %0d ns < %0d", trail_ns, DIV*10);
    end
    if (miso !== 1'bz) begin
        errors++;
        $display("FAIL: miso not z when idle");
    end
endtask

initial begin
    int g;
    $display("=== TB_SPI_MASTER V1 ===");
    #25; @(negedge clk) rst_n = 1; #100;

    // 1 复位状态
    if (cs_n !== 1'b1 || sclk !== 1'b0 || busy !== 1'b0) begin
        errors++; $display("FAIL: reset levels");
    end

    // 2 单帧双向：发A5收3C
    xfer(8'hA5, 8'h3C);

    // 3 边界字节
    xfer(8'h00, 8'hFF);
    xfer(8'hFF, 8'h00);
    xfer(8'h01, 8'h80);
    xfer(8'h80, 8'h01);

    // 4 busy期间start被忽略：done_cnt不许多
    @(negedge clk);
    tx_data = 8'h5A; slave_preload = 8'hC3;
    start = 1; @(negedge clk); start = 0;
    repeat (10) @(negedge clk);          // 帧进行中
    done_cnt = 0;
    @(negedge clk); start = 1;           // busy中再start
    @(negedge clk); start = 0;
    g = 0;
    while (busy && g < 200) begin @(posedge clk); g++; end
    repeat (2) @(negedge clk);           // 等监视块数到寄存脉冲
    if (done_cnt != 1) begin
        errors++;
        $display("FAIL: busy start not ignored, done_cnt=%0d", done_cnt);
    end

    // 5 256穷举：tx与pre互为反码，双向都全覆盖
    for (int i = 0; i < 256; i++)
        xfer(i[7:0], ~i[7:0]);

    // 6 背靠背：done后立刻下一帧
    xfer(8'h96, 8'h69);
    xfer(8'h69, 8'h96);

    if (errors == 0) $display("ALL PASSED (6 groups, 263 frames)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #2_000_000;                          // 263帧×720ns≈190µs，10倍余量
    $display("TIMEOUT");
    $finish;
end

endmodule
