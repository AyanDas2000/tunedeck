"""python3 analyse.py TONE.wav NOISE.wav REC.wav...
Response of each recording in third octaves: 0 dB = its own 300 Hz to 3 kHz average, plus signal over room noise."""
import sys, numpy as np
def load(p):
    b = open(p, 'rb').read(); i = b.index(b'fmt ')
    tag, ch = np.frombuffer(b[i+8:i+12], '<u2').tolist(); sr = int.from_bytes(b[i+12:i+16], 'little'); bits = int.from_bytes(b[i+22:i+24], 'little')
    d = i
    while b[d:d+4] != b'data': d += 8 + int.from_bytes(b[d+4:d+8], 'little')
    d += 8
    x = np.frombuffer(b[d:d + (len(b) - d) // (bits // 8 * ch) * (bits // 8 * ch)], '<f4' if bits == 32 else '<i2').astype(float)
    return x.reshape(-1, ch)[:, 0] / (1 if bits == 32 else 32768), sr
tone, sr = load(sys.argv[1]); noise, _ = load(sys.argv[2])
F = 1000 * 2 ** (np.arange(-12, 13) / 3)  # 62 Hz to 16 kHz
def deconv(y, n):
    Y, X = np.fft.rfft(y, n), np.fft.rfft(tone, n); p = np.abs(X) ** 2
    return np.fft.irfft(Y * X.conj() / (p + p.max() * 1e-6), n)
def bands(h, n):
    f = np.fft.rfftfreq(n, 1 / sr); P = np.abs(np.fft.rfft(h, n)) ** 2
    return np.array([10 * np.log10(P[(f >= c / 2 ** (1/6)) & (f < c * 2 ** (1/6))].mean() + 1e-30) for c in F])
out = {}
for p in sys.argv[3:]:
    y, s = load(p); assert s == sr
    n = 2 ** int(np.ceil(np.log2(len(y) + len(tone))))
    h = deconv(y, n); k = int(np.argmax(np.abs(h))); h = np.roll(h, sr // 10 - k)
    # Harmonics land before the main arrival; keep 10 ms before to 250 ms after.
    keep = h[sr // 10 - sr // 100: sr // 10 + sr // 4]
    nh = deconv(np.resize(noise, len(y)), n)[:len(keep)]
    r, q = bands(keep, 65536), bands(nh, 65536)
    out[p.split('/')[-1][:-4]] = (r, r - q)
    print(p.split('/')[-1], 'delay %.2f s' % (k / sr), 'peak level %.3f' % np.abs(y).max())
names = list(out); ref = (F >= 300) & (F <= 3000)
print('   Hz  ' + ''.join('%8s%6s' % (n, 'snr') for n in names) + '   ' + ''.join('%14s' % (n + '-' + names[0]) for n in names[1:]))
for i, f in enumerate(F):
    print('%6.0f ' % f + ''.join('%8.1f%6.0f' % (out[n][0][i] - out[names[0]][0][ref].mean(), out[n][1][i]) for n in names)
          + '   ' + ''.join('%14.1f' % (out[n][0][i] - out[names[0]][0][i]) for n in names[1:]))
