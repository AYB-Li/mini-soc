`timescale 1ns / 1ps

module i2c_slave #(
    parameter SLAVE_ADDR = 7'h48
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       scl_in,
    input  wire       sda_in,
    output reg        sda_oe,
    output wire       scl_oe,
    input  wire [7:0] tx_data,
    output reg  [7:0] rx_data,
    output reg        rx_valid,
    output reg        active,
    output wire       busy
);

assign scl_oe = 1'b0;                // v1不拉伸

// ---------- 双线两级同步 ----------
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

// ---------- 第三级：沿检测基准 ----------
reg scl_3, sda_3;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        scl_3 <= 1'b1; sda_3 <= 1'b1;
    end
    else begin
        scl_3 <= scl_2; sda_3 <= sda_2;
    end
end

wire scl_rise = (scl_2 == 1'b1) && (scl_3 == 1'b0);
wire scl_fall = (scl_2 == 1'b0) && (scl_3 == 1'b1);
wire sda_rise = (sda_2 == 1'b1) && (sda_3 == 1'b0);
wire sda_fall = (sda_2 == 1'b0) && (sda_3 == 1'b1);

// START/STOP：SCL高期间SDA的沿，最高优先级
wire start_det = sda_fall && (scl_2 == 1'b1);
wire stop_det  = sda_rise && (scl_2 == 1'b1);

assign busy = active;

// ---------- 状态 ----------
localparam S_IDLE     = 3'd0,
           S_ADDR     = 3'd1,
           S_ADDR_ACK = 3'd2,
           S_RX       = 3'd3,
           S_RX_ACK   = 3'd4,
           S_TX       = 3'd5,
           S_TX_ACK   = 3'd6;

reg [2:0] state;
reg [3:0] bit_cnt;
reg [7:0] shift;
reg [7:0] tx_shift;
reg       rw_r;
reg       tx_first;          

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state    <= S_IDLE;
        bit_cnt  <= 4'd0;
        shift    <= 8'd0;
        tx_shift <= 8'd0;
        rw_r     <= 1'b0;
        tx_first <= 1'b0;
        rx_data  <= 8'd0;
        rx_valid <= 1'b0;
        active   <= 1'b0;
        sda_oe   <= 1'b0;
    end
    else begin
        rx_valid <= 1'b0;

        //---- START/STOP 无条件打断 ----
        if (start_det) begin
            state    <= S_ADDR;
            bit_cnt  <= 4'd0;
            active   <= 1'b1;
            sda_oe   <= 1'b0;
            tx_first <= 1'b0;
        end
        else if (stop_det) begin
            state    <= S_IDLE;
            active   <= 1'b0;
            sda_oe   <= 1'b0;
            tx_first <= 1'b0;
        end
        else begin
            case (state)

            S_IDLE: begin
                sda_oe <= 1'b0;
            end

            //---- 收地址：每个SCL上升沿采一位 ----
            S_ADDR: begin
                if (scl_rise) begin
                    shift <= {shift[6:0], sda_2};
                    if (bit_cnt == 4'd7) begin
                        // 旧shift[6:0]=地址7位，sda_2=rw位
                        if (shift[6:0] == SLAVE_ADDR) begin
                            rw_r     <= sda_2;
                            tx_shift <= tx_data;   // 读则预装
                            state    <= S_ADDR_ACK;
                        end
                        else begin
                            state <= S_IDLE;       // 地址不匹配退出
                        end
                        bit_cnt <= 4'd0;
                    end
                    else
                        bit_cnt <= bit_cnt + 4'd1;
                end
            end

            //---- 地址ACK ----
            S_ADDR_ACK: begin
                if (scl_fall)
                    sda_oe <= 1'b1;                // ACK：拉低

                if (scl_fall && sda_oe) begin
                    // ACK结束的这个下降沿：分流
                    bit_cnt <= 4'd0;
                    if (rw_r) begin
                        // [FIX-A] 读事务：同一个低电平窗口立即
                        // 驱动数据第一位，不能等下一次scl_fall
                        state    <= S_TX;
                        tx_first <= 1'b0;
                        sda_oe   <= ~tx_shift[7];
                    end
                    else begin
                        state  <= S_RX;
                        sda_oe <= 1'b0;
                    end
                end
            end
            S_RX: begin
                if (scl_rise) begin
                    shift <= {shift[6:0], sda_2};
                    if (bit_cnt == 4'd7) begin
                        rx_data  <= {shift[6:0], sda_2};
                        rx_valid <= 1'b1;
                        state    <= S_RX_ACK;
                        bit_cnt  <= 4'd0;
                    end
                    else
                        bit_cnt <= bit_cnt + 4'd1;
                end
            end

            //---- 收完数据的ACK ----
            S_RX_ACK: begin
                if (scl_fall)
                    sda_oe <= 1'b1;
                if (scl_fall && sda_oe) begin
                    sda_oe <= 1'b0;
                    state  <= S_RX;
                end
            end

            //---- 发数据（主机读）----
            S_TX: begin
                // [FIX-B] 只在SCL低电平换数据；
                // scl_rise处只计数，不释放也不移位
                if (scl_fall) begin
                    if (tx_first) begin
                        // 多字节读：ACK后新字节最高位
                        sda_oe   <= ~tx_shift[7];
                        tx_first <= 1'b0;
                    end
                    else begin
                        // 当前位已被主机读完，换下一位
                        sda_oe   <= ~tx_shift[6];
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end
                end
                if (scl_rise) begin
                    if (bit_cnt == 4'd7) begin
                        // 第八位正被主机读：保持SDA不动，
                        // 只转状态；释放在S_TX_ACK的scl_fall做
                        state   <= S_TX_ACK;
                        bit_cnt <= 4'd0;
                    end
                    else begin
                        bit_cnt <= bit_cnt + 4'd1;
                    end
                end
            end

            //---- 等主机ACK/NACK ----
            S_TX_ACK: begin
                // 第八位高电平结束后的低电平窗口：释放SDA给主机
                if (scl_fall)
                    sda_oe <= 1'b0;

                if (scl_rise) begin
                    if (sda_2 == 1'b1) begin
                        // NACK：主机不要了，等STOP
                        sda_oe <= 1'b0;
                        state  <= S_IDLE;
                    end
                    else begin
                        // ACK：还要读，装新字节，首位等下一低电平
                        tx_shift <= tx_data;
                        tx_first <= 1'b1;
                        bit_cnt  <= 4'd0;
                        state    <= S_TX;
                    end
                end
            end

            default: state <= S_IDLE;
            endcase
        end
    end
end

endmodule
