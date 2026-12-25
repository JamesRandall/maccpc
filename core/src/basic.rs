//! Locomotive BASIC 1.0's programs: listing them, and making them from text.

const WORDS: [&str; 98] = [
    "AFTER", "AUTO", "BORDER", "CALL", "CAT", "CHAIN", "CLEAR", "CLG", "CLOSEIN", "CLOSEOUT", "CLS", "CONT", "DATA", "DEF", "DEFINT", "DEFREAL",
    "DEFSTR", "DEG", "DELETE", "DIM", "DRAW", "DRAWR", "EDIT", "ELSE", "END", "ENT", "ENV", "ERASE", "ERROR", "EVERY", "FOR", "GOSUB",
    "GOTO", "IF", "INK", "INPUT", "KEY", "LET", "LINE", "LIST", "LOAD", "LOCATE", "MEMORY", "MERGE", "MID$", "MODE", "MOVE", "MOVER",
    "NEXT", "NEW", "ON", "ON BREAK", "ON ERROR GOTO 0", "ON SQ", "OPENIN", "OPENOUT", "ORIGIN", "OUT", "PAPER", "PEN", "PLOT", "PLOTR", "POKE", "PRINT",
    "'", "RAD", "RANDOMIZE", "READ", "RELEASE", "REM", "RENUM", "RESTORE", "RESUME", "RETURN", "RUN", "SAVE", "SOUND", "SPEED", "STOP", "SYMBOL",
    "TAG", "TAGOFF", "TROFF", "TRON", "WAIT", "WEND", "WHILE", "WIDTH", "WINDOW", "WRITE", "ZONE", "DI", "EI", "FILL", "GRAPHICS", "MASK",
    "FRAME", "CURSOR",
];
const LATER: [(u8, &str); 27] = [
    (0xE3, "ERL"), (0xE4, "FN"), (0xE5, "SPC"), (0xE6, "STEP"), (0xE7, "SWAP"), (0xEA, "TAB"), (0xEB, "THEN"), (0xEC, "TO"), (0xED, "USING"),
    (0xEE, ">"), (0xEF, "="), (0xF0, ">="), (0xF1, "<"), (0xF2, "<>"), (0xF3, "<="), (0xF4, "+"), (0xF5, "-"), (0xF6, "*"), (0xF7, "/"), (0xF8, "^"),
    (0xF9, "\\"), (0xFA, "AND"), (0xFB, "MOD"), (0xFC, "OR"), (0xFD, "XOR"), (0xFE, "NOT"), (0, ""),
];
const FUNCTIONS: [(u8, &str); 54] = [
    (0x00, "ABS"), (0x01, "ASC"), (0x02, "ATN"), (0x03, "CHR$"), (0x04, "CINT"), (0x05, "COS"), (0x06, "CREAL"), (0x07, "EXP"), (0x08, "FIX"), (0x09, "FRE"),
    (0x0A, "INKEY"), (0x0B, "INP"), (0x0C, "INT"), (0x0D, "JOY"), (0x0E, "LEN"), (0x0F, "LOG"), (0x10, "LOG10"), (0x11, "LOWER$"), (0x12, "PEEK"), (0x13, "REMAIN"),
    (0x14, "SGN"), (0x15, "SIN"), (0x16, "SPACE$"), (0x17, "SQ"), (0x18, "SQR"), (0x19, "STR$"), (0x1A, "TAN"), (0x1B, "UNT"), (0x1C, "UPPER$"), (0x1D, "VAL"),
    (0x40, "EOF"), (0x41, "ERR"), (0x42, "HIMEM"), (0x43, "INKEY$"), (0x44, "PI"), (0x45, "RND"), (0x46, "TIME"), (0x47, "XPOS"), (0x48, "YPOS"), (0x49, "DERR"),
    (0x71, "BIN$"), (0x72, "DEC$"), (0x73, "HEX$"), (0x74, "INSTR"), (0x75, "LEFT$"), (0x76, "MAX"), (0x77, "MIN"), (0x78, "POS"), (0x79, "RIGHT$"), (0x7A, "ROUND"),
    (0x7B, "STRING$"), (0x7C, "TEST"), (0x7D, "TESTR"), (0x7E, "COPYCHR$"),
];
const VPOS: (u8, &str) = (0x7F, "VPOS");

fn word_name(t: u8) -> Option<&'static str> {
    WORDS.get(t.wrapping_sub(0x80) as usize).copied().or_else(|| LATER.iter().find(|l| l.0 == t && t != 0).map(|l| l.1))
}
fn function_name(t: u8) -> Option<&'static str> {
    FUNCTIONS.iter().chain([&VPOS]).find(|f| f.0 == t).map(|f| f.1)
}

/// A 5 byte number.
pub fn real(b: &[u8]) -> f64 {
    if b[4] == 0 {
        return 0.0;
    }
    let m = u32::from_le_bytes([b[0], b[1], b[2], b[3]]);
    let v = (m | 0x8000_0000) as f64 / 4294967296.0 * 2f64.powi(b[4] as i32 - 128);
    if m & 0x8000_0000 != 0 { -v } else { v }
}
pub fn to_real(v: f64) -> Option<[u8; 5]> {
    if v == 0.0 {
        return Some([0; 5]);
    }
    let mut e = v.abs().log2().floor() as i32 + 1;
    let mut m = (v.abs() / 2f64.powi(e) * 4294967296.0).round();
    if m >= 4294967296.0 {
        m /= 2.0;
        e += 1;
    }
    if m < 2147483648.0 {
        m *= 2.0;
        e -= 1;
    }
    if !(-127..=127).contains(&e) {
        return None;
    }
    let n = m as u32 & 0x7FFF_FFFF | if v < 0.0 { 0x8000_0000 } else { 0 };
    let b = n.to_le_bytes();
    Some([b[0], b[1], b[2], b[3], (e + 128) as u8])
}
/// As PRINT shows them: nine figures.
pub fn show(v: f64) -> String {
    if v == 0.0 {
        return "0".into();
    }
    let e = v.abs().log10().floor() as i32;
    if (-3..9).contains(&e) {
        let s = format!("{:.*}", (8 - e).max(0) as usize, v);
        return if s.contains('.') { s.trim_end_matches('0').trim_end_matches('.').to_string() } else { s };
    }
    let s = format!("{v:.8E}");
    let (m, x) = s.split_once('E').unwrap();
    let x: i32 = x.parse().unwrap();
    format!("{}E{}{:02}", m.trim_end_matches('0').trim_end_matches('.'), if x < 0 { '-' } else { '+' }, x.abs())
}

/// What a character of the CPC's is in Unicode, roughly.
pub fn character(b: u8) -> char {
    match b {
        0xA3 => '£',
        0x5E => '↑',
        32..=126 => b as char,
        _ => '·',
    }
}

/// Where BASIC 1.0 keeps things: the program, the pointers to its end, to the
/// variables, the arrays and the end of those, and to the line it's on.
pub const PROGRAM: u16 = 0x170;
pub const END: u16 = 0xAE83;
pub const VARIABLES: u16 = 0xAE85;
pub const ARRAYS: u16 = 0xAE87;
pub const FREE: u16 = 0xAE89;
pub const CURRENT: u16 = 0xAE36;
/// In its ROM, where it starts each statement.
pub const STATEMENT: u16 = 0xDD7C;

pub struct Variable {
    pub name: String,
    pub value: String,
    /// Where its value is.
    pub address: u16,
    pub kind: &'static str,
}

/// A running program's variables and arrays.
pub fn variables(ram: &[u8]) -> Vec<Variable> {
    let word = |a: usize| u16::from_le_bytes([ram[a & 0xFFFF], ram[(a + 1) & 0xFFFF]]) as usize;
    let mut out = vec![];
    let value = |kind: u8, at: usize| -> (String, usize) {
        match kind & 7 {
            1 => ((word(at) as u16 as i16).to_string(), 2),
            2 => {
                let (n, a) = (ram[at & 0xFFFF] as usize, word(at + 1));
                (format!("\"{}\"", (0..n).map(|i| character(ram[(a + i) & 0xFFFF])).collect::<String>()), 3)
            }
            _ => (show(real(&[0, 1, 2, 3, 4].map(|i| ram[(at + i) & 0xFFFF]))), 5),
        }
    };
    for (from, to, array) in [(VARIABLES, ARRAYS, false), (ARRAYS, FREE, true)] {
        let (mut at, end) = (word(from as usize), word(to as usize));
        while at + 4 < end && end < 0xC000 && out.len() < 1000 {
            at += 2;
            let mut name = String::new();
            while at < end && name.len() < 41 {
                let c = ram[at];
                at += 1;
                name.push((c & 0x7F) as char);
                if c & 0x80 != 0 {
                    break;
                }
            }
            let t = ram[at];
            at += 1;
            let (suffix, kind) = match t & 7 {
                1 => ("%", "Integer"),
                2 => ("$", "String"),
                _ => ("", "Real"),
            };
            if t & 0x40 != 0 {
                // DEF FN's: where it's defined.
                at += 2;
                continue;
            }
            if array {
                let size = word(at);
                let n = ram[(at + 2) & 0xFFFF] as usize;
                let mut d: Vec<String> = (0..n.min(16)).map(|i| (word(at + 3 + i * 2) as i32 - 1).to_string()).collect();
                d.reverse();
                let first = at + 3 + n * 2;
                let mut v = vec![];
                let mut k = first;
                while k < at + 2 + size && v.len() < 16 {
                    let (s, n) = value(t, k);
                    v.push(s);
                    k += n;
                }
                let more = if k < at + 2 + size { ", …" } else { "" };
                out.push(Variable { name: format!("{}{suffix}({})", name.to_lowercase(), d.join(",")), value: v.join(", ") + more, address: first as u16, kind: "Array" });
                at += 2 + size;
            } else {
                let (v, n) = value(t, at);
                out.push(Variable { name: name.to_lowercase() + suffix, value: v, address: at as u16, kind });
                at += n;
            }
        }
    }
    out
}

pub struct Line {
    pub number: u16,
    /// Where it is, from the start of the program.
    pub at: usize,
    pub text: String,
}

/// A tokenised program's lines.
pub fn list(d: &[u8]) -> Vec<Line> {
    let mut out = vec![];
    let mut at = 0;
    while at + 4 <= d.len() {
        let n = u16::from_le_bytes([d[at], d[at + 1]]) as usize;
        if n < 5 || at + n > d.len() {
            break;
        }
        out.push(Line { number: u16::from_le_bytes([d[at + 2], d[at + 3]]), at, text: line_text(&d[at + 4..at + n], d) });
        at += n;
    }
    out
}

pub fn text(d: &[u8]) -> String {
    list(d).iter().map(|l| format!("{} {}\n", l.number, l.text)).collect()
}

fn line_text(d: &[u8], program: &[u8]) -> String {
    let mut o = String::new();
    let mut i = 0;
    let b = |i: usize| d.get(i).copied().unwrap_or(0);
    let mut raw = false;
    let mut quoted = false;
    // Whether what comes next needs keeping apart from what's just been written.
    let mut after_word = false;
    let mut after_fn = false;
    while i < d.len() && (d[i] != 0) {
        let t = d[i];
        i += 1;
        if raw || quoted {
            if t == b'"' && !raw {
                quoted = false;
            }
            o.push(if t == 0x5E { '^' } else { character(t) });
            continue;
        }
        let mut word = String::new();
        let mut name = false;
        match t {
            1 if matches!(b(i), 0x97 | 0xC0) => continue,
            1 => word.push(':'),
            2..=13 => {
                i += 2;
                while i < d.len() {
                    let c = d[i];
                    i += 1;
                    word.push((c & 0x7F) as char);
                    if c & 0x80 != 0 {
                        break;
                    }
                }
                match t {
                    2 => word.push('%'),
                    3 => word.push('$'),
                    4 => word.push('!'),
                    _ => {}
                }
                name = true;
            }
            0x0E..=0x18 => {
                word = (t - 0x0E).to_string();
                name = true;
            }
            0x19 => {
                word = b(i).to_string();
                i += 1;
                name = true;
            }
            0x1A..=0x1E => {
                let v = u16::from_le_bytes([b(i), b(i + 1)]);
                i += 2;
                word = match t {
                    0x1B => format!("&X{v:b}"),
                    0x1C => format!("&{v:X}"),
                    // It's become the line's address: &170 is where programs start.
                    0x1D => {
                        let at = (v as usize + 1).wrapping_sub(0x170);
                        program.get(at + 2..at + 4).map_or("?".into(), |n| u16::from_le_bytes([n[0], n[1]]).to_string())
                    }
                    _ => v.to_string(),
                };
                name = true;
            }
            0x1F => {
                word = show(real(&[b(i), b(i + 1), b(i + 2), b(i + 3), b(i + 4)]));
                i += 5;
                name = true;
            }
            b'"' => {
                quoted = true;
                word.push('"');
            }
            0x7C => {
                i += 1;
                word.push('|');
                while i < d.len() {
                    let c = d[i];
                    i += 1;
                    word.push((c & 0x7F) as char);
                    if c & 0x80 != 0 {
                        break;
                    }
                }
            }
            0xFF => {
                word = function_name(b(i)).unwrap_or("?").into();
                i += 1;
                name = true;
            }
            0x80.. => {
                word = word_name(t).unwrap_or("?").into();
                name = word.as_bytes()[0].is_ascii_alphabetic();
                raw = matches!(t, 0xC5 | 0xC0);
            }
            _ => word.push(character(t)),
        }
        let joined = |c: Option<char>| c.is_some_and(|c| c.is_ascii_alphanumeric());
        let starts = joined(word.chars().next());
        if name && starts && !after_fn && joined(o.chars().last()) || after_word && starts {
            o.push(' ');
        }
        // FN runs into its name.
        after_word = (t >= 0x80 && t != 0xFF && t != 0xE4) && joined(word.chars().last());
        after_fn = t == 0xE4;
        o += &word;
    }
    o
}

/// Makes a program from text, as if each line were typed.
pub fn tokenise(text: &str) -> Result<Vec<u8>, String> {
    let mut lines = std::collections::BTreeMap::new();
    for (i, l) in text.lines().enumerate() {
        let l = l.trim();
        if l.is_empty() || l.starts_with('\x1A') {
            continue;
        }
        let digits = l.bytes().take_while(|c| c.is_ascii_digit()).count();
        let n: u32 = l[..digits].parse().map_err(|_| format!("Line {} of the text has no line number.", i + 1))?;
        if n == 0 || n > 65535 {
            return Err(format!("There can’t be a line {n}."));
        }
        let rest = &l[digits..];
        let body = tokenise_line(rest.strip_prefix(' ').unwrap_or(rest));
        if body.len() > 250 {
            return Err(format!("Line {n} is too long."));
        }
        lines.insert(n as u16, body);
    }
    let mut out = vec![];
    for (n, b) in lines {
        out.extend((b.len() as u16 + 5).to_le_bytes());
        out.extend(n.to_le_bytes());
        out.extend(b);
        out.push(0);
    }
    out.extend([0, 0]);
    Ok(out)
}

fn tokenise_line(text: &str) -> Vec<u8> {
    let s: Vec<u8> = text.chars().filter_map(|c| match c {
        '£' => Some(0xA3),
        '↑' => Some(b'^'),
        '“' | '”' => Some(b'"'),
        '‘' | '’' => Some(b'\''),
        c => u8::try_from(c as u32).ok(),
    }).collect();
    let mut o = vec![];
    let mut i = 0;
    // After GOTO and the like, numbers are lines.
    let mut to_line = false;
    while i < s.len() {
        let c = s[i];
        let next = |n: usize| s.get(i + n).copied().unwrap_or(0);
        if c == b'"' {
            let end = s[i + 1..].iter().position(|c| *c == b'"').map_or(s.len(), |n| i + n + 2);
            o.extend(&s[i..end]);
            i = end;
            continue;
        }
        if c.is_ascii_digit() || c == b'.' && next(1).is_ascii_digit() {
            let from = i;
            while i < s.len() && (s[i].is_ascii_digit()) {
                i += 1;
            }
            let whole = std::str::from_utf8(&s[from..i]).unwrap().parse::<u32>().ok();
            if to_line && from < i {
                o.push(0x1E);
                o.extend((whole.unwrap_or(0) as u16).to_le_bytes());
                continue;
            }
            let mut real = false;
            if i < s.len() && s[i] == b'.' {
                real = true;
                i += 1;
                while i < s.len() && s[i].is_ascii_digit() {
                    i += 1;
                }
            }
            if i < s.len() && s[i] | 32 == b'e' {
                let sign = matches!(s.get(i + 1), Some(b'+' | b'-')) as usize;
                if s.get(i + 1 + sign).is_some_and(|c| c.is_ascii_digit()) {
                    real = true;
                    i += 1 + sign;
                    while i < s.len() && s[i].is_ascii_digit() {
                        i += 1;
                    }
                }
            }
            match whole {
                Some(n @ 0..=9) if !real => o.push(0x0E + n as u8),
                Some(n @ 10..=255) if !real => o.extend([0x19, n as u8]),
                Some(n @ 256..=32767) if !real => {
                    o.push(0x1A);
                    o.extend((n as u16).to_le_bytes());
                }
                _ => {
                    o.push(0x1F);
                    let v: f64 = std::str::from_utf8(&s[from..i]).unwrap().parse().unwrap_or(0.0);
                    o.extend(to_real(v).unwrap_or([0xFF, 0xFF, 0xFF, 0x7F, 0xFF]));
                }
            }
            continue;
        }
        if c == b'&' {
            let kind = next(1) | 32;
            let (skip, radix, token) = match kind {
                b'x' => (2, 2, 0x1B),
                b'h' => (2, 16, 0x1C),
                _ => (1, 16, 0x1C),
            };
            let from = i + skip;
            let mut end = from;
            while end < s.len() && (s[end] as char).is_digit(radix) {
                end += 1;
            }
            let v = std::str::from_utf8(&s[from..end]).ok().and_then(|t| u32::from_str_radix(t, radix).ok()).unwrap_or(0) as u16;
            o.push(token);
            o.extend(v.to_le_bytes());
            i = end;
            continue;
        }
        if c == b'\'' {
            o.extend([1, 0xC0]);
            o.extend(&s[i + 1..]);
            return o;
        }
        if c == b'|' {
            o.extend([0x7C, 0]);
            i += 1;
            let from = i;
            while i < s.len() && (s[i].is_ascii_alphanumeric() || s[i] == b'.') {
                o.push(s[i].to_ascii_uppercase());
                i += 1;
            }
            if i > from {
                *o.last_mut().unwrap() |= 0x80;
            }
            continue;
        }
        if c.is_ascii_alphabetic() {
            let from = i;
            while i < s.len() && (s[i].is_ascii_alphanumeric() || s[i] == b'.') {
                i += 1;
            }
            let word = std::str::from_utf8(&s[from..i]).unwrap().to_uppercase();
            let suffix = s.get(i).copied().unwrap_or(0);
            let dollar = if suffix == b'$' { format!("{word}$") } else { String::new() };
            let find = |w: &str| -> Option<Vec<u8>> {
                if w.is_empty() {
                    return None;
                }
                if let Some(n) = WORDS.iter().position(|x| *x == w).filter(|n| *n < 0x5D) {
                    return Some(vec![0x80 + n as u8]);
                }
                if let Some(l) = LATER.iter().find(|l| l.1 == w) {
                    return Some(vec![l.0]);
                }
                FUNCTIONS.iter().chain([&VPOS]).find(|f| f.1 == w && !matches!(f.0, 0x49 | 0x7E)).map(|f| vec![0xFF, f.0])
            };
            let mut token = find(&dollar);
            if token.is_some() {
                i += 1;
            } else {
                token = find(&word);
                // ON BREAK, ON SQ and ON ERROR GOTO are words of their own.
                if word == "ON" {
                    for (n, w) in [(0xB3, &["BREAK"][..]), (0xB4, &["ERROR", "GOTO"]), (0xB5, &["SQ"])] {
                        let mut k = i;
                        let ok = w.iter().all(|w| {
                            while s.get(k) == Some(&b' ') {
                                k += 1;
                            }
                            let yes = s[k..].len() >= w.len() && s[k..k + w.len()].eq_ignore_ascii_case(w.as_bytes()) && !s.get(k + w.len()).is_some_and(|c| c.is_ascii_alphanumeric());
                            k += w.len();
                            yes
                        });
                        // (Turning errors off is one word, 0 and all; ON ERROR GOTO a line is three.)
                        if ok && n == 0xB4 {
                            while s.get(k) == Some(&b' ') {
                                k += 1;
                            }
                            if s.get(k) != Some(&b'0') || s.get(k + 1).is_some_and(|c| c.is_ascii_digit()) {
                                continue;
                            }
                            k += 1;
                        }
                        if ok {
                            token = Some(vec![n]);
                            i = k;
                            break;
                        }
                    }
                }
            }
            if token.is_none() && word.starts_with("FN") && word.len() > 2 {
                token = Some(vec![0xE4]);
                i = from + 2;
            }
            let Some(t) = token else {
                o.push(match suffix {
                    b'%' => 2,
                    b'$' => 3,
                    b'!' => 4,
                    _ => 13,
                });
                o.extend([0, 0]);
                o.extend(&s[from..i]);
                *o.last_mut().unwrap() |= 0x80;
                if matches!(suffix, b'%' | b'$' | b'!') {
                    i += 1;
                }
                to_line = false;
                continue;
            };
            to_line = matches!(t[0], 0x81 | 0x92 | 0x96 | 0x97 | 0x9F | 0xA0 | 0xA7 | 0xC6 | 0xC7 | 0xC8 | 0xCA | 0xEB | 0xE3);
            if t[0] == 0x97 {
                o.push(1);
            }
            o.extend(&t);
            match t[0] {
                0xC5 => {
                    o.extend(&s[i..]);
                    return o;
                }
                0x8C => {
                    // DATA is kept as it's written.
                    let mut quoted = false;
                    while i < s.len() && (quoted || s[i] != b':') {
                        quoted ^= s[i] == b'"';
                        o.push(s[i]);
                        i += 1;
                    }
                }
                0x8E..=0x90 => {
                    // DEFINT, DEFREAL and DEFSTR's letters are letters, not variables.
                    while i < s.len() && s[i] != b':' {
                        o.push(s[i]);
                        i += 1;
                    }
                }
                _ => {}
            }
            continue;
        }
        let two = [c, next(1)];
        let (token, n) = match &two {
            b">=" | b"=>" => (0xF0, 2),
            b"<>" => (0xF2, 2),
            b"<=" | b"=<" => (0xF3, 2),
            _ => match c {
                b':' => (1, 1),
                b'?' => (0xBF, 1),
                b'>' => (0xEE, 1),
                b'=' => (0xEF, 1),
                b'<' => (0xF1, 1),
                b'+' => (0xF4, 1),
                b'-' => (0xF5, 1),
                b'*' => (0xF6, 1),
                b'/' => (0xF7, 1),
                b'^' => (0xF8, 1),
                b'\\' => (0xF9, 1),
                c => (c, 1),
            },
        };
        if !matches!(c, b',' | b' ' | b'-' | b'=') {
            to_line = false;
        }
        o.push(token);
        i += n;
    }
    // A space at the end of a line goes.
    while o.last() == Some(&b' ') {
        o.pop();
    }
    o
}
