`timescale 1ns/1ps
// Full-system testbench for TracerBodeAnalyzer (Phase 1 curve trace), with nothing faked
// inside the FPGA design:
//   KEY0 press (through Synchronizer + Debouncer) -> sweep -> ADC over SPI -> averaging ->
//   point_calc -> RAM -> fitter -> output_controller -> uart_sequencer -> uart_tx -> GPIO[7]
//
// Outside the FPGA:
//   - a MOSFET + circuit model (square law with triode region):
//       gate = duty/256 * 3.3 V (RC filter assumed settled), 10 ohm sense resistor,
//       170 ohm drain resistor to 5 V, VD read through a 10k/10k divider
//       device: Vt = 2000 mV, Kn = 111550 uA/V^2 (like the provided example log)
//   - adc_inputs_model answers the SPI bus with those voltages as 12-bit codes
//   - a UART receiver decodes GPIO[7] at 115200 baud, exactly like the PC would
//
// SETTLE_COUNT and the power-on reset are shortened so the run takes seconds, not minutes.
// The KEY debounce (10 ms) is real, so the press is held for 12 ms.
//
// Checks: IV lines in order with rising VGS, the sweep either runs all 32 steps or stops on
// the first point over I_max (30 mA), FIT within the spec's checkpoint limits of the model (Vt 5%, Kn 15%),
// the top points are flagged not saturated, DONE is last, and every line is well formed.
module tb_tracer_system;
    localparam real VREF = 3300.0, VT = 2000.0, KN = 111550.0;   // mV, mV, uA/V^2
    localparam real RS = 10.0, RD = 170.0, VDD = 5000.0;         // ohm, ohm, mV
    localparam int  BIT_NS = 8680;                               // 434 clocks x 20 ns

    logic CLOCK_50 = 0;
    always #10 CLOCK_50 = ~CLOCK_50;

    logic [1:0]  KEY = 2'b11;          // active low, not pressed
    logic [3:0]  SW  = 4'b0000;
    wire  [7:0]  LED;
    wire  [33:0] GPIO;
    wire         ADC_CS_N, ADC_SADDR, ADC_SCLK, ADC_SDAT;

    // unused board connections
    wire [12:0] DRAM_ADDR; wire [1:0] DRAM_BA, DRAM_DQM; wire DRAM_CAS_N, DRAM_CKE, DRAM_CLK, DRAM_CS_N, DRAM_RAS_N, DRAM_WE_N;
    wire [15:0] DRAM_DQ; wire EPCS_ASDO, EPCS_DCLK, EPCS_NCSO, G_SENSOR_CS_N, I2C_SCLK, I2C_SDAT;
    wire [12:0] GPIO_2;

    TracerBodeAnalyzer #(.SETTLE_COUNT(2_000), .POR_BITS(4)) dut (
        .CLOCK_50, .LED, .KEY, .SW,
        .DRAM_ADDR, .DRAM_BA, .DRAM_CAS_N, .DRAM_CKE, .DRAM_CLK, .DRAM_CS_N, .DRAM_DQ, .DRAM_DQM,
        .DRAM_RAS_N, .DRAM_WE_N,
        .EPCS_ASDO, .EPCS_DATA0(1'b0), .EPCS_DCLK, .EPCS_NCSO,
        .G_SENSOR_CS_N, .G_SENSOR_INT(1'b0), .I2C_SCLK, .I2C_SDAT,
        .ADC_CS_N, .ADC_SADDR, .ADC_SCLK, .ADC_SDAT,
        .GPIO_2, .GPIO_2_IN(3'b000), .GPIO, .GPIO_IN(2'b00));

    // ---------------------------------------------------------------- circuit model
    real vg_mv, vs_mv, vd_mv, id_ua;

    function automatic real f_id(input real vgs, input real vds);   // uA
        real vov, v;
        vov = (vgs - VT) / 1000.0; v = vds / 1000.0;
        if (vov <= 0.0) return 0.0;
        if (v >= vov)   return KN / 2.0 * vov * vov;
        return KN * (vov * v - v * v / 2.0);
    endfunction

    // solve ID with VS = ID*RS and VD = VDD - ID*RD (bisection on ID)
    task automatic circuit(input int duty);
        real lo, hi, i;
        vg_mv = duty * VREF / 256.0;
        lo = 0.0; hi = vg_mv / RS * 1000.0;           // uA
        repeat (60) begin
            i = (lo + hi) / 2.0;
            if (f_id(vg_mv - i * RS / 1000.0, VDD - i * (RD + RS) / 1000.0) > i) lo = i; else hi = i;
        end
        id_ua = (lo + hi) / 2.0;
        vs_mv = id_ua * RS / 1000.0;
        vd_mv = VDD - id_ua * RD / 1000.0;
    endtask

    function automatic logic [11:0] code(input real mv);
        real c;
        c = mv / VREF * 4096.0;
        if (c > 4095.0) c = 4095.0;
        if (c < 0.0) c = 0.0;
        return 12'($rtoi(c + 0.5));
    endfunction

    logic [11:0] code_vg = 0, code_vs = 0, code_vd = 0;
    always @(posedge CLOCK_50) begin
        circuit(dut.volt_sweeper.currentDutyCycle);
        code_vg <= code(vg_mv);
        code_vs <= code(vs_mv);
        code_vd <= code(vd_mv / 2.0);                 // 10k/10k divider
    end

    adc_inputs_model adc_chip (
        .cs_n(ADC_CS_N), .sclk(ADC_SCLK), .din(ADC_SADDR), .dout(ADC_SDAT),
        .in0(12'd0), .in1(12'd0), .in2(code_vg), .in3(code_vs), .in4(code_vd),
        .in5(12'd0), .in6(12'd0), .in7(12'd0));

    // ---------------------------------------------------------------- UART receiver on GPIO[7]
    string lines [$];
    string cur = "";
    int    framing_errors = 0;
    initial begin
        logic [7:0] b;
        wait (GPIO[7] === 1'b1);
        forever begin
            @(negedge GPIO[7]);                // start bit
            #(BIT_NS * 3 / 2);                 // middle of data bit 0
            for (int k = 0; k < 8; k++) begin b[k] = GPIO[7]; #(BIT_NS); end
            if (GPIO[7] !== 1'b1) framing_errors++;   // stop bit
            if (b == 8'h0A) begin
                lines.push_back(cur);
                $display("  UART: %s", cur);
                cur = "";
            end
            else if (b != 8'h0D) cur = {cur, string'(b)};
        end
    end

    // ---------------------------------------------------------------- test
    int errors = 0;

    // reads up to 3 comma-separated integers after the first comma; n = -1 if malformed
    task automatic parse_ints(input string s, output int n, output int v0, output int v1, output int v2);
        int i, val, neg, have, vals [3];
        n = 0; i = 0; v0 = 0; v1 = 0; v2 = 0;
        while (i < s.len() && s[i] != ",") i++;
        while (i < s.len() && n < 3 && n >= 0) begin
            i++;                                 // skip ','
            val = 0; neg = 0; have = 0;
            if (i < s.len() && s[i] == "-") begin neg = 1; i++; end
            while (i < s.len() && s[i] >= "0" && s[i] <= "9") begin
                val = val * 10 + (s[i] - "0"); i++; have = 1;
            end
            if (!have) n = -1;                   // malformed number
            else begin
                vals[n] = neg ? -val : val; n++;
                if (i < s.len() && s[i] != ",") n = -1;
            end
        end
        if (n >= 1) v0 = vals[0];
        if (n >= 2) v1 = vals[1];
        if (n >= 3) v2 = vals[2];
    endtask

    initial begin
        int v0, v1, v2;
        int last_over_vgs;
        int n_iv, last_vgs, saw_fit, saw_done, n_unsat_top, t, fit_vt, fit_kn, n_over, n_fields;
        real vt_err, kn_err;
        string s;
        n_iv = 0; last_vgs = -100000; saw_fit = 0; saw_done = 0; n_unsat_top = 0;
        fit_vt = 0; fit_kn = 0; n_over = 0;

        $dumpfile("tb_tracer_system.vcd");
        $dumpvars(1, tb_tracer_system);   // top-level signals only (the full design is huge)

        repeat (100) @(posedge CLOCK_50);
        $display("pressing KEY0 for 12 ms");
        KEY[0] = 1'b0;
        repeat (600_000) @(posedge CLOCK_50);
        KEY[0] = 1'b1;

        // wait for the DONE line (or give up)
        t = 0;
        while (!(lines.size() > 0 && lines[lines.size()-1] == "DONE") && t < 20_000) begin
            #100us; t++;
        end
        #200us;

        // ---------------- check the log ----------------
        foreach (lines[i]) begin
            s = lines[i];
            if (s.substr(0, 2) == "IV,") begin
                if (saw_fit || saw_done) begin errors++; $display("FAIL: IV line after FIT/DONE"); end
                parse_ints(s, n_fields, v0, v1, v2);
                if (n_fields != 3) begin errors++; $display("FAIL: malformed \"%s\"", s); end
                else begin
                    if (v0 <= last_vgs) begin errors++; $display("FAIL: VGS not increasing at \"%s\"", s); end
                    if (v2 != 0 && v2 != 1) begin errors++; $display("FAIL: sat not 0/1 in \"%s\"", s); end
                    if (v1 > 30_000) begin n_over++; last_over_vgs = v0; end
                    last_vgs = v0;
                end
                n_iv++;
            end
            else if (s.substr(0, 3) == "FIT,") begin
                parse_ints(s, n_fields, v0, v1, v2);
                if (n_fields != 2) begin errors++; $display("FAIL: malformed \"%s\"", s); end
                else begin fit_vt = v0; fit_kn = v1; end
                saw_fit = 1;
            end
            else if (s == "DONE") saw_done = 1;
            else begin errors++; $display("FAIL: unexpected line \"%s\"", s); end
        end

        // sat flags of the last few points: the model goes into triode at the top
        for (int i = (lines.size() >= 5 ? lines.size() - 5 : 0); i < lines.size(); i++)
            if (lines[i].substr(0, 2) == "IV,") begin
                parse_ints(lines[i], n_fields, v0, v1, v2);
                if (n_fields == 3 && v2 == 0) n_unsat_top++;
            end

        vt_err = (fit_vt - VT) / VT * 100.0;
        kn_err = (fit_kn - KN) / KN * 100.0;
        $display("summary: %0d IV lines, %0d over I_max, FIT Vt=%0d mV (%0.2f%%) Kn=%0d (%0.2f%%), not saturated near the top: %0d, framing errors: %0d, LED=%b",
                 n_iv, n_over, fit_vt, vt_err, fit_kn, kn_err, n_unsat_top, framing_errors, LED);

        if (!saw_done) begin errors++; $display("FAIL: no DONE line"); end
        else if (lines[lines.size()-1] != "DONE") begin errors++; $display("FAIL: DONE is not the last line"); end
        if (!saw_fit)  begin errors++; $display("FAIL: no FIT line"); end
        if (n_iv < 20) begin errors++; $display("FAIL: only %0d IV lines", n_iv); end
        // Either the sweep ran all 32 steps without reaching I_max, or it stopped on the
        // first point over I_max (which must then be the last IV line). With this model the
        // 170 ohm drain resistor limits ID to ~26 mA, so the full 32 steps are expected.
        if (n_over == 0 && n_iv != 32) begin errors++; $display("FAIL: stopped early (%0d points) without reaching I_max", n_iv); end
        if (n_over > 1) begin errors++; $display("FAIL: %0d points over I_max, the sweep should stop at the first", n_over); end
        if (n_over == 1 && last_vgs != last_over_vgs) begin errors++; $display("FAIL: the point over I_max is not the last one"); end
        if (vt_err > 5.0 || vt_err < -5.0)   begin errors++; $display("FAIL: Vt more than 5%% off"); end
        if (kn_err > 15.0 || kn_err < -15.0) begin errors++; $display("FAIL: Kn more than 15%% off"); end
        if (n_unsat_top == 0) begin errors++; $display("FAIL: expected some non-saturated points at the top"); end
        if (framing_errors != 0) begin errors++; $display("FAIL: UART framing errors"); end
        if (adc_chip.errors != 0) begin errors++; $display("FAIL: ADC model protocol errors"); end
        if (LED[3] !== 1'b1) begin errors++; $display("FAIL: LED3 (fit_ok) is off"); end
        if (LED[2:0] !== 3'b000) begin errors++; $display("FAIL: something still busy, LED[2:0]=%b", LED[2:0]); end

        if (errors == 0) $display("PASS: tb_tracer_system");
        else             $display("FAIL: tb_tracer_system, %0d error(s)", errors);
        $finish;
    end
endmodule
