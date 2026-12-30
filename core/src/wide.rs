//! Stereo widening for a speaker whose drivers sit close together.
//! Only the difference between left and right is touched. Whatever is the same in both (voices, kick, bass)
//! passes through unchanged. The difference above ~350 Hz goes through a short feedback comb, the closed form
//! of cancelling each driver's sound at the far ear; its lift fades by itself towards the treble.
use std::f32::consts::TAU;
use std::sync::atomic::{AtomicU32, Ordering::Relaxed};

const SPLIT_HZ: f32 = 350.0; // below this the two drivers cancel each other, so widening is wasted effort
const DELAY_S: f32 = 45e-6; // extra travel time to the far ear
const MAX_FEEDBACK: f32 = 0.55; // +10.7 dB of difference at full strength
const CEILING: f32 = 0.97;

pub struct Wide {
    /// Strength 0 to 1, as bits, so the app can change it while the audio thread runs.
    pub tone: crate::tone::Tone,
    strength: AtomicU32,
    level: AtomicU32,
    /// Level in use, gliding to `level`. Negative until the first frame, so sound never starts too loud.
    volume: f32,
    feedback: f32,
    low: f32,
    low_k: f32,
    dry: [f32; 16],
    wet: [f32; 16],
    at: usize,
    delay: usize,
    gain: f32,
    release: f32,
    glide: f32,
}

impl Wide {
    pub fn new(rate: f32) -> Self {
        Wide {
            tone: crate::tone::Tone::new(rate),
            strength: AtomicU32::new(0),
            level: AtomicU32::new(1f32.to_bits()),
            volume: -1.0,
            feedback: 0.0,
            low: 0.0,
            low_k: 1.0 - (-TAU * SPLIT_HZ / rate).exp(),
            dry: [0.0; 16],
            wet: [0.0; 16],
            at: 0,
            delay: ((rate * DELAY_S).round() as usize).clamp(1, 15),
            gain: 1.0,
            release: 1.0 - (-1.0 / (0.15 * rate)).exp(),
            glide: 1.0 - (-1.0 / (0.03 * rate)).exp(),
        }
    }
    pub fn set(&self, strength: f32) {
        let s = if strength.is_finite() { strength.clamp(0.0, 1.0) } else { 0.0 };
        self.strength.store(s.to_bits(), Relaxed);
    }
    /// Real-time safe: no locks, no allocation.
    pub fn set_level(&self, level: f32) {
        let v = if level.is_finite() { level.clamp(0.0, 1.0) } else { 1.0 };
        self.level.store(v.to_bits(), Relaxed);
    }
    pub fn frame(&mut self, l: f32, r: f32) -> (f32, f32) {
        let target = f32::from_bits(self.strength.load(Relaxed)) * MAX_FEEDBACK;
        self.feedback += (target - self.feedback) * self.glide;
        let (l, r) = (if l.is_finite() { l } else { 0.0 }, if r.is_finite() { r } else { 0.0 });
        let level = f32::from_bits(self.level.load(Relaxed));
        self.volume = if self.volume < 0.0 { level } else { self.volume + (level - self.volume) * self.glide };
        let (l, r) = self.tone.frame(l * self.volume, r * self.volume);
        let (mid, side) = ((l + r) * 0.5, (l - r) * 0.5);
        self.low += (side - self.low) * self.low_k;
        let high = side - self.low;
        let back = (self.at + 16 - self.delay) % 16;
        let wide = high + self.feedback * (self.dry[back] + self.wet[back]);
        self.dry[self.at] = high;
        self.wet[self.at] = if wide.abs() < 1e-15 { 0.0 } else { wide };
        self.at = (self.at + 1) % 16;
        let side = self.low + wide;
        let (l, r) = (mid + side, mid - side);
        // Instant attack, slow release: louder differences may not clip.
        let peak = l.abs().max(r.abs());
        self.gain += (1.0 - self.gain) * self.release;
        if peak * self.gain > CEILING {
            self.gain = CEILING / peak;
        }
        (l * self.gain, r * self.gain)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    /// Loudness change in dB of a tone at `hz`, for the common part (mid) or the difference (side).
    fn lift(hz: f32, side: bool, strength: f32) -> f32 {
        let mut w = Wide::new(44100.0);
        w.set(strength);
        let (mut a, mut b) = (0.0, 0.0);
        for i in 0..44100 {
            let x = 0.05 * (TAU * hz * i as f32 / 44100.0).sin();
            let (l, r) = w.frame(x, if side { -x } else { x });
            if i > 22050 {
                a += x * x;
                b += l * l;
                assert!((if side { l + r } else { l - r }).abs() < 1e-6);
            }
        }
        10.0 * (b / a as f32).log10()
    }
    #[test]
    fn voices_and_bass_are_untouched() {
        for hz in [60.0, 200.0, 1000.0, 5000.0, 12000.0] {
            assert!(lift(hz, false, 1.0).abs() < 0.01, "{hz}");
        }
        assert!(lift(60.0, true, 1.0).abs() < 1.5);
    }
    #[test]
    fn differences_grow_with_strength_and_fade_in_the_treble() {
        assert!(lift(1500.0, true, 0.0).abs() < 0.01);
        let (half, full) = (lift(1500.0, true, 0.5), lift(1500.0, true, 1.0));
        assert!(half > 3.0 && full > half + 2.0 && full < 10.8, "{half} {full}");
        assert!(lift(12000.0, true, 1.0) < 2.0);
    }
    #[test]
    fn never_clips_and_survives_bad_input() {
        let mut w = Wide::new(48000.0);
        w.set(1.0);
        for i in 0..48000 {
            let x = if i % 50 < 25 { 1.0 } else { -1.0 };
            let (l, r) = w.frame(x, -x);
            assert!(l.abs() <= 0.971 && r.abs() <= 0.971);
        }
        w.frame(f32::NAN, f32::INFINITY);
        w.set(f32::NAN);
        for _ in 0..200_000 {
            w.frame(0.0, 0.0);
        }
        assert_eq!(w.frame(0.0, 0.0).0.abs() < 1e-6, true);
        let (l, r) = w.frame(0.2, 0.2);
        assert!((l - 0.2).abs() < 0.01 && (r - 0.2).abs() < 0.01);
    }
    #[test]
    fn level_applies_at_once_then_glides() {
        let mut w = Wide::new(48000.0);
        w.set_level(0.25);
        assert!((w.frame(0.8, 0.8).0 - 0.2).abs() < 1e-4);
        w.set_level(0.0);
        assert!(w.frame(0.8, 0.8).0 > 0.19); // no click
        for _ in 0..48000 {
            w.frame(0.8, 0.8);
        }
        assert!(w.frame(0.8, -0.8).0.abs() < 1e-3);
        w.set_level(f32::NAN);
        for _ in 0..48000 {
            w.frame(0.5, 0.5);
        }
        assert!((w.frame(0.5, 0.5).0 - 0.5).abs() < 1e-3);
    }
}
