//! Tone for outputs without an equaliser of their own: nine bands plus bass and treble shelves, run on the Mac.
use std::f32::consts::TAU;
use std::sync::atomic::{AtomicU32, Ordering::Relaxed};

const BANDS: [f32; 9] = [60.0, 150.0, 300.0, 600.0, 1200.0, 2500.0, 5000.0, 9000.0, 13000.0];
const Q: f32 = 1.2;
const BASS_HZ: f32 = 120.0;
const TREBLE_HZ: f32 = 6000.0;
/// Nine bands, then bass, then treble.
pub const KNOBS: usize = 11;
const LIMIT_DB: f32 = 12.0;
const BLOCK: u32 = 64;

/// Normalised biquad: b0, b1, b2, a1, a2 (Audio EQ Cookbook, R. Bristow-Johnson).
type Coef = [f32; 5];

fn design(knob: usize, db: f32, rate: f32) -> Coef {
    let a = 10f32.powf(db / 40.0);
    let hz = match knob { 9 => BASS_HZ, 10 => TREBLE_HZ, i => BANDS[i] };
    let (sin, cos) = (TAU * hz.min(rate * 0.45) / rate).sin_cos();
    let c = if knob < 9 {
        let al = sin / (2.0 * Q);
        [1.0 + al * a, -2.0 * cos, 1.0 - al * a, 1.0 + al / a, -2.0 * cos, 1.0 - al / a]
    } else {
        let k = 2.0 * a.sqrt() * sin * std::f32::consts::FRAC_1_SQRT_2;
        let (p, m, s) = (a + 1.0, a - 1.0, if knob == 9 { 1.0 } else { -1.0 }); // the two shelves mirror each other
        [
            a * (p - s * m * cos + k), s * 2.0 * a * (m - s * p * cos), a * (p - s * m * cos - k),
            p + s * m * cos + k, -s * 2.0 * (m + s * p * cos), p + s * m * cos - k,
        ]
    };
    [c[0] / c[3], c[1] / c[3], c[2] / c[3], c[4] / c[3], c[5] / c[3]]
}

/// Loudness change in dB at one frequency.
fn response(c: &Coef, w: f32) -> f32 {
    let (s1, c1) = w.sin_cos();
    let (s2, c2) = (2.0 * w).sin_cos();
    let n = (c[0] + c[1] * c1 + c[2] * c2).powi(2) + (c[1] * s1 + c[2] * s2).powi(2);
    let d = (1.0 + c[3] * c1 + c[4] * c2).powi(2) + (c[3] * s1 + c[4] * s2).powi(2);
    10.0 * (n / d).log10()
}

pub struct Tone {
    want: [AtomicU32; KNOBS],
    now: [f32; KNOBS],
    coef: [Coef; KNOBS],
    memory: [[[f32; 2]; 2]; KNOBS],
    /// Turns everything down by the biggest boost, so boosts never distort.
    room: f32,
    room_now: f32,
    rate: f32,
    tick: u32,
}

impl Tone {
    pub fn new(rate: f32) -> Self {
        Tone {
            want: std::array::from_fn(|_| AtomicU32::new(0)),
            now: [0.0; KNOBS],
            coef: [[1.0, 0.0, 0.0, 0.0, 0.0]; KNOBS],
            memory: [[[0.0; 2]; 2]; KNOBS],
            room: 1.0,
            room_now: 1.0,
            rate,
            tick: 0,
        }
    }
    pub fn set(&self, knob: usize, db: f32) {
        if let Some(k) = self.want.get(knob) {
            let v = if db.is_finite() { db.clamp(-LIMIT_DB, LIMIT_DB) } else { 0.0 };
            k.store(v.to_bits(), Relaxed);
        }
    }
    fn glide(&mut self) {
        let mut moved = false;
        for i in 0..KNOBS {
            let want = f32::from_bits(self.want[i].load(Relaxed));
            if self.now[i] == want {
                continue;
            }
            let step = (want - self.now[i]) * 0.1;
            self.now[i] = if step.abs() < 0.005 { want } else { self.now[i] + step };
            self.coef[i] = design(i, self.now[i], self.rate);
            if self.now[i] == 0.0 {
                self.memory[i] = Default::default();
            }
            moved = true;
        }
        if moved {
            // Every quarter octave, plus each band's own centre, where a lone boost peaks.
            let top = (0..40).map(|k| 30.0 * 1.175f32.powi(k)).chain(BANDS).map(|hz| {
                let w = TAU * hz.min(self.rate * 0.45) / self.rate;
                (0..KNOBS).filter(|i| self.now[*i] != 0.0).map(|i| response(&self.coef[i], w)).sum::<f32>()
            });
            self.room = 10f32.powf(-top.fold(0.0, f32::max) / 20.0);
        }
    }
    pub fn frame(&mut self, l: f32, r: f32) -> (f32, f32) {
        if self.tick == 0 {
            self.glide();
        }
        self.tick = (self.tick + 1) % BLOCK;
        self.room_now += (self.room - self.room_now) * 0.001;
        let mut x = [l * self.room_now, r * self.room_now];
        for i in 0..KNOBS {
            if self.now[i] == 0.0 {
                continue;
            }
            let c = &self.coef[i];
            for (v, m) in x.iter_mut().zip(&mut self.memory[i]) {
                let y = c[0] * *v + m[0];
                m[0] = c[1] * *v - c[3] * y + m[1] + 1e-20; // the tiny offset keeps silence fast
                m[1] = c[2] * *v - c[4] * y;
                *v = y;
            }
        }
        (x[0], x[1])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    /// Gain in dB at one frequency, with the headroom cut added back.
    fn at(hz: f32, knobs: &[(usize, f32)]) -> f32 {
        let mut t = Tone::new(48000.0);
        knobs.iter().for_each(|(k, db)| t.set(*k, *db));
        let (mut a, mut b) = (0f64, 0f64);
        for i in 0..96000 {
            let x = 0.1 * (TAU * (hz * i as f32 / 48000.0).fract()).sin();
            let (l, r) = t.frame(x, x);
            assert_eq!(l, r);
            assert!(i < 48000 || l.abs() < 0.103, "boosts stay under the original peak: {l}");
            if i >= 48000 {
                a += (x as f64).powi(2);
                b += (l as f64).powi(2);
            }
        }
        10.0 * (b / a).log10() as f32 - 20.0 * t.room.log10()
    }
    #[test]
    fn flat_changes_nothing() {
        let mut t = Tone::new(44100.0);
        for i in 0..1000 {
            let x = (i as f32 * 0.37).sin();
            assert_eq!(t.frame(x, -x), (x, -x));
        }
    }
    #[test]
    fn each_band_lifts_its_own_place() {
        for (i, hz) in BANDS.iter().enumerate() {
            assert!((at(*hz, &[(i, 8.0)]) - 8.0).abs() < 0.3, "{hz}");
            assert!((at(*hz, &[(i, -8.0)]) + 8.0).abs() < 0.3, "{hz}");
        }
        assert!(at(5000.0, &[(1, 8.0)]).abs() < 0.3);
    }
    #[test]
    fn bass_and_treble_shelves() {
        assert!((at(35.0, &[(9, 8.0)]) - 8.0).abs() < 0.8);
        assert!(at(2000.0, &[(9, 8.0)]).abs() < 0.3);
        assert!((at(16000.0, &[(10, -6.0)]) + 6.0).abs() < 0.8);
        assert!(at(300.0, &[(10, -6.0)]).abs() < 0.3);
    }
    #[test]
    fn everything_up_stays_stable_and_returns_to_flat() {
        let mut t = Tone::new(32000.0);
        (0..KNOBS).for_each(|k| t.set(k, 99.0));
        for i in 0..64000 {
            let (l, _) = t.frame(if i % 90 < 45 { 0.5 } else { -0.5 }, 0.0);
            assert!(l.is_finite() && l.abs() < 4.0);
        }
        (0..KNOBS).for_each(|k| t.set(k, f32::NAN));
        for _ in 0..64000 {
            t.frame(0.0, 0.0);
        }
        assert!((t.frame(0.25, 0.25).0 - 0.25).abs() < 1e-3);
    }
}
