# Verification

This document describes how the design is verified: the test plan, every check the testbench performs, the assertions, coverage, and the bug-injection runs used to prove the testbench itself works.

Testbench: [`tb/traffic_top_tb.sv`](../tb/traffic_top_tb.sv) &nbsp;|&nbsp; Latest log: [`results/sim_log.txt`](../results/sim_log.txt)

- [1. Approach](#1-approach)
- [2. Testbench structure](#2-testbench-structure)
- [3. Checks](#3-checks)
- [4. SVA assertions](#4-sva-assertions)
- [5. Test scenarios](#5-test-scenarios)
- [6. Coverage](#6-coverage)
- [7. Bug injection](#7-bug-injection)
- [8. Results](#8-results)
- [9. Adding a test](#9-adding-a-test)

---

## 1. Approach

The testbench is **self-checking**: no one has to read waveforms to know whether the design works. Every check that fails prints a message with the time and what went wrong, and increments an error counter. The run ends with a single `PASS` or `FAIL` line.

Three layers work together:

| Layer | What it catches |
|---|---|
| **Procedural checks** in a monitor (every clock cycle) | Wrong order, wrong durations, wrong lights, unsafe light combinations, slow emergency response |
| **SVA assertions** (every clock cycle, independent of the monitor) | Safety properties written as formal properties |
| **Transition coverage** (end of run) | Parts of the design that the tests never exercised |

## 2. Testbench structure

```
traffic_top_tb
├── clock generator           10 ns period
├── DUT: traffic_top          GREEN=10, YELLOW=2, ALLRED=2
├── expected-behavior functions
│   ├── allowed_next(prev, cur)   legal transition table
│   ├── expected_len(state)       set duration per state
│   ├── expected_lights(state)    6-bit light pattern per state
│   └── is_green / is_emerg
├── monitor (always @(negedge clk))    runs all procedural checks
├── SVA assertions (posedge clk)
├── stimulus tasks
│   ├── press(dir)            button press with bounce
│   ├── release_emerg(dir)    button release with bounce
│   ├── wait_state(name)      wait until the FSM enters a state
│   └── check_latency(dir)    EMERG state must be reached within MAX_LATENCY
└── test sequence (initial)   10 scenarios, then coverage report and PASS/FAIL
```

**Why sample on the falling edge?** The design changes on the rising edge. Sampling halfway between rising edges reads settled values and avoids races between the testbench and the design.

**Why GREEN = 10 in the testbench?** An emergency press takes about 6 cycles to get through the synchronizer and debounce. With a 5-cycle green, the green always ended on its own before the request arrived, so the "cut green short" path was never exercised. A 10-cycle green makes that path reachable.

**Realistic stimulus:** button presses bounce (1, 0, 1, 0, then 1) with edges at 3 to 5 ns offsets, deliberately not aligned to the clock.

## 3. Checks

| Check | When | Rule | Failure message |
|---|---|---|---|
| Order | on every state change | the move must be in `allowed_next` (14 legal transitions) | `ORDER: illegal move A -> B` |
| Duration, yellow and all-red | on leaving the state | must equal the set duration exactly | `DURATION: ... expected N` |
| Duration, green | on leaving the state | must not exceed GREEN (may be shorter because of an emergency) | `DURATION: ... max N` |
| Stuck | every cycle | a timed state must not last longer than its duration (reported once) | `STUCK: ...` |
| Lights | every cycle | outputs must match `expected_lights(state)` (uses `!==` so X values fail) | `LIGHTS: in S got B, expected E` |
| Safety | every cycle | never (NS green or yellow) and (EW green or yellow) | `SAFETY: both directions moving` |
| Latency | after each press | requested EMERG state reached within 15 cycles | `LATENCY (...)` |
| Hold | Test 2 | EMERG state is still active while the request is held | `T2: did not hold EMERG_EW` |
| Glitch rejection | Test 9 | a 1-cycle pulse never reaches `emerg_ew`, and no EMERG state occurs | `T9: glitch passed through debounce` |
| Coverage | end of run | all 14 legal transitions were hit | `Not all legal transitions were covered` |

## 4. SVA assertions

Written as concurrent assertions, sampled on every rising edge, disabled during reset:

| Assertion | Property |
|---|---|
| `a_no_conflict` | `!((ns_g \|\| ns_y) && (ew_g \|\| ew_y))` |
| `a_ns_onehot`, `a_ew_onehot` | exactly one bulb on per direction: `$onehot({r, y, g})` |
| `a_ns_g2y`, `a_ew_g2y` | `$fell(g) \|-> y`: a green can only end by turning yellow |
| `a_ns_y2r`, `a_ew_y2r` | `$fell(y) \|-> r`: a yellow can only end by turning red |

The `g2y` and `y2r` properties express requirement R5 directly, independent of how the FSM is written. They hold in every state, including entering and leaving the EMERG states.

## 5. Test scenarios

| # | Scenario | What it proves | Key transition |
|---|---|---|---|
| 1 | Normal cycle, no emergencies | Order, exact durations, lights | full normal loop |
| 2 | EW emergency while NS is green | Green is cut short, yellow and all-red run in full, EW green is held | `NS_GREEN -> NS_YELLOW` early, `ALL_RED_A -> EMERG_EW` |
| 3 | NS emergency while NS is green | Current green is held | `NS_GREEN -> EMERG_NS` |
| 4 | NS emergency while EW is green | Same as Test 2, other direction | `EW_GREEN -> EW_YELLOW` early, `ALL_RED_B -> EMERG_NS` |
| 5 | EW emergency while EW is green | Hold, other direction | `EW_GREEN -> EMERG_EW` |
| 6 | NS request arrives late in NS green, gets through debounce during yellow/all-red | Yellow is not cut, request is honored at the end of all-red | `ALL_RED_A -> EMERG_NS` |
| 7 | Same as 6 for EW | | `ALL_RED_B -> EMERG_EW` |
| 8 | Both emergencies at once | Current green direction served first, then the other, never both | `NS_GREEN -> EMERG_NS`, then `ALL_RED_A -> EMERG_EW` |
| 9 | 1-cycle glitch on EW input | Debounce rejects it | none |
| 10 | Normal cycle after all emergencies | FSM returns to normal operation | full normal loop |

### Waveforms from the run

**Test 2: cutting a green short.** NS green ends after 7 of its 10 cycles, then yellow and all-red run in full before EW gets green.

![Cut short](images/02_preempt_cut_short.png)

**Test 3: holding a green.** NS already has green, so it stays green (EMERG_NS) for as long as the request is held.

![Hold](images/03_preempt_hold.png)

**Test 8: both directions at once.** NS (already green) is served first. When NS releases, the intersection clears through yellow and all-red, then EW is served.

![Both](images/06_both_emergencies.png)

## 6. Coverage

The testbench records every state transition it sees (`seen["PREV->CUR"]`) and checks the list against the 14 legal transitions at the end:

```
--- Transition coverage ---
  hit   NS_GREEN->NS_YELLOW    x13
  hit   NS_GREEN->EMERG_NS     x2
  hit   NS_YELLOW->ALL_RED_A   x17
  hit   ALL_RED_A->EW_GREEN    x14
  hit   ALL_RED_A->EMERG_EW    x2
  hit   ALL_RED_A->EMERG_NS    x1
  hit   EW_GREEN->EW_YELLOW    x12
  hit   EW_GREEN->EMERG_EW     x1
  hit   EW_YELLOW->ALL_RED_B   x16
  hit   ALL_RED_B->NS_GREEN    x15
  hit   ALL_RED_B->EMERG_NS    x1
  hit   ALL_RED_B->EMERG_EW    x1
  hit   EMERG_NS->NS_YELLOW    x4
  hit   EMERG_EW->EW_YELLOW    x4
Coverage: 14 / 14 legal transitions
```

Tests 6 and 7 exist specifically to reach `ALL_RED_A -> EMERG_NS` and `ALL_RED_B -> EMERG_EW`. Those transitions need a request that arrives during yellow or all-red, which none of the other tests produce.

## 7. Bug injection

A testbench that never fails might be broken itself. To check, five bugs were inserted into the design one at a time, and the testbench was run against each:

| # | Injected bug | Result | Caught by |
|---|---|---|---|
| 1 | The emergency cut-short path forgets to load the yellow time | FAIL (2) | DURATION, STUCK |
| 2 | All-red skipped: NS_YELLOW goes straight to EW_GREEN | FAIL (22) | ORDER, coverage |
| 3 | EMERG_EW lights NS green instead of NS red | FAIL (154) | LIGHTS, SAFETY, SVA (`a_no_conflict`, `a_ns_g2y`) |
| 4 | Debounce removed (`clean_out` follows `sync2` immediately) | FAIL (1) | glitch rejection |
| 5 | ALL_RED_A ignores the EW emergency | FAIL (1) | coverage only |

Bug 5 is worth noting. The emergency was still served, just later through a different path, so no functional check fired. Only the coverage check caught it. This is why coverage is part of the pass criteria.

## 8. Results

Verilator 5.020 and Vivado 2025.1 (xsim) produce identical results:

```
PASS: 0 errors (103 state changes checked)
Coverage: 14 / 14 legal transitions
```

Emergency response latencies measured (press to EMERG state): 6, 6, 6, 7, 7, 10, 10, and 11 cycles. All are within the 15-cycle limit. The 10-cycle cases go through yellow and all-red. The 11-cycle case is the second direction in Test 8, which also waits for the first emergency to be released.

## 9. Adding a test

1. Add a block to the test sequence in `tb/traffic_top_tb.sv`, using the tasks:
   ```systemverilog
   $display("\n--- Test 11: ... ---");
   wait_state("EW_GREEN");     // wait for a fresh entry into a state
   press(0);                   // 0 = NS, 1 = EW
   check_latency(0, "T11");
   repeat (5) @(negedge clk);
   release_emerg(0);
   ```
2. The monitor, assertions, and coverage apply automatically. No other changes are needed.
3. If a new state or transition is added to the design, update `allowed_next`, `expected_len`, `expected_lights`, and the `legal` list in the coverage report.
