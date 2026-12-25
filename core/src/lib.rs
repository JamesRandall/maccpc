//! An Amstrad CPC 464: the emulation core of MacCPC.
//!
//! It has no clocks, threads or UI. `Cpc` is the machine; whoever hosts it
//! says how long to run for and takes the picture and sound.

pub mod amsdos;
pub mod asm;
pub mod basic;
pub mod disc;
pub mod debug;
pub mod disasm;
pub mod expr;
pub mod fdc;
pub mod inspect;
pub mod keys;
pub mod machine;
pub mod png;
pub mod psg;
pub mod rewind;
pub mod session;
pub mod state;
pub mod symbols;
pub mod tape;
pub mod video;
pub mod z80;
pub mod zip;

pub use machine::{Cpc, Stop};
