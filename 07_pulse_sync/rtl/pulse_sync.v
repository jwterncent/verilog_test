//==============================================================================
// 文件名  : pulse_sync.v
// 项目    : 07_pulse_sync —— 跨时钟域单拍脉冲同步器
// 说明    : 单 bit 脉冲跨时钟域不能直接用两级触发器打过去：
//           如果源域脉冲比目的时钟还窄，很可能整个被漏掉。
//           标准做法是"翻转 + 同步 + 边沿检测"：
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module pulse_sync (
    input  wire clk_a,      // 源时钟域
    input  wire rst_a_n,    // 源时钟域复位
    input  wire clk_b,      // 目的时钟域
    input  wire rst_b_n,    // 目的时钟域复位
    input  wire pulse_a,    // 源时钟域的单拍脉冲
    output reg  pulse_b     // 目的时钟域的单拍脉冲
);

    //------------------------------------------------------------------
    // 源时钟域：记录翻转标志
    //------------------------------------------------------------------
    reg a_toggle;

    always @(posedge clk_a or negedge rst_a_n) begin
        if (!rst_a_n) begin
            a_toggle <= 1'b0;
        end else if (pulse_a) begin
            a_toggle <= ~a_toggle;
        end
    end

    //------------------------------------------------------------------
    // 目的时钟域：两级同步器
    //------------------------------------------------------------------
    reg b_meta, b_sync;

    always @(posedge clk_b or negedge rst_b_n) begin
        if (!rst_b_n) begin
            b_meta <= 1'b0;
            b_sync <= 1'b0;
        end else begin
            b_meta <= a_toggle;
            b_sync <= b_meta;
        end
    end

    //------------------------------------------------------------------
    // 目的时钟域：翻转 --> 单拍脉冲
    //------------------------------------------------------------------
    reg b_sync_d;   // 上一拍的同步值

    always @(posedge clk_b or negedge rst_b_n) begin
        if (!rst_b_n) begin
            b_sync_d <= 1'b0;
            pulse_b  <= 1'b0;
        end else begin
            b_sync_d <= b_sync;
            pulse_b  <= b_sync ^ b_sync_d;   // 发生翻转就输出一拍
        end
    end

endmodule

`default_nettype wire
