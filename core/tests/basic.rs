//! Making programs from text, against the ROM doing it.

use cpc_core::{basic, machine::HZ, Cpc};

fn machine() -> Cpc {
    let mut c = Cpc::new(include_bytes!("../../resources/roms/cpc464.rom"), None).unwrap();
    c.bus.hardware.disc = false;
    c.power_cycle();
    c.run(HZ, false);
    c
}
fn type_in(c: &mut Cpc, t: &str) {
    c.bus.type_text(t);
    while c.bus.is_typing() {
        c.run(c.bus.now + HZ / 50, false);
    }
    c.run(c.bus.now + HZ / 2, false);
}

const PROGRAM: &str = r###"10 REM a remark: with "things" in
20 a=1:b%=10:c$="hello":d!=1.5:e=255:f=256:g=32767:h=32768:i=1e10:j=.25:k=&BB5A:l=&X101
30 PRINT a;b%,c$:?a:PRINT"x"
40 IF a=1 THEN 60 ELSE 50
50 IF a>=2 AND b%<>3 THEN PRINT "y" ELSE GOTO 30
60 ON a GOSUB 100,110,120:GOTO 200
70 DATA 1,2,"a:b",hello:READ x,y
80 ON ERROR GOTO 200:ON BREAK STOP:ON SQ(1) GOSUB 100
90 DEF FNa(x)=x*2+a:PRINT FNa(3)
100 FOR i=1 TO 10 STEP 2:NEXT i:RETURN
110 WHILE INKEY$="":WEND ' wait
120 PRINT LEFT$(c$,2)+MID$(c$,2)+CHR$(65);USING "##.#";a
130 SOUND 1,200,20,15,0,0:ENV 1,15,-1,2:INK 0,1:BORDER 0:PEN 1:PAPER 0
140 RESTORE 70:RUN 10
150 x=INT(RND*6)+1:y=PI:z=HIMEM:t=TIME:w=XPOS
160 WINDOW #1,1,40,1,5:PRINT #1,"hi";TAB(5);SPC(3)
170 MOVE 0,0:DRAW 100,100,1:PLOTR -1,-1:PRINT TEST(1,1)
180 IF ERL=20 THEN RESUME NEXT
190 a(1,2)=a\2 MOD 3:b=NOT a XOR 5:c=a^2
200 long.name=12345.678:|TAPE:END
210 EVERY 50,1 GOSUB 100:DI:EI
220 SYMBOL 240,1,2,3,4,5,6,7,8:KEY 1,"x"
230 LIST 10-20
240 ON ERROR GOTO 0:x$=DEC$(1,"#"):PEN #1,2
250 DEFINT a-z:DEFSTR s,t:DEFREAL x-y:a=1
"###;

#[test]
fn tokenises_like_the_rom() {
    let mut c = machine();
    type_in(&mut c, PROGRAM);
    let ours = basic::tokenise(PROGRAM).unwrap();
    let rom = &c.bus.ram[0x170..0x170 + ours.len() + 40];
    let (a, b) = (basic::list(&ours), basic::list(rom));
    let mut wrong = vec![];
    for (x, y) in a.iter().zip(&b) {
        let end = |d: &[u8], at: usize| at + d[at] as usize;
        let (p, q) = (&ours[x.at..end(&ours, x.at)], &rom[y.at..end(rom, y.at)]);
        if p != q {
            wrong.push(format!("{}\n  ours {:02X?}\n  rom  {:02X?}\n", y.text, &p[4..], &q[4..]));
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join(""));
    assert_eq!(a.len(), b.len());
    assert_eq!(&rom[..ours.len()], &ours[..]);
    // And back to text, which makes the same again.
    let text = basic::text(&ours);
    assert!(text.contains("DEF FNa(x)=x*2+a:PRINT FNa(3)"), "{text}");
    assert_eq!(basic::text(&basic::tokenise(&text).unwrap()), text);
}
