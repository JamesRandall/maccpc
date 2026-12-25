//! Names for addresses: assemblers' symbol files, the firmware's own, and where source lines are.

use std::collections::{BTreeMap, HashMap};
use std::path::Path;

/// The firmware's jumpblocks: where each starts, and its entries three bytes apart.
const FIRMWARE: [(u16, &str); 4] = [
    (0xBB00, "KM_INITIALISE KM_RESET KM_WAIT_CHAR KM_READ_CHAR KM_CHAR_RETURN KM_SET_EXPAND KM_GET_EXPAND KM_EXP_BUFFER KM_WAIT_KEY KM_READ_KEY KM_TEST_KEY KM_GET_STATE KM_GET_JOYSTICK KM_SET_TRANSLATE KM_GET_TRANSLATE KM_SET_SHIFT KM_GET_SHIFT KM_SET_CONTROL KM_GET_CONTROL KM_SET_REPEAT KM_GET_REPEAT KM_SET_DELAY KM_GET_DELAY KM_ARM_BREAK KM_DISARM_BREAK KM_BREAK_EVENT \
TXT_INITIALISE TXT_RESET TXT_VDU_ENABLE TXT_VDU_DISABLE TXT_OUTPUT TXT_WR_CHAR TXT_RD_CHAR TXT_SET_GRAPHIC TXT_WIN_ENABLE TXT_GET_WINDOW TXT_CLEAR_WINDOW TXT_SET_COLUMN TXT_SET_ROW TXT_SET_CURSOR TXT_GET_CURSOR TXT_CUR_ENABLE TXT_CUR_DISABLE TXT_CUR_ON TXT_CUR_OFF TXT_VALIDATE TXT_PLACE_CURSOR TXT_REMOVE_CURSOR TXT_SET_PEN TXT_GET_PEN TXT_SET_PAPER TXT_GET_PAPER TXT_INVERSE TXT_SET_BACK TXT_GET_BACK TXT_GET_MATRIX TXT_SET_MATRIX TXT_SET_M_TABLE TXT_GET_M_TABLE TXT_GET_CONTROLS TXT_STR_SELECT TXT_SWAP_STREAMS \
GRA_INITIALISE GRA_RESET GRA_MOVE_ABSOLUTE GRA_MOVE_RELATIVE GRA_ASK_CURSOR GRA_SET_ORIGIN GRA_GET_ORIGIN GRA_WIN_WIDTH GRA_WIN_HEIGHT GRA_GET_W_WIDTH GRA_GET_W_HEIGHT GRA_CLEAR_WINDOW GRA_SET_PEN GRA_GET_PEN GRA_SET_PAPER GRA_GET_PAPER GRA_PLOT_ABSOLUTE GRA_PLOT_RELATIVE GRA_TEST_ABSOLUTE GRA_TEST_RELATIVE GRA_LINE_ABSOLUTE GRA_LINE_RELATIVE GRA_WR_CHAR \
SCR_INITIALISE SCR_RESET SCR_SET_OFFSET SCR_SET_BASE SCR_GET_LOCATION SCR_SET_MODE SCR_GET_MODE SCR_CLEAR SCR_CHAR_LIMITS SCR_CHAR_POSITION SCR_DOT_POSITION SCR_NEXT_BYTE SCR_PREV_BYTE SCR_NEXT_LINE SCR_PREV_LINE SCR_INK_ENCODE SCR_INK_DECODE SCR_SET_INK SCR_GET_INK SCR_SET_BORDER SCR_GET_BORDER SCR_SET_FLASHING SCR_GET_FLASHING SCR_FILL_BOX SCR_FLOOD_BOX SCR_CHAR_INVERT SCR_HW_ROLL SCR_SW_ROLL SCR_UNPACK SCR_REPACK SCR_ACCESS SCR_PIXELS SCR_HORIZONTAL SCR_VERTICAL \
CAS_INITIALISE CAS_SET_SPEED CAS_NOISY CAS_START_MOTOR CAS_STOP_MOTOR CAS_RESTORE_MOTOR CAS_IN_OPEN CAS_IN_CLOSE CAS_IN_ABANDON CAS_IN_CHAR CAS_IN_DIRECT CAS_RETURN CAS_TEST_EOF CAS_OUT_OPEN CAS_OUT_CLOSE CAS_OUT_ABANDON CAS_OUT_CHAR CAS_OUT_DIRECT CAS_CATALOG CAS_WRITE CAS_READ CAS_CHECK \
SOUND_RESET SOUND_QUEUE SOUND_CHECK SOUND_ARM_EVENT SOUND_RELEASE SOUND_HOLD SOUND_CONTINUE SOUND_AMPL_ENVELOPE SOUND_TONE_ENVELOPE SOUND_A_ADDRESS SOUND_T_ADDRESS \
KL_CHOKE_OFF KL_ROM_WALK KL_INIT_BACK KL_LOG_EXT KL_FIND_COMMAND KL_NEW_FRAME_FLY KL_ADD_FRAME_FLY KL_DEL_FRAME_FLY KL_NEW_FAST_TICKER KL_ADD_FAST_TICKER KL_DEL_FAST_TICKER KL_ADD_TICKER KL_DEL_TICKER KL_INIT_EVENT KL_EVENT KL_SYNC_RESET KL_DEL_SYNCHRONOUS KL_NEXT_SYNC KL_DO_SYNC KL_DONE_SYNC KL_EVENT_DISABLE KL_EVENT_ENABLE KL_DISARM_EVENT KL_TIME_PLEASE KL_TIME_SET \
MC_BOOT_PROGRAM MC_START_PROGRAM MC_WAIT_FLYBACK MC_SET_MODE MC_SCREEN_OFFSET MC_CLEAR_INKS MC_SET_INKS MC_RESET_PRINTER MC_PRINT_CHAR MC_BUSY_PRINTER MC_SEND_PRINTER MC_SOUND_REGISTER JUMP_RESTORE"),
    (0xB900, "KL_U_ROM_ENABLE KL_U_ROM_DISABLE KL_L_ROM_ENABLE KL_L_ROM_DISABLE KL_ROM_RESTORE KL_ROM_SELECT KL_CURR_SELECTION KL_PROBE_ROM KL_ROM_DESELECT KL_LDIR KL_LDDR KL_POLL_SYNCHRONOUS"),
    (0xBDCD, "TXT_DRAW_CURSOR TXT_UNDRAW_CURSOR TXT_WRITE_CHAR TXT_UNWRITE TXT_OUT_ACTION GRA_PLOT GRA_TEST GRA_LINE SCR_READ SCR_WRITE SCR_MODE_CLEAR KM_TEST_BREAK MC_WAIT_PRINTER"),
    (0x0000, "RESET_ENTRY"),
];

pub struct Symbols {
    /// Several can be at one address: the last named wins.
    by_address: BTreeMap<u16, String>,
    by_name: HashMap<String, u16>,
    firmware: BTreeMap<u16, &'static str>,
    pub files: Vec<String>,
    /// Address, file, line; in order. Line 0 ends some code.
    lines: Vec<(u16, u32, u32)>,
}
impl Default for Symbols {
    fn default() -> Self {
        let firmware = FIRMWARE.iter().flat_map(|(at, l)| l.split_whitespace().enumerate().map(move |(i, n)| (at + i as u16 * 3, n))).collect();
        Symbols { by_address: BTreeMap::new(), by_name: HashMap::new(), firmware, files: vec![], lines: vec![] }
    }
}

impl Symbols {
    pub fn len(&self) -> usize {
        self.by_name.len()
    }
    pub fn is_empty(&self) -> bool {
        self.by_name.is_empty()
    }
    pub fn clear(&mut self) {
        *self = Symbols::default();
    }
    pub fn add(&mut self, name: &str, address: u16) {
        self.by_name.insert(name.to_lowercase(), address);
        self.by_address.insert(address, name.into());
    }
    pub fn address(&self, name: &str) -> Option<u16> {
        let l = name.to_lowercase();
        self.by_name.get(&l).copied().or_else(|| self.firmware.iter().find(|f| f.1.eq_ignore_ascii_case(name)).map(|f| *f.0))
    }
    pub fn exact(&self, a: u16) -> Option<&str> {
        self.by_address.get(&a).map(|s| s.as_str()).or_else(|| self.firmware.get(&a).copied().filter(|_| a > 0))
    }
    /// The symbol an address is in, and how far.
    pub fn at(&self, a: u16) -> Option<(&str, u16)> {
        if let Some(n) = self.exact(a) {
            return Some((n, 0));
        }
        let (from, n) = self.by_address.range(..=a).next_back()?;
        (a - from < 0x400).then_some((n, a - from))
    }
    /// "main", "main+&14".
    pub fn describe(&self, a: u16) -> Option<String> {
        self.at(a).map(|(s, off)| if off == 0 { s.into() } else { format!("{s}+&{off:X}") })
    }
    pub fn name(&self, a: u16) -> String {
        self.describe(a).unwrap_or(format!("&{a:04X}"))
    }

    pub fn search(&self, text: &str, max: usize) -> Vec<(&str, u16)> {
        let t = text.to_lowercase();
        let mut v: Vec<(&str, u16)> = self.by_address.iter().map(|(a, n)| (n.as_str(), *a)).chain(self.firmware.iter().map(|(a, n)| (*n, *a))).filter(|s| s.0.to_lowercase().contains(&t)).collect();
        v.sort_by_key(|s| (s.0.to_lowercase() != t, !s.0.to_lowercase().starts_with(&t), s.1));
        v.truncate(max);
        v
    }

    pub fn line(&self, a: u16) -> Option<(&str, u32)> {
        let i = self.lines.partition_point(|l| l.0 <= a);
        let l = self.lines[..i].last()?;
        (l.2 != 0).then(|| (self.files[l.1 as usize].as_str(), l.2))
    }
    /// The first address of a line, or the next with any code.
    pub fn line_address(&self, file: &str, line: u32) -> Option<(u16, u32)> {
        let tail = |p: &str| Path::new(p).file_name().map(|f| f.to_string_lossy().to_lowercase());
        let exact: Vec<u32> = (0..self.files.len() as u32).filter(|&i| self.files[i as usize] == file).collect();
        let files = if exact.is_empty() { (0..self.files.len() as u32).filter(|&i| tail(&self.files[i as usize]) == tail(file)).collect() } else { exact };
        self.lines.iter().filter(|l| files.contains(&l.1) && l.2 >= line && l.2 < line + 20).min_by_key(|l| (l.2, l.0)).map(|l| (l.0, l.2))
    }

    /// Takes in what the assembler found.
    pub fn take(&mut self, p: &crate::asm::Program) {
        // (A constant, from EQU, has a value but isn't the name of a place.)
        let places: std::collections::HashSet<u16> = p.lines.iter().map(|l| l.address).collect();
        for (n, a) in &p.labels {
            if places.contains(a) {
                self.add(n, *a);
            } else {
                self.by_name.insert(n.to_lowercase(), *a);
            }
        }
        let base = self.files.len() as u32;
        self.files.extend(p.files.iter().cloned());
        let mut end = None;
        for l in p.lines.iter().filter(|l| !l.bytes.is_empty()) {
            if let Some(e) = end.filter(|e| *e != l.address) {
                self.lines.push((e, 0, 0));
            }
            self.lines.push((l.address, base + l.file as u32, l.line));
            end = Some(l.address.wrapping_add(l.bytes.len() as u16));
        }
        if let Some(e) = end {
            self.lines.push((e, 0, 0));
        }
        self.lines.sort_by_key(|l| (l.0, l.2 != 0));
        self.lines.dedup_by_key(|l| (l.0, l.2 == 0));
    }

    /// Reads a symbol file: rasm, sjasmplus, pasmo, WinAPE, Maxam or VICE's sort.
    pub fn load(&mut self, path: &Path) -> Result<usize, String> {
        let b = std::fs::read(path).map_err(|e| e.to_string())?;
        let before = self.len();
        for l in String::from_utf8_lossy(&b).lines() {
            if let Some((n, a)) = parse(l) {
                self.add(&n, a);
            }
        }
        if self.len() == before && before == 0 {
            return Err("There are no symbols in it.".into());
        }
        Ok(self.len() - before)
    }
}

/// A line with a name and an address, however it's put.
fn parse(l: &str) -> Option<(String, u16)> {
    let l = l.split(';').next()?.trim();
    let w: Vec<&str> = l.split([' ', '\t', '=', ',']).filter(|w| !w.is_empty()).collect();
    let marked = |w: &str| {
        let t = w.trim_end_matches(':');
        let h = t.strip_prefix(['&', '#', '$']).or(t.strip_prefix("0x")).or(t.strip_suffix(['h', 'H']))?;
        u32::from_str_radix(h, 16).ok().filter(|v| *v < 0x10000).map(|v| v as u16)
    };
    let bare = |w: &str| if (4..=6).contains(&w.len()) { u32::from_str_radix(w, 16).ok().filter(|v| *v < 0x10000).map(|v| v as u16) } else { None };
    let named = |w: &str| {
        let n = w.trim_end_matches(':').trim_start_matches('.');
        (n.starts_with(|c: char| c.is_ascii_alphabetic() || "_@".contains(c)) && !matches!(n.to_lowercase().as_str(), "equ" | "al" | "public" | "label")).then(|| n.to_string())
    };
    let i = w.iter().position(|w| marked(w).is_some()).or_else(|| w.iter().rposition(|w| bare(w).is_some()))?;
    let a = marked(w[i]).or_else(|| bare(w[i]))?;
    let n = w.iter().enumerate().filter(|(k, _)| *k != i).find_map(|(_, w)| named(w))?;
    Some((n, a))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reads_symbol_files() {
        for l in ["main equ &8000", "MAIN EQU 08000H", "main #8000 B0", "main: equ 0x00008000", "al 008000 .main", "main = $8000", "main 8000", "8000 main"] {
            let (n, a) = parse(l).unwrap_or_else(|| panic!("{l}"));
            assert_eq!((n.to_lowercase().as_str(), a), ("main", 0x8000), "{l}");
        }
        let s = Symbols::default();
        assert_eq!((s.address("txt_output"), s.address("MC_WAIT_FLYBACK"), s.address("CAS_READ")), (Some(0xBB5A), Some(0xBD19), Some(0xBCA1)));
        assert_eq!((s.address("JUMP_RESTORE"), s.address("SCR_SET_MODE"), s.exact(0xBCAA)), (Some(0xBD37), Some(0xBC0E), Some("SOUND_QUEUE")));
    }
}
