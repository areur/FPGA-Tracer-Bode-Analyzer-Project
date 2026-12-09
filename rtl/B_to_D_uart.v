module bcd_to_ascii_tx #(
    parameter SEND_CRLF = 1 // 1 = send CR LF after the number, 0 = number only
)(
    input wire clk,
    input wire rst,
    input wire start, // connect to binary_to_decimal done
    input wire [11:0] bcd,
    input wire tx_busy, // high while the UART is sending
    output reg [7:0] tx_data,
    output reg tx_start,
    output reg done

);
localparam
        idle = 2'd0,
        send= 2'd1,
        gap= 2'd2,
        wait_tx = 2'd3;

        reg[1:0] state; // Track what state the FSM is in
        reg[2:0] idx; // which char 0=hundreds 1=tens 2=ones 3=CR 4=LF
        reg[11:0] val; // holds the bcd while it is being sent

        reg[7:0] ch; // ASCII char for idx
        reg skip; // 1 = dont send this char (leading zero)

        always @(*) begin // picks the char and checks for leading zeros
            skip = 1'b0;
            case(idx)
            3'd0: begin ch = 8'h30 + val[11:8]; skip = (val[11:8] == 4'd0); end // Hundres
            3'd1: begin ch = 8'h30 + val[7:4]; skip = (val[11:8] == 4'd0) && (val[7:4] == 4'd0); end //Tens
            3'd2: begin ch = 8'h30 + val[3:0]; end // Ones always sent so 0 prints "0"
            3'd3: begin ch = 8'h0D; skip = (SEND_CRLF == 0); end // CR
            3'd4: begin ch = 8'h0A; skip = (SEND_CRLF == 0); end // LF
            default: begin ch = 8'h00; skip = 1'b1; end
            endcase
        end

        always @(posedge clk or posedge rst) begin // clock and reset
            if(rst) begin
                state <= idle;
                idx <= 3'd0;
                val <= 12'd0;
                tx_data <= 8'd0;
                tx_start <= 1'b0;
                done <= 1'b0;
            end
        else begin
        tx_start <= 1'b0; // only high for 1 clock
        done <= 1'b0;
        case(state)
        idle: begin
            if(start) begin
                val <= bcd; // grab the bcd from binary_to_decimal
                idx <= 3'd0;
                state <= send;
            end
        end
    send: begin
        if(idx > 3'd4) begin // all chars sent
            done <= 1'b1;
            state <= idle;
        end else if(skip) begin // leading zero skip it
            idx <= idx + 3'd1;
        end else if(!tx_busy) begin // UART is free send the char
            tx_data <= ch;
            tx_start <= 1'b1;
            idx <= idx + 3'd1;
            state <= gap;
        end
    end
   gap: begin
    state <= wait_tx; // gives the UART 1 clock to raise tx_busy
    end
wait_tx: begin
    if(!tx_busy) state <= send; // wait till the UART is done
end
        endcase
        end
        end
endmodule

module binary_to_ascii_uart #(
    parameter SEND_CRLF = 1
)(
    input wire clk,
    input wire rst,
    input wire start,
    input wire [7:0] b_in,
    input wire tx_busy,
    output wire [7:0] tx_data,
    output wire tx_start,
    output wire done

);
        wire[11:0] bcd;
        wire bcd_done;

        binary_to_decimal u_b2d ( // binary to bcd
            .clk(clk), .rst(rst), .start(start), .b_in(b_in),
            .bcd(bcd), .done(bcd_done)
        );

        bcd_to_ascii_tx #(.SEND_CRLF(SEND_CRLF)) u_fmt ( // bcd to ASCII out to UART
            .clk(clk), .rst(rst), .start(bcd_done), .bcd(bcd),
            .tx_busy(tx_busy), .tx_data(tx_data), .tx_start(tx_start), .done(done)
        );
endmodule