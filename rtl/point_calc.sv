//Finds one (VGS, ID, VDS) point from averaged ADC codes and stores it in RAM

//RAM format (48 bits): {vgs (mV, 15 bits signed), ID (uA, 17 bits signed), VDS (mV, 15 bits signed), sat (0 | 1, 1 bit)}
//  bit 47..33 = vgs, 32..16 = id, 15..1 = vds, 0 = sat
//  point_calc always writes sat = 0; the fitter writes the real sat bit back after the fit

//TEAM VALUES (set C):
//Bias ID: 1.5 mA
//Target Av, mid: 8
//Target f_L: 50 Hz
//Target f_H: 6 kHz
//Rsig: 4.7 kΩ
//Curve-trace I_max: 30 mA
//Min fit current: 0.5 mA

/*
    Math (all fixed point, no hardware divider):
        ADC code -> mV:    V_mV  = code * VREF_MV / 4096
        VD (divider):      VD_mV = code * VREF_MV * (R1+R2)/R2 / 4096
        ID (sense resistor): ID_uA = VS_uV / R_sense_ohm
                                 = code * VREF_MV * 1,000,000 / (4096 * R_SENSE_MOHM)
        VGS = VG - VS
        VDS = VD - VS

    Each division by a constant is done as "multiply by a precomputed constant, then
    shift right". The constants are worked out from the parameters when the design is
    compiled (function mul_div_round), so changing a measured resistor value only means
    changing a parameter. Results are rounded to the nearest unit, not truncated.

    ID is computed straight from the VS code, not from the rounded VS in mV. With a
    10 ohm sense resistor 1 mV of VS is 100 uA, so rounding VS to mV first would throw
    away most of ID's resolution.

    Values that would not fit their RAM field are clamped to the largest value that fits.

    Timing: avg_valid -> (1 clock: multiply) -> (1 clock: subtract, clamp, write RAM)
            point_valid pulses 2 clocks after avg_valid, in the same clock as ram_we.
*/
`timescale 1ns/1ps
module point_calc #(
    parameter int VREF_MV      = 3300,   // ADC reference in mV. PLACEHOLDER: measure with a DMM
    parameter int R_SENSE_MOHM = 10_000, // sense resistor in milliohms (10_000 = 10 ohm). PLACEHOLDER: measured value
    parameter int R1_OHM       = 10_000, // VD divider, top resistor (VD -> ADC pin). PLACEHOLDER: measured value
    parameter int R2_OHM       = 10_000, // VD divider, bottom resistor (ADC pin -> GND). PLACEHOLDER: measured value
    parameter int ADDR_W       = 6,      // RAM address width (2^ADDR_W points max)
    parameter int VGS_W        = 15,     // RAM field widths (must match the RAM format above)
    parameter int ID_W         = 17,
    parameter int VDS_W        = 15
) (
    input  logic clk,
    input  logic rst,
    input  logic sweep_start,       // 1-clock pulse: new sweep, start writing at address 0 again
    input  logic avg_valid,         // 1-clock pulse from the averager: the three averages are ready
    input  logic [11:0] vg_code,    // averaged ADC code, ch2 (VG)
    input  logic [11:0] vs_code,    // averaged ADC code, ch3 (VS)
    input  logic [11:0] vd_code,    // averaged ADC code, ch4 (VD after the divider)

    output logic point_valid,                     // 1-clock pulse: point computed and being written
    output logic signed [ID_W-1:0]  id_ua,        // ID of the last point (uA), held until the next point
    output logic signed [VGS_W-1:0] vgs_mv,       // VGS of the last point (mV), for debug
    output logic signed [VDS_W-1:0] vds_mv,       // VDS of the last point (mV), for debug

    output logic                              ram_we,     // RAM write port
    output logic [ADDR_W-1:0]                 ram_addr,
    output logic [VGS_W+ID_W+VDS_W:0]         ram_wdata,  // +1 bit for sat
    output logic [ADDR_W:0]                   point_count // points written this sweep (0 .. 2^ADDR_W)
);

    // ---------------------------------------------------------------
    // Constants, computed at compile time
    // ---------------------------------------------------------------
    // round(a * b / c) using 64-bit math so the products can't overflow
    function automatic logic [63:0] mul_div_round(input logic [63:0] a,
                                                  input logic [63:0] b,
                                                  input logic [63:0] c);
        return (a * b + c / 2) / c;
    endfunction

    localparam int V_SHIFT  = 12; // V_mV  = (code * K_V  + round) >> 12
    localparam int VD_SHIFT = 16; // VD_mV = (code * K_VD + round) >> 16
    localparam int ID_SHIFT = 12; // ID_uA = (code * K_ID + round) >> 12

    localparam logic [31:0] K_V  = VREF_MV;                                                // = VREF_MV * 4096 / 4096
    localparam logic [31:0] K_VD = mul_div_round(VREF_MV * 16, R1_OHM + R2_OHM, R2_OHM);   // = VREF_MV * (R1+R2)/R2 * 65536/4096
    localparam logic [31:0] K_ID = mul_div_round(VREF_MV, 1_000_000, R_SENSE_MOHM);        // = VREF_MV * 1e6 / R_mohm * 4096/4096

    // largest / smallest values each RAM field can hold
    localparam int VGS_MAX =  (2**(VGS_W-1)) - 1;
    localparam int VGS_MIN = -(2**(VGS_W-1));
    localparam int ID_MAX  =  (2**(ID_W-1)) - 1;
    localparam int VDS_MAX =  (2**(VDS_W-1)) - 1;
    localparam int VDS_MIN = -(2**(VDS_W-1));

    // synthesis translate_off
    initial begin
        if (R_SENSE_MOHM <= 0 || R2_OHM <= 0 || R1_OHM < 0 || VREF_MV <= 0)
            $fatal(1, "point_calc: resistor and VREF parameters must be positive");
    end
    // synthesis translate_on

    // ---------------------------------------------------------------
    // Stage 1: multiply by the constants and round (1 clock after avg_valid)
    // ---------------------------------------------------------------
    logic        s1_valid;
    logic [31:0] vg_mv1, vs_mv1, vd_mv1, id_ua1; // unsigned, always >= 0 here

    logic [43:0] vg_prod, vs_prod, vd_prod, id_prod; // 12-bit code x 32-bit constant
    assign vg_prod = vg_code * K_V;
    assign vs_prod = vs_code * K_V;
    assign vd_prod = vd_code * K_VD;
    assign id_prod = vs_code * K_ID;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1_valid <= 1'b0;
            vg_mv1   <= '0;
            vs_mv1   <= '0;
            vd_mv1   <= '0;
            id_ua1   <= '0;
        end
        else begin
            s1_valid <= avg_valid;
            if (avg_valid) begin
                // adding half of the divisor before shifting = round to nearest
                vg_mv1 <= 32'((vg_prod + (44'd1 << (V_SHIFT-1)))  >> V_SHIFT);
                vs_mv1 <= 32'((vs_prod + (44'd1 << (V_SHIFT-1)))  >> V_SHIFT);
                vd_mv1 <= 32'((vd_prod + (44'd1 << (VD_SHIFT-1))) >> VD_SHIFT);
                id_ua1 <= 32'((id_prod + (44'd1 << (ID_SHIFT-1))) >> ID_SHIFT);
            end
        end
    end

    // ---------------------------------------------------------------
    // Stage 2: subtract, clamp to the field widths
    // ---------------------------------------------------------------
    int vgs_full, vds_full, id_full;           // full-size signed results
    logic signed [VGS_W-1:0] vgs_c;            // clamped to the RAM field widths
    logic signed [ID_W-1:0]  id_c;
    logic signed [VDS_W-1:0] vds_c;

    always_comb begin
        vgs_full = int'(vg_mv1) - int'(vs_mv1);
        vds_full = int'(vd_mv1) - int'(vs_mv1);
        id_full  = int'(id_ua1);

        if      (vgs_full > VGS_MAX) vgs_c = VGS_W'(VGS_MAX);
        else if (vgs_full < VGS_MIN) vgs_c = VGS_W'(VGS_MIN);
        else                         vgs_c = VGS_W'(vgs_full);

        if      (vds_full > VDS_MAX) vds_c = VDS_W'(VDS_MAX);
        else if (vds_full < VDS_MIN) vds_c = VDS_W'(VDS_MIN);
        else                         vds_c = VDS_W'(vds_full);

        if (id_full > ID_MAX) id_c = ID_W'(ID_MAX);  // ID is never negative (VS code >= 0)
        else                  id_c = ID_W'(id_full);
    end

    // ---------------------------------------------------------------
    // Stage 2: register the outputs and write the RAM (2 clocks after avg_valid)
    // ---------------------------------------------------------------
    always_ff @(posedge clk) begin
        point_valid <= 1'b0; // pulses are normally off
        ram_we      <= 1'b0;

        if (rst) begin
            id_ua       <= '0;
            vgs_mv      <= '0;
            vds_mv      <= '0;
            ram_addr    <= '0;
            ram_wdata   <= '0;
            point_count <= '0;
        end
        else if (sweep_start) begin
            point_count <= '0;   // next point goes to address 0
        end
        else if (s1_valid) begin
            id_ua       <= id_c;
            vgs_mv      <= vgs_c;
            vds_mv      <= vds_c;
            point_valid <= 1'b1;  // the sweeper always gets its answer, even if the RAM is full

            if (point_count < (2**ADDR_W)) begin  // don't write past the end of the RAM
                ram_we      <= 1'b1;
                ram_addr    <= point_count[ADDR_W-1:0];
                ram_wdata   <= {vgs_c, id_c, vds_c, 1'b0}; // sat = 0, set later by the fitter
                point_count <= point_count + 1'b1;
            end
        end
    end

endmodule
