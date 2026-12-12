`timescale 1ns/1ps
// Self-checking testbench for seq_divider: compares against the simulator's own / and %
// for edge cases and 2000 random 64-bit divisions of mixed sizes.
module tb_seq_divider;
    localparam int W = 64;
    logic clk = 0, rst = 1, start = 0;
    always #10 clk = ~clk;
    logic [W-1:0] dividend, divisor, quotient, remainder;
    logic busy, done;

    seq_divider #(.W(W)) dut (.*);

    int errors = 0, n = 0;

    task automatic divide(input logic [W-1:0] a, input logic [W-1:0] b);
        int t = 0;
        @(negedge clk); dividend = a; divisor = b; start = 1;
        @(negedge clk); start = 0;
        while (!done && t < W + 5) begin @(negedge clk); t++; end
        if (!done) begin errors++; $display("FAIL: no done for %0d / %0d", a, b); end
        else if (quotient !== a / b || remainder !== a % b) begin
            errors++;
            if (errors < 10) $display("FAIL: %0d / %0d gave %0d r %0d, expected %0d r %0d",
                                      a, b, quotient, remainder, a / b, a % b);
        end
        n++;
    endtask

    function automatic logic [W-1:0] rand_bits(input int bits);
        logic [W-1:0] v = {$urandom, $urandom};
        if (bits < W) v = v & ((64'd1 << bits) - 1);
        return v;
    endfunction

    initial begin
        repeat (3) @(posedge clk); rst = 0;
        divide(0, 1);
        divide(1, 1);
        divide(100, 7);
        divide(7, 100);
        divide(64'hFFFF_FFFF_FFFF_FFFF, 1);
        divide(64'hFFFF_FFFF_FFFF_FFFF, 64'hFFFF_FFFF_FFFF_FFFF);
        divide(64'd57_000_000_000_000_000, 64'd45_000_000_000);
        for (int i = 0; i < 2000; i++)
            divide(rand_bits(1 + $urandom % 64), rand_bits(1 + $urandom % 64) | 1);
        if (errors == 0) $display("PASS: tb_seq_divider (%0d divisions)", n);
        else             $display("FAIL: tb_seq_divider, %0d error(s)", errors);
        $finish;
    end
endmodule
