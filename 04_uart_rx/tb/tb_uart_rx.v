//==============================================================================
// 文件名  : tb_uart_rx.v
// 项目    : 04_uart_rx 自检测试平台
// 说明    : 用真实参数(50MHz / 115200bps)模拟串口波形发 6 个字节，
//           逐字节比对数据；另外造一个过窄的低电平毛刺，
//           确认假起始位过滤有效（不应该产生 rx_valid）。
// 运行    : iverilog -g2005 -o sim.out rtl/uart_rx.v tb/tb_uart_rx.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_uart_rx;

    localparam integer CLK_FREQ = 50_000_000;
    localparam integer BAUD     = 115_200;
    localparam integer BAUD_CNT = CLK_FREQ / BAUD;   // 每个 bit 的时钟数 = 434

    reg        clk   = 1'b0;
    reg        rst_n = 1'b0;
    reg        rx    = 1'b1;      // 串口空闲为高
    wire [7:0] rx_data;
    wire       rx_valid;

    integer errors = 0;
    integer checks = 0;

    uart_rx #(
        .CLK_FREQ (CLK_FREQ),
        .BAUD     (BAUD)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx       (rx),
        .rx_data  (rx_data),
        .rx_valid (rx_valid)
    );

    always #10 clk = ~clk;   // 50MHz

    //------------------------------------------------------------------
    // 监视：收到一个字节就记录下来
    //------------------------------------------------------------------
    reg       got      = 1'b0;
    reg [7:0] got_data = 8'h00;

    always @(posedge clk) begin
        if (rx_valid) begin
            got      <= 1'b1;
            got_data <= rx_data;
        end
    end

    //------------------------------------------------------------------
    // 按 8N1 波形发送一个字节（LSB 先发），在负沿驱动避免和采样竞争
    //------------------------------------------------------------------
    task send_byte(input [7:0] data);
        integer k;
        begin
            @(negedge clk);
            rx = 1'b0;                              // 起始位
            repeat (BAUD_CNT) @(negedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rx = data[k];                       // LSB 先发
                repeat (BAUD_CNT) @(negedge clk);
            end
            rx = 1'b1;                              // 停止位
            repeat (BAUD_CNT) @(negedge clk);
        end
    endtask

    //------------------------------------------------------------------
    // 发一个字节并检查接收结果
    //------------------------------------------------------------------
    task send_and_check(input [7:0] data);
        integer wait_cnt;
        begin
            got      = 1'b0;
            got_data = 8'h00;
            send_byte(data);

            wait_cnt = 0;
            while (!got && wait_cnt < 4 * BAUD_CNT) begin
                @(negedge clk);
                wait_cnt = wait_cnt + 1;
            end

            checks = checks + 1;
            if (!got) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 发送 %02h 后没有收到 rx_valid", $time, data);
            end else if (got_data !== data) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 收到 %02h, 期望 %02h", $time, got_data, data);
            end
        end
    endtask

    //------------------------------------------------------------------
    // 毛刺测试：低电平宽度不到半个 bit，应该被当成假起始位丢弃
    //------------------------------------------------------------------
    task glitch_check;
        begin
            got = 1'b0;
            @(negedge clk);
            rx = 1'b0;
            repeat (BAUD_CNT / 4) @(negedge clk);
            rx = 1'b1;
            repeat (3 * BAUD_CNT) @(negedge clk);

            checks = checks + 1;
            if (got) begin
                errors = errors + 1;
                $display("[%0t] ERROR: %0d 个时钟的毛刺被误判成起始位",
                         $time, BAUD_CNT / 4);
            end
        end
    endtask

    //------------------------------------------------------------------
    // 激励
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_uart_rx.vcd");
        $dumpvars(0, tb_uart_rx);

        $display("==================================================");
        $display(" 04_uart_rx : CLK_FREQ=%0d, BAUD=%0d, 每 bit %0d 个时钟",
                 CLK_FREQ, BAUD, BAUD_CNT);
        $display("==================================================");

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        checks = checks + 1;
        if (rx_valid !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后 rx_valid 应为 0", $time);
        end
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        send_and_check(8'h55);   // 0101_0101，最考验移位方向
        send_and_check(8'hA3);
        send_and_check(8'h00);
        send_and_check(8'hFF);
        send_and_check(8'h80);   // 只有最高位为 1
        send_and_check(8'h01);   // 只有最低位为 1

        glitch_check;            // 假起始位过滤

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
        #5000000;   // 5ms 超时保护
        $display("RESULT: FAIL (timeout)");
        $finish;
    end

endmodule
