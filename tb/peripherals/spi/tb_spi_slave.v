`timescale 1ns / 1ps

module tb_spi_slave;

localparam int W    = 8;
localparam int HALF = 40;              // sclk半周期40ns=4个clk

logic clk = 0, rst_n = 0;
logic sclk = 0, cs_n = 1, mosi = 0;
wire  miso;
logic [W-1:0] tx_data = 0;
wire  [W-1:0] rx_data;
wire  rx_valid;

always #5 clk = ~clk;

spi_slave #(.WIDTH(W)) u_dut (.*);

int errors = 0;

// ---------- 收端监视：计数+锁存，不在脉冲时刻当场判决 ----------
logic [W-1:0] last_rx = 0;
int rx_frames = 0;
always @(posedge clk)
    if (rst_n && rx_valid) begin
        last_rx   <= rx_data;
        rx_frames <= rx_frames + 1;
    end

// ---------- 假主机 ----------
task automatic m_xfer(input logic [7:0] mdata, input logic [7:0] sdata,
                      input int nbits = 8);
    logic [W-1:0] cap;
    int prev, g;                       // prev：before是SV保留字
    cap  = 0;
    prev = rx_frames;
    tx_data = sdata;
    @(negedge clk); cs_n = 0;
    #(HALF);
    for (int b = 0; b < nbits; b++) begin
        mosi = mdata[W-1-b];
        #(HALF);
        sclk = 1;
        #1 cap = {cap[W-2:0], miso};
        #(HALF-1);
        sclk = 0;
    end
    #(HALF);
    @(negedge clk); cs_n = 1;
    #(HALF);

    if (nbits == 8) begin
        g = 0;
        while (rx_frames == prev && g < 40) begin
            @(posedge clk); g++;
        end
        #1;
        if (rx_frames == prev) begin
            errors++;
            $display("FAIL: rx_valid timeout, sent %02h", mdata);
        end
        else if (last_rx !== mdata) begin
            errors++;
            $display("FAIL: rx got %02h expect %02h", last_rx, mdata);
        end
        if (cap !== sdata) begin
            errors++;
            $display("FAIL: miso order got %02h expect %02h", cap, sdata);
        end
    end
endtask

initial begin
    int prev3;
    $display("=== TB_SPI_SLAVE V6-VIVADO ===");
    #25; @(negedge clk) rst_n = 1; #100;

    // 用例1：空闲miso必须z
    if (miso !== 1'bz) begin
        errors++; $display("FAIL: miso not z when idle");
    end

    // 用例2：单帧+边界（4帧）
    m_xfer(8'hA5, 8'h3C);
    m_xfer(8'h00, 8'hFF);
    m_xfer(8'hFF, 8'h00);
    m_xfer(8'h80, 8'h01);
    if (miso !== 1'bz) begin
        errors++; $display("FAIL: miso not z between frames");
    end

    // 用例3：半帧打断后恢复
    prev3 = rx_frames;
    m_xfer(8'hA5, 8'h3C, 3);
    repeat (8) @(negedge clk);
    if (rx_frames != prev3) begin
        errors++; $display("FAIL: aborted frame produced valid");
    end
    m_xfer(8'h5A, 8'hC3);

    // 用例4：帧中改tx_data不影响本帧（cs下降沿锁存契约）
    fork
        m_xfer(8'h69, 8'h96);
        begin
            #(HALF*5);
            tx_data = 8'hFF;
        end
    join

    // 用例5：256穷举，反码配对
    for (int i = 0; i < 256; i++)
        m_xfer(i[7:0], ~i[7:0]);

    // 总账：4 + 1 + 1 + 256 = 262
    if (rx_frames != 262) begin
        errors++;
        $display("FAIL: total rx_frames=%0d expect 262", rx_frames);
    end

    if (errors == 0) $display("ALL PASSED (5 groups, 262 frames)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #2_000_000;
    $display("TIMEOUT");
    $finish;
end

endmodule
