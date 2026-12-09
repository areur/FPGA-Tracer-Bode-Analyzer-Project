`timescale 1ns/1ps
//Forms the packet to be fed into the UART to be sent to the computer
module uart_sequencer (
    input logic clk,
    input logic rst,
    output  logic [7:0] byte_out
);

    // Common Bytes
    localparam [7:0] CR = 8'b0000_1011;// \r
        //meaning Carriage Return, moves the cursor to the start of the current line
        //needed so ur next line starts at the first entry
    localparam [7:0] LF = 8'b0000_1010;// \n
        //meaning Line Feed, moves the cursor to the next line
        //needed so you dont overwrite the line you just sent
    // \r\n is sent to start a newline at the end of every line
    localparam [15:0] IV   = {8'b0100_1001, 8'b0101_0110};//I,V
    localparam [23:0] FIT  = {8'b0100_0110, 8'b0100_1001, 8'b0101_0100};//F,I,T
    localparam [31:0] BODE = {8'b0100_0010, 8'b0100_1111, 8'b0100_0100, 8'b0100_0101};//B,O,D,E
    localparam [31:0] DONE = {8'b0100_1111, 8'b0100_1111, 8'b0100_1110, 8'b0100_0101};//D,O,N,E
    
    //States
    //Prefix, field, comma, newline
    //Initiatlize modules

    //FSM
    always_ff @(posedge clk) begin
        if (rst) begin: resetLineFSM
            
        end
        else begin: LineFSM
            
        end
    end
endmodule