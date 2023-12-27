//==============================================================================
// 文件名  : tb_uart_tx.v
// 项目    : 02_uart_tx 自检测试平台
// 说明    : 用真实参数(50MHz / 115200bps)发 4 个字节，在每一位的中心采样，
//           逐位比对起始位、8 个数据位、停止位，并检查 tx_ready 握手。
// 运行    : iverilog -g2005 -o sim.out rtl/uart_tx.v tb/tb_uart_tx.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_uart_tx;

    localparam integer CLK_FREQ = 50_000_000;
    localparam integer BAUD     = 115_200;
    localparam integer BAUD_CNT = CLK_FREQ / BAUD;   // 每个 bit 的时钟数 = 434

    reg        clk      = 1'b0;
    reg        rst_n    = 1'b0;
    reg  [7:0] tx_data  = 8'h00;
    reg        tx_valid = 1'b0;
    wire       tx_ready;
    wire       tx;

    integer errors = 0;
    integer checks = 0;

    uart_tx #(
        .CLK_FREQ (CLK_FREQ),
        .BAUD     (BAUD)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .tx_data  (tx_data),
        .tx_valid (tx_valid),
        .tx_ready (tx_ready),
        .tx       (tx)
    );

    always #10 clk = ~clk;   // 50MHz

    //------------------------------------------------------------------
    // 发送一个字节并逐位检查
    //------------------------------------------------------------------
    task send_and_check(input [7:0] data);
        integer k;
        begin
            // 1. 等待空闲后发起握手
            @(negedge clk);
            checks = checks + 1;
            if (tx_ready !== 1'b1) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 发送前 tx_ready 应为 1", $time);
            end
            tx_data  = data;
            tx_valid = 1'b1;

            @(posedge clk);          // 在这个上升沿完成握手，起始位从此刻开始
            @(negedge clk);
            tx_valid = 1'b0;
            checks = checks + 1;
            if (tx_ready !== 1'b0) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 握手后 tx_ready 应为 0", $time);
            end

            // 2. 起始位中心
            repeat (BAUD_CNT / 2) @(posedge clk);
            checks = checks + 1;
            if (tx !== 1'b0) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 起始位 = %b, 期望 0", $time, tx);
            end

            // 3. 8 个数据位，LSB 先发
            for (k = 0; k < 8; k = k + 1) begin
                repeat (BAUD_CNT) @(posedge clk);
                checks = checks + 1;
                if (tx !== data[k]) begin
                    errors = errors + 1;
                    $display("[%0t] ERROR: 数据位 %0d = %b, 期望 %b (data=%02h)",
                             $time, k, tx, data[k], data);
                end
            end

            // 4. 停止位中心
            repeat (BAUD_CNT) @(posedge clk);
            checks = checks + 1;
            if (tx !== 1'b1) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 停止位 = %b, 期望 1", $time, tx);
            end

            // 5. 一个 bit 之后应该回到空闲
            repeat (BAUD_CNT) @(posedge clk);
            checks = checks + 1;
            if (tx_ready !== 1'b1 || tx !== 1'b1) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 发送结束未回到空闲 (tx_ready=%b, tx=%b)",
                         $time, tx_ready, tx);
            end
        end
    endtask

    //------------------------------------------------------------------
    // 激励
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_uart_tx.vcd");
        $dumpvars(0, tb_uart_tx);

        $display("==================================================");
        $display(" 02_uart_tx : CLK_FREQ=%0d, BAUD=%0d, 每 bit %0d 个时钟",
                 CLK_FREQ, BAUD, BAUD_CNT);
        $display("==================================================");

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        checks = checks + 1;
        if (tx !== 1'b1 || tx_ready !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后 tx 应为 1, tx_ready 应为 1", $time);
        end
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        send_and_check(8'h55);   // 0101_0101，最考验移位方向
        send_and_check(8'hA3);
        send_and_check(8'h00);
        send_and_check(8'hFF);

        // 连续发送之间应该有 1 个 bit 的空闲，这里不再等待，直接收尾
        repeat (4) @(negedge clk);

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
