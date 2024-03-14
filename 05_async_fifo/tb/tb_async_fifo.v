//==============================================================================
// 文件名  : tb_async_fifo.v
// 项目    : 05_async_fifo 自检测试平台
// 说明    : 两个毫不相关的时钟(写 100MHz / 读 ~37MHz)，写侧连续写入 200 个
//           递增数据，读侧在能读的时候立刻读，逐笔比对数据是否丢失、重复、
//           乱序。写侧比读侧快，因此过程中一定会碰到 full，可以同时验证
//           满标志与背压。
// 运行    : iverilog -g2005 -o sim.out rtl/sync_2ff.v rtl/async_fifo.v tb/tb_async_fifo.v
//           vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_async_fifo;

    localparam integer DATA_W = 8;
    localparam integer ADDR_W = 4;
    localparam integer DEPTH  = 1 << ADDR_W;
    localparam integer TOTAL  = 200;          // 总共搬运的数据个数

    reg               wclk    = 1'b0;
    reg               rclk    = 1'b0;
    reg               wrst_n  = 1'b0;
    reg               rrst_n  = 1'b0;
    reg               wr_en   = 1'b0;
    reg  [DATA_W-1:0] wdata   = 8'h00;
    reg               rd_en   = 1'b0;

    wire [DATA_W-1:0] rdata;
    wire              wfull;
    wire              rempty;

    integer errors    = 0;
    integer checks    = 0;
    integer wr_count  = 0;      // 已写入个数
    integer rd_count  = 0;      // 已读出个数
    integer full_seen = 0;      // 观察到 full 的次数
    integer i;

    async_fifo #(
        .DATA_WIDTH (DATA_W),
        .DEPTH      (DEPTH)
    ) dut (
        .wclk   (wclk),
        .wrst_n (wrst_n),
        .wr_en  (wr_en),
        .wdata  (wdata),
        .wfull  (wfull),
        .rclk   (rclk),
        .rrst_n (rrst_n),
        .rd_en  (rd_en),
        .rdata  (rdata),
        .rempty (rempty)
    );

    // 两个异步时钟：10ns 与 27ns，没有整数倍关系
    always #5.0  wclk = ~wclk;    // 100 MHz
    always #13.5 rclk = ~rclk;    // ~37 MHz

    //------------------------------------------------------------------
    // 写侧：只要没满就连续写，写到 TOTAL 为止
    //------------------------------------------------------------------
    always @(negedge wclk) begin
        if (!wrst_n) begin
            wr_en <= 1'b0;
        end else if (wr_count < TOTAL) begin
            if (!wfull) begin
                wr_en    <= 1'b1;
                wdata    <= wr_count[7:0];
                wr_count <= wr_count + 1;
            end else begin
                wr_en    <= 1'b0;
                full_seen = full_seen + 1;
            end
        end else begin
            wr_en <= 1'b0;
        end
    end

    //------------------------------------------------------------------
    // 读侧：不空就读，每一笔都和期望值比对
    //------------------------------------------------------------------
    always @(negedge rclk) begin
        if (!rrst_n) begin
            rd_en <= 1'b0;
        end else if (!rempty) begin
            rd_en <= 1'b1;
            checks = checks + 1;
            if (rdata !== rd_count[7:0]) begin
                errors = errors + 1;
                if (errors <= 10) begin
                    $display("[%0t] ERROR: 第 %0d 笔读出 %02h, 期望 %02h",
                             $time, rd_count, rdata, rd_count[7:0]);
                end
            end
            rd_count = rd_count + 1;
        end else begin
            rd_en <= 1'b0;
        end
    end

    //------------------------------------------------------------------
    // 主流程
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_async_fifo.vcd");
        $dumpvars(0, tb_async_fifo);

        $display("==================================================");
        $display(" 05_async_fifo : DATA_W=%0d, DEPTH=%0d, 搬运 %0d 笔",
                 DATA_W, DEPTH, TOTAL);
        $display(" 写时钟 100MHz / 读时钟 ~37MHz");
        $display("==================================================");

        wrst_n = 1'b0;
        rrst_n = 1'b0;
        repeat (5) @(negedge wclk);
        repeat (5) @(negedge rclk);

        checks = checks + 1;
        if (rempty !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后 rempty 应为 1", $time);
        end
        checks = checks + 1;
        if (wfull !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后 wfull 应为 0", $time);
        end
        checks = checks + 1;
        if (wr_en !== 1'b0 || rd_en !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后未开始读写", $time);
        end

        wrst_n = 1'b1;
        rrst_n = 1'b1;

        // 等待所有数据搬完
        wait (rd_count == TOTAL);
        repeat (4) @(negedge rclk);

        //---------------- 收尾检查 ----------------
        checks = checks + 1;
        if (rd_count !== TOTAL) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 读出 %0d 笔, 期望 %0d 笔", $time, rd_count, TOTAL);
        end
        checks = checks + 1;
        if (wr_count !== TOTAL) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 写入 %0d 笔, 期望 %0d 笔", $time, wr_count, TOTAL);
        end
        checks = checks + 1;
        if (rempty !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 搬完后 rempty 应为 1", $time);
        end
        checks = checks + 1;
        if (full_seen == 0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 写侧比读侧快，过程中应当出现过 full", $time);
        end

        $display(" 写入 %0d 笔, 读出 %0d 笔, 观察到 full %0d 次", wr_count, rd_count, full_seen);
        $display("----------------------------------------------");
        $display(" 检查项 = %0d, 错误 = %0d", checks, errors);
        if (errors == 0)
            $display("RESULT: PASS");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $display("----------------------------------------------");
        $finish;
    end

    initial begin
        #5000000;
        $display("RESULT: FAIL (timeout)");
        $finish;
    end

endmodule
