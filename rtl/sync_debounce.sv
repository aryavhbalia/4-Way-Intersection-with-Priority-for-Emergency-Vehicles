`timescale 1ns / 1ps
//==============================================================================
// sync_debounce.sv
//------------------------------------------------------------------------------
// 2-flop synchronizer followed by a debounce counter. clean_out only changes
// after the synchronized input has held a new value for STABLE_CYCLES cycles.
//==============================================================================

module sync_debounce #(
    parameter int STABLE_CYCLES = 3
)(
    input logic clk,
    input logic rst_n,
    input logic raw_in, 
    output logic clean_out 
);
    
    logic sync1,sync2; 
    logic [7:0]cnt;
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sync1 <= 1'b0;
            sync2 <= 1'b0;
            clean_out <= 1'b0;
            
            cnt <= '0;
        end else begin
            sync1 <= raw_in;
            sync2 <= sync1;
            
            if (sync2 == clean_out)
                cnt <= 'b0;
            else if (cnt == STABLE_CYCLES  - 1) begin
                clean_out <= sync2;
                cnt <= 'b0;
            end else
                cnt <= cnt + 1'b1;
        end
    end 
    
endmodule
