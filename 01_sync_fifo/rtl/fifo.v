//==============================================================================
// 文件名  : fifo.v
// 项目    : 01_sync_fifo —— 同步 FIFO（读写同一时钟）
// 说明    : 最经典的同步 FIFO 写法。
//             1) 指针比地址多 1 位，最高位作为"绕回标志"；
//             2) 空：读写指针完全相等；
//             3) 满：最高位不同、其余位相同；
//             4) 读数据是寄存器输出，rd_en 之后下一拍才有效（标准 FIFO 时序）。
//==============================================================================
`timescale 1ns / 1ps

module fifo #(
    parameter DATA_WIDTH = 8,      // 数据宽度
    parameter DEPTH      = 16      // FIFO 深度
) (
    input  logic                  clk,       // 时钟
    input  logic                  rst_n,     // 异步复位（低电平有效）

    input  logic [DATA_WIDTH-1:0] wr_data,   // 写入数据
    input  logic                  wr_en,     // 写使能
    input  logic                  rd_en,     // 读使能
    output logic [DATA_WIDTH-1:0] rd_data,   // 读取数据（rd_en 之后下一拍有效）
    output logic                  full,        // 满标志
    output logic                  empty    // 空标志
);

    // 定义 FIFO 存储单元
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];
    reg [$clog2(DEPTH):0] wr_ptr, rd_ptr;

    // 满 / 空标志逻辑
    assign full  = (wr_ptr[$clog2(DEPTH)]     != rd_ptr[$clog2(DEPTH)]) &&
                   (wr_ptr[$clog2(DEPTH)-1:0] == rd_ptr[$clog2(DEPTH)-1:0]);
    assign empty = (wr_ptr == rd_ptr);

    // 写操作
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= 0;
        end else if (wr_en && !full) begin
            mem[wr_ptr[$clog2(DEPTH)-1:0]] <= wr_data;
            wr_ptr <= wr_ptr + 1;
        end
    end

    // 读操作
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_ptr  <= 0;
            rd_data <= 0;
        end else if (rd_en && !empty) begin
            rd_data <= mem[rd_ptr[$clog2(DEPTH)-1:0]];
            rd_ptr  <= rd_ptr + 1;
        end
    end

endmodule
