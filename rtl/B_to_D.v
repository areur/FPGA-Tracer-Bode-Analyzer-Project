`timescale 1ns/1ps
module binary_to_decimal (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [7:0] b_in,
    output reg [11:0] bcd,
    output reg done

);
localparam
        idle = 2'd0,
        Add3= 2'd1,
        shift= 2'd2,
        Done = 2'd3;

        reg[1:0] state; // Track what state the FSM is in
        reg[19:0] shift_reg; //
        reg [3:0] bit_cnt; // count how many bits that has be shifted

        always @(posedge clk or posedge rst) begin // clock and reset
            if(rst) begin
                state <= idle;
                shift_reg <= 20'd0; // witdh state so system can advoid width mis matching
                bit_cnt <= 4'd0;
                bcd <= 12'd0;
                done <= 1'b0;
            end
        else begin
        case(state)
        idle: begin
            done <= 1'b0; // ensures it returens to low before each run
            if(start) begin
                shift_reg <={12'd0,b_in}; // shift_reg but 8 pits into b_in which has 12 bits
                bit_cnt <= 4'd0; // resets bt_cnt to 0
                state <= Add3; // moves over to the next clock edge

            end

        end
    Add3: begin// look at each 3 digits if over 5 it adds 3
        if(shift_reg[11:8] >= 4'd5) shift_reg [11:8] <= shift_reg[11:8] + 4'd3; // Ones
        if(shift_reg[15:12] >= 4'd5) shift_reg [15:12] <= shift_reg[15:12] + 4'd3; //Tens
        if(shift_reg[19:16] >= 4'd5) shift_reg [19:16] <= shift_reg[19:16] + 4'd3; //Hundres
        state<= shift; // sends shift to the next clock edge
    end
   shift: begin
    shift_reg <=shift_reg<< 1; //shift all 20 bits left be 1
    if(bit_cnt ==4'd7) // 8 vales 8 shit 0-7
    begin
        state <= Done;
    end else begin // If the first time is no enough circle back through
        bit_cnt <=bit_cnt +4'd1;
        state <= Add3;
    end
    end
Done: begin
    bcd <=shift_reg [19:8];// moves the BCD form shift_reg to bcd output
    done <= 1'b1;
    state <= idle; // reture back to clock edge
end
        endcase
        end
        end
endmodule

