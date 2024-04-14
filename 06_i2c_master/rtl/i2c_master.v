//==============================================================================
// 文件名  : i2c_master.v
// 项目    : 06_i2c_master —— I2C 主机（单字节写事务）
// 说明    : 只实现最常见的一条路径：START -> 地址+W -> 数据 -> STOP。
//           时序要点：
//             1) START ：SCL 为高时 SDA 由高变低；
//             2) 数据位：SCL 为低时改变 SDA，SCL 为高时保持，MSB 先发；
//             3) ACK   ：主机释放 SDA，从机在 SCL 高电平期间拉低表示应答；
//             4) STOP  ：SCL 为高时 SDA 由低变高。
//           一个 SCL 周期被均分成 4 个 1/4 周期（qphase = 0..3），
//           每个 1/4 周期产生一次动作，这样高低电平各占一半。
//           SDA 是开漏结构：只有 sda_oe=1 时才拉低，否则释放给上拉电阻。
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module i2c_master #(
    parameter integer CLK_FREQ = 50_000_000,   // 系统时钟 (Hz)
    parameter integer SCL_FREQ = 100_000       // SCL 频率 (Hz)，标准模式 100k
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,      // busy=0 时给一拍高电平，启动一次写事务
    input  wire [6:0] dev_addr,   // 7 bit 从机地址，start 时锁存
    input  wire [7:0] wr_data,    // 待写入的字节，start 时锁存
    output reg        scl,        // I2C 时钟，空闲时为高
    inout  wire       sda,        // I2C 数据，开漏：sda_oe=1 时拉低
    output reg        busy,       // 事务进行中
    output reg        done,       // 事务结束的一拍脉冲
    output reg        ack_err     // 从机没有应答，1 表示本次事务出错
);

    // 1/4 个 SCL 周期需要多少个系统时钟
    localparam integer QTR   = CLK_FREQ / (SCL_FREQ * 4);
    localparam integer CNT_W = $clog2(QTR + 1);

    localparam [2:0] S_IDLE  = 3'd0,
                     S_START = 3'd1,
                     S_BIT   = 3'd2,
                     S_ACK   = 3'd3,
                     S_STOP  = 3'd4;

    //------------------------------------------------------------------
    // 开漏输出：0 时把总线拉低，1 时变成高阻，由外部上拉拉高
    //------------------------------------------------------------------
    reg sda_oe;
    assign sda = sda_oe ? 1'b0 : 1'bz;

    reg [2:0]       state;
    reg [1:0]       qphase;    // 一个 SCL 周期内的 1/4 周期编号
    reg [CNT_W-1:0] qcnt;      // 1/4 周期内的计数
    reg [7:0]       shift;     // 待发送的位，MSB 先出
    reg [7:0]       data_reg;  // 锁存下来的待写字节
    reg [3:0]       bit_cnt;   // 0 ~ 7，当前发送第几位
    reg             frame;     // 0 = 地址帧，1 = 数据帧
    reg             ack_ok;    // 刚采到的应答值

    //------------------------------------------------------------------
    // 主状态机：每 QTR 个时钟推进一个 qphase
    //------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            qphase   <= 2'd0;
            qcnt     <= {CNT_W{1'b0}};
            scl      <= 1'b1;
            sda_oe   <= 1'b0;
            shift    <= 8'h00;
            data_reg <= 8'h00;
            bit_cnt  <= 4'd0;
            frame    <= 1'b0;
            ack_ok   <= 1'b1;
            busy     <= 1'b0;
            done     <= 1'b0;
            ack_err  <= 1'b0;
        end else begin
            done <= 1'b0;                            // 默认只输出一拍

            if (!busy) begin
                //-------------------------- 空闲：总线释放，等待启动
                scl      <= 1'b1;
                sda_oe   <= 1'b0;
                qphase   <= 2'd0;
                qcnt     <= {CNT_W{1'b0}};
                if (start) begin
                    busy     <= 1'b1;
                    ack_err  <= 1'b0;
                    frame    <= 1'b0;
                    bit_cnt  <= 4'd0;
                    shift    <= {dev_addr, 1'b0};    // 地址 + 写方向位
                    data_reg <= wr_data;
                    state    <= S_START;
                end
            end else if (qcnt == QTR - 1) begin
                qcnt   <= {CNT_W{1'b0}};
                qphase <= qphase + 1'b1;             // 每 1/4 周期走一格

                case (state)
                    //---------------------- START：SCL 高时把 SDA 拉低
                    S_START: begin
                        case (qphase)
                            2'd0: begin
                                scl    <= 1'b1;
                                sda_oe <= 1'b1;      // SDA 下降沿，START 产生
                            end
                            2'd1: scl <= 1'b0;
                            2'd2: scl <= 1'b0;
                            2'd3: begin
                                scl    <= 1'b0;
                                sda_oe <= ~shift[7]; // 准备好最高位
                                state  <= S_BIT;
                            end
                            default: ;
                        endcase
                    end
                    //---------------------- 数据位：SCL 低改 SDA，SCL 高保持
                    S_BIT: begin
                        case (qphase)
                            2'd0: begin
                                scl    <= 1'b0;
                                sda_oe <= ~shift[7]; // SCL 低电平时改变数据
                            end
                            2'd1: scl <= 1'b1;       // 拉高，从机在本周期采样
                            2'd2: scl <= 1'b1;       // 保持高电平
                            2'd3: begin
                                scl   <= 1'b0;
                                shift <= {shift[6:0], 1'b0};
                                if (bit_cnt == 4'd7) begin
                                    bit_cnt <= 4'd0;
                                    sda_oe  <= 1'b0; // 8 位发完，释放 SDA 等应答
                                    state   <= S_ACK;
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                end
                            end
                            default: ;
                        endcase
                    end
                    //---------------------- ACK：释放 SDA，SCL 高时采样
                    S_ACK: begin
                        case (qphase)
                            2'd0: begin
                                scl    <= 1'b0;
                                sda_oe <= 1'b0;      // 释放，由从机决定
                            end
                            2'd1: scl <= 1'b1;
                            2'd2: ack_ok <= (sda == 1'b0);   // 拉低就是应答
                            2'd3: begin
                                scl <= 1'b0;
                                if (!ack_ok) begin
                                    ack_err <= 1'b1;         // 从机没应答
                                    state   <= S_STOP;
                                end else if (frame == 1'b0) begin
                                    frame   <= 1'b1;         // 地址发完，接着发数据
                                    shift   <= data_reg;
                                    bit_cnt <= 4'd0;
                                    state   <= S_BIT;
                                end else begin
                                    state   <= S_STOP;       // 数据也发完了
                                end
                            end
                            default: ;
                        endcase
                    end
                    //---------------------- STOP：SCL 高时把 SDA 释放
                    S_STOP: begin
                        case (qphase)
                            2'd0: begin
                                scl    <= 1'b0;
                                sda_oe <= 1'b1;      // 先在 SCL 低时把 SDA 拉低
                            end
                            2'd1: scl <= 1'b1;       // SCL 拉高
                            2'd2: sda_oe <= 1'b0;    // SDA 上升沿，STOP 产生
                            2'd3: begin
                                scl     <= 1'b1;
                                busy    <= 1'b0;
                                done    <= 1'b1;
                                state   <= S_IDLE;
                            end
                            default: ;
                        endcase
                    end
                    default: state <= S_IDLE;
                endcase
            end else begin
                qcnt <= qcnt + 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
