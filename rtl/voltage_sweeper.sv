`timescale 1ns/1ps
/*
        Given a 10k Resistor & 100nF Capacitor in the RC circuit
        tau = RC = 1 ms
        Settling at 10tau = 10ms
        PWM Frequency = 195 kHz
        Ripple is 3.3/(4*195kHz * 1ms) = 4mV p2p

        *** V_OUT = (duty / 2^BIT_WIDTH) * 3.3V ***
            ex. (128/2^8) * 3.3 = 1.65V
    */
module voltage_sweeper #(
    parameter SETTLE_COUNT = 500_000,//in clock cycles --> 10ms
    parameter STEP_COUNT = 32
) (
    input logic clk,
    input logic rst,
    input logic button, //KEY0, starts sweep
    input logic averaging_done,//external signal (from point_and_fit) telling sweeper that averaging is done
    output logic [$clog2(STEP_COUNT)-1:0] stepIndex, //stores the step were on, helps provide which point to write to in the RAM
    output logic start_averaging, //pulse to start averaging
    output logic busy,//high if the sweeper is in action
    output logic sweep_done, //pulse
    output logic volt_out //voltage out the sweeper
);

    localparam BIT_WIDTH = 8;
    localparam STEP_SIZE = ((2^BIT_WIDTH)/STEP_COUNT);
    //state enums
    localparam [2:0] IDLE = 3'd0;
    localparam [2:0] SET_LEVEL = 3'd1; //triggers pwm to set voltage to new level
    localparam [2:0] SETTLE = 3'd2; //waits here for SETTLE_TIME to let capacitors settle, pulse to start averaging on the way out
    localparam [2:0] WAIT_AVG = 3'd3; //waits here for point_and_fit to get its info before checking ID and continuing
    localparam [2:0] DONE_PULSE = 3'd4; //pulse when sweep is done
    

    //counters
    logic [$clog2(SETTLE_COUNT+1)-1:0] settleCount;


    //registers
    // STATE MACHINE
    logic [2:0] currentState;

    //PWM
    logic [BIT_WIDTH-1:0] currentDutyCycle;

    //instantiations 
    pwm_dac #( 
        .BIT_WIDTH(BIT_WIDTH)
    ) pwm (
        .clk(clk),
        .rst(rst),
        .dutyCycle(currentDutyCycle), //amount of clockcycles before the value of the wave flips 1 <--> 0 
        .pwm_out(volt_out) //output square wave
    );

    //continuous parts
    assign busy = (currentState != IDLE);
    assign sweep_done = (currentState == DONE_PULSE);

    //Synchronous FSM
    always_ff @(posedge clk) begin
        //normally off

        if (rst) begin
            settleCount <= 0;
            stepIndex <= 0;

            currentDutyCycle <= 0;
            currentState <= IDLE;
        end
        else begin
            case (currentState)
                IDLE: begin
                    currentDutyCycle <= 0;
                    if (button) begin: startSweep
                        settleCount <= 0;
                        stepIndex <= 0;

                        currentState <= SET_LEVEL;
                    end
                end
                SET_LEVEL: begin
                    currentDutyCycle <= currentDutyCycle + STEP_SIZE;
                    stepIndex <= stepIndex + 1; 
                    currentState <= SETTLE;
                end
                SETTLE: begin
                    if (settleCount == (SETTLE_COUNT-1)) begin //go to next step
                        currentState <= WAIT_AVG;
                        start_averaging <= 1;
                        settleCount <= 0;
                    end
                    else begin
                        currentState <= SETTLE;
                        settleCount <= settleCount + 1;
                    end
                end
                WAIT_AVG: begin
                    start_averaging <= 0;
                    if (averaging_done) begin
                        if (stepIndex == STEP_COUNT-1) begin
                            currentState <= DONE_PULSE;
                            currentDutyCycle <= 0; //turn the voltage off at end of sweep
                        end
                        else begin
                            currentState <= SET_LEVEL;
                        end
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