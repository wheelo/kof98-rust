//! The `kof98-rust` command line: verify a ROM set, render tiles and 4K frames, benchmark the
//! upscaler, and run the audio + picture self-test. The implementation lives in
//! [`portable_kof98::cli`] so the KOF '97 counterpart shares all of it.

use std::process::ExitCode;

use portable_kof98::cli;
use portable_kof98::roms::Game;

fn main() -> ExitCode {
    cli::run(Game::Kof98)
}
