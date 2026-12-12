`timescale 1ns/1ps
/*
    Voltage sweeper: steps the gate voltage (through pwm_dac + RC filter) from 0 V
    upward in STEP_COUNT equal steps. At each step it waits for the RC filter to
    settle, asks the averager to start, then waits for point_calc to finish the
    point before deciding whether to keep going.

    RC filter: 10k Resistor & 100nF Capacitor
        tau = RC = 1 ms
        Settling at 10tau = 10 ms = 500,000 clocks at 50 MHz
        PWM Frequency = 50 MHz / 2^BIT_WIDTH = 195 kHz (BIT_WIDTH = 8)
        Ripple ~= 3.3 / (4 * 195kHz * 1ms) = 4 mV p2p

        *** V_OUT = (duty / 2^BIT_WIDTH) * 3.3V ***
            ex. (128/2^8) * 3.3 = 1.65V

    Sweep order (measure first, then step):
        duty = 0, STEP_SIZE, 2*STEP_SIZE, ... , (STEP_COUNT-1)*STEP_SIZE
        STEP_SIZE = 2^BIT_WIDTH / STEP_COUNT (integer division), so the last
        duty is always < 2^BIT_WIDTH and can never overflow.
        ex. BIT_WIDTH = 8, STEP_COUNT = 32 -> STEP_SIZE = 8, duty 0..248 (0..3.2 V)

    Stops after the last step OR as soon as a point has ID > I_MAX_UA.
    The gate is set back to 0 V when the sweep ends.

    States:
        IDLE       : gate at 0 V, waits for button
        SETTLE     : waits SETTLE_COUNT clocks, pulses start_averaging on the way out
        WAIT_POINT : waits for point_calc's point_valid, then checks ID and step count
        DONE_PULSE : one clock, sweep_done is high
*/
module voltage_sweeper #(
    parameter int SETTLE_COUNT = 500_000, // in clock cycles --> 10 ms
    parameter int STEP_COUNT   = 32,      // number of points in the sweep (spec: >= 32)
    parameter int BIT_WIDTH    = 8,       // pwm_dac resolution
    parameter int ID_WIDTH     = 17,      // width of id_ua from point_calc (signed)
    parameter int I_MAX_UA     = 30_000   // stop when ID > I_max (team set C: 30 mA)
) (
    input  logic clk,
    input  logic rst,
    input  logic button,          // 1-clock pulse: debounced KEY0 press (active high here)
    input  logic point_valid,     // 1-clock pulse from point_calc: id_ua is ready for this step
    input  logic signed [ID_WIDTH-1:0] id_ua, // drain current of the point just measured (uA)
    output logic [$clog2(STEP_COUNT)-1:0] stepIndex, // step we're on (debug only; point_calc owns the RAM address)
    output logic sweep_start,     // 1-clock pulse when a new sweep begins (resets point_calc's address)
    output logic start_averaging, // 1-clock pulse to start the averager
    output logic busy,            // high if the sweeper is in action
    output logic sweep_done,      // 1-clock pulse when the sweep is over
    output logic volt_out         // PWM output to the RC filter on the gate
);

    localparam int STEP_SIZE = (2**BIT_WIDTH) / STEP_COUNT;

    // catch bad parameter choices at the start of simulation
    // synthesis translate_off
    initial begin
        if (STEP_COUNT < 2)
            $fatal(1, "voltage_sweeper: STEP_COUNT must be at least 2");
        if (STEP_SIZE < 1)
            $fatal(1, "voltage_sweeper: STEP_COUNT (%0d) is larger than 2^BIT_WIDTH", STEP_COUNT);
        if (SETTLE_COUNT < 1)
            $fatal(1, "voltage_sweeper: SETTLE_COUNT must be at least 1");
    end
    // synthesis translate_on

    // states
    typedef enum logic [1:0] {
        IDLE,
        SETTLE,     // waits for SETTLE_COUNT clocks to let the capacitor settle
        WAIT_POINT, // waits for point_calc to finish this step's point
        DONE_PULSE  // pulse when sweep is done
    } state_t;
    state_t currentState;

    // counters
    logic [$clog2(SETTLE_COUNT+1)-1:0] settleCount;

    // PWM
    logic [BIT_WIDTH-1:0] currentDutyCycle;

    // instantiations
    pwm_dac #(
        .BIT_WIDTH(BIT_WIDTH)
    ) pwm (
        .clk(clk),
        .rst(rst),
        .dutyCycle(currentDutyCycle), // INPUT - duty code, 0 .. 2^BIT_WIDTH-1
        .pwm_out(volt_out)            // OUTPUT - square wave to the RC filter
    );

    // continuous parts
    assign busy       = (currentState != IDLE);
    assign sweep_done = (currentState == DONE_PULSE);

    // Synchronous FSM
    always_ff @(posedge clk) begin
        // pulses are normally off, set to 1 for a single clock below
        start_averaging <= 1'b0;
        sweep_start     <= 1'b0;

        if (rst) begin
            settleCount      <= '0;
            stepIndex        <= '0;
            currentDutyCycle <= '0;
            currentState     <= IDLE;
        end
        else begin
            case (currentState)
                IDLE: begin
                    currentDutyCycle <= '0;
                    if (button) begin
                        settleCount  <= '0;
                        stepIndex    <= '0;
                        sweep_start  <= 1'b1;
                        currentState <= SETTLE; // first point is measured at duty 0 (0 V)
                    end
                end

                SETTLE: begin
                    if (settleCount == SETTLE_COUNT-1) begin
                        settleCount     <= '0;
                        start_averaging <= 1'b1;
                        currentState    <= WAIT_POINT;
                    end
                    else begin
                        settleCount <= settleCount + 1'b1;
                    end
                end

                WAIT_POINT: begin
                    if (point_valid) begin
                        if ((id_ua > I_MAX_UA) || (stepIndex == STEP_COUNT-1)) begin
                            currentDutyCycle <= '0; // turn the gate off at the end of the sweep
                            currentState     <= DONE_PULSE;
                        end
                        else begin
                            currentDutyCycle <= currentDutyCycle + STEP_SIZE[BIT_WIDTH-1:0];
                            stepIndex        <= stepIndex + 1'b1;
                            currentState     <= SETTLE;
                        end
                    end
                end

                DONE_PULSE: begin
                    currentState <= IDLE;
                end

                default: currentState <= IDLE; // undefined state -> back to idle
            endcase
        end
    end
endmodule
