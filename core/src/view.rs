//! Live picture of the sound: the audio thread drops samples in a ring, the panel asks for bar heights.
use std::f32::consts::{PI, TAU};
use std::sync::atomic::{AtomicU32, AtomicUsize, Ordering::*};

const N: usize = 2048;
const RING: usize = N * 4;
const LOW_HZ: f32 = 45.0;
const HIGH_HZ: f32 = 14000.0;
/// Quietest level that still counts as the loudest bar, so near silence stays flat.
const FLOOR_DB: f32 = -55.0;
const SPAN_DB: f32 = 34.0;

pub struct View {
    rate: f32,
    ring: Vec<AtomicU32>,
    at: AtomicUsize,
    seen: usize,
    bars: Vec<f32>,
    top: f32,
}

impl View {
    pub fn new(rate: f32) -> Self {
        View { rate, ring: (0..RING).map(|_| AtomicU32::new(0)).collect(), at: AtomicUsize::new(0), seen: 0, bars: vec![], top: FLOOR_DB }
    }
    /// Audio thread. No locks, no allocation.
    pub fn push(&self, l: f32, r: f32) {
        let i = self.at.load(Relaxed);
        self.ring[i % RING].store(((l + r) * 0.5).to_bits(), Relaxed);
        self.at.store(i.wrapping_add(1), Release);
    }
    /// Panel. Fills `out` with heights from 0 to 1; `dt` is the time since the last call.
    pub fn read(&mut self, out: &mut [f32], dt: f32) {
        let end = self.at.load(Acquire);
        let fresh = end != self.seen && end >= N;
        self.seen = end;
        let mut re = vec![0f32; N];
        let mut im = vec![0f32; N];
        if fresh {
            for i in 0..N {
                let x = f32::from_bits(self.ring[(end - N + i) % RING].load(Relaxed));
                re[i] = if x.is_finite() { x * (0.5 - 0.5 * (TAU * i as f32 / N as f32).cos()) } else { 0.0 };
            }
            fft(&mut re, &mut im);
        }
        let n = out.len();
        self.bars.resize(n, 0.0);
        let step = (HIGH_HZ / LOW_HZ).powf(1.0 / n as f32);
        let bin = self.rate / N as f32;
        let db: Vec<f32> = (0..n)
            .map(|b| {
                let lo = LOW_HZ * step.powi(b as i32);
                let (a, z) = ((lo / bin).round() as usize, ((lo * step / bin).round() as usize).min(N / 2 - 1));
                let peak = (a.max(1)..=z.max(a.max(1))).map(|k| re[k] * re[k] + im[k] * im[k]).fold(0.0, f32::max);
                // Music falls off towards the treble; tilt it so every part of the row gets to move.
                10.0 * (peak / (N as f32 / 4.0).powi(2) + 1e-12).log10() + 3.0 * (lo / 1000.0).log2()
            })
            .collect();
        // Follow the loudness of the music, quickly up and slowly down, so quiet songs are visible too.
        let loudest = db.iter().fold(FLOOR_DB, |a, b| a.max(*b));
        let k = if loudest > self.top { 0.15 } else { 2.5 };
        self.top += (loudest - self.top) * (1.0 - (-dt / k).exp());
        for (b, d) in db.iter().enumerate() {
            let want = ((d - (self.top - SPAN_DB)) / SPAN_DB).clamp(0.0, 1.0);
            let k = if want > self.bars[b] { 0.03 } else { 0.18 };
            self.bars[b] += (want - self.bars[b]) * (1.0 - (-dt / k).exp());
            out[b] = self.bars[b];
        }
    }
}

/// In-place radix-2 FFT.
fn fft(re: &mut [f32], im: &mut [f32]) {
    let n = re.len();
    let bits = n.trailing_zeros();
    for i in 0..n {
        let j = i.reverse_bits() >> (usize::BITS - bits);
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }
    let mut len = 2;
    while len <= n {
        for k in 0..len / 2 {
            let (s, c) = (-2.0 * PI * k as f32 / len as f32).sin_cos();
            for a in (k..n).step_by(len) {
                let b = a + len / 2;
                let (x, y) = (re[b] * c - im[b] * s, re[b] * s + im[b] * c);
                (re[b], im[b]) = (re[a] - x, im[a] - y);
                (re[a], im[a]) = (re[a] + x, im[a] + y);
            }
        }
        len *= 2;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn show(hz: f32, level: f32) -> Vec<f32> {
        let mut v = View::new(48000.0);
        let mut out = vec![0.0; 32];
        let mut t = 0;
        for _ in 0..90 {
            for _ in 0..1600 {
                let x = level * (TAU * (hz * t as f32 / 48000.0).fract()).sin();
                v.push(x, x);
                t += 1;
            }
            v.read(&mut out, 1.0 / 30.0);
        }
        out
    }
    #[test]
    fn a_tone_lights_its_own_bar_loud_or_quiet() {
        for (hz, level) in [(100.0, 0.5), (1000.0, 0.5), (1000.0, 0.02), (8000.0, 0.1)] {
            let out = show(hz, level);
            let want = ((hz / LOW_HZ).ln() / (HIGH_HZ / LOW_HZ).ln() * 32.0) as usize;
            let top = (0..32).max_by(|a, b| out[*a].total_cmp(&out[*b])).unwrap();
            assert!(top.abs_diff(want) <= 1, "{hz}: {top} not {want}");
            assert!(out[top] > 0.85, "{hz} {level}: {}", out[top]);
            assert!(out.iter().filter(|x| **x > 0.3).count() < 8);
        }
    }
    #[test]
    fn silence_and_stopping_fall_flat() {
        assert!(show(1000.0, 0.0).iter().all(|x| *x < 0.01));
        let mut v = View::new(48000.0);
        (0..4096).for_each(|i| v.push((i as f32 * 0.1).sin(), 0.0));
        let mut out = vec![0.0; 32];
        v.read(&mut out, 0.1);
        assert!(out.iter().any(|x| *x > 0.3));
        (0..40).for_each(|_| v.read(&mut out, 0.05)); // no new samples
        assert!(out.iter().all(|x| *x < 0.01));
    }
}
