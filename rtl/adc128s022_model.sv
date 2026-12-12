// -----------------------------------------------------------------------------
// adc128s022_model.sv  -- behavioral model of the ADC128S022 (simulation only)
//
// - CS_N falling starts a frame; 16 SCLK cycles, SCLK idles high.
// - DIN is sampled on SCLK rising edges; ADD2..ADD0 on rising edges 3,4,5 (1-based).
// - DOUT is driven on SCLK falling edges: 4 leading zeros then D11..D0 (MSB first),
//   so rising edge k samples bit (16-k) of {4'b0, code}.
// - Address captured in frame N selects the channel converted in frame N+1.
//   After power-up the first conversion is IN0.
// - The code for each frame is {channel, 9-bit frame count} so every sample
//   is unique; each converted {channel, code} is pushed to conv_ch_q / conv_code_q.
// - Checks SCLK period against 0.8-3.2 MHz and that CS_N stays low for the full frame.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
module adc128s022_model (
    input  logic cs_n,
    input  logic sclk,
    input  logic din,
    output logic dout
);
    logic [2:0]  cur_ch  = 3'd0;   // channel converted in this frame
    logic [2:0]  next_ch = 3'd0;
    logic [15:0] word;
    int          fall_cnt, rise_cnt;
    int          frame_no = 0;
    int          errors   = 0;
    realtime     t_last_rise = 0;
    realtime     p;
    logic        in_frame = 1'b0;

    logic [2:0]  conv_ch_q   [$];
    logic [11:0] conv_code_q [$];

    initial dout = 1'bz;

    always @(negedge cs_n) begin
        in_frame = 1'b1;
        fall_cnt = 0;
        rise_cnt = 0;
        word     = {4'b0000, cur_ch, frame_no[8:0]};
        dout     = 1'b0;               // first leading zero
    end

    always @(negedge sclk) if (!cs_n) begin
        fall_cnt++;
        if (fall_cnt <= 16) dout = word[16 - fall_cnt];
    end

    always @(posedge sclk) if (!cs_n) begin
        rise_cnt++;
        if (rise_cnt > 1) begin
            p = $realtime - t_last_rise;
            if (p < 312.5 || p > 1250.0) begin
                $display("MODEL ERROR: SCLK period %0.1f ns outside 0.8-3.2 MHz", p);
                errors++;
            end
        end
        t_last_rise = $realtime;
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
            $display("MODEL ERROR: frame ended after %0d SCLK cycles", rise_cnt);
            errors++;
        end
        conv_ch_q.push_back(cur_ch);
        conv_code_q.push_back(word[11:0]);
        cur_ch = next_ch;
        frame_no++;
        dout = 1'bz;
    end
endmodule
