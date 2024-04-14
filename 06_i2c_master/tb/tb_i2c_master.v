//==============================================================================
// 文件名  : tb_i2c_master.v
// 项目    : 06_i2c_master 自检测试平台
// 说明    : 用一个行为级从机模型挂在总线上，完成一次"写一个字节"的事务，
//           然后检查：
//             1) 是否出现了 START 和 STOP 条件；
//             2) 总线上收到的第 1 个字节 == {地址, 0}，第 2 个字节 == 待写数据；
//             3) 从机给出 ACK、主机 ack_err 保持 0；
//             4) busy 回到 0 且 done 只出现一拍；
//             5) SCL 周期是否等于 4 个 1/4 周期，即目标频率。
//           SDA 用 tri1 模拟上拉电阻，主机只在 sda_oe=1 时拉低。
// 运行    : iverilog -g2005 -o sim.out rtl/i2c_master.v tb/tb_i2c_master.v && vvp sim.out
//==============================================================================
`timescale 1ns / 1ps

module tb_i2c_master;

    localparam integer CLK_FREQ = 50_000_000;
    localparam integer SCL_FREQ = 100_000;
    localparam integer QTR      = CLK_FREQ / (SCL_FREQ * 4);   // 1/4 个 SCL 周期 = 125
    localparam integer SCL_T    = 4 * QTR * 20;                // SCL 周期 (ns) = 10000

    localparam [6:0] DEV_ADDR = 7'h50;
    localparam [7:0] WR_BYTE  = 8'hA5;

    reg        clk      = 1'b0;
    reg        rst_n    = 1'b0;
    reg        start    = 1'b0;
    reg  [6:0] dev_addr = DEV_ADDR;
    reg  [7:0] wr_data  = WR_BYTE;
    wire       scl;
    tri1       sda;                 // 总线上拉：没有驱动时为 1
    wire       busy;
    wire       done;
    wire       ack_err;

    integer errors = 0;
    integer checks = 0;

    i2c_master #(
        .CLK_FREQ (CLK_FREQ),
        .SCL_FREQ (SCL_FREQ)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (start),
        .dev_addr (dev_addr),
        .wr_data  (wr_data),
        .scl      (scl),
        .sda      (sda),
        .busy     (busy),
        .done     (done),
        .ack_err  (ack_err)
    );

    always #10 clk = ~clk;   // 50MHz

    //------------------------------------------------------------------
    // 从机模型：SCL 上升沿采样 SDA（MSB 先到），第 9 个时钟回 ACK
    //------------------------------------------------------------------
    reg        slave_ack = 1'b0;    // 1 = 从机把 SDA 拉低
    assign sda = slave_ack ? 1'b0 : 1'bz;

    integer    sbit      = 0;       // 当前字节已收到几位
    reg        in_ack    = 1'b0;    // 处于 ACK 位
    reg [7:0]  s_shift   = 8'h00;
    reg [7:0]  rx_byte0  = 8'h00;
    reg [7:0]  rx_byte1  = 8'h00;
    integer    byte_cnt  = 0;
    integer    good_ack  = 0;
    reg        start_seen = 1'b0;
    reg        stop_seen  = 1'b0;

    always @(posedge scl) begin
        if (rst_n) begin
            if (in_ack) begin
                if (sda == 1'b0) good_ack = good_ack + 1;   // 从机确实应答了
            end else if (sbit < 8) begin
                s_shift <= {s_shift[6:0], sda};             // MSB 先到
                sbit    <= sbit + 1;
            end
        end
    end

    always @(negedge scl) begin
        if (rst_n) begin
            if (!in_ack && sbit == 8) begin
                in_ack    <= 1'b1;      // 进入 ACK 位
                slave_ack <= 1'b1;      // 把 SDA 拉低表示应答
            end else if (in_ack) begin
                in_ack    <= 1'b0;      // ACK 位结束，释放总线
                slave_ack <= 1'b0;
                sbit      <= 0;
                if (byte_cnt == 0) rx_byte0 <= s_shift;
                else               rx_byte1 <= s_shift;
                byte_cnt  <= byte_cnt + 1;
            end
        end
    end

    //------------------------------------------------------------------
    // START / STOP 条件检测
    //------------------------------------------------------------------
    always @(negedge sda) begin
        if (rst_n && scl === 1'b1) begin
            start_seen <= 1'b1;         // SCL 高时 SDA 下降 = START
            sbit       <= 0;
            in_ack     <= 1'b0;
            slave_ack  <= 1'b0;
        end
    end

    always @(posedge sda) begin
        if (rst_n && scl === 1'b1) begin
            stop_seen <= 1'b1;          // SCL 高时 SDA 上升 = STOP
        end
    end

    //------------------------------------------------------------------
    // SCL 周期测量
    //------------------------------------------------------------------
    integer scl_edges = 0;
    time    scl_t0    = 0;
    time    scl_period = 0;

    always @(posedge scl) begin
        if (rst_n) begin
            scl_edges = scl_edges + 1;
            if (scl_edges == 2) scl_t0 = $time;
            if (scl_edges == 3) scl_period = $time - scl_t0;
        end
    end

    //------------------------------------------------------------------
    // done 脉冲宽度检查（应该只有一拍 = 20ns）
    //------------------------------------------------------------------
    integer done_cnt  = 0;
    time    done_rise = 0;

    always @(posedge done) begin
        done_cnt  = done_cnt + 1;
        done_rise = $time;
    end

    //------------------------------------------------------------------
    // 激励
    //------------------------------------------------------------------
    initial begin
        $dumpfile("tb_i2c_master.vcd");
        $dumpvars(0, tb_i2c_master);

        $display("==================================================");
        $display(" 06_i2c_master : CLK_FREQ=%0d, SCL_FREQ=%0d, 1/4 周期 %0d 个时钟",
                 CLK_FREQ, SCL_FREQ, QTR);
        $display(" 地址 = %02h, 待写数据 = %02h", {DEV_ADDR, 1'b0}, WR_BYTE);
        $display("==================================================");

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        checks = checks + 1;
        if (scl !== 1'b1 || busy !== 1'b0 || done !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 复位后应为 scl=1, busy=0, done=0", $time);
        end
        rst_n = 1'b1;
        repeat (5) @(negedge clk);

        // 发起一次写事务
        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;

        checks = checks + 1;
        if (busy !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: start 之后 busy 应为 1", $time);
        end

        wait (done === 1'b1);
        @(negedge clk);
        checks = checks + 1;
        if (busy !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: done 之后 busy 应为 0", $time);
        end

        // 等停止位彻底结束
        repeat (10) @(negedge clk);

        checks = checks + 1;
        if (!start_seen) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 总线上没有出现 START 条件", $time);
        end

        checks = checks + 1;
        if (!stop_seen) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 总线上没有出现 STOP 条件", $time);
        end

        checks = checks + 1;
        if (byte_cnt != 2) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 从机收到 %0d 个字节, 期望 2 个", $time, byte_cnt);
        end

        checks = checks + 1;
        if (rx_byte0 !== {DEV_ADDR, 1'b0}) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 地址帧 = %02h, 期望 %02h",
                     $time, rx_byte0, {DEV_ADDR, 1'b0});
        end

        checks = checks + 1;
        if (rx_byte1 !== WR_BYTE) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 数据帧 = %02h, 期望 %02h", $time, rx_byte1, WR_BYTE);
        end

        checks = checks + 1;
        if (good_ack != 2) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 从机只应答了 %0d 次, 期望 2 次", $time, good_ack);
        end

        checks = checks + 1;
        if (ack_err !== 1'b0) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 从机正常应答时 ack_err 不应置 1", $time);
        end

        checks = checks + 1;
        if (done_cnt != 1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: done 出现了 %0d 次, 期望 1 次", $time, done_cnt);
        end

        checks = checks + 1;
        if (scl_period != SCL_T) begin
            errors = errors + 1;
            $display("[%0t] ERROR: SCL 周期 = %0dns, 期望 %0dns",
                     $time, scl_period, SCL_T);
        end

        checks = checks + 1;
        if (scl !== 1'b1) begin
            errors = errors + 1;
            $display("[%0t] ERROR: 事务结束后 SCL 应回到高电平", $time);
        end

        $display("----------------------------------------------");
        $display(" SCL 周期 = %0dns (%0d kHz), 检查项 = %0d, 错误 = %0d",
                 scl_period, 1000000 / scl_period, checks, errors);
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
