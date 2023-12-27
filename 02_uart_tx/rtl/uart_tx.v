//==============================================================================
// 文件名  : uart_tx.v
// 项目    : 02_uart_tx —— UART 串口发送模块
// 说明    : 8 数据位、无校验、1 停止位 (8N1)，LSB 先发。
//           波特率由 CLK_FREQ / BAUD 得到每 bit 需要的时钟数。
//           这是最典型的"状态机 + 移位寄存器"练习。
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module uart_tx #(
    parameter integer CLK_FREQ = 50_000_000,   // 系统时钟 (Hz)
    parameter integer BAUD     = 115_200       // 波特率 (bps)
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] tx_data,    // 待发送的字节
    input  wire       tx_valid,   // 发送请求，与 tx_ready 同时为 1 时握手成功
    output reg        tx_ready,   // 1 表示空闲，可以接收新字节
    output reg        tx          // 串行输出，空闲时为高电平
);

    // 每个 bit 占用的时钟周期数
    localparam integer BAUD_CNT = CLK_FREQ / BAUD;
    localparam integer CNT_W    = $clog2(BAUD_CNT + 1);

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    reg [1:0]       state;
    reg [9:0]       shift;      // {停止位, data[7:0], 起始位}，从 bit0 开始发送
    reg [2:0]       bit_idx;    // 0 ~ 7，当前正在发送第几个数据位
    reg [CNT_W-1:0] baud_cnt;   // 位内计数

    //------------------------------------------------------------------
    // 发送状态机
    //   IDLE  --tx_valid-->  START(起始位) --> DATA x8 --> STOP --> IDLE
    //   每个状态停留 BAUD_CNT 个时钟，正好是一个 bit 的宽度
    //------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            tx       <= 1'b1;
            tx_ready <= 1'b1;
            shift    <= 10'h3FF;
            bit_idx  <= 3'd0;
            baud_cnt <= {CNT_W{1'b0}};
        end else begin
            case (state)
                //------------------------------ 空闲
                S_IDLE: begin
                    tx       <= 1'b1;
                    tx_ready <= 1'b1;
                    baud_cnt <= {CNT_W{1'b0}};
                    bit_idx  <= 3'd0;
                    if (tx_valid) begin
                        shift    <= {1'b1, tx_data, 1'b0};  // 停止位 + 数据 + 起始位
                        tx       <= 1'b0;                   // 立刻拉低，发出起始位
                        tx_ready <= 1'b0;
                        state    <= S_START;
                    end
                end
                //------------------------------ 起始位
                S_START: begin
                    if (baud_cnt == BAUD_CNT - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        shift    <= {1'b1, shift[9:1]};     // 右移，准备输出下一个 bit
                        tx       <= shift[1];               // 即 data[0]
                        bit_idx  <= 3'd0;
                        state    <= S_DATA;
                    end else begin
                        baud_cnt <= baud_cnt + 1'b1;
                    end
                end
                //------------------------------ 8 个数据位，LSB 先发
                S_DATA: begin
                    if (baud_cnt == BAUD_CNT - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        if (bit_idx == 3'd7) begin
                            tx    <= 1'b1;                  // 最后一位发完，进入停止位
                            state <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 1'b1;
                            shift   <= {1'b1, shift[9:1]};
                            tx      <= shift[1];
                        end
                    end else begin
                        baud_cnt <= baud_cnt + 1'b1;
                    end
                end
                //------------------------------ 停止位
                S_STOP: begin
                    if (baud_cnt == BAUD_CNT - 1) begin
                        baud_cnt <= {CNT_W{1'b0}};
                        tx_ready <= 1'b1;                   // 可以接收下一个字节
                        state    <= S_IDLE;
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
