"""Original score and sound design for the Record Player launch film.

18.0 s, 100 BPM (beat 0.6 s, bar 2.4 s), F major / D minor.
Everything is synthesized here (no samples, no third-party recordings):
warm electric keys, pad, soft bass, brushed drums, lead, vinyl crackle,
needle drops, UI ticks and whooshes cut to the picture.

Run:  python score.py      -> audio/score.wav (48 kHz stereo float)
"""

from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, sosfilt

HERE = Path(__file__).resolve().parent
SR = 48000
DUR = 18.0
N = int(SR * DUR)
BEAT = 0.6
BAR = 2.4
rng = np.random.default_rng(20261222)


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def bp(x, lo, hi, order=2):
    sos = butter(order, [lo / (SR / 2), hi / (SR / 2)], "band", output="sos")
    return sosfilt(sos, x)


def hp(x, f, order=2):
    sos = butter(order, f / (SR / 2), "high", output="sos")
    return sosfilt(sos, x)


def lp(x, f, order=2):
    sos = butter(order, f / (SR / 2), "low", output="sos")
    return sosfilt(sos, x)


def add(bus, t0, sig, gain=1.0, pan=0.0):
    """Place a mono signal on a stereo bus with equal-power pan (-1..1)."""
    i0 = int(round(t0 * SR))
    if i0 >= N:
        return
    if i0 < 0:
        sig = sig[-i0:]
        i0 = 0
    n = min(len(sig), N - i0)
    if n <= 0:
        return
    p = (pan + 1) * 0.25 * np.pi
    bus[0, i0:i0 + n] += sig[:n] * gain * np.cos(p)
    bus[1, i0:i0 + n] += sig[:n] * gain * np.sin(p)


def add_st(bus, t0, pair, gain=1.0):
    l, r = pair
    i0 = int(round(t0 * SR))
    if i0 >= N or i0 < 0:
        return
    n = min(len(l), N - i0)
    if n > 0:
        bus[0, i0:i0 + n] += l[:n] * gain
        bus[1, i0:i0 + n] += r[:n] * gain


def fade_tail(x, seconds=0.06):
    k = min(int(seconds * SR), len(x))
    x[-k:] *= np.linspace(1, 0, k) ** 1.5
    return x


# ---------------------------------------------------------------- instruments


def ep(freq, dur=1.4, bright=1.0, decay=0.9):
    """FM electric piano: soft attack, bell-like onset."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    idx = 1.0 * bright * np.exp(-t / 0.09)
    mod = np.sin(2 * np.pi * 2.0 * freq * t)
    x = np.sin(2 * np.pi * freq * t + idx * mod)
    x += 0.22 * np.sin(2 * np.pi * 2 * freq * t + 0.4 * idx * np.sin(2 * np.pi * 4 * freq * t)) * np.exp(-t / 0.22)
    x += 0.07 * np.sin(2 * np.pi * 3 * freq * t) * np.exp(-t / 0.14)
    x *= np.minimum(1, t / 0.004) * np.exp(-t / decay)
    return fade_tail(x, 0.12)


def bell(freq, dur=2.0, shimmer=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = np.zeros(n)
    for ratio, level, tau in ((1.0, 1.0, 0.95), (2.76, 0.36 * shimmer, 0.42), (5.4, 0.16 * shimmer, 0.2), (8.93, 0.06 * shimmer, 0.1)):
        x += level * np.sin(2 * np.pi * freq * ratio * t + ratio) * np.exp(-t / tau)
    x *= np.minimum(1, t / 0.005)
    return fade_tail(x, 0.25)


def pad(freqs, dur, width=1.0):
    """Warm, slow stereo pad from detuned additive sines."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    l = np.zeros(n)
    r = np.zeros(n)
    for f in freqs:
        for idx, det in enumerate((-0.0045, 0.0045)):
            ff = f * (1 + det * width)
            ph = rng.uniform(0, 2 * np.pi)
            x = np.zeros(n)
            for h, a in ((1, 1.0), (2, 0.38), (3, 0.18), (4, 0.08), (5, 0.04)):
                x += a * np.sin(2 * np.pi * ff * h * t + ph * h)
            # slow independent swell per voice
            x *= 0.8 + 0.2 * np.sin(2 * np.pi * rng.uniform(0.12, 0.3) * t + rng.uniform(0, 6))
            if idx == 0:
                l += x * 0.8
                r += x * 0.35
            else:
                l += x * 0.35
                r += x * 0.8
    att = int(0.5 * SR)
    rel = int(0.75 * SR)
    e = np.ones(n)
    e[:att] = np.linspace(0, 1, att) ** 1.6
    e[-rel:] *= np.linspace(1, 0, rel) ** 1.6
    trem = 1 + 0.05 * np.sin(2 * np.pi * 0.19 * t)
    return bp(l * e * trem, 150, 2100) / max(len(freqs), 1), bp(r * e * trem, 150, 2100) / max(len(freqs), 1)


def bass(freq, dur=0.8, drive=1.25):
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = np.sin(2 * np.pi * freq * t) + 0.34 * np.sin(2 * np.pi * 2 * freq * t) * np.exp(-t / 0.22)
    x += 0.14 * np.sin(2 * np.pi * 3 * freq * t) * np.exp(-t / 0.12)
    e = np.minimum(1, t / 0.008) * (0.55 + 0.45 * np.exp(-t / 0.3))
    x = np.tanh(x * e * drive) / np.tanh(drive)
    return fade_tail(x, 0.05)


def lead(freq, dur=0.7):
    n = int(dur * SR)
    t = np.arange(n) / SR
    vib = 1 + 0.0038 * np.sin(2 * np.pi * 5.1 * t) * np.minimum(1, t / 0.22)
    ph = 2 * np.pi * np.cumsum(freq * vib) / SR
    x = np.sin(ph) + 0.2 * np.sin(2 * ph) + 0.07 * np.sin(3 * ph)
    e = np.minimum(1, t / 0.03) * np.exp(-t / 0.6)
    return fade_tail(x * e, 0.09)


def kick(power=1.0):
    n = int(0.34 * SR)
    t = np.arange(n) / SR
    f = 43 + 85 * np.exp(-t / 0.032)
    ph = 2 * np.pi * np.cumsum(f) / SR
    x = np.sin(ph) * np.exp(-t / 0.14)
    x += 0.22 * rng.standard_normal(n) * np.exp(-t / 0.003)
    return np.tanh(x * 1.5) * 0.72 * power


def rim(power=1.0):
    n = int(0.2 * SR)
    t = np.arange(n) / SR
    nz = bp(rng.standard_normal(n), 1100, 4200, 2) * np.exp(-t / 0.032)
    tone = np.sin(2 * np.pi * 188 * t) * np.exp(-t / 0.045) * 0.55
    return (nz * 0.85 + tone) * 0.7 * power


def hat(power=1.0, tau=0.026):
    n = int(0.1 * SR)
    t = np.arange(n) / SR
    return hp(rng.standard_normal(n), 7200, 2) * np.exp(-t / tau) * 0.55 * power


def shaker(power=1.0):
    n = int(0.075 * SR)
    t = np.arange(n) / SR
    return bp(rng.standard_normal(n), 4500, 9500, 2) * np.minimum(1, t / 0.014) * np.exp(-t / 0.02) * 0.5 * power


def crash(power=1.0, dur=1.6):
    n = int(dur * SR)
    t = np.arange(n) / SR
    return hp(rng.standard_normal(n), 4200, 2) * np.exp(-t / 0.45) * 0.38 * power


def swell(dur, f_hi=4200, f_lo=400, power=2.4, peak=1.0):
    """Noise riser that lands on its end (for cuts)."""
    n = int(dur * SR)
    u = np.arange(n) / n
    nz = rng.standard_normal(n)
    lo = bp(nz, f_lo, f_lo * 3, 1)
    hi = bp(nz, f_hi * 0.45, f_hi, 1)
    x = lo * (1 - u) + hi * u
    e = u**power
    e[-int(0.012 * n):] *= np.linspace(1, 0, int(0.012 * n))
    return x * e * peak


def swoosh(dur, f_hi=5200, f_lo=500):
    """Bell-shaped pass-by whoosh."""
    n = int(dur * SR)
    u = np.arange(n) / n
    nz = rng.standard_normal(n)
    lo = bp(nz, f_lo, f_lo * 3, 1)
    hi = bp(nz, f_hi * 0.45, f_hi, 1)
    x = lo * np.cos(u * np.pi / 2) ** 2 + hi * np.sin(u * np.pi / 2) ** 2
    return x * np.sin(u * np.pi) ** 1.7


def tick(freq=2600, dur=0.06, body=620, bright=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    nz = bp(rng.standard_normal(n), freq * 0.7, freq * 1.9, 1) * np.exp(-t / 0.004) * 0.8 * bright
    tone = np.sin(2 * np.pi * body * t) * np.exp(-t / 0.012) * 0.5
    return nz + tone


def needle_drop(weight=1.0):
    n = int(0.3 * SR)
    t = np.arange(n) / SR
    thump = np.sin(2 * np.pi * (70 + 60 * np.exp(-t / 0.02)) * t) * np.exp(-t / 0.055)
    nz = bp(rng.standard_normal(n), 900, 5000, 1) * np.exp(-t / 0.012) * 0.35
    return (thump * 0.9 + nz) * weight


# ---------------------------------------------------------------- arrangement

music = np.zeros((2, N))   # dry groove
send = np.zeros((2, N))    # reverb send
fx = np.zeros((2, N))      # sound design + foley

CHORDS = {
    "Fmaj9": [53, 57, 60, 64, 67],
    "Dm9": [50, 57, 60, 64, 65],
    "Bbmaj9": [58, 62, 65, 69, 72],
    "C69": [48, 55, 62, 64, 69],
    "Dm9hi": [62, 65, 69, 72, 76],
    "C7sus": [48, 55, 58, 65, 67],
    "Fmaj9big": [41, 48, 53, 57, 60, 64, 67, 69],
}
PROG = [("Fmaj9", 0.0, 2.4), ("Dm9", 2.4, 2.4), ("Bbmaj9", 4.8, 2.4), ("C69", 7.2, 2.4),
        ("Dm9hi", 9.6, 2.4), ("Bbmaj9", 12.0, 2.4), ("C7sus", 14.4, 1.2), ("Fmaj9big", 15.6, 2.4)]
ROOTS = {0.0: 41, 2.4: 38, 4.8: 34, 7.2: 36, 9.6: 38, 12.0: 34, 14.4: 36}

# pads
for name, t0, dur in PROG:
    pair = pad([hz(m) for m in CHORDS[name]], dur + 0.5, width=1.0)
    g = 0.24 if t0 < 15.5 else 0.30
    add_st(music, t0, pair, g)

# electric piano comping: hits on beat 0, 1.5 and 2.5 of each bar
for bar_start, chord_name, soft in ((0.0, "Fmaj9", 0.7), (2.4, "Dm9", 1.0), (4.8, "Bbmaj9", 1.0), (7.2, "C69", 1.0),
                                    (9.6, "Dm9hi", 1.0), (12.0, "Bbmaj9", 1.0), (14.4, "C7sus", 1.0)):
    notes = CHORDS[chord_name][-4:]
    for b, beat, vel in ((0.0, 0, 1.0), (0.9, 1.5, 0.55), (1.5, 2.5, 0.68)):
        if bar_start == 0.0 and b > 0.1:
            continue
        for i, m in enumerate(notes):
            add(music, bar_start + b + i * 0.006, ep(hz(m), 1.25, bright=0.9), 0.155 * vel * soft, pan=-0.22 + 0.14 * i)
            add(send, bar_start + b + i * 0.006, ep(hz(m), 1.25, bright=0.95), 0.05 * vel * soft, pan=-0.22 + 0.14 * i)

# opening keys: the first chord + single notes
for i, m in enumerate(CHORDS["Fmaj9"]):
    add(music, 0.06 + i * 0.012, ep(hz(m), 2.2, bright=0.85, decay=1.4), 0.15, pan=-0.2 + 0.1 * i)
    add(send, 0.06 + i * 0.012, ep(hz(m), 2.2, bright=0.85, decay=1.4), 0.07, pan=-0.2 + 0.1 * i)

# bass: gentle syncopated roots
for bar_start, root in ROOTS.items():
    f = hz(root + 12) if root < 40 else hz(root)
    for b, beat, dur, vel in ((0.0, 0, 0.5, 1.0), (0.9, 1.5, 0.26, 0.62), (1.5, 2.5, 0.5, 0.85), (2.1, 3.5, 0.22, 0.5)):
        if bar_start == 0.0 and b > 0.1:
            continue
        add(music, bar_start + b, bass(f, dur + 0.08), 0.25 * vel)

# drums
def drums_bar(bar_start, hats=True, shaker_on=False, fill=False, power=1.0):
    for b, v in ((0.0, 1.0), (1.5, 0.82), (2.1, 0.45)):
        if fill and b == 2.1:
            continue
        add(music, bar_start + b, kick(v * power), 0.72)
    for b, v in ((0.6, 0.9), (1.8, 1.0)):
        s = rim(v * power)
        add(music, bar_start + b, s, 0.74, pan=0.12)
        add(send, bar_start + b, s, 0.16, pan=0.12)
    if hats:
        for k in range(8):
            add(music, bar_start + k * 0.3, hat(1.0 if k % 2 == 0 else 0.55), 0.62, pan=0.25)
    if shaker_on:
        for k in range(16):
            add(music, bar_start + k * 0.15, shaker(0.95 if k % 4 == 2 else 0.5), 0.52, pan=-0.3)
    if fill:
        # 16th-note roll into the cut
        for k in range(6):
            add(music, bar_start + 1.5 + k * 0.1, rim(0.45 + k * 0.12), 0.72, pan=-0.15 + 0.05 * k)
        add(music, bar_start + 1.5, kick(0.8), 0.85)


# intro: heartbeat kick at 1.2, soft hats creeping in
add(music, 1.2, kick(0.9), 0.7)
for k in range(4):
    add(music, 1.2 + k * 0.3, hat(0.5 + 0.15 * k), 0.4, pan=0.25)

# groove from 2.4
drums_bar(2.4, hats=True, power=0.95)
drums_bar(4.8, hats=True, power=1.0)
drums_bar(7.2, hats=True, shaker_on=True, fill=False, power=1.0)
drums_bar(9.6, hats=True, shaker_on=True, power=1.0)
drums_bar(12.0, hats=True, shaker_on=True, power=1.0)
drums_bar(14.4, hats=True, shaker_on=True, fill=True, power=0.95)

# lead melody (soft), enters in the landscape shot
LEAD = [(7.2, 69, 0.62), (7.8, 72, 0.34), (8.1, 74, 0.62), (8.7, 72, 0.34), (9.0, 69, 0.62), (9.45, 67, 0.3),
        (9.6, 77, 0.66), (10.2, 76, 0.34), (10.5, 74, 0.62), (11.1, 72, 0.36), (11.4, 69, 0.55),
        (12.0, 74, 0.62), (12.6, 77, 0.34), (12.9, 79, 0.62), (13.5, 77, 0.34), (13.8, 74, 0.62), (14.4, 72, 0.5)]
for t0, m, dur in LEAD:
    sig = lead(hz(m), dur + 0.25)
    add(music, t0, sig, 0.22, pan=-0.08)
    add(send, t0, sig, 0.11, pan=-0.08)
    add(send, t0 + 0.3, sig, 0.035, pan=0.25)  # dotted echo

# final chord: warm hit, sub, bell arpeggio
add(music, 15.6, kick(1.0), 0.8)
for i, m in enumerate(CHORDS["Fmaj9"]):
    add(music, 15.6 + i * 0.014, ep(hz(m), 2.3, bright=0.9, decay=1.6), 0.17, pan=-0.25 + 0.12 * i)
add(music, 15.6, bass(hz(41), 2.0, drive=1.1), 0.28)
add(music, 15.6, crash(0.5, 1.9), 0.5, pan=0.1)
BELLS = [(15.6, 84, 0.8), (15.72, 81, 0.55), (15.84, 77, 0.6), (16.02, 79, 0.5), (16.24, 84, 0.42), (16.52, 89, 0.28)]
for t0, m, g in BELLS:
    b = bell(hz(m), 2.2, 0.9)
    add(music, t0, b, 0.15 * g, pan=0.2 * np.sin(t0 * 9))
    add(send, t0, b, 0.07 * g, pan=0.0)
# closing sparkle notes in the first bars
for t0, m, g in ((0.26, 84, 0.5), (0.40, 81, 0.42), (0.54, 77, 0.45), (0.95, 79, 0.5), (1.26, 84, 0.36)):
    b = bell(hz(m), 1.8, 0.8)
    add(music, t0, b, 0.135 * g, pan=0.15)
    add(send, t0, b, 0.06 * g, pan=0.0)
# colour-change chime at 3.3 (coral -> ocean), 9.86 (ocean -> violet) and 12.86 (violet -> coral)
for t0, notes in ((3.34, (77, 81, 84)), (9.88, (74, 77, 81, 84)), (12.90, (72, 76, 79, 84))):
    for i, m in enumerate(notes):
        b = bell(hz(m), 1.6, 0.8)
        add(music, t0 + i * 0.07, b, 0.10, pan=-0.3 + 0.2 * i)
        add(send, t0 + i * 0.07, b, 0.06, pan=-0.3 + 0.2 * i)

# ---------------------------------------------------------------- sound design / foley

# needle drops
add(fx, 0.95, needle_drop(1.0), 0.6, pan=0.05)
add(fx, 8.50, needle_drop(0.75), 0.85, pan=0.25)
# UI ticks
add(fx, 3.30, tick(2800, 0.07, 640), 0.55, pan=-0.35)
add(fx, 6.02, tick(2200, 0.06, 520, 0.8), 0.75, pan=0.3)
add(fx, 9.82, tick(2600, 0.06, 560), 1.2, pan=0.2)
add(fx, 12.80, tick(2600, 0.06, 560), 1.2, pan=0.2)
add(fx, 13.82, tick(3200, 0.045, 900, 0.6), 0.10, pan=0.15)
add(fx, 14.08, tick(2400, 0.07, 640, 0.8), 0.55, pan=0.1)

# whooshes into each cut (rise) and the phone rotation sweep
add(fx, 2.4 - 0.42, swell(0.42, 4600, 420, 2.6), 0.24, pan=-0.15)
add(fx, 5.10, swoosh(0.55, 3800, 450), 0.17, pan=0.2)
add(fx, 7.08, swell(0.72, 5600, 420, 2.2), 0.26, pan=-0.1)
add(fx, 7.34, swoosh(0.5, 6000, 600), 0.18, pan=0.35)
add(fx, 11.4 - 0.45, swell(0.45, 4200, 380, 2.8), 0.26, pan=0.1)
add(fx, 15.0, swell(0.6, 5200, 420, 3.0), 0.28, pan=0.0)
add(fx, 9.86, swoosh(0.5, 5200, 500), 0.2, pan=0.15)
add(fx, 12.86, swoosh(0.5, 4600, 460), 0.18, pan=-0.1)
add(fx, 15.6, swoosh(0.6, 3000, 350), 0.1, pan=0.0)

# vinyl crackle, louder on the turntable shots, thinner in the UI shot
def crackle_bed():
    out = np.zeros((2, N))
    pops = int(DUR * 8)
    for _ in range(pops):
        t0 = rng.uniform(0.0, DUR - 0.05)
        ln = int(rng.integers(24, 130))
        pop = rng.standard_normal(ln) * np.exp(-np.arange(ln) / rng.uniform(7, 26))
        pop = bp(pop, 1400, 7000, 1) * rng.uniform(0.1, 0.5)
        pan = rng.uniform(-0.6, 0.6)
        i0 = int(t0 * SR)
        p = (pan + 1) * 0.25 * np.pi
        out[0, i0:i0 + ln] += pop * np.cos(p)
        out[1, i0:i0 + ln] += pop * np.sin(p)
    hiss = np.stack([bp(rng.standard_normal(N), 1600, 6200, 1), bp(rng.standard_normal(N), 1600, 6200, 1)])
    return out * 0.5 + hiss * 0.035


crack = crackle_bed()
env = np.ones(N)
tt = np.arange(N) / SR
env *= 0.55 + 0.45 * np.clip((tt - 0.05) / 0.2, 0, 1)          # fade in
env *= 0.55 + 0.45 * np.clip(1 - (tt - 2.4) / 0.4, 0, 1) * np.clip((tt - 2.4) / 0.4 + 1, 0, 1)  # thin in library
env = np.where((tt > 2.9) & (tt < 7.2), 0.5, env)
env = np.where((tt > 7.8) & (tt < 15.6), 0.7, env)
env *= np.clip((17.9 - tt) / 1.6, 0, 1) ** 1.2                    # fade with the final chord
fx += crack * env * 0.34

# ---------------------------------------------------------------- reverb + mix

irn = int(1.9 * SR)
ti = np.arange(irn) / SR
ir = rng.standard_normal((2, irn)) * np.exp(-ti / 0.42)
ir[0] = lp(hp(ir[0], 320), 6200)
ir[1] = lp(hp(ir[1], 320), 6200)
ir[:, :int(0.014 * SR)] = 0
ir /= np.sqrt((ir**2).sum(axis=1, keepdims=True))
wet = np.stack([fftconvolve(send[0], ir[0])[:N], fftconvolve(send[1], ir[1])[:N]]) * 0.55

mix = music * 1.0 + wet + fx
# gentle high-pass on the master and a soft knee
for ch in range(2):
    mix[ch] = hp(mix[ch], 28, 2)
peak = np.abs(mix).max()
mix = np.tanh(mix / peak * 1.25) / np.tanh(1.25) * 0.89
# edges: tiny fade-in, fade-out to exact silence
k = int(0.02 * SR)
mix[:, :k] *= np.linspace(0, 1, k)
mix[:, -int(0.08 * SR):] *= np.linspace(1, 0, int(0.08 * SR)) ** 1.3

rms = np.sqrt((mix**2).mean())
print(f"peak {np.abs(mix).max():.3f}  rms {20*np.log10(rms):.1f} dBFS  seconds {len(mix[0])/SR:.2f}")
(HERE / "audio").mkdir(exist_ok=True)
out = HERE / "audio" / "score.wav"
wavfile.write(str(out), SR, mix.T.astype("f4"))
print(out)
