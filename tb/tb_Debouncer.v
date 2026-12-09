`timescale 1ns/1ps
module tb_Debouncer ();
reg tclk,trst,tsignal;
wire tdebounce_value

    //Part 1: instantiate the module 

    Debouncer #(
        .Parameter time_to_be_stable(500_000 // name then value
    );
    ) DUT ( //device under test
        .clk(tclk),
        .rst(trst),
        .signal(tsignal)'
        .debounce_value(tdebounce_value);
    );

    //Part 2: Setup clock and anything else u need

integer i;
inital begin
    clk=0;
    for (i=0 ;i< 2_000_000 ;i=i+1 ) 
    #1 tclk= !tclk;
end
inital begin
    trst = 1; 
    tsignal = 0; // turn on the reset switch. simulated switch button/signal is not pressed
    #50;
    
    trst = 0; // resets the debouncers
    #50;

end

    //Part 3: inital block and testbench logic


endmodule