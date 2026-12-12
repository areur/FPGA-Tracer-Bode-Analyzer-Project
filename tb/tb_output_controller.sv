`timescale 1ns/1ps
// Self-checking testbench for output_controller, with the real uart_sequencer,
// binary_to_decimal and uart_tx (uart_tx sped up to 8 clocks per bit so the test is short).
// Every byte uart_tx accepts (valid && ready) is collected into lines, and each line must
// match the expected text exactly, including "\015\n".
//
// Test 1: 5 points (negative VGS, zero ID, a large ID, sat 0 and 1) + FIT + DONE
// Test 2: a full 64-point RAM
// Test 3: no points at all -> only FIT and DONE
module tb_output_controller;
    localparam int ADDR_W = 6, VGS_W = 15, ID_W = 17, VDS_W = 15, DW = 48, FW = 20;

    logic clk = 0, rst = 1;
    always #10 clk = ~clk;

    logic start = 0;
    logic [ADDR_W:0] n_points = 0;
    logic signed [FW-1:0] vt_mv = 0, kn_uapv2 = 0;
    logic [ADDR_W-1:0] ram_addr; logic [DW-1:0] ram_rdata;
    logic seq_start; logic [1:0] seq_line_type;
    logic signed [FW-1:0] field0, field1, field2;
    logic seq_busy, seq_done, busy, done;
    logic signed [FW-1:0] seq_fields [0:2];
    logic tx_ready, tx_valid, tx; logic [7:0] tx_byte;

    output_controller #(.ADDR_W(ADDR_W)) dut (
        .clk, .rst, .start, .n_points, .vt_mv, .kn_uapv2, .ram_addr, .ram_rdata,
        .seq_start, .seq_line_type, .field0, .field1, .field2, .seq_done, .busy, .done);

    assign seq_fields[0] = field0;
    assign seq_fields[1] = field1;
    assign seq_fields[2] = field2;

    uart_sequencer #(.FIELD_WIDTH(FW)) seq (
        .clk, .rst, .start(seq_start), .line_type(seq_line_type), .fields(seq_fields),
        .busy(seq_busy), .line_done(seq_done), .tx_ready(tx_ready), .tx_valid(tx_valid), .byte_out(tx_byte));

    uart_tx #(.CLK_HZ(50_000_000), .BAUD(6_250_000)) utx (
        .clk, .rst, .data(tx_byte), .valid(tx_valid), .ready(tx_ready), .tx(tx));

    ram #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DW)) ram_i (
        .clk, .write_en(1'b0), .addr(ram_addr), .data_in('0), .data_out(ram_rdata));

    // ---------------- collect lines ----------------
    string lines [$];
    string cur = "";
    always @(posedge clk) if (tx_valid && tx_ready) begin
        cur = {cur, string'(tx_byte)};
        if (tx_byte == 8'h0A) begin lines.push_back(cur); cur = ""; end
    end

    int errors = 0;
    string expected [$];

    function automatic logic [DW-1:0] word(input int vgs, input int id, input int vds, input int sat);
        return {VGS_W'(vgs), ID_W'(id), VDS_W'(vds), 1'(sat)};
    endfunction

    task automatic add_point(input int i, input int vgs, input int id, input int vds, input int sat);
        ram_i.memory[i] = word(vgs, id, vds, sat);
        expected.push_back($sformatf("IV,%0d,%0d,%0d\015\n", vgs, id, sat));
    endtask

    task automatic run(input string name, input int n, input int vt, input int kn);
        int t = 0;
        expected.push_back($sformatf("FIT,%0d,%0d\015\n", vt, kn));
        expected.push_back("DONE\015\n");
        lines.delete();
        @(negedge clk); n_points = n; vt_mv = vt; kn_uapv2 = kn; start = 1;
        @(negedge clk); start = 0;
        while (!done && t < 5_000_000) begin @(negedge clk); t++; end
        if (!done) begin errors++; $display("FAIL %s: never finished", name); end
        if (lines.size() != expected.size()) begin
            errors++; $display("FAIL %s: %0d lines, expected %0d", name, lines.size(), expected.size());
        end
        for (int i = 0; i < lines.size() && i < expected.size(); i++)
            if (lines[i] != expected[i]) begin
                errors++;
                $display("FAIL %s line %0d: got \"%s\" expected \"%s\"", name, i,
                         lines[i].substr(0, lines[i].len() - 3), expected[i].substr(0, expected[i].len() - 3));
            end
        if (busy) begin errors++; $display("FAIL %s: still busy", name); end
        if (lines.size() > 0)
            $display("%s: %0d lines, first \"%s\", last \"%s\"", name, lines.size(),
                     lines[0].substr(0, lines[0].len() - 3),
                     lines[lines.size()-1].substr(0, lines[lines.size()-1].len() - 3));
        expected.delete();
    endtask

    initial begin
        repeat (3) @(posedge clk); rst = 0;
        repeat (3) @(posedge clk);

        // ---- Test 1 ----
        add_point(0, -1, 0, 5000, 1);
        add_point(1, 1810, 515, 4900, 1);
        add_point(2, 2675, 19800, 1630, 1);
        add_point(3, 2754, 25412, 675, 0);
        add_point(4, 2833, 33318, 120, 0);
        run("5 points", 5, 2079, 111550);

        // ---- Test 2: full RAM ----
        for (int i = 0; i < 64; i++) add_point(i, i * 51, (i * 997) % 65536, 5000 - i * 10, i % 2);
        run("64 points", 64, -15, 524287);

        // ---- Test 3: nothing stored ----
        run("0 points", 0, 0, 0);

        if (errors == 0) $display("PASS: tb_output_controller");
        else             $display("FAIL: tb_output_controller, %0d error(s)", errors);
        $finish;
    end
endmodule
