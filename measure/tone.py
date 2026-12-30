"""python3 tone.py OUT.wav LEVEL_DB [mono|side|left|right]   8 s log sweep, 50 Hz to 18 kHz, faded ends."""
import sys, wave, numpy as np
sr, T, a, b = 48000, 8.0, 50.0, 18000.0
t = np.arange(int(sr * T)) / sr
k = np.log(b / a)
x = 10 ** (float(sys.argv[2]) / 20) * np.sin(2 * np.pi * a * T / k * (np.exp(t * k / T) - 1))
f = int(sr * 0.05); w = np.ones_like(x); w[:f] = np.linspace(0, 1, f); w[-f:] = w[:f][::-1]
x = np.concatenate([np.zeros(sr // 2), x * w, np.zeros(sr // 2)])
l, r = {'mono': (1, 1), 'side': (1, -1), 'left': (1, 0), 'right': (0, 1)}[sys.argv[3] if len(sys.argv) > 3 else 'mono']
s = (np.stack([l * x, r * x], 1) * 32767).astype('<i2')
with wave.open(sys.argv[1], 'wb') as o:
    o.setnchannels(2); o.setsampwidth(2); o.setframerate(sr); o.writeframes(s.tobytes())
