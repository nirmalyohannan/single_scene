#!/usr/bin/env python3
"""Makes the app's sound effects in assets/sounds from pure maths.

They are our own work, so no licence is needed. Needs ffmpeg."""
import array, math, os, random, subprocess, sys, wave

RATE = 48000
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "sounds")
rng = random.Random(7)


def make(seconds, sample):
    return [sample(i / RATE) for i in range(int(seconds * RATE))]


def sweep(freq):
    """A sine whose frequency follows freq(t)."""
    phase = 0.0

    def at(t):
        nonlocal phase
        phase += 2 * math.pi * freq(t) / RATE
        return math.sin(phase)

    return at


def band(center, width):
    """Noise around center(t); a state variable filter."""
    low = mid = 0.0

    def at(t):
        nonlocal low, mid
        f = 2 * math.sin(math.pi * min(center(t), RATE / 7) / RATE)
        high = rng.uniform(-1, 1) - low - width * mid
        mid += f * high
        low += f * mid
        return mid

    return at


def bump(t, length, peak=0.5):
    """0 to 1 to 0, highest at peak * length."""
    x = t / length
    if not 0 < x < 1:
        return 0.0
    x = x / peak / 2 if x < peak else 0.5 + (x - peak) / (1 - peak) / 2
    return math.sin(math.pi * x) ** 2


def bell(freqs, decay):
    return lambda t: sum(a * math.sin(2 * math.pi * f * t) * math.exp(-t * decay * (1 + i * 0.6))
                         for i, (f, a) in enumerate(freqs))


def room(samples, amount=0.25, tail=0.8):
    out = samples + [0.0] * int(tail * RATE)
    for delay, gain in ((1423, 0.7), (1789, 0.66), (2237, 0.62), (2903, 0.58)):
        line = [0.0] * delay
        soft = 0.0
        for i in range(len(out)):
            old = line[i % delay]
            soft += 0.5 * (old - soft)
            line[i % delay] = (samples[i] if i < len(samples) else 0.0) + gain * soft
            out[i] += amount * old
    return out


def sounds():
    n = band(lambda t: 300 + 5000 * bump(t, 0.7, 0.6), 0.5)
    yield "whoosh", make(0.7, lambda t: n(t) * bump(t, 0.7, 0.6))
    n2 = band(lambda t: 6000 - 14000 * t, 0.4)
    yield "swish", make(0.35, lambda t: n2(t) * bump(t, 0.35, 0.3))
    s = sweep(lambda t: 300 + 900 * min(1, t / 0.05))
    yield "pop", make(0.12, lambda t: s(t) * math.exp(-t * 35) * min(1, t * 1000))
    n3 = band(lambda t: 3500, 0.6)
    yield "click", make(0.06, lambda t: n3(t) * math.exp(-t * 180) + 0.6 * math.sin(2 * math.pi * 1900 * t) * math.exp(-t * 220))
    yield "ding", room(make(1.2, bell([(1318.5, 1), (2637, .4), (3955, .2), (7100, .08)], 4)), 0.1)
    a, b, c = (bell([(f, 1), (2 * f, .3), (3 * f, .1)], 6) for f in (784, 988, 1568))
    yield "success", room(make(1.1, lambda t: a(t) + (b(t - .11) if t > .11 else 0) + (c(t - .22) if t > .22 else 0)), 0.12)
    yield "wrong", make(0.5, lambda t: (1 if t < .2 or t > .25 else 0) * bump(t if t < .22 else t - .25, .22 if t < .22 else .25, .1)
                        * math.tanh(3 * math.sin(2 * math.pi * (180 if t < .22 else 140) * t)))
    s2 = sweep(lambda t: 38 + 90 * math.exp(-t * 9))
    n4 = band(lambda t: 200 + 1200 * math.exp(-t * 14), 0.9)
    yield "boom", room(make(1.6, lambda t: math.tanh(2.2 * s2(t) * math.exp(-t * 2.6)) + 0.5 * n4(t) * math.exp(-t * 9)), 0.15, 1.0)
    s3 = sweep(lambda t: 180 * 2 ** (t * 1.5))
    n5 = band(lambda t: 400 * 2 ** (t * 1.8), 0.35)
    yield "riser", make(2.2, lambda t: (0.35 * s3(t) + n5(t)) * (t / 2.2) ** 2 * min(1, (2.2 - t) * 60))
    n6 = band(lambda t: 2600, 0.8)
    def shutter(t):
        return sum(n6(t) * math.exp(-(t - at) * d) * g for at, d, g in ((0, 160, 1), (.045, 90, .5), (.1, 130, .9)) if t >= at)
    yield "shutter", make(0.25, shutter)
    keys = [(0.0, 1), (.13, .8), (.24, .95), (.39, .7), (.5, 1), (.61, .85), (.77, .9), (.88, .75)]
    n7 = band(lambda t: 2200, 0.7)
    yield "typing", make(1.05, lambda t: sum(g * n7(t) * math.exp(-(t - at) * 150) for at, g in keys if t >= at))
    yield "heartbeat", make(1.6, lambda t: sum(math.sin(2 * math.pi * 52 * (t - at)) * math.exp(-(t - at) * 16) * g * min(1, (t - at) * 200)
                            for at, g in ((0, 1), (.24, .7), (.8, 1), (1.04, .7)) if t >= at))


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, data in sounds():
        # Ends in silence, so nothing clicks.
        for i in range(480):
            data[-1 - i] *= i / 480
        top = max(abs(x) for x in data) / (0.35 if name == "wrong" else 0.7)
        pcm = array.array("h", (round(x / top * 32767) for x in data))
        if sys.byteorder == "big":
            pcm.byteswap()
        path = os.path.join(OUT, name + ".wav")
        with wave.open(path, "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(RATE)
            f.writeframes(pcm.tobytes())
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-c:a", "aac", "-b:a", "128k", path[:-3] + "m4a"],
                       check=True, stdin=subprocess.DEVNULL)
        os.remove(path)


main()
