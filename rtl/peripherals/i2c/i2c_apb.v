`timescale 1ns / 1ps

module i2c_apb #(
    parameter DEFAULT_DIV = 500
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
    // I2C 开漏引脚
    output wire        scl_oe,
    output wire        sda_oe,
    input  wire        scl_in,
    input  wire        sda_in
);

wire        start, rw, busy, done, ack_err_in;
wire [6:0]  addr;
wire [7:0]  tx_data, rx_data_in;
wire [31:0] div_value;

i2c_regs #(.DEFAULT_DIV(DEFAULT_DIV)) u_regs (
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite),
    .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready),
    .start(start), .rw(rw), .addr(addr), .tx_data(tx_data),
    .busy(busy), .done(done),
    .ack_err_in(ack_err_in), .rx_data_in(rx_data_in),
    .div_value(div_value)
);

i2c_master u_core (
    .clk(clk), .rst_n(rst_n),
    .start(start), .rw(rw), .addr(addr), .tx_data(tx_data),
    .busy(busy), .done(done),
    .ack_err(ack_err_in), .rx_data(rx_data_in),
    .scl_oe(scl_oe), .sda_oe(sda_oe),
    .scl_in(scl_in), .sda_in(sda_in)
);

endmodule
