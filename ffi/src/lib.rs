//! The C API: see include/cpc.h.
//!
//! A session isn't thread-safe: whoever has it uses it from one thread at a time.

use cpc_core::rewind::THUMB;
use cpc_core::session::{lone_command, Session};
use cpc_core::video::{HEIGHT, WIDTH};
use cpc_core::{inspect, Stop};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::slice;

fn string(s: String) -> *mut c_char {
    CString::new(s.replace('\0', "")).unwrap().into_raw()
}

unsafe fn bytes<'a>(p: *const u8, n: usize) -> &'a [u8] {
    if p.is_null() || n == 0 { &[] } else { unsafe { slice::from_raw_parts(p, n) } }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_new(firmware: *const u8, length: usize, amsdos: *const u8, amsdos_length: usize, error: *mut *mut c_char) -> *mut Session {
    let a = unsafe { bytes(amsdos, amsdos_length) };
    match Session::new(unsafe { bytes(firmware, length) }, (!a.is_empty()).then_some(a)) {
        Ok(s) => Box::into_raw(Box::new(s)),
        Err(e) => {
            if !error.is_null() {
                unsafe { *error = string(e) };
            }
            std::ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_free(s: *mut Session) {
    if !s.is_null() {
        drop(unsafe { Box::from_raw(s) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cpc_run(s: &mut Session, cycles: u64) -> i32 {
    match s.run(cycles) {
        Stop::Done => 0,
        Stop::Frame => 1,
        Stop::Debugger => 2,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn cpc_now(s: &Session) -> u64 {
    s.cpc.bus.now
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_frame(s: &Session, number: *mut u64) -> *const u32 {
    const { assert!(WIDTH == 768 && HEIGHT == 272) };
    unsafe { *number = s.cpc.bus.video.frame_number };
    s.cpc.bus.video.frame.as_ptr()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_audio(s: &mut Session, out: *mut i16, max: usize) -> usize {
    let o = &mut s.cpc.bus.psg.output;
    let n = o.len().min(max) & !1;
    unsafe { std::ptr::copy_nonoverlapping(o.as_ptr(), out, n) };
    o.clear();
    n
}

/// How loud each channel's been since last asked, 0 to 1.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_levels(s: &mut Session, out: *mut f32) {
    let l = std::mem::take(&mut s.cpc.bus.psg.levels);
    unsafe { std::ptr::copy_nonoverlapping(l.as_ptr(), out, 3) };
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_keys(s: &mut Session, rows: *const u8) {
    if let Ok(k) = unsafe { bytes(rows, 10) }.try_into() {
        s.input(k);
    }
}

/// Bits: 0 the tape's running, 1 it's recording, 2 drive A, 3 drive B, 4 writing, 5 typing, 6 the disc motor, 7 a program's listening to the tape.
#[unsafe(no_mangle)]
pub extern "C" fn cpc_lights(s: &mut Session) -> u32 {
    let b = &mut s.cpc.bus;
    let busy = b.fdc.motor && b.fdc.active_until > b.now;
    let heard = std::mem::take(&mut b.tape.heard) > 0;
    let which = b.fdc.last_unit();
    b.tape.running() as u32
        | ((b.tape.recording && b.tape.motor) as u32) << 1
        | ((busy && which == 0) as u32) << 2
        | ((busy && which == 1) as u32) << 3
        | ((busy && b.fdc.writing) as u32) << 4
        | (b.is_typing() as u32) << 5
        | (b.fdc.motor as u32) << 6
        | (heard as u32) << 7
}

#[unsafe(no_mangle)]
pub extern "C" fn cpc_disc_writes(s: &Session, drive: u32) -> u64 {
    s.cpc.bus.fdc.drives.get(drive as usize).and_then(|d| d.disc.as_ref()).map_or(0, |d| d.writes)
}

#[unsafe(no_mangle)]
pub extern "C" fn cpc_printed(s: &Session) -> u64 {
    s.cpc.bus.printed_total
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_command(s: *mut Session, name: *const c_char, arguments: *const c_char) -> *mut c_char {
    let word = |p: *const c_char| if p.is_null() { String::new() } else { unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned() };
    let a: Value = serde_json::from_str(&word(arguments)).unwrap_or(Value::Null);
    let r = match unsafe { s.as_mut() } {
        Some(s) => s.command(&word(name), &a),
        None => lone_command(&word(name), &a),
    };
    string(match r {
        Ok(v) => json!({"ok": v}).to_string(),
        Err(e) => json!({"error": e}).to_string(),
    })
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_peek(s: &Session, address: u32, out: *mut u8, length: usize) {
    s.peek(address, unsafe { slice::from_raw_parts_mut(out, length) });
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_poke(s: &mut Session, address: u32, data: *const u8, length: usize) -> bool {
    s.write(address, unsafe { bytes(data, length) })
}

fn give(v: Vec<u8>, length: &mut usize) -> *mut u8 {
    *length = v.len();
    Box::into_raw(v.into_boxed_slice()) as *mut u8
}

#[unsafe(no_mangle)]
pub extern "C" fn cpc_save_state(s: &mut Session, length: &mut usize) -> *mut u8 {
    give(s.cpc.save_state(), length)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_bytes_free(p: *mut u8, length: usize) {
    if !p.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, length)) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_load_state(s: &mut Session, data: *const u8, length: usize) -> *mut c_char {
    match s.load_state(unsafe { bytes(data, length) }) {
        Ok(()) => std::ptr::null_mut(),
        Err(e) => string(e),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cpc_thumbnail(s: &Session, index: usize, out: *mut u32) -> u64 {
    match s.rewind.snapshots.get(index) {
        Some(p) => {
            unsafe { std::ptr::copy_nonoverlapping(p.thumbnail.as_ptr(), out, THUMB.0 * THUMB.1) };
            p.at
        }
        None => 0,
    }
}

/// The screen as text. Free it with cpc_string_free.
#[unsafe(no_mangle)]
pub extern "C" fn cpc_screen_text(s: &Session) -> *mut c_char {
    string(inspect::screen_text(&s.cpc).join("\n"))
}
