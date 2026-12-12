`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// adc_inputs_model.sv -- ADC128S022 SPI model with settable input voltages (simulation only)
//
// Same SPI behavior as adc128s022_model.sv (SPI mode 3, 16 SCLKs per frame, address on
// rising edges 3-5 selects the NEXT frame's channel, DOUT = 4 zeros then D11..D0 on
// falling edges), but the code returned for each channel comes from the in0..in7 inputs,
// so a testbench can feed it voltages from a circuit model.
// The code is taken when CS_N falls (like the real chip's track/hold).
// -----------------------------------------------------------------------------
module adc_inputs_model (
    input  logic        cs_n,
    input  logic        sclk,
    input  logic        din,
    output logic        dout,
    input  logic [11:0] in0, in1, in2, in3, in4, in5, in6, in7  // codes for each channel
);
    logic [2:0]  cur_ch  = 3'd0;   // channel converted in this frame (IN0 after power-up)
    logic [2:0]  next_ch = 3'd0;
    logic [15:0] word;
    int          fall_cnt, rise_cnt;
    int          errors = 0;
    logic        in_frame = 1'b0;

    initial dout = 1'bz;

    function automatic logic [11:0] code_of(input logic [2:0] ch);
        case (ch)
            3'd0: return in0;  3'd1: return in1;  3'd2: return in2;  3'd3: return in3;
            3'd4: return in4;  3'd5: return in5;  3'd6: return in6;  default: return in7;
        endcase
    endfunction

    always @(negedge cs_n) begin
        in_frame = 1'b1;
        fall_cnt = 0;
        rise_cnt = 0;
        word     = {4'b0000, code_of(cur_ch)};
        dout     = 1'b0;
    end

    always @(negedge sclk) if (!cs_n) begin
        fall_cnt++;
        if (fall_cnt <= 16) dout = word[16 - fall_cnt];
    end

    always @(posedge sclk) if (!cs_n) begin
        rise_cnt++;
        case (rise_cnt)
            3: next_ch[2] = din;
            4: next_ch[1] = din;
            5: next_ch[0] = din;
            default: ;
        endcase
    end

    always @(posedge cs_n) if (in_frame) begin
        in_frame = 1'b0;
        if (rise_cnt != 16) begin
            $display("ADC MODEL ERROR: frame ended after %0d SCLK cycles", rise_cnt);
            errors++;
        end
        cur_ch = next_ch;
        dout = 1'bz;
    end
endmodule
