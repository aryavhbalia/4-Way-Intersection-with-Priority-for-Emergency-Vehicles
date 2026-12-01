#!/usr/bin/env python3
"""
Turn sim/traffic_top_tb.vcd into the waveform figures in docs/images/.

Usage (from the repo root):
    make wave                                   # produces sim/traffic_top_tb.vcd
    python3 docs/tools/plot_waveforms.py

Requires matplotlib. No other dependencies (includes a minimal VCD parser).
"""
import os
import re
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle

VCD = "sim/traffic_top_tb.vcd"
OUT = "docs/images"

STATES = ["NS_GREEN", "NS_YELLOW", "ALL_RED_A", "EW_GREEN",
          "EW_YELLOW", "ALL_RED_B", "EMERG_NS", "EMERG_EW"]
STATE_COLORS = {
    "NS_GREEN": "#C0DD97", "EW_GREEN": "#C0DD97",
    "NS_YELLOW": "#FAC775", "EW_YELLOW": "#FAC775",
    "ALL_RED_A": "#F7C1C1", "ALL_RED_B": "#F7C1C1",
    "EMERG_NS": "#F5C4B3", "EMERG_EW": "#F5C4B3",
}
SHORT = {"NS_GREEN": "NS_G", "NS_YELLOW": "NS_Y", "ALL_RED_A": "AR_A", "EW_GREEN": "EW_G",
         "EW_YELLOW": "EW_Y", "ALL_RED_B": "AR_B", "EMERG_NS": "EM_NS", "EMERG_EW": "EM_EW"}
LIGHT = {"R": "#E24B4A", "Y": "#EF9F27", "G": "#639922", "-": "#B4B2A9"}


# --------------------------------------------------------------------------
# minimal VCD parser
# --------------------------------------------------------------------------
def parse_vcd(path):
    ids, scope, sigs = {}, [], {}
    timescale_ps = 1
    t = 0
    with open(path) as f:
        text = f.read()
    m = re.search(r"\$timescale\s+(\d+)\s*(\w+)", text)
    if m:
        mult = {"fs": 1e-3, "ps": 1, "ns": 1e3, "us": 1e6}[m.group(2)]
        timescale_ps = int(m.group(1)) * mult
    header, _, body = text.partition("$enddefinitions")
    for tok in re.finditer(r"\$scope\s+\w+\s+(\S+)\s+\$end|\$upscope|\$var\s+\w+\s+\d+\s+(\S+)\s+(\S+)", header):
        if tok.group(1):
            scope.append(tok.group(1))
        elif tok.group(0).startswith("$upscope"):
            scope.pop()
        else:
            ident, name = tok.group(2), tok.group(3)
            full = ".".join(scope[1:] + [name])          # drop "TOP"
            ids.setdefault(ident, []).append(full)
            sigs[full] = []
    for line in body.splitlines():
        line = line.strip()
        if not line or line.startswith("$"):
            continue
        if line[0] == "#":
            t = int(line[1:]) * timescale_ps / 1000.0      # -> ns
        elif line[0] == "b":
            val, ident = line[1:].split()
            v = int(val, 2) if set(val) <= {"0", "1"} else None
            for n in ids.get(ident, []):
                sigs[n].append((t, v))
        elif line[0] in "01xz":
            v = int(line[0]) if line[0] in "01" else None
            for n in ids.get(line[1:], []):
                sigs[n].append((t, v))
    return sigs


def value_at(series, t):
    v = None
    for ts, val in series:
        if ts > t:
            break
        v = val
    return v


def segments(series, t0, t1):
    """[(start, end, value)] covering t0..t1"""
    out, cur = [], value_at(series, t0)
    start = t0
    for ts, val in series:
        if ts <= t0:
            continue
        if ts >= t1:
            break
        if val != cur:
            out.append((start, ts, cur))
            start, cur = ts, val
    out.append((start, t1, cur))
    return out


def rising_edges(series):
    prev, out = 0, []
    for t, v in series:
        if v == 1 and prev == 0:
            out.append(t)
        prev = v if v is not None else prev
    return out


# --------------------------------------------------------------------------
# drawing
# --------------------------------------------------------------------------
def light_color(r, y, g):
    if g == 1: return "G"
    if y == 1: return "Y"
    if r == 1: return "R"
    return "-"


def draw(sigs, t0, t1, rows, fname, title, markers=()):
    h = 0.62 * len(rows) + 1.3
    fig, ax = plt.subplots(figsize=(13, h))
    n = len(rows)
    for i, (label, kind, src) in enumerate(rows):
        y = n - 1 - i
        ax.text(t0 - (t1 - t0) * 0.012, y + 0.4, label, ha="right", va="center", fontsize=10)
        ax.axhline(y - 0.15, color="#eeeeee", lw=0.6, zorder=0)
        if kind == "bit":
            xs, ys = [], []
            for a, b, v in segments(sigs[src], t0, t1):
                lvl = y + (0.75 if v == 1 else 0.05)
                xs += [a, b]; ys += [lvl, lvl]
            ax.plot(xs, ys, color="#185FA5" if "clk" not in label else "#888780", lw=1.3)
        elif kind == "bus":
            for a, b, v in segments(sigs[src], t0, t1):
                ax.add_patch(Rectangle((a, y + 0.05), b - a, 0.7, fc="white", ec="#5F5E5A", lw=0.8))
                if b - a > (t1 - t0) * 0.012:
                    ax.text((a + b) / 2, y + 0.4, "" if v is None else str(v), ha="center", va="center", fontsize=8)
        elif kind == "state":
            for a, b, v in segments(sigs[src], t0, t1):
                name = STATES[v] if v is not None and v < len(STATES) else "?"
                ax.add_patch(Rectangle((a, y + 0.05), b - a, 0.7, fc=STATE_COLORS.get(name, "white"), ec="#5F5E5A", lw=0.8))
                char_w = (t1 - t0) * 0.0062          # approx width of one character at fontsize 7.5
                if b - a > char_w * (len(name) + 1):
                    ax.text((a + b) / 2, y + 0.4, name, ha="center", va="center", fontsize=7.5)
                elif b - a > char_w * (len(SHORT.get(name, name)) + 1):
                    ax.text((a + b) / 2, y + 0.4, SHORT.get(name, name), ha="center", va="center", fontsize=7.5)
        elif kind == "light":
            r, yy, g = src
            pts = sorted({t for s in (r, yy, g) for t, _ in sigs[s] if t0 < t < t1} | {t0, t1})
            for a, b in zip(pts, pts[1:]):
                c = light_color(value_at(sigs[r], a), value_at(sigs[yy], a), value_at(sigs[g], a))
                ax.add_patch(Rectangle((a, y + 0.05), b - a, 0.7, fc=LIGHT[c], ec="none"))
    for t, txt in markers:
        ax.axvline(t, color="#534AB7", lw=1, ls="--", zorder=5)
        ax.text(t, n + 0.15, txt, color="#534AB7", fontsize=8.5, ha="center", va="bottom")
    ax.set_xlim(t0, t1)
    ax.set_ylim(-0.3, n + 0.9)
    ax.set_yticks([])
    ax.set_xlabel("time (ns)")
    for s in ("top", "right", "left"):
        ax.spines[s].set_visible(False)
    ax.set_title(title, fontsize=12, loc="left", pad=22)
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, fname), dpi=150)
    plt.close(fig)
    print("wrote", os.path.join(OUT, fname))


def main():
    if not os.path.exists(VCD):
        sys.exit(f"{VCD} not found. Run 'make wave' first.")
    os.makedirs(OUT, exist_ok=True)
    s = parse_vcd(VCD)
    tb, top, fsm = "traffic_top_tb", "traffic_top_tb.dut", "traffic_top_tb.dut.u_fsm"
    ns_light = (f"{tb}.ns_r", f"{tb}.ns_y", f"{tb}.ns_g")
    ew_light = (f"{tb}.ew_r", f"{tb}.ew_y", f"{tb}.ew_g")

    ns_press = rising_edges(s[f"{tb}.emerg_ns_raw"])
    ew_press = rising_edges(s[f"{tb}.emerg_ew_raw"])
    ns_clean = rising_edges(s[f"{top}.emerg_ns"])
    ew_clean = rising_edges(s[f"{top}.emerg_ew"])

    # 1. normal cycle
    draw(s, 0, 330, [
        ("clk", "bit", f"{tb}.clk"),
        ("rst_n", "bit", f"{tb}.rst_n"),
        ("state", "state", f"{fsm}.state"),
        ("NS light", "light", ns_light),
        ("EW light", "light", ew_light),
        ("load", "bit", f"{top}.load"),
        ("load_val", "bus", f"{top}.load_val"),
        ("timer count", "bus", f"{top}.u_timer.count"),
        ("done", "bit", f"{top}.done"),
    ], "01_normal_cycle.png",
        "Normal cycle: FSM loads the timer on each transition, moves on when done pulses",
        markers=[(20, "reset released")])

    # 2. EW emergency cuts NS green short (first EW press)
    p = ew_press[0]
    draw(s, p - 60, p + 300, [
        ("emerg_ew_raw", "bit", f"{tb}.emerg_ew_raw"),
        ("emerg_ew (clean)", "bit", f"{top}.emerg_ew"),
        ("state", "state", f"{fsm}.state"),
        ("NS light", "light", ns_light),
        ("EW light", "light", ew_light),
    ], "02_preempt_cut_short.png",
        "EW emergency during NS green: green cut short, yellow and all-red still run in full",
        markers=[(p, "button pressed (bouncing)"), (ew_clean[0], "debounced")])

    # 3. NS emergency while NS already green: hold
    p = ns_press[0]
    draw(s, p - 60, p + 300, [
        ("emerg_ns_raw", "bit", f"{tb}.emerg_ns_raw"),
        ("emerg_ns (clean)", "bit", f"{top}.emerg_ns"),
        ("state", "state", f"{fsm}.state"),
        ("NS light", "light", ns_light),
        ("EW light", "light", ew_light),
    ], "03_preempt_hold.png",
        "NS emergency while NS is green: green is held (EMERG_NS) until the request is released",
        markers=[(p, "button pressed"), (ns_clean[0], "debounced")])

    # 4. debounce internals (first EW press)
    p = ew_press[0]
    sd = f"{top}.u_sync_ew"
    draw(s, p - 20, p + 110, [
        ("clk", "bit", f"{tb}.clk"),
        ("raw_in", "bit", f"{sd}.raw_in"),
        ("sync1 (FF1)", "bit", f"{sd}.sync1"),
        ("sync2 (FF2)", "bit", f"{sd}.sync2"),
        ("cnt", "bus", f"{sd}.cnt"),
        ("clean_out", "bit", f"{sd}.clean_out"),
    ], "04_debounce_internals.png",
        "Inside sync_debounce: 2-flop synchronizer, then clean_out changes only after 3 stable cycles",
        markers=[(p, "raw press")])

    # 5. glitch rejection (last EW raw pulse = Test 9)
    p = ew_press[-1]
    draw(s, p - 20, p + 120, [
        ("clk", "bit", f"{tb}.clk"),
        ("raw_in", "bit", f"{sd}.raw_in"),
        ("sync1 (FF1)", "bit", f"{sd}.sync1"),
        ("sync2 (FF2)", "bit", f"{sd}.sync2"),
        ("cnt", "bus", f"{sd}.cnt"),
        ("clean_out", "bit", f"{sd}.clean_out"),
    ], "05_glitch_rejected.png",
        "Short glitch: the counter resets before reaching 3, so clean_out never changes",
        markers=[(p, "1-cycle glitch")])

    # 6. both emergencies at once (the NS+EW press at the same time)
    both = [t for t in ns_press if any(abs(t - e) < 1 for e in ew_press)]
    if both:
        p = both[0]
        draw(s, p - 40, p + 420, [
            ("emerg_ns_raw", "bit", f"{tb}.emerg_ns_raw"),
            ("emerg_ew_raw", "bit", f"{tb}.emerg_ew_raw"),
            ("state", "state", f"{fsm}.state"),
            ("NS light", "light", ns_light),
            ("EW light", "light", ew_light),
        ], "06_both_emergencies.png",
            "Both emergencies at once: NS (already green) is served first, then EW",
            markers=[(p, "both pressed")])


if __name__ == "__main__":
    main()
