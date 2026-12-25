//! The machine: its timing, tape and discs.

use cpc_core::disc::Disc;
use cpc_core::machine::HZ;
use cpc_core::tape::Tape;
use cpc_core::{amsdos, basic, Cpc};
use std::sync::Arc;

fn machine(disc: bool) -> Cpc {
    let mut c = Cpc::new(include_bytes!("../../resources/roms/cpc464.rom"), Some(include_bytes!("../../resources/roms/amsdos.rom"))).unwrap();
    c.bus.hardware.disc = disc;
    c.power_cycle();
    run(&mut c, 1.0);
    c
}
fn run(c: &mut Cpc, s: f64) {
    c.run(c.bus.now + (s * HZ as f64) as u64, false);
}
fn type_in(c: &mut Cpc, t: &str) {
    c.bus.type_text(t);
    while c.bus.is_typing() {
        run(c, 0.02);
    }
    run(c, 0.1);
}
fn program(c: &Cpc) -> String {
    basic::text(&c.bus.ram[0x170..0xA000])
}

/// How many microseconds instructions take, as measured on real CPCs.
#[test]
fn takes_as_long_as_a_cpc() {
    let cases: &[(&[u8], u64)] = &[
        (&[0x00], 1), (&[0x78], 1), (&[0x7E], 2), (&[0x36, 1], 3), (&[0x77], 2), (&[0x34], 3), (&[0x3E, 1], 2), (&[0x21, 0, 0x40], 3), (&[0x3A, 0, 0x40], 4), (&[0x32, 0, 0x40], 4),
        (&[0x2A, 0, 0x40], 5), (&[0x22, 0, 0x40], 5), (&[0xED, 0x5B, 0, 0x40], 6), (&[0x09], 3), (&[0x23], 2), (&[0xE5], 4), (&[0xE1], 3), (&[0xE3], 6), (&[0xF9], 2),
        (&[0xC3, 0, 0x80], 3), (&[0x18, 0], 3), (&[0xB7, 0x38, 0], 2 + 1), (&[0xCD, 3, 0x80], 5), (&[0xC5], 4), (&[0xD3, 0xFF], 3), (&[0xDB, 0xFF], 3), (&[0xED, 0x79], 4), (&[0xED, 0x78], 4),
        (&[0xED, 0xA0], 5), (&[0xED, 0xA3], 5), (&[0xED, 0xA2], 5), (&[0xCB, 0x27], 2), (&[0xCB, 0x46], 3), (&[0xCB, 0xC6], 4), (&[0xDD, 0x7E, 1], 5), (&[0xDD, 0x36, 1, 2], 6), (&[0xDD, 0x34, 1], 6),
        (&[0xDD, 0xCB, 1, 0x46], 6), (&[0xDD, 0xCB, 1, 0xC6], 7), (&[0xDD, 0x21, 0, 0], 4), (&[0xDD, 0xE5], 5), (&[0xDD, 0xE1], 4), (&[0xDD, 0xE3], 7), (&[0xED, 0x47], 3), (&[0xED, 0x6F], 5), (&[0xED, 0x42], 4),
        (&[0xED, 0x44], 2), (&[0xED, 0x56], 2), (&[0xDD, 0x23], 3), (&[0xDD, 0x09], 4), (&[0xEB], 1), (&[0xD9], 1), (&[0x2F], 1), (&[0x27], 1),
    ];
    let mut c = machine(false);
    let mut wrong = vec![];
    for (code, us) in cases {
        for (i, b) in code.iter().chain(&[0, 0, 0, 0]).enumerate() {
            c.bus.poke(0x8000 + i as u16, *b);
        }
        c.cpu.iff1 = false;
        // (Port &FFxx, so nothing answers.)
        c.cpu.r = [0xFF, 0xFF, 0x60, 0, 0x50, 0, 0, 0xFF];
        (c.cpu.pc, c.cpu.sp, c.cpu.ix) = (0x7FFF, 0x9000, 0x5000);
        c.bus.poke(0x7FFF, 0);
        c.step();
        let from = c.bus.now;
        let n = if code.starts_with(&[0xB7]) { 2 } else { 1 };
        for _ in 0..n {
            c.step();
        }
        // To the next thing it fetches.
        let took = (c.bus.now - from).div_ceil(4);
        let took = if (c.bus.now - from) % 4 == 0 { (c.bus.now - from) / 4 } else { took };
        if took != *us {
            wrong.push(format!("{code:02X?}: {took} not {us}"));
        }
    }
    assert!(wrong.is_empty(), "{wrong:#?}");
}

#[test]
fn draws_fifty_frames_a_second_and_interrupts_300_times() {
    let mut c = machine(false);
    let (f, i) = (c.bus.video.frame_number, c.cpu.interrupts);
    c.run(c.bus.now + 79_872 * 50, false);
    assert_eq!(c.bus.video.frame_number - f, 50);
    assert_eq!(c.cpu.interrupts - i, 300);
}

#[test]
fn saves_and_loads_a_tape() {
    let mut c = machine(false);
    type_in(&mut c, "10 REM on tape\n20 PRINT 6*7\n");
    let was = program(&c);
    c.bus.tape.record(true);
    type_in(&mut c, "SPEED WRITE 1:SAVE\"!mine\"\n");
    run(&mut c, 20.0);
    let cdt = c.bus.tape.finish_recording().expect("a recording");
    let tape = Tape::open(&cdt).unwrap();
    let files = tape.files();
    assert_eq!(files.len(), 1, "{:?}", tape.blocks.iter().map(|b| &b.name).collect::<Vec<_>>());
    assert_eq!((files[0].name.as_str(), files[0].kind), ("MINE", 0));

    // As sound, too, at a WAV's 44.1 kHz.
    let mut wav = b"RIFF\0\0\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x44\xAC\0\0\x44\xAC\0\0\x01\0\x08\0data".to_vec();
    let mut samples = vec![];
    let (mut at, mut end) = (0f64, 0f64);
    for p in &tape.pulses {
        end += (p & 0x7FFF_FFFF) as f64;
        while at < end {
            samples.push(if p >> 31 != 0 { 200u8 } else { 56 });
            at += HZ as f64 / 44_100.0;
        }
    }
    wav.extend((samples.len() as u32).to_le_bytes());
    wav.extend(samples);
    for d in [cdt, wav] {
        let mut c = machine(false);
        c.insert_tape(Some(Arc::new(Tape::open(&d).unwrap())));
        type_in(&mut c, "LOAD\"!\n");
        run(&mut c, 25.0);
        assert_eq!(program(&c), was);
    }
}

#[test]
fn uses_a_disc() {
    let mut c = machine(true);
    let mut d = Disc::blank(false);
    let bas = basic::tokenise("10 PRINT \"from outside\"\n20 POKE &9000,42\n").unwrap();
    let h = amsdos::Header { kind: 0, load: 0x170, length: bas.len() as u32, entry: 0 };
    amsdos::write(&mut d, 0, "hello.bas", &amsdos::with_header("hello.bas", &h, &bas)).unwrap();
    assert_eq!(amsdos::start_command(&d).as_deref(), Some("run\"hello"));
    // Through a file and back.
    c.insert_disc(0, Some(Arc::new(Disc::open(&d.save()).unwrap())));
    type_in(&mut c, "RUN\"hello\n");
    run(&mut c, 6.0);
    assert_eq!(c.bus.peek(0x9000), 42);
    // AMSDOS writes one, big enough for more than an extent.
    type_in(&mut c, "SAVE\"big\",b,&1000,20000\nSAVE\"copy\"\n");
    run(&mut c, 25.0);
    let d = c.bus.fdc.drives[0].disc.clone().unwrap();
    let files: Vec<_> = amsdos::list(&d).into_iter().map(|f| (f.name, f.header.map(|h| (h.kind, h.length)))).collect();
    assert_eq!(files, [("BIG.BIN".into(), Some((2, 20000))), ("COPY.BAS".into(), Some((0, bas.len() as u32))), ("HELLO.BAS".into(), Some((0, bas.len() as u32)))]);
    assert_eq!(amsdos::read(&d, 0, "big.bin").unwrap()[128..148], c.bus.ram[0x1000..0x1014]);
    assert_eq!(basic::text(&amsdos::read(&d, 0, "copy.bas").unwrap()[128..]), program(&c));
    // No waiting for the disc, as an option.
    c.bus.fdc.fast = true;
    type_in(&mut c, "NEW\nLOAD\"copy\n");
    run(&mut c, 2.0);
    assert!(program(&c).contains("from outside"));
}

#[test]
fn states_and_snapshots_come_back_the_same() {
    let mut c = machine(true);
    c.insert_disc(0, Some(Arc::new(Disc::blank(false))));
    type_in(&mut c, "10 PRINT \"hi\";:SOUND 1,100,2:GOTO 10\nRUN\n");
    let s = c.save_state();
    run(&mut c, 1.0);
    let after = c.save_state();
    c.load_state(&s).unwrap();
    run(&mut c, 1.0);
    assert!(c.save_state() == after, "it went differently");
    assert!(c.load_state(&s[..s.len() - 9]).is_err());
    assert!(c.save_state() == after, "a damaged state changed it");

    let sna = c.save_sna();
    let mut d = machine(true);
    d.load_sna(&sna).unwrap();
    assert_eq!((d.cpu.pc, d.cpu.r, d.cpu.sp), (c.cpu.pc, c.cpu.r, c.cpu.sp));
    run(&mut d, 1.0);
    assert!(program(&d).contains("GOTO 10"));
    assert!(d.bus.ram[0xC000..].iter().any(|b| *b != 0));
}
