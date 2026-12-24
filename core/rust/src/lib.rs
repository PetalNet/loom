// Keep the SDK timeline future layout limit aligned with loom-core.
#![recursion_limit = "256"]

pub mod api;
mod frb_generated;
#[cfg(target_family = "wasm")]
mod web_logging;
