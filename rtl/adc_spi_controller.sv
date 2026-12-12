// -----------------------------------------------------------------------------
// adc_spi_controller.sv
// SPI controller for the ADC128S022 on the DE0-Nano (TracerBodeAnalyzer)
//
// - Single 50 MHz clock domain. SCLK is a registered output toggled by a
//   clock-enable counter (no derived clocks).
// - SPI mode 3 framing: SCLK idles high, ADC shifts DOUT on SCLK falling edges,
//   samples DIN on rising edges. 16 SCLKs per frame:
//     DIN : x  x  A2 A1 A0 x  x  x  x ... (address on SCLK cycles 2,3,4, 0-based)
//     DOUT: 0  0  0  0  D11 ... D0         (captured on rising edges)
// - The address sent in frame N selects the channel converted in frame N+1.
//   Each result is tagged with the channel that was actually converted.
//   The first result after reset is dropped (ADC channel unknown).
// - mode = 0 (Phase 1 curve tracer): P1_CH_A -> P1_CH_B -> P1_CH_C -> ...
//   mode = 1 (Phase 2 Bode)        : P2_CH_A -> P2_CH_B -> ...
//   mode is sampled at the start of each frame; on a change the sequence
//   restarts at the first channel of the new mode.
//
// Frame timing (HALF_SCLK = 8): SCLK = 50 MHz / 16 = 3.125 MHz.
// One frame = 34 half-periods = 272 clocks = 5.44 us -> 183.8 kSPS total
//   Phase 2: 91.9 kSPS per channel; Phase 1: 61.3 kSPS per channel.
// Phase 2 note: ch0 and ch1 are sampled 272 clocks (5.44 us) apart, which is a
//   phase offset of 360 * f * 5.44 us (39.2 deg at 20 kHz) -- correct downstream.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module adc_spi_controller #(
    parameter int         HALF_SCLK = 8,     // system clocks per SCLK half-period (>= 4)
    parameter logic [2:0] P1_CH_A   = 3'd2,  // Phase 1: VG
    parameter logic [2:0] P1_CH_B   = 3'd3,  // Phase 1: VS
    parameter logic [2:0] P1_CH_C   = 3'd4,  // Phase 1: VD (through divider)
    parameter logic [2:0] P2_CH_A   = 3'd0,  // Phase 2: reference
    parameter logic [2:0] P2_CH_B   = 3'd1   // Phase 2: amplifier output
) (
    input  logic        clk,
    input  logic        rst,          // synchronous, active high
    input  logic        enable,       // 1 = convert continuously; 0 = stop after current frame
    input  logic        mode,         // 0 = Phase 1, 1 = Phase 2

    // ADC128S022 pins
    output logic        adc_cs_n,     // ADC_CS_N
    output logic        adc_sclk,     // ADC_SCLK
    output logic        adc_din,      // ADC_SADDR
    input  logic        adc_dout,     // ADC_SDAT

    // Sample stream
    output logic [11:0] sample,       // raw 12-bit code
    output logic [2:0]  sample_ch,    // channel this code came from
    output logic        sample_valid, // 1-clock pulse
    output logic        busy          // frame in progress
);

    // ---------------------------------------------------------------- checks
    // synthesis translate_off
    initial begin
        if (HALF_SCLK < 4)
            $fatal(1, "adc_spi_controller: HALF_SCLK must be >= 4 (DOUT sync + access time)");
    end
    // synthesis translate_on

    // ------------------------------------------------- half-period timebase
    localparam int CW = $clog2(HALF_SCLK);
    localparam logic [CW-1:0] HALF_RELOAD = CW'(HALF_SCLK - 1);

    logic [CW-1:0] half_cnt;
    logic          tick;
    assign tick = (half_cnt == '0);

    always_ff @(posedge clk) begin
        if (rst || tick) half_cnt <= HALF_RELOAD;
        else             half_cnt <= half_cnt - 1'b1;
    end

    // ------------------------------------------------- DOUT synchronizer
    logic dout_meta, dout_s;
    always_ff @(posedge clk) begin
        dout_meta <= adc_dout;
        dout_s    <= dout_meta;
    end

    // ------------------------------------------------- frame FSM state codes
    localparam logic [2:0] S_IDLE  = 3'd0;
    localparam logic [2:0] S_SETUP = 3'd1;
    localparam logic [2:0] S_LOW   = 3'd2;
    localparam logic [2:0] S_HIGH  = 3'd3;
    localparam logic [2:0] S_HOLD  = 3'd4;

    logic [2:0]  state;
    logic [3:0]  bit_idx;     // SCLK cycle within frame, 0..15
    logic [15:0] shreg;       // captured DOUT bits
    logic [2:0]  addr;        // address sent this frame (= channel of next frame)
    logic [2:0]  conv_ch;     // channel being converted this frame
    logic        conv_known;  // conv_ch is valid (false for first frame after reset)
    logic        mode_q;      // mode used for the current sequence
    logic [1:0]  seq_idx;     // position in the channel sequence

    // ------------------------------------------------- channel sequencing
    // Used when a frame starts. On a mode change the sequence restarts at 0.
    // (When mode == mode_q, using 'mode' is the same as using 'mode_q'.)
    logic [1:0] start_idx;    // sequence position for this frame
    logic [2:0] start_ch;     // address to send this frame
    logic [1:0] start_next;   // sequence position for the following frame

    always_comb begin
        start_idx = (mode != mode_q) ? 2'd0 : seq_idx;

        if (!mode) begin                      // Phase 1: A -> B -> C -> A ...
            case (start_idx)
                2'd0:    start_ch = P1_CH_A;
                2'd1:    start_ch = P1_CH_B;
                default: start_ch = P1_CH_C;
            endcase
            start_next = (start_idx >= 2'd2) ? 2'd0 : start_idx + 2'd1;
        end else begin                        // Phase 2: A -> B -> A ...
            start_ch   = (start_idx == 2'd1) ? P2_CH_B : P2_CH_A;
            start_next = (start_idx == 2'd1) ? 2'd0    : 2'd1;
        end
    end

    // DIN bit for SCLK cycle bit_idx: address on cycles 2,3,4 (0-based)
    logic din_next;
    assign din_next = (bit_idx == 4'd2) ? addr[2] :
                      (bit_idx == 4'd3) ? addr[1] :
                      (bit_idx == 4'd4) ? addr[0] : 1'b0;

    assign busy = (state != S_IDLE);

    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            adc_cs_n     <= 1'b1;
            adc_sclk     <= 1'b1;
            adc_din      <= 1'b0;
            bit_idx      <= '0;
            shreg        <= '0;
            addr         <= '0;
            conv_ch      <= '0;
            conv_known   <= 1'b0;
            mode_q       <= 1'b0;
            seq_idx      <= '0;
            sample       <= '0;
            sample_ch    <= '0;
            sample_valid <= 1'b0;
        end else begin
            sample_valid <= 1'b0;

            if (tick) begin
                case (state)
                    // CS high, SCLK high. Start a frame and pick the address.
                    S_IDLE: begin
                        if (enable) begin
                            adc_cs_n <= 1'b0;
                            bit_idx  <= '0;
                            mode_q   <= mode;
                            addr     <= start_ch;
                            seq_idx  <= start_next;
                            state    <= S_SETUP;
                        end
                    end

                    // CS setup time, then first falling edge.
                    S_SETUP: begin
                        adc_sclk <= 1'b0;
                        adc_din  <= din_next;   // bit_idx = 0 here
                        state    <= S_LOW;
                    end

                    // Rising edge: capture DOUT (stable since the last falling edge).
                    S_LOW: begin
                        adc_sclk <= 1'b1;
                        shreg    <= {shreg[14:0], dout_s};
                        if (bit_idx == 4'd15) begin
                            state <= S_HOLD;
                        end else begin
                            bit_idx <= bit_idx + 4'd1;
                            state   <= S_HIGH;
                        end
                    end

                    // Falling edge: present next DIN bit.
                    S_HIGH: begin
                        adc_sclk <= 1'b0;
                        adc_din  <= din_next;
                        state    <= S_LOW;
                    end

                    // CS hold after the last rising edge, then end the frame.
                    S_HOLD: begin
                        adc_cs_n     <= 1'b1;
                        adc_din      <= 1'b0;
                        sample       <= shreg[11:0];
                        sample_ch    <= conv_ch;
                        sample_valid <= conv_known;
                        conv_ch      <= addr;
                        conv_known   <= 1'b1;
                        state        <= S_IDLE;  // stays CS-high for one half-period
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule