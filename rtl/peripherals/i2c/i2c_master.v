`timescale 1ns / 1ps

module i2c_master #(
    parameter DIV = 500              // SCL半周期=DIV个clk，偶数且>=8
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,         // 一拍脉冲，busy时忽略
    input  wire       rw,            // 0=写 1=读
    input  wire [6:0] addr,
    input  wire [7:0] tx_data,
    output reg  [7:0] rx_data,
    output reg        done,          // 一拍脉冲
    output reg        ack_err,       // 与done同拍：NACK或拉伸超时
    output wire       busy,
    output reg        scl_oe,
    output reg        sda_oe,
    input  wire       scl_in,
    input  wire       sda_in
);

localparam QP = DIV/2 - 1;           // 四分之一相位计数终值

// ---------- 输入两级同步 ----------
reg scl_1, scl_2, sda_1, sda_2;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        scl_1 <= 1'b1; scl_2 <= 1'b1;
        sda_1 <= 1'b1; sda_2 <= 1'b1;
    end
    else begin
        scl_1 <= scl_in; scl_2 <= scl_1;
        sda_1 <= sda_in; sda_2 <= sda_1;
    end
end

// ---------- 状态定义（连续编号）----------
localparam S_IDLE = 4'd0,
           S_ST_A = 4'd1,   // SCL高，SDA拉低=START
           S_ST_B = 4'd2,   // START保持，结束点火引擎
           S_ADDR = 4'd3,   // 地址字节 9时钟
           S_DATA = 4'd4,   // 数据字节 9时钟
           S_SP_A = 4'd5,   // SCL拉低，SDA延迟拉低（STOP准备）
           S_SP_B = 4'd6,   // 释放SCL，等线确认变高
           S_SP_C = 4'd7,   // SCL高保持，SDA仍压0
           S_SP_D = 4'd8;   // SDA释放=STOP，保持后发done

reg [3:0] state;

localparam B_IDLE = 2'd0,
           B_RUN  = 2'd1,
           B_WAIT = 2'd2;

reg [1:0]  bstate;
reg [1:0]  quarter;
reg [15:0] qcnt;
reg [15:0] stretch_cnt;
reg [3:0]  bitcnt;

wire bit_done = (bstate == B_RUN) && (quarter == 2'd3) && (qcnt == QP);
wire stretch_timeout = (stretch_cnt == DIV*100);

// ---------- 字节上下文 ----------
reg       rw_r;
reg [7:0] shift_out;
reg [7:0] shift_in;
reg       is_ack;
reg       nack_seen;

assign busy = (state != S_IDLE);

// sda_bit语义：本时钟SDA"该有的电平"，1=松手(线为高)，0=拉低
//        sda_bit直接就是电平，输出块统一用 ~sda_bit 得到oe
wire receiving = rw_r && (state == S_DATA);
wire sda_bit   = is_ack    ? 1'b1 :        // ACK位：主机松手
                 receiving ? 1'b1 :        // 读数据：主机松手
                 shift_out[7];             // 发送：MSB电平

// ---------- 位引擎 + 序列器 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state       <= S_IDLE;
        bstate      <= B_IDLE;
        quarter     <= 2'd0;
        qcnt        <= 16'd0;
        stretch_cnt <= 16'd0;
        bitcnt      <= 4'd0;
        rx_data     <= 8'd0;
        done        <= 1'b0;
        ack_err     <= 1'b0;
        rw_r        <= 1'b0;
        shift_out   <= 8'd0;
        shift_in    <= 8'd0;
        is_ack      <= 1'b0;
        nack_seen   <= 1'b0;
    end
    else begin
        done    <= 1'b0;
        ack_err <= 1'b0;

        //================ 位引擎 ================
        case (bstate)
        B_IDLE: ;   // 停机等序列器点火

        B_RUN: begin
            if (qcnt == QP) begin
                qcnt    <= 16'd0;
                quarter <= quarter + 2'd1;
                if (quarter == 2'd1) begin
                    // 进入Q2前先释放SCL，转B_WAIT等线真变高（拉伸）
                    bstate      <= B_WAIT;
                    stretch_cnt <= 16'd0;
                    quarter     <= 2'd2;
                end
                else if (quarter == 2'd2) begin
                    // Q2结束=SCL高电平中点，采样
                    shift_in <= {shift_in[6:0], sda_2};
                end
                else if (quarter == 2'd3) begin
                    bstate <= B_IDLE;       // 本SCL周期完，bit_done同拍为高
                end
                // quarter 0->1：SDA在低电平中点换新位（输出块实现）
            end
            else
                qcnt <= qcnt + 16'd1;
        end

        B_WAIT: begin
            if (scl_2) begin
                bstate <= B_RUN;
                qcnt   <= 16'd0;
            end
else if (stretch_timeout) begin
                bstate    <= B_IDLE;
                nack_seen <= 1'b1;
                state     <= S_SP_A;
                qcnt      <= 16'd0;
            end
            else
                stretch_cnt <= stretch_cnt + 16'd1;
        end
        endcase

        //================ 事务序列器 ================
        case (state)
        S_IDLE: begin
            if (start) begin
                rw_r      <= rw;
                shift_out <= {addr, rw};
                nack_seen <= 1'b0;
                bitcnt    <= 4'd0;
                is_ack    <= 1'b0;
                state     <= S_ST_A;
                qcnt      <= 16'd0;
            end
        end

        S_ST_A: begin
            if (qcnt == QP) begin
                qcnt  <= 16'd0;
                state <= S_ST_B;
            end
            else qcnt <= qcnt + 16'd1;
        end

        S_ST_B: begin
            if (qcnt == QP) begin
                qcnt    <= 16'd0;
                bstate  <= B_RUN;         // 点火1：地址字节第1时钟
                quarter <= 2'd0;
                state   <= S_ADDR;
            end
            else qcnt <= qcnt + 16'd1;
        end

        S_ADDR, S_DATA: begin
            if (bit_done) begin
                if (bitcnt == 4'd8) begin
                    if (state == S_ADDR) begin
                        if (shift_in[0])
                        nack_seen <= 1'b1;
                        if (shift_in[0]) begin
                            state <= S_SP_A;      // 地址NACK：直接STOP
                            qcnt  <= 16'd0;
                        end
                        else begin
                            shift_out <= tx_data; // 读事务装了不用，无害
                            bitcnt    <= 4'd0;
                            is_ack    <= 1'b0;
                            bstate    <= B_RUN;   // 点火2：数据字节
                            quarter   <= 2'd0;
                            qcnt      <= 16'd0;
                            state     <= S_DATA;
                        end
                    end
                    else begin
                        // 数据字节结束。读数据已在第8时钟交付（FIX4），
                        // 此处只停机走STOP
                        if(!rw_r && shift_in[0])
                        nack_seen<=1'b1;
                        bstate <= B_IDLE;
                        state  <= S_SP_A;
                        qcnt   <= 16'd0;
                    end
                end
                else begin
                    // [FIX4] 第8时钟刚结束(bitcnt==7)时shift_in恰好是
                    // 8个数据位；等到第9时钟结束再取，shift_in[0]已被
                    // ACK采样值顶掉、数据错一位。读事务在此交付
                    if (receiving && bitcnt == 4'd7)
                        rx_data <= shift_in;

                    bitcnt <= bitcnt + 4'd1;
                    is_ack <= (bitcnt == 4'd7);
                    if (!receiving)
                        shift_out <= {shift_out[6:0], 1'b0};
                    bstate  <= B_RUN;             // 点火3：下一时钟
                    quarter <= 2'd0;
                    qcnt    <= 16'd0;
                end
            end
        end

        S_SP_A: begin
            // SCL先拉低，SDA延迟2拍再拉低（输出块实现FIX3）
            if (qcnt == QP) begin
                qcnt  <= 16'd0;
                state <= S_SP_B;
            end
            else qcnt <= qcnt + 16'd1;
        end

        S_SP_B: begin
if (scl_2) begin
                qcnt  <= 16'd0;
                state <= S_SP_C;
            end
            else if (qcnt == DIV*100) begin
                qcnt  <= 16'd0;
                state <= S_SP_D;      // 强行收尾，防总线卡死
            end
            else
                qcnt <= qcnt + 16'd1;
        end

        S_SP_C: begin
            if (qcnt == QP) begin
                qcnt  <= 16'd0;
                state <= S_SP_D;
            end
            else qcnt <= qcnt + 16'd1;
        end

        S_SP_D: begin
            if (qcnt == QP) begin
                done    <= 1'b1;
                ack_err <= nack_seen;
                state   <= S_IDLE;
            end
            else qcnt <= qcnt + 16'd1;
        end

        default: state <= S_IDLE;
        endcase
    end
end

// ---------- 统一引脚输出：唯一驱动源 ----------
reg scl_oe_nxt, sda_oe_nxt;
reg sda_hold;               // Q0期间保持的上一位oe值（1=拉低）

always @(*) begin
    scl_oe_nxt = 1'b0;
    sda_oe_nxt = 1'b0;
    case (state)
    S_IDLE: begin
        scl_oe_nxt = 1'b0; sda_oe_nxt = 1'b0;
    end
    S_ST_A, S_ST_B: begin               // START：SCL高，SDA低
        scl_oe_nxt = 1'b0; sda_oe_nxt = 1'b1;
    end
    S_ADDR, S_DATA: begin
        scl_oe_nxt = (bstate == B_RUN) && (quarter < 2'd2);
        if (bstate == B_RUN && quarter >= 2'd1)
            sda_oe_nxt = ~sda_bit;      // Q1起驱动新位
        else if (bstate == B_WAIT)
            sda_oe_nxt = ~sda_bit;
        else
            sda_oe_nxt = sda_hold;      // Q0保持上一位
    end
    S_SP_A: begin
        // [FIX3] SCL立刻拉低，SDA等2拍再拉--保证SDA下降沿
        // 落在SCL已确定的低电平期间，读事务（NACK后SDA为高）
        // 不会在SCL还高时产生SDA下降沿（假START）
        scl_oe_nxt = 1'b1;
        sda_oe_nxt = (qcnt >= 16'd2);
    end
    S_SP_B, S_SP_C: begin
        scl_oe_nxt = 1'b0; sda_oe_nxt = 1'b1;
    end
    S_SP_D: begin                       // SDA释放=STOP
        scl_oe_nxt = 1'b0; sda_oe_nxt = 1'b0;
    end
    default: begin
        scl_oe_nxt = 1'b0; sda_oe_nxt = 1'b0;
    end
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        scl_oe   <= 1'b0;
        sda_oe   <= 1'b0;
        sda_hold <= 1'b1;               
 end
    else begin
        scl_oe <= scl_oe_nxt;
        sda_oe <= sda_oe_nxt;
        // [FIX2] START期间SDA被压在低，hold也强制为拉低--
        // 这样第一个数据位的Q0保持住低电平，不会在SCL还没
        // 降下去时SDA提前升起（假STOP）
        if (state == S_ST_A || state == S_ST_B)
            sda_hold <= 1'b1;
        else if (bstate == B_RUN && quarter == 2'd1 && qcnt == 16'd0)
            sda_hold <= ~sda_bit;       // 换数据那拍记下新oe
    end
end

endmodule

