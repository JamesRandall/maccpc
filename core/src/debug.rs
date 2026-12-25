//! The debugger: breakpoints of every sort, stepping, tracing and profiling.
//! None of it changes what the machine does, only when it stops.

use crate::expr::{self, Scope};
use crate::machine::{Access, Bus, Cpc, Stop, Watch, WATCH_READ, WATCH_WRITE};
use crate::symbols::Symbols;
use crate::z80::Z80;
use crate::{basic, disasm, z80};
use std::collections::VecDeque;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Execute,
    Read,
    Write,
    Access,
    /// A port's read or written. `length` is which of its address bits have to match.
    In,
    Out,
    /// The CPU takes an interrupt.
    Interrupt,
    /// BASIC gets to a line; `address` is its number.
    Basic,
}
pub const KINDS: [(&str, Kind); 8] = [
    ("execute", Kind::Execute), ("read", Kind::Read), ("write", Kind::Write), ("access", Kind::Access),
    ("in", Kind::In), ("out", Kind::Out), ("interrupt", Kind::Interrupt), ("basic", Kind::Basic),
];

#[derive(Clone, Debug)]
pub struct Breakpoint {
    pub id: u32,
    pub kind: Kind,
    pub address: u32,
    pub length: u32,
    /// Only when this is true (if it isn't empty).
    pub condition: String,
    /// Write this to the log, and carry on.
    pub log: String,
    /// Let it pass this many times first.
    pub ignore: u32,
    pub hits: u32,
    pub enabled: bool,
}

/// What a step is waiting for.
#[derive(Clone, PartialEq, Debug)]
pub enum Goal {
    Instructions(u64),
    /// An address, with the stack at least this high (so not in a deeper call).
    At { pc: u16, sp: u16 },
    /// The stack above this: the call's returned.
    Out(u16),
    Frame(u64),
    /// A line of the picture, after a time.
    Scanline(u32, u64),
    Interrupt(u64),
    /// Another source line: `over` stays out of calls; `away` is where a call being stepped over returns to.
    Line { file: String, line: u32, over: bool, away: Option<(u16, u16)> },
    /// Another line of BASIC, or the same again, or that it's finished. The line, and the statement in it.
    Basic { line: u16, at: u16 },
}

#[derive(Clone, Debug, Default)]
pub struct Reason {
    /// "breakpoint" or "step".
    pub kind: String,
    pub text: String,
    pub breakpoint: Option<u32>,
}

#[derive(Clone, Copy)]
pub struct Traced {
    pub pc: u16,
    pub op: [u8; 4],
    pub at: u64,
    /// The registers after it.
    pub af: u16,
    pub bc: u16,
    pub de: u16,
    pub hl: u16,
    pub sp: u16,
}

pub struct LogLine {
    pub number: u64,
    pub at: u64,
    pub text: String,
}

pub struct Debugger {
    pub breakpoints: Vec<Breakpoint>,
    next_id: u32,
    /// Addresses with an execution breakpoint.
    marked: Vec<u64>,
    any_execute: bool,
    any_interrupt: bool,
    any_basic: bool,
    pub goal: Option<Goal>,
    pub reason: Option<Reason>,
    /// Don't stop at the instruction execution's resuming from (the time it was at).
    pub pass: u64,
    pub trace_on: bool,
    pub trace: VecDeque<Traced>,
    pub trace_size: usize,
    /// T states spent on, and times through, each address.
    pub profile_on: bool,
    pub cycles: Vec<u64>,
    pub counts: Vec<u32>,
    pub log: VecDeque<LogLine>,
    pub log_total: u64,
}

impl Default for Debugger {
    fn default() -> Self {
        Debugger {
            breakpoints: vec![], next_id: 1, marked: vec![0; 1024], any_execute: false, any_interrupt: false, any_basic: false, goal: None, reason: None,
            pass: u64::MAX, trace_on: false, trace: VecDeque::new(), trace_size: 1 << 16, profile_on: false, cycles: vec![], counts: vec![], log: VecDeque::new(), log_total: 0,
        }
    }
}

/// Registers, symbols and memory, for expressions.
pub struct View<'a> {
    pub c: &'a Cpc,
    pub symbols: &'a Symbols,
}
impl Scope for View<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        register(self.c, n).map(i64::from).or_else(|| self.symbols.address(n).map(i64::from))
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        (0..bytes).fold(0, |v, i| v | (self.c.bus.peek_any(a.wrapping_add(i)) as u32) << (8 * i))
    }
}

const PAIRS: [(&str, usize, usize); 4] = [("bc", z80::B, z80::C), ("de", z80::D, z80::E), ("hl", z80::H, z80::L), ("af", z80::A, z80::F)];

fn slot(n: &str) -> Option<usize> {
    Some(match n {
        "a" => z80::A,
        "f" => z80::F,
        "b" => z80::B,
        "c" => z80::C,
        "d" => z80::D,
        "e" => z80::E,
        "h" => z80::H,
        "l" => z80::L,
        _ => return None,
    })
}

/// A register's value, or something else about the machine.
pub fn register(c: &Cpc, n: &str) -> Option<u32> {
    let l = n.to_lowercase();
    let (l, set) = match l.strip_suffix('\'') {
        Some(l) => (l, &c.cpu.alt),
        None => (l.as_str(), &c.cpu.r),
    };
    if let Some(i) = slot(l) {
        return Some(set[i] as u32);
    }
    if let Some(p) = PAIRS.iter().find(|p| p.0 == l) {
        return Some((set[p.1] as u32) << 8 | set[p.2] as u32);
    }
    if n.ends_with('\'') {
        return None;
    }
    let z = &c.cpu;
    let flag = |b: u8| (z.r[z80::F] & b != 0) as u32;
    Some(match l {
        "ix" => z.ix as u32,
        "iy" => z.iy as u32,
        "ixh" => z.ix as u32 >> 8,
        "ixl" => z.ix as u32 & 255,
        "iyh" => z.iy as u32 >> 8,
        "iyl" => z.iy as u32 & 255,
        "sp" => z.sp as u32,
        "pc" | "$" => z.pc as u32,
        "i" => z.i as u32,
        "r" => z.refresh as u32,
        "im" => z.im as u32,
        "iff" => z.iff1 as u32,
        "carry" => flag(z80::CF),
        "zero" => flag(z80::ZF),
        "sign" => flag(z80::SF),
        "parity" => flag(z80::PF),
        "frame" => c.bus.video.frame_number as u32,
        "scanline" => c.bus.video.crtc.scanline(),
        "mode" => c.bus.video.mode as u32,
        "cycles" => c.bus.now as u32,
        "lowerrom" => (c.bus.rmr & 4 == 0) as u32,
        "upperrom" => (c.bus.rmr & 8 == 0) as u32,
        "rom" => c.bus.rom_select as u32,
        "basicline" => basic_line(c) as u32,
        _ => return None,
    })
}

pub fn set_register(z: &mut Z80, n: &str, v: u32) -> bool {
    let l = n.to_lowercase();
    let (l, set) = match l.strip_suffix('\'') {
        Some(l) => (l, &mut z.alt),
        None => (l.as_str(), &mut z.r),
    };
    if let Some(i) = slot(l) {
        set[i] = v as u8;
    } else if let Some(p) = PAIRS.iter().find(|p| p.0 == l) {
        (set[p.1], set[p.2]) = ((v >> 8) as u8, v as u8);
    } else {
        match l {
            "ix" => z.ix = v as u16,
            "iy" => z.iy = v as u16,
            "sp" => z.sp = v as u16,
            "pc" => (z.pc, z.halted) = (v as u16, false),
            "i" => z.i = v as u8,
            "r" => z.refresh = v as u8,
            "im" => z.im = v.min(2) as u8,
            "iff" => (z.iff1, z.iff2) = (v != 0, v != 0),
            _ => return false,
        }
    }
    true
}

/// The line BASIC's running, or 0.
pub fn basic_line(c: &Cpc) -> u16 {
    let word = |a: u16| u16::from_le_bytes([c.bus.ram[a as usize], c.bus.ram[a.wrapping_add(1) as usize]]);
    match word(basic::CURRENT) {
        0 => 0,
        a => word(a),
    }
}

/// If BASIC's about to run a statement: its line, and where it is.
#[inline(always)]
pub fn statement(c: &Cpc) -> Option<(u16, u16)> {
    // (BASIC 1.0's loop, where it notes where it's got to.)
    if c.cpu.pc != basic::STATEMENT || c.bus.is_rom(c.cpu.pc) != 2 || c.bus.peek(c.cpu.pc) != 0x22 {
        return None;
    }
    Some((basic_line(c), c.cpu.hl())).filter(|s| s.0 > 0)
}
/// If it's the first in its line, which.
fn starting(c: &Cpc) -> Option<u16> {
    let (l, at) = statement(c)?;
    let line = u16::from_le_bytes([c.bus.ram[basic::CURRENT as usize], c.bus.ram[basic::CURRENT as usize + 1]]);
    (at == line.wrapping_add(1)).then_some(l)
}

pub struct CallFrame {
    pub pc: u16,
    /// Where it was called, on the stack.
    pub sp: u16,
    /// What was called: 0 if it can't be told.
    pub function: u16,
}

/// The calls that led here: words on the stack that come just after a CALL or RST.
pub fn call_stack(c: &Cpc) -> Vec<CallFrame> {
    let word = |a: u16| u16::from_le_bytes([c.bus.peek(a), c.bus.peek(a.wrapping_add(1))]);
    let mut out = vec![CallFrame { pc: c.cpu.pc, sp: c.cpu.sp, function: 0 }];
    let mut sp = c.cpu.sp;
    for _ in 0..256 {
        // (The firmware's stack ends at &C000.)
        if sp >= 0xFFFE || (sp == 0xC000 && c.cpu.sp < 0xC000) || out.len() > 40 {
            break;
        }
        let ret = word(sp);
        let op = c.bus.peek(ret.wrapping_sub(3));
        let rst = c.bus.peek(ret.wrapping_sub(1));
        let called = if ret > 3 && (op == 0xCD || op & 0xC7 == 0xC4) {
            Some((3, word(ret.wrapping_sub(2))))
        } else if ret > 1 && rst & 0xC7 == 0xC7 && rst != 0xFF {
            Some((1, (rst & 0x38) as u16))
        } else {
            None
        };
        if let Some((n, function)) = called {
            out.last_mut().unwrap().function = function;
            out.push(CallFrame { pc: ret.wrapping_sub(n), sp, function: 0 });
            sp = sp.wrapping_add(2);
        } else {
            // (Things are pushed in pairs.)
            sp = sp.wrapping_add(2);
        }
    }
    out
}

impl Debugger {
    pub fn add(&mut self, kind: Kind, address: u32, length: u32) -> &mut Breakpoint {
        let id = self.next_id;
        self.next_id += 1;
        self.breakpoints.push(Breakpoint { id, kind, address, length: length.max(1), condition: String::new(), log: String::new(), ignore: 0, hits: 0, enabled: true });
        self.breakpoints.last_mut().unwrap()
    }

    /// Call after changing the breakpoints.
    pub fn refresh(&mut self, bus: &mut Bus) {
        self.marked.fill(0);
        (self.any_execute, self.any_interrupt, self.any_basic) = (false, false, false);
        let mut w = Watch { marks: vec![0; 0x10000], io: false, hits: vec![] };
        let mut any = false;
        for b in self.breakpoints.iter().filter(|b| b.enabled) {
            let bits = match b.kind {
                Kind::Execute => {
                    self.any_execute = true;
                    for a in b.address..b.address.saturating_add(b.length).min(0x10000) {
                        self.marked[a as usize / 64] |= 1 << (a % 64);
                    }
                    continue;
                }
                Kind::Interrupt => {
                    self.any_interrupt = true;
                    continue;
                }
                Kind::Basic => {
                    self.any_basic = true;
                    continue;
                }
                Kind::In | Kind::Out => {
                    (w.io, any) = (true, true);
                    continue;
                }
                Kind::Read => WATCH_READ,
                Kind::Write => WATCH_WRITE,
                Kind::Access => WATCH_READ | WATCH_WRITE,
            };
            any = true;
            for a in b.address..b.address.saturating_add(b.length).min(0x10000) {
                w.marks[a as usize] |= bits;
            }
        }
        bus.watch = any.then(|| Box::new(w));
    }

    pub fn active(&self, bus: &Bus) -> bool {
        self.any_execute || self.any_interrupt || self.any_basic || bus.watch.is_some() || self.goal.is_some() || self.trace_on || self.profile_on
    }

    pub fn set_profile(&mut self, on: bool) {
        self.profile_on = on;
        if on && self.cycles.is_empty() {
            self.clear_profile();
        }
    }
    pub fn clear_profile(&mut self) {
        self.cycles = vec![0; 0x10000];
        self.counts = vec![0; 0x10000];
    }

    pub fn write_log(&mut self, at: u64, text: String) {
        self.log_total += 1;
        self.log.push_back(LogLine { number: self.log_total, at, text });
        if self.log.len() > 10_000 {
            self.log.pop_front();
        }
    }

    /// `Cpc::run`, watching.
    pub fn run(&mut self, c: &mut Cpc, target: u64, frame: bool, symbols: &Symbols) -> Stop {
        self.reason = None;
        while c.bus.now < target {
            if c.bus.now != self.pass {
                if let Some(r) = self.before(c, symbols) {
                    self.reason = Some(r);
                    self.goal = None;
                    return Stop::Debugger;
                }
            }
            if self.step(c, symbols) {
                self.goal = None;
                return Stop::Debugger;
            }
            if c.bus.video.frame_ready {
                c.bus.video.frame_ready = false;
                if matches!(self.goal, Some(Goal::Frame(n)) if c.bus.video.frame_number >= n) {
                    return self.reached("a frame");
                }
                if frame {
                    return Stop::Frame;
                }
            }
            if matches!(self.goal, Some(Goal::Scanline(line, after)) if c.bus.now > after && c.bus.video.crtc.scanline() == line) {
                return self.reached("a scanline");
            }
        }
        Stop::Done
    }

    fn reached(&mut self, what: &str) -> Stop {
        self.goal = None;
        self.reason = Some(stepped(&format!("Stepped to {what}.")));
        Stop::Debugger
    }

    /// One instruction, recorded. True if something in it should stop the machine.
    fn step(&mut self, c: &mut Cpc, symbols: &Symbols) -> bool {
        let (pc, at, sp) = (c.cpu.pc, c.bus.now, c.cpu.sp);
        let interrupts = c.cpu.interrupts;
        let op = [0u16, 1, 2, 3].map(|i| c.bus.peek(pc.wrapping_add(i)));
        c.step();
        let ran = c.cpu.interrupts == interrupts;
        if self.profile_on && ran {
            self.cycles[pc as usize] += c.bus.now - at;
            self.counts[pc as usize] = self.counts[pc as usize].saturating_add(1);
        }
        if self.trace_on && ran {
            if self.trace.len() >= self.trace_size {
                self.trace.pop_front();
            }
            let z = &c.cpu;
            self.trace.push_back(Traced { pc, op, at, af: z.af(), bc: z.bc(), de: z.de(), hl: z.hl(), sp: z.sp });
        }
        if c.bus.watch.as_ref().is_some_and(|w| !w.hits.is_empty()) {
            let hits = std::mem::take(&mut c.bus.watch.as_mut().unwrap().hits);
            for h in hits {
                if let Some(r) = self.watched(c, symbols, pc, &h) {
                    self.reason = Some(r);
                    return true;
                }
            }
        }
        if self.any_interrupt && !ran {
            for n in 0..self.breakpoints.len() {
                if self.breakpoints[n].enabled && self.breakpoints[n].kind == Kind::Interrupt {
                    if let Some(r) = self.hit(n, c, symbols, &format!("Interrupted {}", symbols.name(pc))) {
                        self.reason = Some(r);
                        return true;
                    }
                }
            }
        }
        match &mut self.goal {
            Some(Goal::Instructions(n)) => {
                *n = n.saturating_sub(1);
                if *n == 0 {
                    self.reason = Some(stepped("Stepped."));
                    return true;
                }
            }
            Some(Goal::Out(slot)) if ran && c.cpu.sp > *slot => {
                self.reason = Some(stepped("Stepped out."));
                return true;
            }
            Some(Goal::Interrupt(n)) if c.cpu.interrupts > *n => {
                self.reason = Some(stepped("Stepped to an interrupt."));
                return true;
            }
            Some(Goal::Line { over: true, away: away @ None, .. }) if ran => {
                let i = disasm::disassemble(0, &|a| op[a as usize & 3], &|_| None);
                if i.is_call && c.cpu.pc != pc.wrapping_add(i.bytes.len() as u16) {
                    *away = Some((pc.wrapping_add(i.bytes.len() as u16), sp));
                }
            }
            _ => {}
        }
        false
    }

    /// Whether to stop before the instruction at PC.
    #[inline(always)]
    fn before(&mut self, c: &mut Cpc, symbols: &Symbols) -> Option<Reason> {
        let pc = c.cpu.pc;
        match &mut self.goal {
            Some(Goal::At { pc: to, sp }) if pc == *to && c.cpu.sp >= *sp => return Some(stepped("Stepped.")),
            Some(Goal::Line { file, line, away, .. }) => {
                if away.is_some_and(|(to, sp)| pc == to && c.cpu.sp >= sp) {
                    *away = None;
                }
                if away.is_none() && symbols.line(pc).is_some_and(|(f, l)| l != *line || f != file) {
                    return Some(stepped("Stepped."));
                }
            }
            Some(Goal::Basic { line, at }) => {
                if basic_line(c) == 0 {
                    return Some(stepped("BASIC finished."));
                }
                if let Some((l, hl)) = statement(c) {
                    if l != *line || hl <= *at {
                        return Some(stepped(&format!("Stepped to line {l}.")));
                    }
                    *at = hl;
                }
            }
            _ => {}
        }
        if self.any_basic {
            if let Some(l) = starting(c) {
                for n in 0..self.breakpoints.len() {
                    let b = &self.breakpoints[n];
                    if b.enabled && b.kind == Kind::Basic && b.address == l as u32 {
                        if let Some(r) = self.hit(n, c, symbols, &format!("Reached line {l}")) {
                            return Some(r);
                        }
                    }
                }
            }
        }
        if self.any_execute && self.marked[pc as usize / 64] >> (pc % 64) & 1 != 0 {
            for n in 0..self.breakpoints.len() {
                let b = &self.breakpoints[n];
                if b.enabled && b.kind == Kind::Execute && (pc as u32).wrapping_sub(b.address) < b.length {
                    if let Some(r) = self.hit(n, c, symbols, &format!("Reached {}", symbols.name(pc))) {
                        return Some(r);
                    }
                }
            }
        }
        None
    }

    fn watched(&mut self, c: &Cpc, symbols: &Symbols, pc: u16, h: &Access) -> Option<Reason> {
        for n in 0..self.breakpoints.len() {
            if self.breakpoints[n].enabled && matches(&self.breakpoints[n], h) {
                if let Some(r) = self.hit(n, c, symbols, &tell(symbols, pc, h)) {
                    return Some(r);
                }
            }
        }
        None
    }

    /// A breakpoint's been met: whether it stops.
    fn hit(&mut self, n: usize, c: &Cpc, symbols: &Symbols, text: &str) -> Option<Reason> {
        let view = View { c, symbols };
        let b = &mut self.breakpoints[n];
        if !b.condition.is_empty() {
            match expr::eval(&b.condition, &view) {
                Ok(0) => return None,
                Ok(_) => {}
                Err(e) => return Some(Reason { kind: "breakpoint".into(), text: format!("{text}, but its condition doesn’t work: {e}"), breakpoint: Some(b.id) }),
            }
        }
        b.hits += 1;
        if b.hits <= b.ignore {
            return None;
        }
        if !b.log.is_empty() {
            let line = expr::format(&b.log, &view);
            self.write_log(c.bus.now, line);
            return None;
        }
        Some(Reason { kind: "breakpoint".into(), text: text.into(), breakpoint: Some(b.id) })
    }

    /// Whether a plain breakpoint would stop here: for running backwards, so nothing's counted or logged.
    /// `was` is the instruction just run.
    pub fn would_stop(&self, c: &mut Cpc, symbols: &Symbols, was: u16) -> Option<(u32, String)> {
        let hits = c.bus.watch.as_mut().map(|w| std::mem::take(&mut w.hits)).unwrap_or_default();
        let c = &*c;
        let pc = c.cpu.pc;
        let view = View { c, symbols };
        let ok = |b: &Breakpoint| b.enabled && b.log.is_empty() && (b.condition.is_empty() || expr::eval(&b.condition, &view).is_ok_and(|v| v != 0));
        for h in &hits {
            if let Some(b) = self.breakpoints.iter().find(|b| matches(b, h) && ok(b)) {
                return Some((b.id, tell(symbols, was, h)));
            }
        }
        if self.any_basic {
            if let Some(l) = starting(c) {
                if let Some(b) = self.breakpoints.iter().find(|b| b.kind == Kind::Basic && b.address == l as u32 && ok(b)) {
                    return Some((b.id, format!("Went back to line {l}")));
                }
            }
        }
        if self.any_execute && self.marked[pc as usize / 64] >> (pc % 64) & 1 != 0 {
            let here = |b: &&Breakpoint| b.kind == Kind::Execute && (pc as u32).wrapping_sub(b.address) < b.length;
            if let Some(b) = self.breakpoints.iter().filter(here).find(|b| ok(b)) {
                return Some((b.id, format!("Went back to {}", symbols.name(pc))));
            }
        }
        None
    }
}

fn stepped(t: &str) -> Reason {
    Reason { kind: "step".into(), text: t.into(), breakpoint: None }
}

fn matches(b: &Breakpoint, h: &Access) -> bool {
    let a = h.address as u32;
    match b.kind {
        Kind::In | Kind::Out if h.io => {
            // (A mask, if it isn't just one.)
            let mask = if b.length <= 1 { 0xFFFF } else { b.length };
            (b.kind == Kind::Out) == h.write && a & mask == b.address & mask
        }
        Kind::Read | Kind::Write | Kind::Access if !h.io => a.wrapping_sub(b.address) < b.length && (b.kind == Kind::Access || (b.kind == Kind::Write) == h.write),
        _ => false,
    }
}

fn tell(symbols: &Symbols, pc: u16, h: &Access) -> String {
    let from = symbols.name(pc);
    match (h.io, h.write) {
        (true, true) => format!("{from} wrote &{:02X} to port &{:04X} ({})", h.value, h.address, port(h.address)),
        (true, false) => format!("{from} read &{:02X} from port &{:04X} ({})", h.value, h.address, port(h.address)),
        (_, true) => format!("{from} wrote &{:02X} to {} (it was &{:02X})", h.value, symbols.name(h.address), h.was),
        _ => format!("{from} read &{:02X} from {}", h.value, symbols.name(h.address)),
    }
}

/// What answers at a port.
pub fn port(p: u16) -> &'static str {
    match p {
        p if p & 0xC000 == 0x4000 => "Gate Array",
        p if p & 0x4000 == 0 => "CRTC",
        p if p & 0x2000 == 0 => "ROM select",
        p if p & 0x1000 == 0 => "printer",
        p if p & 0x0800 == 0 => "PPI",
        p if p & 0x0480 == 0 && p & 0x100 == 0 => "disc motor",
        p if p & 0x0480 == 0 => "disc controller",
        _ => "expansion",
    }
}
