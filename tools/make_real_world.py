#!/usr/bin/env python3
"""Builds the metal, water and room sounds from CC0 field recordings (stock/CREDITS.md).

    python3 tools/make_real_world.py [--sources DIR]

Missing sources are downloaded into DIR (default source-candidates/world, ignored by git): the public
previews of the Freesound pages below, all CC0 1.0. Needs ffmpeg and numpy.
"""
import argparse
import pathlib
import re
import subprocess
import urllib.request

import numpy as np

RATE = 44100
ROOT = pathlib.Path(__file__).resolve().parent.parent
STOCK = ROOT / "addons" / "gs_audio" / "stock"
SOURCES = (834029, 182263, 351371, 342932, 585744, 870748, 627789, 212781, 177479)


def fetch(folder: pathlib.Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)

    def get(url):
        req = urllib.request.Request(url, headers={"User-Agent": "asset-fetch"})
        return urllib.request.urlopen(req, timeout=120).read()

    for sid in SOURCES:
        out = folder / f"{sid}.ogg"
        if out.exists():
            continue
        page = get(f"https://freesound.org/s/{sid}/").decode("utf-8", "replace")
        if "publicdomain/zero" not in page:
            raise SystemExit(f"{sid}: the page no longer says CC0")
        url = re.search(rf"https://cdn\.freesound\.org/previews/\d+/{sid}_\d+-[hl]q\.(?:mp3|ogg)", page).group(0)
        out.write_bytes(get(url.replace("-lq.", "-hq.").rsplit(".", 1)[0] + ".ogg"))


def load(path, start=0.0, end=None, channels=1, pitch=1.0) -> np.ndarray:
    cut = ["-ss", str(start)] + ([] if end is None else ["-t", str(end - start)])
    chain = f"aresample={RATE},asetrate={int(RATE * pitch)},aresample={RATE}"
    raw = subprocess.run(["ffmpeg", "-v", "error", *cut, "-i", str(path), "-af", chain, "-ac", str(channels),
                          "-f", "f32le", "-"], capture_output=True, check=True).stdout
    x = np.frombuffer(raw, np.float32).astype(float)
    return x.reshape(-1, channels) if channels > 1 else x


def shelve(x: np.ndarray, low_cut: float, high_cut: float = 16000.0) -> np.ndarray:
    """Zero-phase band limit: rumble below low_cut and hiss above high_cut roll off."""
    spec = np.fft.rfft(x, axis=0)
    freq = np.fft.rfftfreq(len(x), 1 / RATE)
    gain = 1 / np.sqrt(1 + (low_cut / np.maximum(freq, 1e-3)) ** 6) / np.sqrt(1 + (freq / high_cut) ** 8)
    return np.fft.irfft(spec * (gain if x.ndim == 1 else gain[:, None]), len(x), axis=0)


def one_shot(x: np.ndarray, peak_db: float, rms_db: float, low_cut: float) -> np.ndarray:
    """A single hit or step: starts on its attack, fades out, levelled by RMS under a soft ceiling."""
    x = shelve(x, low_cut)
    loud = np.flatnonzero(np.abs(x) > np.abs(x).max() * 0.06)
    x = x[max(loud[0] - 64, 0):]
    fade = min(int(0.08 * RATE), len(x) // 2)
    x[-fade:] *= np.linspace(1, 0, fade) ** 2
    x[:32] *= np.linspace(0, 1, 32)
    x *= 10 ** (rms_db / 20) / np.sqrt(np.mean(x ** 2))
    ceiling = 10 ** (peak_db / 20)
    return np.tanh(x / ceiling) * ceiling


def bed(x: np.ndarray, lufs: float = -24.0, seconds: float = 32.0, fade: float = 2.0) -> np.ndarray:
    """A seamless stereo loop: the tail is crossfaded into the head, then levelled."""
    n, f = int(seconds * RATE), int(fade * RATE)
    x = x[:n + f]
    ramp = np.linspace(0, np.pi / 2, f)[:, None]
    out = x[:n].copy()
    out[:f] = out[:f] * np.sin(ramp) + x[n:n + f] * np.cos(ramp)
    log = subprocess.run(["ffmpeg", "-nostats", "-f", "f32le", "-ar", str(RATE), "-ac", "2", "-i", "-",
                          "-af", "ebur128", "-f", "null", "-"], input=out.astype(np.float32).tobytes(),
                         capture_output=True, check=True).stderr.decode()
    out *= 10 ** ((lufs - float(re.findall(r"I:\s+(-?[\d.]+)", log)[-1])) / 20)
    return np.tanh(out / 0.7) * 0.7


def stereo(path, start, seconds, offset) -> np.ndarray:
    """A mono recording opened out: the right channel is the same take [offset] seconds later."""
    n = int((seconds + 2.0) * RATE)
    left = load(path, start, start + seconds + 2.5)[:n]
    right = load(path, start + offset, start + offset + seconds + 2.5)[:n]
    return np.stack([left, right], 1)


def write(name: str, x: np.ndarray) -> None:
    channels = 1 if x.ndim == 1 else 2
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", str(channels), "-i", "-",
                    "-c:a", "libvorbis", "-q:a", "4" if channels == 1 else "2", str(STOCK / name)],
                   input=x.astype(np.float32).tobytes(), check=True)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sources", default=str(ROOT / "source-candidates" / "world"))
    src = pathlib.Path(ap.parse_args().sources)
    fetch(src)
    at = lambda sid: src / f"{sid}.ogg"
    (STOCK / "water").mkdir(exist_ok=True)
    # Boots on a metal structure, one recorded step each.
    for i, start in enumerate((1.05, 1.55, 2.13, 3.20, 4.35)):
        write(f"footsteps/footstep_metal_{i}.ogg", one_shot(load(at(834029), start, start + 0.42), -5.0, -23.0, 90.0))
    # A round striking sheet and plate steel.
    takes = ((182263, 0.02, 0.45, 1.0), (182263, 2.37, 2.80, 1.0), (182263, 4.45, 4.77, 0.92),
             (182263, 7.19, 7.65, 0.95), (351371, 0.0, 0.40, 0.9))
    for i, (sid, start, end, pitch) in enumerate(takes):
        write(f"weapons/impact_metal_{i}.ogg", one_shot(load(at(sid), start, end, pitch=pitch), -8.0, -23.0, 180.0))
    # Wading in shallow water, and a body going in.
    for i, (start, end) in enumerate(((0.23, 0.62), (0.62, 1.10), (1.65, 2.20), (2.30, 2.72), (3.80, 4.35))):
        write(f"water/footstep_water_{i}.ogg", one_shot(load(at(342932), start, end), -4.0, -22.0, 90.0))
    for i, (start, end) in enumerate(((0.0, 1.7), (9.62, 11.30))):
        write(f"water/splash_{i}.ogg", one_shot(load(at(585744), start, end), -3.0, -19.0, 60.0))
    # Beds: a cave's real drips over a mine's running water, a slow rain, a utility room's plant.
    drips = stereo(at(870748), 0.0, 32.0, 41.0)
    mine = stereo(at(627789), 1.0, 32.0, 13.0)
    cave = shelve(drips, 60.0) + shelve(mine, 100.0, 9000.0) * 1.4
    write("ambience/amb_cave.ogg", bed(cave))
    write("ambience/amb_rain.ogg", bed(shelve(stereo(at(177479), 2.0, 32.0, 34.0), 80.0)))
    write("ambience/amb_industrial.ogg", bed(shelve(stereo(at(212781), 1.0, 32.0, 29.0), 40.0, 8000.0)))


if __name__ == "__main__":
    main()
