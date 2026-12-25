//! The programs that come with MacCPC: that each works, and that what the
//! demo does with the picture comes out right to the line.

use cpc_core::session::Session;
use serde_json::{json, Value};

fn open(name: &str) -> Session {
    let mut s = Session::new(include_bytes!("../../resources/roms/cpc464.rom"), Some(include_bytes!("../../resources/roms/amsdos.rom"))).unwrap();
    s.command("open", &json!({"path": format!("{}/../resources/programs/{name}", env!("CARGO_MANIFEST_DIR"))})).unwrap();
    s
}
fn run(s: &mut Session, seconds: f64) {
    let end = s.cpc.bus.now + (seconds * 4e6) as u64;
    while s.cpc.bus.now < end {
        s.run(end - s.cpc.bus.now);
    }
}
fn text(s: &mut Session) -> String {
    let v: Value = s.command("screen_text", &json!({})).unwrap();
    v["text"].as_str().unwrap().into()
}
fn keys(s: &mut Session, k: &[&str]) {
    s.command("keys", &json!({"keys": k})).unwrap();
}
fn word(s: &mut Session, at: &str) -> i64 {
    s.command("evaluate", &json!({"expression": format!("w[{at}]")})).unwrap()["value"].as_i64().unwrap()
}

#[test]
fn copper_changes_colour_on_every_line() {
    let mut s = open("Copper.asm");
    run(&mut s, 4.0);
    for _ in 0..50 {
        run(&mut s, 0.02);
        s.cpc.bus.video.compose();
        let f = &s.cpc.bus.video.frame;
        let w = f.len() / 272;
        let line = |y: usize| &f[y * w..(y + 1) * w];
        // Each line's border is one colour from edge to edge, so the loop's exactly as long as a line.
        let mut colours = std::collections::HashSet::new();
        for y in 20..160 {
            let l = line(y);
            assert_eq!(l[2], l[w - 3], "line {y}");
            colours.insert(l[2]);
        }
        assert!(colours.len() >= 6, "{}", colours.len());
        // And under them it's mode 0: a pixel's four of the picture's.
        for y in 206..220 {
            let l = &line(y)[64..w - 64];
            assert!(l.chunks(4).all(|p| p.iter().all(|c| *c == p[0])), "line {y}");
        }
    }
}

#[test]
fn meteors_can_be_played() {
    let mut s = open("Meteors.asm");
    run(&mut s, 3.0);
    assert!(text(&mut s).contains("METEORS"), "{}", text(&mut s));
    keys(&mut s, &["space"]);
    run(&mut s, 0.2);
    // Back and forth, shooting.
    for i in 0..60 {
        keys(&mut s, &["space", if i / 5 % 2 == 0 { "left" } else { "right" }]);
        run(&mut s, 0.25);
    }
    assert!(word(&mut s, "score") > 0);
    // Left to itself, it's soon over.
    keys(&mut s, &[]);
    let mut over = false;
    for _ in 0..600 {
        run(&mut s, 0.5);
        if text(&mut s).contains("OVER") {
            over = true;
            break;
        }
    }
    assert!(over);
    assert!(word(&mut s, "best") > 0);
}

#[test]
fn the_basic_programs_run() {
    for (name, seconds, says) in [("Adder.bas", 25.0, "GAME OVER"), ("Invention.bas", 30.0, "hear it again"), ("Spirals.bas", 30.0, "")] {
        let mut s = open(name);
        let mut seen = false;
        for _ in 0..(seconds * 2.0) as u32 {
            run(&mut s, 0.5);
            let t = text(&mut s);
            assert!(!t.contains("error") && !t.contains("Improper") && !t.contains("Break"), "{name}: {t}");
            seen |= t.contains(says);
        }
        assert!(seen, "{name}: {}", text(&mut s));
    }
}
