`timescale 1ns / 1ps

module tb_mini_soc;

// ---------- 时钟复位 ----------
reg clk;
reg rst_n;
always #5 clk = ~clk;              // 50MHz

// ---------- APB 主机侧 ----------
reg         psel, penable, pwrite;
reg  [11:0] paddr;
reg  [31:0] pwdata;
wire [31:0] prdata;
wire        pready;

// ---------- 协议引脚 ----------
wire uart_tx;
wire uart_rx = uart_tx;            // 自环：发出去自己收回来
wire spi_sclk, spi_cs_n, spi_mosi;
wire spi_miso;
tri1 i2c_scl, i2c_sda;             // 上拉模型：线与结构的物理基础

// ---------- 从机侧 ----------
reg  [7:0] spi_s_txdata;
wire [7:0] spi_s_rxdata;
wire       spi_s_rxvalid;
reg  [7:0] i2c_s_txdata;
wire [7:0] i2c_s_rxdata;
wire       i2c_s_rxvalid;
wire       i2c_s_active, i2c_s_busy;
wire       sl_scl_oe, sl_sda_oe;

// ---------- DUT ----------
miniSoc u_soc (
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite),
    .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready),
    .uart_tx(uart_tx), .uart_rx(uart_rx),
    .spi_sclk(spi_sclk), .spi_cs_n(spi_cs_n),
    .spi_mosi(spi_mosi), .spi_miso(spi_miso),
    .i2c_scl(i2c_scl), .i2c_sda(i2c_sda)
);

// ---------- 真从机：SPI ----------
spi_slave #(.WIDTH(8)) u_spi_slave (
    .clk(clk), .rst_n(rst_n),
    .sclk(spi_sclk), .cs_n(spi_cs_n),
    .mosi(spi_mosi), .miso(spi_miso),
    .tx_data(spi_s_txdata),
    .rx_data(spi_s_rxdata), .rx_valid(spi_s_rxvalid)
);

// ---------- 真从机：I2C（地址0x48，oe开漏对接同一对线） ----------
i2c_slave #(.SLAVE_ADDR(7'h48)) u_i2c_slave (
    .clk(clk), .rst_n(rst_n),
    .scl_oe(sl_scl_oe), .sda_oe(sl_sda_oe),
    .scl_in(i2c_scl),   .sda_in(i2c_sda),
    .tx_data(i2c_s_txdata),
    .rx_data(i2c_s_rxdata), .rx_valid(i2c_s_rxvalid),
    .active(i2c_s_active),  .busy(i2c_s_busy)
);
// 从机开漏落成三态，与主机侧共用线与总线
assign i2c_scl = sl_scl_oe ? 1'b0 : 1'bz;
assign i2c_sda = sl_sda_oe ? 1'b0 : 1'bz;

integer errors;
integer g;
reg [31:0] rd;

// ---------- 旗标：I2C从机被寻址过 ----------
reg i2c_active_seen;
always @(posedge clk)
    if (!rst_n) i2c_active_seen <= 1'b0;
    else if (i2c_s_active) i2c_active_seen <= 1'b1;

// ---------- APB 主机任务 ----------
task apb_write;
    input [11:0] a;
    input [31:0] d;
    begin
        @(negedge clk);
        psel = 1; penable = 0; pwrite = 1; paddr = a; pwdata = d;
        @(negedge clk);
        penable = 1;
        @(negedge clk);
        psel = 0; penable = 0; pwrite = 0; pwdata = 0;
    end
endtask

task apb_read;
    input [11:0] a;
    begin
        @(negedge clk);
        psel = 1; penable = 0; pwrite = 0; paddr = a;
        @(negedge clk);
        penable = 1;
        #1 rd = prdata;
        @(negedge clk);
        psel = 0; penable = 0;
    end
endtask

// ---------- 等忙完：两段式--先等busy升起，再等busy落下 ----------
task wait_done;
    input [11:0] status_addr;
    begin
        g = 0;
        apb_read(status_addr);
        while (rd[0] !== 1'b1 && g < 200) begin
            apb_read(status_addr); g = g + 1;
        end
        if (g >= 200) begin
            errors = errors + 1;
            $display("FAIL wait_done: busy never rose addr=%03h", status_addr);
        end
        g = 0;
        while (rd[0] === 1'b1 && g < 50000) begin
            apb_read(status_addr); g = g + 1;
        end
        if (g >= 50000) begin
            errors = errors + 1;
            $display("FAIL wait_done timeout addr=%03h", status_addr);
        end
    end
endtask

//=====================================================================
// 寄存器地图（以DUT代码为准，已核对）：
//   UART @0x0xx: STATUS=0x004{bit0=tx_busy, bit1=非空, bit2=err, bit3=ovf}
//                TXDATA=0x008(写触发)  RXDATA=0x00C  DIV=0x010
//   SPI  @0x1xx: STATUS=0x004{bit0=busy, bit1=rx_valid, bit3=ovf}
//                TXDATA=0x008(写触发)  RXDATA=0x00C  DIV=0x010
//   I2C  @0x2xx: STATUS=0x004{bit0=busy, bit1=rx_valid, bit2=ack_err, bit3=ovf}
//                CTRL=0x008{bit7:1=addr, bit0=rw}（只寄存，不触发）
//                TXDATA=0x00C（写这一笔才触发一帧）
//                RXDATA=0x010  DIV=0x014
//=====================================================================
initial begin
    errors = 0;
    psel = 0; penable = 0; pwrite = 0; paddr = 0; pwdata = 0;
    spi_s_txdata = 8'h5A; i2c_s_txdata = 8'hC3;
    clk = 0; rst_n = 0;
    $display("TB_MINI_SOC V3");
    #100; @(negedge clk) rst_n = 1; #100;

    // ========== 用例1：空洞访问 ==========
    apb_read(12'h500);
    if (rd !== 32'd0) begin
        errors = errors + 1;
        $display("FAIL hole read got %08h", rd);
    end
  // ========== 用例2：UART全链路 ==========
    apb_write(12'h010, 32'd32);        // DIV=20（仿真加速）
    apb_write(12'h008, 32'hA5);        // TXDATA触发
    wait_done(12'h004);
    apb_read(12'h004);                 // STATUS: bit1=有数据
    if (rd[1] !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL uart rx_valid not set, STATUS=%08h", rd);
    end
    apb_read(12'h00C);                 // RXDATA
    if (rd[7:0] !== 8'hA5) begin
        errors = errors + 1;
        $display("FAIL uart loopback got %02h", rd[7:0]);
    end

    // ========== 用例3：SPI全链路 ==========
    spi_s_txdata = 8'h3C;
    apb_write(12'h108, 32'h69);        // TXDATA触发
    wait_done(12'h104);
    apb_read(12'h10C);                 // RXDATA
    if (rd[7:0] !== 8'h3C) begin
        errors = errors + 1;
        $display("FAIL spi rx got %02h expect 3C", rd[7:0]);
    end
    if (spi_s_rxdata !== 8'h69) begin
        errors = errors + 1;
        $display("FAIL spi slave got %02h expect 69", spi_s_rxdata);
    end

    // ========== 用例4：I2C全链路（先CTRL后TXDATA！）==========
    // ---- 写事务：addr=0x48, data=0x77 ----
    apb_write(12'h214, 32'd125);                 // DIV
    apb_write(12'h208, {24'd0, 7'h48, 1'b0});    // CTRL: addr=0x48, rw=0
    apb_write(12'h20C, 32'h77);                  // TXDATA：这一笔触发
    wait_done(12'h204);
    apb_read(12'h204);                           // STATUS: bit2=ack_err
    if (rd[2] !== 1'b0) begin
        errors = errors + 1;
        $display("FAIL i2c ack_err set, STATUS=%08h", rd);
    end
    if (i2c_active_seen !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL i2c slave never addressed (write)");
    end
    if (i2c_s_rxdata !== 8'h77) begin
        errors = errors + 1;
        $display("FAIL i2c slave got %02h expect 77", i2c_s_rxdata);
    end

    // ---- 读事务：读回从机预装的0xC3 ----
    i2c_active_seen = 0;
    i2c_s_txdata = 8'hC3;
    apb_write(12'h208, {24'd0, 7'h48, 1'b1});    // CTRL: rw=1（读）
    apb_write(12'h20C, 32'h00);                  // TXDATA写任意值触发读帧
    wait_done(12'h204);
    if (i2c_active_seen !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL i2c slave never addressed (read)");
    end
    apb_read(12'h210);                           // RXDATA
    if (rd[7:0] !== 8'hC3) begin
        errors = errors + 1;
        $display("FAIL i2c read got %02h expect C3", rd[7:0]);
    end

    // ========== 用例5：读回收正确性（三家各放特征值）==========
    apb_write(12'h008, 32'h11);                  // UART发0x11
    wait_done(12'h004);
    spi_s_txdata = 8'h22;
    apb_write(12'h108, 32'h00);                  // SPI触发，收0x22
    wait_done(12'h104);
    i2c_s_txdata = 8'h33;
    apb_write(12'h208, {24'd0, 7'h48, 1'b1});    // I2C读，收0x33
    apb_write(12'h20C, 32'h00);
    wait_done(12'h204);
    apb_read(12'h00C);
    if (rd[7:0] !== 8'h11) begin errors=errors+1; $display("FAIL mux uart %02h", rd[7:0]); end
    apb_read(12'h10C);
    if (rd[7:0] !== 8'h22) begin errors=errors+1; $display("FAIL mux spi %02h", rd[7:0]); end
    apb_read(12'h210);
    if (rd[7:0] !== 8'h33) begin errors=errors+1; $display("FAIL mux i2c %02h", rd[7:0]); end

    // ========== 用例6：混合压测--UART忙时访问SPI/I2C ==========
    apb_write(12'h010, 32'd320);                 // UART放慢，拉长busy
    apb_write(12'h008, 32'h55);                  // UART发起长事务
    spi_s_txdata = 8'h99;                        // 不等待，立刻操作SPI
    apb_write(12'h108, 32'h66);
    wait_done(12'h104);
    apb_read(12'h10C);
    if (rd[7:0] !== 8'h99) begin
        errors = errors + 1;
        $display("FAIL mix: spi during uart busy, got %02h", rd[7:0]);
    end
    apb_read(12'h204);                           // I2C STATUS应正常可读
    wait_done(12'h004);                          // UART收尾

    // ========== 总结 ==========
    if (errors == 0) $display("ALL PASSED mini_soc (6 groups)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #200_000_000;
    $display("TIMEOUT");
    $finish;
end

endmodule


