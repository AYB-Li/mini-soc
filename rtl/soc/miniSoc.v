`timescale 1ns / 1ps

module miniSoc (
    input  wire        clk,
    input  wire        rst_n,

    // ---- APB 主机口（v1由tb扮演主机，将来可换CPU） ----
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [11:0] paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,

    // ---- UART 对外 ----
    output wire        uart_tx,
    input  wire        uart_rx,

    // ---- SPI 对外 ----
    output wire        spi_sclk,
    output wire        spi_cs_n,
    output wire        spi_mosi,
    input  wire        spi_miso,

    // ---- I2C 对外（三态总线，外部接上拉） ----
    inout  wire        i2c_scl,
    inout  wire        i2c_sda
);

// ---------- 译码器与外设之间的连线 ----------
wire        psel_uart, psel_spi, psel_i2c;
wire [31:0] prdata_uart, prdata_spi, prdata_i2c;
wire        pready_uart, pready_spi, pready_i2c;

// ---------- I2C 开漏落成三态（SoC顶层的标准做法） ----------
// 模块内部用oe表达意图（1=拉低），只有最外层碰到真实引脚
wire scl_oe, sda_oe;
assign i2c_scl = scl_oe ? 1'b0 : 1'bz;
assign i2c_sda = sda_oe ? 1'b0 : 1'bz;
// 回读：主机驱动间隙读取总线实际电平（ arbitration/拉伸检测用 ）
wire scl_in = i2c_scl;
wire sda_in = i2c_sda;

// ---------- 地址译码器 ----------
apb_decoder u_decoder (
    .psel        (psel),
    .paddr       (paddr),
    .prdata      (prdata),
    .pready      (pready),
    .psel_uart   (psel_uart),
    .prdata_uart (prdata_uart),
    .pready_uart (pready_uart),
    .psel_spi    (psel_spi),
    .prdata_spi  (prdata_spi),
    .pready_spi  (pready_spi),
    .psel_i2c    (psel_i2c),
    .prdata_i2c  (prdata_i2c),
    .pready_i2c  (pready_i2c)
);

// ---------- UART @ 0x000 ----------
// 广播四根：penable/pwrite/paddr[7:0]/pwdata；psel来自译码器
uart_apb  u_uart_apb (
    .clk     (clk),
    .rst_n   (rst_n),
    .psel    (psel_uart),
    .penable (penable),
    .pwrite  (pwrite),
    .paddr   (paddr[7:0]),      // 注意：只接低8位，高位归译码器
    .pwdata  (pwdata),
    .prdata  (prdata_uart),
    .pready  (pready_uart),
    .tx      (uart_tx),
    .rx      (uart_rx)
);

// ---------- SPI @ 0x100 ----------
spi_apb #(
    .DEFAULT_DIV (4)
) u_spi_apb (
    .clk     (clk),
    .rst_n   (rst_n),
    .psel    (psel_spi),
    .penable (penable),
    .pwrite  (pwrite),
    .paddr   (paddr[7:0]),
    .pwdata  (pwdata),
    .prdata  (prdata_spi),
    .pready  (pready_spi),
    .sclk    (spi_sclk),
    .cs_n    (spi_cs_n),
    .mosi    (spi_mosi),
    .miso    (spi_miso)
);

// ---------- I2C @ 0x200 ----------
i2c_apb #(
    .DEFAULT_DIV (500)          // 50MHz→100kHz标准模式
) u_i2c_apb (
    .clk     (clk),
    .rst_n   (rst_n),
    .psel    (psel_i2c),
    .penable (penable),
    .pwrite  (pwrite),
    .paddr   (paddr[7:0]),
    .pwdata  (pwdata),
    .prdata  (prdata_i2c),
    .pready  (pready_i2c),
    .scl_oe  (scl_oe),
    .sda_oe  (sda_oe),
    .scl_in  (scl_in),
    .sda_in  (sda_in)
);

endmodule
