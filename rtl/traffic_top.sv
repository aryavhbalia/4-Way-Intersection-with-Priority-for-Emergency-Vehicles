`timescale 1ns / 1ps
//==============================================================================
// traffic_top.sv
//------------------------------------------------------------------------------
// Top level: two sync_debounce instances clean the emergency inputs, which
// feed traffic_fsm. traffic_fsm and timer are connected by load/load_val/done.
//==============================================================================

module traffic_top #(
    parameter int WIDTH        = 8,
    parameter int GREEN_TICKS  = 5,
    parameter int YELLOW_TICKS = 2,
    parameter int ALLRED_TICKS = 2    // every duration must be 2 or more
)(
    input  logic clk,
    input  logic rst_n,
    input logic emerg_ns_raw, emerg_ew_raw,
    output logic ns_r, ns_y, ns_g,
    output logic ew_r, ew_y, ew_g
);

    // wires between the FSM and the timer
    logic             done;
    logic             load;
    logic [WIDTH-1:0] load_val;
    logic             emerg_ns;
    logic             emerg_ew;
    
    // sync_debounce for NS direction for emergency vehicles
    sync_debounce#(.STABLE_CYCLES(3)) u_sync_ns(
        .clk(clk),
        .rst_n(rst_n),
        .raw_in(emerg_ns_raw),
        .clean_out(emerg_ns)
    );
    
    // sync_debounce for EW direction for emergency vehicles
    sync_debounce#(.STABLE_CYCLES(3)) u_sync_ew(
        .clk(clk),
        .rst_n(rst_n),
        .raw_in(emerg_ew_raw),
        .clean_out(emerg_ew)
    );

    // FSM: decides which lights are on
    traffic_fsm #(
        .WIDTH(WIDTH),
        .GREEN_TICKS(GREEN_TICKS),
        .YELLOW_TICKS(YELLOW_TICKS),
        .ALLRED_TICKS(ALLRED_TICKS)
    ) u_fsm (
        .clk(clk),
        .rst_n(rst_n),
        .done(done),
        .load(load),
        .load_val(load_val),
        .ns_r(ns_r), .ns_y(ns_y), .ns_g(ns_g),
        .ew_r(ew_r), .ew_y(ew_y), .ew_g(ew_g),
        .emerg_ns(emerg_ns), .emerg_ew(emerg_ew)
    );

    // timer: counts how long each state lasts
    timer #(
        .WIDTH(WIDTH)
    ) u_timer (
        .clk(clk),
        .rst_n(rst_n),
        .load(load),
        .load_val(load_val),
        .count(),          // not used, left unconnected
        .done(done)
    );

endmodule
