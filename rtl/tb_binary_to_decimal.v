`timescale 1ns/1ps
// Tests binary_to_decimal wired straight into the provided uart_tx
module tb;
    reg clk = 0, rst = 1, start = 0;
    reg [11:0] b_in = 0;
    wire [15:0] bcd;
    wire [7:0] data;
    wire valid, ready, done, tx;
    integer i, errors = 0;
    reg [31:0] got, exp;
    reg [7:0] d3, d2, d1, d0;

    always #5 clk = ~clk;

    binary_to_decimal dut (.clk(clk), .rst(rst), .start(start), .b_in(b_in),
        .ready(ready), .bcd(bcd), .data(data), .valid(valid), .done(done));

    // small CLKS_PER_BIT (10) so the sim is quick
    uart_tx #(.CLK_HZ(100), .BAUD(10)) TX (.clk(clk), .rst(rst),
        .data(data), .valid(valid), .ready(ready), .tx(tx));

    // record every byte uart_tx accepts
    always @(posedge clk) if (valid && ready) got <= {got[23:0], data};

    initial begin
        repeat (3) @(negedge clk); rst = 0;
        for (i = 0; i < 4096; i = i + 1) begin
            got = 0;
            @(negedge clk); b_in = i; start = 1;
            @(negedge clk); start = 0;
            @(posedge done); @(negedge clk);
            d3 = 8'h30 + i/1000; d2 = 8'h30 + (i/100)%10; d1 = 8'h30 + (i/10)%10; d0 = 8'h30 + i%10;
            if (i >= 1000)     exp = {d3, d2, d1, d0};
            else if (i >= 100) exp = {8'h00, d2, d1, d0};
            else if (i >= 10)  exp = {16'h0000, d1, d0};
            else               exp = {24'h000000, d0};
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0d: got %h exp %h", i, got, exp);
            end
            if (i==0 || i==7 || i==42 || i==255 || i==1000 || i==4095) $display("%3d -> \"%0s\"", i, got);
            wait (ready); // let the last byte finish before the next value
        end
        $display("%0d / 4096 values wrong", errors);
        $finish;
    end
endmodule
