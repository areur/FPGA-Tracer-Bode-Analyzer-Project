`timescale 1ns/1ps
//Forms a single line to be fed into the UART to be sent to the computer
module uart_sequencer #(
    parameter FIELD_WIDTH = 20 //bit-width of each SIGNED field (number)
) (
    input  logic clk,
    input  logic rst,

    input logic start,
    input logic [1:0] line_type,
    input logic signed [FIELD_WIDTH-1:0] fields [0:2],

    output logic busy,
    output logic line_done,

    input logic tx_ready,
    output logic tx_valid,
    output logic [7:0] byte_out
);

    // Common Bytes
    localparam [7:0] ASCII_CR = 8'b0000_1101;// \r
        //meaning Carriage Return, moves the cursor to the start of the current line
        //needed so ur next line starts at the first entry
    localparam [7:0] ASCII_LF = 8'b0000_1010;// \n
        //meaning Line Feed, moves the cursor to the next line
        //needed so you dont overwrite the line you just sent
    // \r\n is sent to start a newline at the end of every line
    localparam [0:23] IV   = "IV,";
    localparam [0:31] FIT  = "FIT,";
    localparam [0:39] BODE = "BODE,";
    localparam [0:31] DONE = "DONE";
    localparam [7:0] ASCII_COMMA = ",";
    
    //LineType Enums
    localparam [1:0] LT_IV = 2'd0;
    localparam [1:0] LT_FIT = 2'd1;
    localparam [1:0] LT_BODE = 2'd2;
    localparam [1:0] LT_DONE = 2'd3;

    //States
    //Idle, Prefix, field, comma, CR, LF, DONE_PULSE
    localparam [2:0] IDLE = 3'd0; //Wait here until theres smth to send
    localparam [2:0] PREFIX = 3'd1;//Sends the prefix text (IV, FIT, BODE, DONE etc)
    localparam [2:0] FIELD_START = 3'd2;//Loads the number onto b2d and starts it
    localparam [2:0] FIELD_WAIT = 3'd3;//in this state as the b2d converter converts digit by digit
    localparam [2:0] SEND_COMMA = 3'd4;//Sends a comma & goes to the next number
    localparam [2:0] CR = 3'd5; //Sends "\r"
    localparam [2:0] LF = 3'd6; //Sends "\n"
    localparam [2:0] DONE_PULSE = 3'd7;
    
    //registers
    logic [2:0] charIndex; //counts what character in the Prefix we're on
    logic [1:0] fieldIndex; //counts which field is being sent
    
    logic [2:0] currentState = IDLE; 
    logic signed [FIELD_WIDTH-1:0] fields_latch [0:2];
    logic [1:0] linetype_latch;

    logic signed [FIELD_WIDTH-1:0] currentbinNumber; //holds the current binary number being converted
    
    //regs for the binary-to-decimal module
    logic b2d_start, b2d_ready, b2d_valid, b2d_busy, b2d_done;
    logic [7:0] b2d_data;

    //combinational 
    logic handshake;
    assign handshake = (tx_ready && tx_valid);
    
    //outputs
    assign busy = (currentState != IDLE);
    assign line_done = (currentState == DONE_PULSE);

    //lookup tables
    logic [2:0] prefix_len;
    always_comb begin
        case (linetype_latch)
            LT_IV: prefix_len = 3'd3;//IV,
            LT_FIT: prefix_len = 3'd4; //FIT,
            LT_BODE: prefix_len = 3'd5; //BODE,
            default: prefix_len = 3'd4; //DONE
        endcase
    end

    logic [7:0] currentPrefixChar;
    always_comb begin
        case (linetype_latch)
            LT_IV: currentPrefixChar = IV[charIndex*8 +: 8] ;//IV,
            LT_FIT: currentPrefixChar = FIT[charIndex*8 +: 8] ; //FIT,
            LT_BODE: currentPrefixChar = BODE[charIndex*8 +: 8]; //BODE,
            default: currentPrefixChar = DONE[charIndex*8 +: 8]; //DONE
            //+: --> indexed part-select, picks a part of a bus starting at the LHS and as long as the RHS
            //vector[start +: width]
            //IV[2*8 +: 8] --> IV[16:23]
        endcase
    end

    logic [1:0] numOfFields;
    always_comb begin
        case (linetype_latch)
            LT_IV: numOfFields = 2'd3;//IV,
            LT_FIT: numOfFields = 2'd2; //FIT,
            LT_BODE: numOfFields = 2'd3; //BODE,
            default: numOfFields = 2'd0; //DONE
        endcase
    end

    //Initiatlize modules
    binary_to_decimal #(
        .W(FIELD_WIDTH),
        .DIGITS(6)
    ) num (
        .clk(clk),
        .rst(rst),
        .start(b2d_start), //pulse to start the conversion
        .b_in(currentbinNumber), //binary signed number
        .ready(b2d_ready), //uart_tx ready
        .data(b2d_data), //ASCII data out
        .valid(b2d_valid), //uart_tx valid
        .busy(b2d_busy), //high as long as converter is in work
        .done(b2d_done) //high pulse when converter is done
    );

    //Combinational (Moore) FSM
    //Simply sends the current byte (8 bits) to the UART constantly
    always_comb begin
        //resets
        tx_valid = 1'b0;
        byte_out = 0;
        b2d_ready = 1'b0;
        case (currentState)
            PREFIX: begin //send the prefix characters, sequential iterates each one
                tx_valid = 1;
                byte_out = currentPrefixChar;
            end
            SEND_COMMA: begin //send the comma
                tx_valid = 1;
                byte_out = ASCII_COMMA;
            end
            FIELD_WAIT: begin //sends each digit byte to the tx
                tx_valid = b2d_valid; //when the b2d converter finishes then the tx will acknowledge byte_out
                byte_out = b2d_data;
                b2d_ready = tx_ready;
            end
            CR: begin //sends \r
                tx_valid = 1;
                byte_out = ASCII_CR;
            end
            LF: begin //sends \n
                tx_valid = 1;
                byte_out = ASCII_LF;
            end
            default: begin //IDLE, FIELD_START, DONE_PULSE
                tx_valid = 0;
                byte_out = 0; 
            end
        endcase
    end


    //Sequential FSM
    always_ff @(posedge clk) begin
        //always occuring
        b2d_start <= 0;
        if (rst) begin: resetLineFSM
            currentState <= IDLE;
            charIndex <= 0;
            fieldIndex <= 0;
        end
        else begin: LineFSM
            //default stuff
            case (currentState)
                IDLE: begin
                    if (start) begin
                        //latching
                        fields_latch[0] <= fields[0];
                        fields_latch[1] <= fields[1];
                        fields_latch[2] <= fields[2];

                        linetype_latch <= line_type;
                        
                        //indexes
                        charIndex <= 0;
                        fieldIndex <= 0;

                        currentState <= PREFIX;
                    end
                end
                PREFIX: begin
                    if (handshake) begin
                        if (charIndex == (prefix_len-3'b1))
                            currentState <= (numOfFields == 0) ? CR : FIELD_START;
                            //if numberOfFields = 0 then we skip to CRLF, else we start a field
                        else
                            charIndex <= charIndex + 1;
                    end
                end
                FIELD_START: begin
                    currentbinNumber <= fields_latch[fieldIndex];
                    b2d_start <= 1;
                    currentState <= FIELD_WAIT;
                end
                FIELD_WAIT: begin
                    if (b2d_done)
                        currentState <= (fieldIndex == (numOfFields-1)) ? CR : SEND_COMMA;
                        //if fieldIndex is at the last field then go to CR, else place a comma
                end
                SEND_COMMA: begin
                    if (handshake) begin
                        fieldIndex <= fieldIndex + 1;
                        currentState <= FIELD_START;
                    end
                end
                CR: begin
                    if (handshake) begin
                        currentState <= LF;
                    end
                end
                LF: begin
                    if (handshake) begin
                        currentState <= DONE_PULSE;
                    end
                end
                DONE_PULSE: begin
                    currentState <= IDLE;
                end 
                default: currentState <= IDLE; //if the FSM goes to an undefined state, send it to idle
            endcase
        end
    end
endmodule