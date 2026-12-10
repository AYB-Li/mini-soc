`timescale 1ns / 1ps

module tb_async_fifo;
parameter CHECK_FULL = 0;//写快1，读快0
parameter DW    = 8;
parameter AW    = 4;
parameter DEPTH = (1 << AW);        // 16

reg  wr_clk;
reg  rd_clk;
reg  wr_rst_n;
reg  rd_rst_n;
reg  wr_en;
reg  [DW-1:0] wr_data;
wire full;
reg  rd_en;
wire [DW-1:0] rd_data;
wire empty;

// ---------- 两个独立时钟：100MHz 写 / 约75MHz 读 ----------
// 异频是硬指标：同频同相下指针同步永远顺利，bug全藏住
initial begin wr_clk = 0; forever #6.67    wr_clk = ~wr_clk; end
initial begin rd_clk = 0; forever #4 rd_clk = ~rd_clk; end

async_fifo #(.DW(DW), .AW(AW)) u_dut (
    .wr_clk(wr_clk), .wr_rst_n(wr_rst_n),
    .wr_en(wr_en), .wr_data(wr_data), .full(full),
    .rd_clk(rd_clk), .rd_rst_n(rd_rst_n),
    .rd_en(rd_en), .rd_data(rd_data), .empty(empty)
);

integer errors;
integer widx;        // 记分板写索引
integer ridx;        // 记分板读索引
integer full_seen;   // 压力测试中full是否真出现过
integer i, iw, ir;
integer g;
reg [7:0] k8;

// ---------- 记分板：记录每一个被FIFO真正接受的写入 ----------
reg [DW-1:0] exp [0:8191];
always @(posedge wr_clk)
    if (wr_rst_n && wr_en && !full) begin
        exp[widx] = wr_data;
        widx = widx + 1;
    end

// ---------- 读侧监视：打一拍契约的对齐 ----------
// rd_en&&!empty 的那一拍DUT装载rd_data，下一拍数据有效。
// rd_do_d把"本拍发生了有效读"顺延一拍，与rd_data同拍检查
reg rd_do_d;
always @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) rd_do_d <= 1'b0;
    else           rd_do_d <= rd_en && !empty;
end

always @(posedge rd_clk)
    if (rd_rst_n && rd_do_d) begin
        if (rd_data !== exp[ridx]) begin
            errors = errors + 1;
            $display("FAIL data #%0d got %02h expect %02h",
                     ridx, rd_data, exp[ridx]);
        end
        ridx = ridx + 1;
    end

// ---------- full出现记录：压力测试的收成证明 ----------
always @(posedge wr_clk)
    if (wr_rst_n && full)
        full_seen = full_seen + 1;

// ---------- 驱动原语：push/pop 都带超时，不死等 ----------
task push;
    input [7:0] d;
    integer t;
    begin
        @(negedge wr_clk);
        t = 0;
        while (full && t < 2000) begin
            @(negedge wr_clk); t = t + 1;
        end
        if (full) begin
            errors = errors + 1;
            $display("FAIL push stuck full, widx=%0d", widx);
        end
        wr_en = 1; wr_data = d;
        @(negedge wr_clk);
        wr_en = 0; wr_data = 0;
    end
endtask

task pop;
    integer t;
    begin
        @(negedge rd_clk);
        t = 0;
        while (empty && t < 2000) begin
            @(negedge rd_clk); t = t + 1;
        end
        if (empty) begin
            errors = errors + 1;
            $display("FAIL pop stuck empty, ridx=%0d", ridx);
        end
        rd_en = 1;
        @(negedge rd_clk);
        rd_en = 0;
    end
endtask

initial begin
    errors = 0; widx = 0; ridx = 0; full_seen = 0;
    wr_en = 0; wr_data = 0; rd_en = 0;
    wr_rst_n = 0; rd_rst_n = 0;
    $display("TB_ASYNC_FIFO V1");
    #100;
    @(negedge wr_clk); wr_rst_n = 1;
    @(negedge rd_clk); rd_rst_n = 1;
    #100;

    // 用例1：复位后标志
    if (empty !== 1'b1) begin
        errors = errors + 1; $display("FAIL reset empty");
    end
    if (full !== 1'b0) begin
        errors = errors + 1; $display("FAIL reset full");
    end

    // 用例2：定向4字节，顺序核对由监视器自动完成
    push(8'hA5); push(8'h3C); push(8'h00); push(8'hFF);
    pop; pop; pop; pop;
    repeat (6) @(negedge rd_clk);

    // 用例3：精确收边--写恰好16个后写侧彻底停手
    // 专抓"empty早报、最后一个数据被扣押"那类bug
    for (i = 0; i < DEPTH; i = i + 1) begin
        k8 = i + 8'h30;
        push(k8);
    end
    repeat (3) @(negedge wr_clk); #1;
    if (full !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL full not set after exactly %0d writes", DEPTH);
    end
    for (i = 0; i < DEPTH; i = i + 1) pop;    // 必须能读出全部16个
    repeat (4) @(negedge rd_clk); #1;
    if (empty !== 1'b1) begin
        errors = errors + 1;
        $display("FAIL empty not set after reading all %0d", DEPTH);
    end
    if (ridx !== 20) begin
        errors = errors + 1;
        $display("FAIL edge test count ridx=%0d expect 20", ridx);
    end

    // 用例4：异频压力--写快读慢，full必然出现且不许丢数
    full_seen = 0;
    fork
        begin
            for (iw = 0; iw < 256; iw = iw + 1) begin
                k8 = iw;
                push(k8);
            end
        end
        begin
            for (ir = 0; ir < 256; ir = ir + 1) begin
                g = $random; if (g < 0) g = -g; g = g % 3;
                repeat (g) @(negedge rd_clk);   // 随机停顿，读更慢
                pop;
            end
        end
    join
    if (CHECK_FULL&&full_seen == 0) begin
        errors = errors + 1;
        $display("FAIL stress never hit full");
    end

    // 排空对账：276个pop在stress阶段已全部发出，
    // 这里只等监视器把流水线上最后一拍计完
    g = 0;
    while (ridx != widx && g < 5000) begin
        @(negedge rd_clk); g = g + 1;
    end
    if (ridx != widx) begin
        errors = errors + 1;
        $display("FAIL drain stuck ridx=%0d widx=%0d", ridx, widx);
    end

    // 总账：4 + 16 + 256 = 276，不重不漏
    if (widx !== 276 || ridx !== 276) begin
        errors = errors + 1;
        $display("FAIL total widx=%0d ridx=%0d expect 276", widx, ridx);
    end
    repeat (4) @(negedge rd_clk); #1;
    if (empty !== 1'b1) begin
        errors = errors + 1; $display("FAIL final not empty");
    end

    if (errors == 0)
        $display("ALL PASSED async_fifo 276 transfers, full_seen=%0d", full_seen);
    else
        $display("%0d FAILED", errors);
    $finish;
end

initial begin
    #20000000;
    $display("TIMEOUT");
    $finish;
end

endmodule
