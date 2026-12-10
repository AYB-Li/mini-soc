`timescale 1ns / 1ps

module tb_apb_decoder;

// ---------- 主机侧驱动 ----------
reg         psel;
reg  [11:0] paddr;
wire [31:0] prdata;
wire        pready;

// ---------- 假从机：各回各的特征字 ----------
// UART 回 0x11111111，SPI 回 0x22222222，I2C 回 0x33333333
wire        psel_uart, psel_spi, psel_i2c;
reg  [31:0] prdata_uart, prdata_spi, prdata_i2c;
reg         pready_uart, pready_spi, pready_i2c;

// ---------- psel计数器：互斥对账用 ----------
integer cnt_uart, cnt_spi, cnt_i2c;
always @(posedge psel_uart) cnt_uart = cnt_uart + 1;
always @(posedge psel_spi)  cnt_spi  = cnt_spi + 1;
always @(posedge psel_i2c)  cnt_i2c  = cnt_i2c + 1;

apb_decoder u_dut (
    .psel(psel), .paddr(paddr),
    .prdata(prdata), .pready(pready),
    .psel_uart(psel_uart), .prdata_uart(prdata_uart), .pready_uart(pready_uart),
    .psel_spi (psel_spi),  .prdata_spi (prdata_spi),  .pready_spi (pready_spi),
    .psel_i2c (psel_i2c),  .prdata_i2c (prdata_i2c),  .pready_i2c (pready_i2c)
);

integer errors;

// ---------- 访问任务：选中一个地址，核对psel路由+回收值 ----------
task visit;
    input [11:0] a;
    input [31:0] exp_data;      // 期望回收的数据
    input        exp_u, exp_s, exp_i;  // 期望哪路psel亮
    begin
        paddr = a;
        psel  = 1;
        #1;                     // 纯组合：等传播
        if (psel_uart !== exp_u || psel_spi !== exp_s || psel_i2c !== exp_i) begin
            errors = errors + 1;
            $display("FAIL route  addr=%03h psel u/s/i=%b%b%b expect %b%b%b",
                     a, psel_uart, psel_spi, psel_i2c, exp_u, exp_s, exp_i);
        end
        if (prdata !== exp_data) begin
            errors = errors + 1;
            $display("FAIL prdata addr=%03h got=%08h expect=%08h",
                     a, prdata, exp_data);
        end
        psel = 0;
        #1;
    end
endtask

integer i;
reg [11:0] a12;

initial begin
    errors = 0;
    cnt_uart = 0; cnt_spi = 0; cnt_i2c = 0;
    psel = 0; paddr = 0;
    prdata_uart = 32'h1111_1111; pready_uart = 1;
    prdata_spi  = 32'h2222_2222; pready_spi  = 1;
    prdata_i2c  = 32'h3333_3333; pready_i2c  = 1;
    $display("TB_APB_DECODER V1");
    #10;

    // 用例1：三家各访问一次，特征字各归各家
    visit(12'h004, 32'h1111_1111, 1, 0, 0);   // UART
    visit(12'h108, 32'h2222_2222, 0, 1, 0);   // SPI
    visit(12'h210, 32'h3333_3333, 0, 0, 1);   // I2C

    // 用例2：psel=0时，谁也不许亮
    paddr = 12'h100; psel = 0; #1;
    if (psel_uart || psel_spi || psel_i2c) begin
        errors = errors + 1;
        $display("FAIL psel leak when psel=0");
    end

    // 用例3：空洞地址（0x300以上），返回0且不挂死
    visit(12'h500, 32'd0, 0, 0, 0);
    paddr = 12'hFFF; psel = 1; #1;
    if (prdata !== 32'd0 || pready !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL hole FFF prdata=%08h pready=%b", prdata, pready);
    end
    psel = 0; #1;

    // 用例4：段内低8位不影响选路--同段任意地址选同一家
    visit(12'h0FF, 32'h1111_1111, 1, 0, 0);
    visit(12'h1AB, 32'h2222_2222, 0, 1, 0);

    // 用例5：pready选路--SPI故意拉低，选中SPI时pready必须低，
    //        选中别家时pready不许被它影响
    pready_spi = 0;
    paddr = 12'h100; psel = 1; #1;
    if (pready !== 1'b0) begin
        errors = errors + 1;
        $display("FAIL pready mux: SPI low not seen");
    end
    paddr = 12'h000; #1;
    if (pready !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL pready mux: UART affected by SPI");
    end
    psel = 0; pready_spi = 1; #1;

    // 用例6：地址遍历--0x000~0xFFF全部扫一遍，
    //        每一拍恰好一家亮（或空洞全灭）
      for (i = 0; i < 4096; i = i + 1) begin
        a12 = i;
        paddr = a12; psel = 1; #1;
        if ((psel_uart + psel_spi + psel_i2c) > 1) begin
            errors = errors + 1;
            $display("FAIL multi-select addr=%03h", a12);
        end
        psel = 0; #1;             // ← 加这行：每次访问完整收拍
    end
    psel = 0; #1;

    // 互斥对账：4096次遍历中，UART段256次、SPI段256次、I2C段256次
    // （用例1/4/5各贡献了几次，按总数核）
    if (cnt_uart != 259 || cnt_spi != 259 || cnt_i2c != 257) begin
        errors = errors + 1;
        $display("FAIL psel count u=%0d s=%0d i=%0d expect 260/259/257",
                 cnt_uart, cnt_spi, cnt_i2c);
    end

    if (errors == 0) $display("ALL PASSED apb_decoder (6 groups)");
    else             $display("%0d FAILED", errors);
    $finish;
end

endmodule

