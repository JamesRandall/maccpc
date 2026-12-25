//! An Amstrad CPC 464: the Z80 and everything round it.

use crate::disc::Disc;
use crate::fdc::Fdc;
use crate::keys;
use crate::psg::Psg;
use crate::state::{State, Sync};
use crate::tape::{Deck, Tape};
use crate::video::Video;
use crate::z80::{self, Z80};
use std::collections::VecDeque;
use std::sync::Arc;

pub const HZ: u64 = 4_000_000;
/// A fiftieth of a second.
pub const FRAME: u64 = 79_872;
const BANK: usize = 0x4000;

pub type Rom = Arc<Vec<u8>>;

/// What's plugged into it.
#[derive(Clone, PartialEq)]
pub struct Hardware {
    /// K of memory beyond the 64: 0, 64, 256 or 512.
    pub extra: usize,
    /// The DDI-1, with its AMSDOS ROM.
    pub disc: bool,
    /// ROMs in slots 1 to 15 (7 is AMSDOS's).
    pub roms: [Option<Rom>; 16],
    /// Which 6845 it was made with: 0, 1 or 2.
    pub crtc: u8,
    /// The name it gives itself: Amstrad is 7.
    pub maker: u8,
    pub printer: bool,
}
impl Default for Hardware {
    fn default() -> Self {
        Hardware { extra: 0, disc: true, roms: Default::default(), crtc: 0, maker: 7, printer: true }
    }
}
pub const MAKERS: [&str; 8] = ["Isp", "Triumph", "Saisho", "Solavox", "Awa", "Schneider", "Orion", "Amstrad"];

/// Something watched happened.
#[derive(Clone, Copy, Debug)]
pub struct Access {
    pub address: u16,
    pub value: u8,
    pub was: u8,
    pub write: bool,
    pub io: bool,
}
pub const WATCH_READ: u8 = 1;
pub const WATCH_WRITE: u8 = 2;

#[derive(Default)]
pub struct Watch {
    pub marks: Vec<u8>,
    pub io: bool,
    pub hits: Vec<Access>,
}

#[derive(Default)]
struct Ppi {
    a: u8,
    b: u8,
    c: u8,
    control: u8,
}
crate::sync_fields!(Ppi { a, b, c, control });

pub struct Bus {
    pub now: u64,
    pub ram: Vec<u8>,
    pub os: Rom,
    pub basic: Rom,
    pub amsdos: Option<Rom>,
    pub hardware: Hardware,
    /// Where each quarter of the address space is in `ram`.
    banks: [usize; 4],
    /// The Gate Array's ROM and mode register, the memory one, and the upper ROM chosen.
    pub rmr: u8,
    pub ram_config: u8,
    pub rom_select: u8,
    pub video: Video,
    pub psg: Psg,
    ppi: Ppi,
    pub tape: Deck,
    pub fdc: Fdc,
    /// Rows of keys held down, by the user and by typing.
    pub keys: [u8; 10],
    typed: [u8; 10],
    typing: VecDeque<u8>,
    type_wait: u8,
    type_key: u8,
    type_pause: bool,
    printer: u8,
    /// What's been printed, and how much ever was.
    pub printed: Vec<u8>,
    pub printed_total: u64,
    pub watch: Option<Box<Watch>>,
    pub tape_sound: bool,
    clicks: u32,
    click: f32,
}

impl Bus {
    fn new(os: Rom, basic: Rom, amsdos: Option<Rom>) -> Bus {
        Bus {
            now: 0, ram: vec![0; 0x10000], os, basic, amsdos, hardware: Hardware::default(), banks: [0, 1, 2, 3], rmr: 0, ram_config: 0, rom_select: 0,
            video: Video::default(), psg: Psg::default(), ppi: Ppi { control: 0x9B, ..Ppi::default() }, tape: Deck::default(), fdc: Fdc::default(),
            keys: [0; 10], typed: [0; 10], typing: VecDeque::new(), type_wait: 0, type_key: 0, type_pause: false, printer: 0, printed: vec![], printed_total: 0, watch: None,
            tape_sound: true, clicks: 0, click: 0.0,
        }
    }

    fn reset(&mut self) {
        (self.rmr, self.ram_config, self.rom_select, self.banks) = (0, 0, 0, [0, 1, 2, 3]);
        self.ppi = Ppi { control: 0x9B, ..Ppi::default() };
        self.video.reset();
        self.video.crtc.kind = self.hardware.crtc;
        self.psg.reset();
        self.fdc.reset();
        let now = self.now;
        self.tape.set_motor(now, false);
        self.typing.clear();
        self.typed = [0; 10];
        self.type_wait = 0;
    }

    // MARK: Time

    #[inline(always)]
    fn advance(&mut self, t: u32) {
        let from = self.now >> 2;
        self.now += t as u64;
        for _ in from..self.now >> 2 {
            self.microsecond();
        }
    }
    /// Some T states, then waits for the Gate Array to let the CPU at the bus: one in four.
    #[inline(always)]
    fn align(&mut self, before: u32) {
        let at = self.now as u32 + before;
        self.advance(before + (at.wrapping_neg() & 3));
    }

    #[inline]
    fn microsecond(&mut self) {
        self.video.step(&self.ram);
        let us = self.now >> 2;
        if us & 7 == 0 {
            self.tape.run(self.now);
            let mut extra = 0.0;
            if self.tape.motor && self.tape_sound {
                let level = if self.tape.recording { self.tape.output() } else { self.tape.running() && self.tape.level };
                extra = if level { 0.05 } else { 0.0 };
            }
            // The drive's head, stepping.
            if self.fdc.steps != self.clicks {
                self.clicks = self.fdc.steps;
                self.click = if self.tape_sound { 0.12 } else { 0.0 };
            }
            if self.click > 0.001 {
                self.click *= 0.985;
                extra += if us >> 9 & 1 == 0 { self.click } else { -self.click };
            }
            self.psg.step(extra);
            if us % 20_000 < 8 {
                self.type_next();
            }
        }
    }

    // MARK: Typing

    /// Types text as if at the keyboard. A \u{1} waits half a second.
    pub fn type_text(&mut self, t: &str) {
        for c in t.chars() {
            let b = match c {
                '\r' => continue,
                '£' => 0xA3,
                '↑' => b'^',
                '‘' | '’' => b'\'',
                '“' | '”' => b'"',
                '–' | '—' => b'-',
                c if (c as u32) < 128 => c as u8,
                _ => continue,
            };
            self.typing.push_back(b);
        }
    }
    pub fn is_typing(&self) -> bool {
        !self.typing.is_empty() || self.typed != [0; 10] || self.type_wait > 0
    }
    pub fn stop_typing(&mut self) {
        self.typing.clear();
        self.type_wait = 0;
        self.typed = [0; 10];
    }

    /// SHIFT goes down before its key and up after it, or the firmware could look in between.
    fn type_next(&mut self) {
        if self.type_wait > 0 {
            self.type_wait -= 1;
            match self.type_wait {
                5 if !self.type_pause => self.typed[self.type_key as usize >> 4] |= 1 << (self.type_key & 7),
                3 => self.typed[self.type_key as usize >> 4] &= !(1 << (self.type_key & 7)),
                2 => self.typed = [0; 10],
                _ => {}
            }
            return;
        }
        let Some(c) = self.typing.pop_front() else {
            return;
        };
        if c == 1 {
            self.type_wait = 25;
            self.type_pause = true;
            self.typed = [0; 10];
            return;
        }
        let Some((key, shift, control)) = keys::for_character(c) else { return };
        if shift {
            self.typed[2] |= 1 << 5;
        }
        if control {
            self.typed[2] |= 1 << 7;
        }
        (self.type_key, self.type_pause) = (key, false);
        self.type_wait = 6;
        if !shift && !control {
            self.type_wait = 5;
            self.typed[key as usize >> 4] |= 1 << (key & 7);
        }
    }

    // MARK: Memory

    fn remap(&mut self) {
        let extra = (self.ram.len() - 0x10000) / 0x10000;
        let c = self.ram_config;
        self.banks = [0, 1, 2, 3];
        if extra == 0 {
            return;
        }
        let base = 4 + (c as usize >> 3 & 7) % extra * 4;
        match c & 7 {
            0 => {}
            1 => self.banks[3] = base + 3,
            2 => self.banks = [base, base + 1, base + 2, base + 3],
            3 => {
                self.banks[1] = 3;
                self.banks[3] = base + 3;
            }
            n => self.banks[1] = base + n as usize - 4,
        }
    }

    fn upper(&self) -> &[u8] {
        self.rom(self.rom_select)
    }
    /// The ROM that answers in a slot: BASIC, if there isn't one.
    pub fn rom(&self, slot: u8) -> &[u8] {
        if slot == 7 && self.hardware.disc {
            if let Some(r) = &self.amsdos {
                return r;
            }
        }
        match self.hardware.roms.get(slot as usize) {
            Some(Some(r)) if slot > 0 => r,
            _ => match &self.hardware.roms[0] {
                Some(r) => r,
                None => &self.basic,
            },
        }
    }

    #[inline(always)]
    pub fn peek(&self, a: u16) -> u8 {
        let at = a as usize;
        match at >> 14 {
            0 if self.rmr & 4 == 0 => self.os[at],
            3 if self.rmr & 8 == 0 => self.upper()[at & 0x3FFF],
            b => self.ram[self.banks[b] * BANK + (at & 0x3FFF)],
        }
    }
    /// Whether an address is ROM just now, and which: 0 none, 1 the lower, 2 the upper.
    pub fn is_rom(&self, a: u16) -> u8 {
        match a >> 14 {
            0 if self.rmr & 4 == 0 => 1,
            3 if self.rmr & 8 == 0 => 2,
            _ => 0,
        }
    }
    /// Changes memory: the RAM under a ROM, as the CPU does.
    #[inline(always)]
    pub fn poke(&mut self, a: u16, v: u8) {
        let at = a as usize;
        self.ram[self.banks[at >> 14] * BANK + (at & 0x3FFF)] = v;
    }

    /// Any memory there is: 0 to &FFFF as the CPU sees it, &10000 up all the RAM, &100000 up the OS and then each upper ROM.
    pub fn peek_any(&self, a: u32) -> u8 {
        match a {
            0..=0xFFFF => self.peek(a as u16),
            0x10_0000..=0x10_3FFF => self.os[a as usize & 0x3FFF],
            0x10_4000..=0x14_3FFF => self.rom(((a - 0x10_4000) >> 14) as u8)[a as usize & 0x3FFF],
            _ => self.ram.get(a as usize - 0x10000).copied().unwrap_or(0xFF),
        }
    }
    pub fn poke_any(&mut self, a: u32, v: u8) -> bool {
        if a < 0x10000 {
            self.poke(a as u16, v);
            return true;
        }
        match self.ram.get_mut(a as usize - 0x10000) {
            Some(b) => *b = v,
            None => return false,
        }
        true
    }

    // MARK: Ports

    fn keyboard(&self) -> u8 {
        let row = (self.ppi.c & 15) as usize;
        !(self.keys.get(row).copied().unwrap_or(0) | self.typed.get(row).copied().unwrap_or(0))
    }

    fn psg_control(&mut self) {
        match self.ppi.c >> 6 {
            2 => self.psg.write(self.ppi.a),
            3 => self.psg.selected = self.ppi.a & 15,
            _ => {}
        }
    }

    fn ppi_write(&mut self, port: u16, v: u8) {
        match port >> 8 & 3 {
            0 => {
                self.ppi.a = v;
                self.psg_control();
            }
            1 => self.ppi.b = v,
            2 => self.set_port_c(v),
            _ if v & 0x80 != 0 => {
                self.ppi.control = v;
                (self.ppi.a, self.ppi.b) = (0, 0);
                self.set_port_c(0);
            }
            _ => {
                let bit = 1 << (v >> 1 & 7);
                self.set_port_c(if v & 1 != 0 { self.ppi.c | bit } else { self.ppi.c & !bit });
            }
        }
    }

    fn set_port_c(&mut self, v: u8) {
        let was = std::mem::replace(&mut self.ppi.c, v);
        if (was ^ v) & 0xC0 != 0 {
            self.psg_control();
        }
        if (was ^ v) & 0x10 != 0 {
            self.tape.set_motor(self.now, v & 0x10 != 0);
        }
        if (was ^ v) & 0x20 != 0 {
            self.tape.write(self.now, v & 0x20 != 0);
        }
    }

    fn ppi_read(&mut self, port: u16) -> u8 {
        match port >> 8 & 3 {
            0 if self.ppi.control & 0x10 == 0 => self.ppi.a,
            0 if self.ppi.c >> 6 == 1 => self.psg.read(self.keyboard()),
            0 => 0xFF,
            1 if self.ppi.control & 2 == 0 => self.ppi.b,
            1 => {
                self.tape.run(self.now);
                if self.tape.running() {
                    self.tape.heard += 1;
                }
                self.video.crtc.vsync as u8 | (self.hardware.maker & 7) << 1 | 0x10 | 0x20 | (!self.hardware.printer as u8) << 6 | (self.tape.running() && self.tape.level) as u8 * 0x80
            }
            2 => self.ppi.c,
            _ => 0xFF,
        }
    }

    fn port_write(&mut self, port: u16, v: u8) {
        if port & 0xC000 == 0x4000 {
            let g = &mut self.video;
            match v >> 6 {
                0 => g.pen = if v & 16 != 0 { 16 } else { v & 15 },
                1 => g.palette[g.pen as usize] = v & 31,
                2 => {
                    self.rmr = v;
                    g.next_mode = v & 3;
                    if v & 16 != 0 {
                        (g.count, g.interrupt) = (0, false);
                    }
                }
                _ => {
                    self.ram_config = v & 0x3F;
                    self.remap();
                }
            }
        }
        if port & 0x4000 == 0 {
            match port >> 8 & 3 {
                0 => self.video.crtc.selected = v,
                1 => self.video.crtc.write(v),
                _ => {}
            }
        }
        if port & 0x2000 == 0 {
            self.rom_select = v;
        }
        if port & 0x1000 == 0 {
            // The strobe's the top bit.
            if v & 0x80 != 0 && self.printer & 0x80 == 0 && self.hardware.printer {
                self.printed.push(v & 0x7F);
                self.printed_total += 1;
                if self.printed.len() > 1 << 20 {
                    self.printed.drain(..1 << 19);
                }
            }
            self.printer = v;
        }
        if port & 0x0800 == 0 {
            self.ppi_write(port, v);
        }
        if port & 0x0480 == 0 && self.hardware.disc {
            match port & 0x101 {
                0x101 => self.fdc.write(self.now, v),
                0 | 1 => self.fdc.set_motor(self.now, v & 1 != 0),
                _ => {}
            }
        }
    }

    fn port_read(&mut self, port: u16) -> u8 {
        let mut v = 0xFF;
        if port & 0x4000 == 0 {
            match port >> 8 & 3 {
                2 => v &= self.video.crtc.status(),
                3 => v &= self.video.crtc.read(),
                _ => {}
            }
        }
        if port & 0x0800 == 0 {
            v &= self.ppi_read(port);
        }
        if port & 0x0480 == 0 && self.hardware.disc {
            match port & 0x101 {
                0x100 => v &= self.fdc.status(self.now),
                0x101 => v &= self.fdc.read(self.now),
                _ => {}
            }
        }
        v
    }

    pub fn ppi_state(&self) -> [u8; 4] {
        [self.ppi.a, self.ppi.b, self.ppi.c, self.ppi.control]
    }
    pub fn set_ppi_state(&mut self, s: [u8; 4]) {
        self.ppi = Ppi { a: s[0], b: s[1], c: s[2], control: s[3] };
    }

    #[inline(never)]
    fn note(&mut self, address: u16, value: u8, was: u8, write: bool, io: bool) {
        if let Some(w) = &mut self.watch {
            let bit = if write { WATCH_WRITE } else { WATCH_READ };
            if if io { w.io } else { w.marks[address as usize] & bit != 0 } {
                w.hits.push(Access { address, value, was, write, io });
            }
        }
    }
}

impl z80::Bus for Bus {
    #[inline(always)]
    fn fetch(&mut self, a: u16) -> u8 {
        self.align(1);
        let v = self.peek(a);
        self.advance(3);
        v
    }
    #[inline(always)]
    fn read(&mut self, a: u16) -> u8 {
        self.align(1);
        let v = self.peek(a);
        if self.watch.is_some() {
            self.note(a, v, v, false, false);
        }
        self.advance(2);
        v
    }
    #[inline(always)]
    fn write(&mut self, a: u16, v: u8) {
        self.align(1);
        if self.watch.is_some() {
            self.note(a, v, self.peek(a), true, false);
        }
        self.poke(a, v);
        self.advance(2);
    }
    fn input(&mut self, port: u16) -> u8 {
        self.align(2);
        let v = self.port_read(port);
        if self.watch.is_some() {
            self.note(port, v, v, false, true);
        }
        self.advance(2);
        v
    }
    fn output(&mut self, port: u16, v: u8) {
        self.align(2);
        if self.watch.is_some() {
            self.note(port, v, v, true, true);
        }
        self.port_write(port, v);
        self.advance(2);
    }
    fn acknowledge(&mut self) -> u8 {
        self.align(3);
        self.video.acknowledge();
        self.advance(4);
        0xFF
    }
    #[inline(always)]
    fn idle(&mut self, t: u32) {
        self.advance(t);
    }
    #[inline(always)]
    fn interrupting(&self) -> bool {
        self.video.interrupt
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Stop {
    /// It ran for as long as it was asked.
    Done,
    Frame,
    Debugger,
}

pub struct Cpc {
    pub cpu: Z80,
    pub bus: Bus,
}

const MAGIC: &[u8; 8] = b"MACCPC\x01\x00";

impl Cpc {
    /// `firmware` is the OS and BASIC, 32K; `amsdos` the disc interface's 16K.
    pub fn new(firmware: &[u8], amsdos: Option<&[u8]>) -> Result<Cpc, String> {
        if firmware.len() != 0x8000 {
            return Err("The CPC’s ROMs should be 32K: the operating system, then BASIC.".into());
        }
        let amsdos = match amsdos {
            Some(a) if a.len() != BANK => return Err("AMSDOS’s ROM should be 16K.".into()),
            a => a.map(|a| Arc::new(a.to_vec())),
        };
        let mut c = Cpc { cpu: Z80::default(), bus: Bus::new(Arc::new(firmware[..BANK].to_vec()), Arc::new(firmware[BANK..].to_vec()), amsdos) };
        c.power_cycle();
        Ok(c)
    }

    /// Off and on again: memory's forgotten.
    pub fn power_cycle(&mut self) {
        self.bus.ram = vec![0; 0x10000 + self.bus.hardware.extra * 1024];
        self.reset();
    }
    pub fn reset(&mut self) {
        self.bus.reset();
        self.cpu.reset();
    }

    pub fn set_hardware(&mut self, h: Hardware) {
        self.bus.hardware = h;
        self.power_cycle();
    }

    #[inline(always)]
    pub fn step(&mut self) {
        self.cpu.step(&mut self.bus);
    }

    /// Runs until a time, or until a frame ends if asked.
    pub fn run(&mut self, target: u64, frame: bool) -> Stop {
        while self.bus.now < target {
            self.cpu.step(&mut self.bus);
            if self.bus.video.frame_ready {
                self.bus.video.frame_ready = false;
                if frame {
                    return Stop::Frame;
                }
            }
        }
        Stop::Done
    }

    pub fn seconds(&self) -> f64 {
        self.bus.now as f64 / HZ as f64
    }
    /// Waiting on something slow that nobody would mind hurrying: a tape, or typing.
    pub fn is_loading(&self) -> bool {
        self.bus.tape.running() || self.bus.is_typing()
    }

    // MARK: Tapes and discs

    pub fn insert_tape(&mut self, t: Option<Arc<Tape>>) {
        let now = self.bus.now;
        self.bus.tape.run(now);
        self.bus.tape.insert(t);
    }
    pub fn insert_disc(&mut self, drive: usize, d: Option<Arc<Disc>>) {
        self.bus.fdc.drives[drive & 1].disc = d;
    }

    // MARK: States

    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        let b = &mut self.bus;
        b.now.sync(s);
        s.vec(&mut b.ram, 1 << 20);
        b.rmr.sync(s);
        b.ram_config.sync(s);
        b.rom_select.sync(s);
        b.video.sync(s);
        b.psg.sync(s);
        b.ppi.sync(s);
        b.tape.sync(s);
        b.fdc.sync(s);
        b.keys.sync(s);
        b.typed.sync(s);
        s.deque(&mut b.typing, 1 << 20);
        b.type_wait.sync(s);
        b.type_key.sync(s);
        b.type_pause.sync(s);
        b.printer.sync(s);
        b.hardware.disc.sync(s);
        b.hardware.crtc.sync(s);
        b.hardware.maker.sync(s);
        b.hardware.printer.sync(s);
    }

    pub fn save_state(&mut self) -> Vec<u8> {
        let mut s = State::saver();
        s.bytes(&mut MAGIC.clone());
        self.sync(&mut s);
        s.finish()
    }

    pub fn load_state(&mut self, d: &[u8]) -> Result<(), String> {
        if !d.starts_with(MAGIC) {
            return Err(if d.starts_with(b"MACCPC") { "That state’s from another version of MacCPC." } else { "That isn’t a MacCPC state." }.into());
        }
        // A damaged one shouldn't leave the machine half changed.
        let before = self.save_state();
        let ok = self.restore(&d[8..]);
        if !ok {
            self.restore(&before[8..]);
            return Err("That state’s damaged.".into());
        }
        Ok(())
    }
    fn restore(&mut self, d: &[u8]) -> bool {
        let mut s = State::loader(d);
        self.sync(&mut s);
        let v = &self.bus.video;
        let n = self.bus.ram.len();
        let ok = s.complete() && n >= 0x10000 && n % 0x10000 == 0 && v.raster.len() == crate::video::WIDTH * crate::video::HEIGHT && v.pen <= 16;
        if !ok {
            self.bus.ram.resize(0x10000, 0);
            self.bus.video.raster.resize(crate::video::WIDTH * crate::video::HEIGHT, 0);
            self.bus.video.pen &= 15;
        }
        self.bus.hardware.extra = (self.bus.ram.len() - 0x10000) / 1024;
        self.bus.remap();
        self.bus.video.frame_ready = false;
        self.bus.video.compose();
        ok
    }

    // MARK: SNA snapshots

    pub fn load_sna(&mut self, d: &[u8]) -> Result<(), String> {
        if d.len() < 0x100 || !d.starts_with(b"MV - SNA") {
            return Err("That isn’t a CPC snapshot.".into());
        }
        let word = |i: usize| u16::from_le_bytes([d[i], d[i + 1]]);
        let dump = word(0x6B) as usize * 1024;
        let mut ram = d[0x100..].get(..dump).unwrap_or(&d[0x100..]).to_vec();
        // Version 3 can have its memory in compressed chunks instead.
        let mut at = 0x100 + dump.min(d.len() - 0x100);
        while d[0x10] >= 3 && at + 8 <= d.len() {
            let n = u32::from_le_bytes(d[at + 4..at + 8].try_into().unwrap()) as usize;
            let body = d.get(at + 8..at + 8 + n).ok_or("That snapshot’s damaged.")?;
            if d[at..].starts_with(b"MEM") && d[at + 3].is_ascii_digit() {
                let bank = (d[at + 3] - b'0') as usize;
                if ram.len() < (bank + 1) * 0x10000 {
                    ram.resize((bank + 1) * 0x10000, 0);
                }
                let out = &mut ram[bank * 0x10000..][..0x10000];
                if n == 0x10000 {
                    out.copy_from_slice(body);
                } else {
                    let (mut i, mut o) = (0, 0);
                    while i < body.len() && o < out.len() {
                        if body[i] == 0xE5 && i + 1 < body.len() {
                            if body[i + 1] == 0 {
                                out[o] = 0xE5;
                                o += 1;
                                i += 2;
                            } else {
                                let c = body[i + 1] as usize;
                                let v = body.get(i + 2).copied().unwrap_or(0);
                                let end = (o + c).min(out.len());
                                out[o..end].fill(v);
                                o = end;
                                i += 3;
                            }
                        } else {
                            out[o] = body[i];
                            o += 1;
                            i += 1;
                        }
                    }
                }
            }
            at += 8 + n;
        }
        if ram.len() < 0x10000 {
            return Err("That snapshot has no memory in it.".into());
        }
        let blocks = match ram.len().div_ceil(0x10000) - 1 {
            0 => 0,
            1 => 64,
            2..=4 => 256,
            _ => 512,
        };
        ram.resize(0x10000 + blocks * 1024, 0);
        self.bus.hardware.extra = self.bus.hardware.extra.max(blocks);
        ram.resize(0x10000 + self.bus.hardware.extra * 1024, 0);
        self.reset();
        self.bus.ram = ram;
        let c = &mut self.cpu;
        c.r = [d[0x14], d[0x13], d[0x16], d[0x15], d[0x18], d[0x17], d[0x11], d[0x12]];
        c.alt = [d[0x29], d[0x28], d[0x2B], d[0x2A], d[0x2D], d[0x2C], d[0x26], d[0x27]];
        (c.refresh, c.i, c.iff1, c.iff2, c.im) = (d[0x19], d[0x1A], d[0x1B] & 1 != 0, d[0x1C] & 1 != 0, d[0x25] & 3);
        (c.ix, c.iy, c.sp, c.pc) = (word(0x1D), word(0x1F), word(0x21), word(0x23));
        let b = &mut self.bus;
        b.video.pen = (d[0x2E] & 31).min(16);
        for i in 0..17 {
            b.video.palette[i] = d[0x2F + i] & 31;
        }
        (b.rmr, b.video.mode, b.video.next_mode) = (d[0x40], d[0x40] & 3, d[0x40] & 3);
        b.ram_config = d[0x41] & 0x3F;
        b.remap();
        for i in 0..18 {
            b.video.crtc.selected = i as u8;
            b.video.crtc.write(d[0x43 + i]);
        }
        b.video.crtc.selected = d[0x42];
        b.rom_select = d[0x55];
        b.ppi = Ppi { a: d[0x56], b: d[0x57], c: d[0x58], control: d[0x59] | 0x80 };
        b.tape.set_motor(b.now, d[0x58] & 0x10 != 0);
        for i in 0..16 {
            b.psg.selected = i as u8;
            b.psg.write(d[0x5B + i]);
        }
        b.psg.selected = d[0x5A] & 15;
        Ok(())
    }

    pub fn save_sna(&self) -> Vec<u8> {
        let mut d = vec![0u8; 0x100];
        let (c, b) = (&self.cpu, &self.bus);
        d[..8].copy_from_slice(b"MV - SNA");
        d[0x10] = 2;
        for (at, r) in [(0x11, 6), (0x12, 7), (0x13, 1), (0x14, 0), (0x15, 3), (0x16, 2), (0x17, 5), (0x18, 4)] {
            d[at] = c.r[r];
            d[at + 0x15] = c.alt[r];
        }
        (d[0x19], d[0x1A], d[0x1B], d[0x1C], d[0x25]) = (c.refresh, c.i, c.iff1 as u8, c.iff2 as u8, c.im);
        for (at, v) in [(0x1D, c.ix), (0x1F, c.iy), (0x21, c.sp), (0x23, c.pc), (0x6B, (b.ram.len() / 1024).min(128) as u16)] {
            d[at..at + 2].copy_from_slice(&v.to_le_bytes());
        }
        d[0x2E] = b.video.pen;
        d[0x2F..0x40].copy_from_slice(&b.video.palette);
        (d[0x40], d[0x41], d[0x42]) = (b.rmr & !3 | 0x80 | b.video.next_mode, b.ram_config, b.video.crtc.selected);
        d[0x43..0x55].copy_from_slice(&b.video.crtc.regs);
        (d[0x55], d[0x56], d[0x57], d[0x58], d[0x59]) = (b.rom_select, b.ppi.a, b.ppi.b, b.ppi.c, b.ppi.control);
        d[0x5A] = b.psg.selected;
        d[0x5B..0x6B].copy_from_slice(&b.psg.regs);
        d[0x6D] = 0;
        d.extend(&b.ram[..b.ram.len().min(0x20000)]);
        d
    }
}
