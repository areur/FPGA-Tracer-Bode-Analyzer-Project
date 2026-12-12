// tb_square_root.sv
// Self-checking testbench for square_root

`timescale 1ns/1ps

module tb_square_root;

    localparam int W  = 16;  
    localparam int FRAC  = 8;    
    localparam int W_RAW = W + 2*FRAC;
    localparam int ROOT_BITS = (W_RAW + 1) / 2;
    localparam int MAX_VEC = 8192;
    localparam int N_SMALL = 1024;   

    logic             clk = 1'b0;
    logic             rst;
    logic             start;
    logic [W-1:0]  b_in;
    logic [ROOT_BITS-1:0] root;
    logic             busy, done;

    always #10 clk = ~clk;   // 50 MHz

    square_root #(.W(W), .FRAC(FRAC)) dut (
        .clk(clk), .rst(rst), .start(start), .b_in(b_in),
        .root(root), .busy(busy), .done(done)
    );

    // vectors: [2k] = input, [2k+1] = expected root
    logic [63:0] vec [0:2*MAX_VEC-1];
    string       vec_file;
    int          n_vec, errors, checks, fd;
    logic [63:0] v_in, v_exp;

    // Independent check: r*r <= X < (r+1)^2
    function automatic bit root_ok(input logic [W-1:0] x, input logic [ROOT_BITS-1:0] r);
        logic [2*ROOT_BITS+1:0] big_x, lo, hi;
        big_x = (2*ROOT_BITS+2)'(x) << (2*FRAC);
        lo    = (2*ROOT_BITS+2)'(r) * (2*ROOT_BITS+2)'(r);
        hi    = ((2*ROOT_BITS+2)'(r) + 1) * ((2*ROOT_BITS+2)'(r) + 1);
        return (lo <= big_x) && (big_x < hi);
    endfunction

    // Run one conversion and check it; expected < 0 means "no Python value"
    task automatic run_one(input logic [W-1:0] x, input longint expected);
        int latency;
        @(negedge clk);
        b_in  = x;
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        b_in  = ~x;          // input should already be latched
        latency = 1;
    
        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        latency += 2;
        while (!done && latency <= ROOT_BITS + 6) begin
            @(negedge clk);
            latency++;
        end
        if (!done) begin
            $display("FAIL x=%0d: no done after %0d clocks", x, latency);
            errors++;
        end else begin
        checks++;
        
        if (latency != ROOT_BITS + 1) begin
            $display("FAIL x=%0d: latency %0d, expected %0d", x, latency, ROOT_BITS + 1);
            errors++;
        end
        if (!root_ok(x, root)) begin
            $display("FAIL x=%0d: root=%0d fails r^2 <= X < (r+1)^2", x, root);
            errors++;
        end
        if (expected >= 0 && root !== expected[ROOT_BITS-1:0]) begin
            $display("FAIL x=%0d: root=%0d, Python says %0d", x, root, expected);
            errors++;
        end
        @(negedge clk);
        if (done) begin
            $display("FAIL x=%0d: done high for more than 1 clock", x);
            errors++;
        end
        end
    endtask

    initial begin
        errors = 0; checks = 0; n_vec = 0;
        rst = 1'b1; start = 1'b0; b_in = '0;
        repeat (3) @(negedge clk);
        rst = 1'b0;

        // Check 1: Python reference vectors 
        if (!$value$plusargs("VECTORS=%s", vec_file))
            vec_file = "../../tb/square_root_vectors.hex";   // make runs in sim/build/
        fd = $fopen(vec_file, "r");
        if (fd != 0) begin
            while (n_vec < MAX_VEC && $fscanf(fd, "%h\n%h\n", v_in, v_exp) == 2) begin
                vec[2*n_vec]   = v_in;
                vec[2*n_vec+1] = v_exp;
                n_vec++;
            end
            $fclose(fd);
        end
        if (n_vec == 0)
            $display("WARNING: no vectors read from %s (run python/square_root_ref.py)", vec_file);
        else
            $display("Read %0d Python vectors from %s", n_vec, vec_file);

        for (int i = 0; i < n_vec; i++)
            run_one(vec[2*i][W-1:0], longint'(vec[2*i+1]));

        // Check 2: exhaustive small inputs, math check only
        for (int x = 0; x < N_SMALL; x++)
            run_one(W'(x), -1);

        //reset in the middle of a conversion 
        @(negedge clk); b_in = 16'd1234; start = 1'b1;
        @(negedge clk); start = 1'b0;
        repeat (4) @(negedge clk);
        rst = 1'b1; @(negedge clk); rst = 1'b0;
        if (busy || done) begin
            $display("FAIL: busy/done not cleared by reset"); errors++;
        end
        run_one(16'd30000, -1);

        if (errors == 0)
            $display("PASS: %0d conversions checked (W=%0d FRAC=%0d, %0d clocks each)",
                     checks, W, FRAC, ROOT_BITS);
        else
            $display("FAIL: %0d errors in %0d conversions", errors, checks);
        $finish;
    end

endmodule