//! Picks a calm theme colour from a picture. Only the hue and how colourful it is come from the picture;
//! lightness is ours, so text stays readable whatever the picture is.
use std::f32::consts::TAU;

type Rgb = [f32; 3];
const BINS: usize = 36;
const READABLE: f32 = 4.6;

/// How much white the cards lay over the background, light then dark.
/// `Look.swift` draws with the same numbers.
pub const CARD: [f32; 2] = [0.5, 0.07];

/// Each for light then dark mode. The background runs from `top` to `bottom`.
pub struct Palette {
    pub accent: [Rgb; 2],
    pub on: [Rgb; 2],
    pub top: [Rgb; 2],
    pub bottom: [Rgb; 2],
    /// Buttons, plain and pointed at, in the background's hue so they never mix to grey.
    pub control: [Rgb; 2],
    pub hover: [Rgb; 2],
}

fn linear(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}
fn encoded(c: f32) -> f32 {
    if c <= 0.0031308 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
}
/// Lightness, chroma, hue in OKLCH.
fn lch(c: Rgb) -> (f32, f32, f32) {
    let [r, g, b] = c.map(linear);
    let l = (0.41222147 * r + 0.53633254 * g + 0.051445995 * b).cbrt();
    let m = (0.2119035 * r + 0.6806995 * g + 0.10739696 * b).cbrt();
    let s = (0.08830246 * r + 0.28171884 * g + 0.6299787 * b).cbrt();
    let a = 1.9779985 * l - 2.4285922 * m + 0.4505937 * s;
    let bb = 0.025904037 * l + 0.78277177 * m - 0.80867577 * s;
    (0.21045426 * l + 0.7936178 * m - 0.004072047 * s, a.hypot(bb), bb.atan2(a).rem_euclid(TAU))
}
/// Back to sRGB, giving up colourfulness where the screen cannot show it.
fn rgb(l: f32, mut c: f32, h: f32) -> Rgb {
    loop {
        let (a, b) = (c * h.cos(), c * h.sin());
        let x = (l + 0.39633778 * a + 0.21580376 * b).powi(3);
        let y = (l - 0.105561346 * a - 0.06385417 * b).powi(3);
        let z = (l - 0.08948418 * a - 1.2914855 * b).powi(3);
        let out = [
            4.0767417 * x - 3.3077116 * y + 0.23096994 * z,
            -1.268438 * x + 2.6097574 * y - 0.34131938 * z,
            -0.0041960863 * x - 0.7034186 * y + 1.7076147 * z,
        ];
        if c < 0.001 || out.iter().all(|v| (-0.001..=1.001).contains(v)) {
            return out.map(|v| encoded(v.clamp(0.0, 1.0)));
        }
        c -= 0.004;
    }
}
fn luminance(c: Rgb) -> f32 {
    let [r, g, b] = c.map(linear);
    0.2126 * r + 0.7152 * g + 0.0722 * b
}
fn contrast(a: Rgb, b: Rgb) -> f32 {
    let (a, b) = (luminance(a) + 0.05, luminance(b) + 0.05);
    a.max(b) / a.min(b)
}
fn over(base: Rgb, ink: Rgb, alpha: f32) -> Rgb {
    std::array::from_fn(|i| base[i] + (ink[i] - base[i]) * alpha)
}

fn build(accent: (f32, f32), wash: (f32, f32)) -> Palette {
    let (c, h) = wash;
    let top = [rgb(0.88, c.min(0.065), h), rgb(0.345, c.min(0.07), h)];
    let bottom = [rgb(0.95, c.min(0.03), h), rgb(0.22, c.min(0.045), h)];
    let control = [rgb(0.85, c.min(0.07), h), rgb(0.42, c.min(0.07), h)];
    let hover = [rgb(0.78, c.min(0.085), h), rgb(0.49, c.min(0.08), h)];
    let white = [1.0; 3];
    // The accent also colours small text on the cards, so it must read there and carry text itself.
    let on = [white, rgb(0.22, accent.0.min(0.04), accent.1)];
    let find = |i: usize, mut l: f32, step: f32| loop {
        let a = rgb(l, accent.0, accent.1);
        let worst = [top[i], bottom[i]].map(|b| contrast(a, over(b, white, CARD[i]))).into_iter().fold(contrast(a, on[i]), f32::min);
        if worst >= READABLE || !(0.1..0.98).contains(&l) {
            return a;
        }
        l += step;
    };
    Palette { accent: [find(0, 0.54, -0.01), find(1, 0.78, 0.01)], on, top, bottom, control, hover }
}

/// `pixels` is RGBA, 8 bits each.
pub fn from_pixels(pixels: &[u8]) -> Palette {
    let mut bins = [0f32; BINS];
    let mut count = 0f32;
    let colours: Vec<(f32, f32, f32)> = pixels.chunks_exact(4).filter(|p| p[3] > 127).map(|p| lch([p[0], p[1], p[2]].map(|v| v as f32 / 255.0))).collect();
    let weight = |&(l, c, _): &(f32, f32, f32)| if c < 0.03 || !(0.15..0.97).contains(&l) { 0.0 } else { c };
    for p in &colours {
        bins[(p.2 / TAU * BINS as f32) as usize % BINS] += weight(p);
        count += 1.0;
    }
    let smooth: Vec<f32> = (0..BINS).map(|i| bins[i] + 0.6 * (bins[(i + 1) % BINS] + bins[(i + BINS - 1) % BINS])).collect();
    let best = |from: Option<usize>| {
        (0..BINS)
            .filter(|i| from.map_or(true, |f| { let d = i.abs_diff(f); d.min(BINS - d) >= 5 }))
            .max_by(|a, b| smooth[*a].total_cmp(&smooth[*b]))
            .unwrap()
    };
    // Weighted average around a peak: chroma and hue.
    let around = |peak: usize| {
        let mid = (peak as f32 + 0.5) / BINS as f32 * TAU;
        let (mut x, mut y, mut c, mut w) = (0.0, 0.0, 0.0, 0.0);
        for p in &colours {
            let d = (p.2 - mid).cos();
            let k = weight(p);
            if k > 0.0 && d > 0.9 {
                (x, y, c, w) = (x + k * p.2.cos(), y + k * p.2.sin(), c + k * p.1, w + k);
            }
        }
        ((c / f32::max(w, 1e-6)).clamp(0.075, 0.125), y.atan2(x).rem_euclid(TAU))
    };
    let first = best(None);
    // A black and white picture gets a cool graphite, not a colour made up from noise.
    if count == 0.0 || smooth[first] / count < 0.002 {
        return build((0.02, 4.4), (0.012, 4.4));
    }
    let second = best(Some(first));
    let main = around(first);
    build(main, if smooth[second] > 0.25 * smooth[first] { around(second) } else { main })
}

#[cfg(test)]
mod tests {
    use super::*;
    fn picture(colours: &[(u8, u8, u8)]) -> Vec<u8> {
        colours.iter().flat_map(|c| [c.0, c.1, c.2, 255]).collect()
    }
    fn check(p: &Palette, what: &str) {
        for i in 0..2 {
            assert!(contrast(p.accent[i], p.on[i]) >= 4.5, "{what}: text on accent {i}");
            assert!(lch(p.accent[i]).1 <= 0.13, "{what}: calm {i}");
            let ink = [i as f32; 3];
            assert!(contrast(ink, p.hover[i]) >= 4.5, "{what}: text on hover {i} {}", contrast(ink, p.hover[i]));
            for bare in [p.top[i], p.bottom[i]] {
                let card = over(bare, [1.0; 3], CARD[i]);
                assert!(contrast(p.accent[i], card) >= 4.5, "{what}: accent on card {i}");
                for (place, b) in [("background", bare), ("card", card), ("button", p.control[i])] {
                    assert!(contrast(ink, b) >= 6.0, "{what}: text on {place} {i} {}", contrast(ink, b));
                    let quiet = over(b, ink, 0.77);
                    assert!(contrast(quiet, b) >= 4.5, "{what}: quiet text on {place} {i} {}", contrast(quiet, b));
                }
            }
        }
    }
    #[test]
    fn colour_shows_in_the_background() {
        for c in [(0, 140, 125), (200, 40, 40), (40, 90, 200), (230, 160, 40)] {
            let p = from_pixels(&picture(&[c]));
            assert!(lch(p.top[0]).1 > 0.045 && lch(p.top[1]).1 > 0.05, "{c:?} {} {}", lch(p.top[0]).1, lch(p.top[1]).1);
        }
    }
    #[test]
    fn readable_and_calm_for_every_colour() {
        let steps = [0u8, 36, 73, 109, 146, 182, 219, 255];
        for r in steps {
            for g in steps {
                for b in steps {
                    check(&from_pixels(&picture(&[(r, g, b)])), &format!("{r},{g},{b}"));
                    check(&from_pixels(&picture(&[(r, g, b), (b, r, g)])), &format!("{r},{g},{b} pair"));
                }
            }
        }
    }
    #[test]
    fn keeps_the_hue_of_the_picture() {
        for c in [(200, 40, 40), (40, 90, 200), (60, 160, 70), (230, 160, 40), (130, 60, 170)] {
            // Mostly grey, some colour: the colour should win.
            let mut px = vec![(128, 128, 128); 8];
            px.extend([c, c]);
            let want = lch([c.0, c.1, c.2].map(|v| v as f32 / 255.0)).2;
            for a in from_pixels(&picture(&px)).accent {
                assert!((lch(a).2 - want).cos() > 0.97, "{c:?}");
            }
        }
    }
    #[test]
    fn grey_or_empty_gives_graphite() {
        for px in [picture(&[(0, 0, 0), (255, 255, 255), (120, 121, 120)]), vec![], vec![9, 9, 9, 0]] {
            let p = from_pixels(&px);
            check(&p, "grey");
            assert!(lch(p.accent[0]).1 < 0.03);
        }
    }
}
