# Traffic Light Controller with Emergency Vehicle Preemption

A synthesizable SystemVerilog controller for a 4-way intersection. It runs a timed north-south / east-west light cycle and preempts it when an emergency vehicle is detected. Before the emergency direction gets green, the intersection always clears safely through yellow and all-red.

The design is verified with a self-checking testbench: procedural checks every cycle, SVA safety assertions, transition coverage, and deliberate bug injection to prove the testbench catches real errors.

```
PASS: 0 errors (103 state changes checked)
Coverage: 14 / 14 legal transitions
```

**Highlights**

- 8-state **Moore FSM** using `enum` state encoding, an `always_ff` state register, and `always_comb` next-state/output logic
- **Control / datapath split:** the FSM handshakes with a parameterized down-counter timer (`load`, `load_val`, single-cycle `done`)
- **Asynchronous inputs handled correctly:** 2-flop synchronizer plus debounce on each emergency input
- **Self-checking testbench:** order, duration, stuck, lights, safety, latency, and glitch checks, plus 7 SVA assertions
- **14/14 transition coverage** across 10 scenarios with bouncing, clock-unaligned button presses
- **5/5 injected bugs caught**, including one that only coverage could detect
- Runs in **Vivado (xsim)** and **Verilator 5** with identical results

---

## Contents

- [How it works](#how-it-works)
- [Architecture](#architecture)
- [State machine](#state-machine)
- [Emergency preemption rules](#emergency-preemption-rules)
- [Key design decisions](#key-design-decisions)
- [Verification](#verification)
- [Waveforms](#waveforms)
- [Repository layout](#repository-layout)
- [Running the simulation](#running-the-simulation)
- [Synthesis](#synthesis)
- [Limitations and future work](#limitations-and-future-work)

Detailed documents: **[Design notes](docs/design.md)** &nbsp;|&nbsp; **[Verification plan and results](docs/verification.md)**

---

## How it works

1. **Normal operation:** the lights cycle through NS green, NS yellow, all red, EW green, EW yellow, all red. Each phase lasts a configurable number of clock cycles, counted by the timer.
2. **Emergency request:** a button or sensor for one direction goes high. The signal passes through a synchronizer and debounce filter, which takes about 5 clock cycles.
3. **Preemption:** if the requested direction already has green, that green is held. Otherwise, the current green ends early and the intersection goes through yellow and all-red, then the requested direction gets green.
4. **Hold and release:** the emergency green stays on for as long as the request is active. When it's released, that direction goes to yellow and the normal cycle resumes.

## Architecture

![Architecture](docs/images/architecture.png)

| Module | File | Role |
|---|---|---|
| `traffic_top` | [`rtl/traffic_top.sv`](rtl/traffic_top.sv) | Top level. Instantiates and connects everything. Phase durations are parameters. |
| `traffic_fsm` | [`rtl/traffic_fsm.sv`](rtl/traffic_fsm.sv) | 8-state Moore FSM. Decides the phase and drives the 6 light outputs. |
| `timer` | [`rtl/timer.sv`](rtl/timer.sv) | Parameterized down-counter. Loads a duration, counts to 0, pulses `done` for one cycle. |
| `sync_debounce` | [`rtl/sync_debounce.sv`](rtl/sync_debounce.sv) | 2-flop synchronizer, then accepts a new value only after it holds for `STABLE_CYCLES` cycles. |

**Ports of `traffic_top`**

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | System clock |
| `rst_n` | in | 1 | Asynchronous active-low reset |
| `emerg_ns_raw` | in | 1 | Raw (asynchronous, bouncy) NS emergency request |
| `emerg_ew_raw` | in | 1 | Raw (asynchronous, bouncy) EW emergency request |
| `ns_r`, `ns_y`, `ns_g` | out | 1 each | North-south lights |
| `ew_r`, `ew_y`, `ew_g` | out | 1 each | East-west lights |

**Parameters of `traffic_top`**

| Parameter | Default | Description |
|---|---|---|
| `WIDTH` | 8 | Timer width in bits. Use 32 for real-time durations at 100 MHz. |
| `GREEN_TICKS` | 5 | Green duration in clock cycles |
| `YELLOW_TICKS` | 2 | Yellow duration in clock cycles |
| `ALLRED_TICKS` | 2 | All-red duration in clock cycles. Every duration must be 2 or more. |

## State machine

![State diagram](docs/images/state_diagram.png)

Bold arrows are the normal cycle. Orange arrows are emergency paths. Dashed arrows are greens cut short by an emergency on the other road.

| State | NS | EW | Duration | Leaves when |
|---|---|---|---|---|
| `NS_GREEN` | green | red | GREEN (or less) | timer done, or any emergency |
| `NS_YELLOW` | yellow | red | YELLOW, always in full | timer done |
| `ALL_RED_A` | red | red | ALLRED, always in full | timer done, then picks EW green or an EMERG state |
| `EW_GREEN` | red | green | GREEN (or less) | timer done, or any emergency |
| `EW_YELLOW` | red | yellow | YELLOW, always in full | timer done |
| `ALL_RED_B` | red | red | ALLRED, always in full | timer done, then picks NS green or an EMERG state |
| `EMERG_NS` | green | red | while `emerg_ns` = 1 | `emerg_ns` released |
| `EMERG_EW` | red | green | while `emerg_ew` = 1 | `emerg_ew` released |

Reset enters `ALL_RED_B`, so the first thing the intersection shows is all red.

## Emergency preemption rules

| Current state | Emergency for the same direction | Emergency for the other direction |
|---|---|---|
| A green | Hold it (enter that direction's EMERG state) | End green now, go to yellow |
| A yellow | Finish yellow | Finish yellow |
| An all-red | When done, enter that direction's EMERG state | When done, enter that direction's EMERG state |
| An EMERG state | Keep holding | Wait until the current emergency is released |

**Both directions at once:** in a green state, the current green direction wins. In an all-red state, the direction that would normally go next is checked first (EW after `ALL_RED_A`, NS after `ALL_RED_B`), so the normal alternation is kept.

## Key design decisions

- **Moore outputs.** Lights depend only on the current state, so they can only change on a clock edge. An input glitch in the middle of a cycle can't flicker a light.
- **Defaults first in `always_comb`.** Every output gets a default (stay in state, timer idle, all lights off) before the `case`. Every signal is assigned on every path, so no latches are inferred.
- **Exact phase durations.** The FSM loads `TICKS - 1`, because the cycle where `done` is high is the last cycle of the phase. A green of 5 lasts exactly 5 cycles. ([details](docs/design.md#41-why-the-fsm-loads-ticks---1))
- **`start` flag.** The timer starts at 0 after reset, and `done` only pulses on a 1-to-0 count, so a one-cycle `start` register kicks off the first phase.
- **Only greens are cut short.** Yellow and all-red always run in full, so drivers always get a warning and the intersection always clears.
- **Asynchronous reset to a safe state.** The FSM goes to all red immediately on reset, without waiting for a clock edge.
- **Synchronizer before debounce.** The 2-flop synchronizer removes metastability. The debounce counter then rejects bounces and glitches shorter than `STABLE_CYCLES`.

## Verification

Full details: **[docs/verification.md](docs/verification.md)**

**Checks** run by the testbench monitor on every clock cycle:

| Check | Rule |
|---|---|
| Order | Every transition must be one of the 14 legal transitions |
| Duration | Yellow and all-red exact. Green never longer than set (may be shortened by an emergency). |
| Stuck | No timed state lasts longer than its duration |
| Lights | Outputs match the current state |
| Safety | NS and EW never green or yellow at the same time |
| Latency | An emergency reaches its EMERG state within 15 cycles of the press |
| Glitch | A 1-cycle pulse never gets through the debouncer |

**SVA assertions:** no conflicting directions; exactly one bulb on per direction; green can only end in yellow; yellow can only end in red.

**Scenarios:** normal cycle; each direction's emergency during each direction's green (cut-short and hold cases); requests arriving during yellow/all-red; both emergencies at once; a 1-cycle glitch; recovery to normal. Every press bounces and is not aligned to the clock.

**Bug injection.** To check the testbench itself, 5 bugs were inserted one at a time. All 5 produced FAIL:

| Injected bug | Caught by |
|---|---|
| Cut-short path forgets to load the yellow time | duration, stuck |
| All-red state skipped | order, coverage |
| EMERG_EW lights NS green | lights, safety, SVA |
| Debouncer removed | glitch check |
| ALL_RED_A ignores the EW emergency | coverage only |

## Waveforms

These are generated from the simulation by [`docs/tools/plot_waveforms.py`](docs/tools/plot_waveforms.py).

**Normal cycle:** the FSM pulses `load` on each transition. The timer counts down and pulses `done`, which advances the FSM.

![Normal cycle](docs/images/01_normal_cycle.png)

**Emergency on the other road:** an EW request during NS green cuts the green short. Yellow and all-red still run in full, then EW gets green and holds it until the request is released.

![Cut short](docs/images/02_preempt_cut_short.png)

**Emergency on the road that already has green:** the green is simply held.

![Hold](docs/images/03_preempt_hold.png)

**Both at once:** NS (already green) is served first, then EW.

![Both](docs/images/06_both_emergencies.png)

**Inside the debouncer:** the bouncing raw input passes through two flip-flops, then the counter has to reach 3 before `clean_out` changes.

![Debounce](docs/images/04_debounce_internals.png)

**Glitch rejected:** a short pulse resets the counter before it reaches 3, so `clean_out` never changes.

![Glitch](docs/images/05_glitch_rejected.png)

## Repository layout

```
traffic-light-controller/
├── rtl/                        synthesizable design
│   ├── traffic_top.sv
│   ├── traffic_fsm.sv
│   ├── timer.sv
│   └── sync_debounce.sv
├── tb/
│   └── traffic_top_tb.sv       self-checking testbench, assertions, coverage
├── constraints/
│   └── traffic_top.xdc         100 MHz clock + Basys 3 pins (Artix-7)
├── sim/
│   ├── run_xsim.sh             Vivado simulator, Linux
│   └── run_xsim.bat            Vivado simulator, Windows
├── synth/
│   └── synth.tcl               Vivado batch synthesis + implementation
├── docs/
│   ├── design.md               design notes
│   ├── verification.md         test plan and results
│   ├── diagrams/*.dot          Graphviz sources
│   ├── images/                 diagrams and waveform plots
│   └── tools/plot_waveforms.py VCD to waveform plots
├── results/
│   └── sim_log.txt             latest simulation output
└── Makefile                    Verilator flow
```

## Running the simulation

**Vivado GUI**
1. Add the four files in `rtl/` as design sources and `tb/traffic_top_tb.sv` as a simulation source.
2. Set `traffic_top_tb` as the simulation top.
3. Set the run time to run to completion: **Settings → Simulation → Simulation → `xsim.simulate.runtime` = `all`**. The default 1000 ns stops partway through the tests.
4. Run **Behavioral Simulation**. The Tcl console ends with the coverage report and `PASS`.

**Vivado command line**
```bash
bash sim/run_xsim.sh        # Linux
sim\run_xsim.bat            # Windows, in a Vivado command prompt
```

**Verilator 5**
```bash
make sim                    # run the testbench, log saved to results/sim_log.txt
make wave                   # also dump sim/traffic_top_tb.vcd for GTKWave
python3 docs/tools/plot_waveforms.py   # regenerate docs/images/ from the VCD
```

## Synthesis

Target: Artix-7 `xc7a35tcpg236-1` (Digilent Basys 3), 100 MHz clock. Constraints in [`constraints/traffic_top.xdc`](constraints/traffic_top.xdc).

```bash
vivado -mode batch -source synth/synth.tcl
```

Reports are written to `results/` (`utilization_impl.rpt`, `timing_summary.rpt`).

The asynchronous button inputs are excluded from timing analysis with `set_false_path`, because the synchronizer handles them by design.

## Limitations and future work

- **Real-time parameters.** The defaults are sized for simulation. For real durations at 100 MHz, set `WIDTH = 32` (30 s = 3×10⁹ cycles) and raise `STABLE_CYCLES` to about 10 ms. The debounce counter is currently fixed at 8 bits and should be sized with `$clog2(STABLE_CYCLES)`. See [design notes, section 8](docs/design.md#8-running-on-real-hardware).
- **Emergency starvation.** If one emergency is held indefinitely, an emergency in the other direction waits indefinitely. A maximum hold time would fix this.
- **Possible extensions:** pedestrian crossing phase, vehicle sensors for actuated (non-fixed) timing, functional coverage with covergroups, formal property checking of the safety assertions.

---

**Author:** Aryav Balia &nbsp;|&nbsp; **License:** [MIT](LICENSE)
