//==============================================================================
// 文件名  : tb_spi_master.v
// 项目    : 03_spi_master 自检测试平台
// 说明    : 在 testbench 里实现一个行为级 SPI 从机(Mode 0)：
//             · CS 下降沿装载要回送的数据
//             · SCLK 上升沿采样 MOSI
//             · SCLK 下降沿移出下一位到 MISO
//           做两次完整传输，检查发送数据、接收数据、时钟周期、片选时序。
// 运行    : iverilog -g2005 -o sim.out rtl/spi_master.v tb/tb_spi_master.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_spi_master;

    localparam integer CLK_DIV = 4;
    localparam integer DATA_W  = 8;

    reg        clk    = 1'b0;
    reg        rst_n  = 1'b0;
    reg        start  = 1'b0;
    reg  [7:0] tx_data = 8'h00;

    wire       sclk;
    wire       cs_n;
    wire       mosi;
    wire       done;
    wire       busy;
    wire [7:0] rx_data;

    //------------------------- 从机模型 -------------------------
    wire       miso;
    reg  [7:0] slv_tx;      // 从机发送移位寄存器
    reg  [7:0] slv_rx;      // 从机接收移位寄存器
    reg  [7:0] slv_reply;   // 本次要回送的数据
    integer    rises;       // 本次传输的 SCLK 上升沿个数

    assign miso = slv_tx[7];

    initial begin
        slv_tx    = 8'hFF;
        slv_rx    = 8'h00;
        slv_reply = 8'h00;
        rises     = 0;
    end

    always @(negedge cs_n) begin
        slv_tx <= slv_reply;
        slv_rx <= 8'h00;
        rises  <= 0;
    end

    always @(posedge sclk) begin
        if (!cs_n) begin
            slv_rx <= {slv_rx[6:0], mosi};   // 上升沿采样 MOSI
            rises  <= rises + 1;
        end
    end

    always @(negedge sclk) begin
        if (!cs_n) begin
            slv_tx <= {slv_tx[6:0], 1'b0};   // 下降沿移出下一位
        end
    end

    //------------------------- 被测模块 -------------------------
    spi_master #(
        .CLK_DIV (CLK_DIV),
        .DATA_W  (DATA_W)
    ) dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .start   (start),
        .tx_data (tx_data),
        .sclk    (sclk),
        .cs_n    (cs_n),
        .mosi    (mosi),
        .miso    (miso),
        .rx_data (rx_data),
        .done    (done),
        .busy    (busy)
    );

    always #5 clk = ~clk;   // 100MHz

    //------------------------- 检查用变量 -----------------------
    integer errors = 0;
    integer checks = 0;
    integer cyc    = 0;
    integer last_rise = -1;
    integer period = 0;
    integer period_checks = 0;
    reg     sclk_d = 1'b0;

    // 每个 SCLK 周期应当正好是 2*CLK_DIV 个 clk
    always @(negedge clk) begin
        cyc = cyc + 1;
        if (cs_n === 1'b1) begin
            last_rise = -1;
        end
        if (sclk !== sclk_d) begin
            if ((sclk === 1'b1) && (cs_n === 1'b0)) begin
                if (last_rise >= 0) begin
                    period = cyc - last_rise;
                    period_checks = period_checks + 1;
                    if (period !== 2 * CLK_DIV) begin
                        errors = errors + 1;
                        $display("[%0t] ERROR: SCLK 周期 = %0d 拍, 期望 %0d 拍",
                                 $time, period, 2 * CLK_DIV);
                    end
                end
                last_rise = cyc;
            end
            sclk_d = sclk;
        end
    end

    //------------------------------------------------------------------
    // 一次完整传输：发送 tdata，期望收回报文 reply
    //------------------------------------------------------------------
    task transfer(input [7:0] tdata, input [7:0] reply);
        begin
            slv_reply = reply;

            @(negedge clk);
            checks = checks + 1;
            if ((cs_n !== 1'b1) || (busy !== 1'b0) || (sclk !== 1'b0)) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 空闲状态不对 (cs_n=%b busy=%b sclk=%b)",
                         $time, cs_n, busy, sclk);
            end
            tx_data = tdata;
            start   = 1'b1;

            @(negedge clk);
            start = 1'b0;

            // 传输期间 busy 必须为 1、cs_n 必须为 0
            @(negedge clk);
            checks = checks + 1;
            if ((busy !== 1'b1) || (cs_n !== 1'b0)) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 传输中应 busy=1/cs_n=0 (busy=%b cs_n=%b)",
                         $time, busy, cs_n);
            end

            @(posedge done);
            @(negedge clk);

            checks = checks + 1;
            if (rx_data !== reply) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 主机收到 %02h, 期望 %02h", $time, rx_data, reply);
            end

            checks = checks + 1;
            if (slv_rx !== tdata) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 从机收到 %02h, 期望 %02h", $time, slv_rx, tdata);
            end

            checks = checks + 1;
            if (rises !== 8) begin
                errors = errors + 1;
                $display("[%0t] ERROR: SCLK 上升沿 = %0d 个, 期望 8 个", $time, rises);
            end

            checks = checks + 1;
            if ((cs_n !== 1'b1) || (busy !== 1'b0) || (sclk !== 1'b0)) begin
                errors = errors + 1;
                $display("[%0t] ERROR: 传输结束后状态不对 (cs_n=%b busy=%b sclk=%b)",
                         $time, cs_n, busy, sclk);
            end

            // done 只应保持一个周期
            @(negedge clk);
            checks = checks + 1;
            if (done !== 1'b0) begin
                errors = errors + 1;
                $display("[%0t] ERROR: done 应只持续 1 个时钟", $time);
            end
        end
    endtask

    //------------------------------------------------------------------
    // 激励
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_spi_master.vcd");
        $dumpvars(0, tb_spi_master);

        $display("==================================================");
        $display(" 03_spi_master : CLK_DIV=%0d, SCLK 周期=%0d 拍, Mode 0 / MSB first",
                 CLK_DIV, 2 * CLK_DIV);
        $display("==================================================");

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        transfer(8'hA5, 8'h3C);
        transfer(8'h00, 8'h81);
        transfer(8'hFF, 8'h00);

        $display("----------------------------------------------");
        checks = checks + period_checks;
        $display(" 检查项 = %0d (含 %0d 次时钟周期检查), 错误 = %0d", checks, period_checks, errors);
        if (errors == 0)
            $display("RESULT: PASS");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $display("----------------------------------------------");
        $finish;
    end

    initial begin
        #200000;
        $display("RESULT: FAIL (timeout)");
        $finish;
    end

endmodule
