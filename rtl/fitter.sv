`timescale 1ns/1ps
//Fit points in RAM using least squares to get vt & kn
    //--> Kn = 2m^2 where m is the slope of the least squares line
    //thru points on a sqrt(ID) vs VGS plot

    //Vt is the x-intercept (VGS-intercept) of the sqrt(ID) vs VGS plot
//check saturation and flag non-saturated points
//refit after saturation
/*
    Square law in saturation:  ID = (Kn/2)(VGS - Vt)^2
                         ->  sqrt(ID) = m (VGS - Vt),  m = sqrt(Kn/2)  ->  Kn = 2 m^2
    So sqrt(ID) vs VGS is a straight line: slope m, x-intercept Vt.

    Units used inside:
        x = VGS in mV
        y = sqrt(ID in uA) with 8 fraction bits (y = 256 * sqrt(ID)), from square_root
    Least squares over the n points used:
        D  = n*Sxx - Sx^2
        Nm = n*Sxy - Sx*Sy              slope (y units per mV) = Nm / D
        Vt = Sx/n - (Sy/n) / slope  =  (Sx*Nm - Sy*D) / (n*Nm)       [mV]
        mq = Nm * 2^16 / D  =  m * 2^24  (the 256 from y times 2^16)
        Kn = 2 m^2 [uA/mV^2] = 2e6 m^2 [uA/V^2] = 2e6 * mq^2 / 2^48
           computed as  t = mq^2 / 2^20,  Kn = t * 2e6 / 2^28   (both rounded)

    Order of work (stage):
        0 FIT_ALL : fit every point with ID >= MIN_FIT_UA (no Vt yet to judge saturation)
        1 FLAG1   : write sat = (VDS > VGS - Vt) into every RAM word, using that first Vt
        2 FIT_SAT : fit again using only points with ID >= MIN_FIT_UA AND sat = 1
        3 FLAG2   : rewrite the sat bits with the final Vt (these are what gets sent)
    If FIT_ALL has < 2 usable points (or a bad slope), fit_ok = 0, Vt = Kn = 0, no flags.
    If FIT_SAT fails, the FIT_ALL result is kept and FLAG2 still runs.

    Hardware sharing: one multiplier (mul_a * mul_b), one divider (seq_divider) and one
    square_root, each used in turn by the FSM. Everything is signed 64-bit inside, which
    is enough for 64 points with VGS up to 16 V and ID up to 65.5 mA.

    RAM: single port, synchronous read (data_out valid 1 clock after addr). The fitter
    only drives the RAM while busy is high; the top level muxes the port.
*/
module fitter #(
    parameter int ADDR_W     = 6,     // RAM address width
    parameter int VGS_W      = 15,    // RAM word fields: {vgs, id, vds, sat}
    parameter int ID_W       = 17,
    parameter int VDS_W      = 15,
    parameter int MIN_FIT_UA = 500,   // team set C: minimum fit current 0.5 mA
    parameter int OUT_W      = 20     // width of vt_mv / kn_uapv2 (matches uart_sequencer FIELD_WIDTH)
) (
    input  logic clk,
    input  logic rst,
    input  logic start,                       // 1-clock pulse: sweep finished, start fitting
    input  logic [ADDR_W:0] n_points,         // points stored in RAM (from point_calc)

    // RAM port (only meaningful while busy)
    output logic [ADDR_W-1:0]             ram_addr,
    output logic                          ram_we,
    output logic [VGS_W+ID_W+VDS_W:0]     ram_wdata,
    input  logic [VGS_W+ID_W+VDS_W:0]     ram_rdata,

    output logic busy,                        // high while fitting
    output logic done,                        // 1-clock pulse: results ready, sat bits written
    output logic fit_ok,                      // 1 = vt/kn are valid
    output logic signed [OUT_W-1:0] vt_mv,    // threshold voltage (mV)
    output logic signed [OUT_W-1:0] kn_uapv2, // Kn (uA/V^2)
    output logic [ADDR_W:0] n_fit             // number of points used in the final fit
);

    localparam int DW      = VGS_W + ID_W + VDS_W + 1;
    // bit positions in the RAM word
    localparam int VDS_LSB = 1;
    localparam int ID_LSB  = 1 + VDS_W;
    localparam int VGS_LSB = 1 + VDS_W + ID_W;
    localparam int OUT_MAX = (2**(OUT_W-1)) - 1;

    // ---------------------------------------------------------------- RAM word fields
    logic signed [VGS_W-1:0] rd_vgs;
    logic signed [ID_W-1:0]  rd_id;
    logic signed [VDS_W-1:0] rd_vds;
    logic                    rd_sat;
    assign rd_vgs = ram_rdata[VGS_LSB +: VGS_W];
    assign rd_id  = ram_rdata[ID_LSB  +: ID_W];
    assign rd_vds = ram_rdata[VDS_LSB +: VDS_W];
    assign rd_sat = ram_rdata[0];

    // ---------------------------------------------------------------- states
    typedef enum logic [4:0] {
        IDLE,
        CLEAR,      // zero the sums, idx = 0
        LOOP,       // next point, or end of pass
        RD_WAIT,    // RAM read latency
        RD_DATA,    // look at the word: fit pass -> maybe sqrt, flag pass -> write sat
        SQRT_WAIT,  // wait for square_root
        ACC_XX,     // Sxx += x*x
        ACC_XY,     // Sxy += x*y, Sx += x, Sy += y, n++
        NEXT,       // idx++
        S_1, S_2, S_3, S_4, S_5, S_6, S_7, S_8, S_9, S_10, // least-squares arithmetic
        DIV_VT,     // Vt division
        DIV_M,      // slope division
        KN_1, KN_2, // Kn = 2e6 * m^2
        FIT_GOOD,   // store this fit's results
        FIT_FAIL,   // not enough points / bad slope
        END_PASS,   // move to the next stage
        DONE_ST
    } state_t;
    state_t state;

    logic [1:0] stage;                 // 0 FIT_ALL, 1 FLAG1, 2 FIT_SAT, 3 FLAG2
    logic       fit_stage;
    assign fit_stage = (stage == 2'd0) || (stage == 2'd2);

    logic [ADDR_W:0] count, idx;

    // current point
    logic signed [63:0] x;             // VGS (mV)
    logic signed [63:0] y;             // 256*sqrt(ID)
    logic [15:0]        id_reg;        // ID for square_root

    // sums and arithmetic
    logic [ADDR_W:0]    n;
    logic signed [63:0] sx, sy, sxx, sxy;
    logic signed [63:0] t1, dd, nm, vt_num, vt_den, vt_new, kn_new;

    // shared multiplier
    logic signed [33:0] mul_a;
    logic signed [47:0] mul_b;
    logic signed [81:0] prod_full;
    logic signed [63:0] prod;
    assign prod_full = mul_a * mul_b;
    assign prod      = prod_full[63:0];

    // shared divider (unsigned)
    logic        div_start, div_busy, div_done;
    logic [63:0] div_dividend, div_divisor, div_q, div_r;
    seq_divider #(.W(64)) divider (
        .clk(clk), .rst(rst), .start(div_start),
        .dividend(div_dividend), .divisor(div_divisor),
        .quotient(div_q), .remainder(div_r), .busy(div_busy), .done(div_done)
    );

    // square root: 16-bit ID in, 8 fraction bits out -> 16-bit root (Q8.8)
    logic        sqrt_start, sqrt_busy, sqrt_done;
    logic [15:0] sqrt_root;
    square_root #(.W(16), .FRAC(8)) sqrt_unit (
        .clk(clk), .rst(rst), .start(sqrt_start), .b_in(id_reg),
        .root(sqrt_root), .busy(sqrt_busy), .done(sqrt_done)
    );

    // saturation test for the word being read: VDS > VGS - Vt
    logic sat_now;
    assign sat_now = (64'(rd_vds) > (64'(rd_vgs) - 64'(vt_mv)));

    // ID filter for the fit
    logic use_point;
    assign use_point = (rd_id >= MIN_FIT_UA) && ((stage == 2'd0) || rd_sat);

    assign busy = (state != IDLE);

    // absolute value helper
    function automatic logic [63:0] abs64(input logic signed [63:0] v);
        return (v < 0) ? 64'(-v) : 64'(v);
    endfunction

    // clamp to the output width
    function automatic logic signed [OUT_W-1:0] clamp_out(input logic signed [63:0] v);
        if (v >  OUT_MAX) return OUT_W'(OUT_MAX);
        if (v < -OUT_MAX) return OUT_W'(-OUT_MAX);
        return OUT_W'(v);
    endfunction

    always_ff @(posedge clk) begin
        // pulses are normally off
        done       <= 1'b0;
        ram_we     <= 1'b0;
        sqrt_start <= 1'b0;
        div_start  <= 1'b0;

        if (rst) begin
            state <= IDLE;
            stage <= '0;
            count <= '0; idx <= '0; n <= '0;
            x <= '0; y <= '0; id_reg <= '0;
            sx <= '0; sy <= '0; sxx <= '0; sxy <= '0;
            t1 <= '0; dd <= '0; nm <= '0; vt_num <= '0; vt_den <= '0; vt_new <= '0; kn_new <= '0;
            mul_a <= '0; mul_b <= '0;
            div_dividend <= '0; div_divisor <= 64'd1;
            ram_addr <= '0; ram_wdata <= '0;
            fit_ok <= 1'b0; vt_mv <= '0; kn_uapv2 <= '0; n_fit <= '0;
        end
        else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        count    <= n_points;
                        stage    <= 2'd0;
                        fit_ok   <= 1'b0;
                        vt_mv    <= '0;
                        kn_uapv2 <= '0;
                        n_fit    <= '0;
                        state    <= CLEAR;
                    end
                end

                // ---------------------------------------------------- walk through the RAM
                CLEAR: begin
                    sx <= '0; sy <= '0; sxx <= '0; sxy <= '0; n <= '0;
                    idx   <= '0;
                    state <= LOOP;
                end

                LOOP: begin
                    if (idx == count) begin
                        // pass finished: fit passes go do the math, flag passes move on
                        if (fit_stage) state <= S_1;
                        else           state <= END_PASS;
                    end else begin
                        ram_addr <= idx[ADDR_W-1:0];
                        state    <= RD_WAIT;
                    end
                end

                RD_WAIT: state <= RD_DATA;   // RAM reads ram_addr on this edge

                RD_DATA: begin
                    if (fit_stage) begin
                        if (use_point) begin
                            x          <= 64'(rd_vgs);
                            id_reg     <= rd_id[15:0];  // ID <= 65535 uA (point_calc clamps), so 16 bits hold it
                            sqrt_start <= 1'b1;
                            state      <= SQRT_WAIT;
                        end else begin
                            state <= NEXT;              // below min fit current / not saturated
                        end
                    end else begin
                        // flag pass: rewrite this word with the new sat bit
                        ram_wdata <= {ram_rdata[DW-1:1], sat_now};
                        ram_we    <= 1'b1;
                        state     <= NEXT;
                    end
                end

                SQRT_WAIT: begin
                    if (sqrt_done) begin
                        y     <= 64'(sqrt_root);
                        mul_a <= 34'(x);
                        mul_b <= 48'(x);
                        state <= ACC_XX;
                    end
                end

                ACC_XX: begin
                    sxx   <= sxx + prod;        // x*x
                    mul_b <= 48'(y);
                    state <= ACC_XY;
                end

                ACC_XY: begin
                    sxy   <= sxy + prod;        // x*y
                    sx    <= sx + x;
                    sy    <= sy + y;
                    n     <= n + 1'b1;
                    state <= NEXT;
                end

                NEXT: begin
                    idx   <= idx + 1'b1;
                    state <= LOOP;
                end

                // ---------------------------------------------------- least squares
                S_1: begin
                    if (n < 2) state <= FIT_FAIL;
                    else begin
                        mul_a <= 34'(n);   mul_b <= 48'(sxx);
                        state <= S_2;
                    end
                end
                S_2: begin
                    t1    <= prod;                          // n*Sxx
                    mul_a <= 34'(sx);  mul_b <= 48'(sx);
                    state <= S_3;
                end
                S_3: begin
                    dd    <= t1 - prod;                     // D = n*Sxx - Sx^2
                    mul_a <= 34'(n);   mul_b <= 48'(sxy);
                    state <= S_4;
                end
                S_4: begin
                    t1    <= prod;                          // n*Sxy
                    mul_a <= 34'(sx);  mul_b <= 48'(sy);
                    state <= S_5;
                end
                S_5: begin
                    nm    <= t1 - prod;                     // Nm = n*Sxy - Sx*Sy
                    state <= S_6;
                end
                S_6: begin
                    if (dd <= 0 || nm <= 0) state <= FIT_FAIL;  // all same VGS, or ID not rising
                    else begin
                        mul_a <= 34'(sx);  mul_b <= 48'(nm);
                        state <= S_7;
                    end
                end
                S_7: begin
                    t1    <= prod;                          // Sx*Nm
                    mul_a <= 34'(sy);  mul_b <= 48'(dd);
                    state <= S_8;
                end
                S_8: begin
                    vt_num <= t1 - prod;                    // Sx*Nm - Sy*D
                    mul_a  <= 34'(n);  mul_b <= 48'(nm);
                    state  <= S_9;
                end
                S_9: begin
                    vt_den <= prod;                         // n*Nm (> 0)
                    state  <= S_10;
                end
                S_10: begin
                    // round to nearest: (|num| + den/2) / den, sign put back after
                    div_dividend <= abs64(vt_num) + (64'(vt_den) >> 1);
                    div_divisor  <= 64'(vt_den);
                    div_start    <= 1'b1;
                    state        <= DIV_VT;
                end
                DIV_VT: begin
                    if (div_done) begin
                        vt_new       <= (vt_num < 0) ? -$signed(div_q) : $signed(div_q);
                        div_dividend <= (64'(nm) << 16) + (64'(dd) >> 1);  // mq = Nm*2^16/D, rounded
                        div_divisor  <= 64'(dd);
                        div_start    <= 1'b1;
                        state        <= DIV_M;
                    end
                end
                DIV_M: begin
                    if (div_done) begin
                        if (div_q >= 64'd1 << 30) state <= FIT_FAIL;  // slope far too steep to be real
                        else begin
                            mul_a <= 34'(div_q);  mul_b <= 48'(div_q);
                            state <= KN_1;
                        end
                    end
                end
                KN_1: begin
                    mul_a <= 34'((prod + (64'd1 << 19)) >>> 20);  // t = mq^2 / 2^20
                    mul_b <= 48'd2_000_000;
                    state <= KN_2;
                end
                KN_2: begin
                    kn_new <= (prod + (64'd1 << 27)) >>> 28;     // Kn = t * 2e6 / 2^28
                    state  <= FIT_GOOD;
                end

                FIT_GOOD: begin
                    vt_mv    <= clamp_out(vt_new);
                    kn_uapv2 <= clamp_out(kn_new);
                    fit_ok   <= 1'b1;
                    n_fit    <= n;
                    state    <= END_PASS;
                end

                FIT_FAIL: begin
                    if (stage == 2'd0) begin
                        // nothing usable at all: report fit_ok = 0 and skip the flag passes
                        fit_ok   <= 1'b0;
                        vt_mv    <= '0;
                        kn_uapv2 <= '0;
                        n_fit    <= n;
                        state    <= DONE_ST;
                    end else begin
                        state <= END_PASS;  // keep the FIT_ALL result, still re-flag
                    end
                end

                // ---------------------------------------------------- next stage
                END_PASS: begin
                    if (stage == 2'd3) state <= DONE_ST;
                    else begin
                        stage <= stage + 1'b1;
                        state <= CLEAR;
                    end
                end

                DONE_ST: begin
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end
endmodule
