// Feeds interleaved ch2, ch3, ch4 samples and checks the three averages
module tb_Averager;
    reg clk = 0, rst = 1, start = 0, valid = 0;
    reg [11:0] sample = 0;
    reg [2:0]  channel = 0;
    wire [11:0] avg_ch2, avg_ch3, avg_ch4;
    wire done;
    integer n, errors = 0;

    always #10 clk = ~clk;   // 50 MHz

    Averager dut (.clk(clk), .rst(rst), .start(start), .valid(valid), .sample(sample),
        .channel(channel), .avg_ch2(avg_ch2), .avg_ch3(avg_ch3), .avg_ch4(avg_ch4), .done(done));

    task send(input [2:0] ch, input [11:0] val);
        begin
            @(negedge clk); channel = ch; sample = val; valid = 1;
            @(negedge clk); valid = 0;
            @(negedge clk);   // gap between samples like a real ADC
        end
    endtask

    task check(input [11:0] e2, input [11:0] e3, input [11:0] e4);
        begin
            @(posedge done); @(negedge clk);
            if (avg_ch2 !== e2 || avg_ch3 !== e3 || avg_ch4 !== e4) begin
                errors = errors + 1;
                $display("FAIL got %0d %0d %0d expected %0d %0d %0d", avg_ch2, avg_ch3, avg_ch4, e2, e3, e4);
            end else
                $display("PASS ch2=%0d ch3=%0d ch4=%0d", avg_ch2, avg_ch3, avg_ch4);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk); rst = 0;

        // Test 1: constant values, interleaved, plus extra samples that must be ignored
        @(negedge clk); start = 1; @(negedge clk); start = 0;
        fork
            for (n = 0; n < 18; n = n + 1) begin
                send(3'd2, 12'd100); send(3'd3, 12'd4095); send(3'd4, 12'd0);
            end
            check(12'd100, 12'd4095, 12'd0);
        join

        // Test 2: alternating values (mean of 1000 and 2000 = 1500), ch5 samples ignored
        @(negedge clk); start = 1; @(negedge clk); start = 0;
        fork
            for (n = 0; n < 16; n = n + 1) begin
                send(3'd2, (n % 2) ? 12'd2000 : 12'd1000);
                send(3'd5, 12'd999);
                send(3'd3, n * 12'd10);     // 0,10,...,150 -> mean 75
                send(3'd4, 12'd2048);
            end
            check(12'd1500, 12'd75, 12'd2048);
        join

        $display("%0d errors", errors);
        $finish;
    end
endmodule
