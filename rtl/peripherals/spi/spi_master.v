`timescale 1ns / 1ps

module spi_master #(
    parameter WIDTH = 8,
    parameter DIV   = 4        
)(
    input  wire             clk,
    input  wire             rst_n,
    input  wire             start,     
    input  wire [WIDTH-1:0] tx_data,
    output reg  [WIDTH-1:0] rx_data,
    output reg              done,     
    output wire             busy,
    // SPI 四线
    output reg              sclk,
    output reg              cs_n,
    output wire             mosi,
    input  wire             miso
);


localparam S_IDLE  = 2'd0,
           S_LEAD  = 2'd1,  
           S_WORK  = 2'd2,   
           S_TRAIL = 2'd3;  

reg [1:0] state;


reg [$clog2(DIV)-1:0]   div_cnt;   
reg [$clog2(WIDTH):0]   bit_cnt;    


reg [WIDTH-1:0] tx_shift;
reg [WIDTH-1:0] rx_shift;

assign mosi = tx_shift[WIDTH-1];    
assign busy = (state != S_IDLE);


wire tick = (div_cnt == DIV-1);

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state    <= S_IDLE;
        sclk     <= 1'b0;           
        cs_n     <= 1'b1;
        done     <= 1'b0;
        rx_data  <= {WIDTH{1'b0}};
        tx_shift <= {WIDTH{1'b0}};
        rx_shift <= {WIDTH{1'b0}};
        div_cnt  <= 0;
        bit_cnt  <= 0;
    end
    else begin
        done <= 1'b0;              

        case (state)
       
        S_IDLE: begin
            sclk    <= 1'b0;
            cs_n    <= 1'b1;
            div_cnt <= 0;
            bit_cnt <= 0;
            if (start) begin
                tx_shift <= tx_data;    
                cs_n     <= 1'b0;
                state    <= S_LEAD;
            end
        end

        
        S_LEAD: begin
            if (tick) begin
                div_cnt <= 0;
                state   <= S_WORK;      
            end
            else
                div_cnt <= div_cnt + 1'b1;
        end

       
        S_WORK: begin
            if (tick) begin
                div_cnt <= 0;
                sclk    <= ~sclk;
                if (!sclk) begin       
                    rx_shift <= {rx_shift[WIDTH-2:0], miso};
                    bit_cnt  <= bit_cnt + 1'b1;
                    if (bit_cnt == WIDTH-1) begin
                        done    <= 1'b1;           
                        rx_data <= {rx_shift[WIDTH-2:0], miso};
                        state   <= S_TRAIL;
                    end
                end
                else begin              
                    tx_shift <= {tx_shift[WIDTH-2:0], 1'b0};
                end
            end
            else
                div_cnt <= div_cnt + 1'b1;
        end

        // ---------------- 尾部间隔：最后沿后再等DIV拍 ----------------
        S_TRAIL: begin
            if (tick) begin
                div_cnt <= 0;
                sclk    <= 1'b0;        // 末沿是上升沿，sclk此时为1，收回0
                cs_n    <= 1'b1;
                state   <= S_IDLE;
            end
            else
                div_cnt <= div_cnt + 1'b1;
        end
        endcase
    end
end

endmodule
