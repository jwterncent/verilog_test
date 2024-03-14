//==============================================================================
// 文件名  : async_fifo.v
// 项目    : 05_async_fifo —— 异步 FIFO（读写不同时钟）
// 说明    : 基于 Clifford Cummings 的经典格雷码异步 FIFO 结构：
//             读写指针各自在本地时钟域内递增
//             指针转成格雷码后经两级触发器同步到对方时钟域
//             空/满标志都用"下一个指针"与同步过来的指针比较，
//             并且把递增本身也交给空/满标志门控，避免复位后误判
//           DEPTH 必须是 2 的幂，地址位宽 = $clog2(DEPTH)。
//==============================================================================
`timescale 1ns / 1ps
`default_nettype none

module async_fifo #(
    parameter integer DATA_WIDTH = 8,     // 数据位宽
    parameter integer DEPTH      = 16     // FIFO 深度，必须为 2 的幂；地址位宽 = $clog2(DEPTH)
) (
    //---------------- 写时钟域 ----------------
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  wr_en,
    input  wire [DATA_WIDTH-1:0] wdata,
    output wire                  wfull,
    //---------------- 读时钟域 ----------------
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rd_en,
    output wire [DATA_WIDTH-1:0] rdata,
    output wire                  rempty
);

    // 地址位宽由深度推导，指针实际使用 ADDR_W+1 位
    localparam integer ADDR_W = $clog2(DEPTH);

    //------------------------------------------------------------------
    // 指针：位宽 = ADDR_W+1，多出的最高位用来区分"绕圈"次数
    //------------------------------------------------------------------
    reg [ADDR_W:0] wbin, wgray;     // 写指针（二进制 / 格雷码）
    reg [ADDR_W:0] rbin, rgray;     // 读指针（二进制 / 格雷码）

    // 同步到写时钟域的读指针 / 同步到读时钟域的写指针
    wire [ADDR_W:0] rgray_w;        // 读指针 -> 写时钟域
    wire [ADDR_W:0] wgray_r;        // 写指针 -> 读时钟域

    //------------------------------------------------------------------
    // 只在本拍真正发生读/写时才递增（满/空时指针不动）
    //------------------------------------------------------------------
    wire wr_do = wr_en & ~wfull;
    wire rd_do = rd_en & ~rempty;

    wire [ADDR_W:0] wbin_next  = wbin + {{ADDR_W{1'b0}}, wr_do};
    wire [ADDR_W:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    wire [ADDR_W:0] rbin_next  = rbin + {{ADDR_W{1'b0}}, rd_do};
    wire [ADDR_W:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    //------------------------------------------------------------------
    // 存储体：写时钟写入，组合读出（双口 RAM 行为模型）
    //------------------------------------------------------------------
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    always @(posedge wclk) begin
        if (wr_do) begin
            mem[wbin[ADDR_W-1:0]] <= wdata;
        end
    end

    assign rdata = mem[rbin[ADDR_W-1:0]];

    //------------------------------------------------------------------
    // 写时钟域：指针递增 + 满标志
    //------------------------------------------------------------------
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= {(ADDR_W+1){1'b0}};
            wgray <= {(ADDR_W+1){1'b0}};
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
        end
    end

    // 满：最高两位相反，其余位相同（格雷码的"套圈"判断）
    wire wfull_val = (wgray_next == {~rgray_w[ADDR_W:ADDR_W-1], rgray_w[ADDR_W-2:0]});

    reg wfull_r;
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) wfull_r <= 1'b0;
        else         wfull_r <= wfull_val;
    end
    assign wfull = wfull_r;

    //------------------------------------------------------------------
    // 读时钟域：指针递增 + 空标志
    //------------------------------------------------------------------
    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin  <= {(ADDR_W+1){1'b0}};
            rgray <= {(ADDR_W+1){1'b0}};
        end else begin
            rbin  <= rbin_next;
            rgray <= rgray_next;
        end
    end

    // 空：两边格雷码完全相等
    wire rempty_val = (rgray_next == wgray_r);

    reg rempty_r;
    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) rempty_r <= 1'b1;
        else         rempty_r <= rempty_val;
    end
    assign rempty = rempty_r;

    //------------------------------------------------------------------
    // 跨时钟域同步：格雷码整条总线两级打拍
    //------------------------------------------------------------------
    sync_2ff #(.WIDTH(ADDR_W+1)) u_sync_r2w (
        .clk      (wclk),
        .rst_n    (wrst_n),
        .async_in (rgray),
        .sync_out (rgray_w)
    );

    sync_2ff #(.WIDTH(ADDR_W+1)) u_sync_w2r (
        .clk      (rclk),
        .rst_n    (rrst_n),
        .async_in (wgray),
        .sync_out (wgray_r)
    );

endmodule

`default_nettype wire
