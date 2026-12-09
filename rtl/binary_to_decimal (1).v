`timescale 1ns/1ps
// binary_to_decimal: turns 12-bit b_in (0-4095) into decimal and sends the ASCII digits
// Handshake is the same valid/ready as uart_tx (byte taken on any edge where valid && ready)
// Only sends the number, uart_sequencer adds the prefix, commas and \r\n
module binary_to_decimal (
    input wire clk,
    input wire rst, // synchronous, active high (same as uart_tx)
    input wire start, // pulse to start converting b_in
    input wire [11:0] b_in, // 12 bits to match the ADC
    input wire ready, // uart_tx ready (passed through the sequencer)
    output reg [15:0] bcd, // 4 digits {Thousands, Hundres, Tens, Ones}
    output wire [7:0] data, // ASCII char -> uart_tx data
    output wire valid, // -> uart_tx valid
    output reg done // high for 1 clock after the last digit is taken

);
localparam
        idle = 3'd0,
        Add3= 3'd1,
        shift= 3'd2,
        Done = 3'd3,
        Send = 3'd4;

        reg[2:0] state; // Track what state the FSM is in
        reg[27:0] shift_reg; // [27:24] Thousands [23:20] Hundres [19:16] Tens [15:12] Ones [11:0] b_in
        reg [3:0] bit_cnt; // count how many bits that has be shifted
        reg [1:0] digit; // which digit is being sent 0=Thousands 1=Hundres 2=Tens 3=Ones

        // ASCII digit = '0' (8'h30) + the BCD digit
        assign data = (digit == 2'd0) ? 8'h30 + bcd[15:12] : // Thousands
                      (digit == 2'd1) ? 8'h30 + bcd[11:8]  : // Hundres
                      (digit == 2'd2) ? 8'h30 + bcd[7:4]   : // Tens
                                        8'h30 + bcd[3:0];    // Ones
        assign valid = (state == Send); // asks uart_tx to send data while in Send

        always @(posedge clk) begin // synchronous reset same as uart_tx
            if(rst) begin
                state <= idle;
                shift_reg <= 28'd0; // witdh state so system can advoid width mis matching
                bit_cnt <= 4'd0;
                bcd <= 16'd0;
                done <= 1'b0;
                digit <= 2'd0;
            end
        else begin
        case(state)
        idle: begin
            done <= 1'b0; // ensures it returens to low before each run
            if(start) begin
                shift_reg <={16'd0,b_in}; // 16 BCD bits on top of the 12 bits of b_in
                bit_cnt <= 4'd0; // resets bt_cnt to 0
                state <= Add3; // moves over to the next clock edge

            end

        end
    Add3: begin// look at each 4 digits if 5 or over it adds 3
        if(shift_reg[15:12] >= 4'd5) shift_reg [15:12] <= shift_reg[15:12] + 4'd3; // Ones
        if(shift_reg[19:16] >= 4'd5) shift_reg [19:16] <= shift_reg[19:16] + 4'd3; //Tens
        if(shift_reg[23:20] >= 4'd5) shift_reg [23:20] <= shift_reg[23:20] + 4'd3; //Hundres
        if(shift_reg[27:24] >= 4'd5) shift_reg [27:24] <= shift_reg[27:24] + 4'd3; //Thousands
        state<= shift; // sends shift to the next clock edge
    end
   shift: begin
    shift_reg <=shift_reg<< 1; //shift all 28 bits left be 1
    if(bit_cnt ==4'd11) // 12 vales 12 shifts 0-11
    begin
        state <= Done;
    end else begin // If the first time is no enough circle back through
        bit_cnt <=bit_cnt +4'd1;
        state <= Add3;
    end
    end
Done: begin
    bcd <=shift_reg [27:12];// moves the BCD form shift_reg to bcd output
    // skip leading zeros, Ones is always sent so 0 prints "0"
    if(shift_reg[27:24] != 4'd0) digit <= 2'd0; // start at Thousands
    else if(shift_reg[23:20] != 4'd0) digit <= 2'd1; // start at Hundres
    else if(shift_reg[19:16] != 4'd0) digit <= 2'd2; // start at Tens
    else digit <= 2'd3; // only Ones
    state <= Send;
end
    Send: begin
        if(ready) begin // valid is high so uart_tx takes the char on this edge
            if(digit == 2'd3) begin // Ones was the last digit
                done <= 1'b1;
                state <= idle; // reture back to clock edge
            end else begin
                digit <= digit + 2'd1; // next digit, waits here until ready is back
            end
        end
    end
    default: state <= idle;
        endcase
        end
        end
endmodule
