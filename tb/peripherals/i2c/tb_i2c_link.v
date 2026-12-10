`timescale 1ns / 1ps

module tb_i2c_link;

parameter DIV_TB = 8;    // 仿真用小分频加速；物理行为与DIV=500一致

reg clk;
reg rst_n;

// 主机用户侧
reg        m_start;
reg        m_rw;
reg  [6:0] m_addr;
reg  [7:0] m_tx;
wire [7:0] m_rx;
wire       m_done;
wire       m_ackerr;
wire       m_busy;
wire       m_scl_oe;
wire       m_sda_oe;

// 从机用户侧
reg  [7:0] s_tx;
wire [7:0] s_rx;
wire       s_valid;
wire       s_active;
wire       s_sda_oe;
wire       s_scl_oe;

// ---------- 开漏总线模型：线与 + 上拉 ----------
// 任何一方oe=1，线为0；全断开，上拉拉高
reg stretch_hold;              // tb注入的拉伸：模拟第三方按住SCL
wire scl_line = (m_scl_oe || s_scl_oe || stretch_hold) ? 1'b0 : 1'bz;
wire sda_line = (m_sda_oe || s_sda_oe)                 ? 1'b0 : 1'bz;
pullup(scl_line);
pullup(sda_line);

always #5 clk = ~clk;

i2c_master #(.DIV(DIV_TB)) u_m (
    .clk(clk), .rst_n(rst_n),
    .start(m_start), .rw(m_rw), .addr(m_addr), .tx_data(m_tx),
    .rx_data(m_rx), .done(m_done), .ack_err(m_ackerr), .busy(m_busy),
    .scl_oe(m_scl_oe), .sda_oe(m_sda_oe),
    .scl_in(scl_line), .sda_in(sda_line)
);

i2c_slave #(.SLAVE_ADDR(7'h48)) u_s (
    .clk(clk), .rst_n(rst_n),
    .scl_in(scl_line), .sda_in(sda_line),
    .sda_oe(s_sda_oe), .scl_oe(s_scl_oe),
    .tx_data(s_tx), .rx_data(s_rx), .rx_valid(s_valid),
    .active(s_active), .busy()
);

// ---------- 双侧监视：计数+末值 ----------
integer errors;
integer m_frames;
integer s_frames;
reg [7:0] m_last_rx;
reg       m_last_ackerr;
reg [7:0] s_last;

always @(posedge clk) begin
    if (rst_n == 1 && m_done == 1) begin
        m_last_rx     <= m_rx;
        m_last_ackerr <= m_ackerr;
        m_frames      <= m_frames + 1;
    end
    if (rst_n == 1 && s_valid == 1) begin
        s_last   <= s_rx;
        s_frames <= s_frames + 1;
    end
end

// ---------- START/STOP时序检查器 ----------
// 规则：SCL高期间SDA不允许变化，唯一的例外就是START和STOP本身。
// 所以一次正常事务里，"SCL高时SDA动"应恰好发生2次（一起一止）。
// 多一次就是FIX2/FIX3那类假起止，少一次说明STOP没发出来。
reg     checking;
integer sda_toggles;
always @(sda_line) begin
    if (checking == 1 && scl_line === 1'b1)
        sda_toggles = sda_toggles + 1;
end

integer g;
integer i;
integer pm;
integer ps;
reg [7:0] i8;

// ---------- 一次事务：rw=0写 rw=1读，exp_err=期望的ack_err ----------
task i2c_run;
    input        rw;
    input [6:0]  addr;
    input [7:0]  wdata;
    input        exp_err;
    begin
        g = 0;
        while (m_busy == 1 && g < 5000) begin
            @(posedge clk); g = g + 1;
        end
        @(negedge clk);
        pm = m_frames;
        ps = s_frames;
        m_rw = rw;
        m_addr = addr;
        m_tx = wdata;
        m_start = 1;
        @(negedge clk);
        m_start = 0;

        // 检查器开窗：一帧应恰好2次"SCL高SDA动"
        checking = 1;
        sda_toggles = 0;

        g = 0;
        while (m_frames == pm && g < 5000) begin
            @(posedge clk); g = g + 1;
        end
        checking = 0;
        #1;
        if (m_frames == pm) begin
            errors = errors + 1;
            $display("FAIL i2c timeout addr=%02h rw=%0d", addr, rw);
        end
        else begin
            if (m_last_ackerr !== exp_err) begin
                errors = errors + 1;
                $display("FAIL ack_err=%0d expect %0d addr=%02h",
                         m_last_ackerr, exp_err, addr);
            end
            if (sda_toggles != 2) begin
                errors = errors + 1;
                $display("FAIL sda toggles %0d expect 2 (addr=%02h rw=%0d)",
                         sda_toggles, addr, rw);
            end
        end
    end
endtask

initial begin
    clk = 0;
    rst_n = 0;
    m_start = 0;
    m_rw = 0;
    m_addr = 0;
    m_tx = 0;
    s_tx = 0;
    stretch_hold = 0;
    errors = 0;
    m_frames = 0;
    s_frames = 0;
    checking = 0;
    sda_toggles = 0;
end

initial begin
    $display("TB_I2C_LINK V1");
    #25;
    @(negedge clk);
    rst_n = 1;
    #100;

    // 空闲：两根线都应为高
    if (scl_line !== 1'b1 || sda_line !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL bus not idle high");
    end

    // 用例1：写一字节，从机收对
    i2c_run(0, 7'h48, 8'hA5, 0);
    repeat (8) @(posedge clk); #1;
    if (s_frames != 1 || s_last !== 8'hA5) begin
        errors = errors + 1;
        $display("FAIL slave got %02h expect a5", s_last);
    end

    // 用例2：读一字节，主机收对
    s_tx = 8'h3C;
    i2c_run(1, 7'h48, 8'h00, 0);
    if (m_last_rx !== 8'h3C) begin
        errors = errors + 1;
        $display("FAIL master got %02h expect 3c", m_last_rx);
    end
 i2c_run(0, 7'h10, 8'h55, 1);
    repeat (8) @(posedge clk); #1;
    if (s_frames != 1) begin
        errors = errors + 1;
        $display("FAIL wrong addr produced slave valid");
    end

    // 用例4：时钟拉伸--事务中途按住SCL五十拍，主机必须等待且结果正确
    fork
        i2c_run(0, 7'h48, 8'h5A, 0);
        begin
            #2000;
            stretch_hold = 1;
            #500;
            stretch_hold = 0;
        end
    join
    repeat (8) @(posedge clk); #1;
    if (s_last !== 8'h5A) begin
        errors = errors + 1;
        $display("FAIL stretch frame slave got %02h", s_last);
    end

    // 用例5：写256穷举，从机逐字核对
    for (i = 0; i < 256; i = i + 1) begin
        i8 = i;
        i2c_run(0, 7'h48, i8, 0);
        repeat (4) @(posedge clk); #1;
        if (s_last !== i8) begin
            errors = errors + 1;
            $display("FAIL write sweep slave got %02h expect %02h", s_last, i8);
        end
    end

    // 用例6：读256穷举，从机预装反码，主机逐字核对
    for (i = 0; i < 256; i = i + 1) begin
        i8 = i;
        s_tx = ~i8;
        i2c_run(1, 7'h48, 8'h00, 0);
        if (m_last_rx !== ~i8) begin
            errors = errors + 1;
            $display("FAIL read sweep master got %02h expect %02h",
                     m_last_rx, ~i8);
        end
    end

    // 总账：写1+256 读1+256 共514帧成功；用例3 NACK帧也算done
    if (m_frames != 516) begin
        errors = errors + 1;
        $display("FAIL master frames %0d expect 516", m_frames);
    end
    if (s_frames != 258) begin
        errors = errors + 1;
        $display("FAIL slave frames %0d expect 258", s_frames);
    end

    if (errors == 0) begin
        $display("ALL PASSED i2c 514 frames + nack + stretch");
    end
    else begin
        $display("%0d FAILED", errors);
        end
    $finish;
end

initial begin
    #20000000;
    $display("TIMEOUT");
    $finish;
end

endmodule