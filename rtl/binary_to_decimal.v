`timescale 1ns/1ps
// binary_to_decimal: turns a W-bit signed b_in into decimal and sends the ASCII characters
// (a '-' first if negative, then the digits)
// Handshake is the same valid/ready as uart_tx (byte taken on any edge where valid && ready)
// Only sends the number, uart_sequencer adds the prefix, commas and \r\n
module binary_to_decimal #(
    parameter W      = 20,  // signed input width (20 bits -> -524,288 .. 524,287)
    parameter DIGITS = 6    // BCD digits needed for 2^(W-1) = 524,288
)(
    input  wire          clk,
    input  wire          rst,    // synchronous, active high (same as uart_tx)
    input  wire          start,  // pulse to start converting b_in
    input  wire signed [W-1:0] b_in,  // already-calculated value, two's complement
    input  wire          ready,  // uart_tx ready (routed through the sequencer)
    output wire [7:0]    data,   // ASCII char -> uart_tx data
    output wire          valid,  // -> uart_tx valid
    output wire          busy,   // high from start until the last digit is taken
    output reg           done    // high for 1 clock after the last digit is taken
);
    localparam SR_W = 4*DIGITS + W;   // BCD digits on top of the input bits
    localparam DW   = $clog2(DIGITS);
    localparam CW   = $clog2(W);

    localparam [2:0] IDLE = 3'd0, ADD3 = 3'd1, SHIFT = 3'd2, PICK = 3'd3, SIGN = 3'd4, SEND = 3'd5;

    reg [2:0]       state;
    reg [SR_W-1:0]  shift_reg;   // [SR_W-1:W] BCD digits, [W-1:0] magnitude bits
    reg             neg;         // input was negative: send '-' first
    reg [CW-1:0]    bit_cnt;     // shifts done so far
    reg [DW-1:0]    digit;       // digit being sent, DIGITS-1 = most significant
    reg [SR_W-1:0]  tmp;         // scratch for the add-3 step
    integer         i, msd;      // loop index, most significant nonzero digit

    // BCD digits are the top 4*DIGITS bits once all W shifts are done
    wire [3:0] cur_bcd = shift_reg[W + 4*digit +: 4];

    assign data  = (state == SIGN) ? 8'h2D            // ASCII '-'
                                   : 8'h30 + cur_bcd; // ASCII '0' + digit
    assign valid = (state == SIGN) || (state == SEND);
    assign busy  = (state != IDLE);

    always @(posedge clk) begin
        if (rst) begin
            state     <= IDLE;
            shift_reg <= {SR_W{1'b0}};
            bit_cnt   <= {CW{1'b0}};
            digit     <= {DW{1'b0}};
            neg       <= 1'b0;
            done      <= 1'b0;
        end else begin
            done <= 1'b0;                          // 1-clock pulse
            case (state)
                IDLE: if (start) begin
                    // convert the magnitude; -2^(W-1) still fits as an unsigned W-bit value
                    neg       <= b_in[W-1];
                    shift_reg <= {{(4*DIGITS){1'b0}}, (b_in[W-1] ? -b_in : b_in)};
                    bit_cnt   <= {CW{1'b0}};
                    state     <= ADD3;
                end

                ADD3: begin                        // add 3 to every digit that is 5 or more
                    tmp = shift_reg;
                    for (i = 0; i < DIGITS; i = i + 1)
                        if (tmp[W + 4*i +: 4] >= 4'd5)
                            tmp[W + 4*i +: 4] = tmp[W + 4*i +: 4] + 4'd3;
                    shift_reg <= tmp;
                    state     <= SHIFT;
                end

                SHIFT: begin
                    shift_reg <= shift_reg << 1;
                    if (bit_cnt == W - 1) state <= PICK;     // W shifts done
                    else begin
                        bit_cnt <= bit_cnt + 1'b1;
                        state   <= ADD3;
                    end
                end

                PICK: begin                        // skip leading zeros; ones digit always sent
                    msd = 0;
                    for (i = 1; i < DIGITS; i = i + 1)
                        if (shift_reg[W + 4*i +: 4] != 4'd0) msd = i;
                    digit <= msd[DW-1:0];
                    state <= neg ? SIGN : SEND;
                end

                SIGN: if (ready) state <= SEND;    // '-' taken, now the digits

                SEND: if (ready) begin             // valid is high, so uart_tx takes data now
                    if (digit == 0) begin
                        done  <= 1'b1;
                        state <= IDLE;
                    end else
                        digit <= digit - 1'b1;
                end

                default: state <= IDLE;
            endcase
        end
    end
endmodule
