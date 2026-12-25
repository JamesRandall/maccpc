//! Files on AMSDOS and CP/M discs: listing, reading, writing and deleting them.

use crate::disc::Disc;

/// The 128 bytes in front of BASIC and binary files.
#[derive(Clone, Debug, PartialEq)]
pub struct Header {
    /// 0 BASIC, 1 protected BASIC, 2 binary, 3 protected binary, &16 ASCII.
    pub kind: u8,
    pub load: u16,
    pub length: u32,
    pub entry: u16,
}

pub fn header(d: &[u8]) -> Option<Header> {
    if d.len() < 128 {
        return None;
    }
    let word = |i: usize| u16::from_le_bytes([d[i], d[i + 1]]);
    let sum = d[..67].iter().fold(0u16, |s, b| s.wrapping_add(*b as u16));
    if sum != word(67) || sum == 0 {
        return None;
    }
    let length = d[64] as u32 | (d[65] as u32) << 8 | (d[66] as u32) << 16;
    Some(Header { kind: d[18], load: word(21), length: if length == 0 { word(24) as u32 } else { length }, entry: word(26) })
}

pub fn with_header(name: &str, h: &Header, d: &[u8]) -> Vec<u8> {
    let mut o = vec![0u8; 128];
    o[1..12].copy_from_slice(&eleven(name));
    o[18] = h.kind;
    o[21..23].copy_from_slice(&h.load.to_le_bytes());
    o[23] = 0xFF;
    o[24..26].copy_from_slice(&(d.len() as u16).to_le_bytes());
    o[26..28].copy_from_slice(&h.entry.to_le_bytes());
    o[64..67].copy_from_slice(&(d.len() as u32).to_le_bytes()[..3]);
    let sum = o[..67].iter().fold(0u16, |s, b| s.wrapping_add(*b as u16));
    o[67..69].copy_from_slice(&sum.to_le_bytes());
    o.extend(d);
    o
}

pub fn kind_name(k: u8) -> &'static str {
    match k {
        0 => "BASIC",
        1 => "Protected BASIC",
        2 => "Binary",
        3 => "Protected binary",
        0x16 => "Text",
        _ => "Data",
    }
}

fn eleven(name: &str) -> [u8; 11] {
    let mut o = [b' '; 11];
    let (stem, ext) = name.rsplit_once('.').unwrap_or((name, ""));
    let ok = |c: &char| c.is_ascii_graphic() && !"<>.,;:=?*[]|()/\\\"".contains(*c);
    for (i, c) in stem.chars().filter(ok).take(8).enumerate() {
        o[i] = c.to_ascii_uppercase() as u8;
    }
    for (i, c) in ext.chars().filter(ok).take(3).enumerate() {
        o[8 + i] = c.to_ascii_uppercase() as u8;
    }
    o
}
fn dotted(e: &[u8]) -> String {
    let t = |b: &[u8]| b.iter().map(|c| (c & 0x7F) as char).collect::<String>().trim_end().to_string();
    let (n, x) = (t(&e[..8]), t(&e[8..11]));
    if x.is_empty() { n } else { format!("{n}.{x}") }
}

#[derive(Clone, Debug)]
pub struct File {
    pub user: u8,
    pub name: String,
    pub size: usize,
    pub read_only: bool,
    pub hidden: bool,
    pub header: Option<Header>,
}

/// How a disc's laid out.
pub struct Layout {
    first: u8,
    reserved: usize,
    per_track: usize,
    blocks: usize,
    pub name: &'static str,
}

const ENTRIES: usize = 64;

impl Layout {
    pub fn of(d: &Disc) -> Option<Layout> {
        let ids = d.track(0, 0)?.sectors.iter().filter(|s| s.id[3] == 2).map(|s| s.id[2]).min()?;
        let (first, reserved, per_track, name) = match ids & 0xC0 {
            0xC0 => (0xC1, 0, 9, "Data"),
            0x40 => (0x41, 2, 9, "System"),
            _ if ids == 1 => (1, 1, 8, "IBM"),
            _ => return None,
        };
        let tracks = (d.tracks.len() / d.sides).min(42);
        Some(Layout { first, reserved, per_track, blocks: (tracks.saturating_sub(reserved) * per_track / 2).min(255), name })
    }

    fn sector<'a>(&self, d: &'a Disc, n: usize) -> Option<&'a [u8]> {
        let s = d.sector(n / self.per_track + self.reserved, self.first + (n % self.per_track) as u8)?;
        s.copy(0).get(..512)
    }
    fn sector_mut<'a>(&self, d: &'a mut Disc, n: usize) -> Option<&'a mut [u8]> {
        let r = self.first + (n % self.per_track) as u8;
        d.track_mut(n / self.per_track + self.reserved, 0)?.sectors.iter_mut().find(|s| s.id[2] == r)?.data.get_mut(..512)
    }
    fn directory(&self, d: &Disc) -> Vec<[u8; 32]> {
        (0..4).filter_map(|i| self.sector(d, i)).flat_map(|s| s.chunks(32).map(|e| e.try_into().unwrap()).collect::<Vec<_>>()).collect()
    }
    fn set_directory(&self, d: &mut Disc, e: &[[u8; 32]]) -> bool {
        for (i, c) in e.chunks(16).enumerate() {
            let Some(s) = self.sector_mut(d, i) else { return false };
            for (k, x) in c.iter().enumerate() {
                s[k * 32..][..32].copy_from_slice(x);
            }
        }
        d.writes += 1;
        true
    }
    pub fn free(&self, d: &Disc) -> usize {
        let used: std::collections::HashSet<u8> = self.directory(d).iter().filter(|e| e[0] < 16).flat_map(|e| e[16..].to_vec()).filter(|b| *b > 1).collect();
        self.blocks.saturating_sub(2 + used.len())
    }
}

fn extent(e: &[u8; 32]) -> usize {
    (e[12] & 31) as usize + (e[14] & 63) as usize * 32
}
fn same(e: &[u8; 32], user: u8, name: &[u8; 11]) -> bool {
    e[0] == user && (0..11).all(|i| e[1 + i] & 0x7F == name[i])
}

pub fn list(d: &Disc) -> Vec<File> {
    let Some(l) = Layout::of(d) else { return vec![] };
    let mut out: Vec<File> = vec![];
    for e in l.directory(d) {
        if e[0] > 15 || e[1..12].iter().any(|c| c & 0x7F < 32) {
            continue;
        }
        let name = dotted(&e[1..12]);
        let size = extent(&e) * 16384 + (e[15] as usize).min(128) * 128;
        match out.iter_mut().find(|f| f.name == name && f.user == e[0]) {
            Some(f) => f.size = f.size.max(size),
            None => out.push(File { user: e[0], name, size, read_only: e[9] & 0x80 != 0, hidden: e[10] & 0x80 != 0, header: None }),
        }
    }
    for f in &mut out {
        f.header = read(d, f.user, &f.name).and_then(|b| header(&b));
    }
    out.sort_by(|a, b| (a.user, &a.name).cmp(&(b.user, &b.name)));
    out
}

/// A file's bytes, with its header if it has one.
pub fn read(d: &Disc, user: u8, name: &str) -> Option<Vec<u8>> {
    let l = Layout::of(d)?;
    let n = eleven(name);
    let mut e: Vec<[u8; 32]> = l.directory(d).into_iter().filter(|e| same(e, user, &n)).collect();
    if e.is_empty() {
        return None;
    }
    e.sort_by_key(extent);
    let mut out = vec![];
    for x in &e {
        let mut part = vec![];
        for b in x[16..].iter().filter(|b| **b != 0) {
            for i in 0..2 {
                part.extend_from_slice(l.sector(d, *b as usize * 2 + i).unwrap_or(&[0xE5; 512]));
            }
        }
        part.truncate((x[15] as usize).min(128) * 128);
        out.extend(part);
    }
    Some(out)
}

pub fn delete(d: &mut Disc, user: u8, name: &str) -> bool {
    let Some(l) = Layout::of(d) else { return false };
    let n = eleven(name);
    let mut e = l.directory(d);
    let mut found = false;
    for x in e.iter_mut().filter(|x| same(x, user, &n)) {
        x[0] = 0xE5;
        found = true;
    }
    found && l.set_directory(d, &e)
}

pub fn write(d: &mut Disc, user: u8, name: &str, data: &[u8]) -> Result<(), String> {
    let l = Layout::of(d).ok_or("That disc isn’t one AMSDOS can write to.")?;
    let n = eleven(name);
    if n[0] == b' ' {
        return Err("It needs a name AMSDOS can use.".into());
    }
    delete(d, user, name);
    let mut e = l.directory(d);
    let used: std::collections::HashSet<u8> = e.iter().filter(|e| e[0] < 16).flat_map(|e| e[16..].to_vec()).collect();
    let mut free = (2..l.blocks).filter(|b| !used.contains(&(*b as u8)));
    let extents = data.len().div_ceil(16384).max(1);
    if e.iter().filter(|x| x[0] == 0xE5).count() < extents || data.len().div_ceil(1024) > l.free(d) || e.len() < ENTRIES {
        return Err("There isn’t room on the disc.".into());
    }
    for x in 0..extents {
        let part = &data[x * 16384..data.len().min((x + 1) * 16384)];
        let mut entry = [0u8; 32];
        entry[0] = user;
        entry[1..12].copy_from_slice(&n);
        (entry[12], entry[14]) = ((x & 31) as u8, (x >> 5) as u8);
        entry[15] = part.len().div_ceil(128) as u8;
        for (i, block) in part.chunks(1024).enumerate() {
            let b = free.next().ok_or("There isn’t room on the disc.")?;
            entry[16 + i] = b as u8;
            for (k, s) in block.chunks(512).enumerate() {
                let to = l.sector_mut(d, b * 2 + k).ok_or("Part of the disc isn’t formatted.")?;
                to.fill(0x1A);
                to[..s.len()].copy_from_slice(s);
            }
        }
        let at = e.iter().position(|x| x[0] == 0xE5).unwrap();
        e[at] = entry;
    }
    l.set_directory(d, &e);
    Ok(())
}

/// What to type to start a disc: its likeliest program, or CP/M.
pub fn start_command(d: &Disc) -> Option<String> {
    let files = list(d);
    let boots = d.sector(0, 0x41).is_some_and(|s| {
        let b = s.copy(0);
        b.len() == 512 && b.iter().any(|x| *x != b[0])
    });
    let mut best: Option<(i32, String)> = None;
    for f in files.iter().filter(|f| f.user == 0) {
        let (stem, ext) = f.name.split_once('.').unwrap_or((&f.name, ""));
        if stem.is_empty() || stem.starts_with('-') && stem.ends_with('-') {
            continue;
        }
        let kind = f.header.as_ref().map(|h| h.kind);
        let mut score = match (ext, kind) {
            ("BAS", Some(0 | 1)) => 50,
            ("", Some(0 | 1)) => 45,
            ("BIN", Some(2 | 3)) => 30,
            ("", Some(2 | 3)) => 28,
            (_, Some(0 | 1)) => 25,
            ("BAS", None) => 20,
            _ => continue,
        };
        if matches!(stem, "DISC" | "DISK" | "RUN" | "START" | "GO" | "GAME" | "LOADER" | "MENU" | "BOOT" | "PLAY") {
            score += 20;
        }
        // A binary that couldn't be run isn't what starts it.
        if matches!(kind, Some(2 | 3)) && f.header.as_ref().is_some_and(|h| h.entry == 0) {
            score -= 15;
        }
        if f.hidden {
            score -= 30;
        }
        if best.as_ref().is_none_or(|b| score > b.0) {
            best = Some((score, if ext.is_empty() || ext == "BAS" || ext == "BIN" { stem.to_string() } else { f.name.clone() }));
        }
    }
    match best {
        Some((_, n)) => Some(format!("run\"{}", n.to_lowercase())),
        None if boots => Some("|cpm".into()),
        None => None,
    }
}
