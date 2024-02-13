//==============================================================================
// 文件名  : uart_rx.v
// 项目    : 04_uart_rx —— UART 串口接收模块
// 说明    : 8 数据位、无校验、1 停止位 (8N1)，LSB 先到。
//           1) 异步串行输入先进两级触发器，避免亚稳态；
//           2) 检测到下降沿后，等半个 bit 到起始位中间再确认，
//              中途已经回高就认为是毛刺，直接丢弃（假起始位过滤）；
//           3) 之后每隔 BAUD_CNT 个时钟采样一次，正好落在每一位的中心；
//           4) 停止位为高才输出 rx_valid，否则按帧错误丢弃。
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module uart_rx #(
    parameter integer CLK_FREQ = 50_000_000,   // 系统时钟 (Hz)
    parameter integer BAUD     = 115_200       // 波特率 (bps)
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,        // 串行输入，空闲时为高电平
    output reg  [7:0] rx_data,   // 收到的字节
    output reg        rx_valid   // 收完一个字节输出一拍高脉冲
);

    // 每个 bit 占用的时钟周期数
    localparam integer BAUD_CNT = CLK_FREQ / BAUD;
    localparam integer CNT_W    = $clog2(BAUD_CNT + 1);

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    //------------------------------------------------------------------
    // 输入同步：rx 是异步信号，直接进状态机会有亚稳态风险
    //------------------------------------------------------------------
    reg rx_meta, rx_sync;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
        end
    end

    reg [1:0]       state;
    reg [CNT_W-1:0] baud_cnt;   // 位内计数
    reg [2:0]       bit_idx;    // 0 ~ 7，当前正在采样第几个数据位
    reg [7:0]       shift;      // 右移拼接，LSB 先到

    //------------------------------------------------------------------
    // 接收状态机
    //   IDLE --下降沿--> START(等半个 bit 确认) --> DATA x8 --> STOP --> IDLE
    //   采样的时刻都落在每一位的中心，给发送方的波特率误差留出余量
    //------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            rx_data  <= 8'h00;
            rx_valid <= 1'b0;
            baud_cnt <= {CNT_W{1'b0}};
            bit_idx  <= 3'd0;
            shift    <= 8'h00;
        end else begin
            rx_valid <= 1'b0;                       // 默认输出低，只保持一拍

            case (state)
                //------------------------------ 空闲，等待起始位
                S_IDLE: begin
                    baud_cnt <= {CNT_W{1'b0}};
                    bit_idx  <= 3'd0;
                    if (!rx_sync) begin             // 检测到下降沿
                        state <= S_START;
                    end
                end
                //------------------------------ 等半个 bit，到起始位中间
                S_START: begin
                    if (baud_cnt == BAUD_CNT / 2 - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        if (!rx_sync) begin
                            state <= S_DATA;        // 确认是起始位
                        end else begin
                            state <= S_IDLE;        // 毛刺，丢弃
                        end
                    end else begin
                        baud_cnt <= baud_cnt + 1'b1;
                    end
                end
                //------------------------------ 8 个数据位，LSB 先到
                S_DATA: begin
                    if (baud_cnt == BAUD_CNT - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        shift    <= {rx_sync, shift[7:1]};
                        if (bit_idx == 3'd7) begin
                            state <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 1'b1;
                        end
                    end else begin
                        baud_cnt <= baud_cnt + 1'b1;
                    end
                end
                //------------------------------ 停止位，必须为高
                S_STOP: begin
                    if (baud_cnt == BAUD_CNT - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        if (rx_sync) begin          // 帧格式正确才输出
                            rx_data  <= shift;
                            rx_valid <= 1'b1;
                        end
                        state <= S_IDLE;
                    end else begin
                        baud_cnt <= baud_cnt + 1'b1;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
