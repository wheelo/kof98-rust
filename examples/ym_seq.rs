//! Chip-level YM2610 comparison harness. Reads the same `w/g` sequence file as
//! `scripts/ymfm_ref.cpp` and writes raw i32 interleaved L/R at the chip's own rate.
//!
//!   cargo run --release --example ym_seq -- seq.txt ours.raw
use portable_kof98::ym2610::{Ym2610, FM_RATE};
use std::io::Write;

fn parse_u8(s: &str) -> u8 {
    if let Some(h) = s.strip_prefix("0x") {
        u8::from_str_radix(h, 16).unwrap()
    } else {
        s.parse().unwrap()
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let seq = std::fs::read_to_string(&args[1]).expect("sequence file");
    let mut chip = Ym2610::new();
    let mut out: Vec<i32> = Vec::new();
    let ratio = FM_RATE as f64 / portable_kof98::audio::SAMPLE_RATE as f64;
    for line in seq.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let mut it = line.split_whitespace();
        match it.next() {
            Some("w") => {
                let off: u8 = it.next().unwrap().parse().unwrap();
                let data = parse_u8(it.next().unwrap());
                chip.write(off, data);
            }
            Some("g") => {
                let n: usize = it.next().unwrap().parse().unwrap();
                if std::env::var_os("KOF98_SSG_ONLY").is_some() {
                    for v in chip.ssg_trace(n) {
                        out.push(v);
                    }
                } else {
                    let frames = ((n as f64) / ratio).round() as usize;
                    let s = chip.render_at(&[], frames);
                    for i in 0..(n * 2) {
                        out.push(s.get(i).copied().unwrap_or(0) as i32);
                    }
                }
            }
            _ => {}
        }
    }
    let mut f = std::fs::File::create(&args[2]).expect("out");
    for v in out {
        f.write_all(&v.to_le_bytes()).unwrap();
    }
}
