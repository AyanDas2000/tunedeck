//! realme Buds Wireless 5 ANC.
//! Frame: AA, length, 00, 00, command LE, sequence, payload length LE, payload. No checksum.
use crate::{choice, curve, toggle, Choice, Driver, Out};
use serde_json::{json, Value};
use std::collections::BTreeMap;

const BATTERY: u16 = 0x0106;
const FIRMWARE: u16 = 0x0105;
const NOISE: u16 = 0x010C;
const SWITCHES: u16 = 0x010D;
const PRESET: u16 = 0x010F;
const SAVED: u16 = 0x0122;
const TONE: u16 = 0x012C;
const SET_SWITCH: u16 = 0x0403;
const SET_NOISE: u16 = 0x0404;
const SET_PRESET: u16 = 0x0406;
const SET_SAVED: u16 = 0x0418;
const SET_TONE: u16 = 0x041B;
const SPATIAL_SOURCE: u16 = 0x041E;

/// Values are the mode bits themselves; this model uses the same bits to write and to report.
const CANCEL: &str = "Cancel noise";
const MODES: &[Choice] = &[
    (0x01, "Off", "speaker.slash", ""),
    (0x20, "Smart", "waveform.badge.minus", CANCEL),
    (0x08, "Deep", "waveform.badge.minus", CANCEL),
    (0x10, "Medium", "waveform.badge.minus", CANCEL),
    (0x04, "Light", "waveform.badge.minus", CANCEL),
    (0x02, "Passthrough", "ear", ""),
];
const BUILT_IN: &str = "Built-in presets";
const PRESETS: &[Choice] = &[
    (0, "Nature balance", "", BUILT_IN),
    (1, "Bass boost", "", BUILT_IN),
    (2, "Clear vocals", "", BUILT_IN),
    (3, "Clear bass", "", BUILT_IN),
];
/// The one preset this app keeps on the buds and rewrites. Presets made elsewhere are never changed.
const OURS: &str = "Tunedeck";
const MAX_SAVED: usize = 3;
const FREQUENCIES: [u16; 6] = [62, 250, 1000, 4000, 8000, 16000];
const LIMIT: i32 = 6;
/// Our own curves. Picker value = PROFILE + index. Set by judgement: buds in an ear cannot be measured with the Mac's mic.
const PROFILE: i32 = 1000;
const MINE: i32 = 999;
const PROFILES: &[(&str, &str, [i32; 6])] = &[
    ("Balanced", "circle.lefthalf.filled", [0, -1, 0, 1, 0, 1]),
    // Weight at the bottom, room above it so the beat stays clean, sparkle for hats and claps.
    ("Dance", "figure.dance", [5, -1, -1, 1, 3, 3]),
    // Voices and strings a little back, air on top, no boom.
    ("Concert", "music.quarternote.3", [2, -1, -1, 0, 2, 4]),
    ("Warm", "flame", [3, 2, 0, -1, -2, -1]),
    ("Punch", "bolt", [4, -2, 0, 2, 2, 1]),
    ("Vocals", "music.mic", [-3, -1, 2, 3, 1, 0]),
    ("Low volume", "moon", [5, 1, 0, 1, 3, 4]),
    ("Easy listening", "leaf", [1, 0, 0, -2, -3, -1]),
];
const SPATIAL: u8 = 0x1B;
const DYNAMIC: u8 = 0x1D;
const SWITCH_ROWS: &[(&str, &str, u8, &str)] = &[
    ("spatial", "3D audio", SPATIAL, "rotate.3d"),
    ("voice", "Enhance voices", 0x09, "person.wave.2"),
    ("wind", "Reduce wind noise", 0x1A, "wind"),
    ("game", "Game mode, less delay", 0x06, "gamecontroller"),
];

#[derive(Clone, Debug, PartialEq)]
struct Saved {
    id: u8,
    name: String,
    bands: Vec<(u16, i8)>,
}

#[derive(Default)]
pub struct Realme {
    out: Out,
    buf: Vec<u8>,
    seq: u8,
    battery: Option<u8>,
    charging: bool,
    firmware: Option<String>,
    noise: Option<i32>,
    preset: Option<i32>,
    /// Custom presets on the buds: ours, and any made in realme Link.
    saved: Vec<Saved>,
    /// The curve the user drew last.
    mine: [i32; 6],
    /// Our preset was just written and still has to become the active one.
    select: bool,
    tone: [Option<i32>; 3],
    switches: BTreeMap<u8, bool>,
    error: Option<&'static str>,
}

impl Realme {
    fn send(&mut self, delay: u32, cmd: u16, payload: &[u8]) {
        self.seq = self.seq % 0xBF + 1;
        let mut f = vec![0xAA, 7 + payload.len() as u8, 0, 0];
        f.extend(cmd.to_le_bytes());
        f.push(self.seq);
        f.extend((payload.len() as u16).to_le_bytes());
        f.extend(payload);
        self.out.push_back((delay, f));
    }
    fn read_switches(&mut self, delay: u32) {
        self.send(delay, SWITCHES, &[6, 0x05, 0x06, 0x09, 0x1A, SPATIAL, DYNAMIC]);
    }

    fn message(&mut self, cmd: u16, p: &[u8]) {
        match cmd {
            // Replies: first payload byte is a status.
            0x8106 if p.first() == Some(&0) => self.on_battery(&p[1..]),
            0x8105 if p.first() == Some(&0) && p.len() > 2 => {
                let text = String::from_utf8_lossy(&p[2..]).into_owned();
                let parts: Vec<&str> = text.split(',').collect();
                self.firmware = parts.chunks(3).find(|c| c.len() == 3 && c[1] == "2").map(|c| c[2].trim_matches('\0').to_string());
            }
            0x810C if p.len() >= 4 && p[..3] == [0, 1, 1] => self.on_noise(&p[3..]),
            0x810D if p.first() == Some(&0) => self.on_switches(&p[1..]),
            0x810F if p.len() >= 2 && p[0] == 0 => {
                self.preset = Some(p[1] as i32);
                if std::mem::take(&mut self.select) {
                    if let Some(id) = self.ours().map(|o| o.id).filter(|id| *id != p[1]) {
                        self.send(0, SET_PRESET, &[id]);
                    }
                }
            }
            0x8122 if p.len() >= 2 && p[0] == 0 => self.saved = saved_presets(p[1], &p[2..]),
            0x812C if p.len() >= 2 && p[0] == 0 => p[2..].chunks_exact(4).for_each(|b| self.on_tone(b)),
            // Write replies: an ack is not proof, so read the setting back.
            0x8404 => {
                self.error = match p.first() {
                    Some(0) => None,
                    Some(0x0E) => Some("Put an earbud in to change noise control."),
                    _ => Some("The buds refused that noise mode."),
                };
                self.send(300, NOISE, &[1, 1]);
            }
            0x8403 => {
                self.error = (p.first() != Some(&0)).then_some("The buds refused that switch right now.");
                self.read_switches(1000); // game mode applies about a second after its ack
            }
            0x8418 => {
                self.error = (p.first() != Some(&0)).then_some("The buds refused that sound setting.");
                self.select = self.error.is_none();
                self.send(200, SAVED, &[]); // ids can change after a write
                self.send(100, PRESET, &[]);
            }
            0x8406 | 0x841B => {
                self.error = (p.first() != Some(&0)).then_some("The buds refused that sound setting.");
                self.send(200, PRESET, &[]);
                self.send(100, TONE, &[]);
            }
            // Pushes, sent when a setting changes on the buds or from the phone.
            0x0204 => match p {
                [1, rest @ ..] => self.on_battery(rest),
                [3, 1, 1, mode @ ..] => self.on_noise(mode),
                _ => {}
            },
            0x0506 if !p.is_empty() => self.saved = saved_presets(p[0], &p[1..]),
            0x0503 => self.on_switches(p),
            0x0504 if !p.is_empty() => self.preset = Some(p[0] as i32),
            0x0508 if p.len() >= 4 => self.on_tone(p),
            _ => {}
        }
    }
    fn ours(&self) -> Option<&Saved> {
        self.saved.iter().find(|s| s.name == OURS)
    }
    fn active(&self) -> Option<&Saved> {
        self.saved.iter().find(|s| Some(s.id as i32) == self.preset)
    }
    /// Can hold a curve of ours: the buds answered the list, and six bands are what they use.
    fn six(&self) -> bool {
        self.saved.first().map_or(false, |s| s.bands.len() == 6)
    }
    fn presets(&self) -> Vec<Choice<'_>> {
        let mut list: Vec<Choice> = vec![];
        if self.six() {
            list.extend(PROFILES.iter().enumerate().map(|(i, p)| (PROFILE + i as i32, p.0, p.1, "")));
            list.push((MINE, "My sound", "hand.draw", ""));
        }
        let others = self.saved.iter().filter(|s| s.name != OURS);
        list.extend(others.map(|s| (s.id as i32, s.name.as_str(), "slider.horizontal.3", "")));
        list.extend(PRESETS);
        list
    }
    /// The picker value for what the buds play now.
    fn picked(&self) -> Option<i32> {
        match self.active().filter(|s| s.name == OURS) {
            Some(s) => Some(PROFILES.iter().position(|p| p.2[..] == gains(s)[..]).map_or(MINE, |i| PROFILE + i as i32)),
            None => self.preset,
        }
    }
    /// Puts a curve in our own preset, creating it the first time.
    fn write(&mut self, g: [i32; 6]) {
        let (action, id) = match self.ours() {
            Some(o) => (2, o.id),
            None if self.saved.len() >= MAX_SAVED => {
                self.error = Some("The buds hold three custom presets already. Delete one in realme Link first.");
                return;
            }
            None => (1, 0),
        };
        let hz = self.saved.first().map(|s| s.bands.iter().map(|b| b.0).collect::<Vec<_>>()).unwrap_or(FREQUENCIES.to_vec());
        let mut p = vec![action, -LIMIT as i8 as u8, LIMIT as u8, id, OURS.len() as u8];
        p.extend(OURS.as_bytes());
        p.push(6);
        for (hz, g) in hz.iter().zip(g) {
            p.extend(hz.to_le_bytes());
            p.push(g.clamp(-LIMIT, LIMIT) as i8 as u8);
        }
        self.send(0, SET_SAVED, &p);
    }
    fn on_battery(&mut self, p: &[u8]) {
        let Some((&count, rest)) = p.split_first() else { return };
        // A neckband has one battery, so the first known part is the answer.
        if let Some(b) = rest.chunks_exact(2).take(count as usize).find(|b| (1..=100).contains(&(b[1] & 0x7F))) {
            self.battery = Some(b[1] & 0x7F);
            self.charging = b[1] & 0x80 != 0;
        }
    }
    fn on_noise(&mut self, mode: &[u8]) {
        let bits = mode.iter().take(3).rev().fold(0, |a, b| a << 8 | *b as i32);
        self.noise = MODES.iter().any(|m| m.0 == bits).then_some(bits);
    }
    fn on_switches(&mut self, p: &[u8]) {
        let Some((&count, rest)) = p.split_first() else { return };
        for s in rest.chunks_exact(2).take(count as usize) {
            self.switches.insert(s[0], s[1] != 0);
        }
    }
    fn on_tone(&mut self, b: &[u8]) {
        if b[0] == 0xFB && b[1] == 5 && (1..=3).contains(&b[3]) {
            self.tone[b[3] as usize - 1] = Some((b[2] as i8 as i32).clamp(-5, 5));
        }
    }
}

fn gains(s: &Saved) -> Vec<i32> {
    s.bands.iter().map(|b| b.1 as i32).collect()
}

/// Each entry: selected, min, max, id, name length, name, band count, then 3 bytes per band.
fn saved_presets(count: u8, mut p: &[u8]) -> Vec<Saved> {
    let mut list = vec![];
    for _ in 0..count {
        let Some(len) = p.get(4).map(|n| *n as usize) else { break };
        let (Some(name), Some(n)) = (p.get(5..5 + len), p.get(5 + len)) else { break };
        let end = 6 + len + *n as usize * 3;
        let Some(raw) = p.get(6 + len..end) else { break };
        let name = String::from_utf8_lossy(name).trim_matches('\0').trim().to_string();
        let bands = raw.chunks_exact(3).map(|b| (u16::from_le_bytes([b[0], b[1]]), b[2] as i8)).collect();
        list.push(Saved { id: p[3], name: if name.is_empty() { "Custom".into() } else { name }, bands });
        p = &p[end..];
    }
    list
}

impl Driver for Realme {
    fn open(&mut self) {
        self.send(300, 0x0100, &[]);
        self.send(200, 0x0205, &[3, 1, 2, 3]); // subscribe to battery, wear and noise changes
        self.read_switches(200);
        self.send(200, NOISE, &[1, 1]);
        self.send(200, BATTERY, &[]);
        self.send(200, FIRMWARE, &[]);
        self.send(200, PRESET, &[]);
        self.send(200, SAVED, &[]);
        self.send(200, TONE, &[]);
    }
    fn feed(&mut self, bytes: &[u8]) {
        self.buf.extend(bytes);
        loop {
            let start = self.buf.iter().position(|b| *b == 0xAA).unwrap_or(self.buf.len());
            self.buf.drain(..start);
            // Length is LEB128 and counts everything after itself.
            let (mut len, mut head, mut done) = (0usize, 1, false);
            for (i, b) in self.buf.iter().skip(1).take(3).enumerate() {
                len |= ((b & 0x7F) as usize) << (7 * i);
                head += 1;
                if b & 0x80 == 0 {
                    done = true;
                    break;
                }
            }
            if !done && self.buf.len() < 4 {
                return;
            }
            if !done || !(2..=4096).contains(&len) {
                self.buf.drain(..1);
                continue;
            }
            if self.buf.len() < head + len {
                return;
            }
            let frame: Vec<u8> = self.buf.drain(..head + len).skip(head).collect();
            // Only whole messages; nothing this driver asks for is long enough to be sliced.
            if len >= 7 && frame[0] & 0x07 == 0 {
                let size = u16::from_le_bytes([frame[5], frame[6]]) as usize;
                let end = (7 + size).min(frame.len());
                self.message(u16::from_le_bytes([frame[2], frame[3]]), &frame[7..end]);
            }
        }
    }
    fn set(&mut self, id: &str, v: &[i32]) {
        match (id, v) {
            ("noise", [m]) if MODES.iter().any(|x| x.0 == *m) => self.send(0, SET_NOISE, &[1, 1, *m as u8]),
            ("preset", [p]) if *p >= PROFILE => {
                if let (true, Some(x)) = (self.six(), PROFILES.get((*p - PROFILE) as usize)) {
                    self.write(x.2);
                }
            }
            ("preset", [MINE]) => self.write(self.mine),
            ("bands", v) if v.len() == 6 && self.six() => {
                self.mine = std::array::from_fn(|i| v[i].clamp(-LIMIT, LIMIT));
                self.write(self.mine);
            }
            ("restore", v) if v.len() == 6 => self.mine = std::array::from_fn(|i| v[i].clamp(-LIMIT, LIMIT)),
            ("preset", [p]) if self.presets().iter().any(|x| x.0 == *p) => self.send(0, SET_PRESET, &[*p as u8]),
            ("dynamic", [on]) => self.send(0, SET_SWITCH, &[DYNAMIC, (*on != 0) as u8]),
            ("tone", [_, _, _]) => {
                if self.switches.get(&DYNAMIC) == Some(&false) {
                    self.send(0, SET_SWITCH, &[DYNAMIC, 1]); // the three bands belong to this switch
                }
                for (i, g) in v.iter().enumerate() {
                    let g = (*g).clamp(-5, 5);
                    if self.tone[i] != Some(g) {
                        self.send(100, SET_TONE, &[0xFB, 5, g as i8 as u8, i as u8 + 1]);
                    }
                }
            }
            (_, [on]) => {
                if let Some(row) = SWITCH_ROWS.iter().find(|r| r.0 == id) {
                    if row.2 == SPATIAL && *on != 0 {
                        self.send(0, SPATIAL_SOURCE, &[0]); // the buds do the 3D effect, not the host
                    }
                    self.send(100, SET_SWITCH, &[row.2, (*on != 0) as u8]);
                }
            }
            _ => {}
        }
    }
    fn state(&self) -> Value {
        let mut c = vec![];
        if self.noise.is_some() {
            c.push(choice("modes", "noise", "Noise control", MODES, self.noise));
        }
        if self.preset.is_some() {
            if self.six() {
                let hz: Vec<String> = self.saved[0].bands.iter().map(|b| if b.0 >= 1000 { format!("{}k", b.0 / 1000) } else { b.0.to_string() }).collect();
                let now = self.active().map(gains).filter(|g| g.len() == 6);
                let note = now.is_none().then_some("The buds do not share this preset's curve.");
                let hz: Vec<&str> = hz.iter().map(String::as_str).collect();
                c.push(curve("bands", &hz, LIMIT, &now.unwrap_or(vec![0; 6]), note));
            }
            c.push(choice("profiles", "preset", "Sound", &self.presets(), self.picked()));
        }
        if let [Some(l), Some(m), Some(h)] = self.tone {
            c.push(curve("tone", &["Bass", "Mid", "Treble"], 5, &[l, m, h], None));
        }
        if let Some(on) = self.switches.get(&DYNAMIC) {
            c.push(toggle("dynamic", "Dynamic sound", "waveform", *on));
        }
        for (id, label, sw, icon) in SWITCH_ROWS {
            if let Some(on) = self.switches.get(sw) {
                c.push(toggle(id, label, icon, *on));
            }
        }
        json!({"battery": self.battery, "charging": self.charging, "firmware": self.firmware, "error": self.error, "controls": c, "keep": self.mine})
    }
    fn out(&mut self) -> &mut Out {
        &mut self.out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn hex(s: &str) -> Vec<u8> {
        s.split_whitespace().map(|b| u8::from_str_radix(b, 16).unwrap()).collect()
    }
    fn reply(cmd: u16, p: &[u8]) -> Vec<u8> {
        let mut r = Realme::default();
        r.send(0, cmd, p);
        r.out.pop_front().unwrap().1
    }
    #[test]
    fn noise_write_matches_documented_frame() {
        let mut r = Realme { seq: 5, ..Default::default() };
        r.set("noise", &[1]);
        assert_eq!(r.out[0].1, hex("AA 0A 00 00 04 04 06 03 00 01 01 01"));
    }
    #[test]
    fn documented_push_split_and_with_junk() {
        let mut r = Realme::default();
        let mut f = hex("00 17 AA 0C 00 00 04 02 FF 05 00 03 01 01 08 00");
        let tail = f.split_off(7);
        r.feed(&f);
        assert_eq!(r.noise, None);
        r.feed(&tail);
        assert_eq!(r.noise, Some(8));
    }
    #[test]
    fn reads_every_setting() {
        let mut r = Realme::default();
        r.feed(&reply(0x8106, &hex("00 02 01 C8 02 64")));
        assert_eq!((r.battery, r.charging), (Some(72), true));
        r.feed(&reply(0x812C, &hex("00 03 FB 05 03 01 FB 05 FD 02 FB 05 02 03")));
        assert_eq!(r.tone, [Some(3), Some(-3), Some(2)]);
        r.feed(&reply(0x810D, &hex("00 02 1B 01 1D 00")));
        r.feed(&reply(0x810F, &hex("00 02")));
        let ids: Vec<_> = r.state()["controls"].as_array().unwrap().iter().map(|c| c["id"].as_str().unwrap().to_string()).collect();
        assert_eq!(ids, ["preset", "tone", "dynamic", "spatial"]);
    }
    #[test]
    fn saved_presets_can_be_named_and_selected() {
        let mut r = Realme::default();
        r.set("preset", &[4]);
        assert!(r.out.is_empty(), "not known yet");
        r.feed(&reply(0x8122, &hex("00 02 01 FA 06 04 02 4D 65 01 3E 00 03 00 FA 06 05 00 00")));
        assert_eq!(r.saved.iter().map(|s| (s.id, s.name.as_str())).collect::<Vec<_>>(), [(4, "Me"), (5, "Custom")]);
        r.set("preset", &[4]);
        assert_eq!(r.out[0].1[4..], hex("06 04 01 01 00 04"));
        assert!(saved_presets(3, &[1, 2, 3, 4, 90, 1]).is_empty(), "cut short");
    }
    #[test]
    fn refused_noise_is_reported_and_read_back() {
        let mut r = Realme::default();
        r.feed(&reply(0x8404, &[0x0E]));
        assert!(r.error.unwrap().contains("earbud"));
        assert_eq!(r.out[0].1[4..6], NOISE.to_le_bytes());
    }
    #[test]
    fn open_only_reads_and_subscribes() {
        let mut r = Realme::default();
        r.open();
        assert!(r.out.iter().all(|(_, f)| f[5] == 1 || (f[4], f[5]) == (5, 2)));
    }
    #[test]
    fn bad_values_send_nothing() {
        let mut r = Realme::default();
        r.set("noise", &[3]);
        r.set("preset", &[9]);
        r.set("nonsense", &[1]);
        r.feed(&[0xAA, 0xFF, 0xFF, 0xFF, 0xAA, 0, 0, 0]);
        assert!(r.out.is_empty());
    }
    /// The list real buds sent on 2026-12-29: one preset, "Custom1", id 4.
    const LIST: &str = "AA 28 00 00 22 81 08 21 00 00 01 01 FA 06 04 07 43 75 73 74 6F 6D 31 06 32 00 03 FA 00 06 E8 03 02 A0 0F 02 40 1F 02 80 3E FF";
    fn with_list() -> Realme {
        let mut r = Realme::default();
        r.feed(&hex(LIST));
        r.feed(&hex("AA 09 00 00 0F 81 07 02 00 00 04"));
        r
    }
    #[test]
    fn reads_the_curve_of_a_saved_preset() {
        let r = with_list();
        assert_eq!(gains(&r.saved[0]), [3, 6, 2, 2, 2, -1]);
        assert_eq!((r.saved[0].bands[0].0, r.saved[0].bands[5].0), (50, 16000));
        assert_eq!(r.picked(), Some(4));
    }
    #[test]
    fn profile_creates_our_preset_then_rewrites_only_that() {
        let mut r = with_list();
        r.set("preset", &[PROFILE + 1]);
        let f = r.out.pop_front().unwrap().1;
        assert_eq!(f[4..6], [0x18, 0x04]);
        assert_eq!(f[9..], hex("01 FA 06 00 08 54 75 6E 65 64 65 63 6B 06 32 00 05 FA 00 FF E8 03 FF A0 0F 01 40 1F 03 80 3E 03")[..]);
        // The buds give it id 5 but leave Custom1 active: ours must then be selected.
        r.feed(&reply(0x8418, &[0, 5]));
        r.out.clear();
        let mut list = hex(LIST)[10..].to_vec();
        list[0] = 2;
        list.extend(hex("00 FA 06 05 08 54 75 6E 65 64 65 63 6B 06 32 00 05 FA 00 FF E8 03 FF A0 0F 01 40 1F 03 80 3E 03"));
        list.insert(0, 0);
        r.feed(&reply(0x8122, &list));
        r.feed(&reply(0x810F, &[0, 4]));
        assert_eq!(r.out.pop_front().unwrap().1[9..], [5]);
        r.feed(&reply(0x810F, &[0, 5]));
        assert!(r.out.is_empty());
        assert_eq!(r.picked(), Some(PROFILE + 1));
        r.set("bands", &[1, 2, 3, -9, 0, 0]);
        let f = r.out.pop_front().unwrap().1;
        assert_eq!((f[9], f[12]), (2, 5)); // rewrite, our id
        assert_eq!(f[f.len() - 7] as i8, -6); // clamped
    }
    #[test]
    fn no_room_for_a_fourth_preset() {
        let mut r = with_list();
        r.saved = (4..7).map(|id| Saved { id, name: format!("C{id}"), bands: r.saved[0].bands.clone() }).collect();
        r.set("preset", &[PROFILE]);
        assert!(r.out.is_empty() && r.error.is_some());
    }
}
