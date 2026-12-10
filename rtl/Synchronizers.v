`timescale 1ns/1ps
module moduleName #(
    parameter syn_button_value = 1 // button is not allign within the clock changes between clock cycles. ix the misalignment
    // pass through
  ) (
    input wire clk,
    input wire rst,
    input wire Async,
    output wire Sync
  );
  reg sync_1, sync_2; // Synchronizer flip flop 1 and 2

  always @(posedge clk or posedge rst)
  begin
    if(!rst)
    begin
      sync_1 <= 0; // force rest to give sync_1&2 values before the intial case
      sync_2 <=0;
    end
    else
    begin
      sync_1 <= Async;// give clock as chance to read outside signal
      sync_2 <= sync_1; //gives stage 1 time to resest clock cycle
    end
  end
  assign Sync= sync_2;

endmodule
