// ============================================================================
// uart_tx.v  -  PROVIDED MODULE (do not modify)
// MOSFET Curve Tracer / Bode Analyzer final project
//
// 8N1 UART transmitter: 1 start bit, 8 data bits (LSB first), 1 stop bit,
// no parity. Default 115200 baud from the DE0-Nano's 50 MHz clock.
//
// Handshake (valid/ready):
//   - A byte is accepted on any rising clock edge where valid && ready.
//   - ready is high while the transmitter is idle and drops the cycle after
//     a byte is accepted. It returns high when the stop bit has finished.
//   - Holding valid high with new data the moment ready returns sends bytes
//     back to back.
//   - data only needs to be stable on the accepting edge; it is copied
//     internally.
//
// Timing:
//   CLKS_PER_BIT = round(CLK_HZ / BAUD) = 434 at 50 MHz / 115200,
//   a baud error of about 0.01%. One byte takes 10 * CLKS_PER_BIT cycles,
//   about 86.8 us, so one 20-character line takes about 1.7 ms.
//
// Wiring: tx goes to the RX pin of a 3.3 V USB-to-UART adapter. Connect the
// adapter's GND to the DE0-Nano's GND. Never connect a 5 V adapter.
// ============================================================================
`timescale 1ns/1ps
module uart_tx #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200
)(
    input  wire       clk,
    input  wire       rst,     // synchronous, active high
    input  wire [7:0] data,    // byte to send
    input  wire       valid,   // request to send `data`
    output wire       ready,   // high when a new byte can be accepted
    output reg        tx       // serial output, idles high
);

    localparam integer CLKS_PER_BIT = (CLK_HZ + BAUD / 2) / BAUD;
    localparam integer CW           = $clog2(CLKS_PER_BIT);

    reg          busy;
    reg [8:0]    shreg;      // data bits then the stop bit, shifted out LSB first
    reg [3:0]    bits_left;  // bits still to send after the current one
    reg [CW-1:0] baud_cnt;   // cycles elapsed in the current bit

    assign ready = ~busy;

    always @(posedge clk) begin
        if (rst) begin
            busy      <= 1'b0;
            tx        <= 1'b1;
            shreg     <= 9'h1FF;
            bits_left <= 4'd0;
            baud_cnt  <= {CW{1'b0}};
        end else if (!busy) begin
            tx <= 1'b1;
            if (valid) begin
                busy      <= 1'b1;
                tx        <= 1'b0;            // start bit begins now
                shreg     <= {1'b1, data};    // stop bit above the data bits
                bits_left <= 4'd9;            // 8 data bits + 1 stop bit
                baud_cnt  <= {CW{1'b0}};
            end
        end else if (baud_cnt == CLKS_PER_BIT - 1) begin
            baud_cnt <= {CW{1'b0}};
            if (bits_left == 4'd0) begin
                busy <= 1'b0;                 // stop bit finished; tx is already 1
            end else begin
                tx        <= shreg[0];
                shreg     <= {1'b1, shreg[8:1]};
                bits_left <= bits_left - 4'd1;
            end
        end else begin
            baud_cnt <= baud_cnt + 1'b1;
        end
    end

endmodule
