`timescale 1ns / 1ps

// Self-checking testbench for traffic_top:
//   FSM + timer + emergency preemption (with synchronizer/debounce)
//
// Checks:   order, duration, stuck, lights, safety, emergency latency,
//           glitch rejection, SVA safety assertions
// Coverage: every legal state transition must be hit at least once
module traffic_top_tb;

    // ---------------- settings ----------------
    localparam int GREEN       = 10;   // longer than the ~6-cycle debounce delay, so a green can be cut short
    localparam int YELLOW      = 2;
    localparam int ALLRED      = 2;
    localparam int MAX_LATENCY = 15;   // max cycles from emergency press to emergency green

    int errors = 0;

    // ---------------- signals and DUT ----------------
    logic clk, rst_n;
    logic ns_r, ns_y, ns_g;
    logic ew_r, ew_y, ew_g;
    logic emerg_ns_raw, emerg_ew_raw;

    traffic_top #(
        .WIDTH(8),
        .GREEN_TICKS(GREEN),
        .YELLOW_TICKS(YELLOW),
        .ALLRED_TICKS(ALLRED)
    ) dut (
        .clk(clk),   .rst_n(rst_n),
        .ns_r(ns_r), .ns_y(ns_y), .ns_g(ns_g),
        .ew_r(ew_r), .ew_y(ew_y), .ew_g(ew_g),
        .emerg_ns_raw(emerg_ns_raw), .emerg_ew_raw(emerg_ew_raw)
    );

    // 10 ns clock
    initial clk = 0;
    always #5 clk = ~clk;

    // optional waveform dump (define DUMP_VCD, used to make the docs/ waveform plots)
`ifdef DUMP_VCD
    initial begin
        $dumpfile("sim/traffic_top_tb.vcd");
        $dumpvars(0, traffic_top_tb);
    end
`endif

    // ---------------- expected behavior ----------------

    // 1 if going from prev to cur is a legal move
    function automatic bit allowed_next(string prev, string cur);
        case (prev)
            "NS_GREEN":  return (cur == "NS_YELLOW") || (cur == "EMERG_NS");
            "NS_YELLOW": return (cur == "ALL_RED_A");
            "ALL_RED_A": return (cur == "EW_GREEN")  || (cur == "EMERG_EW") || (cur == "EMERG_NS");
            "EW_GREEN":  return (cur == "EW_YELLOW") || (cur == "EMERG_EW");
            "EW_YELLOW": return (cur == "ALL_RED_B");
            "ALL_RED_B": return (cur == "NS_GREEN")  || (cur == "EMERG_NS") || (cur == "EMERG_EW");
            "EMERG_NS":  return (cur == "NS_YELLOW");
            "EMERG_EW":  return (cur == "EW_YELLOW");
            default:     return 0;
        endcase
    endfunction

    // set duration of each state (0 = no fixed duration)
    function automatic int expected_len(string s);
        case (s)
            "NS_GREEN", "EW_GREEN":   return GREEN;
            "NS_YELLOW", "EW_YELLOW": return YELLOW;
            "ALL_RED_A", "ALL_RED_B": return ALLRED;
            default:                  return 0;    // EMERG states
        endcase
    endfunction

    function automatic bit is_green(string s);
        return (s == "NS_GREEN") || (s == "EW_GREEN");
    endfunction

    function automatic bit is_emerg(string s);
        return (s == "EMERG_NS") || (s == "EMERG_EW");
    endfunction

    // lights as {ns_r, ns_y, ns_g, ew_r, ew_y, ew_g}
    function automatic logic [5:0] expected_lights(string s);
        case (s)
            "NS_GREEN":  return 6'b001_100;
            "NS_YELLOW": return 6'b010_100;
            "ALL_RED_A": return 6'b100_100;
            "EW_GREEN":  return 6'b100_001;
            "EW_YELLOW": return 6'b100_010;
            "ALL_RED_B": return 6'b100_100;
            "EMERG_NS":  return 6'b001_100;   // same as NS_GREEN
            "EMERG_EW":  return 6'b100_001;   // same as EW_GREEN
            default:     return 6'b000_000;
        endcase
    endfunction

    // ---------------- monitor: runs every falling edge ----------------
    string prev, cur;
    int    cycles      = 0;
    int    transitions = 0;
    bit    first       = 1;    // skip duration check for the reset state
    bit    checking    = 0;    // turned on after reset
    bit    saw_emerg   = 0;    // set whenever an EMERG state is seen
    int    seen[string];       // transition coverage: "PREV->CUR" -> count

    always @(negedge clk) begin
        if (checking) begin
            cur = dut.u_fsm.state.name();

            if (is_emerg(cur)) saw_emerg = 1;

            if (cur != prev) begin
                // order check
                if (!allowed_next(prev, cur)) begin
                    $error("t=%0t  ORDER: illegal move %s -> %s", $time, prev, cur);
                    errors++;
                end

                // duration check
                if (!first) begin
                    if (is_green(prev)) begin
                        // green may be cut short by an emergency, never longer
                        if (cycles > GREEN) begin
                            $error("t=%0t  DURATION: %s lasted %0d cycles, max %0d",
                                   $time, prev, cycles, GREEN);
                            errors++;
                        end
                    end else if (!is_emerg(prev)) begin
                        // yellow and all-red must be exact
                        if (cycles != expected_len(prev)) begin
                            $error("t=%0t  DURATION: %s lasted %0d cycles, expected %0d",
                                   $time, prev, cycles, expected_len(prev));
                            errors++;
                        end
                    end
                end
                first = 0;

                seen[{prev, "->", cur}]++;
                $display("t=%0t  %-9s -> %-9s  NS r%b y%b g%b   EW r%b y%b g%b",
                         $time, prev, cur, ns_r, ns_y, ns_g, ew_r, ew_y, ew_g);

                transitions++;
                cycles = 1;
                prev   = cur;
            end else begin
                cycles++;
                // stuck check (EMERG states have no fixed length)
                if (expected_len(cur) != 0 && cycles == expected_len(cur) + 1) begin
                    $error("t=%0t  STUCK: %s lasted more than %0d cycles",
                           $time, cur, expected_len(cur));
                    errors++;
                end
            end

            // lights check
            if ({ns_r, ns_y, ns_g, ew_r, ew_y, ew_g} !== expected_lights(cur)) begin
                $error("t=%0t  LIGHTS: in %s got %b, expected %b",
                       $time, cur, {ns_r, ns_y, ns_g, ew_r, ew_y, ew_g}, expected_lights(cur));
                errors++;
            end

            // safety check
            if ((ns_g || ns_y) && (ew_g || ew_y)) begin
                $error("t=%0t  SAFETY: both directions moving", $time);
                errors++;
            end
        end
    end

    // ---------------- SVA safety assertions (checked every rising edge) ----------------

    // never green/yellow in both directions at once
    a_no_conflict: assert property (@(posedge clk) disable iff (!rst_n)
        !((ns_g || ns_y) && (ew_g || ew_y)))
        else begin $error("SVA: conflicting directions"); errors++; end

    // exactly one bulb on per direction
    a_ns_onehot: assert property (@(posedge clk) disable iff (!rst_n) $onehot({ns_r, ns_y, ns_g}))
        else begin $error("SVA: NS lights not one-hot"); errors++; end
    a_ew_onehot: assert property (@(posedge clk) disable iff (!rst_n) $onehot({ew_r, ew_y, ew_g}))
        else begin $error("SVA: EW lights not one-hot"); errors++; end

    // green always ends in yellow, yellow always ends in red (never green -> red)
    a_ns_g2y: assert property (@(posedge clk) disable iff (!rst_n) $fell(ns_g) |-> ns_y)
        else begin $error("SVA: NS green did not go to yellow"); errors++; end
    a_ns_y2r: assert property (@(posedge clk) disable iff (!rst_n) $fell(ns_y) |-> ns_r)
        else begin $error("SVA: NS yellow did not go to red"); errors++; end
    a_ew_g2y: assert property (@(posedge clk) disable iff (!rst_n) $fell(ew_g) |-> ew_y)
        else begin $error("SVA: EW green did not go to yellow"); errors++; end
    a_ew_y2r: assert property (@(posedge clk) disable iff (!rst_n) $fell(ew_y) |-> ew_r)
        else begin $error("SVA: EW yellow did not go to red"); errors++; end

    // ---------------- stimulus helpers ----------------

    // dir: 0 = NS, 1 = EW
    task automatic set_raw(bit dir, logic v);
        if (dir) emerg_ew_raw = v;
        else     emerg_ns_raw = v;
    endtask

    // press with bounce, at times not aligned to the clock; stays 1 at the end
    task automatic press(bit dir);
        set_raw(dir, 1); #3;
        set_raw(dir, 0); #4;
        set_raw(dir, 1); #3;
        set_raw(dir, 0); #5;
        set_raw(dir, 1);
    endtask

    // release with bounce; stays 0 at the end
    task automatic release_emerg(bit dir);
        set_raw(dir, 0); #3;
        set_raw(dir, 1); #4;
        set_raw(dir, 0);
    endtask

    // wait until the FSM ENTERS state s (if already in s, wait for the next time)
    task automatic wait_state(string s);
        int n = 0;
        while (dut.u_fsm.state.name() == s) begin   // leave the current visit first
            @(negedge clk);
            n++;
            if (n > 200) begin
                $error("t=%0t  TIMEOUT leaving %s", $time, s); errors++; return;
            end
        end
        while (dut.u_fsm.state.name() != s) begin
            @(negedge clk);
            n++;
            if (n > 200) begin
                $error("t=%0t  TIMEOUT waiting for %s", $time, s); errors++; return;
            end
        end
    endtask

    // after a press, the requested EMERG state must be reached within MAX_LATENCY cycles
    task automatic check_latency(bit dir, string label);
        string target = dir ? "EMERG_EW" : "EMERG_NS";
        int n = 0;
        while (dut.u_fsm.state.name() != target) begin
            @(negedge clk);
            n++;
            if (n > MAX_LATENCY) begin
                $error("t=%0t  LATENCY (%s): %s not reached within %0d cycles",
                       $time, label, target, MAX_LATENCY);
                errors++;
                return;
            end
        end
        $display("t=%0t  [%s] %s reached after %0d cycles", $time, label, target, n);
    endtask

    // ---------------- test sequence ----------------
    initial begin
        emerg_ns_raw = 0;
        emerg_ew_raw = 0;

        // reset
        rst_n = 0;
        repeat (2) @(negedge clk);
        prev = dut.u_fsm.state.name();
        $display("t=%0t  reset: state=%s", $time, prev);
        rst_n    = 1;
        checking = 1;

        // ---- Test 1: normal operation, no emergencies ----
        $display("\n--- Test 1: normal cycle ---");
        repeat (40) @(negedge clk);

        // ---- Test 2: EW emergency while NS is green (cut NS green short) ----
        $display("\n--- Test 2: EW emergency during NS green ---");
        wait_state("NS_GREEN");
        press(1);
        check_latency(1, "T2");
        repeat (6) @(negedge clk);              // hold: must stay in EMERG_EW
        if (dut.u_fsm.state.name() != "EMERG_EW") begin
            $error("t=%0t  T2: did not hold EMERG_EW", $time); errors++;
        end
        release_emerg(1);
        wait_state("NS_GREEN");

        // ---- Test 3: NS emergency while NS is green (hold NS green) ----
        $display("\n--- Test 3: NS emergency during NS green ---");
        wait_state("NS_GREEN");
        press(0);
        check_latency(0, "T3");
        repeat (6) @(negedge clk);
        release_emerg(0);
        wait_state("EW_GREEN");

        // ---- Test 4: NS emergency while EW is green (cut EW green short) ----
        $display("\n--- Test 4: NS emergency during EW green ---");
        wait_state("EW_GREEN");
        press(0);
        check_latency(0, "T4");
        repeat (6) @(negedge clk);
        release_emerg(0);
        wait_state("EW_GREEN");

        // ---- Test 5: EW emergency while EW is green (hold EW green) ----
        $display("\n--- Test 5: EW emergency during EW green ---");
        wait_state("EW_GREEN");
        press(1);
        check_latency(1, "T5");
        repeat (6) @(negedge clk);
        release_emerg(1);
        wait_state("NS_GREEN");

        // ---- Test 6: late NS request, arrives during yellow/all-red (ALL_RED_A -> EMERG_NS) ----
        $display("\n--- Test 6: NS request arriving during NS yellow/all-red ---");
        wait_state("NS_GREEN");
        repeat (GREEN - 4) @(negedge clk);
        press(0);
        check_latency(0, "T6");
        repeat (4) @(negedge clk);
        release_emerg(0);
        wait_state("EW_GREEN");

        // ---- Test 7: late EW request, arrives during EW yellow/all-red (ALL_RED_B -> EMERG_EW) ----
        $display("\n--- Test 7: EW request arriving during EW yellow/all-red ---");
        wait_state("EW_GREEN");
        repeat (GREEN - 4) @(negedge clk);
        press(1);
        check_latency(1, "T7");
        repeat (4) @(negedge clk);
        release_emerg(1);
        wait_state("NS_GREEN");

        // ---- Test 8: both emergencies at once ----
        $display("\n--- Test 8: both emergencies at once ---");
        wait_state("NS_GREEN");
        fork
            press(0);
            press(1);
        join
        check_latency(0, "T8 NS first");        // NS is green, so NS is held
        repeat (6) @(negedge clk);
        release_emerg(0);                       // EW must be served next
        check_latency(1, "T8 EW next");
        repeat (6) @(negedge clk);
        release_emerg(1);
        wait_state("NS_GREEN");

        // ---- Test 9: short glitch must be ignored ----
        $display("\n--- Test 9: short glitch on EW input ---");
        wait_state("NS_GREEN");
        saw_emerg = 0;
        emerg_ew_raw = 1; #12;                  // about 1 cycle: shorter than debounce
        emerg_ew_raw = 0;
        repeat (20) begin
            @(negedge clk);
            if (dut.emerg_ew) begin
                $error("t=%0t  T9: glitch passed through debounce", $time); errors++;
                break;
            end
        end
        if (saw_emerg) begin
            $error("T9: glitch caused an emergency state"); errors++;
        end

        // ---- Test 10: back to normal ----
        $display("\n--- Test 10: normal cycle after emergencies ---");
        repeat (30) @(negedge clk);
        checking = 0;

        // ---------------- transition coverage report ----------------
        begin
            // the 14 legal transitions (same as allowed_next)
            automatic string legal[14] = '{
                "NS_GREEN->NS_YELLOW", "NS_GREEN->EMERG_NS",
                "NS_YELLOW->ALL_RED_A",
                "ALL_RED_A->EW_GREEN", "ALL_RED_A->EMERG_EW", "ALL_RED_A->EMERG_NS",
                "EW_GREEN->EW_YELLOW", "EW_GREEN->EMERG_EW",
                "EW_YELLOW->ALL_RED_B",
                "ALL_RED_B->NS_GREEN", "ALL_RED_B->EMERG_NS", "ALL_RED_B->EMERG_EW",
                "EMERG_NS->NS_YELLOW", "EMERG_EW->EW_YELLOW"
            };
            automatic int hit = 0;
            $display("\n--- Transition coverage ---");
            for (int i = 0; i < 14; i++) begin
                if (seen.exists(legal[i])) begin
                    hit++;
                    $display("  hit   %-22s x%0d", legal[i], seen[legal[i]]);
                end else begin
                    $display("  MISS  %s", legal[i]);
                end
            end
            $display("Coverage: %0d / 14 legal transitions", hit);
            if (hit != 14) begin
                $error("Not all legal transitions were covered");
                errors++;
            end
        end

        // ---------------- final result ----------------
        if (errors == 0)
            $display("\nPASS: 0 errors (%0d state changes checked)", transitions);
        else
            $display("\nFAIL: %0d errors", errors);

        $finish;
    end

endmodule
