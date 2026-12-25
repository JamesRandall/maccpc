//! The keyboard: each key as the row it's in (high digit) and the bit (low).

pub const KEYS: [(&str, u8); 80] = [
    ("up", 0x00), ("right", 0x01), ("down", 0x02), ("f9", 0x03), ("f6", 0x04), ("f3", 0x05), ("enter", 0x06), ("f.", 0x07),
    ("left", 0x10), ("copy", 0x11), ("f7", 0x12), ("f8", 0x13), ("f5", 0x14), ("f1", 0x15), ("f2", 0x16), ("f0", 0x17),
    ("clr", 0x20), ("[", 0x21), ("return", 0x22), ("]", 0x23), ("f4", 0x24), ("shift", 0x25), ("\\", 0x26), ("control", 0x27),
    ("^", 0x30), ("-", 0x31), ("@", 0x32), ("p", 0x33), (";", 0x34), (":", 0x35), ("/", 0x36), (".", 0x37),
    ("0", 0x40), ("9", 0x41), ("o", 0x42), ("i", 0x43), ("l", 0x44), ("k", 0x45), ("m", 0x46), (",", 0x47),
    ("8", 0x50), ("7", 0x51), ("u", 0x52), ("y", 0x53), ("h", 0x54), ("j", 0x55), ("n", 0x56), ("space", 0x57),
    ("6", 0x60), ("5", 0x61), ("r", 0x62), ("t", 0x63), ("g", 0x64), ("f", 0x65), ("b", 0x66), ("v", 0x67),
    ("4", 0x70), ("3", 0x71), ("e", 0x72), ("w", 0x73), ("s", 0x74), ("d", 0x75), ("c", 0x76), ("x", 0x77),
    ("1", 0x80), ("2", 0x81), ("esc", 0x82), ("q", 0x83), ("tab", 0x84), ("a", 0x85), ("capslock", 0x86), ("z", 0x87),
    ("joy up", 0x90), ("joy down", 0x91), ("joy left", 0x92), ("joy right", 0x93), ("joy fire 2", 0x94), ("joy fire 1", 0x95), ("joy fire 3", 0x96), ("del", 0x97),
];

/// A key by its name, forgivingly.
pub fn named(n: &str) -> Option<u8> {
    let l = n.trim().to_lowercase();
    let l = match l.as_str() {
        " " | "spacebar" => "space",
        "escape" => "esc",
        "ctrl" => "control",
        "delete" | "backspace" => "del",
        "\n" => "return",
        "£" => "^",
        "caps lock" | "caps" => "capslock",
        "fire" | "joy fire" | "fire1" | "fire 1" => "joy fire 1",
        "fire2" | "fire 2" => "joy fire 2",
        s => s,
    };
    KEYS.iter().find(|k| k.0 == l).map(|k| k.1)
}

/// The key that types a character, whether it needs SHIFT, and CONTROL.
pub fn for_character(c: u8) -> Option<(u8, bool, bool)> {
    let plain = |s: &str| KEYS.iter().find(|k| k.0 == s).map(|k| (k.1, false, false));
    const SHIFTED: [(u8, &str); 25] = [
        (b'!', "1"), (b'"', "2"), (b'#', "3"), (b'$', "4"), (b'%', "5"), (b'&', "6"), (b'\'', "7"), (b'(', "8"), (b')', "9"), (b'_', "0"), (b'=', "-"), (0xA3, "^"),
        (b'|', "@"), (b'{', "["), (b'}', "]"), (b'+', ";"), (b'*', ":"), (b'`', "\\"), (b'?', "/"), (b'<', ","), (b'>', "."), (b'~', "^"), (0, ""), (0, ""), (0, ""),
    ];
    match c {
        b'\n' => plain("return"),
        b' ' => plain("space"),
        b'\t' => plain("tab"),
        8 | 127 => plain("del"),
        27 => plain("esc"),
        b'a'..=b'z' => plain(std::str::from_utf8(&[c]).unwrap()),
        b'A'..=b'Z' => plain(std::str::from_utf8(&[c.to_ascii_lowercase()]).unwrap()).map(|k| (k.0, true, false)),
        2..=7 | 11..=26 => plain(std::str::from_utf8(&[c + 96]).unwrap()).map(|k| (k.0, false, true)),
        _ => SHIFTED.iter().find(|s| s.0 == c && c != 0).and_then(|s| plain(s.1)).map(|k| (k.0, true, false)).or_else(|| plain(std::str::from_utf8(&[c]).ok()?)),
    }
}
