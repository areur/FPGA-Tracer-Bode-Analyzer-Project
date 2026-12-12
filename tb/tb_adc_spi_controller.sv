// -----------------------------------------------------------------------------
// tb_adc_spi_controller.sv  -- self-checking TB for adc_spi_controller
//   make sim TB=tb_adc_spi_controller
// Checks: every sample matches the model's converted channel and code, the
// channel order per mode, mode switching, and that enable=0 stops conversions.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_adc_spi_controller;
    logic clk = 0, rst = 1, enable = 0, mode = 0;
    logic adc_cs_n, adc_sclk, adc_din, adc_dout;
    logic [11:0] sample;
    logic [2:0]  sample_ch;
    logic        sample_valid, busy;

    always #10 clk = ~clk;   // 50 MHz

    adc_spi_controller dut (
        .clk, .rst, .enable, .mode,
        .adc_cs_n, .adc_sclk, .adc_din, .adc_dout,
        .sample, .sample_ch, .sample_valid, .busy
    );

    adc128s022_model adc (.cs_n(adc_cs_n), .sclk(adc_sclk), .din(adc_din), .dout(adc_dout));

    int errors = 0, n_checked = 0, dropped_first = 0;
    logic [2:0] ch_log [$];

    // Scoreboard: each DUT sample must match the oldest model conversion.
    always @(posedge clk) if (sample_valid) begin
        logic [2:0]  exp_ch;
        logic [11:0] exp_code;
        if (!dropped_first) begin            // DUT drops the first frame after reset
            void'(adc.conv_ch_q.pop_front());
            void'(adc.conv_code_q.pop_front());
            dropped_first = 1;
        end
        if (adc.conv_ch_q.size() == 0) begin
            $display("ERROR t=%0t: sample with no model conversion", $time);
            errors++;
        end else begin
            exp_ch   = adc.conv_ch_q.pop_front();
            exp_code = adc.conv_code_q.pop_front();
            if (sample_ch !== exp_ch || sample !== exp_code) begin
                $display("ERROR t=%0t: got ch%0d %h, expected ch%0d %h",
                         $time, sample_ch, sample, exp_ch, exp_code);
                errors++;
            end
            ch_log.push_back(sample_ch);
            n_checked++;
        end
    end

    task automatic check_order(input string name, input logic [2:0] seq [], input int skip);
        // After 'skip' entries, ch_log must follow seq cyclically from some start.
        int start, bad;
        start = -1;
        bad   = 0;
        for (int j = 0; j < seq.size(); j++) if (ch_log[skip] == seq[j]) start = j;
        if (start < 0) begin
            $display("ERROR: %s first channel %0d not in sequence", name, ch_log[skip]);
            bad = 1;
        end else begin
            for (int i = skip; i < ch_log.size() && !bad; i++)
                if (ch_log[i] !== seq[(start + i - skip) % seq.size()]) begin
                    $display("ERROR: %s order broken at entry %0d (ch%0d)", name, i, ch_log[i]);
                    bad = 1;
                end
        end
        errors += bad;
        if (!bad) $display("%s: %0d samples in order", name, ch_log.size() - skip);
    endtask

    initial begin
        int n_before;
        static logic [2:0] p1 [] = '{3'd2, 3'd3, 3'd4};
        static logic [2:0] p2 [] = '{3'd0, 3'd1};

        repeat (5) @(posedge clk);
        rst <= 0;

        // ---- Phase 1
        mode <= 0; enable <= 1;
        while (n_checked < 30) @(posedge clk);
        check_order("Phase 1", p1, 1);   // entry 0 converted before first address took effect

        // ---- Phase 2 (switch mode mid-run)
        @(posedge clk); mode <= 1;
        ch_log.delete();
        while (ch_log.size() < 30) @(posedge clk);
        check_order("Phase 2", p2, 1);   // first sample after switch is still a Phase 1 channel

        // ---- Stop
        @(posedge clk); enable <= 0;
        while (busy) @(posedge clk);
        repeat (2) @(posedge clk);
        n_before = n_checked;
        repeat (2000) @(posedge clk);
        if (n_checked != n_before || !adc_cs_n) begin
            $display("ERROR: conversions continued after enable=0");
            errors++;
        end

        errors += adc.errors;
        if (errors == 0) $display("PASS: %0d samples checked", n_checked);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #5ms $display("FAIL: timeout"); $finish;
    end
endmodule
