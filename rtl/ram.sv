`timescale 1ns / 1ps
module ram #(
    parameter ADDR_WIDTH = 6, //6-bit address --> 64 locations
    parameter DATA_WIDTH = 48 // 48-bit data width
) (
    input wire clk,
    input wire write_en,
    input wire [ADDR_WIDTH-1:0] addr,
    input wire [DATA_WIDTH-1:0] data_in,
    output reg [DATA_WIDTH-1:0] data_out
);

    localparam ADDR_LOCATIONS = 1 << ADDR_WIDTH;                    // Shifts for every bit
    reg [DATA_WIDTH-1:0] memory [0:ADDR_LOCATIONS-1];               //producing the correct power of two
    //2^ADDR_WIDTH locations

    always @(posedge clk) begin 
        //synchronous write
        if (write_en) begin
            memory[addr] <= data_in;
        end

        //synchronous read
        data_out <= memory[addr];
    end
endmodule