//! What's inside the machine, for the debugger's windows and for agents: as JSON, and as the text on the screen.

use crate::disc::Disc;
use crate::machine::{Cpc, MAKERS};
use crate::tape::Tape;
use crate::{amsdos, basic, video, z80};
use serde_json::{json, Value};
use std::collections::HashMap;

pub fn registers(c: &Cpc) -> Value {
    let z = &c.cpu;
    let f = z.r[z80::F];
    let flags: String = [(z80::SF, 'S'), (z80::ZF, 'Z'), (z80::YF, 'Y'), (z80::HF, 'H'), (z80::XF, 'X'), (z80::PF, 'P'), (z80::NF, 'N'), (z80::CF, 'C')].iter().map(|(b, n)| if f & b != 0 { *n } else { '·' }).collect();
    let pair = |s: &[u8; 8], h: usize, l: usize| (s[h] as u16) << 8 | s[l] as u16;
    json!({
        "af": z.af(), "bc": z.bc(), "de": z.de(), "hl": z.hl(), "ix": z.ix, "iy": z.iy, "sp": z.sp, "pc": z.pc,
        "af'": pair(&z.alt, z80::A, z80::F), "bc'": pair(&z.alt, z80::B, z80::C), "de'": pair(&z.alt, z80::D, z80::E), "hl'": pair(&z.alt, z80::H, z80::L),
        "i": z.i, "r": z.refresh, "im": z.im, "iff": z.iff1, "halted": z.halted, "flags": flags,
    })
}

const CRTC: [&str; 18] = [
    "Characters across, less 1", "Characters shown", "HSYNC starts", "Sync widths", "Rows down, less 1", "Extra lines", "Rows shown", "VSYNC starts", "Interlace and skew", "Lines in a row, less 1",
    "Cursor start", "Cursor end", "Screen address, high", "Screen address, low", "Cursor address, high", "Cursor address, low", "Light pen, high", "Light pen, low",
];

/// Where the screen is, and how big: its first address, bytes across and rows down.
pub fn screen(c: &Cpc) -> (u16, usize, usize) {
    let r = &c.bus.video.crtc.regs;
    let ma = (r[12] as u16) << 8 | r[13] as u16;
    ((ma & 0x3000) << 2 | (ma & 0x3FF) << 1, r[1] as usize * 2, r[6] as usize)
}

pub fn hardware(c: &Cpc) -> Value {
    let b = &c.bus;
    let v = &b.video;
    let p = &b.psg;
    let ink = |h: u8| json!({"hardware": h, "ink": video::ink(h), "name": video::NAMES[video::ink(h)], "rgb": video::rgba(h, false).to_le_bytes()[..3].iter().fold(0u32, |v, b| v << 8 | *b as u32)});
    let (at, across, down) = screen(c);
    let note = |period: u16| if period == 0 { 0.0 } else { 62_500.0 / period as f64 };
    let shape = p.regs[13];
    let [a, pb, pc, control] = b.ppi_state();
    let (bx, by) = v.beam();
    json!({
        "gateArray": {
            "mode": v.mode, "nextMode": v.next_mode, "pen": if v.pen == 16 { json!("border") } else { json!(v.pen) }, "inks": v.palette[..16].iter().map(|h| ink(*h)).collect::<Vec<_>>(), "border": ink(v.palette[16]),
            "lowerROM": b.rmr & 4 == 0, "upperROM": b.rmr & 8 == 0, "romSelected": b.rom_select, "ramConfiguration": b.ram_config, "linesToInterrupt": 52u8.saturating_sub(v.count), "interruptWaiting": v.interrupt,
        },
        "crtc": {
            "type": v.crtc.kind, "selected": v.crtc.selected, "registers": v.crtc.regs.iter().zip(CRTC).map(|(r, n)| json!({"name": n, "value": r})).collect::<Vec<_>>(),
            "column": v.crtc.across, "row": v.crtc.row, "line": v.crtc.line, "scanline": v.crtc.scanline(), "vsync": v.crtc.vsync, "hsync": v.crtc.hsync, "address": v.crtc.address(), "beamX": bx, "beamY": by,
            "screen": at, "bytesAcross": across, "rows": down,
        },
        "psg": {
            "selected": p.selected, "registers": p.regs, "noisePeriod": p.regs[6], "envelopePeriod": u16::from_le_bytes([p.regs[11], p.regs[12]]), "envelopeShape": shape, "envelopeLevel": p.envelope(),
            "channels": (0..3).map(|i| json!({
                "period": p.period(i), "hertz": note(p.period(i)), "volume": p.regs[8 + i] & 15, "envelope": p.regs[8 + i] & 16 != 0, "tone": p.regs[7] >> i & 1 == 0, "noise": p.regs[7] >> i & 8 == 0,
            })).collect::<Vec<_>>(),
        },
        "ppi": {"a": a, "b": pb, "c": pc, "control": control, "keyboardRow": pc & 15},
        "keyboard": b.keys, "mutedChannels": p.muted,
        "tape": tape_deck(c),
        "discs": (0..2).map(|i| json!({"cylinder": b.fdc.drives[i].cylinder, "disc": b.fdc.drives[i].disc.is_some(), "writes": b.fdc.drives[i].disc.as_ref().map(|d| d.writes)})).collect::<Vec<_>>(),
        "discMotor": b.fdc.motor, "discController": b.fdc.describe(),
        "machine": machine(c),
    })
}

pub fn machine(c: &Cpc) -> Value {
    let h = &c.bus.hardware;
    json!({"extraMemory": h.extra, "disc": h.disc, "crtc": h.crtc, "maker": MAKERS[h.maker as usize & 7], "printer": h.printer, "roms": (0..16).filter(|i| h.roms[*i].is_some()).map(|i| json!({"slot": i, "name": rom_name(h.roms[i].as_ref().unwrap())})).collect::<Vec<_>>()})
}

/// An upper ROM's first command is its name.
pub fn rom_name(r: &[u8]) -> String {
    let at = u16::from_le_bytes([r[4], r[5]]).wrapping_sub(0xC000) as usize;
    let mut n = String::new();
    for b in r.get(at..).unwrap_or(&[]).iter().take(16) {
        n.push((b & 0x7F) as char);
        if b & 0x80 != 0 {
            break;
        }
    }
    let n = n.trim().to_string();
    if n.is_empty() || n.chars().any(|c| c.is_control()) { "ROM".into() } else { n }
}

pub fn tape_deck(c: &Cpc) -> Value {
    let d = &c.bus.tape;
    let hz = crate::machine::HZ as f64;
    json!({
        "tape": d.tape.is_some(), "motor": d.motor, "playing": d.playing, "recording": d.recording, "seconds": d.at as f64 / hz,
        "length": d.tape.as_ref().map_or(0.0, |t| t.length as f64 / hz), "recorded": d.recorded_time() as f64 / hz,
        "block": d.tape.as_ref().map(|t| t.blocks.iter().rposition(|b| b.at <= d.at)),
    })
}

pub fn tape(t: &Tape) -> Value {
    let hz = crate::machine::HZ as f64;
    json!({
        "kind": "tape", "seconds": t.length as f64 / hz,
        "blocks": t.blocks.iter().map(|b| json!({"name": b.name, "seconds": b.at as f64 / hz, "bytes": b.data.len()})).collect::<Vec<_>>(),
        "files": t.files().iter().map(|f| json!({"name": f.name, "kind": amsdos::kind_name(f.kind), "load": f.load, "entry": f.entry, "length": f.length, "blocks": f.blocks, "seconds": f.at as f64 / hz})).collect::<Vec<_>>(),
    })
}

pub fn disc(d: &Disc) -> Value {
    let l = amsdos::Layout::of(d);
    json!({
        "kind": "disc", "format": l.as_ref().map_or("Its own", |l| l.name), "free": l.as_ref().map(|l| l.free(d)), "tracks": d.tracks.len() / d.sides, "sides": d.sides, "protected": d.protected, "start": amsdos::start_command(d),
        "files": amsdos::list(d).iter().map(|f| {
            let h = f.header.as_ref();
            json!({"name": f.name, "user": f.user, "size": f.size, "readOnly": f.read_only, "hidden": f.hidden, "kind": h.map_or("Data", |h| amsdos::kind_name(h.kind)), "load": h.map(|h| h.load), "entry": h.map(|h| h.entry), "length": h.map(|h| h.length)})
        }).collect::<Vec<_>>(),
    })
}

/// The characters on the screen, by looking for the shapes the OS ROM has for them.
pub fn screen_text(c: &Cpc) -> Vec<String> {
    let mut shapes: HashMap<[u8; 8], char> = HashMap::new();
    let font = &c.bus.os[0x3800..];
    // (So that if two are the same, the plainer wins.)
    for i in (0..32usize).chain(127..256).chain(32..127) {
        let g: [u8; 8] = font[i * 8..][..8].try_into().unwrap();
        let ch = match i {
            0xA3 => '£',
            0x20..=0x7E => basic::character(i as u8),
            0xE0 => '☺',
            0xF0 => '↑',
            0xF1 => '↓',
            0xF2 => '←',
            0xF3 => '→',
            0x8F => '█',
            _ => '▒',
        };
        shapes.insert(g, ch);
    }
    shapes.insert([0; 8], ' ');
    shapes.insert([255; 8], '█');
    let (at, across, down) = screen(c);
    let mode = c.bus.video.mode;
    // Bytes to a character.
    let wide = match mode {
        0 | 3 => 4,
        1 => 2,
        _ => 1,
    };
    let ma = |cell: usize, line: usize| -> usize {
        let base = at as usize;
        (base & 0xC000) | line << 11 | (base & 0x7FF).wrapping_add(cell) & 0x7FF
    };
    let mut out = vec![];
    for row in 0..down {
        let mut s = String::new();
        for col in 0..across / wide {
            let mut pens = [[0u8; 8]; 8];
            for (line, p) in pens.iter_mut().enumerate() {
                for k in 0..wide {
                    let b = c.bus.ram[ma(row * across + col * wide + k, line)];
                    for x in 0..8 / wide {
                        let bit = |n: usize| b >> n & 1;
                        p[k * (8 / wide) + x] = match mode {
                            0 | 3 => bit(7 - x) | bit(3 - x) << 1 | bit(5 - x) << 2 | bit(1 - x) << 3,
                            1 => bit(7 - x) | bit(3 - x) << 1,
                            _ => bit(7 - x),
                        };
                    }
                }
            }
            // The paper's whichever pen makes a shape that's known.
            let mut found = '▒';
            let first = pens[0][0];
            let mut tried = vec![pens[7][7], first, pens[0][7]];
            tried.extend(pens.iter().flatten());
            tried.dedup();
            for paper in tried {
                let g = pens.map(|l| l.iter().fold(0u8, |v, p| v << 1 | (*p != paper) as u8));
                if let Some(ch) = shapes.get(&g).filter(|c| **c != '▒') {
                    found = *ch;
                    break;
                }
            }
            s.push(found);
        }
        out.push(s.trim_end().to_string());
    }
    out
}
