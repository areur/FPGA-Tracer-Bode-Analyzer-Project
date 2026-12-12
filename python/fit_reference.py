#!/usr/bin/env python3
"""
Reference model for the fitter (Checkpoint 2: "fixed-point sqrt + fit vs own Python reference").

Makes a set of test MOSFET curves, runs the same procedure as rtl/fitter.sv in floating
point, and writes tb/fit_vectors.txt for tb/tb_fitter.sv to load.

Procedure (same order as the hardware):
    1. fit sqrt(ID) vs VGS (least squares) over all points with ID >= MIN_FIT_UA
    2. sat = VDS > VGS - Vt for every point
    3. fit again over points with ID >= MIN_FIT_UA and sat = 1 (keep step 1 if this fails)
    4. sat flags again with the final Vt
    Vt = x-intercept, Kn = 2 m^2 (uA/V^2)
A fit fails if it has < 2 points, all points at one VGS, or a slope <= 0.

The point values are made like point_calc would produce them: integers in mV / uA,
ID clamped to 65535 uA, VGS/VDS fit in 15-bit signed.

Usage:  python3 fit_reference.py            (writes ../tb/fit_vectors.txt)
"""
import math
import os
import random

MIN_FIT_UA = 500
ID_MAX_UA = 65535
OUT_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tb", "fit_vectors.txt")


# ------------------------------------------------------------------ device model
def drain_current_ua(vgs_mv, vds_mv, vt_mv, kn_uapv2):
    """Square law with triode region. kn in uA/V^2, voltages in mV."""
    vov = (vgs_mv - vt_mv) / 1000.0
    vds = vds_mv / 1000.0
    if vov <= 0:
        return 0.0
    if vds >= vov:                       # saturation
        return kn_uapv2 / 2.0 * vov * vov
    return kn_uapv2 * (vov * vds - vds * vds / 2.0)   # triode


def make_curve(vt_mv, kn, rd_ohm, vdd_mv, n_steps, vgs_max_mv, noise, rng):
    """Drain fed from vdd through rd. Solve VDS = VDD - ID*RD at each VGS by bisection."""
    pts = []
    for i in range(n_steps):
        vgs = vgs_max_mv * i / (n_steps - 1)
        lo, hi = 0.0, vdd_mv
        for _ in range(80):
            vds = (lo + hi) / 2
            i_ua = drain_current_ua(vgs, vds, vt_mv, kn)
            if vdd_mv - i_ua * rd_ohm / 1000.0 > vds:   # uA * ohm / 1000 = mV
                lo = vds
            else:
                hi = vds
        vds = (lo + hi) / 2
        i_ua = drain_current_ua(vgs, vds, vt_mv, kn)
        i_ua *= 1.0 + rng.uniform(-noise, noise)
        vgs_i = int(round(vgs + rng.uniform(-2, 2)))       # a little ADC noise
        vds_i = int(round(vds + rng.uniform(-2, 2)))
        id_i = max(0, min(ID_MAX_UA, int(round(i_ua))))
        pts.append((vgs_i, id_i, vds_i))
    return pts


# ------------------------------------------------------------------ reference fit
def least_squares(pts):
    """Returns (ok, vt_mv, kn_uapv2, n) for sqrt(ID) vs VGS."""
    n = len(pts)
    if n < 2:
        return False, 0.0, 0.0, n
    xs = [p[0] for p in pts]
    ys = [math.sqrt(p[1]) for p in pts]
    sx, sy = sum(xs), sum(ys)
    sxx = sum(x * x for x in xs)
    sxy = sum(x * y for x, y in zip(xs, ys))
    d = n * sxx - sx * sx
    nm = n * sxy - sx * sy
    if d <= 0 or nm <= 0:
        return False, 0.0, 0.0, n
    m = nm / d                       # sqrt(uA) per mV
    b = (sy - m * sx) / n
    vt = -b / m                      # mV
    kn = 2.0 * m * m * 1e6           # uA/mV^2 -> uA/V^2
    return True, vt, kn, n


def reference_fit(pts):
    """Returns (fit_ok, vt, kn, n_fit, sat_flags)."""
    ok, vt, kn, n = least_squares([p for p in pts if p[1] >= MIN_FIT_UA])
    if not ok:
        return False, 0.0, 0.0, n, [0] * len(pts)
    sat = [1 if p[2] > p[0] - vt else 0 for p in pts]
    ok2, vt2, kn2, n2 = least_squares([p for p, s in zip(pts, sat) if p[1] >= MIN_FIT_UA and s])
    if ok2:
        vt, kn, n = vt2, kn2, n2
    sat = [1 if p[2] > p[0] - vt else 0 for p in pts]
    return True, vt, kn, n, sat


# ------------------------------------------------------------------ test cases
def build_cases():
    rng = random.Random(317)
    cases = []
    # 1. like the provided example log: Vt ~2079 mV, Kn ~111550, top points leave saturation
    cases.append(("example-like", make_curve(2079, 111550, 170, 5000, 37, 2833, 0.01, rng)))
    # 2. low-Vt device
    cases.append(("low Vt", make_curve(900, 50000, 100, 5000, 40, 2200, 0.01, rng)))
    # 3. high-Vt device, only a few points above threshold
    cases.append(("high Vt", make_curve(2900, 200000, 50, 5000, 32, 3200, 0.005, rng)))
    # 4. nothing above the minimum fit current -> fit fails
    cases.append(("all below min", make_curve(3100, 20000, 50, 5000, 32, 3200, 0.0, rng)))
    # 5. single point at the minimum fit current -> fit fails
    cases.append(("one point", [(0, 0, 5000)] * 10 + [(2500, 800, 4900)]))
    # 6. no points at all
    cases.append(("empty", []))
    # 7. points all at one VGS -> D = 0 -> fit fails
    cases.append(("same VGS", [(2000, 1000 + 100 * i, 4000) for i in range(5)]))
    # 8-27. random devices
    for k in range(20):
        vt = rng.uniform(800, 2600)
        kn = rng.uniform(20000, 250000)
        rd = rng.choice([20, 50, 100, 150, 200])
        top = min(3250, vt + rng.uniform(700, 1200))
        cases.append((f"random {k}", make_curve(vt, kn, rd, 5000, rng.randint(32, 64), top, 0.02, rng)))
    return cases


def main():
    cases = build_cases()
    with open(OUT_FILE, "w") as f:
        f.write(f"{len(cases)}\n")
        for name, pts in cases:
            ok, vt, kn, n_fit, sat = reference_fit(pts)
            f.write(f"CASE {len(pts)} {int(ok)} {vt:.4f} {kn:.4f} {n_fit}\n")
            for (vgs, i_ua, vds), s in zip(pts, sat):
                margin = abs(vds - (vgs - vt))   # how far from the saturation edge
                f.write(f"{vgs} {i_ua} {vds} {s} {int(margin > 2.0)}\n")
            print(f"{name:14s} n={len(pts):2d} ok={int(ok)} Vt={vt:8.1f} mV  Kn={kn:9.0f} uA/V^2  "
                  f"fit points={n_fit}  not saturated={len(pts) - sum(sat) if ok else '-'}")
    print(f"wrote {os.path.normpath(OUT_FILE)}")


if __name__ == "__main__":
    main()
