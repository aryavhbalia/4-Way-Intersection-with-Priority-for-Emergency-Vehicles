# Design Notes

This document explains how each module works and why it was built that way. For a summary, see the [README](../README.md).

- [1. Requirements](#1-requirements)
- [2. Architecture](#2-architecture)
- [3. traffic_fsm](#3-traffic_fsm)
- [4. timer](#4-timer)
- [5. sync_debounce](#5-sync_debounce)
- [6. traffic_top](#6-traffic_top)
- [7. Timing and latency analysis](#7-timing-and-latency-analysis)
- [8. Running on real hardware](#8-running-on-real-hardware)
- [9. Known limitations](#9-known-limitations)

---

## 1. Requirements

| # | Requirement |
|---|---|
| R1 | Control a 4-way intersection with two light sets: north-south (NS) and east-west (EW). |
| R2 | Normal cycle: NS green, NS yellow, all red, EW green, EW yellow, all red, repeat. |
| R3 | Green, yellow, and all-red durations are configurable. |
| R4 | **Safety:** NS and EW must never be green or yellow at the same time. |
| R5 | A green must always be followed by yellow, and yellow by red. |
| R6 | An emergency request for a direction gives that direction green as soon as it is safe. |
| R7 | The emergency green is held for as long as the request stays active. |
| R8 | Emergency inputs are asynchronous, noisy buttons/sensors and must be synchronized and debounced. |
| R9 | After reset, the intersection shows all red. |

## 2. Architecture

![Architecture](images/architecture.png)

The design is split by responsibility:

| Block | Decides | Does not know about |
|---|---|---|
| `sync_debounce` | Whether the emergency input is really on | States, timing of lights |
| `traffic_fsm` | Which phase the intersection is in, and which lights are on | How long a phase lasts in cycles, input noise |
| `timer` | When the current phase's time is up | What the phase is |

The FSM is control, the timer is datapath. They communicate through a small handshake (`load`, `load_val`, `done`). Keeping them separate means the FSM stays readable (one case item per state) and the timer can be resized with a single parameter.

## 3. traffic_fsm

### 3.1 States

```systemverilog
typedef enum logic [2:0] {
    NS_GREEN, NS_YELLOW, ALL_RED_A,
    EW_GREEN, EW_YELLOW, ALL_RED_B,
    EMERG_NS, EMERG_EW
} state_t;
```

Eight states fit exactly in 3 bits. Using an `enum` instead of raw numbers makes the case statement readable and makes simulators display state names in waveforms.

![State diagram](images/state_diagram.png)

Two all-red states (`ALL_RED_A` after NS, `ALL_RED_B` after EW) are needed because the FSM has to remember which direction goes next. With a single all-red state, the FSM would not know whether to go to NS or EW green.

### 3.2 Structure: Moore machine, two blocks

```
always_ff   : state <= next_state         (the only flip-flops: state and start)
always_comb : next_state, lights, load, load_val  =  f(state, done, start, emerg_ns, emerg_ew)
```

The lights depend **only on `state`**, so this is a Moore machine. Inputs (`done`, emergency signals) only affect `next_state`. The result is that lights can only change on a clock edge. A glitch on an input in the middle of a cycle can never flicker a light, which is the property you want for a safety output.

The `always_comb` block starts with defaults:

```systemverilog
next_state = state;   // stay unless a rule says otherwise
load       = 1'b0;    // don't restart the timer
load_val   = '0;
all lights = 1'b0;
```

Then each case item overrides only what it needs. This guarantees every output is assigned on every path, so no latches are inferred, and "stay in the current state" is the default behavior.

### 3.3 Transition rules

| From | Condition (checked top to bottom) | To | Loads timer with |
|---|---|---|---|
| NS_GREEN | `emerg_ns` | EMERG_NS | (not used) |
| | `emerg_ew` | NS_YELLOW | YELLOW |
| | `done \|\| start` | NS_YELLOW | YELLOW |
| NS_YELLOW | `done \|\| start` | ALL_RED_A | ALLRED |
| ALL_RED_A | `done \|\| start` and `emerg_ew` | EMERG_EW | (not used) |
| | `done \|\| start` and `emerg_ns` | EMERG_NS | (not used) |
| | `done \|\| start` | EW_GREEN | GREEN |
| EW_GREEN | `emerg_ew` | EMERG_EW | (not used) |
| | `emerg_ns` | EW_YELLOW | YELLOW |
| | `done \|\| start` | EW_YELLOW | YELLOW |
| EW_YELLOW | `done \|\| start` | ALL_RED_B | ALLRED |
| ALL_RED_B | `done \|\| start` and `emerg_ns` | EMERG_NS | (not used) |
| | `done \|\| start` and `emerg_ew` | EMERG_EW | (not used) |
| | `done \|\| start` | NS_GREEN | GREEN |
| EMERG_NS | `!emerg_ns` | NS_YELLOW | YELLOW |
| EMERG_EW | `!emerg_ew` | EW_YELLOW | YELLOW |

Key decisions:

- **Only greens can be cut short.** Yellow and all-red always run their full time, because cutting them would violate R5 or give cross traffic too little clearance time.
- **Holding a green:** if the emergency is for the direction that already has green, the FSM moves to the EMERG state with the same lights. Nothing visibly changes, but the green no longer ends when the timer finishes.
- **Priority inside a green state:** the request for the current green direction is checked first, so a vehicle that already has green keeps it.
- **Priority inside an all-red state:** each all-red state checks the direction that would normally go next first (`ALL_RED_A` checks EW, `ALL_RED_B` checks NS). This keeps the normal alternation when both directions request.
- **EMERG states don't use the timer.** They wait only for the request to drop, then load the yellow time on the way out.

### 3.4 The `start` flag

After reset, the timer's count is 0 and `done` only pulses on a 1 to 0 transition, so `done` would never arrive and the FSM would stay in ALL_RED_B forever. A one-cycle `start` register solves this:

```systemverilog
if (!rst_n) begin state <= ALL_RED_B; start <= 1'b1; end
else        begin state <= next_state; start <= 1'b0; end
```

`start` is 1 for exactly the first cycle after reset is released. Every timed transition checks `done || start`, so the first transition out of ALL_RED_B happens immediately and loads the timer. After that, `done` drives everything.

### 3.5 Reset

Asynchronous, active-low reset (`negedge rst_n` in the sensitivity list). The FSM goes to ALL_RED_B immediately, without waiting for a clock edge, so the intersection is all red even if the clock is not running yet (R9).

## 4. timer

```systemverilog
if (load)               count <= load_val;
else if (count != '0) begin
    count <= count - 1'b1;
    if (count == 1) done <= 1'b1;
end
```

- **`load` has priority** over counting down. When the FSM changes phase in the middle of a countdown (an emergency), the new duration replaces the old one immediately.
- **Stops at 0.** Without the `count != 0` check, 0 - 1 would wrap to 255 and the timer would restart by itself.
- **`done` is a single-cycle pulse.** It defaults to 0 every cycle and is set only on the edge where `count` goes from 1 to 0. Because `<=` reads values from before the edge, "count is 1 now" means "count becomes 0 on this edge".
- **`WIDTH` parameter.** 8 bits is enough for simulation. At 100 MHz a 30-second green is 3,000,000,000 cycles, which needs 32 bits. The same RTL handles both.

### 4.1 Why the FSM loads `TICKS - 1`

Loading value N makes `count` reach 0 after N edges. `done` is then high for one more cycle, and the state changes on the edge after that. So a state lasts N + 1 cycles. Loading `TICKS - 1` makes each state last exactly `TICKS` cycles.

Example with `TICKS = 5`, so `load_val = 4`:

| Rising edge | 0 (load) | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|---|
| `count` after the edge | 4 | 3 | 2 | 1 | 0 | 0 |
| `done` after the edge | 0 | 0 | 0 | 0 | 1 | 0 |
| state | entered | same | same | same | same | **changes** |

The state is entered at edge 0 and left at edge 5: exactly 5 cycles.

This is visible in the normal-cycle waveform:

![Normal cycle](images/01_normal_cycle.png)

Consequence: every duration must be at least 2. A duration of 1 would load 0, and the timer never produces `done` from 0.

## 5. sync_debounce

### 5.1 Synchronizer

The emergency buttons are asynchronous to `clk`. If an input changes inside a flip-flop's setup/hold window, the flip-flop can go metastable (output temporarily between 0 and 1). Two flip-flops in series give the first one a full clock period to resolve before the second samples it:

```systemverilog
sync1 <= raw_in;    // may go metastable
sync2 <= sync1;     // settled; only this is used downstream
```

This works only because of nonblocking assignment: `sync2` gets the value `sync1` had before the edge, so each stage adds one cycle of delay.

### 5.2 Debounce

```systemverilog
if (sync2 == clean_out)              cnt <= '0;            // nothing changing
else if (cnt == STABLE_CYCLES - 1) begin clean_out <= sync2; cnt <= '0; end
else                                 cnt <= cnt + 1'b1;    // different, keep counting
```

`clean_out` changes only after `sync2` has held a new value for `STABLE_CYCLES` consecutive cycles. Any bounce back resets the count.

![Debounce internals](images/04_debounce_internals.png)

A pulse shorter than `STABLE_CYCLES` never reaches the output:

![Glitch rejected](images/05_glitch_rejected.png)

## 6. traffic_top

Pure structure, no logic. It instantiates two `sync_debounce` blocks, one `traffic_fsm`, and one `timer`, and passes the duration parameters down so the FSM and timer always agree on `WIDTH`.

## 7. Timing and latency analysis

### 7.1 Input latency

From a stable button press to `emerg_*` (clean) going high:

| Stage | Cycles |
|---|---|
| Sample into `sync1` | up to 1 |
| `sync1` to `sync2` | 1 |
| Debounce (`STABLE_CYCLES = 3`) | 3 |
| **Total** | **about 5** |

Bouncing extends this, because the debounce count restarts on every bounce.

### 7.2 Emergency response latency

From `emerg_*` going high to the emergency direction getting green:

| Situation when the request arrives | Extra cycles |
|---|---|
| Requested direction is already green | 1 (next edge, enter EMERG) |
| Other direction is green | 1 + YELLOW + ALLRED |
| Other direction is yellow | up to YELLOW + ALLRED |
| All-red | up to ALLRED |
| The other direction is in its own EMERG state | until that request is released (see limitations) |

With YELLOW = ALLRED = 2, the worst normal case is about 5 + 1 + 2 + 2 = 10 cycles. The testbench measures 6 to 11 cycles across all scenarios and enforces a limit of 15.

### 7.3 Clock timing

All logic is a few levels of LUTs between flip-flops (a 3-bit state register, an 8-bit counter, small comparators), far below the 10 ns period of a 100 MHz clock. The asynchronous inputs are excluded from timing analysis with `set_false_path` in [`constraints/traffic_top.xdc`](../constraints/traffic_top.xdc), because the synchronizer handles them by design.

## 8. Running on real hardware

The default parameters are sized for simulation. For a 100 MHz board:

| Parameter | Simulation | Real time at 100 MHz |
|---|---|---|
| `WIDTH` | 8 | 32 |
| `GREEN_TICKS` | 5 to 10 | 3,000,000,000 (30 s) |
| `YELLOW_TICKS` | 2 | 400,000,000 (4 s) |
| `ALLRED_TICKS` | 2 | 200,000,000 (2 s) |
| `STABLE_CYCLES` | 3 | about 1,000,000 (10 ms) |

`sync_debounce` currently uses a fixed 8-bit counter, so `STABLE_CYCLES` above 256 needs the counter widened. The clean fix is to size it from the parameter: `logic [$clog2(STABLE_CYCLES)-1:0] cnt;`.

## 9. Known limitations

- **Emergency starvation:** if one direction's emergency stays active indefinitely, the other direction's emergency waits indefinitely. A real controller would add a maximum emergency hold time.
- **Debounce counter width** is fixed at 8 bits (see section 8).
- **No pedestrian phase** and no vehicle sensing; the normal cycle is purely timed.
