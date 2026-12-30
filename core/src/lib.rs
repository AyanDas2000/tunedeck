//! Device logic with no Bluetooth in it: bytes in, bytes out, state as JSON.
//! The app opens the channel; a driver decides what to say on it.
//! Adding a device = one new driver file plus one line in `KINDS`.
mod ffi;
pub mod palette;
pub mod realme;
pub mod tone;
pub mod tribit;
pub mod view;
pub mod wide;

use serde_json::{json, Value};
use std::collections::VecDeque;

/// Bytes to send, after waiting this many milliseconds.
pub type Out = VecDeque<(u32, Vec<u8>)>;

pub trait Driver {
    /// The channel just opened: queue reads only, never a write that changes a setting.
    fn open(&mut self);
    fn feed(&mut self, bytes: &[u8]);
    fn set(&mut self, id: &str, values: &[i32]);
    fn state(&self) -> Value;
    fn out(&mut self) -> &mut Out;
}

pub struct Kind {
    pub bluetooth_name: &'static str,
    pub service: [u8; 16],
    /// Used when the service record is missing. 0 = no fallback.
    pub channel: u8,
    pub make: fn() -> Box<dyn Driver>,
}

pub const KINDS: &[Kind] = &[
    Kind {
        bluetooth_name: "realme Buds Wireless 5 ANC",
        service: [0x00, 0x00, 0x07, 0x9A, 0xD1, 0x02, 0x11, 0xE1, 0x9B, 0x23, 0x00, 0x02, 0x5B, 0x00, 0xA5, 0xA5],
        channel: 0,
        make: || Box::<realme::Realme>::default(),
    },
    Kind {
        bluetooth_name: "Tribit XSound Go",
        service: [0x0C, 0xF1, 0x2D, 0x31, 0xFA, 0xC3, 0x45, 0x53, 0xBD, 0x80, 0xD6, 0x83, 0x2E, 0x7B, 0x31, 0x19],
        channel: 10,
        make: || Box::<tribit::Tribit>::default(),
    },
];

pub fn match_name(name: &str) -> Option<usize> {
    KINDS.iter().position(|k| k.bluetooth_name.eq_ignore_ascii_case(name.trim()))
}

// Control descriptions. The app draws whatever it is given, so a new driver needs no new UI.
/// value, label, icon (an SF Symbols name, or empty), group (empty = shown directly).
pub(crate) type Choice<'a> = (i32, &'a str, &'a str, &'a str);

fn options(list: &[Choice]) -> Vec<Value> {
    list.iter().map(|(v, l, i, g)| json!({"value": v, "label": l, "icon": i, "group": g})).collect()
}
/// `kind` is "menu" (one row), "modes" (big tiles, a group becomes one tile with levels)
/// or "profiles" (a grid, a group becomes a menu under it).
pub(crate) fn choice(kind: &str, id: &str, label: &str, list: &[Choice], value: Option<i32>) -> Value {
    json!({"kind": kind, "id": id, "label": label, "options": options(list), "values": value.into_iter().collect::<Vec<_>>()})
}
pub(crate) fn toggle(id: &str, label: &str, icon: &str, value: bool) -> Value {
    json!({"kind": "toggle", "id": id, "label": label, "icon": icon, "values": [value as i32]})
}
/// `note` replaces the curve's hint, for example when the device does not say what its preset does.
pub(crate) fn curve(id: &str, bands: &[&str], limit: i32, values: &[i32], note: Option<&str>) -> Value {
    json!({"kind": "curve", "id": id, "label": "Sound curve", "bands": bands, "min": -limit, "max": limit, "values": values, "note": note})
}
