"""uv run --with sounddevice --with numpy python record.py OUT.wav SECONDS [TONE.wav "Output device"]"""
import sys, wave, time, numpy as np, sounddevice as sd
sr = 48000
mic = next(i for i, d in enumerate(sd.query_devices()) if d['name'].startswith('MacBook') and d['max_input_channels'])
got = []
def heard(data, *_): got.append(data[:, 0].copy())
def tone(p):
    with wave.open(p) as w: return np.frombuffer(w.readframes(w.getnframes()), '<i2').reshape(-1, 2).astype('f4') / 32768
with sd.InputStream(device=mic, samplerate=sr, channels=1, callback=heard, blocksize=1024):
    time.sleep(0.3)
    if len(sys.argv) > 3:
        out = next(i for i, d in enumerate(sd.query_devices()) if d['name'] == sys.argv[4] and d['max_output_channels'])
        x = tone(sys.argv[3])
        with sd.OutputStream(device=out, samplerate=sr, channels=2, latency='high') as o: o.write(x); time.sleep(0.8)
    else: time.sleep(float(sys.argv[2]))
y = np.concatenate(got)
with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr); w.writeframes((np.clip(y, -1, 1) * 32767).astype('<i2').tobytes())
P = np.abs(np.fft.rfft(y * np.hanning(len(y)))) ** 2; f = np.fft.rfftfreq(len(y), 1 / sr)
print(sys.argv[1].split('/')[-1], 'peak %.3f' % np.abs(y).max(), 'level dB by band', {a: round(float(10 * np.log10(P[(f >= a) & (f < b)].mean() + 1e-20)), 1) for a, b in [(60, 120), (300, 1000), (2000, 4000), (7000, 7900), (8100, 9000), (12000, 16000), (18000, 22000)]})
