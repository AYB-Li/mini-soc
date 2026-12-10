`timescale 1ns / 1ps

module spi_apb #(
    parameter DEFAULT_DIV = 4
)(
    input  wire        clk,
    input  wire        rst_n,
    // APB 从机口（七根）
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    // SPI 四线
    output wire        sclk,
    output wire        cs_n,
    output wire        mosi,
    input  wire        miso
);

wire       start, busy, done;
wire [7:0] tx_data, rx_data_in;

spi_regs #(.DEFAULT_DIV(DEFAULT_DIV)) u_regs (
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite),
    .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready),
    .start(start), .tx_data(tx_data),
    .busy(busy), .done(done), .rx_data_in(rx_data_in)
);

spi_master #(.WIDTH(8), .DIV(4)) u_core (
    .clk(clk), .rst_n(rst_n),
    .start(start), .tx_data(tx_data),
    .rx_data(rx_data_in), .done(done), .busy(busy),
    .sclk(sclk), .cs_n(cs_n), .mosi(mosi), .miso(miso)
);

endmodule
