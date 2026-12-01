`timescale 1ns / 1ps
//==============================================================================
// traffic_fsm.sv
//------------------------------------------------------------------------------
// Moore FSM for a 4-way intersection with emergency-vehicle preemption.
// 8 states: NS_GREEN, NS_YELLOW, ALL_RED_A, EW_GREEN, EW_YELLOW, ALL_RED_B,
//           EMERG_NS, EMERG_EW.
// Lights depend only on the current state. Phase durations come from an
// external timer through a load / load_val / done handshake.
//==============================================================================

module traffic_fsm #(
    parameter int WIDTH = 32,
    parameter int GREEN_TICKS = 5,
    parameter int YELLOW_TICKS = 2,
    parameter int ALLRED_TICKS = 2    // every duration must be 2 or more
    )(
    input  logic done,
    input  logic clk,     // the clock
    input  logic rst_n,   // active-low reset
    input logic emerg_ns, // emergency north south
    input logic emerg_ew, // emergency east west
    output logic ns_r,    // north-south red
    output logic ns_y,    // north-south yellow
    output logic ns_g,    // north-south green
    output logic ew_r,    // east-west red
    output logic ew_y,    // east-west yellow
    output logic ew_g,    // east-west green
    output logic load,
    output logic [WIDTH -1:0]load_val
);

    // the 8 states (internal names, not ports)
    typedef enum logic [2:0] {
        NS_GREEN,
        NS_YELLOW,
        ALL_RED_A,
        EW_GREEN,
        EW_YELLOW,
        ALL_RED_B,
        EMERG_NS,
        EMERG_EW
    } state_t;

    state_t state, next_state;
    logic start;

    // state register: store the current state
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ALL_RED_B;
            start <= 1'b1;
        end else begin
            state <= next_state;
            start <= 1'b0;
        end
    end

    // next-state and output logic
    always_comb begin
        // defaults: stay in the same state, all bulbs off
        next_state = state;
        load = 1'b0;
        load_val = '0;
        ns_r = 1'b0;  ns_y = 1'b0;  ns_g = 1'b0;
        ew_r = 1'b0;  ew_y = 1'b0;  ew_g = 1'b0;

        unique case (state)
            EMERG_NS: begin
                ns_g = 1'b1;
                ew_r = 1'b1;
                
                if (!emerg_ns) begin
                    next_state = NS_YELLOW;
                    load_val = YELLOW_TICKS - 1;   
                    load = 1'b1;
                end 
            end
            
            EMERG_EW: begin
                ns_r = 1'b1;
                ew_g = 1'b1;
                
                if (!emerg_ew) begin
                    next_state = EW_YELLOW;
                    load_val = YELLOW_TICKS - 1;   
                    load = 1'b1;
                end 
            end
            
            NS_GREEN: begin
                ns_g = 1'b1;
                ew_r = 1'b1;
                
                if (emerg_ns == 1'b1) 
                    next_state = EMERG_NS;
                
                else if (emerg_ew == 1'b1) begin
                    next_state = NS_YELLOW;
                    load_val = YELLOW_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                    
                end else if (done || start) begin 
                    next_state = NS_YELLOW;
                    load_val = YELLOW_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                end
            end

            NS_YELLOW: begin
            
                if (done || start) begin 
                    next_state = ALL_RED_A;
                    load_val = ALLRED_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                end
                
                ns_y = 1'b1;
                ew_r = 1'b1;
            end

            ALL_RED_A: begin
                if (done || start) begin 
                
                    if (emerg_ew == 1'b1)
                        next_state = EMERG_EW;
                    else if (emerg_ns == 1'b1)
                        next_state = EMERG_NS;
                        
                    else begin 
                        next_state = EW_GREEN;
                        load_val = GREEN_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                        load = 1'b1;
                    end
                end
                
                ns_r = 1'b1;
                ew_r = 1'b1;
            end

            EW_GREEN: begin
                
                ns_r = 1'b1;
                ew_g = 1'b1;
                
                if (emerg_ew == 1'b1) 
                    next_state = EMERG_EW;
                
                else if (emerg_ns == 1'b1) begin
                    next_state = EW_YELLOW;
                    load_val = YELLOW_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                    
                end else if (done || start) begin 
                    next_state = EW_YELLOW;
                    load_val = YELLOW_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                end
            end

            EW_YELLOW: begin
                
                if (done || start) begin 
                    next_state = ALL_RED_B;
                    load_val = ALLRED_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                    load = 1'b1;
                end
                ns_r = 1'b1;
                ew_y = 1'b1;
            end

            ALL_RED_B: begin
                
                if (done || start) begin 
                
                    if (emerg_ns == 1'b1)
                        next_state = EMERG_NS;
                    else if (emerg_ew == 1'b1)
                        next_state = EMERG_EW;
                        
                    else begin 
                        next_state = NS_GREEN;
                        load_val = GREEN_TICKS - 1;   // minus 1: the done cycle counts as the last cycle
                        load = 1'b1;
                    end
                end
                ns_r = 1'b1;
                ew_r = 1'b1;
            end

            default: begin
                next_state = ALL_RED_B;
                ns_r = 1'b1;
                ew_r = 1'b1;
            end
        endcase
    end

endmodule
