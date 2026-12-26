#!/usr/bin/env python3
"""Cuts footsteps, landings and gear movement sounds out of CC0 field recordings (stock/CREDITS.md).

    python3 -I tools/make_footsteps.py [--sources DIR]

Missing sources are downloaded into DIR (default source-candidates/world). Steps are picked by signal:
isolated, unclipped, and close to the recording's usual level and brightness. Needs ffmpeg and numpy.
"""
import argparse
import pathlib
import sys

import numpy as np

sys.path.append(str(pathlib.Path(__file__).resolve().parent))
from make_real_world import RATE, ROOT, STOCK, fetch, load, one_shot, shelve, write  # noqa: E402

VARIANTS = 6
HOP = RATE // 200

# surface: (recordings, low cut Hz)
SURFACES = {
    "concrete": ((459964, 456428), 70), "wood": ((543685, 798871), 60), "metal": ((809440, 834029, 698697), 90),
    "grate": ((777604, 786977, 669072, 650510), 90), "dirt": ((452633, 668657), 70), "gravel": ((556002,), 70),
    "sand": ((543714,), 70), "grass": ((556042,), 70), "mud": ((770097, 548384), 60), "snow": ((613849,), 70),
    "carpet": ((853599, 581398), 50), "tile": ((117631, 834027), 90), "water": ((342932, 861369), 90),
}
GEAR = {
    "light": (754248, 788342, 837948), "tactical": (378064, 878284), "rifle": (719241, 725403, 393732),
    "pistol": (725400, 755986), "heavy": (847479, 617023, 637356), "melee": (454624, 837948),
}
LANDINGS = (558477, 418538, 422750, 132901, 463670)


def envelope(x):
    n = len(x) // HOP
    return 20 * np.log10(np.sqrt((x[:n * HOP].reshape(n, HOP) ** 2).mean(1)) + 1e-7)


def events(sid, src, longest=0.45, isolated=True):
    """Every separate sound in a recording as (level dB, log centroid, samples)."""
    x = load(src / f"{sid}.ogg")
    e = envelope(shelve(x, 100.0))
    floor, top = np.percentile(e, 15), np.percentile(e, 99.5)
    threshold = floor + 0.4 * (top - floor)
    peaks = []
    for i in np.argsort(e)[::-1]:
        if e[i] < threshold:
            break
        if all(abs(i - p) >= 44 for p in peaks):
            peaks.append(i)
    peaks.sort()
    out = []
    for k, p in enumerate(peaks):
        a = p
        while a > 0 and p - a < 24 and e[a - 1] > max(e[p] - 24, floor + 3):
            a -= 1
        stop = peaks[k + 1] - 12 if k + 1 < len(peaks) else len(e)
        b = p
        while b < stop and b - a < longest * 200 and (b - p < 16 or e[b] > max(e[p] - 30, floor + 4)):
            b += 1
        cut = x[max(a - 2, 0) * HOP:b * HOP]
        if len(cut) < 0.12 * RATE or np.abs(cut).max() >= 0.999:
            continue
        if isolated and a > 8 and e[a - 8:a - 1].max() > e[p] - 8:
            continue
        spec = np.abs(np.fft.rfft(cut))
        centroid = np.log2((spec * np.fft.rfftfreq(len(cut), 1 / RATE)).sum() / (spec.sum() + 1e-9) + 1)
        out.append((e[p], centroid, cut))
    return out


def typical(found, count):
    """The count events nearest the usual level and brightness of their own recording."""
    level = np.median([f[0] for f in found])
    centroid = np.median([f[1] for f in found])
    return sorted(found, key=lambda f: abs(f[0] - level) / 6 + abs(f[1] - centroid))[:count]


def pool(sids, src, **how):
    """Events from several recordings, taken in turn so one does not crowd the others out."""
    ranked = []
    for sid in sids:
        found = events(sid, src, **how)
        if len(found) < 2:
            found = events(sid, src, **{**how, "isolated": False})
        if found:
            ranked.append(typical(found, VARIANTS * 2))
    out = []
    for i in range(VARIANTS * 2):
        out.extend(r[i] for r in ranked if i < len(r))
    return out


def mix(parts):
    out = np.zeros(max(len(s) + int(at * RATE) for s, at, _ in parts))
    for s, at, gain in parts:
        i = int(at * RATE)
        out[i:i + len(s)] += s / (np.abs(s).max() + 1e-9) * gain
    return out


def pitched(x, ratio):
    return np.interp(np.arange(0, len(x) - 1, ratio), np.arange(len(x)), x)


def put(folder, name, x):
    (STOCK / folder).mkdir(exist_ok=True)
    write(f"{folder}/{name}.ogg", x)


def surfaces(src):
    for surface, (sids, low) in SURFACES.items():
        found = pool(sids, src)[:VARIANTS * 2]
        if len(found) < VARIANTS:
            raise SystemExit(f"{surface}: only {len(found)} usable steps")
        ranked = sorted(found, key=lambda f: f[0])
        folder, stem = ("water", "footstep_water") if surface == "water" else ("footsteps", f"footstep_{surface}")
        # The softer half is the walk, the harder half the run.
        for i, f in enumerate(ranked[:VARIANTS]):
            put(folder, f"{stem}_{i}", one_shot(f[2], -3.0, -21.0, low))
        for i, f in enumerate(ranked[-VARIANTS:]):
            put(folder, f"{stem}_run_{i}", one_shot(f[2], -2.0, -19.0, low))
        if surface == "water":
            continue
        # A landing is both feet: two of the hardest steps, a heartbeat apart, a shade lower.
        for i in range(3):
            a, b = ranked[-1 - i][2], ranked[-1 - (i + 2) % len(ranked)][2]
            both = mix(((pitched(a, 0.88), 0.0, 1.0), (pitched(b, 0.94), 0.022 + 0.006 * i, 0.8)))
            put("landing", f"land_{surface}_{i}", one_shot(both, -2.0, -17.0, low * 0.7))
        print(f"{surface}: {len(found)} steps")


def landings(src):
    found = [f for sid in LANDINGS for f in events(sid, src, longest=0.6, isolated=False)]
    ranked = sorted(found, key=lambda f: f[0])
    n = len(ranked)
    takes = {"light": (ranked[n // 2][2], -5.0, -22.0, 1.0), "medium": (ranked[n * 3 // 4][2], -3.0, -19.0, 0.95),
             "hard": (mix(((ranked[-1][2], 0.0, 1.0), (ranked[-2][2], 0.028, 0.8))), -2.0, -16.0, 0.86)}
    for name, (x, peak, rms, ratio) in takes.items():
        put("landing", f"landing_{name}", one_shot(pitched(x, ratio), peak, rms, 45.0))


def gear(src):
    for kind, sids in GEAR.items():
        found = pool(sids, src, longest=0.38, isolated=False)[:VARIANTS]
        if len(found) < VARIANTS:
            raise SystemExit(f"{kind}: only {len(found)} usable takes")
        for i, f in enumerate(found):
            x = f[2].copy()
            fade = int(0.03 * RATE)
            x[:fade] *= np.linspace(0, 1, fade)
            put("gear", f"gear_{kind}_{i}", one_shot(x, -6.0, -24.0, 160.0))
        print(f"gear {kind}: {len(found)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sources", default=str(ROOT / "source-candidates" / "world"))
    src = pathlib.Path(ap.parse_args().sources)
    fetch(src, [s for sids, _ in SURFACES.values() for s in sids] + [s for v in GEAR.values() for s in v] + list(LANDINGS))
    surfaces(src)
    landings(src)
    gear(src)


if __name__ == "__main__":
    main()
