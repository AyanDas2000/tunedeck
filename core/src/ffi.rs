//! C interface used by the Mac app. Call everything from one thread.
use crate::{match_name, Driver, KINDS};
use std::ffi::{c_char, CStr, CString};

pub struct Handle(Box<dyn Driver>);

#[no_mangle]
pub unsafe extern "C" fn td_match(name: *const c_char) -> i32 {
    CStr::from_ptr(name).to_str().ok().and_then(match_name).map_or(-1, |i| i as i32)
}
#[no_mangle]
pub unsafe extern "C" fn td_service(kind: i32, uuid: *mut u8) -> u8 {
    let k = &KINDS[kind as usize];
    std::ptr::copy_nonoverlapping(k.service.as_ptr(), uuid, 16);
    k.channel
}
#[no_mangle]
pub extern "C" fn td_new(kind: i32) -> *mut Handle {
    let mut d = (KINDS[kind as usize].make)();
    d.open();
    Box::into_raw(Box::new(Handle(d)))
}
#[no_mangle]
pub unsafe extern "C" fn td_free(h: *mut Handle) {
    drop(Box::from_raw(h));
}
#[no_mangle]
pub unsafe extern "C" fn td_feed(h: *mut Handle, p: *const u8, n: usize) {
    if n > 0 {
        (*h).0.feed(std::slice::from_raw_parts(p, n));
    }
}
#[no_mangle]
pub unsafe extern "C" fn td_set(h: *mut Handle, id: *const c_char, v: *const i32, n: usize) {
    if let (Ok(id), true) = (CStr::from_ptr(id).to_str(), n > 0) {
        (*h).0.set(id, std::slice::from_raw_parts(v, n));
    }
}
/// Next message to send: returns its length (0 = none) and the wait before sending it.
#[no_mangle]
pub unsafe extern "C" fn td_next(h: *mut Handle, buf: *mut u8, cap: usize, delay_ms: *mut u32) -> usize {
    match (*h).0.out().pop_front() {
        Some((d, f)) if f.len() <= cap => {
            std::ptr::copy_nonoverlapping(f.as_ptr(), buf, f.len());
            *delay_ms = d;
            f.len()
        }
        _ => 0,
    }
}
/// JSON; free with td_string_free.
#[no_mangle]
pub unsafe extern "C" fn td_state(h: *mut Handle) -> *mut c_char {
    CString::new((*h).0.state().to_string()).unwrap_or_default().into_raw()
}
#[no_mangle]
pub unsafe extern "C" fn td_string_free(s: *mut c_char) {
    drop(CString::from_raw(s));
}

// Widening. `run` belongs to the audio thread; `set` may be called from any thread.
use crate::wide::Wide;
#[no_mangle]
pub extern "C" fn td_wide_new(rate: f32) -> *mut Wide {
    Box::into_raw(Box::new(Wide::new(rate)))
}
#[no_mangle]
pub unsafe extern "C" fn td_wide_free(w: *mut Wide) {
    drop(Box::from_raw(w));
}
#[no_mangle]
pub unsafe extern "C" fn td_wide_level(w: *const Wide, level: f32) {
    (*w).set_level(level);
}
#[no_mangle]
pub unsafe extern "C" fn td_wide_set(w: *const Wide, strength: f32) {
    (*w).set(strength);
}
/// Left and right each have their own start and step, so interleaved and separate buffers both work.
#[no_mangle]
pub unsafe extern "C" fn td_wide_run(
    w: *mut Wide, frames: usize, il: *const f32, ir: *const f32, istep: usize, ol: *mut f32, or: *mut f32, ostep: usize,
) {
    for i in 0..frames {
        let (l, r) = (*w).frame(*il.add(i * istep), *ir.add(i * istep));
        *ol.add(i * ostep) = l;
        *or.add(i * ostep) = r;
    }
}
/// Nine bands, bass, treble, in dB.
/// # Safety
/// `w` must be live and `db` must point at `tone::KNOBS` floats.
#[no_mangle]
pub unsafe extern "C" fn td_wide_tone(w: *const Wide, db: *const f32) {
    (0..crate::tone::KNOBS).for_each(|k| (*w).tone.set(k, *db.add(k)));
}
/// How many device families have a driver.
#[no_mangle]
pub extern "C" fn td_kinds() -> i32 {
    KINDS.len() as i32
}

use crate::view::View;
#[no_mangle]
pub extern "C" fn td_view_new(rate: f32) -> *mut View {
    Box::into_raw(Box::new(View::new(rate)))
}
/// # Safety
/// `v` came from `td_view_new` and neither thread uses it any more.
#[no_mangle]
pub unsafe extern "C" fn td_view_free(v: *mut View) {
    drop(Box::from_raw(v));
}
/// # Safety
/// Audio thread only. `l` and `r` must hold `frames` samples `step` apart.
#[no_mangle]
pub unsafe extern "C" fn td_view_push(v: *const View, frames: usize, l: *const f32, r: *const f32, step: usize) {
    (0..frames).for_each(|i| (*v).push(*l.add(i * step), *r.add(i * step)));
}
/// # Safety
/// Panel thread only. `out` must hold `n` floats.
#[no_mangle]
pub unsafe extern "C" fn td_view_read(v: *mut View, out: *mut f32, n: usize, dt: f32) {
    (*v).read(std::slice::from_raw_parts_mut(out, n), dt);
}

/// Accent, text on it, background top and bottom, button, button under the pointer: 3 floats each for light, then dark. `out` must hold 36 floats.
/// # Safety
/// `pixels` must hold `n` bytes of RGBA.
#[no_mangle]
pub unsafe extern "C" fn td_palette(pixels: *const u8, n: usize, out: *mut f32) {
    let p = crate::palette::from_pixels(std::slice::from_raw_parts(pixels, n));
    let all = [p.accent[0], p.accent[1], p.on[0], p.on[1], p.top[0], p.top[1], p.bottom[0], p.bottom[1], p.control[0], p.control[1], p.hover[0], p.hover[1]].concat();
    std::ptr::copy_nonoverlapping(all.as_ptr(), out, 36);
}
