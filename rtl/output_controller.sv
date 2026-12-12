`timescale 1ns/1ps
/*
    output_controller: after the fit, sends the curve-trace results over UART, one line at
    a time, through uart_sequencer:
        IV,<vgs_mV>,<id_uA>,<sat>     one line per point in RAM, in sweep order
        FIT,<vt_mV>,<kn_uA_per_V2>
        DONE
    It reads each RAM word, unpacks {vgs, id, vds, sat}, puts the numbers on field0-2,
    pulses seq_start, and waits for the sequencer's line_done before the next line.
    It does no number formatting or serial timing (uart_sequencer + uart_tx do that).

    If the fit failed (fit_ok = 0) the fitter reports Vt = Kn = 0, so the FIT line is
    "FIT,0,0" and the TA script still sees a complete log.

    BODE lines: not handled yet. The Bode controller can either get its own path into the
    sequencer or this module can get a BODE state later (line_type 2).

    RAM: single port, synchronous read. This module only drives ram_addr while busy is
    high; the top level muxes the port. It never writes.

    Timing: one IV line is ~17 bytes x 86.8 us = ~1.5 ms, so 32 points take ~50 ms.
*/
module output_controller #(
    parameter int ADDR_W      = 6,
    parameter int VGS_W       = 15,  // RAM word fields: {vgs, id, vds, sat}
    parameter int ID_W        = 17,
    parameter int VDS_W       = 15,
    parameter int FIELD_WIDTH = 20   // uart_sequencer field width
) (
    input  logic clk,
    input  logic rst,
    input  logic start,                          // 1-clock pulse: fit done, send everything
    input  logic [ADDR_W:0] n_points,            // points stored in RAM

    // fit results (held by the fitter)
    input  logic signed [FIELD_WIDTH-1:0] vt_mv,
    input  logic signed [FIELD_WIDTH-1:0] kn_uapv2,

    // RAM read port (only meaningful while busy)
    output logic [ADDR_W-1:0]         ram_addr,
    input  logic [VGS_W+ID_W+VDS_W:0] ram_rdata,

    // uart_sequencer
    output logic seq_start,                      // 1-clock pulse: send a line
    output logic [1:0] seq_line_type,            // 0 = IV, 1 = FIT, 2 = BODE, 3 = DONE
    output logic signed [FIELD_WIDTH-1:0] field0,
    output logic signed [FIELD_WIDTH-1:0] field1,
    output logic signed [FIELD_WIDTH-1:0] field2,
    input  logic seq_done,                       // sequencer's line_done (1-clock pulse)

    output logic busy,                           // high while sending
    output logic done                            // 1-clock pulse after the DONE line
);
    // line types (same numbers as uart_sequencer)
    localparam [1:0] LT_IV   = 2'd0;
    localparam [1:0] LT_FIT  = 2'd1;
    localparam [1:0] LT_DONE = 2'd3;

    // bit positions in the RAM word
    localparam int VDS_LSB = 1;
    localparam int ID_LSB  = 1 + VDS_W;
    localparam int VGS_LSB = 1 + VDS_W + ID_W;

    logic signed [VGS_W-1:0] rd_vgs;
    logic signed [ID_W-1:0]  rd_id;
    logic                    rd_sat;
    assign rd_vgs = ram_rdata[VGS_LSB +: VGS_W];
    assign rd_id  = ram_rdata[ID_LSB  +: ID_W];
    assign rd_sat = ram_rdata[0];

    //State Enums
    localparam [2:0] IDLE      = 3'd0;
    localparam [2:0] IV_READ   = 3'd1; // put the point's address on the RAM
    localparam [2:0] IV_WAIT   = 3'd2; // RAM read latency
    localparam [2:0] IV_LOAD   = 3'd3; // unpack the word, start the IV line
    localparam [2:0] IV_SEND   = 3'd4; // wait for the line to finish
    localparam [2:0] FIT_SEND  = 3'd5; // FIT line
    localparam [2:0] DONE_SEND = 3'd6; // DONE line
    localparam [2:0] FINISH    = 3'd7; // done pulse

    //registers
    logic [2:0]      currentState;
    logic [ADDR_W:0] count, idx;
    logic            line_started;     // the current FIT/DONE line has been started

    assign busy = (currentState != IDLE);

    //synchronous FSM
    always_ff @(posedge clk) begin
        // pulses are normally off
        seq_start <= 1'b0;
        done      <= 1'b0;

        if (rst) begin
            currentState  <= IDLE;
            count         <= '0;
            idx           <= '0;
            line_started  <= 1'b0;
            ram_addr      <= '0;
            seq_line_type <= LT_IV;
            field0 <= '0; field1 <= '0; field2 <= '0;
        end
        else begin
            case (currentState)
                IDLE: begin
                    if (start) begin
                        count        <= n_points;
                        idx          <= '0;
                        line_started <= 1'b0;
                        currentState <= (n_points == 0) ? FIT_SEND : IV_READ;
                    end
                end

                // ---------------------------------------------- one IV line per point
                IV_READ: begin
                    ram_addr     <= idx[ADDR_W-1:0];
                    currentState <= IV_WAIT;
                end
                IV_WAIT: currentState <= IV_LOAD;   // RAM reads ram_addr on this edge
                IV_LOAD: begin
                    seq_line_type <= LT_IV;
                    field0        <= FIELD_WIDTH'(rd_vgs);           // sign-extended
                    field1        <= FIELD_WIDTH'(rd_id);
                    field2        <= {{(FIELD_WIDTH-1){1'b0}}, rd_sat};
                    seq_start     <= 1'b1;
                    currentState  <= IV_SEND;
                end
                IV_SEND: begin
                    if (seq_done) begin
                        if (idx == count - 1'b1) currentState <= FIT_SEND;
                        else begin
                            idx          <= idx + 1'b1;
                            currentState <= IV_READ;
                        end
                    end
                end

                // ---------------------------------------------- FIT line
                FIT_SEND: begin
                    if (!line_started) begin
                        seq_line_type <= LT_FIT;
                        field0        <= vt_mv;
                        field1        <= kn_uapv2;
                        field2        <= '0;
                        seq_start     <= 1'b1;
                        line_started  <= 1'b1;
                    end
                    else if (seq_done) begin
                        line_started <= 1'b0;
                        currentState <= DONE_SEND;
                    end
                end

                // ---------------------------------------------- DONE line
                DONE_SEND: begin
                    if (!line_started) begin
                        seq_line_type <= LT_DONE;
                        field0 <= '0; field1 <= '0; field2 <= '0;
                        seq_start    <= 1'b1;
                        line_started <= 1'b1;
                    end
                    else if (seq_done) begin
                        line_started <= 1'b0;
                        currentState <= FINISH;
                    end
                end

                FINISH: begin
                    done         <= 1'b1;
                    currentState <= IDLE;
                end

                default: currentState <= IDLE;
            endcase
        end
    end
endmodule
