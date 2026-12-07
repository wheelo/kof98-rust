//! The KOF '97 counterpart of `kof98-rust`: same code, same subcommands, the other cartridge.
//!
//! `src/main.rs` is the KOF '98 binary and `portable_kof98::cli` holds every subcommand, so this is
//! the whole difference between the two — which is what the crate comment on `main.rs` was already
//! promising while no such binary existed (`Game::Kof97` was reachable only from the library, even
//! though the README quotes KOF '97 measurements).

use std::process::ExitCode;

use portable_kof98::cli;
use portable_kof98::roms::Game;

fn main() -> ExitCode {
    cli::run(Game::Kof97)
}
