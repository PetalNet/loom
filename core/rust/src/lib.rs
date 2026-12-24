// Keep the SDK timeline future layout limit aligned with loom-core.
#![recursion_limit = "256"]

pub mod api;
// The file is committed exactly as the codegen writes it, so neither clippy nor
// rustfmt has a say in it.
#[allow(clippy::all)]
#[rustfmt::skip]
mod frb_generated;
#[cfg(target_family = "wasm")]
mod web_logging;
