//! Render a `KOF98_DUMP_VRAM` dump with this crate's own `Lspc`, so a dump can be checked before it
//! is handed to another emulator.
//!
//!   cargo run --release --example render_state -- /tmp/vram.bin /tmp/from_state.png <fix-rom> <sprite-rom>
//!
//! The dump is 65536 VRAM words followed by 4096 palette words, both u16 little-endian (what
//! `KOF98_DUMP_VRAM` writes). This is how the state-injection comparison isolates its two halves: if
//! this render matches the frame the dump came from, the dump is faithful and any difference is on the
//! other emulator's side.
use portable_kof98::video::Lspc;
use portable_kof98::util::Png;
use std::io::Write;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 5 {
        eprintln!("usage: render_state <dump.bin> <out.png> <fix-rom> <sprite-rom>");
        std::process::exit(2);
    }
    let bytes = std::fs::read(&args[1]).expect("dump");
    assert_eq!(bytes.len() % 2, 0, "dump must be 16-bit words");
    let words: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    const VRAM_WORDS: usize = 65536;
    assert!(
        words.len() >= VRAM_WORDS + 4096,
        "dump is {} words, expected {}",
        words.len(),
        VRAM_WORDS + 4096
    );
    let vram = &words[..VRAM_WORDS];
    let palette = &words[VRAM_WORDS..VRAM_WORDS + 4096];
    // Trailing render-time state (see `KOF98_DUMP_VRAM`): auto-animation counter and disable flag.
    let (anim_counter, anim_disabled) = if words.len() >= VRAM_WORDS + 4098 {
        (words[VRAM_WORDS + 4096] as u8, words[VRAM_WORDS + 4097] != 0)
    } else {
        (0, false)
    };
    let fix = std::fs::read(&args[3]).expect("fix rom");
    let sprites = std::fs::read(&args[4]).expect("sprite rom");

    let mut lspc = Lspc::new();
    lspc.set_animation(anim_counter, anim_disabled);
    let frame = lspc.render(vram, palette, &fix, &sprites);
    let mut f = std::fs::File::create(&args[2]).expect("out");
    f.write_all(&Png::encode(frame.width, frame.height, &frame.rgba))
        .expect("write png");
    let lit = frame
        .rgba
        .chunks_exact(4)
        .filter(|p| p[0] | p[1] | p[2] != 0)
        .count();
    println!("wrote {} ({} lit pixels)", args[2], lit);
}
