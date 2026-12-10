`timescale 1ns / 1ps

module tb_i2c_regs;

reg clk;
reg rst_n;
reg psel;
reg penable;
reg pwrite;
reg [7:0]  paddr;
reg [31:0] pwdata;
wire [31:0] prdata;
wire pready;

wire        start;
wire        rw;
wire [6:0]  addr;
wire [7:0]  tx_data;
wire [31:0] div_value;

reg        busy_m;
reg        done_m;
reg        ack_m;
reg [7:0]  rxd_m;
reg [7:0]  resp_data;
reg        resp_err;
integer    cnt;

integer errors;
integer start_cnt;
integer done_cnt;
reg [7:0] txd_cap;
reg [6:0] addr_cap;
reg       rw_cap;
reg [31:0] rd;
integer g;

i2c_regs #(.DEFAULT_DIV(500)) u_dut (
    .clk(clk), .rst_n(rst_n),
    .psel(psel), .penable(penable), .pwrite(pwrite),
    .paddr(paddr), .pwdata(pwdata),
    .prdata(prdata), .pready(pready),
    .start(start), .rw(rw), .addr(addr), .tx_data(tx_data),
    .busy(busy_m), .done(done_m),
    .ack_err_in(ack_m), .rx_data_in(rxd_m),
    .div_value(div_value)
);

always #5 clk = ~clk;

// ---------- tb假扮i2c核心：start后忙11拍，然后done交货 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        busy_m <= 0; done_m <= 0; ack_m <= 0; rxd_m <= 0; cnt <= 0;
    end
    else begin
        done_m <= 0;
        if (start == 1 && busy_m == 0) begin
            busy_m <= 1; cnt <= 10;
        end
        else if (busy_m == 1) begin
            if (cnt == 0) begin
                busy_m <= 0; done_m <= 1;
                rxd_m  <= resp_data; ack_m <= resp_err;
            end
            else cnt <= cnt - 1;
        end
    end
end

// ---------- 监视：start脉冲计数+锁存当时输出 ----------
always @(posedge clk) begin
    if (rst_n == 1 && start == 1) begin
        start_cnt <= start_cnt + 1;
        txd_cap   <= tx_data;
        addr_cap  <= addr;
        rw_cap    <= rw;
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
    integer prev;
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
    resp_data=8'h3C; resp_err=0;
    $display("TB_I2C_REGS V1");
    #25; @(negedge clk); rst_n=1; #100;

    // 1 复位值
    apb_read(8'h04, rd); check(rd, 0,     "reset STATUS");
    apb_read(8'h14, rd); check(rd, 32'd500, "reset DIV");

    // 2 CTRL写读回：addr=0x48 rw=1 -> 0x91
    apb_write(8'h08, 32'h91);
    apb_read(8'h08, rd);  check(rd, 32'h91, "CTRL readback");

    // 3 写TXDATA触发：start恰一拍，rw/addr/tx_data与CTRL一致
    start_cnt = 0;
    apb_write(8'h0C, 32'hA5);
    repeat (3) @(negedge clk);
    if (start_cnt != 1) begin
        errors = errors + 1;
        $display("FAIL start pulses %0d expect 1", start_cnt);
    end
    if (txd_cap !== 8'hA5 || addr_cap !== 7'h48 || rw_cap !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL trigger ctx tx=%02h addr=%02h rw=%0d",
                 txd_cap, addr_cap, rw_cap);
    end

    // 4 busy中写TXDATA：不触发+ovf置位；done后STATUS=rx_valid+ovf
    apb_write(8'h0C, 32'h55);              // busy窗口内
    repeat (2) @(negedge clk);
    if (start_cnt != 1) begin
        errors = errors + 1;
        $display("FAIL busy write triggered start");
    end
    wait_done;                             // 帧结束
    apb_read(8'h04, rd);                   // bit3 ovf=1, bit1 rxv=1
    check(rd, 32'hA, "STATUS after done+ovf");
    apb_read(8'h04, rd);                   // 读清延后一拍已生效
    check(rd, 32'h2, "STATUS 2nd read (ovf cleared)");
    apb_read(8'h10, rd);                   // RXDATA=0x3C，读清rx_valid
    check(rd, 32'h3C, "RXDATA");
    apb_read(8'h04, rd);
    check(rd, 32'h0, "STATUS after rx read");

    // 5 ack_err路径：核心报NACK
    resp_err = 1;
    apb_write(8'h0C, 32'h11);
    wait_done;
        apb_read(8'h04, rd);                   // bit2 ackerr=1, bit1 rxv=1
    check(rd, 32'h6, "STATUS ack_err");
    apb_read(8'h04, rd);                   // ack_err清，rx_valid保留
    check(rd, 32'h2, "STATUS ack cleared, rxv stays");
    apb_read(8'h10, rd);                   // 读RXDATA清rx_valid
    apb_read(8'h04, rd);
    check(rd, 32'h0, "STATUS after rx read");
    resp_err = 0;


    // 6 DIV写读回
    apb_write(8'h14, 32'd250);
    apb_read(8'h14, rd); check(rd, 32'd250, "DIV readback");
    if (div_value !== 32'd250) begin
        errors = errors + 1;
        $display("FAIL div_value output");
    end
    apb_write(8'h14, 32'd500);

   // 7 非法地址
    apb_read(8'h1C, rd);  check(rd, 0, "undef read");
    start_cnt = 0;                          // 清基准：此前已有合法触发
    apb_write(8'h1C, 32'hDEADBEEF);
    apb_read(8'h14, rd);  check(rd, 32'd500, "undef write side-effect");
    repeat (2) @(negedge clk);
    if (start_cnt != 0) begin               // 非法地址不应触发任何start
        errors = errors + 1;
        $display("FAIL undef write triggered start");
    end

    // 总账：2次done（用例3/4一帧，用例5一帧）
    if (done_cnt != 2) begin
        errors = errors + 1;
        $display("FAIL done count %0d expect 2", done_cnt);
    end

    if (errors == 0) $display("ALL PASSED (7 groups)");
    else             $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #500000;
    $display("TIMEOUT");
    $finish;
end

endmodule