`timescale 1ns/1ps
// Self-checking testbench for fitter, against the Python reference model.
//
// python/fit_reference.py makes 27 test curves (example-like, low/high Vt, failure cases,
// 20 random devices with noise), runs the same fit procedure in floating point and writes
// tb/fit_vectors.txt. Regenerate it with:  python3 python/fit_reference.py
//
// For each case this TB loads the points into the RAM, pulses start, waits for done, and
// checks:
//   - fit_ok matches
//   - Vt within 2 mV and Kn within 0.5% of the Python values (the hardware uses a
//     fixed-point square root with 8 fraction bits, Python uses exact floats)
//   - n_fit (points used in the final fit) matches
//   - every sat bit written back to RAM matches Python, except points within 2 mV of the
//     VDS = VGS - Vt edge, where rounding can legitimately go either way
//   - nothing but the sat bit changed in any RAM word
module tb_fitter;
    parameter string VEC_FILE = "../../tb/fit_vectors.txt"; // path from sim/build

    localparam int ADDR_W = 6, VGS_W = 15, ID_W = 17, VDS_W = 15, DW = 48, OUT_W = 20;

    logic clk = 0, rst = 1;
    always #10 clk = ~clk;

    logic start = 0;
    logic [ADDR_W:0] n_points = 0;
    logic [ADDR_W-1:0] ram_addr; logic ram_we; logic [DW-1:0] ram_wdata, ram_rdata;
    logic busy, done, fit_ok;
    logic signed [OUT_W-1:0] vt_mv, kn_uapv2;
    logic [ADDR_W:0] n_fit;

    fitter #(.ADDR_W(ADDR_W)) dut (.*);

    ram #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DW)) ram_i (
        .clk, .write_en(ram_we), .addr(ram_addr), .data_in(ram_wdata), .data_out(ram_rdata));

    int errors = 0;
    logic [DW-1:0] orig [0:63];
    int exp_sat [0:63], checkable [0:63];

    initial begin
        int fd, n_cases, n, e_ok, e_nfit, vgs, id, vds, s, c, t, n_sat_checked;
        real e_vt, e_kn, kn_err;
        string tag;

        fd = $fopen(VEC_FILE, "r");
        if (fd == 0) $fatal(1, "tb_fitter: cannot open %s (run python3 python/fit_reference.py)", VEC_FILE);
        void'($fscanf(fd, "%d", n_cases));

        repeat (3) @(posedge clk); rst = 0;
        repeat (3) @(posedge clk);

        for (int k = 0; k < n_cases; k++) begin
            void'($fscanf(fd, "%s %d %d %f %f %d", tag, n, e_ok, e_vt, e_kn, e_nfit));
            // load the RAM directly
            for (int i = 0; i < 64; i++) ram_i.memory[i] = '0;
            for (int i = 0; i < n; i++) begin
                void'($fscanf(fd, "%d %d %d %d %d", vgs, id, vds, s, c));
                orig[i] = {VGS_W'(vgs), ID_W'(id), VDS_W'(vds), 1'b0};
                ram_i.memory[i] = orig[i];
                exp_sat[i] = s; checkable[i] = c;
            end

            @(negedge clk); n_points = n; start = 1;
            @(negedge clk); start = 0;
            t = 0;
            while (!done && t < 200_000) begin @(negedge clk); t++; end
            if (!done) $fatal(1, "FAIL case %0d: fitter never finished", k);

            kn_err = (e_kn > 0) ? (kn_uapv2 - e_kn) / e_kn * 100.0 : 0.0;
            $display("case %2d: n=%2d  HW fit_ok=%0d Vt=%5d Kn=%7d n_fit=%2d | Python fit_ok=%0d Vt=%8.1f Kn=%9.0f n_fit=%2d  (%0d clocks)",
                     k, n, fit_ok, vt_mv, kn_uapv2, n_fit, e_ok, e_vt, e_kn, e_nfit, t);

            if (fit_ok !== e_ok[0]) begin errors++; $display("  FAIL: fit_ok"); end
            if (e_ok) begin
                if (vt_mv > e_vt + 2.0 || vt_mv < e_vt - 2.0) begin errors++; $display("  FAIL: Vt off by more than 2 mV"); end
                if (kn_err > 0.5 || kn_err < -0.5) begin errors++; $display("  FAIL: Kn off by %0.3f%%", kn_err); end
                if (n_fit !== e_nfit) begin errors++; $display("  FAIL: n_fit"); end
            end

            // RAM: sat bits (only written when the fit worked) and untouched fields
            n_sat_checked = 0;
            for (int i = 0; i < n; i++) begin
                if (ram_i.memory[i][DW-1:1] !== orig[i][DW-1:1]) begin
                    errors++; $display("  FAIL: RAM[%0d] fields changed", i);
                end
                if (!e_ok) begin
                    if (ram_i.memory[i][0] !== 1'b0) begin errors++; $display("  FAIL: RAM[%0d] sat set after a failed fit", i); end
                end
                else if (checkable[i]) begin
                    n_sat_checked++;
                    if (ram_i.memory[i][0] !== exp_sat[i][0]) begin
                        errors++; $display("  FAIL: RAM[%0d] sat = %b, Python says %0d", i, ram_i.memory[i][0], exp_sat[i]);
                    end
                end
            end
            repeat (3) @(negedge clk);
        end
        $fclose(fd);

        if (errors == 0) $display("PASS: tb_fitter (%0d cases match the Python reference)", n_cases);
        else             $display("FAIL: tb_fitter, %0d error(s)", errors);
        $finish;
    end
endmodule
