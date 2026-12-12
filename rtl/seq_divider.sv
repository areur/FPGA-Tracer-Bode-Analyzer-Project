`timescale 1ns/1ps
// seq_divider: unsigned division, one quotient bit per clock (shift-and-subtract,
// the same idea as long division on paper).
//   quotient  = dividend / divisor  (rounded down)
//   remainder = dividend % divisor
// Takes W clocks after start. done pulses for 1 clock when the result is ready.
// Dividing by 0 gives quotient = all ones and remainder = dividend (the caller
// should not do that; the fitter checks for it first).
module seq_divider #(
    parameter int W = 64
) (
    input  logic         clk,
    input  logic         rst,       // synchronous, active high
    input  logic         start,     // 1-clock pulse: latch dividend/divisor and begin
    input  logic [W-1:0] dividend,
    input  logic [W-1:0] divisor,
    output logic [W-1:0] quotient,
    output logic [W-1:0] remainder,
    output logic         busy,
    output logic         done       // 1-clock pulse
);
    logic [W-1:0]           dvd;      // dividend bits, shifted out the top one per step
    logic [W-1:0]           dvs;      // latched divisor
    logic [W:0]             rem;      // running remainder (1 extra bit for the compare)
    logic [W-1:0]           quo;      // quotient being built
    logic [$clog2(W+1)-1:0] steps;    // steps left

    // one step: bring down the next dividend bit, subtract the divisor if it fits
    logic [W:0] rem_shift;
    logic       fits;
    assign rem_shift = {rem[W-1:0], dvd[W-1]};
    assign fits      = (rem_shift >= {1'b0, dvs});

    assign busy = (steps != 0);

    always_ff @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            dvd <= '0; dvs <= '0; rem <= '0; quo <= '0; steps <= '0;
            quotient <= '0; remainder <= '0;
        end
        else if (start && !busy) begin
            dvd   <= dividend;
            dvs   <= divisor;
            rem   <= '0;
            quo   <= '0;
            steps <= W[$clog2(W+1)-1:0];
        end
        else if (busy) begin
            dvd   <= dvd << 1;
            rem   <= fits ? (rem_shift - {1'b0, dvs}) : rem_shift;
            quo   <= {quo[W-2:0], fits};
            steps <= steps - 1'b1;
            if (steps == 1) begin   // last step: publish the result
                quotient  <= {quo[W-2:0], fits};
                remainder <= fits ? W'(rem_shift - {1'b0, dvs}) : W'(rem_shift);
                done      <= 1'b1;
            end
        end
    end
endmodule
