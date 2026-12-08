module Debouncer #( 
    parameter time_to_be_stable = 500_000; //500,000 clock cycles w/ a clock speed of 50MHz is 10 ms
) (
    input wire clk,
    input wire rst,
    input wire signal,
    output reg debounce_value //The module will only trigger the button if the debounce value fits into the parameter set.
);

    localparam COUNTER_WIDTH = $clog2(time_to_be_stable+1);

    reg [COUNTER_WIDTH-1:0] db_counter=0;
    always @(posedge clk or posedge rst) begin
        //we want to set in which if button is pressed we set the time in which the systme will trigger a response
        // Comparing the value the amount of time the button is pressed compared to the time to be stable as it see if the difference is long engough for the system to rcongize the button has been pressed
        if (rst) begin
            db_counter <= 0;
            debounce_value <= 0;// restart gives db counter a value before the next block
        end
        
        if (signal!=debounce_value) begin// if value is true than go to this value
            if (db_counter == time_to_be_stable) begin // if counter is eqaul to the valuse set to trigger stablity
                debounce_value <= signal;  The value would approve the signal and will turn on
                db_counter <= 0;
            end
            else begin
                db_counter <= db_counter+1; //if there 
            end
        end 
        else begin  
            db_counter <= 0; 
        end

    end
    // The point of this module is to compare the signal=the buttton being pressed to the debouncer value. The goal is to see if the button has been pressed long enough to get value 1/on.

endmodule