//==============================================================================
// 文件名  : tb_pulse_sync.v
// 项目    : 07_pulse_sync 自检测试平台
// 说明    : 两个不同频率的时钟 (10ns / 14ns，非整数比)，在源域发一拍脉冲，
//           检查目的域是否一一对应地输出、每次宽度是否正好一个 clk_b 周期。
//           同时验证：没有脉冲输入时不会有输出；复位期间输出为 0。
// 运行    : iverilog -g2005 -o sim.out rtl/pulse_sync.v tb/tb_pulse_sync.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_pulse_sync;

    localparam integer CLKA_PERIOD = 10;   // 100MHz
    localparam integer CLKB_PERIOD = 14;   // 约 71.4MHz，和 clk_a 不是整数比

    reg  clk_a   = 1'b0;
    reg  clk_b   = 1'b0;
    reg  rst_a_n = 1'b0;
    reg  rst_b_n = 1'b0;
    reg  pulse_a = 1'b0;
    wire pulse_b;

    integer errors = 0;
    integer checks = 0;

    pulse_sync dut (
        .clk_a   (clk_a),
        .rst_a_n (rst_a_n),
        .clk_b   (clk_b),
        .rst_b_n (rst_b_n),
        .pulse_a (pulse_a),
        .pulse_b (pulse_b)
    );

    always #(CLKA_PERIOD / 2) clk_a = ~clk_a;
    always #(CLKB_PERIOD / 2) clk_b = ~clk_b;

    //------------------------------------------------------------------
    // 目的域计数：每来一个脉冲记一次，同时检查脉冲宽度
    //------------------------------------------------------------------
    integer cnt_b    = 0;
    time    t_rise   = 0;
    integer width_bad = 0;

    always @(posedge pulse_b) begin
        if (rst_b_n) begin              // 复位期间的不定态不算脉冲
            cnt_b  = cnt_b + 1;
            t_rise = $time;
        end
    end

    always @(negedge pulse_b) begin
        if (rst_b_n) begin
            checks = checks + 1;
            if (($time - t_rise) != CLKB_PERIOD) begin
                width_bad = width_bad + 1;
                errors    = errors + 1;
                $display("[%0t] ERROR: pulse_b 宽度 = %0dns, 期望 %0dns",
                         $time, $time - t_rise, CLKB_PERIOD);
            end
        end
    end

    //------------------------------------------------------------------
    // 在源时钟域发一个宽度正好为 1 个 clk_a 周期的脉冲
    //------------------------------------------------------------------
    task send_pulse_a(input integer gap);
        begin
            @(negedge clk_a);
            pulse_a = 1'b1;
            @(negedge clk_a);
            pulse_a = 1'b0;
            repeat (gap) @(negedge clk_a);   // 两个脉冲之间的间隔
        end
    endtask

    //------------------------------------------------------------------
    // 等待目的域把已经发出的脉冲都消化完
    //------------------------------------------------------------------
    task drain_b(input integer n);
        begin
            repeat (n) @(posedge clk_b);
        end
    endtask

    integer k;
    integer before;

    //------------------------------------------------------------------
    // 激励
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_pulse_sync.vcd");
        $dumpvars(0, tb_pulse_sync);

        $display("==================================================");
        $display(" 07_pulse_sync : clk_a=%0dns, clk_b=%0dns", CLKA_PERIOD, CLKB_PERIOD);
        $display("==================================================");

        // 1. 复位期间输出必须是 0
        rst_a_n = 1'b0;
        rst_b_n = 1'b0;
        repeat (5) @(posedge clk_b);
        checks = checks + 1;
        if (pulse_b !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位期间 pulse_b 应为 0", $time);
        end

        rst_a_n = 1'b1;
        rst_b_n = 1'b1;
        repeat (5) @(posedge clk_b);

        // 2. 空闲时不应该有输出
        before = cnt_b;
        drain_b(50);
        checks = checks + 1;
        if (cnt_b != before) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 没有输入脉冲却输出了 pulse_b", $time);
        end

        // 3. 发 6 个间隔宽松的脉冲，应该一一对应
        before = cnt_b;
        for (k = 0; k < 6; k = k + 1)
            send_pulse_a(20);            // 间隔 20 个 clk_a 周期 = 200ns
        drain_b(50);
        checks = checks + 1;
        if (cnt_b - before != 6) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 发 6 个脉冲, 目的域收到 %0d 个",
                     $time, cnt_b - before);
        end

        // 4. 再发 4 个靠得近一些的脉冲（间隔 40ns，仍然大于 2 个 clk_b 周期）
        before = cnt_b;
        for (k = 0; k < 4; k = k + 1)
            send_pulse_a(4);
        drain_b(50);
        checks = checks + 1;
        if (cnt_b - before != 4) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 发 4 个密脉冲, 目的域收到 %0d 个",
                     $time, cnt_b - before);
        end

        // 5. 收尾，确认没有多余的脉冲
        before = cnt_b;
        drain_b(100);
        checks = checks + 1;
        if (cnt_b != before) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 事务结束后又出现了 %0d 个多余脉冲",
                     $time, cnt_b - before);
        end

        $display("----------------------------------------------");
        $display(" 目的域共收到脉冲 = %0d, 检查项 = %0d, 错误 = %0d",
                 cnt_b, checks, errors);
        if (errors == 0)
            $display("RESULT: PASS");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $display("----------------------------------------------");
        $finish;
    end

    initial begin
        #100000;   // 100us 超时保护
        $display("RESULT: FAIL (timeout)");
        $finish;
    end

endmodule
