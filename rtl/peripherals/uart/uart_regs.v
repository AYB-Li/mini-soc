`timescale 1ns / 1ps

module uart_regs #(
    parameter DEFAULT_DIV = 160
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [7:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output reg         tx_start,
    output reg  [7:0]  tx_data,
    input  wire        tx_busy,
    output reg         rd_en,
    input  wire [7:0]  fifo_rd_data,
    input  wire        fifo_empty,
    input  wire        frame_err,
    input  wire        rx_overflow,
    output wire [31:0] baud_value
);

assign pready = 1'b1;

wire access = psel && penable;
wire wr_hit = access && pwrite;
wire rd_hit = access && !pwrite;

reg [31:0] baud_reg;
reg err_flag;
reg ovf_flag;

assign baud_value = baud_reg;

// 让prdata在整个ACCESS期间稳定呈现旧值，主机采走后的下一拍才清零
reg rd_status_d1;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rd_status_d1 <= 1'b0;
    else        rd_status_d1 <= rd_hit && (paddr == 8'h04);
end

// ---------- 写逻辑 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        baud_reg <= DEFAULT_DIV;
        tx_start <= 1'b0;
        tx_data  <= 8'd0;
    end
    else begin
        tx_start <= 1'b0;
        if (wr_hit) begin
            case (paddr)
                8'h10: baud_reg <= pwdata;
                8'h08: begin
                    if (!tx_busy) begin
                        tx_data  <= pwdata[7:0];
                        tx_start <= 1'b1;
                    end
                end
                default: ;
            endcase
        end
    end
end

// ---------- 标志逻辑：置位优先，读清延后一拍 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        err_flag <= 1'b0;
        ovf_flag <= 1'b0;
    end
    else begin
        if (frame_err)
            err_flag <= 1'b1;

        if (rx_overflow || (wr_hit && paddr == 8'h08 && tx_busy))
            ovf_flag <= 1'b1;

        if (rd_status_d1) begin                        // 原来是 rd_hit && paddr==04
            if (!frame_err)
                err_flag <= 1'b0;
            if (!(rx_overflow || (wr_hit && paddr == 8'h08 && tx_busy)))
                ovf_flag <= 1'b0;
        end
    end
end

// ---------- FIFO读 ----------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        rd_en <= 1'b0;
    else begin
        rd_en <= 1'b0;
        if (rd_hit && paddr == 8'h0C && !fifo_empty)
            rd_en <= 1'b1;
    end
end

// ---------- 读镜子 ----------
assign prdata = (paddr == 8'h10) ? baud_reg :
                (paddr == 8'h0C) ? (fifo_empty ? 32'd0 : {24'd0, fifo_rd_data}) :
                (paddr == 8'h04) ? {28'd0, ovf_flag, err_flag, ~fifo_empty, tx_busy} :
                32'd0;

endmodule
