//! Tribit XSound Go. Protocol facts from ritiek/tribit-xsound-go-control (MIT).
//! Frame: 6 byte header, command, total length LE, payload, checksum (sum of all bytes before it).
use crate::{choice, curve, toggle, Choice, Driver, Out};
use serde_json::{json, Value};

const BATTERY: u8 = 0x02;
const EQ: u8 = 0x05;
const FIRMWARE: u8 = 0x06;
const SET_SLEEP: u8 = 0x0B;
const TIMERS: u8 = 0x11;
const SET_EQ: u8 = 0x82;
const SET_AUTO_OFF: u8 = 0x8C;
const SET_VOICE: u8 = 0x90;
const VOICE: u8 = 0x91;

const ASK: [u8; 6] = [0x08, 0xEE, 0, 0, 0, 1];
const ANSWER: [u8; 2] = [0x09, 0xFF];
const CUSTOM: i32 = 254;
const BUILT_IN: &str = "Built-in presets";
const PRESETS: &[Choice] = &[
    (1, "XBass", "", BUILT_IN),
    (2, "Audiobook", "", BUILT_IN),
    (3, "Classical", "", BUILT_IN),
    (4, "Rock", "", BUILT_IN),
    (5, "Jazz", "", BUILT_IN),
];
/// Our own curves, sent as custom EQ. Picker value = PROFILE + index.
/// Built on a sweep of one speaker, 2026-12-29 (measure/RESULTS.md), 80 Hz to 6 kHz. With the EQ flat it is
/// about 5 dB too strong at 300 Hz and 2-3 dB at 2.5 kHz, and 4-5 dB weak at 1.2 kHz and 5 kHz. Every profile corrects
/// roughly half of that, since one microphone position overstates the error, then adds its own character.
/// 9 kHz and 13 kHz could not be measured and are set by judgement.
const PROFILE: i32 = 1000;
const PROFILES: &[(&str, &str, [i32; 9])] = &[
    ("Balanced", "circle.lefthalf.filled", [3, 3, -3, -1, 2, -1, 2, 1, 1]),
    // Kick and bass line at 150 Hz, where these drivers still have room; less mud under them; crisp hats and claps.
    ("Dance", "figure.dance", [2, 8, -3, -3, 1, 1, 3, 3, 2]),
    // Low strings without boom, 2.5 kHz held back so the music sits behind the speaker, air on top.
    ("Concert", "music.quarternote.3", [4, 4, -3, -1, 1, -3, 1, 3, 3]),
    ("Warm", "flame", [3, 5, -1, 0, 1, -2, 0, -1, -1]),
    ("Punch", "bolt", [3, 6, -3, -2, 2, 0, 2, 1, 1]),
    ("Vocals", "music.mic", [-3, -1, -3, 0, 3, 1, 2, 1, 0]),
    ("Low volume", "moon", [6, 6, -1, -1, 1, -1, 2, 3, 3]),
    ("Loud and clean", "speaker.wave.3", [-5, 0, -3, -1, 2, -1, 1, 0, 0]),
];
const BANDS: &[&str] = &["80", "150", "300", "600", "1.2k", "2.5k", "5k", "9k", "13k"];
/// Minutes; 0 = off.
const SLEEP: &[Choice] =
    &[(0, "Off", "", ""), (15, "15 min", "", ""), (30, "30 min", "", ""), (60, "1 hour", "", ""), (120, "2 hours", "", "")];
const PROMPTS: &[(&str, &str)] = &[
    ("say_power", "Say power on/off"),
    ("say_pairing", "Say pairing"),
    ("say_battery", "Say low battery"),
    ("say_volume", "Say max volume"),
    ("say_stereo", "Say stereo pairing"),
];

#[derive(Default)]
pub struct Tribit {
    out: Out,
    buf: Vec<u8>,
    battery: Option<u8>,
    firmware: Option<String>,
    mode: Option<i32>,
    gains: [i32; 9],
    /// The curve the user drew. The speaker forgets it when a preset is picked, so the app stores it.
    mine: [i32; 9],
    sleep: Option<i32>,
    auto_off: bool,
    voice: Option<[u8; 5]>,
}

impl Tribit {
    fn send(&mut self, delay: u32, cmd: u8, payload: &[u8]) {
        let mut f = ASK.to_vec();
        f.push(cmd);
        f.extend((10 + payload.len() as u16).to_le_bytes());
        f.extend(payload);
        f.push(sum(&f));
        self.out.push_back((delay, f));
    }
    fn set_eq(&mut self, mode: i32, gains: [i32; 9]) {
        let mut p = vec![mode as u8];
        // A preset carries plain zeros; custom gains are offset by 8.
        p.extend(gains.map(|g| if mode == CUSTOM { (g.clamp(-8, 8) + 8) as u8 } else { 0 }));
        self.send(0, SET_EQ, &p);
    }
    /// The picker value for what the speaker is playing now.
    fn profile(&self) -> Option<i32> {
        match self.mode {
            Some(CUSTOM) => Some(PROFILES.iter().position(|p| p.2 == self.gains).map_or(CUSTOM, |i| PROFILE + i as i32)),
            other => other,
        }
    }
    fn message(&mut self, cmd: u8, p: &[u8]) {
        match cmd {
            BATTERY if !p.is_empty() && p[0] <= 100 => self.battery = Some(p[0]),
            EQ if p.len() >= 10 => {
                self.mode = Some(p[0] as i32);
                if self.mode == Some(CUSTOM) {
                    self.gains = std::array::from_fn(|i| (p[i + 1] as i32 - 8).clamp(-8, 8));
                    if self.profile() == Some(CUSTOM) {
                        self.mine = self.gains;
                    }
                }
            }
            FIRMWARE if p.len() >= 6 => self.firmware = Some(format!("{}.{}.{}", p[3], p[4], p[5])),
            TIMERS if p.len() >= 3 => {
                self.sleep = Some(if p[0] == 0xFF { 0 } else { p[0] as i32 * 60 + p[1] as i32 });
                self.auto_off = p[2] != 0;
            }
            VOICE if p.len() >= 5 => self.voice = Some(std::array::from_fn(|i| p[i])),
            // Write acks: read the setting back.
            SET_EQ => self.send(200, EQ, &[]),
            SET_SLEEP | SET_AUTO_OFF => self.send(200, TIMERS, &[]),
            SET_VOICE => self.send(200, VOICE, &[]),
            _ => {}
        }
    }
}

fn sum(b: &[u8]) -> u8 {
    b.iter().fold(0, |a, b| a.wrapping_add(*b))
}

impl Driver for Tribit {
    fn open(&mut self) {
        // The speaker can drop a command sent right after connecting.
        for (i, cmd) in [BATTERY, EQ, TIMERS, VOICE, FIRMWARE].into_iter().enumerate() {
            self.send(if i == 0 { 500 } else { 250 }, cmd, &[]);
        }
    }
    fn feed(&mut self, bytes: &[u8]) {
        self.buf.extend(bytes);
        loop {
            let start = self.buf.windows(2).position(|w| w == ANSWER);
            let Some(start) = start else {
                let keep = (self.buf.last() == Some(&ANSWER[0])) as usize;
                self.buf.drain(..self.buf.len() - keep);
                return;
            };
            self.buf.drain(..start);
            if self.buf.len() < 9 {
                return;
            }
            let len = u16::from_le_bytes([self.buf[7], self.buf[8]]) as usize;
            if !(10..=512).contains(&len) {
                self.buf.drain(..1);
                continue;
            }
            if self.buf.len() < len {
                return;
            }
            if sum(&self.buf[..len - 1]) != self.buf[len - 1] {
                self.buf.drain(..1);
                continue;
            }
            let f: Vec<u8> = self.buf.drain(..len).collect();
            self.message(f[6], &f[9..len - 1]);
        }
    }
    fn set(&mut self, id: &str, v: &[i32]) {
        match (id, v) {
            ("preset", [m]) => {
                if let Some(p) = PROFILES.get((*m - PROFILE).max(-1) as usize) {
                    self.set_eq(CUSTOM, p.2);
                } else if *m == CUSTOM || PRESETS.iter().any(|p| p.0 == *m) {
                    self.set_eq(*m, self.mine);
                }
            }
            ("bands", v) if v.len() == 9 => self.set_eq(CUSTOM, std::array::from_fn(|i| v[i])),
            ("restore", v) if v.len() == 9 => self.mine = std::array::from_fn(|i| v[i].clamp(-8, 8)),
            ("sleep", [0]) => self.send(0, SET_SLEEP, &[0xFF, 0xFF]),
            ("sleep", [m]) if (1..24 * 60).contains(m) => self.send(0, SET_SLEEP, &[(m / 60) as u8, (m % 60) as u8]),
            ("auto_off", [on]) => self.send(0, SET_AUTO_OFF, &[(*on != 0) as u8]),
            (id, [on]) => {
                if let (Some(i), Some(mut flags)) = (PROMPTS.iter().position(|p| p.0 == id), self.voice) {
                    flags[i] = (*on != 0) as u8;
                    self.send(0, SET_VOICE, &flags);
                }
            }
            _ => {}
        }
    }
    fn state(&self) -> Value {
        let mut c = vec![];
        if self.mode.is_some() {
            let custom = self.mode == Some(CUSTOM);
            let note = (!custom).then_some("The speaker does not share this preset's curve.");
            c.push(curve("bands", BANDS, 8, if custom { &self.gains } else { &[0; 9] }, note));
            let mut list: Vec<Choice> =
                PROFILES.iter().enumerate().map(|(i, p)| (PROFILE + i as i32, p.0, p.1, "")).collect();
            list.push((CUSTOM, "My sound", "hand.draw", ""));
            list.extend(PRESETS);
            c.push(choice("profiles", "preset", "Sound", &list, self.profile()));
        }
        if let Some(s) = self.sleep {
            c.push(choice("menu", "sleep", "Sleep timer", SLEEP, Some(s)));
            c.push(toggle("auto_off", "Turn off when idle", "powersleep", self.auto_off));
        }
        if let Some(v) = self.voice {
            c.extend(PROMPTS.iter().zip(v).map(|((id, label), on)| toggle(id, label, "", on != 0)));
        }
        json!({"battery": self.battery, "charging": false, "firmware": self.firmware, "error": null, "controls": c, "keep": self.mine})
    }
    fn out(&mut self) -> &mut Out {
        &mut self.out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn answer(cmd: u8, p: &[u8]) -> Vec<u8> {
        let mut f = vec![0x09, 0xFF, 0, 0, 1, 1, cmd];
        f.extend((10 + p.len() as u16).to_le_bytes());
        f.extend(p);
        f.push(sum(&f));
        f
    }
    #[test]
    fn battery_request_bytes() {
        let mut t = Tribit::default();
        t.send(0, BATTERY, &[]);
        assert_eq!(t.out[0].1, [0x08, 0xEE, 0, 0, 0, 1, 2, 10, 0, 0x03]);
    }
    #[test]
    fn joined_split_and_corrupt_answers() {
        let mut t = Tribit::default();
        let mut bad = answer(BATTERY, &[50]);
        *bad.last_mut().unwrap() ^= 1;
        let mut all = bad;
        all.extend(answer(BATTERY, &[80]));
        all.extend(answer(EQ, &[254, 16, 8, 0, 8, 8, 8, 8, 8, 9]));
        for b in all {
            t.feed(&[b]);
        }
        assert_eq!(t.battery, Some(80));
        assert_eq!(t.gains, [8, 0, -8, 0, 0, 0, 0, 0, 1]);
    }
    #[test]
    fn preset_sends_zeros_and_keeps_custom_curve() {
        let mut t = Tribit::default();
        t.set("restore", &[3; 9]);
        assert!(t.out.is_empty(), "restoring a saved curve must not touch the speaker");
        t.set("preset", &[4]);
        assert_eq!(t.out[0].1[9..19], [4, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        t.set("preset", &[254]);
        assert_eq!(t.out[1].1[9..19], [254, 11, 11, 11, 11, 11, 11, 11, 11, 11]);
    }
    #[test]
    fn profiles_are_sent_and_recognised_without_replacing_my_curve() {
        for (i, p) in PROFILES.iter().enumerate() {
            let mut t = Tribit { mine: [2; 9], ..Default::default() };
            assert!(p.2.iter().all(|g| (-8..=8).contains(g)));
            t.set("preset", &[PROFILE + i as i32]);
            let sent = t.out[0].1[9..19].to_vec();
            t.feed(&answer(EQ, &sent));
            assert_eq!(t.profile(), Some(PROFILE + i as i32), "{}", p.0);
            assert_eq!(t.mine, [2; 9]);
        }
        let mut t = Tribit::default();
        t.set("preset", &[PROFILE + 99]);
        t.set("preset", &[-5]);
        t.set("preset", &[77]);
        assert!(t.out.is_empty());
        t.feed(&answer(EQ, &[254, 9, 9, 9, 9, 9, 9, 9, 9, 8]));
        assert_eq!((t.profile(), t.mine[0]), (Some(CUSTOM), 1));
    }
    #[test]
    fn one_voice_prompt_leaves_the_others() {
        let mut t = Tribit::default();
        t.set("say_volume", &[0]);
        assert!(t.out.is_empty(), "flags unknown, so nothing may be sent");
        t.feed(&answer(VOICE, &[1, 0, 1, 1, 1]));
        t.set("say_volume", &[0]);
        assert_eq!(t.out[0].1[9..14], [1, 0, 1, 0, 1]);
    }
    #[test]
    fn open_only_reads() {
        let mut t = Tribit::default();
        t.open();
        assert!(t.out.iter().all(|(_, f)| [BATTERY, EQ, TIMERS, VOICE, FIRMWARE].contains(&f[6]) && f.len() == 10));
    }
}
