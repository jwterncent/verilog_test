//==============================================================================
// 文件名  : sync_2ff.v
// 项目    : 05_async_fifo —— 两级触发器同步器
// 说明    : 跨时钟域传递单 bit / 格雷码多 bit 信号的标准做法。
//           第一级可能进入亚稳态，第二级给它一整拍的时间稳定下来。
//           注意：只有"每次只变化 1 bit"的格雷码才能这样整条总线同步。
// 编码风格: Verilog-2001，可综合
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module sync_2ff #(
    parameter integer WIDTH = 5
) (
    input  wire             clk,       // 目的时钟域
    input  wire             rst_n,     // 目的时钟域的复位
    input  wire [WIDTH-1:0] async_in,  // 源时钟域信号
    output reg  [WIDTH-1:0] sync_out   // 同步到本时钟域
);

    reg [WIDTH-1:0] meta;   // 第一级：可能亚稳态

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta     <= {WIDTH{1'b0}};
            sync_out <= {WIDTH{1'b0}};
        end else begin
            meta     <= async_in;
            sync_out <= meta;
        end
    end

endmodule

`default_nettype wire
