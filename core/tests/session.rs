//! The session: what the app, the agent and the command line use.

use cpc_core::machine::HZ;
use cpc_core::session::{lone_command, Session};
use cpc_core::Stop;
use serde_json::{json, Value};

fn session() -> Session {
    let mut s = Session::new(include_bytes!("../../resources/roms/cpc464.rom"), Some(include_bytes!("../../resources/roms/amsdos.rom"))).unwrap();
    run(&mut s, 1.2);
    s
}
/// Whether the debugger stopped it.
fn run(s: &mut Session, seconds: f64) -> bool {
    let end = s.cpc.bus.now + (seconds * HZ as f64) as u64;
    while s.cpc.bus.now < end {
        if s.run(end - s.cpc.bus.now) == Stop::Debugger {
            return true;
        }
    }
    false
}
fn ask(s: &mut Session, n: &str, a: Value) -> Value {
    s.command(n, &a).unwrap_or_else(|e| panic!("{n} {a}: {e}"))
}
fn screen(s: &mut Session) -> String {
    ask(s, "screen_text", json!({}))["text"].as_str().unwrap().to_string()
}
fn file(name: &str, d: &[u8]) -> String {
    let dir = std::env::temp_dir().join(format!("maccpc-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let p = dir.join(name);
    std::fs::write(&p, d).unwrap();
    p.to_string_lossy().into_owned()
}

#[test]
fn reads_the_screen_in_every_mode() {
    let mut s = session();
    let t = screen(&mut s);
    assert!(t.contains("Amstrad 64K Microcomputer  (v1)") && t.contains("BASIC 1.0") && t.contains("Ready"), "{t}");
    for mode in 0..3 {
        ask(&mut s, "type", json!({"text": format!("mode {mode}\nprint \"Hello, £5!\"\n")}));
        run(&mut s, 5.0);
        let t = screen(&mut s);
        assert!(t.contains("Hello, £5!"), "{mode}: {t}");
    }
}

#[test]
fn debugs_a_source_file() {
    let mut s = session();
    let p = file("count.asm", b"; counts\n org &4000\nstart ld b,5\nloop: push bc\n call show\n pop bc\n djnz loop\n ret\nshow:\n ld a,b\n add a,'0'\n call &BB5A\n ret\n");
    let a = ask(&mut s, "open", json!({"path": p, "stopAtStart": true}));
    assert_eq!((a["kind"].as_str(), a["entry"].as_u64()), (Some("source"), Some(0x4000)));
    assert!(run(&mut s, 2.0));
    assert_eq!(s.cpc.cpu.pc, 0x4000);
    let line = |s: &mut Session| ask(s, "source_line", json!({"address": "pc"}))["line"].as_u64().unwrap();
    assert_eq!(line(&mut s), 3);
    let step = |s: &mut Session, k: &str| {
        ask(s, "step", json!({"kind": k}));
        assert!(run(s, 1.0), "{k}");
    };
    step(&mut s, "line");
    step(&mut s, "line");
    assert_eq!(line(&mut s), 5);
    step(&mut s, "line_over");
    assert_eq!(line(&mut s), 6);
    ask(&mut s, "add_breakpoint", json!({"file": p, "line": 10, "condition": "b == 3"}));
    assert!(run(&mut s, 1.0));
    assert_eq!((line(&mut s), s.cpc.cpu.r[0]), (10, 3));
    let stack = ask(&mut s, "call_stack", json!({}));
    assert_eq!((stack[1]["line"].as_u64(), stack[0]["called"].as_str()), (Some(5), Some("show")), "{stack:#}");
    step(&mut s, "out");
    assert_eq!(line(&mut s), 6);
    // Back over it all.
    let now = s.cpc.bus.now;
    let r = ask(&mut s, "reverse_continue", json!({}));
    assert_eq!((r["line"].as_u64(), s.cpc.cpu.r[0]), (Some(10), 3));
    ask(&mut s, "back", json!({}));
    assert_eq!(line(&mut s), 9 - 4);
    assert!(s.cpc.bus.now < now);
    // And it goes the same way again.
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    run(&mut s, 0.5);
    let t = screen(&mut s);
    assert!(t.contains("54321"), "{t}");
}

#[test]
fn watches_memory_ports_and_interrupts() {
    let mut s = session();
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "&9000", "length": 4}));
    ask(&mut s, "type", json!({"text": "poke &9002,77\n"}));
    assert!(run(&mut s, 3.0));
    let r = ask(&mut s, "stop_reason", json!({}));
    assert!(r["text"].as_str().unwrap().contains("wrote &4D to &9002"), "{r}");
    let at = s.cpc.bus.now;
    run(&mut s, 0.5);
    ask(&mut s, "reverse_continue", json!({}));
    assert_eq!(s.cpc.bus.now, at);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));

    ask(&mut s, "add_breakpoint", json!({"kind": "out", "address": "&7F00", "length": 0xFF00}));
    assert!(run(&mut s, 0.1));
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    ask(&mut s, "add_breakpoint", json!({"kind": "interrupt", "log": "at {pc} line {scanline:d}"}));
    assert!(!run(&mut s, 0.1));
    let n = ask(&mut s, "log", json!({}))["lines"].as_array().unwrap().len();
    assert!((29..=31).contains(&n), "{n}");
    for bad in [json!({"address": "nowhere"}), json!({"address": 0, "condition": "1+"}), json!({"kind": "odd", "address": 0})] {
        assert!(s.command("add_breakpoint", &bad).is_err(), "{bad}");
    }
}

#[test]
fn debugs_basic() {
    let mut s = session();
    ask(&mut s, "set_listing", json!({"text": "10 n%=3:t$=\"cpc\":DIM a(2,1)\n20 a(1,1)=1.5\n30 FOR i=1 TO 3\n40 x=x+i\n50 NEXT\n60 PRINT \"total\";x\n", "run": true}));
    ask(&mut s, "add_breakpoint", json!({"kind": "basic", "line": 40}));
    assert!(run(&mut s, 2.0));
    assert_eq!(ask(&mut s, "listing", json!({}))["current"], 40);
    for want in [50, 40] {
        ask(&mut s, "step", json!({"kind": "basic"}));
        assert!(run(&mut s, 1.0));
        assert_eq!(ask(&mut s, "listing", json!({}))["current"], want);
    }
    let v = ask(&mut s, "variables", json!({}));
    let get = |n: &str| v.as_array().unwrap().iter().find(|x| x["name"] == n).map(|x| x["value"].as_str().unwrap().to_string()).unwrap_or_else(|| panic!("{n}: {v:#}"));
    assert_eq!((get("n%"), get("t$"), get("x"), get("i")), ("3".into(), "\"cpc\"".into(), "1".into(), "2".into()));
    assert!(get("a(2,1)").contains("1.5"), "{v:#}");
    // Back to the first time round.
    let r = ask(&mut s, "reverse_continue", json!({}));
    assert_eq!((r["basicLine"].as_u64(), ask(&mut s, "evaluate", json!({"expression": "basicline"}))["value"].as_u64()), (Some(40), Some(40)));
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    run(&mut s, 1.0);
    assert!(screen(&mut s).contains("total 6"));
    assert_eq!(ask(&mut s, "listing", json!({}))["current"], 0);
    assert!(s.command("step", &json!({"kind": "basic"})).is_err());
}

#[test]
fn opens_every_sort_of_file() {
    let mut s = session();
    let bas = file("hello.bas", b"10 PRINT \"from a file\"\n20 PRINT#8,\"printed\"\n");
    ask(&mut s, "open", json!({"path": bas}));
    run(&mut s, 2.0);
    assert!(screen(&mut s).contains("from a file"));
    assert!(ask(&mut s, "printer", json!({}))["text"].as_str().unwrap().contains("printed"));

    // A tape of it, made by the machine, started by itself.
    ask(&mut s, "tape", json!({"do": "record"}));
    ask(&mut s, "type", json!({"text": "|tape\nspeed write 1\nsave\"!hello\n"}));
    run(&mut s, 18.0);
    let cdt = file("hello.cdt", b"");
    ask(&mut s, "tape", json!({"do": "finish", "path": cdt}));
    let a = ask(&mut s, "open", json!({"path": cdt}));
    assert_eq!(a["files"][0]["name"], "HELLO", "{a:#}");
    run(&mut s, 25.0);
    let t = screen(&mut s);
    assert!(t.contains("from a file"), "{t}");

    // On a disc, in a ZIP.
    let dsk = file("hello.dsk", b"");
    lone_command("new_disc", &json!({"path": dsk})).unwrap();
    let d = lone_command("add", &json!({"path": dsk, "from": bas, "tokenise": true})).unwrap();
    assert_eq!((d["files"][0]["name"].as_str(), d["start"].as_str()), (Some("HELLO.BAS"), Some("run\"hello")));
    assert_eq!(lone_command("extract", &json!({"path": dsk, "file": "HELLO.BAS", "text": true})).unwrap()["text"], "10 PRINT \"from a file\"\n20 PRINT#8,\"printed\"\n");
    let z = dsk.replace("hello.dsk", "hello.zip");
    let _ = std::fs::remove_file(&z);
    assert!(std::process::Command::new("zip").args(["-qj", &z, &dsk]).status().unwrap().success());
    assert_eq!(lone_command("look", &json!({"path": z})).unwrap()["kind"], "disc");
    ask(&mut s, "open", json!({"path": z}));
    run(&mut s, 6.0);
    let t = screen(&mut s);
    assert!(t.contains("from a file") && t.contains("run\"hello"), "{t}");

    let sna = file("now.sna", b"");
    ask(&mut s, "save_snapshot", json!({"path": sna}));
    ask(&mut s, "type", json!({"text": "cls\n"}));
    run(&mut s, 1.0);
    assert!(!screen(&mut s).contains("from a file"));
    ask(&mut s, "open", json!({"path": sna}));
    run(&mut s, 0.1);
    assert!(screen(&mut s).contains("from a file"));
    assert!(s.command("open", &json!({"path": file("odd.xyz", b"what")})).is_err());
}

#[test]
fn takes_more_memory_and_roms() {
    let mut s = session();
    // A ROM with one command, |HI, that prints a !.
    let mut rom = vec![1, 0, 0, 1, 0x0C, 0xC0, 0xC3, 0x20, 0xC0, 0xC3, 0x22, 0xC0];
    rom.extend([b'T', b'O', b'O', b'L' | 0x80, b'H', b'I' | 0x80, 0]);
    rom.resize(0x20, 0);
    rom.extend([0x37, 0xC9, 0x3E, b'!', 0xCD, 0x5A, 0xBB, 0xC9]);
    let p = file("tool.rom", &rom);
    assert_eq!(lone_command("rom", &json!({"path": p})).unwrap()["name"], "TOOL");
    let m = ask(&mut s, "set_machine", json!({"extraMemory": 64, "maker": "schneider", "crtc": 1, "roms": [{"slot": 6, "path": p}]}));
    assert_eq!((m["extraMemory"].as_u64(), m["roms"][0]["name"].as_str()), (Some(64), Some("TOOL")));
    run(&mut s, 1.2);
    assert!(screen(&mut s).contains("Schneider 64K"), "{}", screen(&mut s));
    // Each bank keeps its own.
    ask(&mut s, "type", json!({"text": "|hi\nout &7f00,&c4:poke &4000,1:out &7f00,&c5:poke &4000,2:out &7f00,&c0:poke &4000,3\n"}));
    run(&mut s, 14.0);

    assert_eq!((s.cpc.bus.ram[0x4000], s.cpc.bus.ram[0x10000], s.cpc.bus.ram[0x14000]), (3, 1, 2));
    assert!(screen(&mut s).contains("|hi\n!"), "{}", screen(&mut s));
}

#[test]
fn traces_and_profiles() {
    let mut s = session();
    ask(&mut s, "trace", json!({"on": true}));
    ask(&mut s, "profile", json!({"on": true}));
    run(&mut s, 0.1);
    let t = ask(&mut s, "trace", json!({"on": false, "count": 10}));
    assert_eq!(t["lines"].as_array().unwrap().len(), 10);
    let p = ask(&mut s, "profile", json!({"on": false}));
    assert!(p["cycles"].as_u64().unwrap() > HZ / 12);
    let d = ask(&mut s, "disassemble", json!({"address": "TXT_OUTPUT", "count": 6, "before": 2}));
    assert_eq!(d[2]["symbol"], "TXT_OUTPUT", "{d:#}");
    let a = ask(&mut s, "assemble", json!({"address": "&8000", "source": "ld a,1\nx: jr x", "write": true}));
    assert_eq!((a["bytes"].as_u64(), a["labels"]["x"].as_u64()), (Some(4), Some(0x8002)));
    assert_eq!(ask(&mut s, "peek", json!({"address": 0x8000, "length": 4}))["hex"], "3E0118FE");
    let f = ask(&mut s, "search", json!({"hex": "3E0118FE"}));
    assert_eq!(f["addresses"], json!([0x8000]));
}
