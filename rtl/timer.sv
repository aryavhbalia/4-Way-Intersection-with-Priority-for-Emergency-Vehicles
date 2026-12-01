`timescale 1ns / 1ps
//==============================================================================
// timer.sv
//------------------------------------------------------------------------------
// Parameterized down-counter. Loads load_val when load=1, counts down to 0,
// and pulses done high for exactly one cycle on the edge where count reaches 0.
//==============================================================================

module timer #(
    parameter int WIDTH = 8
)(
    input  logic             clk,
    input  logic             rst_n,
    input  logic             load,       // start the timer (1-cycle pulse)
    input  logic [WIDTH-1:0] load_val,   // number to count down from
    output logic [WIDTH-1:0] count,
    output logic             done        // high for 1 cycle when count reaches 0
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count <= '0;
            done  <= 1'b0;
        end else begin
            done <= 1'b0;                     // default: no done pulse

            if (load)
                count <= load_val;            // load a new duration
            else if (count != '0) begin
                count <= count - 1'b1;        // count down
                if (count == 1)
                    done <= 1'b1;             // reaching 0 on this edge
            end
        end
    end

endmodule
