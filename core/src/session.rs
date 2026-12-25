//! A CPC with its debugger, its last minute, and its symbols: what an
//! app, an agent or the command line drives. Anything that isn't needed
//! every frame is a named command, in and out as JSON.

use crate::debug::{self, Breakpoint, Debugger, Goal, Kind, Reason, View, KINDS};
use crate::disc::Disc;
use crate::machine::{Cpc, Stop, HZ, MAKERS};
use crate::rewind::Rewinder;
use crate::symbols::Symbols;
use crate::tape::Tape;
use crate::{amsdos, asm, basic, disasm, expr, inspect, keys, video, zip};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::Arc;

struct Kept {
    state: Vec<u8>,
    discs: [Option<Arc<Disc>>; 2],
    tape: Option<Arc<Tape>>,
    at: u64,
}

pub struct Session {
    pub cpc: Cpc,
    pub debug: Debugger,
    pub rewind: Rewinder,
    pub symbols: Symbols,
    snapshots: BTreeMap<String, Kept>,
}

type Answer = Result<Value, String>;

/// Something to put in the machine, from a file.
enum Media {
    Tape(Tape),
    Disc(Disc),
    Snapshot(Vec<u8>),
    Basic(Vec<u8>),
    /// Where it goes, where it starts.
    Binary(u16, u16, Vec<u8>),
    Source,
}

impl Session {
    pub fn new(firmware: &[u8], amsdos: Option<&[u8]>) -> Result<Session, String> {
        Ok(Session { cpc: Cpc::new(firmware, amsdos)?, debug: Debugger::default(), rewind: Rewinder::default(), symbols: Symbols::default(), snapshots: BTreeMap::new() })
    }

    /// Runs for up to so many T states, or until a frame ends or the debugger stops it.
    pub fn run(&mut self, cycles: u64) -> Stop {
        let c = &mut self.cpc;
        self.rewind.truncate(c.bus.now);
        self.rewind.capture_if_due(c);
        let target = c.bus.now + cycles;
        if self.debug.active(&c.bus) {
            let stop = self.debug.run(c, target, true, &self.symbols);
            if stop == Stop::Debugger {
                // Going on from here doesn't stop here again.
                self.debug.pass = c.bus.now;
                // (What's been drawn so far.)
                c.bus.video.compose();
            }
            stop
        } else {
            c.run(target, true)
        }
    }

    pub fn input(&mut self, keys: [u8; 10]) {
        self.rewind.input(&mut self.cpc, keys);
    }

    /// Something from outside changed the machine: the past before it still leads up to it, but doesn't lead past it.
    fn changed(&mut self) {
        self.rewind.truncate(self.cpc.bus.now);
        self.rewind.capture(&mut self.cpc);
        self.debug.refresh(&mut self.cpc.bus);
    }
    /// It's a different machine now: there's no past.
    fn restarted(&mut self) {
        self.rewind.reset();
        self.debug.goal = None;
        self.debug.pass = u64::MAX;
        self.debug.trace.clear();
        self.debug.refresh(&mut self.cpc.bus);
    }

    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        self.cpc.load_state(data)?;
        self.restarted();
        Ok(())
    }

    pub fn peek(&self, a: u32, out: &mut [u8]) {
        for (i, b) in out.iter_mut().enumerate() {
            let at = a.wrapping_add(i as u32);
            // (Memory as the CPU sees it goes round.)
            *b = self.cpc.bus.peek_any(if a < 0x10000 { at & 0xFFFF } else { at });
        }
    }

    // MARK: Going back

    /// Steps back one instruction.
    fn back(&mut self) -> bool {
        let now = self.cpc.bus.now;
        let Some(from) = self.rewind.before(now) else { return false };
        let mut last = None;
        self.rewind.replay(&mut self.cpc, from, |c| {
            let there = c.bus.now >= now;
            if !there {
                last = Some(c.bus.now);
            }
            there
        });
        match last {
            Some(at) => self.go_to(at),
            None => {
                self.go_to(now);
                false
            }
        }
    }

    fn go_to(&mut self, at: u64) -> bool {
        let ok = self.rewind.go_to(&mut self.cpc, at);
        if ok {
            self.cpc.bus.video.compose();
            self.debug.pass = self.cpc.bus.now;
            self.debug.goal = None;
            self.debug.refresh(&mut self.cpc.bus);
        }
        ok
    }

    /// Runs backwards to the last time a breakpoint would have stopped it.
    fn reverse_continue(&mut self) -> Option<Reason> {
        let now = self.cpc.bus.now;
        let mut end = now;
        while let Some(from) = self.rewind.before(end) {
            let mut found = None;
            let (debug, symbols) = (&self.debug, &self.symbols);
            let mut was = 0;
            self.rewind.replay(&mut self.cpc, from, |c| {
                if c.bus.now >= end {
                    return true;
                }
                if let Some(hit) = debug.would_stop(c, symbols, was) {
                    found = Some((c.bus.now, hit));
                }
                was = c.cpu.pc;
                false
            });
            if let Some((at, (id, text))) = found {
                self.go_to(at);
                return Some(Reason { kind: "breakpoint".into(), text, breakpoint: Some(id) });
            }
            end = self.rewind.snapshots[from].at;
        }
        self.go_to(now);
        None
    }

    // MARK: Starting things

    /// Off and on, and through to BASIC's Ready.
    fn boot(&mut self) {
        self.cpc.power_cycle();
        self.cpc.bus.keys = [0; 10];
        let now = self.cpc.bus.now;
        self.cpc.run(now + HZ * 13 / 10, false);
        self.cpc.bus.psg.output.clear();
    }

    /// Puts code in memory and starts it: as CALL would, if BASIC can live alongside, or else as RUN does.
    fn start_code(&mut self, parts: &[(u16, &[u8])], entry: u16) {
        self.boot();
        let mut gentle = true;
        for (at, b) in parts {
            gentle &= b.is_empty() || *at >= 0x180 && *at as usize + b.len() <= 0xA600;
            for (i, v) in b.iter().enumerate() {
                self.cpc.bus.poke(at.wrapping_add(i as u16), *v);
            }
        }
        if gentle {
            self.cpc.bus.type_text(&format!("call &{entry:X}\n"));
        } else {
            let z = &mut self.cpc.cpu;
            z.set_pair(crate::z80::H, entry);
            z.r[crate::z80::C] = 0xFF;
            (z.pc, z.halted) = (0xBD16, false);
        }
    }

    /// Makes a program the one BASIC has.
    fn set_program(&mut self, p: &[u8]) {
        let b = &mut self.cpc.bus;
        let at = basic::PROGRAM as usize;
        b.ram[at..at + p.len()].copy_from_slice(p);
        let end = (at + p.len()) as u16;
        for w in [basic::END, basic::VARIABLES, basic::ARRAYS, basic::FREE] {
            b.ram[w as usize..][..2].copy_from_slice(&end.to_le_bytes());
        }
    }

    /// Works out what a file is, and puts it in: starting it if asked.
    fn open(&mut self, a: &Value) -> Answer {
        let path = text(a, "path")?;
        let start = a["start"].as_bool().unwrap_or(true);
        let drive = a["drive"].as_u64().unwrap_or(0).min(1) as usize;
        let (name, data) = read_media(path, a["member"].as_str())?;
        let mut answer = json!({"name": name, "started": start});
        match recognise(&name, &data)? {
            Media::Tape(t) => {
                answer = merge(inspect::tape(&t), answer);
                let t = Some(Arc::new(t));
                if start {
                    self.boot();
                    self.cpc.insert_tape(t);
                    if self.cpc.bus.hardware.disc {
                        self.cpc.bus.type_text("|tape\n");
                    }
                    // “Press PLAY then any key”.
                    self.cpc.bus.type_text("run\"\n\u{1} ");
                    self.restarted();
                } else {
                    self.cpc.insert_tape(t);
                    self.changed();
                }
            }
            Media::Disc(mut d) => {
                d.protected = flag(a, "protected");
                answer = merge(inspect::disc(&d), answer);
                let command = a["command"].as_str().map(String::from).or(amsdos::start_command(&d));
                let d = Some(Arc::new(d));
                if !self.cpc.bus.hardware.disc {
                    if !start {
                        return Err("There’s no disc drive plugged in: see the Hardware window.".into());
                    }
                    self.cpc.bus.hardware.disc = true;
                }
                if start {
                    self.boot();
                    self.cpc.insert_disc(drive, d);
                    match command {
                        Some(c) => {
                            if drive == 1 {
                                self.cpc.bus.type_text("|b\n");
                            }
                            self.cpc.bus.type_text(&format!("{c}\n"));
                        }
                        None => self.cpc.bus.type_text("cat\n"),
                    }
                    self.restarted();
                } else {
                    self.cpc.insert_disc(drive, d);
                    self.changed();
                }
            }
            Media::Snapshot(d) => {
                self.cpc.load_sna(&d)?;
                answer["kind"] = json!("snapshot");
                self.restarted();
            }
            Media::Basic(p) => {
                if p.len() > 0xA000 {
                    return Err("That program’s too big.".into());
                }
                self.boot();
                self.set_program(&p);
                if start {
                    self.cpc.bus.type_text("run\n");
                }
                answer["kind"] = json!("basic");
                answer["lines"] = json!(basic::list(&p).len());
                self.restarted();
            }
            Media::Binary(at, entry, b) => {
                self.start_code(&[(at, &b)], entry);
                answer = merge(json!({"kind": "binary", "load": at, "entry": entry, "length": b.len()}), answer);
                self.restarted();
            }
            Media::Source => {
                let p = asm::assemble_file(Path::new(path), &View { c: &self.cpc, symbols: &Symbols::default() })?;
                let entry = p.entry.ok_or("There’s no code in it.")?;
                let parts: Vec<(u16, &[u8])> = p.lines.iter().map(|l| (l.address, &l.bytes[..])).collect();
                self.start_code(&parts, entry);
                self.symbols.clear();
                self.symbols.take(&p);
                answer = merge(json!({"kind": "source", "entry": entry, "symbols": p.labels.len(), "bytes": parts.iter().map(|x| x.1.len()).sum::<usize>()}), answer);
                self.restarted();
                if flag(a, "stopAtStart") {
                    self.debug.goal = Some(Goal::At { pc: entry, sp: 0 });
                }
            }
        }
        Ok(answer)
    }

    // MARK: Commands

    pub fn command(&mut self, name: &str, a: &Value) -> Answer {
        let c = &mut self.cpc;
        match name {
            "status" => Ok(self.status()),
            "registers" => Ok(inspect::registers(c)),
            "hardware" => Ok(inspect::hardware(c)),
            "set_register" => {
                let v = self.number(a, "value")?;
                let n = text(a, "name")?;
                if !debug::set_register(&mut self.cpc.cpu, n, v) {
                    return Err(format!("There’s no register called “{n}”."));
                }
                self.changed();
                Ok(json!({"name": n, "value": v}))
            }
            "peek" => {
                let at = self.number(a, "address")?;
                let n = (self.number_or(a, "length", 256)? as usize).min(1 << 20);
                let mut b = vec![0; n];
                self.peek(at, &mut b);
                Ok(json!({"address": at, "hex": hex(&b)}))
            }
            "poke" => {
                let at = self.number(a, "address")?;
                let b = self.bytes(a)?;
                if !self.write(at, &b) {
                    return Err("There’s no memory there that can be changed.".into());
                }
                Ok(json!({"address": at, "written": b.len()}))
            }
            "search" => self.search(a),
            "disassemble" => self.disassemble(a),
            "assemble" => {
                let at = self.number(a, "address")? as u16;
                let p = asm::assemble(text(a, "source")?, at, &View { c: &self.cpc, symbols: &self.symbols })?;
                let out: Vec<Value> = p.lines.iter().map(|l| json!({"address": l.address, "hex": hex(&l.bytes), "source": l.source})).collect();
                let write = flag(a, "write");
                if write {
                    for l in &p.lines {
                        for (i, b) in l.bytes.iter().enumerate() {
                            self.cpc.bus.poke(l.address.wrapping_add(i as u16), *b);
                        }
                    }
                    for (n, at) in &p.labels {
                        self.symbols.add(n, *at);
                    }
                    self.changed();
                }
                let bytes: usize = p.lines.iter().map(|l| l.bytes.len()).sum();
                Ok(json!({"lines": out, "labels": p.labels.iter().map(|l| (l.0.clone(), json!(l.1))).collect::<serde_json::Map<_, _>>(), "bytes": bytes, "written": write}))
            }
            "evaluate" => {
                let v = expr::eval(text(a, "expression")?, &View { c, symbols: &self.symbols })? as u32;
                Ok(json!({"value": v, "signed": if v < 0x10000 { v as u16 as i16 as i32 } else { v as i32 }, "symbol": if v < 0x10000 { self.symbols.describe(v as u16) } else { None }}))
            }
            "call_stack" => {
                let frames = debug::call_stack(c);
                Ok(frames.iter().map(|f| {
                    let l = self.symbols.line(f.pc);
                    json!({"pc": f.pc, "sp": f.sp, "function": f.function, "called": if f.function > 0 { self.symbols.name(f.function) } else { String::new() }, "name": self.symbols.describe(f.pc), "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
                }).collect())
            }
            "breakpoints" => Ok(self.debug.breakpoints.iter().map(|b| self.describe(b)).collect()),
            "add_breakpoint" => self.add_breakpoint(a),
            "update_breakpoint" => {
                let id = a["id"].as_u64().ok_or("Which one? It needs an “id”.")? as u32;
                self.check(a)?;
                let b = self.debug.breakpoints.iter_mut().find(|b| b.id == id).ok_or(format!("There’s no breakpoint {id}."))?;
                set(b, a);
                self.debug.refresh(&mut self.cpc.bus);
                let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
                Ok(self.describe(b))
            }
            "delete_breakpoint" => {
                let before = self.debug.breakpoints.len();
                match a["id"].as_u64() {
                    Some(id) => self.debug.breakpoints.retain(|b| b.id != id as u32),
                    None if flag(a, "all") => self.debug.breakpoints.clear(),
                    None => return Err("Which one? It needs an “id”, or “all”.".into()),
                }
                self.debug.refresh(&mut self.cpc.bus);
                Ok(json!({"deleted": before - self.debug.breakpoints.len()}))
            }
            "step" => self.step(a),
            "cancel_step" => {
                self.debug.goal = None;
                Ok(Value::Null)
            }
            "stop_reason" => Ok(self.debug.reason.as_ref().map_or(Value::Null, reason)),
            "back" => {
                let n = self.number_or(a, "count", 1)?.clamp(1, 1000);
                let mut done = 0;
                while done < n && self.back() {
                    done += 1;
                }
                if done == 0 {
                    return Err("There’s nothing further back.".into());
                }
                Ok(self.place())
            }
            "reverse_continue" => match self.reverse_continue() {
                Some(r) => {
                    let mut p = self.place();
                    p["reason"] = reason(&r);
                    Ok(p)
                }
                None => Err("None of the breakpoints was met in the time there is to go back over.".into()),
            },
            "rewind" => {
                let s = a["seconds"].as_f64().unwrap_or(1.0).max(0.0);
                let at = c.bus.now.saturating_sub((s * HZ as f64) as u64);
                let at = at.max(self.rewind.oldest().ok_or("There’s nothing to go back to.")?);
                self.go_to(at);
                Ok(self.place())
            }
            "go_to" => {
                let at = a["at"].as_u64().ok_or("It needs a time, “at”.")?;
                if !self.go_to(at) {
                    return Err("That’s too long ago.".into());
                }
                Ok(self.place())
            }
            "timeline" => {
                let s: Vec<u64> = self.rewind.snapshots.iter().map(|s| s.at).collect();
                Ok(json!({"now": c.bus.now, "snapshots": s, "bytes": self.rewind.bytes(), "hz": HZ}))
            }
            "trace" => self.trace(a),
            "profile" => self.profile(a),
            "log" => {
                let since = a["since"].as_u64().unwrap_or(0);
                let lines: Vec<Value> = self.debug.log.iter().filter(|l| l.number > since).map(|l| json!({"number": l.number, "seconds": l.at as f64 / HZ as f64, "text": l.text})).collect();
                Ok(json!({"lines": lines, "last": self.debug.log_total}))
            }
            "clear_log" => {
                self.debug.log.clear();
                Ok(Value::Null)
            }
            "printer" => {
                let from = a["since"].as_u64().unwrap_or(0);
                let b = &c.bus;
                let kept = b.printed_total - b.printed.len() as u64;
                let p = &b.printed[(from.clamp(kept, b.printed_total) - kept) as usize..];
                Ok(json!({"hex": hex(p), "text": p.iter().filter(|c| **c != 13).map(|c| if *c == 10 { '\n' } else { basic::character(*c) }).collect::<String>(), "total": b.printed_total}))
            }

            // MARK: BASIC
            "screen_text" => {
                let l = inspect::screen_text(c);
                Ok(json!({"text": l.join("\n").trim_end(), "mode": c.bus.video.mode, "columns": l.iter().map(|l| l.chars().count()).max()}))
            }
            "listing" => {
                let ram = &c.bus.ram;
                let lines = basic::list(&ram[basic::PROGRAM as usize..0xB000]);
                let line = debug::basic_line(c);
                Ok(json!({"lines": lines.iter().map(|l| json!({"number": l.number, "address": basic::PROGRAM as usize + l.at, "text": l.text})).collect::<Vec<_>>(), "current": line}))
            }
            "set_listing" => {
                let p = basic::tokenise(text(a, "text")?)?;
                if p.len() > 0xA000 {
                    return Err("That program’s too big.".into());
                }
                if debug::basic_line(c) != 0 || flag(a, "restart") {
                    self.boot();
                }
                self.set_program(&p);
                if flag(a, "run") {
                    self.cpc.bus.type_text("run\n");
                }
                self.changed();
                Ok(json!({"lines": basic::list(&p).len(), "bytes": p.len()}))
            }
            "variables" => Ok(basic::variables(&c.bus.ram).iter().map(|v| json!({"name": v.name, "value": v.value, "address": v.address, "kind": v.kind})).collect()),
            "type" => {
                c.bus.type_text(text(a, "text")?);
                self.changed();
                Ok(Value::Null)
            }
            "stop_typing" => {
                c.bus.stop_typing();
                self.changed();
                Ok(Value::Null)
            }
            "keys" => {
                // Held until this is next called.
                let mut k = [0u8; 10];
                for n in a["keys"].as_array().unwrap_or(&vec![]) {
                    let n = n.as_str().unwrap_or("");
                    let at = keys::named(n).ok_or(format!("There’s no “{n}” key. They’re: {}.", keys::KEYS.map(|k| k.0).join(", ")))?;
                    k[at as usize >> 4] |= 1 << (at & 7);
                }
                self.input(k);
                Ok(Value::Null)
            }

            // MARK: Symbols
            "load_symbols" => {
                if flag(a, "replace") {
                    self.symbols.clear();
                }
                let n = self.symbols.load(Path::new(text(a, "path")?))?;
                Ok(json!({"symbols": n, "total": self.symbols.len()}))
            }
            "clear_symbols" => {
                self.symbols.clear();
                Ok(Value::Null)
            }
            "add_symbol" => {
                let at = self.number(a, "address")?;
                self.symbols.add(text(a, "name")?, at as u16);
                Ok(json!({"address": at}))
            }
            "find_symbols" => {
                let max = self.number_or(a, "max", 100)? as usize;
                Ok(self.symbols.search(a["text"].as_str().unwrap_or(""), max).iter().map(|s| json!({"name": s.0, "address": s.1})).collect())
            }
            "source_line" => {
                let at = self.number(a, "address")? as u16;
                Ok(self.symbols.line(at).map_or(Value::Null, |(f, l)| json!({"file": f, "line": l})))
            }
            "line_address" => {
                let l = self.symbols.line_address(text(a, "file")?, self.number(a, "line")?);
                Ok(l.map_or(Value::Null, |(at, line)| json!({"address": at, "line": line})))
            }
            "source_files" => Ok(json!(self.symbols.files)),

            // MARK: The machine
            "power_cycle" => {
                c.power_cycle();
                self.restarted();
                Ok(self.place())
            }
            "reset" => {
                c.reset();
                self.restarted();
                Ok(self.place())
            }
            "machine" => Ok(inspect::machine(c)),
            "set_machine" => {
                let mut h = c.bus.hardware.clone();
                if let Some(n) = a["extraMemory"].as_u64() {
                    if !matches!(n, 0 | 64 | 256 | 512) {
                        return Err("Extra memory can be 0, 64, 256 or 512 K.".into());
                    }
                    h.extra = n as usize;
                }
                if let Some(v) = a["disc"].as_bool() {
                    h.disc = v;
                }
                if let Some(v) = a["printer"].as_bool() {
                    h.printer = v;
                }
                if let Some(n) = a["crtc"].as_u64() {
                    h.crtc = n.min(2) as u8;
                }
                if let Some(n) = a["maker"].as_str() {
                    h.maker = MAKERS.iter().position(|m| m.eq_ignore_ascii_case(n)).ok_or(format!("They’re: {}.", MAKERS.join(", ")))? as u8;
                }
                if let Some(l) = a["roms"].as_array() {
                    h.roms = Default::default();
                    for r in l {
                        let slot = r["slot"].as_u64().unwrap_or(16) as usize;
                        let p = text(r, "path")?;
                        let mut b = std::fs::read(p).map_err(|e| format!("{p}: {e}"))?;
                        // (Some have an AMSDOS header on.)
                        if amsdos::header(&b).is_some() {
                            b.drain(..128);
                        }
                        if slot > 15 || b.is_empty() || b.len() > 0x4000 {
                            return Err("A ROM’s up to 16K, in slot 0 to 15.".into());
                        }
                        b.resize(0x4000, 0xFF);
                        h.roms[slot] = Some(Arc::new(b));
                    }
                }
                // (Nothing's forgotten if nothing's different.)
                if h != c.bus.hardware {
                    c.set_hardware(h);
                    self.restarted();
                }
                Ok(inspect::machine(&self.cpc))
            }
            "open" => self.open(a),
            "tape" => {
                let d = &mut c.bus.tape;
                match a["do"].as_str() {
                    Some("play") => {
                        if d.tape.is_none() {
                            return Err("There’s no tape in.".into());
                        }
                        (d.playing, d.recording) = (true, false);
                    }
                    Some("stop") => d.playing = false,
                    Some("rewind") => d.seek(0),
                    Some("seek") => d.seek((a["seconds"].as_f64().unwrap_or(0.0).max(0.0) * HZ as f64) as u64),
                    Some("eject") => c.insert_tape(None),
                    Some("record") => {
                        (d.tape, d.playing) = (None, false);
                        d.record(true);
                    }
                    Some("finish") => {
                        let t = d.finish_recording().ok_or("Nothing’s been saved to it.")?;
                        if let Some(p) = a["path"].as_str() {
                            std::fs::write(p, &t).map_err(|e| e.to_string())?;
                        }
                        c.insert_tape(Some(Arc::new(Tape::open(&t)?)));
                    }
                    Some(x) => return Err(format!("A tape can’t “{x}”: play, stop, rewind, seek, eject, record or finish.")),
                    None => {}
                }
                if a["do"].is_string() {
                    self.changed();
                }
                let mut v = inspect::tape_deck(&self.cpc);
                if let Some(t) = &self.cpc.bus.tape.tape {
                    v["contents"] = inspect::tape(t);
                }
                Ok(v)
            }
            "disc" => {
                let n = drive(a);
                let d = &mut c.bus.fdc.drives[n].disc;
                match a["do"].as_str() {
                    Some("eject") => *d = None,
                    Some("blank") => *d = Some(Arc::new(Disc::blank(flag(a, "system")))),
                    Some("protect") => {
                        let d = d.as_mut().ok_or("There’s no disc in the drive.")?;
                        Arc::make_mut(d).protected = a["on"].as_bool().unwrap_or(true);
                    }
                    Some("save") => {
                        let d = d.as_ref().ok_or("There’s no disc in the drive.")?;
                        std::fs::write(text(a, "path")?, d.save()).map_err(|e| e.to_string())?;
                        return Ok(json!({"writes": d.writes}));
                    }
                    Some("add") => add_file(Arc::make_mut(d.as_mut().ok_or("There’s no disc in the drive.")?), a)?,
                    Some("extract") => return extract(d.as_ref().ok_or("There’s no disc in the drive.")?, a),
                    Some("delete") => {
                        let d = Arc::make_mut(d.as_mut().ok_or("There’s no disc in the drive.")?);
                        if !amsdos::delete(d, a["user"].as_u64().unwrap_or(0) as u8, text(a, "file")?) {
                            return Err("That file isn’t on the disc.".into());
                        }
                    }
                    Some(x) => return Err(format!("A disc can’t “{x}”.")),
                    None => {}
                }
                if a["do"].is_string() {
                    self.changed();
                }
                Ok(self.cpc.bus.fdc.drives[n].disc.as_ref().map_or(Value::Null, |d| {
                    let mut v = inspect::disc(d);
                    v["writes"] = json!(d.writes);
                    v
                }))
            }
            "save_snapshot" => {
                std::fs::write(text(a, "path")?, c.save_sna()).map_err(|e| e.to_string())?;
                Ok(Value::Null)
            }
            "options" => {
                if let Some(v) = a["tapeSound"].as_bool() {
                    c.bus.tape_sound = v;
                }
                if let Some(v) = a["fastDisc"].as_bool() {
                    c.bus.fdc.fast = v;
                }
                if let Some(v) = a["stereo"].as_bool() {
                    c.bus.psg.stereo = v;
                }
                if let Some(v) = a["mutedChannels"].as_u64() {
                    c.bus.psg.muted = v as u8;
                }
                if let Some(v) = a["greenScreen"].as_bool() {
                    c.bus.video.green = v;
                    c.bus.video.compose();
                }
                if let Some(v) = a["rewind"].as_bool() {
                    self.rewind.enabled = v;
                    if !v {
                        self.rewind.reset();
                    }
                }
                let b = &self.cpc.bus;
                Ok(json!({"tapeSound": b.tape_sound, "fastDisc": b.fdc.fast, "stereo": b.psg.stereo, "mutedChannels": b.psg.muted, "greenScreen": b.video.green, "rewind": self.rewind.enabled}))
            }
            "keep" => {
                let n = a["name"].as_str().unwrap_or("snapshot").to_string();
                let d = &c.bus.fdc.drives;
                let (discs, tape, at) = ([d[0].disc.clone(), d[1].disc.clone()], c.bus.tape.tape.clone(), c.bus.now);
                self.snapshots.insert(n.clone(), Kept { state: c.save_state(), discs, tape, at });
                Ok(json!({"name": n, "seconds": self.cpc.seconds()}))
            }
            "restore" => {
                let n = a["name"].as_str().unwrap_or("snapshot");
                let k = self.snapshots.get(n).ok_or(format!("There’s no snapshot called “{n}”."))?;
                let state = k.state.clone();
                for i in 0..2 {
                    self.cpc.bus.fdc.drives[i].disc = k.discs[i].clone();
                }
                self.cpc.bus.tape.tape = k.tape.clone();
                self.load_state(&state)?;
                Ok(self.place())
            }
            "snapshots" => Ok(self.snapshots.iter().map(|(n, k)| json!({"name": n, "seconds": k.at as f64 / HZ as f64})).collect()),
            _ => Err(format!("There’s no “{name}” command.")),
        }
    }

    fn status(&self) -> Value {
        let c = &self.cpc;
        json!({
            "seconds": c.seconds(), "cycles": c.bus.now, "frame": c.bus.video.frame_number, "pc": c.cpu.pc, "place": self.symbols.describe(c.cpu.pc), "mode": c.bus.video.mode,
            "machine": inspect::machine(c), "tape": inspect::tape_deck(c), "typing": c.bus.is_typing(), "printed": c.bus.printed_total, "basicLine": debug::basic_line(c),
            "discs": (0..2).map(|i| c.bus.fdc.drives[i].disc.is_some()).collect::<Vec<_>>(),
            "breakpoints": self.debug.breakpoints.len(), "symbols": self.symbols.len(),
            "canRewindSeconds": self.rewind.oldest().map_or(0.0, |o| (c.bus.now.saturating_sub(o)) as f64 / HZ as f64),
        })
    }

    fn instruction(&self, at: u16) -> disasm::Instruction {
        disasm::disassemble(at, &|a| self.cpc.bus.peek(a), &|a| self.symbols.exact(a).map(String::from))
    }

    /// Where it's stopped, for the ends of steps.
    fn place(&self) -> Value {
        let c = &self.cpc;
        let pc = c.cpu.pc;
        let l = self.symbols.line(pc);
        json!({"pc": pc, "place": self.symbols.describe(pc), "instruction": self.instruction(pc).text, "seconds": c.seconds(), "cycles": c.bus.now, "frame": c.bus.video.frame_number, "basicLine": debug::basic_line(c), "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
    }

    /// A number, or an expression that makes one.
    fn number(&self, a: &Value, key: &str) -> Result<u32, String> {
        match &a[key] {
            Value::Number(n) => n.as_i64().map(|v| v as u32).ok_or(format!("“{key}” should be a whole number.")),
            Value::String(s) => Ok(expr::eval(s, &View { c: &self.cpc, symbols: &self.symbols })? as u32),
            _ => Err(format!("It needs “{key}”.")),
        }
    }
    fn number_or(&self, a: &Value, key: &str, or: u32) -> Result<u32, String> {
        if a[key].is_null() { Ok(or) } else { self.number(a, key) }
    }

    /// Bytes as `hex`, `text`, or a `value` of a `size`.
    fn bytes(&self, a: &Value) -> Result<Vec<u8>, String> {
        if let Some(h) = a["hex"].as_str() {
            return unhex(h).ok_or("That isn’t hex bytes.".into());
        }
        if let Some(t) = a["text"].as_str() {
            return Ok(t.chars().map(|c| if c == '£' { 0xA3 } else { c as u32 as u8 }).collect());
        }
        let v = self.number(a, "value").map_err(|_| "It needs “hex”, “text” or a “value”.")?;
        let n = self.number_or(a, "size", if v > 255 { 2 } else { 1 })?;
        if !matches!(n, 1 | 2) {
            return Err("The size can be 1 or 2 bytes.".into());
        }
        Ok(v.to_le_bytes()[..n as usize].to_vec())
    }

    pub fn write(&mut self, at: u32, b: &[u8]) -> bool {
        let ok = b.iter().enumerate().all(|(i, v)| self.cpc.bus.poke_any(at.wrapping_add(i as u32), *v));
        self.changed();
        ok
    }

    /// Looks through all the RAM. Addresses past 64K are the extra memory's, less &10000 from how `peek` has them.
    fn search(&self, a: &Value) -> Answer {
        let want = self.bytes(a)?;
        if want.is_empty() {
            return Err("What for?".into());
        }
        let max = self.number_or(a, "max", 100)? as usize;
        let ram = &self.cpc.bus.ram[..];
        let name = |i: usize| if i < 0x10000 { i } else { i + 0x10000 };
        let place = |a: usize| if a < 0x10000 { a } else { a.wrapping_sub(0x10000) };
        let mut found = Vec::new();
        if let Some(l) = a["within"].as_array() {
            // Narrowing down an earlier search.
            for x in l.iter().filter_map(|x| x.as_u64()) {
                let i = place(x as usize);
                if ram.get(i..i + want.len()) == Some(&want) {
                    found.push(x as usize);
                }
            }
        } else {
            for i in 0..=ram.len() - want.len() {
                if ram[i] == want[0] && ram[i..i + want.len()] == want[..] {
                    found.push(name(i));
                }
            }
        }
        let total = found.len();
        found.truncate(max);
        Ok(json!({"addresses": found, "total": total}))
    }

    fn disassemble(&self, a: &Value) -> Answer {
        let c = &self.cpc;
        let mut at = self.number_or(a, "address", c.cpu.pc as u32)? as u16;
        let before = self.number_or(a, "before", 0)?.min(4096) as usize;
        let count = self.number_or(a, "count", 32)?.min(4096) as usize;
        if before > 0 {
            // Instructions are of any length: start well before, and it falls into step.
            let mut starts = vec![];
            let mut p = at.wrapping_sub(before as u16 * 3 + 12);
            while (at.wrapping_sub(p) as i16) > 0 {
                starts.push(p);
                p = p.wrapping_add(self.instruction(p).bytes.len() as u16);
            }
            at = starts[starts.len().saturating_sub(before)];
        }
        let target = self.number_or(a, "address", c.cpu.pc as u32)? as u16;
        let mut last = None;
        let mut out: Vec<Value> = vec![];
        for _ in 0..count {
            let i = self.instruction(at);
            let mut n = i.bytes.len() as u16;
            // (If it never fell into step, make it.)
            let short = target.wrapping_sub(at);
            let mut v = json!({"address": at, "hex": hex(&i.bytes), "current": at == c.cpu.pc, "text": i.text});
            if before > 0 && short > 0 && short < n {
                n = short;
                v["text"] = json!(format!("db {}", i.bytes[..n as usize].iter().map(|b| format!("&{b:02X}")).collect::<Vec<_>>().join(",")));
                v["hex"] = json!(hex(&i.bytes[..n as usize]));
            }
            match c.bus.is_rom(at) {
                1 => v["rom"] = json!("OS"),
                2 => v["rom"] = json!(if c.bus.rom_select == 7 && c.bus.hardware.disc { "AMSDOS" } else { "BASIC" }),
                _ => {}
            }
            if let Some(s) = self.symbols.exact(at) {
                v["symbol"] = json!(s);
            }
            if let Some(l) = self.symbols.line(at) {
                if last != Some(l) {
                    v["file"] = json!(l.0);
                    v["line"] = json!(l.1);
                }
                last = Some(l);
            }
            if let Some(t) = i.target {
                v["target"] = json!(t);
            }
            if let Some(b) = self.debug.breakpoints.iter().find(|b| b.kind == Kind::Execute && (at as u32).wrapping_sub(b.address) < b.length) {
                v["breakpoint"] = json!(b.id);
                v["breakpointEnabled"] = json!(b.enabled);
            }
            if self.debug.counts.get(at as usize).is_some_and(|n| *n > 0) {
                v["count"] = json!(self.debug.counts[at as usize]);
                v["cycles"] = json!(self.debug.cycles[at as usize]);
            }
            if at == c.cpu.pc {
                if let Some(n) = self.note(&i.text) {
                    v["note"] = json!(n);
                }
            }
            out.push(v);
            at = at.wrapping_add(n);
        }
        Ok(json!(out))
    }

    /// What's in the memory an instruction's about to use.
    fn note(&self, t: &str) -> Option<String> {
        let (from, to) = (t.find('(')?, t.find(')')?);
        let inner = &t[from + 1..to];
        if t.starts_with("out") || t.starts_with("in ") {
            return if inner == "c" { Some(format!("port &{:04X}: {}", self.cpc.cpu.bc(), debug::port(self.cpc.cpu.bc()))) } else { None };
        }
        let a = expr::eval(inner, &View { c: &self.cpc, symbols: &self.symbols }).ok()? as u16;
        Some(format!("&{a:04X} = &{:02X}", self.cpc.bus.peek(a)))
    }

    /// Conditions are tried once, so mistakes show now and not later.
    fn check(&self, a: &Value) -> Result<(), String> {
        match a["condition"].as_str() {
            Some(s) if !s.is_empty() => {
                let r = expr::eval(s, &View { c: &self.cpc, symbols: &self.symbols });
                r.map(|_| ()).or_else(|e| if e.contains("zero") { Ok(()) } else { Err(e) })
            }
            _ => Ok(()),
        }
    }

    fn add_breakpoint(&mut self, a: &Value) -> Answer {
        let k = a["kind"].as_str().unwrap_or("execute");
        let kind = KINDS.iter().find(|x| x.0 == k).map(|x| x.1).ok_or(format!("“{k}” isn’t a kind of breakpoint: {}.", KINDS.map(|k| k.0).join(", ")))?;
        self.check(a)?;
        let address = match kind {
            Kind::Interrupt => 0,
            Kind::Basic => {
                let n = self.number(a, if a["address"].is_null() { "line" } else { "address" })?;
                if n == 0 || n > 0xFFFF {
                    return Err("Which line?".into());
                }
                n
            }
            _ => match (a["file"].as_str(), a["line"].as_u64()) {
                (Some(f), Some(l)) => self.symbols.line_address(f, l as u32).ok_or(format!("No code came from line {l} of {f}."))?.0 as u32,
                _ => self.number(a, "address")?,
            },
        };
        if address > 0xFFFF {
            return Err("Addresses go up to &FFFF.".into());
        }
        let length = self.number_or(a, "length", 1)?;
        let id = {
            let b = self.debug.add(kind, address, length);
            set(b, a);
            b.id
        };
        self.debug.refresh(&mut self.cpc.bus);
        let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
        Ok(self.describe(b))
    }

    fn describe(&self, b: &Breakpoint) -> Value {
        let kind = KINDS.iter().find(|k| k.1 == b.kind).unwrap().0;
        let at = b.address as u16;
        let place = match b.kind {
            Kind::Interrupt => "any interrupt".into(),
            Kind::Basic => format!("line {}", b.address),
            Kind::In | Kind::Out => format!("port &{at:04X} ({})", debug::port(at)),
            _ => self.symbols.name(at),
        };
        let l = if b.kind == Kind::Execute { self.symbols.line(at) } else { None };
        json!({
            "id": b.id, "kind": kind, "address": b.address, "length": b.length, "place": place, "condition": b.condition, "log": b.log, "ignore": b.ignore,
            "hits": b.hits, "enabled": b.enabled, "file": l.map(|l| l.0), "line": l.map(|l| l.1),
        })
    }

    /// Sets what to run to. The machine then has to be run: it stops when it's there.
    fn step(&mut self, a: &Value) -> Answer {
        let c = &self.cpc;
        let (pc, sp) = (c.cpu.pc, c.cpu.sp);
        let n = self.number_or(a, "count", 1)?.max(1) as u64;
        let line = self.symbols.line(pc).map(|(f, l)| (f.to_string(), l));
        let i = self.instruction(pc);
        let goal = match a["kind"].as_str().unwrap_or("into") {
            "into" => Goal::Instructions(n),
            "over" if i.is_call => Goal::At { pc: pc.wrapping_add(i.bytes.len() as u16), sp },
            "over" => Goal::Instructions(1),
            "out" => {
                let stack = debug::call_stack(c);
                let f = stack.get(1).ok_or("It’s not clear where this returns to.")?;
                Goal::Out(f.sp)
            }
            "frame" => Goal::Frame(c.bus.video.frame_number + n),
            "scanline" => {
                let r = &c.bus.video.crtc.regs;
                let lines = (r[4] as u32 + 1) * (r[9] as u32 + 1) + r[5] as u32;
                let line = match a["line"].as_u64() {
                    Some(l) => l as u32,
                    None => c.bus.video.crtc.scanline() + n as u32,
                };
                Goal::Scanline(line % lines, c.bus.now)
            }
            "interrupt" => Goal::Interrupt(c.cpu.interrupts),
            "basic" => match debug::basic_line(c) {
                0 => return Err("BASIC isn’t running a program.".into()),
                l => Goal::Basic { line: l, at: debug::statement(c).map_or(u16::from_le_bytes([c.bus.ram[0xAE34], c.bus.ram[0xAE35]]), |s| s.1) },
            },
            "to" => Goal::At { pc: self.number(a, "address")? as u16, sp: 0 },
            k @ ("line" | "line_over") => match line {
                Some((file, line)) => Goal::Line { file, line, over: k == "line_over", away: None },
                None => return self.step(&json!({"kind": if k == "line" { "into" } else { "over" }})),
            },
            k => return Err(format!("“{k}” isn’t a kind of step.")),
        };
        self.debug.goal = Some(goal);
        self.debug.pass = self.cpc.bus.now;
        Ok(Value::Null)
    }

    fn trace(&mut self, a: &Value) -> Answer {
        if let Some(on) = a["on"].as_bool() {
            if on && !self.debug.trace_on {
                self.debug.trace.clear();
            }
            self.debug.trace_on = on;
        }
        let n = self.number_or(a, "count", 100)? as usize;
        let d = &self.debug;
        let lines: Vec<Value> = d.trace.iter().skip(d.trace.len().saturating_sub(n)).map(|t| {
            let i = disasm::disassemble(t.pc, &|a| t.op[a.wrapping_sub(t.pc) as usize & 3], &|a| self.symbols.exact(a).map(String::from));
            json!({"address": t.pc, "hex": hex(&i.bytes), "cycle": t.at, "text": i.text, "place": self.symbols.describe(t.pc), "registers": format!("AF {:04X}  BC {:04X}  DE {:04X}  HL {:04X}  SP {:04X}", t.af, t.bc, t.de, t.hl, t.sp)})
        }).collect();
        Ok(json!({"on": d.trace_on, "lines": lines, "kept": d.trace.len()}))
    }

    fn profile(&mut self, a: &Value) -> Answer {
        if flag(a, "clear") {
            self.debug.clear_profile();
        }
        if let Some(on) = a["on"].as_bool() {
            self.debug.set_profile(on);
        }
        let d = &self.debug;
        let total: u64 = d.cycles.iter().sum();
        let max = self.number_or(a, "max", 40)? as usize;
        // By routine: each symbol's, or without symbols, each 256 bytes.
        let mut by: BTreeMap<u16, (u64, u64, String)> = BTreeMap::new();
        for (i, &n) in d.cycles.iter().enumerate().filter(|(_, n)| **n > 0) {
            let at = i as u16;
            let (key, name) = match self.symbols.at(at) {
                Some((s, off)) => (at - off, s.to_string()),
                None => (at & 0xFF00, format!("&{:04X}", at & 0xFF00)),
            };
            let e = by.entry(key).or_insert((0, 0, name));
            e.0 += n;
            e.1 += d.counts[i] as u64;
        }
        let mut v: Vec<_> = by.into_iter().collect();
        v.sort_by_key(|x| std::cmp::Reverse(x.1 .0));
        let functions: Vec<Value> = v.iter().take(max).map(|(at, (n, count, name))| json!({
            "address": at, "name": name, "cycles": n, "instructions": count, "percent": *n as f64 * 100.0 / total.max(1) as f64,
        })).collect();
        Ok(json!({"on": d.profile_on, "cycles": total, "functions": functions}))
    }
}

/// Reads a file; from a ZIP, the thing in it that's for a CPC.
fn read_media(path: &str, member: Option<&str>) -> Result<(String, Vec<u8>), String> {
    let d = std::fs::read(path).map_err(|e| e.to_string())?;
    let name = Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    if !zip::is(&d) {
        return Ok((name, d));
    }
    let files = zip::files(&d)?;
    let good = |n: &str, d: &[u8]| Tape::is(d) || Disc::is(d) || d.starts_with(b"MV - SNA") || matches!(extension(n).as_str(), "bas" | "bin");
    let f = match member {
        Some(m) => files.into_iter().find(|f| f.0 == m),
        None => files.into_iter().find(|f| good(&f.0, &f.1)),
    };
    f.ok_or("There’s nothing for a CPC in that ZIP file.".into())
}

fn extension(n: &str) -> String {
    n.rsplit_once('.').map_or(String::new(), |e| e.1.to_lowercase())
}

fn recognise(name: &str, d: &[u8]) -> Result<Media, String> {
    if Tape::is(d) {
        return Tape::open(d).map(Media::Tape);
    }
    if Disc::is(d) {
        return Disc::open(d).map(Media::Disc);
    }
    if d.starts_with(b"MV - SNA") {
        return Ok(Media::Snapshot(d.to_vec()));
    }
    let ext = extension(name);
    if matches!(ext.as_str(), "asm" | "z80" | "s") {
        return Ok(Media::Source);
    }
    if let Some(h) = amsdos::header(d) {
        let b = d[128..].get(..h.length as usize).unwrap_or(&d[128..]);
        return match h.kind {
            0 => Ok(Media::Basic(b.to_vec())),
            2 => Ok(Media::Binary(h.load, if h.entry == 0 { h.load } else { h.entry }, b.to_vec())),
            0x16 => from_text(b).map(Media::Basic),
            _ => Err("That program’s protected: it has to be loaded from a tape or disc.".into()),
        };
    }
    match ext.as_str() {
        "bas" | "txt" => {
            // (It might be tokenised without a header.)
            let n = basic::list(d);
            if !n.is_empty() && d.contains(&0) { Ok(Media::Basic(d.to_vec())) } else { from_text(d).map(Media::Basic) }
        }
        "bin" => Err("That file doesn’t say where it should go: it has no AMSDOS header.".into()),
        _ => Err("MacCPC doesn’t know that sort of file. It can open tapes (CDT, TZX, CSW, WAV), discs (DSK), snapshots (SNA), BASIC (BAS), code (BIN) and Z80 source (ASM), and ZIPs of them.".into()),
    }
}
fn from_text(d: &[u8]) -> Result<Vec<u8>, String> {
    basic::tokenise(&match std::str::from_utf8(d) {
        Ok(s) => s.to_string(),
        Err(_) => d.iter().map(|b| *b as char).collect(),
    })
}

/// Commands that don't need a machine.
pub fn lone_command(name: &str, a: &Value) -> Answer {
    match name {
        // What a file is, and what's in it.
        "look" => {
            let (n, d) = read_media(text(a, "path")?, a["member"].as_str())?;
            let v = match recognise(&n, &d)? {
                Media::Tape(t) => inspect::tape(&t),
                Media::Disc(d) => inspect::disc(&d),
                Media::Snapshot(_) => json!({"kind": "snapshot"}),
                Media::Basic(p) => json!({"kind": "basic", "lines": basic::list(&p).len(), "text": basic::text(&p)}),
                Media::Binary(at, entry, b) => json!({"kind": "binary", "load": at, "entry": entry, "length": b.len()}),
                Media::Source => json!({"kind": "source"}),
            };
            Ok(merge(v, json!({"name": n})))
        }
        "new_disc" => {
            std::fs::write(text(a, "path")?, Disc::blank(flag(a, "system")).save()).map_err(|e| e.to_string())?;
            Ok(Value::Null)
        }
        "extract" => extract(&Disc::open(&read_media(text(a, "path")?, None)?.1)?, a),
        "add" => {
            let p = text(a, "path")?;
            let mut d = Disc::open(&std::fs::read(p).map_err(|e| e.to_string())?)?;
            add_file(&mut d, a)?;
            std::fs::write(p, d.save()).map_err(|e| e.to_string())?;
            Ok(inspect::disc(&d))
        }
        "rom" => {
            let b = std::fs::read(text(a, "path")?).map_err(|e| e.to_string())?;
            let ok = (6..=0x4080).contains(&b.len());
            Ok(json!({"valid": ok, "name": if ok { inspect::rom_name(if amsdos::header(&b).is_some() { &b[128..] } else { &b }) } else { String::new() }}))
        }
        "keys" => Ok(keys::KEYS.iter().map(|k| json!({"name": k.0, "code": k.1})).collect::<Value>()),
        "character" => Ok(json!(text(a, "text")?.chars().map(|c| {
            let c = if c == '£' { 0xA3 } else { u8::try_from(c as u32).unwrap_or(0) };
            keys::for_character(c).map(|k| json!({"code": k.0, "shift": k.1, "control": k.2}))
        }).collect::<Vec<_>>())),
        "inks" => Ok(json!((0..32u8).map(|h| json!({"hardware": h, "ink": video::ink(h), "name": video::NAMES[video::ink(h)], "rgb": video::rgba(h, false).to_le_bytes()[..3].iter().fold(0u32, |v, b| v << 8 | *b as u32)})).collect::<Vec<_>>())),
        "makers" => Ok(json!(MAKERS)),
        _ => Err(format!("There’s no “{name}” command.")),
    }
}

/// Puts a Mac's file on a disc: with a header, if it's something with one.
fn add_file(d: &mut Disc, a: &Value) -> Result<(), String> {
    let from = text(a, "from")?;
    let b = std::fs::read(from).map_err(|e| e.to_string())?;
    let name = a["file"].as_str().map(String::from).unwrap_or_else(|| Path::new(from).file_name().map(|n| n.to_string_lossy().to_uppercase()).unwrap_or_default());
    let data = if amsdos::header(&b).is_none() && extension(&name) == "bas" && flag(a, "tokenise") {
        let p = from_text(&b)?;
        amsdos::with_header(&name, &amsdos::Header { kind: 0, load: basic::PROGRAM, length: p.len() as u32, entry: 0 }, &p)
    } else if let (Some(load), None) = (a["load"].as_u64(), amsdos::header(&b)) {
        amsdos::with_header(&name, &amsdos::Header { kind: 2, load: load as u16, length: b.len() as u32, entry: a["entry"].as_u64().unwrap_or(load) as u16 }, &b)
    } else {
        b
    };
    amsdos::write(d, 0, &name, &data)
}

/// A file from a disc to the Mac: BASIC as text, if asked.
fn extract(d: &Disc, a: &Value) -> Answer {
    let name = text(a, "file")?;
    let b = amsdos::read(d, a["user"].as_u64().unwrap_or(0) as u8, name).ok_or("That file isn’t on the disc.")?;
    let h = amsdos::header(&b);
    let body = |b: &[u8]| h.as_ref().map_or(b.to_vec(), |h| b[128..].get(..h.length as usize).unwrap_or(&b[128..]).to_vec());
    let out = match &h {
        Some(h) if flag(a, "text") && h.kind == 0 => basic::text(&body(&b)).into_bytes(),
        _ if flag(a, "text") => body(&b).split(|c| *c == 0x1A).next().unwrap().to_vec(),
        Some(h) => b[..(128 + h.length as usize).min(b.len())].to_vec(),
        None => b,
    };
    match a["to"].as_str() {
        Some(to) => {
            std::fs::write(to, &out).map_err(|e| e.to_string())?;
            Ok(json!({"size": out.len()}))
        }
        None => Ok(json!({"size": out.len(), "text": String::from_utf8_lossy(&out)})),
    }
}

fn drive(a: &Value) -> usize {
    match &a["drive"] {
        Value::String(s) if s.eq_ignore_ascii_case("b") => 1,
        v => v.as_u64().unwrap_or(0).min(1) as usize,
    }
}
fn merge(mut a: Value, b: Value) -> Value {
    if let (Some(a), Value::Object(b)) = (a.as_object_mut(), b) {
        a.extend(b);
    }
    a
}
fn set(b: &mut Breakpoint, a: &Value) {
    if let Some(s) = a["condition"].as_str() {
        b.condition = s.trim().into();
    }
    if let Some(s) = a["log"].as_str() {
        b.log = s.into();
    }
    if let Some(n) = a["ignore"].as_u64() {
        b.ignore = n as u32;
    }
    if let Some(v) = a["enabled"].as_bool() {
        b.enabled = v;
    }
    if let Some(v) = a["hits"].as_u64() {
        b.hits = v as u32;
    }
}
fn reason(r: &Reason) -> Value {
    json!({"kind": r.kind, "text": r.text, "breakpoint": r.breakpoint})
}
fn text<'a>(a: &'a Value, key: &str) -> Result<&'a str, String> {
    a[key].as_str().ok_or(format!("It needs “{key}”."))
}
fn flag(a: &Value, key: &str) -> bool {
    a[key].as_bool().unwrap_or(false)
}
pub fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02X}")).collect()
}
pub fn unhex(s: &str) -> Option<Vec<u8>> {
    let d: Vec<u8> = s.chars().filter(|c| !c.is_whitespace()).map(|c| c.to_digit(16).map(|d| d as u8)).collect::<Option<_>>()?;
    (d.len() % 2 == 0).then(|| d.chunks(2).map(|p| p[0] << 4 | p[1]).collect())
}
