
`timescale 1ns/1ps
module square_root #(
    parameter W    = 16, // width of b_in
    parameter FRAC = 8   // fractional bits in root
)(
    input wire clk,
    input wire rst, 
    input wire start, // start on b_in
    input wire [W-1:0] b_in, // unsigned number to take the square root of
    output reg [(W+2*FRAC+1)/2-1:0] root, 
    output wire busy, 
    output reg done 
);
localparam
        W_RAW = W + 2*FRAC, // b_in with 2*FRAC zeros added on the right
        W_RAD = W_RAW + (W_RAW % 2), // made even, 2 bits are used per step
        ROOT_BITS = W_RAD / 2, // bits in root = number of steps
        W_REM = ROOT_BITS + 2; // width of remainder

localparam
        idle = 1'd0,
        Calc = 1'd1;

        reg state; // Track what state the FSM is in
        reg [W_RAD-1:0] shift_reg; // b_in and the added zeros, shifts left 2 bits per step
        reg [W_REM-1:0] rem; // remainder
        reg [ROOT_BITS-1:0] root_reg; // root being built, 1 bit per step
        reg [$clog2(ROOT_BITS+1)-1:0] bit_cnt; // how many steps are left

        // one step: bring down the next 2 bits, try subtracting (root_reg*4 + 1)
        wire [W_REM-1:0] rem_shift = {rem[W_REM-3:0], shift_reg[W_RAD-1:W_RAD-2]};
        wire [W_REM-1:0] trial = {root_reg, 2'b01};
        wire fits = (rem_shift >= trial); // 1 = next root bit is 1

        assign busy = (state == Calc);

        always @(posedge clk) begin
            if(rst) begin
                state <= idle;
                shift_reg <= {W_RAD{1'b0}};
                rem <= {W_REM{1'b0}};
                root_reg <= {ROOT_BITS{1'b0}};
                bit_cnt <= 0;
                root <= {ROOT_BITS{1'b0}};
                done <= 1'b0;
            end else begin
                done <= 1'b0; // only high for 1 clock
                case(state)
                idle: begin
                    if(start) begin
                        shift_reg <= {{(W_RAD-W_RAW){1'b0}}, b_in, {(2*FRAC){1'b0}}};
                        rem <= {W_REM{1'b0}};
                        root_reg <= {ROOT_BITS{1'b0}};
                        bit_cnt <= ROOT_BITS;
                        state <= Calc;
                    end
                end
                Calc: begin
                    shift_reg <= shift_reg << 2; // next 2 bits move to the top
                    if(fits) begin
                        rem <= rem_shift - trial;
                        root_reg <= {root_reg[ROOT_BITS-2:0], 1'b1};
                    end else begin
                        rem <= rem_shift;
                        root_reg <= {root_reg[ROOT_BITS-2:0], 1'b0};
                    end
                    bit_cnt <= bit_cnt - 1'b1;
                    if(bit_cnt == 1) begin // last step
                        root <= {root_reg[ROOT_BITS-2:0], fits};
                        done <= 1'b1;
                        state <= idle;
                    end
                end
                default: state <= idle;
                endcase
            end
        end
endmodule
