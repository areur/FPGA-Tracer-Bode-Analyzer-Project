`timescale 1ns/1ps
//Send out rectangular pulses through pwm_out
//which the RC filter averages out to be a certain
//solid voltage level
//PWM Frequency = 50MHz/2^BIT_WIDTH = 195 kHz
module pwm_dac #(
    parameter BIT_WIDTH = 8
) (
    input logic clk,
    input logic rst,
    input logic [BIT_WIDTH-1:0] dutyCycle, 
    /*
        A value representable in BIT_WIDTH that sets the ratio
        of the output voltage from 0 to 3.3
    */
    output logic pwm_out
);
    logic [BIT_WIDTH-1:0] counter, cycleReg;
    always_ff @(posedge clk) begin 
        if (rst) begin
            counter  <= 0;
            cycleReg <= 0;   // start at 0 V instead of unknown until the first wrap
            pwm_out  <= 0;
        end
        else begin
            counter <= counter + 1;
            if (counter == '1) //if counter = 1111... (max value)
                cycleReg <= dutyCycle; //change value at the end of a cycle
            pwm_out <= (counter < cycleReg);
        end
    end
endmodule