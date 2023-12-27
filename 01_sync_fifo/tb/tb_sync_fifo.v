//==============================================================================
// 文件名  : tb_sync_fifo.v
// 项目    : 01_sync_fifo 自检测试平台
// 说明    : 对应 rtl/fifo.v（读数据为寄存器输出，rd_en 之后下一拍有效）。
//           1) 写满 → 检查 full / empty
//           2) 满时继续写 → 应被忽略
//           3) 读空 → 数据顺序必须与写入顺序一致，且读延时正好 1 拍
//           4) 空时读   → 应被忽略
//           5) 同时读写 → 数据正确
//           6) 300 次伪随机读写混合，与 testbench 内的参考队列逐笔比对
// 运行    : iverilog -g2012 -o sim.out rtl/fifo.v tb/tb_sync_fifo.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_sync_fifo;

    localparam integer DATA_W = 8;
    localparam integer DEPTH  = 16;

    reg                clk     = 1'b0;
    reg                rst_n   = 1'b0;
    reg                wr_en   = 1'b0;
    reg  [DATA_W-1:0]  wr_data = 8'h00;
    reg                rd_en   = 1'b0;

    wire [DATA_W-1:0]  rd_data;
    wire               full;
    wire               empty;

    //------------------------- 参考队列 -------------------------
    reg  [DATA_W-1:0] ref_q [0:255];
    integer q_head = 0;
    integer q_tail = 0;
    integer exp_count = 0;

    //------------------------- 统计 -----------------------------
    integer errors = 0;
    integer checks = 0;
    integer i;
    integer nops;
    reg [15:0] lfsr = 16'hACE1;
    reg [DATA_W-1:0] cap;

    //------------------------- 被测模块 -------------------------
    fifo #(
        .DATA_WIDTH (DATA_W),
        .DEPTH      (DEPTH)
    ) dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .wr_data (wr_data),
        .wr_en   (wr_en),
        .rd_en   (rd_en),
        .rd_data (rd_data),
        .full    (full),
        .empty   (empty)
    );

    always #5 clk = ~clk;

    //------------------------------------------------------------------
    // 空满标志自检（只有 full / empty 两个输出）
    //------------------------------------------------------------------
    task check_flags;
        begin
            checks = checks + 1;
            if (empty !== (exp_count == 0)) begin
                errors = errors + 1;
                $display("[%0t] ERROR: empty = %b, 期望 %b (数据个数=%0d)",
                         $time, empty, (exp_count == 0), exp_count);
            end
            checks = checks + 1;
            if (full !== (exp_count == DEPTH)) begin
                errors = errors + 1;
                $display("[%0t] ERROR: full = %b, 期望 %b (数据个数=%0d)",
                         $time, full, (exp_count == DEPTH), exp_count);
            end
        end
    endtask

    //------------------------------------------------------------------
    // 写一笔
    //------------------------------------------------------------------
    task fifo_write(input [DATA_W-1:0] d);
        begin
            @(negedge clk);
            if (full) begin
                errors = errors + 1;
                $display("[%0t] ERROR: FIFO 已满仍在写", $time);
            end
            wr_en   = 1'b1;
            wr_data = d;
            @(negedge clk);
            wr_en = 1'b0;
            ref_q[q_tail % 256] = d;
            q_tail    = q_tail + 1;
            exp_count = exp_count + 1;
            check_flags();
        end
    endtask

    //------------------------------------------------------------------
    // 读一笔：rd_en 打一拍后，下一拍 rd_data 才有效
    //------------------------------------------------------------------
    task fifo_read;
        begin
            @(negedge clk);
            if (empty) begin
                errors = errors + 1;
                $display("[%0t] ERROR: FIFO 已空仍在读", $time);
            end
            rd_en = 1'b1;          // 本拍上升沿真正读出
            @(negedge clk);        // 再等一拍，rd_data 已经是读出的数据
            rd_en = 1'b0;
            cap   = rd_data;
            checks = checks + 1;
            if (cap !== ref_q[q_head % 256]) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 读出 %02h, 期望 %02h", $time, cap, ref_q[q_head % 256]);
            end
            q_head    = q_head + 1;
            exp_count = exp_count - 1;
            check_flags();
        end
    endtask

    //------------------------------------------------------------------
    // 主流程
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_sync_fifo.vcd");
        $dumpvars(0, tb_sync_fifo);

        $display("==================================================");
        $display(" 04_sync_fifo : DATA_WIDTH=%0d, DEPTH=%0d", DATA_W, DEPTH);
        $display("==================================================");

        //---------------- 复位 ----------------
        rst_n = 1'b0;
        repeat (4) @(negedge clk);
        checks = checks + 1;
        if (rd_data !== 8'h00) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后 rd_data 应为 0", $time);
        end
        rst_n = 1'b1;
        repeat (2) @(negedge clk);
        exp_count = 0;
        check_flags();

        //---------------- 1. 写满 ----------------
        $display("[%0t] 写满 %0d 笔 ...", $time, DEPTH);
        for (i = 0; i < DEPTH; i = i + 1) begin
            fifo_write(8'hA0 + i[7:0]);
        end
        checks = checks + 1;
        if (full !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 写满后 full 应为 1", $time);
        end

        //---------------- 2. 满时继续写（应被忽略）----------------
        @(negedge clk);
        wr_en   = 1'b1;
        wr_data = 8'hEE;
        @(negedge clk);
        wr_en = 1'b0;
        check_flags();
        checks = checks + 1;
        if (empty !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 满时写入影响了状态", $time);
        end

        //---------------- 3. 读空 ----------------
        $display("[%0t] 读空 %0d 笔 ...", $time, DEPTH);
        for (i = 0; i < DEPTH; i = i + 1) begin
            fifo_read;
        end
        checks = checks + 1;
        if ((empty !== 1'b1) || (full !== 1'b0)) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 读空后状态错误 (empty=%b full=%b)", $time, empty, full);
        end

        //---------------- 4. 空时继续读（应被忽略）----------------
        @(negedge clk);
        cap   = rd_data;       // 记录当前值
        rd_en = 1'b1;
        @(negedge clk);
        rd_en = 1'b0;
        checks = checks + 1;
        if (rd_data !== cap) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 空时读改变了 rd_data", $time);
        end
        check_flags();

        //---------------- 5. 同时读写 ----------------
        $display("[%0t] 同时读写测试 ...", $time);
        for (i = 0; i < (DEPTH / 2); i = i + 1) begin
            fifo_write(8'h10 + i[7:0]);
        end

        @(negedge clk);
        wr_en   = 1'b1;
        wr_data = 8'h5A;
        rd_en   = 1'b1;
        @(negedge clk);
        wr_en = 1'b0;
        rd_en = 1'b0;
        cap   = rd_data;       // 应该读出队首 0x10
        checks = checks + 1;
        if (cap !== 8'h10) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 同时读写时读出 %02h, 期望 10", $time, cap);
        end

        // 参考队列同步：弹出 0x10，压入 0x5A
        q_head = q_head + 1;
        ref_q[q_tail % 256] = 8'h5A;
        q_tail = q_tail + 1;
        check_flags();

        //---------------- 6. 随机混合 ----------------
        $display("[%0t] 伪随机混合读写 300 次 ...", $time);
        nops = 300;
        for (i = 0; i < nops; i = i + 1) begin
            lfsr = {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
            if (lfsr[3:0] < 4'd9) begin
                if (exp_count < DEPTH) fifo_write(lfsr[15:8]);
                else                   fifo_read;
            end else begin
                if (exp_count > 0)     fifo_read;
                else                   fifo_write(lfsr[15:8]);
            end
        end

        //---------------- 7. 排空 ----------------
        while (exp_count > 0) begin
            fifo_read;
        end
        check_flags();

        //---------------- 结果 ----------------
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
        #2000000;
        $display("RESULT: FAIL (timeout)");
        $finish;
    end

endmodule
