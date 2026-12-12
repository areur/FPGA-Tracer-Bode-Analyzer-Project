

// Averager: adds up 16 ADC samples per channel and divides by 16 (shift right 4, rounded)
// Each channel has its own sum and counter, so interleaved samples (ch2, ch3, ch4, ch2...) work
`timescale 1ns/1ps
module Averager (
    input  wire        clk,
    input  wire        rst,       // synchronous, active high (same as uart_tx)
    input  wire        start,     // pulse: clear everything and start a new average
    input  wire        valid,     // high for 1 clock when a new ADC sample is here
    input  wire [11:0] sample,    // ADC value, 12 bits (0-4095)
    input  wire [2:0]  channel,   // which channel the sample came from, 3 bits (0-7)
    output reg  [11:0] avg_ch2,   // average of ch2 (VG)
    output reg  [11:0] avg_ch3,   // average of ch3 (VS)
    output reg  [11:0] avg_ch4,   // average of ch4 (VD)
    output reg         done       // high for 1 clock when all averages are ready
);
    localparam
        SAMPLES = 16,             // how many samples to average
        SHIFT   = 4;              // divide by 16 = shift right 4 (2^4 = 16)
    localparam [15:0]
        ROUND   = 16'd8;          // half of 16, for rounding to nearest

    reg [15:0] sum   [0:7];       // 8 sums, one per channel, 16 bits (max 16*4095 = 65520)
    reg [4:0]  count [0:7];       // 8 counters, 5 bits so they can reach 16
    reg        running;           // 1 while collecting samples, 0 when idle
    integer    i;                 // loop variable for clearing the arrays

    always @(posedge clk) begin
        done <= 1'b0;             // done is low unless set below (1 clock pulse)

        if (rst) begin            // 1st: reset clears everything
            avg_ch2 <= 12'd0;
            avg_ch3 <= 12'd0;
            avg_ch4 <= 12'd0;
            running <= 1'b0;
            for (i = 0; i < 8; i = i + 1) begin
                sum[i]   <= 16'd0;
                count[i] <= 5'd0;
            end
        end
        else if (start) begin     // 2nd: start a new average, clear sums and counters
            running <= 1'b1;
            for (i = 0; i < 8; i = i + 1) begin
                sum[i]   <= 16'd0;
                count[i] <= 5'd0;
            end
        end
        else if (running) begin   // 3rd: only work while running
            // take a sample if this channel still needs more
            if (valid && count[channel] < SAMPLES) begin
                sum[channel]   <= sum[channel] + sample;    // add to this channel's bucket
                count[channel] <= count[channel] + 5'd1;    // one more sample in it
            end

            // all three channels full -> divide and finish
            if (count[2] == SAMPLES && count[3] == SAMPLES && count[4] == SAMPLES) begin
                // sum / 16, rounded to nearest: add half of 16 (= 8) before shifting.
                // (just taking the top 12 bits rounds down, ~0.47 code low on average)
                // No overflow: 16*4095 + 8 = 65528 still fits in 16 bits.
                avg_ch2 <= (sum[2] + ROUND) >> SHIFT;
                avg_ch3 <= (sum[3] + ROUND) >> SHIFT;
                avg_ch4 <= (sum[4] + ROUND) >> SHIFT;
                done    <= 1'b1;               // tell the sweeper the averages are ready
                running <= 1'b0;               // stop until the next start
            end
        end
    end

endmodule
