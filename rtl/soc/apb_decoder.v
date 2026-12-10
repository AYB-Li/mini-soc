`timescale 1ns / 1ps

module apb_decoder (
    // ---- 主机侧 ----
    input  wire        psel,
    input  wire [11:0] paddr,
    output reg  [31:0] prdata,
    output wire        pready,

    // ---- 从机0：UART ----
    output wire        psel_uart,
    input  wire [31:0] prdata_uart,
    input  wire        pready_uart,

    // ---- 从机1：SPI ----
    output wire        psel_spi,
    input  wire [31:0] prdata_spi,
    input  wire        pready_spi,

    // ---- 从机2：I2C ----
    output wire        psel_i2c,
    input  wire [31:0] prdata_i2c,
    input  wire        pready_i2c
);

// ---------- 功能一：psel分发（互斥，同一时刻至多一家） ----------
assign psel_uart = psel && (paddr[11:8] == 4'h0);
assign psel_spi  = psel && (paddr[11:8] == 4'h1);
assign psel_i2c  = psel && (paddr[11:8] == 4'h2);

// ---------- 功能二+三：prdata回收，空洞default返回0 ----------
always @(*) begin
    case (paddr[11:8])
        4'h0:    prdata = prdata_uart;
        4'h1:    prdata = prdata_spi;
        4'h2:    prdata = prdata_i2c;
        default: prdata = 32'd0;      // 空洞：礼貌地返回0
    endcase
end

// ---------- pready回收：为将来带等待状态的外设留好mux ----------
// 现在三家都恒1，但不能tie死--将来挂慢速外设时这里是接口
wire pready_sel = (paddr[11:8] == 4'h0) ? pready_uart :
                  (paddr[11:8] == 4'h1) ? pready_spi  :
                  (paddr[11:8] == 4'h2) ? pready_i2c  : 1'b1;

// psel无效时不存在事务，pready给1（APB只关心access拍的pready）
assign pready = psel ? pready_sel : 1'b1;

endmodule
