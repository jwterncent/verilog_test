//==============================================================================
// 文件名  : spi_master.v
// 项目    : 03_spi_master —— SPI 主机 (Mode 0, MSB first)
// 说明    : CPOL=0 / CPHA=0：空闲时 SCLK 为低，上升沿采样，下降沿移出数据。
//           一次传输 8 bit，全双工：MOSI 发送 tx_data 的同时从 MISO 接收数据。
//           这是"状态机 + 移位寄存器 + 时钟分频"的综合练习。
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module spi_master #(
    parameter integer CLK_DIV = 4,    // SCLK 半周期 = CLK_DIV 个 clk
    parameter integer DATA_W  = 8     // 一次传输的数据位宽
) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              start,     // 单周期脉冲，启动一次传输
    input  wire [DATA_W-1:0] tx_data,   // 要发送的数据
    output reg               sclk,      // SPI 时钟
    output reg               cs_n,      // 片选，低有效
    output reg               mosi,      // 主机输出
    input  wire              miso,      // 主机输入
    output reg  [DATA_W-1:0] rx_data,   // 接收到的数据，done 时有效
    output reg               done,      // 传输完成，单周期脉冲
    output reg               busy       // 1 表示正在传输
);

    localparam integer BIT_W = $clog2(DATA_W);
    localparam integer DIV_W = $clog2(CLK_DIV + 1);

    localparam [1:0] S_IDLE = 2'd0,
                     S_LOW  = 2'd1,   // SCLK 低电平相，同时摆好 MOSI
                     S_HIGH = 2'd2,   // SCLK 高电平相，同时采样 MISO
                     S_DONE = 2'd3;   // 收尾：拉高 CS，输出 done

    reg [1:0]          state;
    reg [DATA_W-1:0]   tx_shift;
    reg [DATA_W-1:0]   rx_shift;
    reg [BIT_W-1:0]    bit_cnt;
    reg [DIV_W-1:0]    div_cnt;

    //------------------------------------------------------------------
    // 主状态机
    //------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            sclk     <= 1'b0;
            cs_n     <= 1'b1;
            mosi     <= 1'b0;
            rx_data  <= {DATA_W{1'b0}};
            rx_shift <= {DATA_W{1'b0}};
            tx_shift <= {DATA_W{1'b0}};
            bit_cnt  <= {BIT_W{1'b0}};
            div_cnt  <= {DIV_W{1'b0}};
            done     <= 1'b0;
            busy     <= 1'b0;
        end else begin
            case (state)
                //------------------------------ 空闲，等待 start
                S_IDLE: begin
                    sclk <= 1'b0;
                    cs_n <= 1'b1;
                    mosi <= 1'b0;
                    done <= 1'b0;
                    busy <= 1'b0;
                    div_cnt <= {DIV_W{1'b0}};
                    if (start) begin
                        tx_shift <= tx_data;
                        rx_shift <= {DATA_W{1'b0}};
                        bit_cnt  <= DATA_W - 1;
                        cs_n     <= 1'b0;              // 拉低片选
                        mosi     <= tx_data[DATA_W-1]; // 先摆好 MSB
                        busy     <= 1'b1;
                        state    <= S_LOW;
                    end
                end
                //------------------------------ SCLK 低电平相
                S_LOW: begin
                    if (div_cnt == CLK_DIV - 1) begin
                        div_cnt  <= {DIV_W{1'b0}};
                        sclk     <= 1'b1;                       // 上升沿
                        rx_shift <= {rx_shift[DATA_W-2:0], miso}; // 上升沿采样
                        state    <= S_HIGH;
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end
                //------------------------------ SCLK 高电平相
                S_HIGH: begin
                    if (div_cnt == CLK_DIV - 1) begin
                        div_cnt <= {DIV_W{1'b0}};
                        sclk    <= 1'b0;                        // 下降沿
                        if (bit_cnt == {BIT_W{1'b0}}) begin
                            state <= S_DONE;
                        end else begin
                            bit_cnt  <= bit_cnt - 1'b1;
                            tx_shift <= {tx_shift[DATA_W-2:0], 1'b0};
                            mosi     <= tx_shift[DATA_W-2];     // 下一 bit 提前摆好
                            state    <= S_LOW;
                        end
                    end else begin
                        div_cnt <= div_cnt + 1'b1;
                    end
                end
                //------------------------------ 结束：拉高 CS，给出 done
                S_DONE: begin
                    cs_n    <= 1'b1;
                    sclk    <= 1'b0;
                    mosi    <= 1'b0;
                    rx_data <= rx_shift;
                    done    <= 1'b1;
                    busy    <= 1'b0;
                    state   <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
