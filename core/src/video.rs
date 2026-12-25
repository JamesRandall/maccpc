//! The 6845 and the Gate Array's half of making a picture, a microsecond at a
//! time, and the monitor that shows it.

use crate::sync_fields;

/// What the monitor shows: 48 characters of 16 mode 2 pixels, and 272 lines.
pub const WIDTH: usize = 768;
pub const HEIGHT: usize = 272;

/// The Gate Array's colours, in its order, as red, green and blue at none, half or full.
pub const COLOURS: [[u8; 3]; 32] = [
    [1, 1, 1], [1, 1, 1], [0, 2, 1], [2, 2, 1], [0, 0, 1], [2, 0, 1], [0, 1, 1], [2, 1, 1],
    [2, 0, 1], [2, 2, 1], [2, 2, 0], [2, 2, 2], [2, 0, 0], [2, 0, 2], [2, 1, 0], [2, 1, 2],
    [0, 0, 1], [0, 2, 1], [0, 2, 0], [0, 2, 2], [0, 0, 0], [0, 0, 2], [0, 1, 0], [0, 1, 2],
    [1, 0, 1], [1, 2, 1], [1, 2, 0], [1, 2, 2], [1, 0, 0], [1, 0, 2], [1, 1, 0], [1, 1, 2],
];
pub const NAMES: [&str; 27] = [
    "Black", "Blue", "Bright Blue", "Red", "Magenta", "Mauve", "Bright Red", "Purple", "Bright Magenta", "Green", "Cyan", "Sky Blue", "Yellow", "White",
    "Pastel Blue", "Orange", "Pink", "Pastel Magenta", "Bright Green", "Sea Green", "Bright Cyan", "Lime", "Pastel Green", "Pastel Cyan", "Bright Yellow", "Pastel Yellow", "Bright White",
];
const BLACK: u8 = 20;

/// The number BASIC's INK has for one of the Gate Array's.
pub fn ink(hardware: u8) -> usize {
    let c = COLOURS[(hardware & 31) as usize];
    c[1] as usize * 9 + c[0] as usize * 3 + c[2] as usize
}

/// RGBA, as a colour monitor or a green one has it.
pub fn rgba(hardware: u8, green: bool) -> u32 {
    let c = COLOURS[(hardware & 31) as usize];
    if green {
        let v = ink(hardware) as f32 / 26.0;
        let v = v.powf(0.8);
        return 0xFF00_0000 | ((v * 40.0) as u32 + 4) | ((v * 235.0) as u32 + 12) << 8 | ((v * 70.0) as u32 + 6) << 16;
    }
    let l = [0u32, 0x80, 0xFF];
    0xFF00_0000 | l[c[0] as usize] | l[c[1] as usize] << 8 | l[c[2] as usize] << 16
}

/// Which pens a byte's eight mode 2 pixels show, in each mode.
fn pens() -> Box<[[[u8; 8]; 256]; 4]> {
    let mut t = Box::new([[[0u8; 8]; 256]; 4]);
    for b in 0..256usize {
        let bit = |n: usize| (b >> n & 1) as u8;
        let zero = [bit(7) | bit(3) << 1 | bit(5) << 2 | bit(1) << 3, bit(6) | bit(2) << 1 | bit(4) << 2 | bit(0) << 3];
        for x in 0..8 {
            t[0][b][x] = zero[x / 4];
            t[1][b][x] = bit(7 - x / 2) | bit(3 - x / 2) << 1;
            t[2][b][x] = bit(7 - x);
            t[3][b][x] = zero[x / 4] & 3;
        }
    }
    t
}

#[derive(Default)]
pub struct Crtc {
    /// Which maker's: 0 Hitachi, 1 UMC, 2 Motorola.
    pub kind: u8,
    pub regs: [u8; 18],
    pub selected: u8,
    /// The character along, the row down, and the line in it.
    pub across: u8,
    pub row: u8,
    pub line: u8,
    adjusting: bool,
    adjust: u8,
    /// Where this row's memory starts, and the next's.
    start: u16,
    next: u16,
    show_h: bool,
    show_v: bool,
    pub hsync: bool,
    hsync_at: u8,
    pub vsync: bool,
    vsync_at: u8,
    vsync_had: bool,
}
sync_fields!(Crtc { kind, regs, selected, across, row, line, adjusting, adjust, start, next, show_h, show_v, hsync, hsync_at, vsync, vsync_at, vsync_had });

impl Crtc {
    pub fn reset(&mut self) {
        *self = Crtc { kind: self.kind, ..Crtc::default() };
    }

    pub fn write(&mut self, v: u8) {
        let r = (self.selected & 31) as usize;
        const MASKS: [u8; 16] = [255, 255, 255, 255, 127, 31, 127, 127, 0xF3, 31, 127, 31, 63, 255, 63, 255];
        if r < 16 {
            self.regs[r] = v & MASKS[r];
            if r == 7 {
                self.look_for_vsync();
            }
        }
    }

    pub fn read(&self) -> u8 {
        match (self.selected & 31, self.kind) {
            (r @ 12..=13, 0) | (r @ 14..=17, _) => self.regs[r as usize],
            (31, 1) => 0xFF,
            _ => 0,
        }
    }
    /// &BExx: only UMC's has a status register.
    pub fn status(&self) -> u8 {
        match self.kind {
            1 => 0x40 | if self.show_v { 0 } else { 0x20 },
            _ => 0xFF,
        }
    }

    fn hsync_width(&self) -> u8 {
        match (self.regs[3] & 15, self.kind) {
            (0, 2) => 16,
            (n, _) => n,
        }
    }
    fn vsync_height(&self) -> u8 {
        match (self.regs[3] >> 4, self.kind) {
            (0, _) | (_, 1 | 2) => 16,
            (n, _) => n,
        }
    }

    pub fn showing(&self) -> bool {
        self.show_h && self.show_v && !(self.kind == 0 && self.regs[8] & 0x30 == 0x30)
    }
    /// Where the Gate Array reads its two bytes.
    pub fn address(&self) -> u16 {
        let ma = self.start.wrapping_add(self.across as u16);
        (ma & 0x3000) << 2 | (self.line as u16 & 7) << 11 | (ma & 0x3FF) << 1
    }
    fn screen(&self) -> u16 {
        (self.regs[12] as u16) << 8 | self.regs[13] as u16
    }

    fn look_for_vsync(&mut self) {
        if self.row == self.regs[7] {
            if !self.vsync_had && !self.vsync {
                (self.vsync, self.vsync_at, self.vsync_had) = (true, 0, true);
            }
        } else {
            self.vsync_had = false;
        }
    }

    /// On to the next character. HSYNC's end is what the Gate Array counts.
    pub fn step(&mut self) {
        if self.across == self.regs[0] {
            self.across = 0;
            self.next_line();
            self.show_h = true;
        } else {
            self.across = self.across.wrapping_add(1);
        }
        if self.across == self.regs[1] {
            self.show_h = false;
            if self.line == self.regs[9] {
                self.next = self.start.wrapping_add(self.regs[1] as u16) & 0x3FFF;
            }
        }
        if self.hsync {
            self.hsync_at += 1;
            if self.hsync_at >= self.hsync_width() {
                self.hsync = false;
            }
        } else if self.across == self.regs[2] && self.hsync_width() > 0 {
            (self.hsync, self.hsync_at) = (true, 0);
        }
    }

    fn next_line(&mut self) {
        if self.vsync {
            self.vsync_at += 1;
            if self.vsync_at >= self.vsync_height() {
                self.vsync = false;
            }
        }
        if self.adjusting {
            self.adjust += 1;
            self.line = (self.line + 1) & 31;
            if self.adjust >= self.regs[5] {
                self.next_frame();
            }
        } else if self.line == self.regs[9] {
            self.line = 0;
            self.start = self.next;
            if self.row == self.regs[4] {
                if self.regs[5] > 0 {
                    (self.adjusting, self.adjust) = (true, 0);
                    self.row = (self.row + 1) & 127;
                } else {
                    self.next_frame();
                }
            } else {
                self.row = (self.row + 1) & 127;
            }
        } else {
            self.line = (self.line + 1) & 31;
            // UMC's looks at where the screen is on every line of the first row.
            if self.kind == 1 && self.row == 0 {
                self.start = self.screen();
            }
        }
        if self.row == self.regs[6] {
            self.show_v = false;
        }
        self.look_for_vsync();
    }

    fn next_frame(&mut self) {
        (self.adjusting, self.row, self.line) = (false, 0, 0);
        self.start = self.screen();
        self.next = self.start;
        self.show_v = true;
    }

    /// The line of the frame it's drawing, from the top of the screen.
    pub fn scanline(&self) -> u32 {
        self.row as u32 * (self.regs[9] as u32 + 1) + self.line as u32 + if self.adjusting { self.adjust as u32 } else { 0 }
    }
}

pub struct Video {
    pub crtc: Crtc,
    pub palette: [u8; 17],
    pub pen: u8,
    pub mode: u8,
    /// Taken up at the next HSYNC.
    pub next_mode: u8,
    /// Lines since the last interrupt.
    pub count: u8,
    pub interrupt: bool,
    after_vsync: u8,
    // The monitor's beam.
    x: u8,
    pub y: u16,
    fly_back: bool,
    /// The picture as it's drawn, in the Gate Array's colours.
    pub raster: Vec<u8>,
    pub frame_number: u64,
    pub frame_ready: bool,
    pens: Box<[[[u8; 8]; 256]; 4]>,
    pub green: bool,
    pub frame: Vec<u32>,
}
sync_fields!(Video { crtc, palette, pen, mode, next_mode, count, interrupt, after_vsync, x, y, fly_back, raster, frame_number });

impl Default for Video {
    fn default() -> Self {
        Video {
            crtc: Crtc::default(), palette: [BLACK; 17], pen: 0, mode: 1, next_mode: 1, count: 0, interrupt: false, after_vsync: 0, x: 0, y: 0, fly_back: false,
            raster: vec![BLACK; WIDTH * HEIGHT], frame_number: 0, frame_ready: false, pens: pens(), green: false, frame: vec![0xFF00_0000; WIDTH * HEIGHT],
        }
    }
}

impl Video {
    pub fn reset(&mut self) {
        self.crtc.reset();
        (self.palette, self.pen, self.mode, self.next_mode) = ([BLACK; 17], 0, 1, 1);
        (self.count, self.interrupt, self.after_vsync) = (0, false, 0);
    }

    /// A microsecond.
    #[inline]
    pub fn step(&mut self, ram: &[u8]) {
        self.draw(ram);
        let (h, v) = (self.crtc.hsync, self.crtc.vsync);
        self.crtc.step();
        self.x = self.x.saturating_add(1);
        if self.crtc.vsync && !v {
            self.after_vsync = 2;
            if self.y > 200 {
                self.fly_back = true;
            }
        }
        if self.crtc.hsync && !h {
            self.mode = self.next_mode;
            if self.x >= 50 {
                self.next_line();
            }
        } else if self.x >= 80 {
            // It carries on by itself for want of a signal.
            self.next_line();
        }
        if h && !self.crtc.hsync {
            self.count += 1;
            if self.after_vsync > 0 {
                self.after_vsync -= 1;
                if self.after_vsync == 0 {
                    if self.count >= 32 {
                        self.interrupt = true;
                    }
                    self.count = 0;
                }
            }
            if self.count >= 52 {
                self.count = 0;
                self.interrupt = true;
            }
        }
    }

    pub fn acknowledge(&mut self) {
        self.interrupt = false;
        self.count &= 31;
    }

    fn next_line(&mut self) {
        self.x = 0;
        self.y += 1;
        if self.fly_back || self.y >= 360 {
            // (Lines it didn't reach stay as they were, like the phosphor.)
            (self.y, self.fly_back) = (0, false);
            self.frame_number += 1;
            self.frame_ready = true;
            self.compose();
        }
    }

    /// Makes the picture from what's been drawn.
    pub fn compose(&mut self) {
        let mut table = [0u32; 32];
        for (i, t) in table.iter_mut().enumerate() {
            *t = rgba(i as u8, self.green);
        }
        for (p, c) in self.frame.iter_mut().zip(&self.raster) {
            *p = table[(*c & 31) as usize];
        }
    }

    #[inline]
    fn draw(&mut self, ram: &[u8]) {
        let column = (self.x as usize).wrapping_sub(LEFT);
        let y = (self.y as usize).wrapping_sub(TOP);
        if column >= WIDTH / 16 || y >= HEIGHT {
            return;
        }
        let out = &mut self.raster[y * WIDTH + column * 16..][..16];
        let c = &self.crtc;
        if c.hsync || c.vsync {
            out.fill(BLACK);
        } else if c.showing() {
            let a = c.address() as usize;
            let t = &self.pens[(self.mode & 3) as usize];
            for (k, o) in out.chunks_exact_mut(8).enumerate() {
                let p = &t[ram[a | k] as usize];
                for i in 0..8 {
                    o[i] = self.palette[p[i] as usize];
                }
            }
        } else {
            out.fill(self.palette[16]);
        }
    }

    /// Where the beam is in the picture, if it's in it.
    pub fn beam(&self) -> (i32, i32) {
        ((self.x as i32 - LEFT as i32) * 16, self.y as i32 - TOP as i32)
    }
}

/// From the start of HSYNC to the first character shown, and VSYNC to the first line.
const LEFT: usize = 14;
const TOP: usize = 35;
